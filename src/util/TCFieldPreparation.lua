-- Forces a job's field into a state its job can actually be worked from,
-- the moment the job is allocated (018) - whoever's operating. A job we've
-- offered MUST be doable: fields move on between offer and allocation
-- (NPC fieldwork, growth, the player's own changes), and a field that
-- already looks "done" for the job's type would otherwise read as 100%
-- complete on 019's very first progress scan and pay out for nothing.
--
-- Same FieldUpdateTask shapes vanilla's own FieldManager NPC actions and
-- field missions use (FieldManager:plowField/cultivateField/sowField,
-- AbstractFieldMission:getFieldPreparingTask and each mission type's
-- override), just aimed at the state *before* the job's work rather than
-- after it. Applied immediately (addFieldUpdateTask's `immediate` path),
-- not queued across frames, so there's no window where a progress scan
-- could read the old state. Density-map changes are replicated to clients
-- by the engine itself.
--
-- Some job types (032) need more than a field state to work on, and get it
-- the way vanilla's own missions do: tedding and baling need a cut crop
-- lying in windrows (TedderMission/BaleMission spawn one along a field
-- course), bale wrapping needs bales (BaleWrapMission spawns them), and so
-- does a straw delivery (067), straw ones. That spawning runs over several
-- frames (FieldCourseIterator), so those jobs' baseline (job.workTotal -
-- what TCJobProgress measures them against) is
-- only set once it's finished; a save that lands mid-spawn prepares the
-- field again on the next load (resumeAfterLoad).

TCFieldPreparation = {}

-- Ground state a job type's work starts from, on a field that's moved on
-- since the offer (208: one that can still be worked is left as it's
-- found, isUsableAsFound) - chosen so none of them already satisfy
-- TCJobProgress's "done" filter for that job type:
--   plow       harvested stubble (not PLOWED)
--   cultivate  plowed (outside STUBBLE_TILLAGE..SEEDBED)
--   sow        cultivated, nothing growing
TCFieldPreparation.GROUND_TYPE_BY_JOB_TYPE = {
    plow = FieldGroundType.STUBBLE_TILLAGE,
    cultivate = FieldGroundType.PLOWED,
    sow = FieldGroundType.CULTIVATED,
}

-- Stone pick: StonePickMission's own stoneValue for the stones it lays.
TCFieldPreparation.STONE_LEVEL = 3

-- Windrow/bale layout along the field course - BaleMission's (9 m, or 12 m
-- over 6 ha, 2 headlands) and BaleWrapMission's (8 m, 2 headlands).
TCFieldPreparation.WINDROW_COURSE_WIDTH = 9
TCFieldPreparation.WINDROW_COURSE_WIDTH_LARGE = 12
TCFieldPreparation.WINDROW_COURSE_LARGE_FIELD_HA = 6
TCFieldPreparation.BALE_COURSE_WIDTH = 8
TCFieldPreparation.COURSE_HEADLANDS = 2

-- Bale wrap: the bale vanilla falls back to when the job's wrapper tells
-- us nothing (BaleWrapMission.tryGenerateMission's round option).
TCFieldPreparation.DEFAULT_WRAP_BALE = { isRoundbale = true, width = 1.2, height = 0, length = 0, diameter = 1.5 }

-- Straw delivery (067): the straw bale it lays out - the same round size,
-- else any round straw bale the map has, else any square one.
TCFieldPreparation.STRAW_BALE = { isRoundbale = true, width = 1.2, diameter = 1.5 }

-- jobId -> token of the spawn running for that job (see startSpawn)
local spawningJobIds = {}
local hasResumedAfterLoad = false
-- Server-only: bale -> baler for a job's bales that were still inside a
-- baler when its crop was cleared up, deleted as soon as the baler drops
-- them (removeBaledCrop). Not saved: a bale held through a save and a
-- load is the player's.
local balesToDeleteOnDrop = {}

function TCFieldPreparation.reset()
    spawningJobIds = {}
    hasResumedAfterLoad = false
    balesToDeleteOnDrop = {}
end

local function getJobDef(job)
    return TheContractorJobGeneration.JOB_TYPES[job.jobType]
end

-- The whole field's state, as vanilla missions change it: edit the field's
-- own FieldState, then write all of it back over the field.
local function applyFieldState(field, fieldState)
    local task = fieldState:createFieldUpdateTask()
    task:setField(field)
    task:setGroundAngle(field:getAngle())
    task:clearHeight()
    g_fieldManager:addFieldUpdateTask(task, true)
end

-- The growth state a crop is stood at to be cut: its first harvestable one
-- at its best yield (the foliage's yieldScale). Most crops give the same at
-- each, but grass can be cut a stage early for half (its greenMiddle), so
-- the first alone would halve what a mow gives, and leave a silage job
-- (230), whose target is from the full yield, never able to be done.
function TCFieldPreparation.getStandingGrowthState(fruitType)
    local first = fruitType:getMinHarvestingGrowthState()
    if fruitType.getYieldScale == nil or fruitType.maxHarvestingGrowthState == nil then
        return first
    end
    local best, bestScale = first, fruitType:getYieldScale(first)
    for state = first + 1, fruitType.maxHarvestingGrowthState do
        local scale = fruitType:getYieldScale(state)
        if fruitType:getIsHarvestReady(state) and scale > bestScale then
            best, bestScale = state, scale
        end
    end
    return best
end

-- A standing crop, ready to be cut (harvest, mow, silage).
local function prepareStandingCrop(job, field)
    local fruitTypeIndex = job:getFruitTypeIndex()
    local fruitType = fruitTypeIndex ~= nil and g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex) or nil
    if fruitType == nil then
        TCLog.warning("TheContractor: job %d has no resolvable crop, can't prepare field %d", job.id, job.fieldId)
        return false
    end

    local task = FieldUpdateTask.new()
    task:setField(field)
    task:setWeedState(0)
    task:setGroundAngle(field:getAngle())
    task:clearHeight()
    -- 275: a crop to be chopped stands green, at its forage stage.
    local jobDef = getJobDef(job)
    local growthState = jobDef ~= nil and jobDef.forageHarvest and
        TheContractorJobGeneration.getForageGrowthState(fruitType) or
        TCFieldPreparation.getStandingGrowthState(fruitType)
    task:setFruit(fruitTypeIndex, growthState)
    task:setGroundType(fruitType:getDefaultSowingGroundType())
    g_fieldManager:addFieldUpdateTask(task, true)
    return true
end

-- 208: a plough, cultivate or sow job's field is left as it's found when
-- at most this share of it is already done for the job (or, for a sow,
-- has a crop on it or ground a seeder won't take). Progress (019) is the
-- share of the field that looks done, not measured from where the job
-- started, so whatever's done already is paid for without being worked.
TCFieldPreparation.AS_FOUND_MAX_SHARE = 0.02

-- 208: the share (0-1) of the field's pixels on a density map whose value
-- passes a compare, read over the whole field at once. nil for a field
-- with no pixels.
function TCFieldPreparation.measureShare(field, mapId, firstChannel, numChannels, compareType, value1, value2)
    local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)
    if value2 ~= nil then
        filter:setValueCompareParams(compareType, value1, value2)
    else
        filter:setValueCompareParams(compareType, value1)
    end
    field:getDensityMapPolygon():applyToModifier(modifier)
    local _, area, totalArea = modifier:executeGet(filter)
    if totalArea == nil or totalArea <= 0 then
        return nil
    end
    return (area or 0) / totalArea
end

-- 208: the share of the field whose ground type value is from firstValue
-- to lastValue.
function TCFieldPreparation.measureGroundShare(field, firstValue, lastValue)
    local mapId, firstChannel, numChannels = g_currentMission.fieldGroundSystem:getDensityMapData(
        FieldDensityMap.GROUND_TYPE)
    return TCFieldPreparation.measureShare(field, mapId, firstChannel, numChannels, DensityValueCompareType.BETWEEN,
        firstValue, lastValue)
end

-- 286: the share (0-1) of the field at its top plough level, which ploughing
-- and subsoiling both set and a harvest lowers. nil if the game has none.
function TCFieldPreparation.measurePlowedLevelShare(field)
    if Platform.gameplay.usePlowCounter ~= true then
        return nil
    end
    local fieldGroundSystem = g_currentMission.fieldGroundSystem
    local mapId, firstChannel, numChannels = fieldGroundSystem:getDensityMapData(FieldDensityMap.PLOW_LEVEL)
    return TCFieldPreparation.measureShare(field, mapId, firstChannel, numChannels, DensityValueCompareType.EQUAL,
        fieldGroundSystem:getMaxValue(FieldDensityMap.PLOW_LEVEL))
end

-- 286: whether a subsoiler does this job as well as a plough: a plough job
-- on a player farm's field (JOB_TYPES' ownFieldSubsoil) that needs
-- ploughing. One whose plough level is full already would be done before
-- it's started, so there only ploughed ground counts. Fixed at allocation
-- (job.countsSubsoiling); before it, read from the field as it is.
function TCFieldPreparation.canSubsoil(job)
    if job.countsSubsoiling ~= nil then
        return job.countsSubsoiling
    end
    local jobDef = getJobDef(job)
    if jobDef == nil or not jobDef.ownFieldSubsoil or not TCFieldAccess.isOnPlayerField(job) then
        return false
    end
    local field = g_fieldManager:getFieldById(job.fieldId)
    local share = field ~= nil and TCFieldPreparation.measurePlowedLevelShare(field) or nil
    return share ~= nil and share < TCJobProgress.getSuccessFactor()
end

-- 286: fixes canSubsoil's answer on a plough job on a player farm's field
-- as it's allocated. Server. Kept on a resumed allocation, whose field may
-- be part worked; one from a save before this had none yet.
function TCFieldPreparation.recordSubsoiling(job)
    local jobDef = getJobDef(job)
    if jobDef == nil or not jobDef.ownFieldSubsoil or not TCFieldAccess.isOnPlayerField(job) or
            job.countsSubsoiling ~= nil then
        return
    end
    job.countsSubsoiling = TCFieldPreparation.canSubsoil(job)
    TCLog.info("TheContractor: job %d is measured by %s", job.id,
        job.countsSubsoiling and "its plough level (a subsoiler counts)" or "its ploughed ground")
end

-- 208: the share of the field with any crop on it, at any state (withered
-- and cut ones too): each fruit density plane read once.
function TCFieldPreparation.measureCropShare(field)
    local share = 0
    local seen = {}
    for _, fruitType in pairs(g_fruitTypeManager:getFruitTypes()) do
        local planeId = fruitType.terrainDataPlaneId
        local key = planeId ~= nil and (tostring(planeId) .. ":" .. tostring(fruitType.startStateChannel)) or nil
        if key ~= nil and not seen[key] then
            seen[key] = true
            local planeShare = TCFieldPreparation.measureShare(field, planeId, fruitType.startStateChannel,
                fruitType.numStateChannels, DensityValueCompareType.GREATER, 0)
            if planeShare == nil then
                return nil
            end
            share = share + planeShare
        end
    end
    return math.min(share, 1)
end

-- 208: the ground type values a job type's work leaves (JOB_TYPES
-- doneGroundTypes, which TCJobProgress counts as done): lowest, highest,
-- and each name with its value. nil for a type with none.
function TCFieldPreparation.getDoneGroundValues(jobDef)
    if jobDef == nil or jobDef.doneGroundTypes == nil then
        return nil
    end
    local firstValue, lastValue = nil, nil
    local values = {}
    for _, name in ipairs(jobDef.doneGroundTypes) do
        local groundType = FieldGroundType[name]
        local value = groundType ~= nil and FieldGroundType.getValueByType(groundType) or nil
        if value ~= nil then
            table.insert(values, { name = name, groundType = groundType, value = value })
            firstValue = firstValue == nil and value or math.min(firstValue, value)
            lastValue = lastValue == nil and value or math.max(lastValue, value)
        end
    end
    if firstValue == nil then
        return nil
    end
    return firstValue, lastValue, values
end

-- 208: a crop vanilla's plough and cultivate contracts would work into
-- (Plow/CultivateMission.isAvailableForField): none, cut or withered. A
-- growing one means the field's been sown since the offer.
local function isTillableCrop(fieldState)
    if fieldState == nil or fieldState.fruitTypeIndex == nil or fieldState.fruitTypeIndex == FruitType.UNKNOWN then
        return true
    end
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
    if fruitType == nil then
        return true
    end
    local growthState = fieldState.growthState or 0
    return (fruitType.getIsCut ~= nil and fruitType:getIsCut(growthState)) or
        (fruitType.getIsWithered ~= nil and fruitType:getIsWithered(growthState)) or false
end

-- 208: whether a plough, cultivate or sow job's field can be worked as
-- it's found, without being laid out first. Server.
--   plough, cultivate  no growing crop, and at most AS_FOUND_MAX_SHARE of
--                      its ground already the work's (doneGroundTypes)
--   sow                at most that share with any crop, or with ground
--                      outside vanilla's sowable range
-- Returns whether, and the shares read (for the log).
function TCFieldPreparation.isUsableAsFound(job, field)
    local maxShare = TCFieldPreparation.AS_FOUND_MAX_SHARE
    if job.jobType == "sow" then
        local cropShare = TCFieldPreparation.measureCropShare(field)
        local firstSowable, lastSowable = g_currentMission.fieldGroundSystem:getSowableRange()
        local sowableShare = firstSowable ~= nil and
            TCFieldPreparation.measureGroundShare(field, firstSowable, lastSowable) or nil
        if cropShare == nil or sowableShare == nil then
            return false, "unread"
        end
        local readings = string.format("crop %.1f%%, sowable %.1f%%", cropShare * 100, sowableShare * 100)
        return cropShare <= maxShare and sowableShare >= 1 - maxShare, readings
    end

    local firstValue, lastValue = TCFieldPreparation.getDoneGroundValues(getJobDef(job))
    if firstValue == nil then
        return false, "no done ground"
    end
    if not isTillableCrop(field:getFieldState()) then
        return false, "growing crop"
    end
    local doneShare = TCFieldPreparation.measureGroundShare(field, firstValue, lastValue)
    if doneShare == nil then
        return false, "unread"
    end
    return doneShare <= maxShare, string.format("done %.1f%%", doneShare * 100)
end

-- Bare ground (plow, cultivate, sow). Every crop's plane cleared
-- (clearCultivatedFruit, as a tillage tool clears them), never
-- setFruit(UNKNOWN), which clears only wheat's.
local function prepareGround(job, field)
    local groundType = TCFieldPreparation.GROUND_TYPE_BY_JOB_TYPE[job.jobType]

    local task = FieldUpdateTask.new()
    task:setField(field)
    task:setWeedState(0)
    task:setGroundAngle(field:getAngle())
    task:clearHeight()
    task:clearCultivatedFruit()
    task:setStoneLevel(0)
    task:setGroundType(groundType)
    g_fieldManager:addFieldUpdateTask(task, true)
    return true
end

-- A crop just cut and left lying (tedder, bale, bale wrap) - what
-- TedderMission/BaleMission/BaleWrapMission's preparing tasks set.
local function prepareCutCrop(field, fruitTypeIndex)
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    local fieldState = field:getFieldState()
    fieldState.fruitTypeIndex = fruitTypeIndex
    fieldState.growthState = fruitType.cutState
    fieldState.weedState = 0
    if fruitType.harvestGroundType ~= nil then
        fieldState.groundType = fruitType.harvestGroundType
    end
    applyFieldState(field, fieldState)
end

-- 135: a grass field cut short for an auction's lots: its own crop at its
-- cut state, as prepareCutCrop leaves a field, with nothing lying. Server.
-- Returns whether it was cut (false for a field with no crop that's cut).
function TCFieldPreparation.cutGrass(field)
    local fieldState = field ~= nil and field:getFieldState() or nil
    if fieldState == nil or not fieldState.isValid or fieldState.fruitTypeIndex == nil then
        return false
    end
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
    if fruitType == nil or fruitType.cutState == nil then
        return false
    end
    prepareCutCrop(field, fieldState.fruitTypeIndex)
    return true
end

-- 143: an auction on a field that isn't grass puts it down to short grass
-- for the sale day and puts it back after. The field's state, as plain
-- values with the crop, ground and spray types by name (indices can move
-- with the mod list), so it can be saved. Server. nil without a valid state.
function TCFieldPreparation.snapshotField(field)
    local fieldState = field ~= nil and field:getFieldState() or nil
    if fieldState == nil or not fieldState.isValid then
        return nil
    end
    local fruitName = nil
    if fieldState.fruitTypeIndex ~= nil and fieldState.fruitTypeIndex ~= FruitType.UNKNOWN then
        fruitName = g_fruitTypeManager:getFruitTypeNameByIndex(fieldState.fruitTypeIndex)
    end
    return {
        fruitType = fruitName or "UNKNOWN",
        growthState = fieldState.growthState or 0,
        weedState = fieldState.weedState or 0,
        stoneLevel = fieldState.stoneLevel or 0,
        groundType = FieldGroundType.getName(fieldState.groundType) or "NONE",
        sprayType = FieldSprayType.getName(fieldState.sprayType) or "NONE",
        sprayLevel = fieldState.sprayLevel or 0,
        limeLevel = fieldState.limeLevel or 0,
        rollerLevel = fieldState.rollerLevel or 0,
        plowLevel = fieldState.plowLevel or 0,
        stubbleShredLevel = fieldState.stubbleShredLevel or 0,
        waterLevel = fieldState.waterLevel or 0,
    }
end

-- 164: a part of a field to paint, as vanilla's density map polygon, from
-- world points { x, z } (a field's polygon cut along a line). nil with
-- fewer than three.
function TCFieldPreparation.makeArea(points)
    if points == nil or #points < 3 then
        return nil
    end
    local area = DensityMapPolygon.new()
    for _, point in ipairs(points) do
        area:addPolygonPoint(point.x, point.z)
    end
    return area
end

-- 143: the field as short grass (vanilla GRASS at its cut state, no weeds),
-- the rest of its state left as it is. Server. Returns whether it was done.
-- area (164): only that part of it (makeArea's), else the whole field.
function TCFieldPreparation.putDownGrass(field, area)
    local fruitType = g_fruitTypeManager:getFruitTypeByName("GRASS")
    if field == nil or fruitType == nil or fruitType.cutState == nil then
        TCLog.warning("TheContractor: no GRASS crop to put field %s down to",
            field ~= nil and tostring(field:getId()) or "?")
        return false
    end
    local task = FieldUpdateTask.new()
    task:setField(field)
    if area ~= nil then
        task:setArea(area)
    end
    task:setGroundAngle(field:getAngle())
    task:clearHeight()
    task:setWeedState(0)
    task:setFruit(fruitType.index, fruitType.cutState)
    task:setGroundType(fruitType.harvestGroundType or FieldGroundType.GRASS_CUT)
    g_fieldManager:addFieldUpdateTask(task, true)
    return true
end

-- 164: the crop a ploughing match's stubble is of: the field's own (by
-- name, from its snapshot) if it has a cut state, else wheat's. Never a
-- grass (a map's too): cut grass is what putDownGrass lays over the whole
-- site, so the plots wouldn't show on a grass field. Returns the fruit
-- type, or nil if there's neither.
function TCFieldPreparation.getStubbleCrop(fruitTypeName)
    local fruitType = fruitTypeName ~= nil and fruitTypeName ~= "UNKNOWN" and
        g_fruitTypeManager:getFruitTypeByName(fruitTypeName) or nil
    if fruitType ~= nil and fruitType.cutState ~= nil and fruitType.cutState > 0 and
            not TheContractorJobGeneration.isGrass(fruitType.index) then
        return fruitType
    end
    fruitType = g_fruitTypeManager:getFruitTypeByName("WHEAT")
    if fruitType ~= nil and fruitType.cutState ~= nil then
        return fruitType
    end
    return nil
end

-- 164: even stubble for a ploughing match: a crop (getStubbleCrop's) at its
-- cut state on its harvested ground, with no weeds, stones or anything
-- worked into it, so nothing's ploughed or cultivated. area: only that
-- part of the field (makeArea's), else all of it. Server. Returns whether
-- it was done.
function TCFieldPreparation.putDownStubble(field, fruitTypeName, area)
    local fruitType = TCFieldPreparation.getStubbleCrop(fruitTypeName)
    if field == nil or fruitType == nil then
        TCLog.warning("TheContractor: no crop to put field %s down to stubble",
            field ~= nil and tostring(field:getId()) or "?")
        return false
    end
    local task = FieldUpdateTask.new()
    task:setField(field)
    if area ~= nil then
        task:setArea(area)
    end
    task:setGroundAngle(field:getAngle())
    task:clearHeight()
    task:setWeedState(0)
    task:setStoneLevel(0)
    task:setFruit(fruitType.index, fruitType.cutState)
    task:setGroundType(fruitType.harvestGroundType or FieldGroundType.SOWN)
    task:setStubbleShredLevel(0)
    g_fieldManager:addFieldUpdateTask(task, true)
    return true
end

-- 182: part of a field (makeArea's) bare and trodden, as the ground in a
-- show's pens: no crop, weeds or stones, rolled seedbed (fine, flat earth,
-- the nearest field ground has to a trodden pen). Server. Returns whether
-- it was done.
function TCFieldPreparation.paintTrodden(field, area)
    if field == nil or area == nil then
        return false
    end
    local task = FieldUpdateTask.new()
    task:setField(field)
    task:setArea(area)
    task:clearHeight()
    task:setWeedState(0)
    task:setStoneLevel(0)
    task:clearCultivatedFruit()
    task:setGroundType(FieldGroundType.ROLLED_SEEDBED)
    task:setGroundAngle(field:getAngle())
    task:setStubbleShredLevel(0)
    g_fieldManager:addFieldUpdateTask(task, true)
    return true
end

-- 169: part of a field (makeArea's) ploughed, as a farmer's plot in the
-- ploughing match looks worked: no crop, the ground ploughed with its
-- furrows at angle (radians, a direction's y rotation, as a plough's).
-- Server. Returns whether it was done.
function TCFieldPreparation.paintPloughed(field, area, angle)
    if field == nil or area == nil then
        return false
    end
    local task = FieldUpdateTask.new()
    task:setField(field)
    task:setArea(area)
    task:clearHeight()
    task:clearCultivatedFruit()
    task:setGroundType(FieldGroundType.PLOWED)
    task:setGroundAngle(angle)
    task:setStubbleShredLevel(0)
    g_fieldManager:addFieldUpdateTask(task, true)
    return true
end

-- 143: a snapshot (snapshotField's) written back over the whole field. A
-- crop that no longer exists (the mod list changed) leaves no crop. Every
-- crop's plane is cleared first (a task clears before it sets its crop),
-- as setFruit alone touches only its own crop's plane (wheat's for none),
-- so what the day put there (a site's grass) can't stay on another.
-- Server.
function TCFieldPreparation.restoreField(field, snapshot)
    if field == nil or snapshot == nil then
        return false
    end
    local fruitTypeIndex, growthState = FruitType.UNKNOWN, 0
    if snapshot.fruitType ~= "UNKNOWN" then
        local fruitType = g_fruitTypeManager:getFruitTypeByName(snapshot.fruitType)
        if fruitType ~= nil then
            fruitTypeIndex, growthState = fruitType.index, snapshot.growthState
        else
            TCLog.warning("TheContractor: field %d's crop %s is gone, put back with none", field:getId(),
                tostring(snapshot.fruitType))
        end
    end
    local task = FieldUpdateTask.new()
    task:setField(field)
    task:setGroundAngle(field:getAngle())
    task:clearHeight()
    task:clearCultivatedFruit()
    task:setFruit(fruitTypeIndex, growthState)
    task:setWeedState(snapshot.weedState)
    task:setStoneLevel(snapshot.stoneLevel)
    task:setGroundType(FieldGroundType.getByName(snapshot.groundType) or FieldGroundType.NONE)
    task:setSprayType(FieldSprayType.getByName(snapshot.sprayType) or FieldSprayType.NONE)
    task:setSprayLevel(snapshot.sprayLevel)
    task:setPlowLevel(snapshot.plowLevel)
    task:setLimeLevel(snapshot.limeLevel)
    task:setRollerLevel(snapshot.rollerLevel)
    task:setStubbleShredLevel(snapshot.stubbleShredLevel)
    task:setWaterLevel(snapshot.waterLevel)
    g_fieldManager:addFieldUpdateTask(task, true)
    return true
end

-- 143: snapshotField's values, saved and loaded under a key.
TCFieldPreparation.SNAPSHOT_STRINGS = { "fruitType", "groundType", "sprayType" }
TCFieldPreparation.SNAPSHOT_INTS = { "growthState", "weedState", "stoneLevel", "sprayLevel", "limeLevel",
    "rollerLevel", "plowLevel", "stubbleShredLevel", "waterLevel" }

function TCFieldPreparation.saveSnapshot(xmlFile, key, snapshot)
    for _, name in ipairs(TCFieldPreparation.SNAPSHOT_STRINGS) do
        setXMLString(xmlFile, key .. "#" .. name, snapshot[name])
    end
    for _, name in ipairs(TCFieldPreparation.SNAPSHOT_INTS) do
        setXMLInt(xmlFile, key .. "#" .. name, snapshot[name])
    end
end

-- nil if there's none under the key.
function TCFieldPreparation.loadSnapshot(xmlFile, key)
    if getXMLString(xmlFile, key .. "#fruitType") == nil then
        return nil
    end
    local snapshot = {}
    for _, name in ipairs(TCFieldPreparation.SNAPSHOT_STRINGS) do
        snapshot[name] = getXMLString(xmlFile, key .. "#" .. name) or "NONE"
    end
    for _, name in ipairs(TCFieldPreparation.SNAPSHOT_INTS) do
        snapshot[name] = getXMLInt(xmlFile, key .. "#" .. name) or 0
    end
    return snapshot
end

-- Weed area on the field right now, in density-map pixels - WeedMission/
-- HoeMission's totalWeedArea (finishedPreparing).
local function measureWeedArea(field)
    local mapId, firstChannel, numChannels = g_currentMission.weedSystem:getDensityMapData()
    local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)
    filter:setValueCompareParams(DensityValueCompareType.GREATER, 0)
    field:getDensityMapPolygon():applyToModifier(modifier)
    local _, area = modifier:executeGet(filter)
    return area or 0
end

-- 203: litres of a windrow fill type lying on the field right now, read
-- the way TCJobProgress reads what's left of one (TedderMission/BaleMission:
-- getFieldCompletion): its pixels in min-valid-litre steps. 0 for a fill
-- type with no windrow.
function TCFieldPreparation.measureWindrowLiters(field, fillTypeIndex)
    local heightType = fillTypeIndex ~= nil and
        g_densityMapHeightManager:getDensityMapHeightTypeByFillTypeIndex(fillTypeIndex) or nil
    if field == nil or heightType == nil then
        return 0
    end
    local modifier = DensityMapModifier.new(DensityMapHeightUtil.terrainDetailHeightId,
        DensityMapHeightUtil.heightFirstChannel, DensityMapHeightUtil.heightNumChannels)
    local filter = DensityMapFilter.new(DensityMapHeightUtil.terrainDetailHeightId,
        DensityMapHeightUtil.typeFirstChannel, DensityMapHeightUtil.typeNumChannels)
    filter:setValueCompareParams(DensityValueCompareType.EQUAL, heightType.index)
    field:getDensityMapPolygon():applyToModifier(modifier)
    local sumPixels = modifier:executeGet(filter)
    return (sumPixels or 0) * g_densityMapHeightManager:getMinValidLiterValue(fillTypeIndex)
end

-- The weed state a weed/hoe job lays its field out at. Vanilla's weed
-- missions take any state the tool clears to nothing, including the
-- just-germinated ones that aren't drawn or on the map (maps_weed.xml's
-- "invisible" states, which have no map colour) - a job that progresses on
-- a field that looks clean. So an invisible state is raised to the first
-- visible one at or above it that the tool still clears (any visible one
-- if none is above it); nil if there's no such state (keep the field's).
function TCFieldPreparation.getVisibleWeedState(weedSystem, weedState, isHoe)
    local visible = {}
    for _, entry in ipairs(weedSystem:getColors()) do
        for _, state in ipairs(entry.states) do
            visible[state] = true
        end
    end
    if visible[weedState] then
        return weedState
    end

    local replacements = weedSystem:getWeederReplacements(isHoe).weed.replacements
    local best, lowest = nil, nil
    for state in pairs(visible) do
        if replacements[state] == 0 then
            if state >= weedState and (best == nil or state < best) then
                best = state
            end
            if lowest == nil or state < lowest then
                lowest = state
            end
        end
    end
    return best or lowest
end

-- The growth state a weed/hoe job's crop goes back to, or nil to leave it.
-- Vanilla's weeders (FSDensityMapUtil.updateWeederArea) only clear weeds in
-- a crop up to its last weedable state (maxWeederState, or maxWeederHoeState
-- for a hoe) or one that's been cut, while the offer was made by vanilla's
-- rule on the crop as it was then. One that's grown past it since (ripe,
-- withered) could never be weeded, so it goes back to that last state, as
-- 179 does for herbicide.
function TCFieldPreparation.getWeederGrowthState(fruitType, growthState, isHoe)
    if fruitType == nil or growthState == nil or growthState == 0 or growthState == fruitType.cutState then
        return nil
    end
    local maxState = isHoe and fruitType.maxWeederHoeState or fruitType.maxWeederState
    if maxState == nil or maxState < 1 or growthState <= maxState then
        return nil
    end
    return maxState
end

-- Windrow the job's crop leaves once cut: straw, or for grass hay-to-be
-- (DRYGRASS_WINDROW) - BaleMission:setFruitType. Tedding works fresh grass.
-- 181: a map's own grass (alfalfa, clover) has its own windrows
-- (getGrassWindrows): tedding works its fresh one, baling its dry one. A
-- tedder job from before 181 recorded no crop, and is grass.
function TCFieldPreparation.getJobWindrowFillType(job)
    -- 203: an own-field bale job bales the windrow that was lying there.
    if job.windrowFillTypeName ~= nil then
        local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(job.windrowFillTypeName)
        if fillTypeIndex ~= nil then
            return fillTypeIndex
        end
    end
    local fruitTypeIndex = job:getFruitTypeIndex()
    -- 275: chopped, whatever the forage harvester makes of it.
    local jobDef = getJobDef(job)
    if jobDef ~= nil and jobDef.forageHarvest then
        local conversion = TheContractorJobGeneration.getForageConversion(fruitTypeIndex)
        return conversion ~= nil and conversion.fillTypeIndex or nil
    end
    local grassWindrows = TheContractorJobGeneration.getGrassWindrows(fruitTypeIndex)
    -- 230: a silage job mows, as a mow job does.
    if job.jobType == "tedder" or job.jobType == "mow" or job.jobType == "silage" then
        return grassWindrows ~= nil and grassWindrows.fresh or FillType.GRASS_WINDROW
    end
    return TheContractorJobGeneration.getBaleWindrowFillType(fruitTypeIndex)
end

local function deleteSpawnedBales(job)
    for _, uniqueId in ipairs(job.spawnedBaleIds) do
        local bale = g_currentMission.itemSystem:getItemByUniqueId(uniqueId)
        if bale ~= nil then
            bale:delete()
        end
    end
    job.spawnedBaleIds = {}
end

-- 075: whatever's left of a fly-tipping job's pile.
local function deleteDebris(job)
    if job.debrisIds == nil or #job.debrisIds == 0 then
        return
    end
    for _, uniqueId in ipairs(job.debrisIds) do
        local debris = g_currentMission.itemSystem:getItemByUniqueId(uniqueId)
        if debris ~= nil then
            debris:delete()
        end
    end
    job.debrisIds = {}
end

-- 181: a tedder job records its crop (a map's alfalfa); one from before
-- didn't, and is grass.
local function getJobFruitTypeIndex(job)
    if job.jobType == "baleWrap" then
        return FruitType.GRASS
    end
    if job.jobType == "tedder" then
        return job:getFruitTypeIndex() or FruitType.GRASS
    end
    return job:getFruitTypeIndex()
end

-- A spawn in progress is identified by a token, so one that's been
-- superseded (the field prepared again) or called off (the job's over,
-- clearUpAfterJob) stops adding to the field and never sets a baseline.
local function startSpawn(job)
    local token = {}
    spawningJobIds[job.id] = token
    return token
end

local function finishSpawn(job, total, what)
    spawningJobIds[job.id] = nil
    job.workTotal = total
    TCJobProgress.clearJob(job.id)
    if total <= 0 then
        TCLog.warning("TheContractor: job %d field %d - no %s could be laid out", job.id, job.fieldId, what)
    else
        TCLog.info("TheContractor: job %d field %d - laid out %.0f %s", job.id, job.fieldId, total, what)
    end
    -- 067: what a player delivering the straw has to take in is only known
    -- now.
    TCHaulage.startDelivery(job)
end

-- 208: tedding's grass lies spread as it's mown, the way TedderMission
-- lays it: lanes this far apart, the grass this wide along each, round
-- one headland (vanilla leaves its headland bare; ours is covered too).
TCFieldPreparation.SPREAD_COURSE_WIDTH = 4
TCFieldPreparation.SPREAD_DROP_WIDTH = 3
TCFieldPreparation.SPREAD_HEADLANDS = 1
-- A windrow's width along its line.
TCFieldPreparation.WINDROW_DROP_WIDTH = 1

-- How a job's cut crop is laid along the field course (spawnWindrow):
-- spread (208, a tedder job's fresh grass, as mown) or in windrows. A
-- windrow puts the field's worth of crop (area * windrowLiterPerSqm) along
-- the course; spread grass lies at that rate where it's dropped, raised to
-- the least the height map shows, as TedderMission does. Returns the
-- course settings, the drop width and the litres per metre of course.
function TCFieldPreparation.getWindrowLayout(areaHa, litersPerSqm, isSpread, minLitersPerSqm)
    local settings = FieldCourseSettings.new()
    if isSpread then
        settings.implementWidth = TCFieldPreparation.SPREAD_COURSE_WIDTH
        settings.numHeadlands = TCFieldPreparation.SPREAD_HEADLANDS
        local rate = math.max(litersPerSqm, minLitersPerSqm or 0)
        return settings, TCFieldPreparation.SPREAD_DROP_WIDTH, rate * TCFieldPreparation.SPREAD_DROP_WIDTH
    end
    settings.implementWidth = areaHa > TCFieldPreparation.WINDROW_COURSE_LARGE_FIELD_HA and
        TCFieldPreparation.WINDROW_COURSE_WIDTH_LARGE or TCFieldPreparation.WINDROW_COURSE_WIDTH
    settings.numHeadlands = TCFieldPreparation.COURSE_HEADLANDS
    return settings, TCFieldPreparation.WINDROW_DROP_WIDTH, nil
end

-- A windrow along the field course, the way BaleMission:update lays one:
-- the field's worth of cut crop (area * windrowLiterPerSqm) spread evenly
-- over the course's length, tipped along each segment. isSpread (208):
-- spread wide instead, as mown (getWindrowLayout).
local function spawnWindrow(job, field, fruitTypeIndex, fillTypeIndex, isSpread)
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    local litersPerSqm = fruitType.windrowLiterPerSqm or fruitType.literPerSqm
    local areaHa = field:getAreaHa()
    local totalLiters = MathUtil.haToSqm(areaHa) * litersPerSqm
    local minLitersPerSqm = g_densityMapHeightManager.getMinValidLiterValuePerSqm ~= nil and
        g_densityMapHeightManager:getMinValidLiterValuePerSqm(fillTypeIndex) or 0
    local settings, dropWidth, litersPerMetre = TCFieldPreparation.getWindrowLayout(areaHa, litersPerSqm, isSpread,
        minLitersPerSqm)
    local radius = dropWidth / 2

    local spawnedLiters = 0
    local x, z = field:getCenterOfFieldWorldPosition()
    local token = startSpawn(job)
    FieldCourseIterator.new(x, z, settings, function(sx, sz, ex, ez, _, _, _, courseLength)
        if spawningJobIds[job.id] ~= token or courseLength == nil or courseLength <= 0 then
            return
        end
        local length = MathUtil.vector2Length(ex - sx, ez - sz)
        local liters = litersPerMetre ~= nil and length * litersPerMetre or length * totalLiters / courseLength
        local dropped = DensityMapHeightUtil.tipToGroundAroundLine(nil, liters, fillTypeIndex, sx, 0, sz, ex, 0, ez,
            radius, radius, 0, false, nil, false, true)
        spawnedLiters = spawnedLiters + (dropped or 0)
    end, function()
        if spawningJobIds[job.id] == token then
            finishSpawn(job, spawnedLiters, "litres of windrow")
        end
    end)
end

-- tcDebug prepRows (TCBalerAI): a field cut and laid in windrows for no job,
-- as spawnWindrow lays a bale job's, at a width and headlands of its own.
-- onDone(liters) once they're down, 0 if no course fits the field. Server.
function TCFieldPreparation.layRows(field, fruitTypeIndex, fillTypeIndex, width, headlands, onDone)
    prepareCutCrop(field, fruitTypeIndex)
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    local totalLiters = MathUtil.haToSqm(field:getAreaHa()) * (fruitType.windrowLiterPerSqm or fruitType.literPerSqm)
    local settings = FieldCourseSettings.new()
    settings.implementWidth = width
    settings.numHeadlands = headlands
    local radius = TCFieldPreparation.WINDROW_DROP_WIDTH / 2
    local laidLiters = 0
    local x, z = field:getCenterOfFieldWorldPosition()
    FieldCourseIterator.new(x, z, settings, function(sx, sz, ex, ez, _, _, _, courseLength)
        if courseLength == nil or courseLength <= 0 then
            return
        end
        local liters = MathUtil.vector2Length(ex - sx, ez - sz) * totalLiters / courseLength
        laidLiters = laidLiters + (DensityMapHeightUtil.tipToGroundAroundLine(nil, liters, fillTypeIndex, sx, 0, sz,
            ex, 0, ez, radius, radius, 0, false, nil, false, true) or 0)
    end, function()
        onDone(laidLiters)
    end)
end

-- Which bale to lay for a bale wrap job: one the job's wrapper actually
-- takes (BaleWrapper's allowedBaleTypes, round preferred - the same sizes
-- getIsBaleWrappable matches bales against), else vanilla's default.
local function getWrapBaleIndex(job)
    for _, vehicleId in ipairs(job.assignedEquipmentIds) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        local spec = vehicle ~= nil and vehicle.spec_baleWrapper or nil
        if spec ~= nil then
            for _, baleType in ipairs(spec.roundBaleWrapper.allowedBaleTypes or {}) do
                if not baleType.skipWrapping then
                    local baleIndex = g_baleManager:getBaleIndex(FillType.GRASS_WINDROW, true, baleType.width, 0, 0,
                        baleType.diameter)
                    if baleIndex ~= nil then
                        return baleIndex
                    end
                end
            end
            for _, baleType in ipairs(spec.squareBaleWrapper.allowedBaleTypes or {}) do
                if not baleType.skipWrapping then
                    local baleIndex = g_baleManager:getBaleIndex(FillType.GRASS_WINDROW, false, baleType.width,
                        baleType.height, baleType.length, 0)
                    if baleIndex ~= nil then
                        return baleIndex
                    end
                end
            end
        end
    end

    local bale = TCFieldPreparation.DEFAULT_WRAP_BALE
    return g_baleManager:getBaleIndex(FillType.GRASS_WINDROW, bale.isRoundbale, bale.width, bale.height, bale.length,
        bale.diameter)
end

-- The straw bale a straw delivery lays out (STRAW_BALE), or nil if the map
-- has no straw bale at all.
function TCFieldPreparation.getStrawBaleIndex()
    local bale = TCFieldPreparation.STRAW_BALE
    return g_baleManager:getBaleIndex(FillType.STRAW, bale.isRoundbale, bale.width, nil, nil, bale.diameter) or
        g_baleManager:getBaleIndex(FillType.STRAW, true) or g_baleManager:getBaleIndex(FillType.STRAW, false)
end

-- Bales along the field course, the way BaleWrapMission:prepareField lays
-- them: a field's worth of the crop (area * windrowLiterPerSqm) in full
-- bales of fillTypeIndex, one dropped each time a bale's worth of course
-- has gone by (a part-bale's worth left over at the end makes no bale, as
-- in vanilla). A bale wrap job's are owned like vanilla's, by the field's
-- owner (no one, for the unowned land contracts go to), so our wrapper can
-- work them but nobody can sell them. A straw delivery's (067) are the
-- job's farm's: its player has to be able to load them (in MP too), and
-- the delivery tracker counts what the bale's owner sells. With standOnEnd
-- (the straw delivery's) a round bale stands on a flat end rather than its
-- side, so it can't roll away downhill; a wrap job's lie as vanilla's do,
-- for the wrapper.
local function spawnBales(job, field, baleIndex, fruitTypeIndex, fillTypeIndex, ownerFarmId, standOnEnd)
    if baleIndex == nil then
        finishSpawn(job, 0, "bales")
        return
    end

    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    local totalLiters = MathUtil.haToSqm(field:getAreaHa()) * (fruitType.windrowLiterPerSqm or fruitType.literPerSqm)
    local xmlFilename = g_baleManager:getBaleXMLFilenameByIndex(baleIndex)
    local capacity = g_baleManager:getBaleCapacityByBaleIndex(baleIndex, fillTypeIndex)
    local baleDesc = g_baleManager:getBaleDescByIndex(baleIndex)
    local isRoundbale = g_baleManager:getIsRoundBale(baleIndex)
    if capacity == nil or capacity <= 0 then
        finishSpawn(job, 0, "bales")
        return
    end

    local function spawnBale(sx, sz, ex, ez, length, fraction)
        local dirX, dirZ = MathUtil.vector2Normalize(ex - sx, ez - sz)
        local x = sx + dirX * length * fraction
        local z = sz + dirZ * length * fraction
        local rotY = MathUtil.getYRotationFromDirection(dirX, dirZ) + math.pi * 0.5
        local rotX = 0
        local size = baleDesc.diameter
        if not isRoundbale then
            rotY = rotY + math.pi * 0.5
            size = baleDesc.height
        elseif standOnEnd then
            -- A round bale's axis is its local Z (its width, as vanilla's
            -- BaleManager debug box has it): a quarter turn about X stands
            -- it up. It's round about that axis, so its heading doesn't
            -- matter, and none keeps the turn upright whatever order the
            -- engine applies the angles in.
            rotY = 0
            rotX = math.pi * 0.5
            size = baleDesc.width
        end
        local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z) + size * 0.5

        local bale = Bale.new(true, g_client ~= nil)
        if bale:loadFromConfigXML(xmlFilename, x, y, z, rotX, rotY, 0) then
            bale:setFillType(fillTypeIndex)
            bale:setFillLevel(capacity)
            bale:setOwnerFarmId(ownerFarmId, true)
            bale:register()
            table.insert(job.spawnedBaleIds, bale:getUniqueId())
        end
    end

    local settings = FieldCourseSettings.new()
    settings.implementWidth = TCFieldPreparation.BALE_COURSE_WIDTH
    settings.numHeadlands = TCFieldPreparation.COURSE_HEADLANDS

    local untilNextBale = capacity
    local x, z = field:getCenterOfFieldWorldPosition()
    local token = startSpawn(job)
    FieldCourseIterator.new(x, z, settings, function(sx, sz, ex, ez, _, _, _, courseLength)
        if spawningJobIds[job.id] ~= token or courseLength == nil or courseLength <= 0 then
            return
        end
        local length = MathUtil.vector2Length(ex - sx, ez - sz)
        local segmentLiters = length * totalLiters / courseLength
        local remaining = segmentLiters
        while remaining > 0 do
            if remaining <= untilNextBale then
                untilNextBale = untilNextBale - remaining
                remaining = 0
            else
                remaining = remaining - untilNextBale
                untilNextBale = capacity
                spawnBale(sx, sz, ex, ez, length, 1 - remaining / segmentLiters)
            end
        end
    end, function()
        if spawningJobIds[job.id] == token then
            finishSpawn(job, #job.spawnedBaleIds, "bales")
        end
    end)
end

-- Server-only (203): work on the farm's own field is done on the field as
-- it is, so nothing's changed or laid out: the player's crop, windrows and
-- weeds are the job. A job measured against a baseline gets it from what's
-- there now: the weeds (weed, hoe) or the windrow (tedder, bale).
function TCFieldPreparation.prepareOwnField(job, field)
    local jobDef = getJobDef(job)
    if jobDef.weederType ~= nil then
        job.workTotal = measureWeedArea(field)
    elseif jobDef.worksWindrow ~= nil then
        job.workTotal = TCFieldPreparation.measureWindrowLiters(field, TCFieldPreparation.getJobWindrowFillType(job))
    end
    TCLog.info("TheContractor: left the farm's own field %d as it is for job %d (%s)%s", job.fieldId, job.id,
        job.jobType, job.workTotal ~= nil and string.format(", %.0f to do", job.workTotal) or "")
    return true
end

-- 209: a roll or mulch job's field is left as found: only the level the
-- work's measured by is set over the whole field, as lime's is (the roller
-- level to its top, "needs rolling"; the stubble-shred level to 0), since
-- vanilla's own farmers never set either. The crop is never put back to
-- suit the job: a job whose field the month's growth took past the work
-- ends instead (Jobs:endJobsMovedOn), and an allocated job's field doesn't
-- grow (TCJobFieldMask). One found unworkable here all the same is logged
-- and left to its crew.
local function prepareLevelJob(job, field)
    local isRoll = job.jobType == "roll"
    local fieldState = field:getFieldState()
    local workable = fieldState ~= nil
    if workable then
        if isRoll then
            workable = TheContractorJobGeneration.needsRolling(fieldState)
        else
            workable = TheContractorJobGeneration.needsMulching(fieldState)
        end
    end
    if not workable then
        TCLog.warning("TheContractor: job %d (%s) allocated on field %d, which has moved on (crop %s, growth %s)",
            job.id, job.jobType, job.fieldId, tostring(fieldState ~= nil and fieldState.fruitTypeIndex or nil),
            tostring(fieldState ~= nil and fieldState.growthState or nil))
    end

    local task = FieldUpdateTask.new()
    task:setField(field)
    if isRoll then
        task:setRollerLevel(g_currentMission.fieldGroundSystem:getMaxValue(FieldDensityMap.ROLLER_LEVEL))
    else
        task:setStubbleShredLevel(0)
    end
    g_fieldManager:addFieldUpdateTask(task, true)
    return true
end

-- Server-only. Returns false (and logs) if the field or a crop it needs
-- can't be resolved - the caller still allocates, since a best-effort job
-- beats a silently stuck allocation.
function TCFieldPreparation.prepareFieldForJob(job)
    if not g_currentMission:getIsServer() then
        return false
    end

    local field = g_fieldManager:getFieldById(job.fieldId)
    local jobDef = getJobDef(job)
    if field == nil or jobDef == nil then
        TCLog.warning("TheContractor: job %d field %d not found, can't prepare it", job.id, job.fieldId)
        return false
    end

    -- 075: a fly-tipping job is the pile already lying there, nothing to
    -- do to the field (and its workTotal is the pile's size, set at
    -- creation). 106: a spill lies on the road, not the field. 107: an
    -- offField job's field only says where it is.
    if jobDef.rewardPerItem ~= nil or jobDef.spill or jobDef.offField then
        return true
    end
    -- 204: nor another farm's field a posted job's on.
    if job.ownField or job.customerFarmId ~= nil then
        return TCFieldPreparation.prepareOwnField(job, field)
    end

    -- Anything left from an earlier go (a re-prepare after a load mid-spawn).
    deleteSpawnedBales(job)
    job.workTotal = nil

    -- 072: a joyrider plow job is the damage, so the field stays as it is -
    -- unless someone's dealt with the grass since (then the usual stubble,
    -- or the job could count their work as ours).
    if job.keepFieldState and TheContractorJoyriders.isGrassField(field) then
        TCLog.info("TheContractor: left field %d as it is for job %d (%s)", job.fieldId, job.id, job.jobType)
        return true
    end

    local jobType = job.jobType
    local fieldState = field:getFieldState()
    local ok = true

    if jobType == "harvest" or jobType == "mow" or jobDef.fillsBunker then
        -- 230: a silage job's grass, standing to be mown (275: its maize,
        -- to be chopped).
        ok = prepareStandingCrop(job, field)
    elseif TCFieldPreparation.GROUND_TYPE_BY_JOB_TYPE[jobType] ~= nil then
        -- 208: a field that can still be worked as it is stays as it is.
        local usable, readings = TCFieldPreparation.isUsableAsFound(job, field)
        if usable then
            TCLog.info("TheContractor: left field %d as found for job %d (%s): %s", job.fieldId, job.id, jobType,
                readings)
            return true
        end
        TCLog.info("TheContractor: field %d has moved on for job %d (%s): %s", job.fieldId, job.id, jobType,
            readings)
        ok = prepareGround(job, field)
    elseif jobType == "tedder" or jobType == "bale" then
        local fruitTypeIndex = getJobFruitTypeIndex(job)
        local fillTypeIndex = TCFieldPreparation.getJobWindrowFillType(job)
        if fruitTypeIndex == nil or fillTypeIndex == nil then
            TCLog.warning("TheContractor: job %d has no resolvable crop/windrow, can't prepare field %d", job.id,
                job.fieldId)
            return false
        end
        prepareCutCrop(field, fruitTypeIndex)
        -- 208: fresh grass (a tedder's) lies spread as it's mown.
        spawnWindrow(job, field, fruitTypeIndex, fillTypeIndex, jobDef.worksWindrow == "fresh")
    elseif jobType == "baleWrap" then
        prepareCutCrop(field, FruitType.GRASS)
        spawnBales(job, field, getWrapBaleIndex(job), FruitType.GRASS, FillType.GRASS_WINDROW, field:getOwner())
    elseif jobType == "strawDelivery" then
        local fruitTypeIndex = job:getFruitTypeIndex()
        if TheContractorJobGeneration.getStrawFillType(fruitTypeIndex) == nil then
            TCLog.warning("TheContractor: job %d has no straw crop, can't prepare field %d", job.id, job.fieldId)
            return false
        end
        prepareCutCrop(field, fruitTypeIndex)
        spawnBales(job, field, TCFieldPreparation.getStrawBaleIndex(), fruitTypeIndex, FillType.STRAW, job.farmId, true)
    elseif jobType == "fertilize" then
        fieldState.sprayType = FieldSprayType.NONE
        fieldState.sprayLevel = job.startState or fieldState.sprayLevel
        applyFieldState(field, fieldState)
    elseif jobType == "herbicide" then
        fieldState.weedState = job.startState or fieldState.weedState
        -- 179: a crop that's ripened or withered since the offer takes no
        -- herbicide, so it goes back to its last growing state.
        local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
        if fruitType ~= nil and not TheContractorJobGeneration.isCropGrowing(fieldState) then
            local growthState = TheContractorJobGeneration.getLastGrowingState(fruitType)
            if growthState ~= nil then
                TCLog.info("TheContractor: job %d's crop on field %d had moved on (growth %d), back to %d to spray",
                    job.id, job.fieldId, fieldState.growthState or -1, growthState)
                fieldState.growthState = growthState
            end
        end
        applyFieldState(field, fieldState)
    elseif jobType == "lime" then
        -- 149: out of lime all over, so the job's measured against the
        -- whole field, whatever was limed since the offer.
        fieldState.limeLevel = 0
        applyFieldState(field, fieldState)
    elseif jobType == "roll" or jobType == "mulch" then
        ok = prepareLevelJob(job, field)
    elseif jobType == "weed" or jobType == "hoe" then
        if job.startState ~= nil and job.startState > 0 then
            fieldState.weedState = TCFieldPreparation.getVisibleWeedState(g_currentMission.weedSystem,
                job.startState, jobType == "hoe") or job.startState
        end
        local growthState = TCFieldPreparation.getWeederGrowthState(
            g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex), fieldState.growthState,
            jobDef.weederType == "hoe")
        if growthState ~= nil then
            TCLog.info("TheContractor: job %d's crop on field %d had moved on (growth %d), back to %d to %s",
                job.id, job.fieldId, fieldState.growthState, growthState, jobType)
            fieldState.growthState = growthState
        end
        applyFieldState(field, fieldState)
        job.workTotal = measureWeedArea(field)
    elseif jobType == "stonePick" then
        fieldState.fruitTypeIndex = FruitType.UNKNOWN
        fieldState.growthState = 0
        fieldState.groundType = FieldGroundType.PLOWED
        fieldState.stoneLevel = TCFieldPreparation.STONE_LEVEL
        applyFieldState(field, fieldState)
    else
        return false
    end

    TCLog.info("TheContractor: prepared field %d for job %d (%s)", job.fieldId, job.id, jobType)
    return ok
end

-- Whether a job's field is still being laid out (windrow/bale spawning) -
-- its progress can't be measured yet.
function TCFieldPreparation.isPreparing(job)
    return spawningJobIds[job.id] ~= nil
end

-- Server-only. What vanilla's missions clear away once they're done
-- (BaleMission/BaleWrapMission:finishField): the bales. Spawned bales for a
-- bale wrap job or a straw delivery (whatever of a delivery's wasn't
-- delivered, wherever it is); for a baling job, the bales our baler left
-- on the field - ours, of the job's crop, lying on the job's farmland. The
-- client keeps the crop, the same way harvest jobs' grain is carted away
-- (TCHaulage). Called on completion and on a miss alike, and (075) when an
-- offer is declined or runs out, which takes a fly-tipped pile away again.
function TCFieldPreparation.clearUpAfterJob(job)
    if not g_currentMission:getIsServer() then
        return
    end

    spawningJobIds[job.id] = nil
    deleteSpawnedBales(job)
    deleteDebris(job)
    -- 203: the bales off the farm's own field are the farm's (204: or the
    -- posting farm's).
    if job.jobType == "bale" and not job.ownField and job.customerFarmId == nil then
        TCFieldPreparation.removeBaledCrop(job)
    end
end

-- bale -> baler for every finished bale a baler still holds (a square
-- baler's chute, a round baler's chamber), wherever the baler is. A square
-- one's is on a joint, not mounted, so it would otherwise pass for a bale
-- on the ground, and deleting it under the baler breaks the baler.
function TCFieldPreparation.getBalesInBalers()
    local held = {}
    for _, vehicle in ipairs(g_currentMission.vehicleSystem.vehicles) do
        local spec = vehicle.spec_baler
        if spec ~= nil and spec.bales ~= nil then
            for _, entry in ipairs(spec.bales) do
                if entry.baleObject ~= nil then
                    held[entry.baleObject] = vehicle
                end
            end
        end
    end
    return held
end

local function isInBaler(baler, bale)
    local spec = baler.spec_baler
    if baler.isDeleted or spec == nil or spec.bales == nil then
        return false
    end
    for _, entry in ipairs(spec.bales) do
        if entry.baleObject == bale then
            return true
        end
    end
    return false
end

-- Server-only: the job's bales held in our farm's balers on its farmland
-- are left in place, so the baler keeps working, and deleted once dropped.
local function markHeldBales(job, field, fillTypeIndex, held)
    local count = 0
    for bale, baler in pairs(held) do
        if baler.rootNode ~= nil and baler:getOwnerFarmId() == job.farmId and
                bale:getFillType() == fillTypeIndex then
            local x, _, z = getWorldTranslation(baler.rootNode)
            if TCFieldIds.isOnFieldsLand(field, x, z) then
                balesToDeleteOnDrop[bale] = baler
                count = count + 1
            end
        end
    end
    return count
end

-- Server-only, every frame: deletes each marked bale its baler has let go.
local function deleteDroppedBales()
    for bale, baler in pairs(balesToDeleteOnDrop) do
        if not isInBaler(baler, bale) then
            balesToDeleteOnDrop[bale] = nil
            if not bale.isDeleted then
                bale:delete()
            end
        end
    end
end

-- Server-only: deletes the job's bales lying on its field's land (not held in
-- a baler, nor loaded on anything), those isWanted(x, z) says if it's given.
-- Returns how many.
local function deleteBalesOnField(job, field, fillTypeIndex, held, isWanted)
    local toDelete = {}
    for _, entry in pairs(g_currentMission.itemSystem.itemsToSave) do
        local bale = entry.item
        if held[bale] == nil and bale.isa ~= nil and bale:isa(Bale) and bale:getOwnerFarmId() == job.farmId and
            bale:getFillType() == fillTypeIndex and not bale:getIsMounted() then
            local x, _, z = getWorldTranslation(bale.nodeId)
            if TCFieldIds.isOnFieldsLand(field, x, z) and (isWanted == nil or isWanted(x, z)) then
                table.insert(toDelete, bale)
            end
        end
    end
    for _, bale in ipairs(toDelete) do
        bale:delete()
    end
    return #toDelete
end

-- Server-only. Run when a bale job completes and again when it's cleared
-- up (the end of a player's grace period, 076), so bales baled during the
-- grace period go at its end. The player can still bale what's left on
-- the ground in between, and those bales go when the grace period ends.
function TCFieldPreparation.removeBaledCrop(job)
    local field = g_fieldManager:getFieldById(job.fieldId)
    local farmland = field ~= nil and field:getFarmland() or nil
    local fillTypeIndex = TCFieldPreparation.getJobWindrowFillType(job)
    if farmland == nil or fillTypeIndex == nil then
        return
    end

    local held = TCFieldPreparation.getBalesInBalers()
    local heldCount = markHeldBales(job, field, fillTypeIndex, held)
    local count = deleteBalesOnField(job, field, fillTypeIndex, held)
    if count > 0 or heldCount > 0 then
        TCLog.info("TheContractor: job %d handed over %d bales on field %d, and %d still in a baler", job.id,
            count, job.fieldId, heldCount)
    end
end

-- 280: how often a hired worker's dropped bales are taken away, and how far
-- off the baler has to be: clear of the bale, and of one a baler-wrapper
-- still has to wrap.
TCFieldPreparation.DROPPED_BALES_INTERVAL_MS = 1000
TCFieldPreparation.DROPPED_BALE_DISTANCE = 10

local function getJobBaler(job)
    for _, vehicleId in ipairs(job.assignedEquipmentIds) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        if vehicle ~= nil and not vehicle.isDeleted and vehicle.spec_baler ~= nil and vehicle.rootNode ~= nil then
            return vehicle
        end
    end
    return nil
end

-- Server-only (280): a hired crew's bales go as they're dropped, once the
-- baler's moved off, rather than at the end, so they're not in its way on the
-- next lane. The customer's all the same, so nothing's lost.
function TCFieldPreparation.removeDroppedBales(job)
    if job.jobType ~= "bale" or job.assignedWorkerId == nil or job.ownField or job.customerFarmId ~= nil then
        return
    end
    local field = g_fieldManager:getFieldById(job.fieldId)
    local fillTypeIndex = TCFieldPreparation.getJobWindrowFillType(job)
    local baler = getJobBaler(job)
    if field == nil or fillTypeIndex == nil or baler == nil then
        return
    end
    local balerX, _, balerZ = getWorldTranslation(baler.rootNode)
    deleteBalesOnField(job, field, fillTypeIndex, TCFieldPreparation.getBalesInBalers(), function(x, z)
        return MathUtil.vector2Length(x - balerX, z - balerZ) >= TCFieldPreparation.DROPPED_BALE_DISTANCE
    end)
end

local droppedBalesMs = 0

local function updateDroppedBales(dt)
    droppedBalesMs = droppedBalesMs + dt
    if droppedBalesMs < TCFieldPreparation.DROPPED_BALES_INTERVAL_MS then
        return
    end
    droppedBalesMs = 0
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(g_currentMission.TheContractor.Jobs:getAllJobs(farm.farmId)) do
            if job.state == TheContractorJob.STATE.IN_PROGRESS then
                TCFieldPreparation.removeDroppedBales(job)
            end
        end
    end
end

-- Server-only. 076: a player-driven job's grace period is starting. A bale
-- job's bales so far go now, the rest at the end (clearUpAfterJob).
function TCFieldPreparation.clearUpAtCompletion(job)
    if not g_currentMission:getIsServer() then
        return
    end
    if job.jobType == "bale" and not job.ownField and job.customerFarmId == nil then
        TCFieldPreparation.removeBaledCrop(job)
    end
end

-- A crop just sown: SowMission's growthState, and what TCJobProgress counts
-- as sown.
TCFieldPreparation.SOWN_GROWTH_STATE = 1

local function getJobCrop(job)
    local fruitTypeIndex = job:getFruitTypeIndex()
    local fruitType = fruitTypeIndex ~= nil and g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex) or nil
    return fruitTypeIndex, fruitType
end

-- The plough level a harvest leaves the field at, or nil when it leaves it
-- alone. Cutting a crop that packs the soil (increasesSoilDensity: maize,
-- root crops, ...) takes one level off wherever it's cut (FSDensityMapUtil.
-- cutFruitArea), so the strips the harvest missed still read as ploughed.
-- The field's sampled level, less the one still to come off when the sample
-- is a missed strip, and never above what a cut from the top level leaves
-- (0 on the base game's maps, whose top level is 1, wherever the sample
-- lands). Set over the whole field with no filter: writes filtered to the
-- missed strips haven't landed in game (208's Outcome).
function TCFieldPreparation.getHarvestedPlowLevel(job)
    local _, fruitType = getJobCrop(job)
    local missionInfo = g_currentMission.missionInfo
    if fruitType == nil or not fruitType.increasesSoilDensity or
        missionInfo == nil or not missionInfo.plowingRequiredEnabled or
        Platform == nil or Platform.gameplay == nil or not Platform.gameplay.usePlowCounter or
        FieldDensityMap.PLOW_LEVEL == nil then
        return nil
    end
    local plowMax = g_currentMission.fieldGroundSystem:getMaxValue(FieldDensityMap.PLOW_LEVEL)
    if plowMax == nil then
        return nil
    end
    local level = plowMax - 1
    local field = g_fieldManager:getFieldById(job.fieldId)
    local fieldState = field ~= nil and field.getFieldState ~= nil and field:getFieldState() or nil
    if fieldState ~= nil and fieldState.isValid and fieldState.plowLevel ~= nil then
        local isMissedStrip = fieldState.fruitTypeIndex == fruitType.index and
            not fruitType:getIsCut(fieldState.growthState)
        level = math.min(level, fieldState.plowLevel - (isMissedStrip and 1 or 0))
    end
    return math.max(level, 0)
end

-- growthState: the state it's left at, by default the crop's cut state.
-- A crop with a harvest ground type (potatoes' ridges go flat, grass reads
-- as cut) gets it too, as cutting it does (FSDensityMapUtil.cutFruitArea);
-- any other crop's ground is left as it is.
local function finishCutCrop(task, job, _, growthState)
    local fruitTypeIndex, fruitType = getJobCrop(job)
    growthState = growthState or (fruitType ~= nil and fruitType.cutState or nil)
    if fruitType == nil or growthState == nil then
        return false
    end
    task:setFruit(fruitTypeIndex, growthState)
    if fruitType.harvestGroundType ~= nil then
        task:setGroundType(fruitType.harvestGroundType)
    end
    local plowLevel = TCFieldPreparation.getHarvestedPlowLevel(job)
    if plowLevel ~= nil then
        task:setPlowLevel(plowLevel)
    end
    return true
end

-- 275: the stubble a crop chopped green leaves, which can be another state
-- than a harvest's (maize's harvestedGreen).
local function finishChoppedCrop(task, job)
    local _, fruitType = getJobCrop(job)
    local forageState = TheContractorJobGeneration.getForageGrowthState(fruitType)
    local target = forageState ~= nil and (fruitType.harvestTransitions or {})[forageState] or nil
    return finishCutCrop(task, job, nil, target)
end

-- The weeds a tillage tool leaves where it works, over the whole field
-- (finishTillageSoil says why): both tools clear them (FSDensityMapUtil.
-- updateDestroyCommonArea's removeWeedArea), then, on a save with weeds
-- on, a cultivator sows the weed system's sparse start state (not yet
-- visible) where weeds aren't blocked (setSparseWeedArea) and a plough
-- blocks them (setWeedBlockingState). "plow" or "cultivate".
function TCFieldPreparation.finishTillageWeeds(task, tool)
    local mission = g_currentMission
    local weedSystem = mission.weedSystem
    if weedSystem == nil or weedSystem.getMapHasWeed == nil or not weedSystem:getMapHasWeed() then
        return
    end
    local weedsEnabled = mission.missionInfo ~= nil and mission.missionInfo.weedsEnabled == true
    local infoId, blockingValue, blockingFirst, blockingNum
    if weedsEnabled and weedSystem.getInfoLayerData ~= nil and weedSystem.getBlockingStateData ~= nil then
        infoId = weedSystem:getInfoLayerData()
        blockingValue, blockingFirst, blockingNum = weedSystem:getBlockingStateData()
    end
    if infoId == nil or blockingValue == nil then
        task:setWeedState(0)
        return
    end
    if tool == "plow" then
        task:setWeedState(0)
        task:setValue(infoId, blockingFirst, blockingNum, blockingValue)
        return
    end
    local weedMapId, weedFirst, weedNum = weedSystem:getDensityMapData()
    local blocked = DensityMapFilter.new(infoId, blockingFirst, blockingNum)
    blocked:setValueCompareParams(DensityValueCompareType.EQUAL, blockingValue)
    local notBlocked = DensityMapFilter.new(infoId, blockingFirst, blockingNum)
    notBlocked:setValueCompareParams(DensityValueCompareType.NOTEQUAL, blockingValue)
    task:setValue(weedMapId, weedFirst, weedNum, 0, blocked)
    task:setValue(weedMapId, weedFirst, weedNum, weedSystem:getSparseStartState(), notBlocked)
end

-- The field's stone level as its state reads it (finishField reads the
-- state first), on a save with stones on; nil otherwise.
local function getSampledStoneLevel(job)
    local mission = g_currentMission
    local stoneSystem = mission.stoneSystem
    if mission.missionInfo == nil or not mission.missionInfo.stonesEnabled or stoneSystem == nil or
        stoneSystem.getMapHasStones == nil or not stoneSystem:getMapHasStones() then
        return nil
    end
    local field = g_fieldManager:getFieldById(job.fieldId)
    local fieldState = field ~= nil and field.getFieldState ~= nil and field:getFieldState() or nil
    if fieldState == nil or not fieldState.isValid then
        return nil
    end
    return fieldState.stoneLevel
end

-- What a plough or cultivate contract leaves over the whole field, with no
-- filter, as vanilla's PlowMission and CultivateMission finish theirs
-- (getFieldFinishTask: the field state written back with no crop): no
-- crop (every crop's plane cleared, clearCultivatedFruit, as the tools'
-- own updateDestroyCommonArea does: vanilla's setFruit(UNKNOWN) clears only
-- wheat's plane, and on Zielonka a harvested spinach crop, on another
-- plane, stayed, 2026-12-19), the weeds the tool leaves (finishTillageWeeds), the spray type
-- cleared (the spray level stays), the field's sampled stone level, and,
-- for a plough on a game with the plough counter, the plough level topped
-- up ("doesn't need ploughing"). On the strips the work reached these are
-- what the tool left there already. 208 painted them only on the strips
-- the work missed, under a ground filter, and in game only the ground
-- landed (2026-12-19: the missed strips kept their harvested crop, still
-- needed ploughing and had no stones), so only cultivate's ground keeps a
-- filter (getTillagePasses). Spray level, lime and the rest aren't the
-- tool's, so they keep their patchwork (finishField). "plow" or
-- "cultivate".
function TCFieldPreparation.finishTillageSoil(task, tool, job)
    TCFieldPreparation.finishTillageWeeds(task, tool)
    task:clearCultivatedFruit()
    task:setSprayType(FieldSprayType.NONE)
    local stoneLevel = getSampledStoneLevel(job)
    if stoneLevel ~= nil then
        task:setStoneLevel(stoneLevel)
    end
    if tool == "plow" and Platform ~= nil and Platform.gameplay ~= nil and Platform.gameplay.usePlowCounter and
        FieldDensityMap.PLOW_LEVEL ~= nil then
        local plowMax = g_currentMission.fieldGroundSystem:getMaxValue(FieldDensityMap.PLOW_LEVEL)
        if plowMax ~= nil then
            task:setPlowLevel(plowMax)
        end
    end
end


-- 208: the roller level a crop's seeder leaves (FSDensityMapUtil.
-- updateSowingArea): the top level ("needs rolling") for a crop that needs
-- rolling, else 0. nil when the game doesn't use rolling.
function TCFieldPreparation.getSownRollerLevel(fruitType)
    if Platform == nil or Platform.gameplay == nil or not Platform.gameplay.useRolling then
        return nil
    end
    if not fruitType.needsRolling then
        return 0
    end
    return g_currentMission.fieldGroundSystem:getMaxValue(FieldDensityMap.ROLLER_LEVEL)
end

-- 208: the done ground type (getDoneGroundValues) that covers most of the
-- field: the kind of tillage the job's work left. nil if there's none.
function TCFieldPreparation.getMostWorkedGroundType(field, values)
    local best, bestShare = nil, 0
    for _, entry in ipairs(values) do
        local share = TCFieldPreparation.measureGroundShare(field, entry.value, entry.value)
        if share ~= nil and share > bestShare then
            best, bestShare = entry.groundType, share
        end
    end
    return best
end

local function newGroundFilter(compareType, value1, value2)
    local mapId, firstChannel, numChannels = g_currentMission.fieldGroundSystem:getDensityMapData(
        FieldDensityMap.GROUND_TYPE)
    local filter = DensityMapFilter.new(mapId, firstChannel, numChannels)
    if value2 ~= nil then
        filter:setValueCompareParams(compareType, value1, value2)
    else
        filter:setValueCompareParams(compareType, value1)
    end
    return filter
end


-- 208: cultivate's finish: the soil over the whole field first
-- (finishTillageSoil), then the ground its work didn't reach (outside the
-- job's done range: below it, then above it, as the engine has no "not
-- between") given the done type that covers most of the field, so the
-- work's own (stubble tillage, seedbed) is kept. A plough leaves only
-- ploughed ground, so its finish is the one task over the whole field.
local function getTillagePasses(job, field, defaultGroundType)
    local firstValue, lastValue, values = TCFieldPreparation.getDoneGroundValues(getJobDef(job))
    if firstValue == nil then
        return nil
    end
    local groundType = TCFieldPreparation.getMostWorkedGroundType(field, values) or defaultGroundType
    local passes = { { part = "soil" } }
    if firstValue > 0 then
        table.insert(passes, { part = "ground", groundType = groundType,
            filters = { newGroundFilter(DensityValueCompareType.BETWEEN, 0, firstValue - 1) } })
    end
    table.insert(passes, { part = "ground", groundType = groundType,
        filters = { newGroundFilter(DensityValueCompareType.GREATER, lastValue) } })
    return passes
end

-- The weeds a seeder leaves where it sows (FSDensityMapUtil.
-- updateSowingArea), on a save with weeds on: a crop that plants weeds
-- (plantsWeed) gets the weed system's sparse start state on sowable ground
-- and its dense one on stubble tillage, where weeds aren't blocked
-- (setSowingWeedArea); any other crop's ground loses its weeds
-- (removeWeedArea). Set as raw density writes under the pass's sowable
-- filter, so they land before the task's ground changes it.
function TCFieldPreparation.finishSowingWeeds(task, fruitType, sowable)
    local mission = g_currentMission
    local weedSystem = mission.weedSystem
    if weedSystem == nil or weedSystem.getMapHasWeed == nil or not weedSystem:getMapHasWeed() or
        mission.missionInfo == nil or mission.missionInfo.weedsEnabled ~= true then
        return
    end
    local weedMapId, weedFirst, weedNum = weedSystem:getDensityMapData()
    if not fruitType.plantsWeed then
        task:setValue(weedMapId, weedFirst, weedNum, 0, sowable)
        return
    end
    if weedSystem.getInfoLayerData == nil or weedSystem.getBlockingStateData == nil then
        return
    end
    local infoId = weedSystem:getInfoLayerData()
    local blockingValue, blockingFirst, blockingNum = weedSystem:getBlockingStateData()
    if infoId == nil or blockingValue == nil then
        return
    end
    local notBlocked = DensityMapFilter.new(infoId, blockingFirst, blockingNum)
    notBlocked:setValueCompareParams(DensityValueCompareType.NOTEQUAL, blockingValue)
    local stubbleTillage = newGroundFilter(DensityValueCompareType.EQUAL,
        FieldGroundType.getValueByType(FieldGroundType.STUBBLE_TILLAGE))
    task:setValue(weedMapId, weedFirst, weedNum, weedSystem:getSparseStartState(), sowable, notBlocked)
    task:setValue(weedMapId, weedFirst, weedNum, weedSystem:getDenseStartState(), stubbleTillage, notBlocked)
end

-- The ground types vanilla's seeders leave (each machine its own: a
-- planter PLANTED, a direct drill DIRECT_SOWN, SowingMachine's
-- fieldGroundType), as getMostWorkedGroundType takes them.
TCFieldPreparation.SOWING_GROUND_TYPES = { "SOWN", "DIRECT_SOWN", "PLANTED", "RIDGE_SOWN" }

-- The sowing ground that covers most of the field, so the strips the
-- finish sows look like the rest: the machine's, not the crop's default.
-- The crop's default (getDefaultSowingGroundType) on a field with none.
function TCFieldPreparation.getSowingGroundType(field, fruitType)
    local values = {}
    for _, name in ipairs(TCFieldPreparation.SOWING_GROUND_TYPES) do
        local groundType = FieldGroundType[name]
        local value = groundType ~= nil and FieldGroundType.getValueByType(groundType) or nil
        if value ~= nil then
            table.insert(values, { groundType = groundType, value = value })
        end
    end
    return TCFieldPreparation.getMostWorkedGroundType(field, values) or fruitType:getDefaultSowingGroundType()
end

-- 208: a sow job finishes only the strips its work didn't reach, so rolled
-- and direct-sown strips keep their look. Three passes, each its own task,
-- in this order:
--   soil    where the ground's still sowable: the weeds the seeder leaves
--           (finishSowingWeeds), the spray layer (lime, manure, slurry)
--           cleared, as the seeder clears it (removeSprayArea; the spray
--           level stays), and the roller level (getSownRollerLevel; left
--           alone when the game doesn't roll)
--   ground  the field's own sowing ground (getSowingGroundType) there too
--   crop    the crop, where the job's crop's density plane has nothing
-- The sowable filter is vanilla's seeder's (FSDensityMapUtil.
-- updateSowingArea). A task writes its ground before its spray type and
-- roller level (FieldUpdateTask:prepare), and once the ground's sown the
-- filter no longer matches, so those go first, on their own. A ground pass
-- under the crop plane's filter instead set nothing in game, though the
-- crop pass under it did: the strips got their crop on cultivated ground.
local function getSowPasses(job, field)
    local _, fruitType = getJobCrop(job)
    if fruitType == nil or fruitType.terrainDataPlaneId == nil or field == nil then
        return nil
    end
    local firstSowable, lastSowable = g_currentMission.fieldGroundSystem:getSowableRange()
    if firstSowable == nil or lastSowable == nil then
        return nil
    end
    local unsown = DensityMapFilter.new(fruitType.terrainDataPlaneId, fruitType.startStateChannel,
        fruitType.numStateChannels)
    unsown:setValueCompareParams(DensityValueCompareType.EQUAL, 0)
    local sowable = newGroundFilter(DensityValueCompareType.BETWEEN, firstSowable, lastSowable)
    return {
        { part = "soil", rollerLevel = TCFieldPreparation.getSownRollerLevel(fruitType), fruitType = fruitType,
            filters = { sowable } },
        { part = "ground", groundType = TCFieldPreparation.getSowingGroundType(field, fruitType),
            filters = { sowable } },
        { part = "crop", filters = { unsown } },
    }
end

-- 209: the parts of a mulcher's work a task has no setter for, as raw
-- density writes with updateMulcherArea's own filters. They're added before
-- the task's own values, so the straw still finds the crop it's made from:
--   straw  the crop's chopped straw (mulcherChopperType, on the spray type
--          layer) where the job's crop is still there to mulch. Tramlines
--          have no crop, so get none, as under a real mulcher
--   crop   its mulched state there, for a crop that has one
--   weeds  the weed system's mulcher replacements, on the weeds themselves
function TCFieldPreparation.finishMulchedGround(task, fruitType)
    local cropMapId, cropFirst, cropNum = fruitType.terrainDataPlaneId, fruitType.startStateChannel,
        fruitType.numStateChannels
    local mulchedState = fruitType.mulchedState or 0
    local mulchable = DensityMapFilter.new(cropMapId, cropFirst, cropNum)
    mulchable:setValueCompareParams(DensityValueCompareType.BETWEEN, 2, fruitType.cutState)
    local notMulched = DensityMapFilter.new(cropMapId, cropFirst, cropNum)
    notMulched:setValueCompareParams(DensityValueCompareType.NOTEQUAL, mulchedState)

    local sprayMapId, sprayFirst, sprayNum = g_currentMission.fieldGroundSystem:getDensityMapData(
        FieldDensityMap.SPRAY_TYPE)
    local strawValue = fruitType.mulcherChopperType ~= nil and
        FieldChopperType.getValueByType(fruitType.mulcherChopperType) or nil
    if sprayMapId ~= nil and strawValue ~= nil then
        task:setValue(sprayMapId, sprayFirst, sprayNum, strawValue, mulchable, notMulched)
    end
    if mulchedState ~= 0 then
        task:setValue(cropMapId, cropFirst, cropNum, mulchedState, mulchable, notMulched)
    end

    local weedSystem = g_currentMission.weedSystem
    if weedSystem == nil or weedSystem.getMapHasWeed == nil or not weedSystem:getMapHasWeed() or
        weedSystem.getMulcherReplacements == nil then
        return
    end
    local weeds = weedSystem:getMulcherReplacements().weed
    local weedMapId, weedFirst, weedNum = weedSystem:getDensityMapData()
    for sourceState, targetState in pairs(weeds ~= nil and weeds.replacements or {}) do
        local ofState = DensityMapFilter.new(weedMapId, weedFirst, weedNum)
        ofState:setValueCompareParams(DensityValueCompareType.EQUAL, sourceState)
        task:setValue(weedMapId, weedFirst, weedNum, targetState, ofState)
    end
end

local function finishWeeds(task)
    task:setWeedState(0)
    return true
end

-- What finishField sets over a job type's field: each vanilla mission's
-- getFieldFinishTask, but only the job's own work (see finishField). Each
-- returns false when the job doesn't say enough to finish it. Types not here
-- (tedder, bales, deliveries) change no field state to finish (a tedder
-- job's windrows still go: CLEARS_WINDROW).
TCFieldPreparation.FINISHES = {
    harvest = finishCutCrop,
    mow = finishCutCrop,
    -- 230: the grass left standing, cut.
    silage = finishCutCrop,
    maizeSilage = finishChoppedCrop,
    -- 208: in getSowPasses' parts: the spray layer and roller level as the
    -- seeder leaves them, the ground the field's seeder left, then the crop.
    sow = function(task, job, pass)
        local fruitTypeIndex, fruitType = getJobCrop(job)
        if fruitType == nil then
            return false
        end
        if pass ~= nil then
            if pass.part == "soil" then
                TCFieldPreparation.finishSowingWeeds(task, pass.fruitType, pass.filters[1])
                task:setSprayType(FieldSprayType.NONE)
                if pass.rollerLevel ~= nil then
                    task:setRollerLevel(pass.rollerLevel)
                end
            elseif pass.part == "ground" then
                task:setGroundType(pass.groundType)
            else
                task:setFruit(fruitTypeIndex, TCFieldPreparation.SOWN_GROWTH_STATE)
            end
            return true
        end
        task:setFruit(fruitTypeIndex, TCFieldPreparation.SOWN_GROWTH_STATE)
        task:setGroundType(fruitType:getDefaultSowingGroundType())
        local rollerLevel = TCFieldPreparation.getSownRollerLevel(fruitType)
        if rollerLevel ~= nil then
            task:setRollerLevel(rollerLevel)
        end
        return true
    end,
    -- 2026-12-19: one task over the whole field, as PlowMission's.
    plow = function(task, job)
        TCFieldPreparation.finishTillageSoil(task, "plow", job)
        task:setGroundType(FieldGroundType.PLOWED)
        return true
    end,
    -- 208: in getTillagePasses' parts: the soil over the whole field, then
    -- the ground the work didn't reach.
    cultivate = function(task, job, pass)
        if pass ~= nil and pass.part == "ground" then
            task:setGroundType(pass.groundType)
        else
            TCFieldPreparation.finishTillageSoil(task, "cultivate", job)
        end
        return true
    end,
    fertilize = function(task, job)
        if job.startState == nil then
            return false
        end
        task:setSprayLevel(job.startState + 1)
        return true
    end,
    lime = function(task)
        task:setLimeLevel(g_currentMission.fieldGroundSystem:getMaxValue(FieldDensityMap.LIME_LEVEL))
        return true
    end,
    -- The weeds herbicide leaves (TCJobProgress's target), only where there
    -- are weeds: vanilla's sets them over the whole field.
    herbicide = function(task, job)
        local weedSystem = g_currentMission.weedSystem
        local targetState = job.startState ~= nil and
            weedSystem:getHerbicideReplacements().weed.replacements[job.startState] or nil
        if targetState == nil or targetState == 0 then
            return false
        end
        local mapId, firstChannel, numChannels = weedSystem:getDensityMapData()
        local weedy = DensityMapFilter.new(mapId, firstChannel, numChannels)
        weedy:setValueCompareParams(DensityValueCompareType.GREATER, 0)
        task:addFilter(weedy)
        task:setWeedState(targetState)
        return true
    end,
    weed = finishWeeds,
    hoe = finishWeeds,
    stonePick = function(task)
        task:setStoneLevel(0)
        return true
    end,
    -- 209: only the strips still needing rolling, which get the roller's
    -- lines (a task sets its ground before its roller level, so the filter
    -- still holds for both).
    roll = function(task)
        local fieldGroundSystem = g_currentMission.fieldGroundSystem
        local mapId, firstChannel, numChannels = fieldGroundSystem:getDensityMapData(FieldDensityMap.ROLLER_LEVEL)
        local unrolled = DensityMapFilter.new(mapId, firstChannel, numChannels)
        unrolled:setValueCompareParams(DensityValueCompareType.GREATER, 0)
        task:addFilter(unrolled)
        task:setGroundType(FieldGroundType.ROLLER_LINES)
        task:setRollerLevel(0)
        return true
    end,
    -- 209: what a mulcher leaves (FSDensityMapUtil.updateMulcherArea), on
    -- the strips the work missed: finishMulchedGround's straw, weeds and
    -- crop, then no crop where the crop has no mulched state (every arable
    -- crop: only grass has one; setFruit at state 0 left the crop's type
    -- there, 2026-12-19, canola read as canola), and the level a mulcher
    -- adds. Those last two go over the whole field with no filter: it's what
    -- the mulcher left on the worked ground already, and under a "not yet
    -- mulched" filter Precision Farming's tramlines were reported without
    -- the level (2026-12-28).
    mulch = function(task, job)
        local _, fruitType = getJobCrop(job)
        if fruitType == nil or fruitType.terrainDataPlaneId == nil or fruitType.cutState == nil then
            return false
        end
        TCFieldPreparation.finishMulchedGround(task, fruitType)
        if (fruitType.mulchedState or 0) == 0 then
            task:clearCultivatedFruit()
        end
        task:setStubbleShredLevel(1)
        return true
    end,
}

-- 208: job types whose finish is done in passes, each its own task with
-- its own filters, so only what the job's work didn't reach is painted.
-- (job, field) -> a list of passes ({ filters, ... } handed to the
-- FINISHES entry), or nil when the job can't say.
TCFieldPreparation.FINISH_PASSES = {
    cultivate = function(job, field)
        return getTillagePasses(job, field, FieldGroundType.CULTIVATED)
    end,
    sow = getSowPasses,
}

-- The windrows a job type's crop is the customer's to take away in, so
-- finishField clears them off the field, as MowMission and TedderMission's
-- getFieldFinishTask do (clearHeight). Vanilla clears every heap on the
-- field; this clears only the job's own windrows, so a pile or spill on it
-- (075, 106) stays. A tedder job clears its hay and the fresh grass its
-- threshold left untedded. A harvest's straw stays, as vanilla's: it's what
-- a bale job bales.
TCFieldPreparation.CLEARS_WINDROW = {
    mow = function(job)
        return { TCFieldPreparation.getJobWindrowFillType(job) }
    end,
    tedder = function(job)
        local fruitTypeIndex = job:getFruitTypeIndex()
        local grassWindrows = TheContractorJobGeneration.getGrassWindrows(fruitTypeIndex)
        return { TCFieldPreparation.getJobWindrowFillType(job),
            grassWindrows ~= nil and grassWindrows.dry or FillType.DRYGRASS_WINDROW }
    end,
    -- 230: whatever grass didn't go in the bunker, fresh or wilted.
    silage = function(job)
        local fruitTypeIndex = job:getFruitTypeIndex()
        local grassWindrows = TheContractorJobGeneration.getGrassWindrows(fruitTypeIndex)
        return { TCFieldPreparation.getJobWindrowFillType(job),
            grassWindrows ~= nil and grassWindrows.dry or FillType.DRYGRASS_WINDROW }
    end,
    -- 275: chaff spilt on the field.
    maizeSilage = function(job)
        return { TCFieldPreparation.getJobWindrowFillType(job) }
    end,
}

-- A windrow fill type taken off the job's whole field.
local function clearWindrow(job, field, fillTypeIndex)
    local heightType = fillTypeIndex ~= nil and
        g_densityMapHeightManager:getDensityMapHeightTypeByFillTypeIndex(fillTypeIndex) or nil
    if heightType == nil then
        TCLog.warning("TheContractor: job %d (%s) has no windrow to clear off field %d", job.id, job.jobType,
            job.fieldId)
        return
    end
    local task = FieldUpdateTask.new()
    task:setField(field)
    local ofType = DensityMapFilter.new(DensityMapHeightUtil.terrainDetailHeightId,
        DensityMapHeightUtil.typeFirstChannel, DensityMapHeightUtil.typeNumChannels)
    ofType:setValueCompareParams(DensityValueCompareType.EQUAL, heightType.index)
    task:addFilter(ofType)
    task:clearHeight()
    g_fieldManager:addFieldUpdateTask(task, true)
end

-- Server-only. A completed job's field finished off, once any grace period
-- (076) is over, as vanilla's contracts finish theirs (AbstractFieldMission:
-- finishField). A job completes at its threshold (the fieldWorkDone
-- setting), leaving strips unworked, and vanilla's field state is one sample
-- at the field's centre (FieldState:update): a strip there read as the work
-- still to do, and the field was offered again (mown one day, a mow job the
-- next; sown, then offered for sowing). Vanilla writes its whole sampled
-- state back over the field; this sets only what the job's work changes, so
-- the rest (spray, lime, weeds, the ground's angle) keeps its own patchwork
-- and windrows stay where they lie, except a mown or tedded crop's
-- (CLEARS_WINDROW; tedding changes no ground state, only its windrows go).
-- 208: cultivate and sow paint their ground only on the strips their work
-- didn't reach (FINISH_PASSES), so the worked ground keeps its own look; a
-- plough's and a cultivator's soil (crop, weeds, spray type, stones, plough
-- level) goes over the whole field, as vanilla's (finishTillageSoil).
-- The field's state is read again after, so the next offer sees it.
-- 203: never the farm's own field: no offer ever goes there, the strips left
-- are the player's to see to, and the field was never laid out even, so
-- writing one state over it (a spray level, say) could undo work already
-- there. 204: nor the field of another farm's posted job, for the same
-- reasons. keepsWindrows (262): what CLEARS_WINDROW would take is left
-- lying, for the caller to clear later (clearWindrows).
function TCFieldPreparation.finishField(job, keepsWindrows)
    if not g_currentMission:getIsServer() or job.ownField or job.customerFarmId ~= nil then
        return false
    end
    local finish = TCFieldPreparation.FINISHES[job.jobType]
    local clearsWindrows = TCFieldPreparation.CLEARS_WINDROW[job.jobType]
    local jobDef = getJobDef(job)
    if (finish == nil and clearsWindrows == nil) or jobDef == nil or jobDef.offField then
        return false
    end
    local field = g_fieldManager:getFieldById(job.fieldId)
    if field == nil then
        return false
    end

    if finish ~= nil then
        -- The state read first, so a finish that takes a reading from it
        -- (finishTillageSoil's stones) has today's, as vanilla's has its
        -- last update's.
        TCPrecisionFarming.updateFieldState(field)
        -- 208: in passes where the job type has them, else once over the
        -- whole field. Every task's built before any is applied, so a job
        -- that can't say leaves the field untouched.
        local passes = { {} }
        local getPasses = TCFieldPreparation.FINISH_PASSES[job.jobType]
        if getPasses ~= nil then
            passes = getPasses(job, field)
        end
        local tasks = {}
        for _, pass in ipairs(passes or {}) do
            local task = FieldUpdateTask.new()
            task:setField(field)
            if not finish(task, job, getPasses ~= nil and pass or nil) then
                tasks = {}
                break
            end
            for _, filter in ipairs(pass.filters or {}) do
                task:addFilter(filter)
            end
            table.insert(tasks, task)
        end
        if #tasks == 0 then
            TCLog.warning("TheContractor: job %d (%s) can't say how field %d ends up, left as it is", job.id,
                job.jobType, job.fieldId)
            return false
        end
        for _, task in ipairs(tasks) do
            g_fieldManager:addFieldUpdateTask(task, true)
        end
    end
    if clearsWindrows ~= nil and not keepsWindrows then
        for _, fillTypeIndex in ipairs(clearsWindrows(job)) do
            clearWindrow(job, field, fillTypeIndex)
        end
    end
    TCPrecisionFarming.updateFieldState(field)
    TCLog.info("TheContractor: finished off field %d after job %d (%s)", job.fieldId, job.id, job.jobType)
    return true
end

-- 262, server-only: just the windrows finishField takes off a job's field
-- (CLEARS_WINDROW), when it was told to keep them.
function TCFieldPreparation.clearWindrows(job)
    local field = g_fieldManager:getFieldById(job.fieldId)
    local clearsWindrows = TCFieldPreparation.CLEARS_WINDROW[job.jobType]
    if not g_currentMission:getIsServer() or field == nil or clearsWindrows == nil then
        return
    end
    for _, fillTypeIndex in ipairs(clearsWindrows(job)) do
        clearWindrow(job, field, fillTypeIndex)
    end
end

-- Server-only, first update after a load: a field whose windrow/bales were
-- still being laid out when the game was saved gets laid out again.
local function resumeAfterLoad()
    local tc = g_currentMission.TheContractor
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(tc.Jobs:getAllJobs(farm.farmId)) do
            local jobDef = getJobDef(job)
            if jobDef ~= nil and (job.jobType == "tedder" or job.jobType == "bale" or job.jobType == "baleWrap" or
                    job.jobType == "strawDelivery") and
                job.workTotal == nil and (job.state == TheContractorJob.STATE.ALLOCATED or
                    job.state == TheContractorJob.STATE.IN_PROGRESS) then
                TCLog.info("TheContractor: job %d field %d wasn't finished being laid out, preparing it again",
                    job.id, job.fieldId)
                TCFieldPreparation.prepareFieldForJob(job)
            end
        end
    end
end

-- Server-only, called every frame from TheContractor:update.
function TCFieldPreparation.update(dt)
    if not g_currentMission:getIsServer() then
        return
    end
    deleteDroppedBales()
    updateDroppedBales(dt)
    if hasResumedAfterLoad then
        return
    end
    hasResumedAfterLoad = true
    resumeAfterLoad()
end
