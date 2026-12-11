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

TCPrecisionFarming = {}

TCPrecisionFarming.MOD_NAME = "FS25_precisionFarming"

-- What a machine on a job's field has as its PF mission.
TCPrecisionFarming.JOB_MISSION = { isTheContractorJob = true }

-- PF's statistic specialization class, or nil without PF.
function TCPrecisionFarming.getStatisticClass()
    local env = TheContractorDrivers.getModEnv(TCPrecisionFarming.MOD_NAME)
    return env ~= nil and env.PrecisionFarmingStatistic or nil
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
    if TCFieldAccess.isJobSiteAt(vehicle:getActiveFarm(), x, z, nil, true) then
        spec.mission = TCPrecisionFarming.JOB_MISSION
    end
end

-- Once per game session (flagged on PF's class).
function TCPrecisionFarming.install()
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
