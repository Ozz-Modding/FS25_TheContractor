-- Job progress tracking (019): the single source of truth for "how much of
-- this job's field work is actually done," read straight from density-map
-- state the same way vanilla's AbstractFieldMission/*Mission subclasses do
-- (see Reference/FS25_Lua/missions/field/) — replicated here rather than
-- reusing Mission itself, since our jobs aren't vanilla missions. Decoupled
-- from operator identity by construction: a density-map scan doesn't know or
-- care whether the pixels changed because the player drove the tractor or
-- 020's AI dispatch did.
--
-- Stateless util, not a src/business/ subsystem — nothing here is
-- farm-scoped state that needs persisting; it's a live re-derivable view
-- over field + job data that's already persisted elsewhere (Job.lua's
-- completionPercentage is the field that gets written to, this module is
-- just what keeps it current). Every machine (server and every client)
-- computes it independently and locally from its own synced density-map
-- state, same as vanilla missions do — no event/broadcast needed for the
-- percentage itself.
--
-- Except (032) for job types marked serverMeasured in JobGeneration's
-- JOB_TYPES: tedder/bale (litres of windrow left, against what was spawned
-- at allocation), weed/hoe (weed area left, against what was there at
-- allocation), bale wrap (the spawned bales' wrapping), straw delivery
-- (what's been delivered, 067), fly-tipping (pieces taken to a skip,
-- 075), spilt crop (delivered and the road clear, 106), bales to a
-- farmer's yard (the bales in the drop area, 124), a farmer's load sold
-- (what's delivered, 126) and a farmer's machine refuelled (its tank, 127)
-- are measured against a baseline only the server has
-- (job.workTotal/spawnedBaleIds/requiredLiters/debrisIds),
-- so only the server measures them, and sends the result to clients
-- (TCJobProgressEvent) whenever it moves by a whole percent.

TCJobProgress = {}

-- Mirrors AbstractFieldMission.SQM_PER_PARTITION: large fields get split
-- into partitions and round-robin one partition's worth of scanning per
-- call, so a single poll never stalls the frame on a big field.
TCJobProgress.SQM_PER_PARTITION = 2500

-- How often the tracker below rebuilds its list of active jobs and
-- refreshes the jobs that count objects rather than scanning the field
-- (density-map scans advance every frame). The watchdog, haulage and
-- supplies polls share it.
TCJobProgress.POLL_INTERVAL_MS = 3000

-- jobId -> { completionModifier, completionFilter, isMulti, matchingPixels,
--            fruitTypeIndex, partitions, currentPartitionIndex,
--            fieldPercentageDone, isInitialized, ... }
-- Scan state is keyed by job id, not stored on the job itself — Job.lua
-- deliberately only owns plain serializable state (see its header), and
-- DensityMapModifier/Filter objects are neither serializable nor
-- meaningful across a save/load boundary.
local progressStateByJobId = {}

-- Server-only: jobId -> the whole percentage last sent to clients for a
-- serverMeasured job.
local sentPercentageByJobId = {}

local accumulatedMs = 0

-- Ground-type modifier (cultivate/plow): filters FieldDensityMap.GROUND_TYPE
-- between/at the given value(s). maxValue == nil means an EQUAL filter
-- instead of BETWEEN.
local function createGroundTypeModifier(minValue, maxValue)
    local mapId, firstChannel, numChannels = g_currentMission.fieldGroundSystem:getDensityMapData(FieldDensityMap
        .GROUND_TYPE)
    local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)

    if maxValue ~= nil then
        filter:setValueCompareParams(DensityValueCompareType.BETWEEN, minValue, maxValue)
    else
        filter:setValueCompareParams(DensityValueCompareType.EQUAL, minValue)
    end

    return modifier, filter
end

-- Mirrors CultivateMission:createModifier — ground type between
-- STUBBLE_TILLAGE and SEEDBED counts as cultivated.
local function createCultivateModifier()
    local minValue = FieldGroundType.getValueByType(FieldGroundType.STUBBLE_TILLAGE)
    local maxValue = FieldGroundType.getValueByType(FieldGroundType.SEEDBED)
    return createGroundTypeModifier(minValue, maxValue)
end

-- Mirrors PlowMission:createModifier — ground type at exactly PLOWED.
-- 286: on a player farm's field that needed ploughing (countsSubsoiling),
-- the top plough level instead: a plough and a subsoiler both set it, but a
-- subsoiler leaves cultivated ground or a seedbed.
local function createPlowModifier(_, job)
    if job.countsSubsoiling then
        local fieldGroundSystem = g_currentMission.fieldGroundSystem
        local mapId, firstChannel, numChannels = fieldGroundSystem:getDensityMapData(FieldDensityMap.PLOW_LEVEL)
        local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
        local filter = DensityMapFilter.new(modifier)
        filter:setValueCompareParams(DensityValueCompareType.EQUAL,
            fieldGroundSystem:getMaxValue(FieldDensityMap.PLOW_LEVEL))
        return modifier, filter
    end
    local plowedValue = FieldGroundType.getValueByType(FieldGroundType.PLOWED)
    return createGroundTypeModifier(plowedValue, nil)
end

-- A fruit plane at exactly one growth state.
local function createFruitStateModifier(fruitTypeIndex, growthState)
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    if fruitType == nil or fruitType.terrainDataPlaneId == nil then
        return nil
    end

    local modifier = DensityMapModifier.new(fruitType.terrainDataPlaneId, fruitType.startStateChannel,
        fruitType.numStateChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)
    filter:setValueCompareParams(DensityValueCompareType.EQUAL, growthState)

    return modifier, filter
end

-- Mirrors SowMission:createModifier, against the fruit locked into `state`
-- by resolveTargetFruitType below. growthState 1 is SowMission's own
-- default (freshly sown, before any real growth tick) — the same value
-- vanilla checks for a completed sow pass. On a player farm's field the
-- crop isn't held from growing (TCJobFieldMask), and the field was bare
-- when the job was made, so the crop at any growth state is the job's.
local function createSowModifier(state, job)
    if job ~= nil and TCFieldAccess.isOnPlayerField(job) then
        local modifier, filter = createFruitStateModifier(state.fruitTypeIndex, 1)
        if filter ~= nil then
            filter:setValueCompareParams(DensityValueCompareType.GREATER, 0)
        end
        return modifier, filter
    end
    return createFruitStateModifier(state.fruitTypeIndex, 1)
end

-- Mirrors MowMission:createModifier — the crop at its cut state.
local function createMowModifier(state)
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(state.fruitTypeIndex)
    if fruitType == nil or fruitType.cutState == nil then
        return nil
    end
    return createFruitStateModifier(state.fruitTypeIndex, fruitType.cutState)
end

-- Mirrors HarvestMission:createModifier — a DensityMapMultiModifier summing
-- every growth state a harvest leaves as done pixels, plus a totalArea pass
-- (growth state > 0) as the denominator. Vanilla's counts the cut states
-- only; ours takes in the harvest transitions' targets too
-- (TheContractorJobGeneration.getHarvestedStates), or a map's crop whose
-- harvest goes to a state not marked cut never moved off 0% (2026-12-20). Deliberately not
-- pulling in HarvestMission:getCompletion's liters-deposited blend: that
-- half depends on a selling station and vehicle fill levels, machinery this
-- ticket doesn't own (job payout is 022's concern) — this only answers "how
-- much of the field has been cut," which is what 021/022/024 actually need
-- to know a worker is stuck or a field is done.
local function createHarvestModifier(state)
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(state.fruitTypeIndex)
    if fruitType == nil or fruitType.terrainDataPlaneId == nil then
        return nil
    end

    local baseModifier = DensityMapModifier.new(fruitType.terrainDataPlaneId, fruitType.startStateChannel,
        fruitType.numStateChannels, g_terrainNode)
    local baseFilter = DensityMapFilter.new(baseModifier)

    local multiModifier = DensityMapMultiModifier.new()
    for cutState in pairs(TheContractorJobGeneration.getHarvestedStates(fruitType)) do
        baseFilter:setValueCompareParams(DensityValueCompareType.EQUAL, cutState)
        multiModifier:addExecuteGet("done", baseModifier, baseFilter)
    end
    baseFilter:setValueCompareParams(DensityValueCompareType.GREATER, 0)
    multiModifier:addExecuteGet("totalArea", baseModifier, baseFilter)

    state.matchingPixels = {}
    state.isMulti = true

    return multiModifier, nil
end

-- Mirrors TedderMission/BaleMission:createModifier — the windrow of the
-- job's fill type lying on the height map. What's left is read as litres
-- (see updateFieldPercentageDone's "remainingLiters").
local function createWindrowModifier(state, job)
    local fillTypeIndex = TCFieldPreparation.getJobWindrowFillType(job)
    local heightType = fillTypeIndex ~= nil and
        g_densityMapHeightManager:getDensityMapHeightTypeByFillTypeIndex(fillTypeIndex) or nil
    if heightType == nil then
        return nil
    end

    local modifier = DensityMapModifier.new(DensityMapHeightUtil.terrainDetailHeightId,
        DensityMapHeightUtil.heightFirstChannel, DensityMapHeightUtil.heightNumChannels)
    local filter = DensityMapFilter.new(DensityMapHeightUtil.terrainDetailHeightId,
        DensityMapHeightUtil.typeFirstChannel, DensityMapHeightUtil.typeNumChannels)
    filter:setValueCompareParams(DensityValueCompareType.EQUAL, heightType.index)

    state.minValidLiters = g_densityMapHeightManager:getMinValidLiterValue(fillTypeIndex)
    return modifier, filter
end

-- After FertilizeMission:createModifier — the spray level one up from
-- where the job started (FertilizeMission.tryGenerateMission's target),
-- or higher: vanilla's counts that level alone, but a pass can raise it
-- more than one (FSDensityMapUtil.updateFertilizerArea adds one per unit
-- of sprayAmount, which Precision Farming's rate control sets), and the
-- field was set to the start level when the job was allocated, so
-- anything above it is the job's.
local function createFertilizeModifier(state, job)
    if job.startState == nil then
        return nil
    end
    local fieldGroundSystem = g_currentMission.fieldGroundSystem
    local mapId, firstChannel, numChannels = fieldGroundSystem:getDensityMapData(FieldDensityMap.SPRAY_LEVEL)
    local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)
    local target = job.startState + 1
    local maxValue = fieldGroundSystem.getMaxValue ~= nil and fieldGroundSystem:getMaxValue(FieldDensityMap.SPRAY_LEVEL)
        or nil
    if maxValue ~= nil and maxValue > target then
        filter:setValueCompareParams(DensityValueCompareType.BETWEEN, target, maxValue)
    else
        filter:setValueCompareParams(DensityValueCompareType.EQUAL, target)
    end
    return modifier, filter
end

-- 149: limed ground, at the lime level spreading sets
-- (FSDensityMapUtil.updateLimeArea).
local function createLimeModifier()
    local fieldGroundSystem = g_currentMission.fieldGroundSystem
    local mapId, firstChannel, numChannels = fieldGroundSystem:getDensityMapData(FieldDensityMap.LIME_LEVEL)
    local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)
    filter:setValueCompareParams(DensityValueCompareType.EQUAL, fieldGroundSystem:getMaxValue(FieldDensityMap.LIME_LEVEL))
    return modifier, filter
end

-- 209: rolled ground, the roller level a roller leaves (0,
-- FSDensityMapUtil.updateRollerArea). Field preparation sets it to its top
-- over the whole field first. Measured, as mulch is, against the rolled
-- ground plus the job's crop still to roll (needing rolling, at the growth
-- state a roller works: ROLLING_GROWTH_STATE), not the whole field: a
-- roller clears the level only where there's crop at that state, so ground
-- with none (Precision Farming's tramlines) could never be rolled, and a
-- field rolled end to end stuck short of done (2026-12-19, at 88%).
local function createRollModifier(state)
    local fieldGroundSystem = g_currentMission.fieldGroundSystem
    local mapId, firstChannel, numChannels = fieldGroundSystem:getDensityMapData(FieldDensityMap.ROLLER_LEVEL)
    local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)
    filter:setValueCompareParams(DensityValueCompareType.EQUAL, 0)

    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(state.fruitTypeIndex)
    if fruitType == nil or fruitType.terrainDataPlaneId == nil then
        return nil
    end
    local remainingModifier = DensityMapModifier.new(fruitType.terrainDataPlaneId, fruitType.startStateChannel,
        fruitType.numStateChannels, g_terrainNode)
    local rollable = DensityMapFilter.new(remainingModifier)
    rollable:setValueCompareParams(DensityValueCompareType.EQUAL, TheContractorJobGeneration.ROLLING_GROWTH_STATE)
    local notRolled = DensityMapFilter.new(modifier)
    notRolled:setValueCompareParams(DensityValueCompareType.GREATER, 0)
    state.remainingModifier = remainingModifier
    state.remainingFilters = { rollable, notRolled }
    return modifier, filter
end

-- 209: mulched ground, where a mulcher has raised the stubble-shred level
-- (FSDensityMapUtil.updateMulcherArea). Field preparation sets it to 0
-- over the whole field first. Measured against the mulched ground plus the
-- job's crop still to mulch (what a mulcher works: growth state 2 to its
-- cut state, not yet at its mulched state), not the whole field: a mulcher
-- raises the level only where there's crop, so ground with none (Precision
-- Farming's tramlines) never counted, and a field mulched end to end
-- stopped short of done.
local function createMulchModifier(state)
    local fieldGroundSystem = g_currentMission.fieldGroundSystem
    local mapId, firstChannel, numChannels = fieldGroundSystem:getDensityMapData(FieldDensityMap.STUBBLE_SHRED_LEVEL)
    local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)
    filter:setValueCompareParams(DensityValueCompareType.GREATER, 0)

    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(state.fruitTypeIndex)
    if fruitType == nil or fruitType.terrainDataPlaneId == nil or fruitType.cutState == nil then
        return nil
    end
    local remainingModifier = DensityMapModifier.new(fruitType.terrainDataPlaneId, fruitType.startStateChannel,
        fruitType.numStateChannels, g_terrainNode)
    local mulchable = DensityMapFilter.new(remainingModifier)
    mulchable:setValueCompareParams(DensityValueCompareType.BETWEEN, 2, fruitType.cutState)
    local notMulched = DensityMapFilter.new(remainingModifier)
    notMulched:setValueCompareParams(DensityValueCompareType.NOTEQUAL, fruitType.mulchedState or 0)
    state.remainingModifier = remainingModifier
    state.remainingFilters = { mulchable, notMulched }
    return modifier, filter
end

-- Mirrors HerbicideMission:createModifier — the weed state herbicide turns
-- the starting weeds into (the weed system's herbicide replacements), over
-- all weeded area.
local function createHerbicideModifier(state, job)
    if job.startState == nil then
        return nil
    end
    local replacements = g_currentMission.weedSystem:getHerbicideReplacements().weed.replacements
    local targetState = replacements[job.startState]
    if targetState == nil or targetState == 0 then
        return nil
    end

    local mapId, firstChannel, numChannels = g_currentMission.weedSystem:getDensityMapData()
    local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)

    local multiModifier = DensityMapMultiModifier.new()
    filter:setValueCompareParams(DensityValueCompareType.EQUAL, targetState)
    multiModifier:addExecuteGet("done", modifier, filter)
    filter:setValueCompareParams(DensityValueCompareType.GREATER, 0)
    multiModifier:addExecuteGet("totalArea", modifier, filter)

    state.matchingPixels = {}
    state.isMulti = true

    return multiModifier, nil
end

-- Mirrors WeedMission/HoeMission:createModifier — weeds still standing.
-- What's left is read against the weed area at the start (see
-- updateFieldPercentageDone's "remainingArea").
local function createWeedModifier()
    local mapId, firstChannel, numChannels = g_currentMission.weedSystem:getDensityMapData()
    local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)
    filter:setValueCompareParams(DensityValueCompareType.GREATER, 0)
    return modifier, filter
end

-- Mirrors StonePickMission:createModifier — picked stone area within the
-- stone mask, less the unmasked area (StonePickMission:
-- getPartitionCompletion, see getPartitionCompletion below).
local function createStonePickModifier(state)
    local mapId, firstChannel, numChannels = g_currentMission.stoneSystem:getDensityMapData()
    local _, maxValue = g_currentMission.stoneSystem:getMinMaxValues()

    local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)
    filter:setValueCompareParams(DensityValueCompareType.NOTEQUAL, maxValue)
    local maskedFilter = DensityMapFilter.new(modifier)
    maskedFilter:setValueCompareParams(DensityValueCompareType.GREATER, 0)

    local unmaskedModifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local unmaskedFilter = DensityMapFilter.new(unmaskedModifier)
    unmaskedFilter:setValueCompareParams(DensityValueCompareType.EQUAL, 0)

    state.maskedFilter = maskedFilter
    state.unmaskedModifier = unmaskedModifier
    state.unmaskedFilter = unmaskedFilter

    return modifier, filter
end

-- Bale wrap (server-only, see file header) — BaleWrapMission:getCompletion:
-- the spawned bales' average wrapping, only counting as done once every
-- one is fully wrapped and back on the ground. A spawned bale that's gone
-- (sold, destroyed) counts as unwrapped, against the number laid out.
local function getBaleWrapCompletion(job)
    if job.workTotal == nil or job.workTotal <= 0 then
        return 0
    end

    local wrapSum = 0
    local allDropped = true
    local count = 0
    for _, uniqueId in ipairs(job.spawnedBaleIds) do
        local bale = g_currentMission.itemSystem:getItemByUniqueId(uniqueId)
        if bale ~= nil then
            count = count + 1
            wrapSum = wrapSum + (bale.wrappingState or 0)
            if bale:getIsMounted() then
                allDropped = false
            end
        end
    end

    local wrapped = wrapSum / job.workTotal
    if wrapped >= 1 and count >= job.workTotal and allDropped then
        return 1
    end
    return math.min(0.99, wrapped * 0.99)
end

-- Straw delivery (067, server-only like the rest of TCHaulage's delivery
-- state): there's no field work, so the job is as done as its delivery.
local function getDeliveryCompletion(job)
    if job.requiredLiters <= 0 then
        return 0
    end
    return math.min(1, job.deliveredLiters / job.requiredLiters)
end

-- Fly-tipping (075, server-only): the pieces taken to a skip, against those
-- plus the ones still lying about. A piece gone some other way drops out of
-- the total, so the job can't get stuck short of done.
local function getFlyTippingCompletion(job)
    local remaining = 0
    for _, uniqueId in ipairs(job.debrisIds) do
        if g_currentMission.itemSystem:getItemByUniqueId(uniqueId) ~= nil then
            remaining = remaining + 1
        end
    end
    local total = job.debrisDisposed + remaining
    if total <= 0 then
        return 0
    end
    return job.debrisDisposed / total
end

-- One entry per job type (JobGeneration.JOB_TYPES):
--   createModifier(state, job)  builds the scan's modifier/filter
--   fruitTypeSource  a target fruit type has to be resolved first, and
--                    from where: sow reads the field's planned fruit,
--                    harvest/mow whatever's actually standing there. Job.lua
--                    doesn't carry a fruitTypeIndex of its own for sow, so
--                    this reads the live field instead and locks the result
--                    the first time a given job is scanned — the same "fixed
--                    at creation" behaviour vanilla's SowMission/
--                    HarvestMission get for free by storing fruitTypeIndex
--                    on the mission object.
--   measure          how the scan turns into a fraction done: "area" (the
--                    default - matching area over the field's), or against
--                    job.workTotal, "remainingLiters" (windrow left) or
--                    "remainingArea" (weeds left)
--   getCompletion(job)  a measure that isn't a density-map scan at all
--   adjust(job, fieldFraction)  the scan's fraction is only part of the
--                    job: this turns it into the job's completion
-- 271, 272: a farmer's machines, each left where it goes.
local TRANSPORT_HANDLER = { getCompletion = function(job)
    return TheContractorTransport.getCompletion(job)
end }

local JOB_TYPE_HANDLERS = {
    cultivate = { createModifier = createCultivateModifier },
    plow = { createModifier = createPlowModifier },
    sow = { createModifier = createSowModifier, fruitTypeSource = "planned" },
    harvest = { createModifier = createHarvestModifier, fruitTypeSource = "current" },
    mow = { createModifier = createMowModifier, fruitTypeSource = "current" },
    tedder = { createModifier = createWindrowModifier, measure = "remainingLiters" },
    bale = { createModifier = createWindrowModifier, measure = "remainingLiters" },
    baleWrap = { getCompletion = getBaleWrapCompletion },
    strawDelivery = { getCompletion = getDeliveryCompletion },
    flyTipping = { getCompletion = getFlyTippingCompletion },
    flyTippingRoadside = { getCompletion = getFlyTippingCompletion },
    -- 107: the road clear of the fallen tree.
    fallenTree = { getCompletion = function(job)
        return TheContractorFallenTree.getJobCompletion(job)
    end },
    -- 106: delivered, and the road clear.
    spillRecovery = { getCompletion = function(job)
        return TheContractorCropSpill.getCompletion(job)
    end },
    -- 124: the bales in the farmer's drop area.
    yardBales = { getCompletion = function(job)
        return TheContractorYardBales.getCompletion(job)
    end },
    -- 279: bales bought from a farmer, fetched (BaleSales finishes it).
    collectBales = { getCompletion = function(job)
        return TheContractorYardBales.getCompletion(job)
    end },
    -- 126: a farmer's load, at the selling point.
    yardHaul = { getCompletion = function(job)
        return TheContractorYardHaul.getCompletion(job)
    end },
    -- 237: a farmer's pallets, at the selling point.
    yardPallets = { getCompletion = function(job)
        return TheContractorYardPallets.getCompletion(job)
    end },
    -- 254: a farmer's animals, sold, and their trailer back.
    yardAnimals = { getCompletion = function(job)
        return TheContractorYardAnimals.getCompletion(job)
    end },
    machineDelivery = TRANSPORT_HANDLER,
    machineCollection = TRANSPORT_HANDLER,
    machineExchange = TRANSPORT_HANDLER,
    -- 273: a farmer's building materials, put down in their yard.
    materialDelivery = TRANSPORT_HANDLER,
    -- 127: a farmer's machine, filled to the target share of its tank.
    emergencyRefuel = { getCompletion = function(job)
        return TheContractorEmergencyRefuel.getCompletion(job)
    end },
    -- 222: the council's verges, cut.
    roadsideVerge = { getCompletion = function(job)
        return TheContractorRoadsideVerges.getJobCompletion(job)
    end },
    -- 278: the council's roads, salted.
    roadSalting = { getCompletion = function(job)
        return TheContractorRoadSalting.getJobCompletion(job)
    end },
    -- 152: an auction lot, inspected in ADS.
    lotInspection = { getCompletion = function(job)
        return TCLotInspections.getCompletion(job)
    end },
    fertilize = { createModifier = createFertilizeModifier },
    herbicide = { createModifier = createHerbicideModifier },
    weed = { createModifier = createWeedModifier, measure = "remainingArea" },
    hoe = { createModifier = createWeedModifier, measure = "remainingArea" },
    stonePick = { createModifier = createStonePickModifier },
    lime = { createModifier = createLimeModifier },
    roll = { createModifier = createRollModifier, fruitTypeSource = "current" },
    mulch = { createModifier = createMulchModifier, fruitTypeSource = "current" },
    -- 230: the mow's scan, then the farmer's bunker (TheContractorSilage):
    -- what's in it, its compaction, and done once it's blanketed.
    silage = { createModifier = createMowModifier, fruitTypeSource = "current", adjust = function(job, fieldFraction)
        return TheContractorSilage.getCompletion(job, fieldFraction)
    end },
    -- 275: the same for a crop chopped, whose stubble isn't always its cut
    -- state (green maize's).
    maizeSilage = { createModifier = createHarvestModifier, fruitTypeSource = "current",
        adjust = function(job, fieldFraction)
            return TheContractorSilage.getCompletion(job, fieldFraction)
        end },
}

local function resolveTargetFruitType(field, source)
    if source == "planned" then
        local plannedFruitTypeIndex = field:getPlannedFruitTypeIndex()
        if plannedFruitTypeIndex == nil or plannedFruitTypeIndex == 0 then
            return nil
        end
        return plannedFruitTypeIndex
    end

    local fieldState = field:getFieldState()
    if fieldState == nil or fieldState.fruitTypeIndex == FruitType.UNKNOWN then
        return nil
    end
    return fieldState.fruitTypeIndex
end

-- Builds (and caches) this job's scan state. Returns nil if it can't be
-- built yet (unknown job type, missing field, a fruit-dependent job whose
-- target fruit can't be resolved this soon, or a job measured against a
-- baseline its field preparation hasn't set yet) — callers treat that as
-- "0% for now, try again next poll" rather than an error, since e.g. a
-- freshly-offered sow job may not have a planned fruit type set yet.
local function getOrCreateState(job)
    local cached = progressStateByJobId[job.id]
    if cached ~= nil then
        return cached
    end

    local handler = JOB_TYPE_HANDLERS[job.jobType]
    if handler == nil or handler.createModifier == nil then
        return nil
    end
    if handler.measure ~= nil and job.workTotal == nil then
        return nil
    end

    local field = g_fieldManager:getFieldById(job.fieldId)
    if field == nil then
        return nil
    end

    local state = {
        fieldPercentageDone = 0,
        currentPartitionIndex = 1,
        isInitialized = false,
        measure = handler.measure or "area",
    }

    if handler.fruitTypeSource ~= nil then
        -- A job's own recorded crop wins over the live field state, which
        -- can lag behind TCFieldPreparation's forced update for a moment
        -- (harvest), and is the crop the player was told to sow (sow).
        local fruitTypeIndex = job:getFruitTypeIndex()
        if fruitTypeIndex == nil then
            fruitTypeIndex = resolveTargetFruitType(field, handler.fruitTypeSource)
        end
        if fruitTypeIndex == nil then
            return nil
        end
        state.fruitTypeIndex = fruitTypeIndex
    end

    local modifier, filter = handler.createModifier(state, job)
    if modifier == nil then
        return nil
    end

    state.completionModifier = modifier
    state.completionFilter = filter

    progressStateByJobId[job.id] = state
    return state
end

-- Mirrors AbstractFieldMission:initializeModifier — splits the field's
-- polygon-clipped Z range into SQM_PER_PARTITION-sized bands so
-- getPartitionCompletion can scan one band at a time.
local function initializePartitions(state, field)
    field:getDensityMapPolygon():applyToModifier(state.completionModifier)
    if state.unmaskedModifier ~= nil then
        field:getDensityMapPolygon():applyToModifier(state.unmaskedModifier)
    end
    if state.remainingModifier ~= nil then
        field:getDensityMapPolygon():applyToModifier(state.remainingModifier)
    end
    state.partitions = {}

    local minZ, maxZ = state.completionModifier:getPolygonMinMaxZ()
    if minZ == nil then
        table.insert(state.partitions, { wasCalculated = false, sumPixels = 0, area = 0, totalArea = 0 })
        return
    end

    local numPartitions = math.max(1, math.ceil(MathUtil.haToSqm(field:getAreaHa()) / TCJobProgress.SQM_PER_PARTITION))
    local regionPerPartition = (maxZ - minZ) / numPartitions
    local currentMinZ = minZ

    -- Each band's rounded up to a whole row, so on a shallow field the
    -- rows can run out before numPartitions: stop there, as vanilla does,
    -- rather than add empty bands.
    for i = 1, numPartitions do
        local currentMaxZ = i == numPartitions and maxZ or math.min(math.ceil(currentMinZ + regionPerPartition), maxZ)
        table.insert(state.partitions, {
            wasCalculated = false,
            sumPixels = 0,
            area = 0,
            totalArea = 0,
            minZ = currentMinZ,
            maxZ = currentMaxZ,
        })
        currentMinZ = currentMaxZ
        if currentMinZ >= maxZ then
            break
        end
    end
end

local function setPartitionRegion(state, partitionIndex)
    if #state.partitions ~= 1 then
        local partition = state.partitions[partitionIndex]
        state.completionModifier:setPolygonClipRegion(partition.minZ, partition.maxZ)
        if state.unmaskedModifier ~= nil then
            state.unmaskedModifier:setPolygonClipRegion(partition.minZ, partition.maxZ)
        end
        if state.remainingModifier ~= nil then
            state.remainingModifier:setPolygonClipRegion(partition.minZ, partition.maxZ)
        end
    end
end

-- Mirrors AbstractFieldMission:getPartitionCompletion, with HarvestMission/
-- HerbicideMission's override folded in for the multi-modifier case,
-- StonePickMission's for the stone mask and roll and mulch's work left (209). Returns sumPixels, area,
-- totalArea.
local function getPartitionCompletion(state, partitionIndex)
    setPartitionRegion(state, partitionIndex)

    if state.isMulti then
        state.completionModifier:resetStats()
        state.completionModifier:execute(nil, state.matchingPixels, nil)
        return 0, state.matchingPixels.done, state.matchingPixels.totalArea
    end

    if state.unmaskedModifier ~= nil then
        local sumPixels, area, totalArea = state.completionModifier:executeGet(state.completionFilter,
            state.maskedFilter)
        local _, unmaskedArea = state.unmaskedModifier:executeGet(state.unmaskedFilter)
        return sumPixels, area, totalArea - unmaskedArea
    end

    -- 209: done against done plus the work still there (roll, mulch), not the
    -- field's whole area.
    if state.remainingModifier ~= nil then
        local sumPixels, area = state.completionModifier:executeGet(state.completionFilter)
        local _, remainingArea = state.remainingModifier:executeGet(state.remainingFilters[1],
            state.remainingFilters[2])
        return sumPixels, area, area + remainingArea
    end

    return state.completionModifier:executeGet(state.completionFilter)
end

-- Mirrors AbstractFieldMission:updateFieldPercentageDone, plus the
-- overrides for measures read against the job's baseline:
--   remainingLiters  TedderMission/BaleMission:getFieldCompletion - 1 minus
--                    the windrow left (sumPixels, in min-valid-litre steps)
--                    over what was spawned
--   remainingArea    WeedMission/HoeMission:updateFieldPercentageDone - 1
--                    minus the weed area left over what there was
-- Less vanilla's fallback of counting every band's whole area as done when
-- the band just read was empty: an empty band (a gap in the field's shape)
-- read the whole field as done for that frame, and a job could complete on
-- it.
local function updateFieldPercentageDone(state, job)
    local sumPixels = 0
    local areaDone = 0
    local areaTotal = 0
    local allCalculated = true

    for _, partition in ipairs(state.partitions) do
        if not partition.wasCalculated then
            allCalculated = false
        end
        sumPixels = sumPixels + partition.sumPixels
        areaDone = areaDone + partition.area
        areaTotal = areaTotal + partition.totalArea
    end

    if not allCalculated then
        return
    end

    if state.measure == "remainingLiters" then
        state.fieldPercentageDone = job.workTotal > 0 and
            math.clamp(1 - sumPixels * state.minValidLiters / job.workTotal, 0, 1) or 0
    elseif state.measure == "remainingArea" then
        state.fieldPercentageDone = job.workTotal > 0 and math.clamp(1 - areaDone / job.workTotal, 0, 1) or 0
    else
        state.fieldPercentageDone = areaTotal > 0 and (areaDone / areaTotal) or 0
    end
end

-- Public entry point: advances one partition of this job's scan and returns
-- its current completion fraction (0-1). Cheap enough to call every frame
-- (see update() below), since only one partition's worth of density-map
-- reads happens per call. Returns 0 for a
-- job whose scan state can't be built yet (see getOrCreateState).
local getFieldCompletion

function TCJobProgress.getCompletion(job)
    local handler = JOB_TYPE_HANDLERS[job.jobType]
    if handler ~= nil and handler.getCompletion ~= nil then
        return handler.getCompletion(job)
    end
    local fraction = getFieldCompletion(job)
    if handler ~= nil and handler.adjust ~= nil then
        return handler.adjust(job, fraction)
    end
    return fraction
end

-- The density-map scan's part (getCompletion above).
getFieldCompletion = function(job)

    if TCFieldPreparation.isPreparing(job) then
        return 0
    end

    local state = getOrCreateState(job)
    if state == nil then
        return 0
    end

    if not state.isInitialized then
        local field = g_fieldManager:getFieldById(job.fieldId)
        if field == nil then
            return 0
        end
        initializePartitions(state, field)
        state.isInitialized = true
    end

    local sumPixels, area, totalArea = getPartitionCompletion(state, state.currentPartitionIndex)
    if area ~= nil then
        local partition = state.partitions[state.currentPartitionIndex]
        partition.wasCalculated = true
        partition.sumPixels = sumPixels or 0
        partition.area = area
        partition.totalArea = totalArea
    end

    updateFieldPercentageDone(state, job)

    state.currentPartitionIndex = state.currentPartitionIndex + 1
    if state.currentPartitionIndex > #state.partitions then
        state.currentPartitionIndex = 1
    end

    -- Headroom like AbstractFieldMission:getCompletion's SUCCESS_FACTOR
    -- (100% coverage is never actually reachable pixel-for-pixel), clamped
    -- so a job can't report over 100% once it clears that bar.
    return math.min(1, state.fieldPercentageDone / TCJobProgress.getSuccessFactor())
end

-- The share of a field that counts as all of it: the fieldWorkDone
-- setting (synced, so every machine agrees), or vanilla's SUCCESS_FACTOR
-- before the settings exist.
function TCJobProgress.getSuccessFactor()
    local tc = g_currentMission.TheContractor
    local settings = tc ~= nil and tc.Settings or nil
    if settings ~= nil and settings:get("fieldWorkDone") ~= nil then
        return settings:getFieldWorkDoneFactor()
    end
    return AbstractMission.SUCCESS_FACTOR
end

-- Drops cached scan state for a job. Callers don't have to call this
-- themselves for the normal allocated/in_progress -> terminal path — see
-- update() below, which purges anything no longer in that pair of states
-- every poll — but it's exposed for anything (022/024, or a job being
-- deleted outright) that wants a job's scan state gone immediately.
function TCJobProgress.clearJob(jobId)
    progressStateByJobId[jobId] = nil
    sentPercentageByJobId[jobId] = nil
end

local function isServerMeasured(job)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    return jobDef ~= nil and jobDef.serverMeasured == true
end

-- Keeps one job's completionPercentage current - measured locally, except
-- a serverMeasured job on a client, which waits for the server's reading
-- (TCJobProgressEvent). The server sends that whenever the whole percent
-- changes.
local function refreshJob(job, isServer)
    local serverMeasured = isServerMeasured(job)
    if serverMeasured and not isServer then
        return
    end

    job.completionPercentage = TCJobProgress.getCompletion(job) * 100

    if serverMeasured and g_server ~= nil then
        local whole = math.floor(job.completionPercentage)
        if sentPercentageByJobId[job.id] ~= whole then
            sentPercentageByJobId[job.id] = whole
            g_server:broadcastEvent(TCJobProgressEvent.new(job.farmId, job.id, job.completionPercentage))
        end
    end
end

-- Background tracker, on whichever machine this runs on, for every farm's
-- allocated/in_progress jobs. No server/client gating needed: density-map
-- state is already simulation-replicated, so every machine derives the same
-- answer locally, same as vanilla AbstractFieldMission's own per-machine
-- update() (bar serverMeasured jobs, see refreshJob). Runs for every farm
-- rather than just the local player's, since the server needs accurate
-- completionPercentage for all farms' missed-job checks (Jobs.lua's
-- missJob), not just whichever farm happens to be local on the server
-- machine.
--
-- A density-map scan only reads one partition per call, so it has to run
-- often: a scan job moves on a partition every frame, like vanilla's
-- missions do every tick (AbstractMission:updateTick), or a 10 ha field's
-- 40 partitions would take two minutes to come round. Every POLL_INTERVAL_MS
-- the list of active jobs is rebuilt (so the per-frame pass makes no
-- garbage), jobs with their own getCompletion (counting bales, pieces or
-- deliveries) are refreshed, and scan state for anything no longer active
-- is dropped.
local scanJobs = {}

local function isActive(job)
    return job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS
end

local function isScanJob(job)
    local handler = JOB_TYPE_HANDLERS[job.jobType]
    return handler == nil or handler.getCompletion == nil
end

local function refreshActiveJobs()
    scanJobs = {}
    local tc = g_currentMission.TheContractor
    if tc == nil or tc.Jobs == nil then
        return
    end

    local isServer = g_currentMission:getIsServer()
    local activeJobIds = {}

    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(tc.Jobs:getAllJobs(farm.farmId)) do
            if isActive(job) then
                activeJobIds[job.id] = true
                if isScanJob(job) then
                    table.insert(scanJobs, job)
                else
                    refreshJob(job, isServer)
                end
            end
        end
    end

    -- Purge scan state for anything that's no longer being tracked (job
    -- completed/declined/missed, or an id that simply stopped showing up)
    -- so a long save doesn't accumulate DensityMapModifier objects forever.
    for jobId in pairs(progressStateByJobId) do
        if not activeJobIds[jobId] then
            progressStateByJobId[jobId] = nil
        end
    end
    for jobId in pairs(sentPercentageByJobId) do
        if not activeJobIds[jobId] then
            sentPercentageByJobId[jobId] = nil
        end
    end
end

-- Called from TheContractor:update(dt) every frame.
function TCJobProgress.update(dt)
    accumulatedMs = accumulatedMs + dt
    if accumulatedMs >= TCJobProgress.POLL_INTERVAL_MS then
        accumulatedMs = 0
        refreshActiveJobs()
    end

    local isServer = g_currentMission:getIsServer()
    for _, job in ipairs(scanJobs) do
        -- A job that's finished since the list was built is left as it is.
        if isActive(job) then
            refreshJob(job, isServer)
        end
    end
end
