-- Grants a farm working access to its own allocated/in_progress jobs'
-- fields. Contractor fields are by definition not owned by the farm working
-- them, and vanilla refuses to work land a farm can't access - the AI
-- Helper stops with "field not owned"/"no field found"
-- (FieldCourse.findClosestField), and implements' work areas simply don't
-- change the ground (WorkArea:getIsAccessibleAtWorldPosition).
--
-- Every one of those vanilla checks already ORs in
-- MissionManager:getIsMissionWorkAllowed - the bypass vanilla contracts use
-- for exactly this - so extending that one method covers the AI, a player
-- driving the job themselves, and AI auto-steering alike. Vanilla contracts
-- are disabled (DisableVanillaContracts.lua), so nothing else competes for
-- it.
--
-- 076: as strict as a vanilla contract. Access is to the job's field alone
-- (its polygon, not the whole farmland, which can hold other fields), and
-- only for the work the job is for (JOB_TYPES' workAreaTypes, vanilla's
-- AbstractFieldMission:getIsWorkAllowed). A check with no work area type
-- (the AI finding its field, auto-steering) is allowed anywhere on the
-- field, as in vanilla. A player-driven job keeps its access for a short
-- while after it completes (TheContractorJobs.GRACE_PERIOD_MS), so the
-- player can finish the strip the completion threshold left.
--
-- 222: a roadside verge job's site is its verges
-- (TheContractorRoadsideVerges.isOnVerge), on whatever land they're on
-- (often no farmland at all), never the field it's named by.
--
-- Looked up from a cache rebuilt every REFRESH_INTERVAL_MS rather than
-- walking every job on every call - work areas query this many times per
-- frame - with the cheap farmland lookup first and the polygon test only on
-- a match. Every machine runs its own refresh from its own synced job data,
-- same as TCJobProgress: clients check access too (WorkArea's
-- getTypedNetworkAreas).
--
-- A workable job's farmland also counts as one with a mission running on it
-- (MissionManager:getIsMissionRunningOnFarmland), which other mods ask to
-- tell contract work apart: FS25_MoistureSystem's tedder makes hay straight
-- away there, as vanilla's does, rather than leaving grass to dry (a tedder
-- job counts the fresh windrow left, so it stalled), and its harvests and
-- mowing get the crop's ideal moisture. Vanilla asks it too, refusing to buy
-- or sell farmland with a contract running on it, so a customer's farmland
-- can't change hands mid-job either. Not a job on a player farm's field
-- (203's own field, 204's posted job): the crop there is the player's, so
-- it's harvested at the moisture it has and tedded grass dries as it would
-- (a tedder job there is done once an AI helper, a crew's or the player's,
-- has driven the field, TheContractorJobs.getDoneThreshold).

TCFieldAccess = {}

TCFieldAccess.REFRESH_INTERVAL_MS = 1000

-- farmId -> { { farmlandId, boundary = { {x, z}, ... }, workAreaTypes = { [type] = true } }, ... }
local sitesByFarm = {}
-- farmlandId -> true, for any farm's workable job
local jobFarmlandIds = {}
local accumulatedMs = 0

function TCFieldAccess.reset()
    sitesByFarm = {}
    jobFarmlandIds = {}
    accumulatedMs = 0
end

-- Allocated, in progress, or completed and still in its grace period.
function TCFieldAccess.isJobWorkable(job)
    local state = job.state
    if state == TheContractorJob.STATE.ALLOCATED or state == TheContractorJob.STATE.IN_PROGRESS then
        return true
    end
    return state == TheContractorJob.STATE.COMPLETED and job.graceRemainingMs ~= nil
end

-- The job type's workAreaTypes as a set of WorkAreaType values. A name the
-- game doesn't have is left out. job, if given: 286's subsoiler, which
-- works as a cultivator, on a plough job that takes one.
function TCFieldAccess.getWorkAreaTypeSet(jobType, job)
    local set = {}
    local jobDef = TheContractorJobGeneration.JOB_TYPES[jobType]
    for _, name in ipairs(jobDef ~= nil and jobDef.workAreaTypes or {}) do
        local workAreaType = WorkAreaType[name]
        if workAreaType ~= nil then
            set[workAreaType] = true
        end
    end
    if job ~= nil and job.countsSubsoiling and WorkAreaType.CULTIVATOR ~= nil then
        set[WorkAreaType.CULTIVATOR] = true
    end
    return set
end

-- A job on a player farm's field: the farm's own (203) or a posted job's
-- (204), whose crop is that farm's.
function TCFieldAccess.isOnPlayerField(job)
    return job.ownField == true or job.customerFarmId ~= nil
end

function TCFieldAccess.refresh()
    local tc = g_currentMission.TheContractor
    if tc == nil or tc.Jobs == nil then
        return
    end

    local result = {}
    local farmlandIds = {}
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(tc.Jobs:getAllJobs(farm.farmId)) do
            if TCFieldAccess.isJobWorkable(job) and job.verge ~= nil then
                -- 222: the job's verges, not its field (which only names it).
                result[farm.farmId] = result[farm.farmId] or {}
                table.insert(result[farm.farmId], {
                    vergeJob = job,
                    workAreaTypes = TCFieldAccess.getWorkAreaTypeSet(job.jobType, job),
                })
            elseif TCFieldAccess.isJobWorkable(job) then
                local field = g_fieldManager:getFieldById(job.fieldId)
                local farmland = field ~= nil and field:getFarmland() or nil
                if farmland ~= nil then
                    if not TCFieldAccess.isOnPlayerField(job) then
                        farmlandIds[farmland.id] = true
                    end
                    result[farm.farmId] = result[farm.farmId] or {}
                    table.insert(result[farm.farmId], {
                        farmlandId = farmland.id,
                        boundary = TCJoyriderRuts.getFieldBoundary(field),
                        workAreaTypes = TCFieldAccess.getWorkAreaTypeSet(job.jobType, job),
                        -- 203, 204: a player farm's field (the farm's own, or
                        -- a posted job's), not a customer's.
                        isPlayerField = TCFieldAccess.isOnPlayerField(job),
                    })
                end
            end
        end
    end
    sitesByFarm = result
    jobFarmlandIds = farmlandIds
end

function TCFieldAccess.update(dt)
    accumulatedMs = accumulatedMs + dt
    if accumulatedMs < TCFieldAccess.REFRESH_INTERVAL_MS then
        return
    end
    accumulatedMs = 0

    TCFieldAccess.refresh()
end

-- customersOnly (203, 207): only a job on a customer's field, not a player
-- farm's (the farm's own, or a posted job's): Precision Farming's contract
-- work (TCPrecisionFarming) and FS25_SoilFertilizer's standard rate
-- (TCSoilFertilizer).
function TCFieldAccess.isJobSiteAt(farmId, x, z, workAreaType, customersOnly)
    local sites = sitesByFarm[farmId]
    if sites == nil then
        return false
    end

    local farmlandId = g_farmlandManager:getFarmlandIdAtWorldPosition(x, z)

    for _, site in ipairs(sites) do
        -- 222: a verge job's verges, on any land (often no farmland at all).
        if site.vergeJob ~= nil then
            if (workAreaType == nil or site.workAreaTypes[workAreaType]) and not customersOnly and
                    TheContractorRoadsideVerges.isJobSiteAt(site.vergeJob, x, z) then
                return true
            end
        elseif farmlandId ~= nil and site.farmlandId == farmlandId and
                (workAreaType == nil or site.workAreaTypes[workAreaType]) and
                not (customersOnly and site.isPlayerField) and TCJoyriderRuts.isPointInside(x, z, site.boundary) then
            return true
        end
    end
    return false
end

-- Any farm's workable job on a customer's field on this farmland (a
-- Farmland, as vanilla's check takes).
function TCFieldAccess.isJobFarmland(farmland)
    return farmland ~= nil and jobFarmlandIds[farmland.id] == true
end

-- Class-level patch, same as DisableVanillaContracts' - MissionManager
-- outlives any one savegame. Installed as the scripts are sourced and again
-- at every mission start (TheContractor:onStartMission), once every mod has
-- loaded: FS25_ContractBoost replaces this method in loadMapFinished without
-- calling the one it replaced, which threw ours away and left the AI with
-- "field not owned". Re-wrapping whatever is there by then puts ours back on
-- top; nothing asks the check anything before the mission starts. Each
-- install is its own closure over the function it wrapped, so a mod that
-- wrapped ours and calls through to it never loops back into itself.
function TCFieldAccess.install()
    local current = MissionManager.getIsMissionWorkAllowed
    if current == nil or current ~= TCFieldAccess.installedCheck then
        local function getIsMissionWorkAllowed(self, farmId, x, z, workAreaType, vehicle)
            if current ~= nil and current(self, farmId, x, z, workAreaType, vehicle) then
                return true
            end
            -- 250: or a farmer's own machines at work on their field.
            if TCFarmerFieldAI ~= nil and TCFarmerFieldAI.isWorkAllowed(vehicle, x, z, workAreaType) then
                return true
            end
            return TCFieldAccess.isJobSiteAt(farmId, x, z, workAreaType)
        end
        TCFieldAccess.installedCheck = getIsMissionWorkAllowed
        MissionManager.getIsMissionWorkAllowed = getIsMissionWorkAllowed
    end

    local currentRunning = MissionManager.getIsMissionRunningOnFarmland
    if currentRunning == nil or currentRunning ~= TCFieldAccess.installedRunningCheck then
        local function getIsMissionRunningOnFarmland(self, farmland)
            if currentRunning ~= nil and currentRunning(self, farmland) then
                return true
            end
            return TCFieldAccess.isJobFarmland(farmland)
        end
        TCFieldAccess.installedRunningCheck = getIsMissionRunningOnFarmland
        MissionManager.getIsMissionRunningOnFarmland = getIsMissionRunningOnFarmland
    end
end

TCFieldAccess.install()
