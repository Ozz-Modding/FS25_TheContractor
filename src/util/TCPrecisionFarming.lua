-- Precision Farming on a job's field: as on a vanilla contract's.
--
-- PF's sprayer decides for itself how much to put down. On the farm's own
-- land, in auto mode, it sprays only where its nitrogen (or pH) map says
-- the ground needs it (ExtendedSprayer:getIsPrecisionSprayingRequired), so
-- on a field already at its target nothing reaches the ground: the spray
-- level never moves, and a fertilize job's progress (TCJobProgress) stays
-- at 0% however much is driven. On a vanilla contract's field PF does
-- "mission work" instead: it sprays the standard rate everywhere, leaves
-- the farm's PF statistics and the combine's yield map alone, and shows
-- the field's fertilized state on the minimap. It knows a contract's field
-- by PrecisionFarmingStatistic's mission, read from
-- MissionManager:getMissionAtWorldPosition, which finds nothing on ours
-- (TCJobFieldMask marks the map without a mission).
--
-- So after PF reads that, a machine on one of its farm's workable job sites
-- (TCFieldAccess, the same test that lets it work the field) is given a
-- stand-in mission. Not on a job on a player farm's field (203's own,
-- 204's posted job's, 207): that's the farm's land, where its player wants
-- PF's own rates and statistics, so a spreading job there is done once the
-- crew's driven the field
-- (TheContractorJobs.getDoneThreshold). PF only ever asks whether its mission is nil, so the
-- stand-in is a bare table. PrecisionFarmingStatistic.onUpdateTick is an
-- event listener, looked up on the class each time it's raised, so it can
-- be wrapped at loadMap (vehicle types have their own copies of
-- registered functions, not of listeners). Every machine runs it from its
-- own synced job data, as TCFieldAccess does. Nothing happens without PF.
--
-- PF's sprayer only turns that mission into its own isDoingMissionWork
-- (what getIsPrecisionSprayingRequired and the usage read) while the local
-- player's driving it (ExtendedSprayer.onUpdateTick), so a hired worker's
-- sprayer, or on a server another player's, went on by the nitrogen map.
-- afterSprayerUpdate sets it for those.

TCPrecisionFarming = {}

TCPrecisionFarming.MOD_NAME = "FS25_precisionFarming"

-- What a machine on a job's field has as its PF mission.
TCPrecisionFarming.JOB_MISSION = { isTheContractorJob = true }

-- PF's statistic specialization class, or nil without PF.
function TCPrecisionFarming.getStatisticClass()
    local env = TheContractorDrivers.getModEnv(TCPrecisionFarming.MOD_NAME)
    return env ~= nil and env.PrecisionFarmingStatistic or nil
end

-- PF's sprayer specialization class, or nil without PF.
function TCPrecisionFarming.getSprayerClass()
    local env = TheContractorDrivers.getModEnv(TCPrecisionFarming.MOD_NAME)
    return env ~= nil and env.ExtendedSprayer or nil
end

-- After PF's sprayer tick, where PF hasn't set isDoingMissionWork itself
-- (the local player isn't driving): contract work on a job site, and PF's
-- own answer for no mission once the machine's off it.
function TCPrecisionFarming.afterSprayerUpdate(vehicle, spec)
    if spec == nil or vehicle.getPFStatisticInfo == nil then
        return
    end
    if vehicle.isActiveForInputIgnoreSelectionIgnoreAI then
        spec.tcMissionWork = nil
        return
    end
    local _, _, _, _, mission = vehicle:getPFStatisticInfo()
    if mission == TCPrecisionFarming.JOB_MISSION then
        spec.isDoingMissionWork = true
        spec.tcMissionWork = true
    elseif spec.tcMissionWork then
        spec.isDoingMissionWork = mission ~= nil or
            (spec.sprayAmountAutoMode and spec.nApplyAutoModeFruitTypeRequiresDefaultMode) == true
        spec.tcMissionWork = nil
    end
end

-- After PF's tick: when it has just looked its mission up (it does every
-- half metre moved, resetting lastUpdateDistance) and found none, the job
-- site's stand-in if the machine's on one.
function TCPrecisionFarming.afterStatisticUpdate(vehicle, spec)
    if spec == nil or spec.mission ~= nil or spec.lastUpdateDistance ~= 0 or vehicle.rootNode == nil or
        vehicle.getActiveFarm == nil then
        return
    end
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    -- 203, 207: on a player farm's field PF works as it always does there.
    -- 250: a farmer at work on their field is contract work too.
    if TCFieldAccess.isJobSiteAt(vehicle:getActiveFarm(), x, z, nil, true) or
            (TCFarmerFieldAI ~= nil and TCFarmerFieldAI.isWorkAllowed(vehicle, x, z, nil)) then
        spec.mission = TCPrecisionFarming.JOB_MISSION
    end
end

-- Reads a field's state afresh (vanilla's Field:updateState, one sample at
-- the field's label point). PF gives every unowned field tramlines
-- (TramlineMap:onFarmlandStateChanged) and keeps the crop off them, so
-- where that point lands on one the field reads as bare: a ripe field was
-- offered for sowing, and never for harvest. With PF, a point reading no
-- crop is checked against two more, SAMPLE_OFFSET metres away at right
-- angles to each other, so whichever way the tramlines run one of them is
-- off the strip; the first with a crop on the same farmland is the
-- reading. Tramlines only ever take a crop away, so a crop at the label
-- point is never second-guessed. Without PF, vanilla's one sample.
TCPrecisionFarming.SAMPLE_OFFSET = 5

function TCPrecisionFarming.updateFieldState(field)
    if field.updateState == nil then
        return
    end
    -- What a single update would leave as the last reading (its growth
    -- state only counts for the same crop): each extra sample would move
    -- it along again.
    local fieldState = field.fieldState
    local lastFruitTypeIndex = fieldState ~= nil and fieldState.fruitTypeIndex or nil
    local lastGrowthState = fieldState ~= nil and fieldState.growthState or nil
    field:updateState()
    if g_modIsLoaded == nil or not g_modIsLoaded[TCPrecisionFarming.MOD_NAME] or fieldState == nil or
        not fieldState.isValid or fieldState.fruitTypeIndex ~= FruitType.UNKNOWN or field.posX == nil or
        (field.currentMission ~= nil and field.currentMission:getIsRunning()) then
        return
    end
    local x, z = field.posX, field.posZ
    local farmlandId = fieldState.farmlandId
    local function sample(px, pz)
        fieldState:update(px, pz)
        fieldState.lastFruitTypeIndex = lastFruitTypeIndex
        fieldState.lastGrowthState = fieldState.fruitTypeIndex == lastFruitTypeIndex and lastGrowthState or 0
    end
    local offset = TCPrecisionFarming.SAMPLE_OFFSET
    for _, point in ipairs({ { x + offset, z }, { x, z + offset } }) do
        sample(point[1], point[2])
        if fieldState.fruitTypeIndex ~= FruitType.UNKNOWN and fieldState.farmlandId == farmlandId then
            return
        end
    end
    sample(x, z)
end

local function installSprayerHook()
    local class = TCPrecisionFarming.getSprayerClass()
    if class == nil or class.tcMissionWorkHookInstalled or class.onUpdateTick == nil or
        class.SPEC_TABLE_NAME == nil then
        return
    end
    local original = class.onUpdateTick
    class.onUpdateTick = function(vehicle, ...)
        original(vehicle, ...)
        TCPrecisionFarming.afterSprayerUpdate(vehicle, vehicle[class.SPEC_TABLE_NAME])
    end
    class.tcMissionWorkHookInstalled = true
end

-- Once per game session (flagged on PF's classes).
function TCPrecisionFarming.install()
    installSprayerHook()
    local class = TCPrecisionFarming.getStatisticClass()
    if class == nil or class.tcJobMissionHookInstalled or class.onUpdateTick == nil or
        class.SPEC_TABLE_NAME == nil then
        return
    end
    local original = class.onUpdateTick
    class.onUpdateTick = function(vehicle, ...)
        original(vehicle, ...)
        TCPrecisionFarming.afterStatisticUpdate(vehicle, vehicle[class.SPEC_TABLE_NAME])
    end
    class.tcJobMissionHookInstalled = true
    TCLog.info("TheContractor: Precision Farming found - job fields count as contract work")
end
