-- 213: who really drove a job the player took on themselves. Taking a job
-- on yourself and then handing its machines to staff drivers (037: AI
-- Helper, AutoDrive, Courseplay) used to score it as if the player drove
-- it, at full skill (Q13), whoever was in the cab. Now, while a
-- player-driven job is live, every POLL_INTERVAL_MS this notes for each of
-- its machines (each rig counted once, by its root vehicle) who's driving
-- it: a staff driver's bound worker, judged on their ratings for that rig
-- (TheContractorJobs:getWorkerSkillFactor, as a crew member would be), or
-- the player - in the cab, or on a "Myself" binding (206) - at 1.
-- TheContractorJobs.getStaffDrivenFactor turns that into the job's skill
-- factor at completion. Only quality is judged this way: wear (045), road
-- accidents (079) and growth (Drivers' own hourly rolls) are unchanged.
--
-- 256: the same poll notes who drove for a job's observer, who learns from
-- the player's driving (TheContractorObservers.noteDriving).
--
-- Server only. The record is on the job (job.staffDriving, per role:
-- "field" for assignedEquipmentIds, "haul" for haulageEquipmentIds), saved
-- with it and never streamed. Each driver's factor is taken as they drive,
-- so a worker who grows, leaves or retires mid-job keeps the share they
-- earned at the rating they had. Keyed by nothing but the role, so there's
-- nothing to remap when a vehicle or farm changes.

TCStaffDrivenJobs = {}

TCStaffDrivenJobs.POLL_INTERVAL_MS = 1000

local accumulatedMs = 0
local accumulatedGameMs = 0

-- Whether a job gets a quality score: not the farm's own field (203).
local function isScored(job)
    return not job.ownField
end

-- Whether a job's driving is worth noting: a live, player-driven job that
-- gets a quality score or (256) has an observer to learn from it.
function TCStaffDrivenJobs.isTracked(job)
    if job.state ~= TheContractorJob.STATE.ALLOCATED and job.state ~= TheContractorJob.STATE.IN_PROGRESS then
        return false
    end
    if job.assignedWorkerId ~= nil or job.haulerWorkerId ~= nil then
        return false
    end
    return (isScored(job) or job.observing ~= nil) and not TheContractorJobs.hasNoConsequences(job)
end

-- The root vehicles among a list of vehicle ids, once each.
function TCStaffDrivenJobs.getRoots(equipmentIds)
    local roots, seen = {}, {}
    for _, vehicleId in ipairs(equipmentIds or {}) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        if vehicle ~= nil and not vehicle.isDeleted then
            local root = vehicle.getRootVehicle ~= nil and vehicle:getRootVehicle() or vehicle
            if root ~= nil and not seen[root] then
                seen[root] = true
                table.insert(roots, root)
            end
        end
    end
    return roots
end

-- Network ids of a rig: the root and everything hitched to it.
local function getChainIds(root)
    local chain = root.getChildVehicles ~= nil and root:getChildVehicles() or nil
    local ids = {}
    for _, vehicle in pairs(chain or { root }) do
        local id = NetworkUtil.getObjectId(vehicle)
        if id ~= nil then
            table.insert(ids, id)
        end
    end
    return ids
end

-- A player in the rig's cab (any enterable in it).
function TCStaffDrivenJobs.isPlayerInCab(root)
    local chain = root.getChildVehicles ~= nil and root:getChildVehicles() or nil
    for _, vehicle in pairs(chain or { root }) do
        local spec = vehicle.spec_enterable
        if spec ~= nil and spec.isControlled then
            return true
        end
    end
    return false
end

-- Who's driving a rig: "staff" with the worker id, "player", or nil for
-- nobody.
function TCStaffDrivenJobs.getDriver(root)
    local drivers = g_currentMission.TheContractor.Drivers
    local binding = drivers ~= nil and drivers:getBinding(root) or nil
    if binding ~= nil and TheContractorDrivers.isVehicleDriven(root) then
        if TheContractorDrivers.isSelfBinding(binding) then
            return "player"
        end
        if binding.workerId ~= nil then
            return "staff", binding.workerId
        end
    end
    if TCStaffDrivenJobs.isPlayerInCab(root) then
        return "player"
    end
    return nil
end

-- 256: whether a player's driving one of the job's field machines now.
function TCStaffDrivenJobs.isPlayerDriving(job)
    for _, root in ipairs(TCStaffDrivenJobs.getRoots(job.assignedEquipmentIds)) do
        if TCStaffDrivenJobs.getDriver(root) == "player" then
            return true
        end
    end
    return false
end

-- Adds `ms` of driving at `factor` (1 for the player) to a role's record.
function TCStaffDrivenJobs.addDriving(job, role, ms, factor, isStaff)
    job.staffDriving = job.staffDriving or {}
    local record = job.staffDriving[role]
    if record == nil then
        record = { ms = 0, staffMs = 0, weightedMs = 0 }
        job.staffDriving[role] = record
    end
    record.ms = record.ms + ms
    record.weightedMs = record.weightedMs + ms * factor
    if isStaff then
        record.staffMs = record.staffMs + ms
    end
end

function TCStaffDrivenJobs.noteJob(job, gameMs)
    local jobs = g_currentMission.TheContractor.Jobs
    local roles = {
        { role = "field", equipmentIds = job.assignedEquipmentIds, isHauler = false },
        { role = "haul", equipmentIds = job.haulageEquipmentIds, isHauler = true },
    }
    for _, entry in ipairs(roles) do
        for _, root in ipairs(TCStaffDrivenJobs.getRoots(entry.equipmentIds)) do
            local kind, workerId = TCStaffDrivenJobs.getDriver(root)
            if kind ~= nil and not entry.isHauler and job.observing ~= nil then
                TheContractorObservers.noteDriving(job, gameMs, kind == "player")
            end
            if not isScored(job) then
                kind = nil
            end
            if kind == "player" then
                TCStaffDrivenJobs.addDriving(job, entry.role, gameMs, 1, false)
            elseif kind == "staff" then
                local factor = jobs:getWorkerSkillFactor(job, workerId, getChainIds(root), entry.isHauler)
                TCStaffDrivenJobs.addDriving(job, entry.role, gameMs, factor, true)
            end
        end
    end
end

-- Every frame from TheContractor:update. Driving is counted in game time,
-- as Drivers counts it.
function TCStaffDrivenJobs.update(dt)
    if g_currentMission == nil or not g_currentMission:getIsServer() then
        return
    end
    local tc = g_currentMission.TheContractor
    if tc == nil or tc.Jobs == nil then
        return
    end

    accumulatedMs = accumulatedMs + dt
    accumulatedGameMs = accumulatedGameMs + dt * g_currentMission:getEffectiveTimeScale()
    if accumulatedMs < TCStaffDrivenJobs.POLL_INTERVAL_MS then
        return
    end
    local gameMs = accumulatedGameMs
    accumulatedMs, accumulatedGameMs = 0, 0

    for _, farmJobs in pairs(tc.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if TCStaffDrivenJobs.isTracked(job) then
                TCStaffDrivenJobs.noteJob(job, gameMs)
            end
        end
    end
end
