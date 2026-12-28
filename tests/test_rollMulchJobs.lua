-- Rolling and mulching jobs (209): which fields are due them, only where
-- the platform uses the mechanic, the machines that do them, progress by
-- the roller and stubble-shred levels, and the field set up and finished.

local ROLLER_MAX = 1
local WHEAT_WITHERED = 7
local WHEAT_CUT = 8
local WHEAT_MULCHED = 9
local RADISH_CUT = 6

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    FruitType = { UNKNOWN = 0, WHEAT = 2, GRASS = 3, OILSEEDRADISH = 4, POTATO = 5, MEADOW = 6 }

    world:load("src/business/Job.lua")
    world:load("src/business/Jobs.lua")
    world:load("src/business/CropSpill.lua")
    world:load("src/business/JobGeneration.lua")
    TheContractorJobGeneration.isGrass = function(fruitTypeIndex) return fruitTypeIndex == FruitType.GRASS end

    -- Wheat: growing 1-4, harvestable 5-6, withered 7, cut 8, mulched 9.
    local function crop(index, extra)
        local fruitType = { index = index, maxHarvestingGrowthState = 6, cutState = WHEAT_CUT,
            mulchedState = WHEAT_MULCHED, needsRolling = true, isCultivationAllowed = true,
            getIsCatchCrop = function() return false end,
            getIsCut = function(self, growthState) return growthState == self.cutState end,
            getIsWithered = function(self, growthState) return growthState == WHEAT_WITHERED end,
            getDefaultSowingGroundType = function() return "SOWN" end,
            harvestGroundType = "HARVEST_READY" }
        for key, value in pairs(extra or {}) do
            fruitType[key] = value
        end
        return fruitType
    end
    world.crops = {
        [FruitType.WHEAT] = crop(FruitType.WHEAT),
        [FruitType.GRASS] = crop(FruitType.GRASS, { regrows = true }),
        [FruitType.OILSEEDRADISH] = crop(FruitType.OILSEEDRADISH,
            { cutState = RADISH_CUT, mulchedState = 0, getIsCatchCrop = function() return true end }),
        [FruitType.POTATO] = crop(FruitType.POTATO, { needsRolling = false, isCultivationAllowed = false }),
    }
    g_fruitTypeManager = {
        getFruitTypeByIndex = function(_, index) return world.crops[index] end,
        getFruitTypeNameByIndex = function(_, index) return index ~= nil and ("CROP" .. index) or nil end,
    }

    Platform = { gameplay = { useRolling = true, useStubbleShred = true } }

    world.fields = {}
    function world:addField(id, state)
        local fieldState = { isValid = true, fruitTypeIndex = FruitType.UNKNOWN, growthState = 0 }
        for key, value in pairs(state or {}) do
            fieldState[key] = value
        end
        local field = {
            getId = function() return id end,
            getOwner = function() return 0 end,
            getFieldState = function() return fieldState end,
            getAngle = function() return 0 end,
        }
        table.insert(self.fields, field)
        return field
    end
    g_fieldManager = { getFields = function() return world.fields end }

    local tc = g_currentMission.TheContractor
    tc.Jobs = TheContractorJobs.new()
    tc.Farmers = { getCustomerIdForField = function() return nil end }
    world:addRelationships()
    return world
end

local function jobDef(jobType)
    return TheContractorJobGeneration.JOB_TYPES[jobType]
end

local function candidateIds(jobType)
    local ids = {}
    for _, field in ipairs(TheContractorJobGeneration:getCandidateFields(1, jobDef(jobType))) do
        table.insert(ids, field:getId())
    end
    table.sort(ids)
    return table.concat(ids, ",")
end

-- The density map stubs the field tasks and progress read.
local function installDensityMaps(world)
    FieldDensityMap = { ROLLER_LEVEL = "ROLLER_LEVEL", STUBBLE_SHRED_LEVEL = "STUBBLE_SHRED_LEVEL",
        GROUND_TYPE = "GROUND_TYPE" }
    FieldGroundType = { ROLLER_LINES = "ROLLER_LINES" }
    DensityValueCompareType = { GREATER = "GREATER", EQUAL = "EQUAL", BETWEEN = "BETWEEN" }
    DensityMapFilter = {
        new = function(mapId)
            return { mapId = mapId, setValueCompareParams = function(self, ...) self.compare = { ... } end }
        end,
    }
    g_currentMission.fieldGroundSystem = {
        getMaxValue = function(_, map) return map == FieldDensityMap.ROLLER_LEVEL and ROLLER_MAX or 0 end,
        getDensityMapData = function(_, map) return map, 0, 2 end,
    }
    world.tasks = {}
    FieldUpdateTask = {
        new = function()
            local task = { values = {}, filters = {} }
            function task:addFilter(filter) table.insert(self.filters, filter) end
            return setmetatable(task, { __index = function(_, method)
                return function(self, ...) self.values[method] = { ... } end
            end })
        end,
    }
    g_fieldManager.addFieldUpdateTask = function(_, task) table.insert(world.tasks, task) end
end

local function loadPreparation(world)
    installDensityMaps(world)
    TCJobProgress = { POLL_INTERVAL_MS = 3000, clearJob = function() end }
    world:load("src/util/TCFieldPreparation.lua")
end

local function job(jobType, fieldId, extra)
    local result = { id = 30, jobType = jobType, fieldId = fieldId, spawnedBaleIds = {} }
    for key, value in pairs(extra or {}) do
        result[key] = value
    end
    function result:getFruitTypeIndex() return self.fruitTypeIndex end
    return result
end

-- Nothing but the level the work's measured by set on a field task.
local function assertOnlyLevel(values, method)
    assertTrue(values[method] ~= nil, method .. " set")
    for name in pairs(values) do
        if name ~= "setField" then
            assertEquals(name, method, "nothing else set")
        end
    end
end

test("generated like any field job, worked only with their own tool", function()
    setup()
    assertEquals(TheContractorJobGeneration.findJobType("ROLL"), "roll")
    assertEquals(TheContractorJobGeneration.findJobType("Mulch"), "mulch")
    assertEquals(jobDef("roll").vanillaMission, nil)
    assertEquals(jobDef("mulch").vanillaMission, nil)
    assertEquals(jobDef("roll").workAreaTypes[1], "ROLLER")
    assertEquals(jobDef("mulch").workAreaTypes[1], "MULCHER")
    assertEquals(jobDef("roll").skill, "tillage")
    assertEquals(jobDef("mulch").skill, "tillage")
end)

test("a crop just sown that needs rolling is due it, nothing else", function()
    local world = setup()
    world:addField(1, { fruitTypeIndex = FruitType.WHEAT, growthState = 1 })
    -- Up already, grass, a catch crop, a crop that isn't rolled, no crop.
    world:addField(2, { fruitTypeIndex = FruitType.WHEAT, growthState = 2 })
    world:addField(3, { fruitTypeIndex = FruitType.GRASS, growthState = 1 })
    world:addField(4, { fruitTypeIndex = FruitType.OILSEEDRADISH, growthState = 1 })
    world:addField(5, { fruitTypeIndex = FruitType.POTATO, growthState = 1 })
    world:addField(6)

    assertEquals(candidateIds("roll"), "1")
end)

test("a field rolled already, its crop still just sown, isn't due rolling again", function()
    local world = setup()
    FieldGroundType = { ROLLER_LINES = "ROLLER_LINES", SOWN = "SOWN" }
    world:addField(1, { fruitTypeIndex = FruitType.WHEAT, growthState = 1, groundType = "SOWN" })
    world:addField(2, { fruitTypeIndex = FruitType.WHEAT, growthState = 1, groundType = "ROLLER_LINES" })

    assertEquals(candidateIds("roll"), "1")
end)

test("harvested stubble, a withered crop or a catch crop is due mulching, never a growing crop", function()
    local world = setup()
    world:addField(1, { fruitTypeIndex = FruitType.WHEAT, growthState = WHEAT_CUT })
    world:addField(2, { fruitTypeIndex = FruitType.OILSEEDRADISH, growthState = 3 })
    world:addField(3, { fruitTypeIndex = FruitType.OILSEEDRADISH, growthState = RADISH_CUT })
    -- Withered, as vanilla's tillage contracts take it. Then growing, ripe,
    -- mulched already, grass, a crop not cultivated in, a catch crop just
    -- sown, no crop.
    world:addField(4, { fruitTypeIndex = FruitType.WHEAT, growthState = 3 })
    world:addField(5, { fruitTypeIndex = FruitType.WHEAT, growthState = 5 })
    world:addField(6, { fruitTypeIndex = FruitType.WHEAT, growthState = WHEAT_WITHERED })
    world:addField(7, { fruitTypeIndex = FruitType.WHEAT, growthState = WHEAT_MULCHED })
    world:addField(8, { fruitTypeIndex = FruitType.GRASS, growthState = WHEAT_CUT })
    world:addField(9, { fruitTypeIndex = FruitType.POTATO, growthState = WHEAT_CUT })
    world:addField(10, { fruitTypeIndex = FruitType.OILSEEDRADISH, growthState = 1 })
    world:addField(11)

    assertEquals(candidateIds("mulch"), "1,2,3,6")
end)

test("none where the platform doesn't use rolling or mulching", function()
    local world = setup()
    world:addField(1, { fruitTypeIndex = FruitType.WHEAT, growthState = 1 })
    world:addField(2, { fruitTypeIndex = FruitType.WHEAT, growthState = WHEAT_CUT })

    Platform.gameplay.useRolling = false
    Platform.gameplay.useStubbleShred = false
    assertEquals(TheContractorJobGeneration.getTypeRejection(1, jobDef("roll")), "rollingOff")
    assertEquals(TheContractorJobGeneration.getTypeRejection(1, jobDef("mulch")), "stubbleShredOff")
    assertTrue(TheContractorJobGeneration.TYPE_REJECTION_TEXTS.rollingOff ~= nil)
    assertTrue(TheContractorJobGeneration.TYPE_REJECTION_TEXTS.stubbleShredOff ~= nil)
    assertEquals(candidateIds("roll"), "")
    assertEquals(candidateIds("mulch"), "")

    Platform.gameplay.useRolling = true
    Platform.gameplay.useStubbleShred = true
    assertEquals(TheContractorJobGeneration.getTypeRejection(1, jobDef("roll")), nil)
    assertEquals(candidateIds("roll"), "1")
    assertEquals(candidateIds("mulch"), "2")
end)

test("no mulching on a map with no weed layer, where vanilla's mulcher errors", function()
    local world = setup()
    world:addField(1, { fruitTypeIndex = FruitType.WHEAT, growthState = 1 })
    world:addField(2, { fruitTypeIndex = FruitType.WHEAT, growthState = WHEAT_CUT })
    local mapHasWeed = false
    g_currentMission.weedSystem = { getMapHasWeed = function() return mapHasWeed end }

    assertEquals(TheContractorJobGeneration.getTypeRejection(1, jobDef("mulch")), "mulcherBroken")
    assertTrue(TheContractorJobGeneration.TYPE_REJECTION_TEXTS.mulcherBroken ~= nil)
    assertEquals(candidateIds("mulch"), "")
    assertEquals(candidateIds("roll"), "1", "rolling's unaffected")

    -- Weeds switched off in the settings leave the layer there.
    mapHasWeed = true
    g_currentMission.missionInfo.weedsEnabled = false
    assertEquals(TheContractorJobGeneration.getTypeRejection(1, jobDef("mulch")), nil)
    assertEquals(candidateIds("mulch"), "2")
end)

test("a soil roller rolls; a drill or cultivator with rollers, or a grass roller, doesn't", function()
    local world = setup()
    world:load("src/util/TCEquipmentClass.lua")
    local roll = jobDef("roll")

    assertTrue(TCEquipmentClass.isJobImplement({ spec_roller = { isSoilRoller = true } }, roll))
    assertEquals(TCEquipmentClass.isJobImplement({ spec_roller = { isSoilRoller = false, isGrassRoller = true } },
        roll), false)
    assertEquals(TCEquipmentClass.isJobImplement({ spec_roller = { isSoilRoller = true }, spec_sowingMachine = {} },
        roll), false)
    assertEquals(TCEquipmentClass.isJobImplement({ spec_roller = { isSoilRoller = true }, spec_cultivator = {} },
        roll), false)
    assertEquals(TCEquipmentClass.isJobImplement({ spec_mulcher = {} }, roll), false)

    assertTrue(TCEquipmentClass.isJobImplement({ spec_mulcher = {} }, jobDef("mulch")))
    assertEquals(TCEquipmentClass.isJobImplement({ spec_roller = { isSoilRoller = true } }, jobDef("mulch")), false)

    -- A plain roller or mulcher is tillage work; a drill with a roller is
    -- still the drill's.
    assertEquals(TCEquipmentClass.getOperationSkill({ spec_roller = {} }), "tillage")
    assertEquals(TCEquipmentClass.getOperationSkill({ spec_mulcher = {} }), "tillage")
    assertEquals(TCEquipmentClass.getOperationSkill({ spec_roller = {}, spec_cultivator = {} }), "tillage")
    assertEquals(TCEquipmentClass.getOperationSkill({ spec_roller = {}, spec_sowingMachine = { seeds = {} } }),
        "seeding")
end)

-- The share of the job's field TCJobProgress reads as done, and the filter
-- it read it by.
-- areas: map id -> the area its filters match (default: half the field's
-- 100). compared: what each filter compared by, in order, with its map.
local function measure(world, jobType, areas, fruitTypeIndex)
    installDensityMaps(world)
    local compared = {}
    local modifiers = {}
    DensityMapModifier = { new = function(mapId)
        local modifier = { mapId = mapId }
        function modifier:setPolygonClipRegion() end
        function modifier:getPolygonMinMaxZ() return 0, 1 end
        function modifier:executeGet()
            local area = areas ~= nil and areas[self.mapId] or 50
            return area, area, 100
        end
        table.insert(modifiers, modifier)
        return modifier
    end }
    DensityMapFilter = { new = function(modifier)
        return { setValueCompareParams = function(_, compareType, value1, value2)
            table.insert(compared, { compareType, value1, value2, mapId = modifier.mapId })
        end }
    end }
    g_terrainNode = 1
    AbstractMission = { SUCCESS_FACTOR = 1 }
    MathUtil = MathUtil or {}
    MathUtil.haToSqm = function(ha) return ha * 10000 end
    local field = {
        getDensityMapPolygon = function() return { applyToModifier = function() end } end,
        getAreaHa = function() return 0.01 end,
    }
    g_fieldManager.getFieldById = function() return field end
    TCFieldPreparation = { isPreparing = function() return false end }
    world:load("src/util/TCJobProgress.lua")

    local theJob = TheContractorJob.new(1, 1, jobType, 1, 1, 1, 1, 1000)
    theJob.state = TheContractorJob.STATE.IN_PROGRESS
    -- The crop the job recorded (mulch's recordsCrop).
    function theJob:getFruitTypeIndex() return fruitTypeIndex end
    g_currentMission.TheContractor.Jobs.getAllJobs = function() return { theJob } end
    TCJobProgress.update(TCJobProgress.POLL_INTERVAL_MS)
    return theJob.completionPercentage, compared, modifiers[1] ~= nil and modifiers[1].mapId or nil
end

-- Against the rolled ground plus the job's crop still to roll, not the
-- field: a roller clears the level only where there's crop just sown, so
-- ground with none (Precision Farming's tramlines) never counts either way.
test("rolling's measured by the ground rolled against that and the crop still to roll", function()
    local world = setup()
    world.crops[FruitType.WHEAT].terrainDataPlaneId = "wheatPlane"
    -- 60 of the field rolled, 30 still to roll, 10 tramlines with no crop.
    local done, compared, mapId = measure(world, "roll",
        { ROLLER_LEVEL = 60, wheatPlane = 30 }, FruitType.WHEAT)
    assertEquals(mapId, FieldDensityMap.ROLLER_LEVEL)
    assertEquals(#compared, 3)
    assertEquals(compared[1].mapId, FieldDensityMap.ROLLER_LEVEL)
    assertEquals(compared[1][1], DensityValueCompareType.EQUAL, "rolled: no roller level left")
    assertEquals(compared[1][2], 0)
    assertEquals(compared[2].mapId, "wheatPlane")
    assertEquals(compared[2][1], DensityValueCompareType.EQUAL, "what a roller works")
    assertEquals(compared[2][2], TheContractorJobGeneration.ROLLING_GROWTH_STATE)
    assertEquals(compared[3].mapId, FieldDensityMap.ROLLER_LEVEL)
    assertEquals(compared[3][1], DensityValueCompareType.GREATER, "still needing rolling")
    assertEquals(compared[3][2], 0)
    assertNear(done, 100 * 60 / 90, 1e-9)
end)

test("a field rolled end to end is done, tramlines and all", function()
    local world = setup()
    world.crops[FruitType.WHEAT].terrainDataPlaneId = "wheatPlane"
    local done = measure(world, "roll", { ROLLER_LEVEL = 90, wheatPlane = 0 }, FruitType.WHEAT)
    assertNear(done, 100, 1e-9)
end)

-- Against the mulched ground plus the job's crop still to mulch, not the
-- field: a mulcher raises the level only where there's crop, so ground with
-- none (Precision Farming's tramlines) never counts either way.
test("mulching's measured by the ground mulched against that and the crop still to mulch", function()
    local world = setup()
    world.crops[FruitType.WHEAT].terrainDataPlaneId = "wheatPlane"
    -- 60 of the field mulched, 30 still standing, 10 tramlines with neither.
    local done, compared, mapId = measure(world, "mulch",
        { [FieldDensityMap.STUBBLE_SHRED_LEVEL] = 60, wheatPlane = 30 }, FruitType.WHEAT)
    assertEquals(mapId, FieldDensityMap.STUBBLE_SHRED_LEVEL)
    assertEquals(#compared, 3)
    assertEquals(compared[1].mapId, FieldDensityMap.STUBBLE_SHRED_LEVEL)
    assertEquals(compared[1][1], DensityValueCompareType.GREATER)
    assertEquals(compared[1][2], 0)
    assertEquals(compared[2].mapId, "wheatPlane")
    assertEquals(compared[2][1], DensityValueCompareType.BETWEEN, "what a mulcher works")
    assertEquals(compared[2][2], 2)
    assertEquals(compared[2][3], WHEAT_CUT)
    assertEquals(compared[3][1], DensityValueCompareType.NOTEQUAL, "not mulched already")
    assertEquals(compared[3][2], WHEAT_MULCHED)
    assertNear(done, 100 * 60 / 90, 1e-9)
end)

test("a field mulched end to end is done, tramlines and all", function()
    local world = setup()
    world.crops[FruitType.WHEAT].terrainDataPlaneId = "wheatPlane"
    local done = measure(world, "mulch", { [FieldDensityMap.STUBBLE_SHRED_LEVEL] = 90, wheatPlane = 0 },
        FruitType.WHEAT)
    assertNear(done, 100, 1e-9)
end)

test("taken on, a field just sown is left as found, all of it needing rolling", function()
    local world = setup()
    local field = world:addField(7, { fruitTypeIndex = FruitType.WHEAT, growthState = 1, rollerLevel = 0 })
    g_fieldManager.getFieldById = function() return field end
    loadPreparation(world)

    assertTrue(TCFieldPreparation.prepareFieldForJob(job("roll", 7, { fruitTypeIndex = FruitType.WHEAT })))

    assertEquals(#world.tasks, 1)
    local values = world.tasks[1].values
    assertEquals(values.setRollerLevel[1], ROLLER_MAX)
    assertOnlyLevel(values, "setRollerLevel")
end)

test("taken on, stubble's left as found, none of it counted as mulched", function()
    local world = setup()
    local field = world:addField(7, { fruitTypeIndex = FruitType.WHEAT, growthState = WHEAT_CUT, stubbleShredLevel = 1 })
    g_fieldManager.getFieldById = function() return field end
    loadPreparation(world)

    assertTrue(TCFieldPreparation.prepareFieldForJob(job("mulch", 7, { fruitTypeIndex = FruitType.WHEAT })))

    assertEquals(#world.tasks, 1)
    local values = world.tasks[1].values
    assertEquals(values.setStubbleShredLevel[1], 0)
    assertOnlyLevel(values, "setStubbleShredLevel")
end)

test("a field found moved on at allocation is never put back to suit the job", function()
    local world = setup()
    local field = world:addField(7, { fruitTypeIndex = FruitType.WHEAT, growthState = 3 })
    g_fieldManager.getFieldById = function() return field end
    loadPreparation(world)

    assertTrue(TCFieldPreparation.prepareFieldForJob(job("roll", 7, { fruitTypeIndex = FruitType.WHEAT })))
    assertOnlyLevel(world.tasks[1].values, "setRollerLevel")

    world.tasks = {}
    assertTrue(TCFieldPreparation.prepareFieldForJob(job("mulch", 7, { fruitTypeIndex = FruitType.WHEAT })))
    assertOnlyLevel(world.tasks[1].values, "setStubbleShredLevel")
end)

-- A calendar on day 10, the second of a three-day month.
local function installCalendar()
    Environment = Environment or {}
    Environment.PERIODS_IN_YEAR = 12
    Season = Season or { SPRING = 0, SUMMER = 1, AUTUMN = 2, WINTER = 3 }
    SeasonPeriod = SeasonPeriod or { EARLY_SPRING = 1, MID_SPRING = 2 }
    g_currentMission.environment = { currentMonotonicDay = 10, currentYear = 1, currentPeriod = 4,
        currentDayInPeriod = 2, daysPerPeriod = 3, plannedDaysPerPeriod = 3, currentHour = 8 }
end

test("a roll job's due within the month it's offered in, a mulch job needn't be", function()
    local world = setup()
    installCalendar()
    local field = world:addField(1, { fruitTypeIndex = FruitType.WHEAT, growthState = 1 })
    local generation = TheContractorJobGeneration

    assertTrue(generation:isDoableOnDay(field, jobDef("roll"), 10))
    assertTrue(generation:isDoableOnDay(field, jobDef("roll"), 11))
    assertEquals(generation:isDoableOnDay(field, jobDef("roll"), 12), false, "next month")
    assertTrue(generation:isDoableOnDay(field, jobDef("mulch"), 12))
end)

-- GitHub issue 32: the month's growth ripened the crop before the work
-- started, and fertiliser does nothing on a ripe one.
test("a customer's fertilize job is due within the month, however much slack it draws", function()
    local world = setup()
    installCalendar()
    local field = world:addField(1, { fruitTypeIndex = FruitType.WHEAT, growthState = 3 })
    local generation = g_currentMission.TheContractor.JobGeneration or TheContractorJobGeneration
    local fertilize = jobDef("fertilize")
    local realRandom = math.random
    math.random = function(_, max) return max end
    local deadlineDay, readyDay = generation:getDeadlineDay(field, fertilize)
    assertEquals(deadlineDay, 11, "the month's last day")
    assertEquals(readyDay, 10)

    -- Too late on the month's last day: no offer, rather than next month's.
    g_currentMission.environment.currentDayInPeriod = 3
    g_currentMission.environment.currentHour = 23
    assertEquals(generation:getDeadlineDay(field, fertilize), nil)
    math.random = realRandom

    -- The farm's own field can still be booked for a later month.
    assertTrue(generation:isDoableOnDay(field, fertilize, 12))
end)

-- The jobs endJobsMovedOn looks at, with what it did to each.
local function setupMonthEnd()
    local world = setup()
    world:load("src/business/Relationships.lua")
    world.notices = {}
    g_currentMission.TheContractor.Notices = {
        publish = function(_, farmId, _, ttlMonths)
            table.insert(world.notices, { farmId = farmId, ttlMonths = ttlMonths })
        end,
    }
    g_fieldManager.getFieldById = function(_, id)
        for _, field in ipairs(world.fields) do
            if field:getId() == id then
                return field
            end
        end
        return nil
    end
    local jobs = g_currentMission.TheContractor.Jobs
    world.calls = {}
    function jobs:transitionJobState(farmId, jobId, newState, _, declineReason)
        table.insert(world.calls, { "transition", jobId, newState, declineReason })
        self:getJob(farmId, jobId).state = newState
        return true
    end
    function jobs:missJob(theJob, noPenalty, quiet)
        table.insert(world.calls, { "miss", theJob.id, noPenalty, quiet })
        theJob.state = TheContractorJob.STATE.MISSED
    end
    function world:addJob(id, jobType, fieldId, state, extra)
        local theJob = TheContractorJob.new(id, 1, jobType, fieldId, 1, 1, 1, 1000)
        theJob.state = state
        theJob.fruitTypeName = "CROP" .. FruitType.WHEAT
        theJob.getLocationText = function() return tostring(fieldId) end
        for key, value in pairs(extra or {}) do
            theJob[key] = value
        end
        jobs.jobsByFarm[1] = jobs.jobsByFarm[1] or {}
        jobs.jobsByFarm[1][id] = theJob
        return theJob
    end
    TheContractorJobGeneration.getFruitTypeIndexByName = function(name)
        return name == "CROP" .. FruitType.WHEAT and FruitType.WHEAT or nil
    end
    return world, jobs
end

test("after the month's growth, an offer for a crop that's come up is withdrawn, nobody at fault", function()
    local world, jobs = setupMonthEnd()
    local STATE = TheContractorJob.STATE
    world:addField(1, { fruitTypeIndex = FruitType.WHEAT, growthState = 2 })
    world:addField(2, { fruitTypeIndex = FruitType.WHEAT, growthState = 2 })
    world:addJob(1, "roll", 1, STATE.OFFERED)
    world:addJob(2, "roll", 2, STATE.ACCEPTED)

    jobs:onGrowthFinished(4, true)
    assertEquals(#world.calls, 0, "not while growth's still running")

    jobs:onGrowthFinished(4, false)
    assertEquals(#world.calls, 2)
    assertEquals(world.calls[1][1], "transition")
    assertEquals(world.calls[1][3], STATE.DECLINED)
    assertEquals(world.calls[1][4], TheContractorRelationships.DECLINE_REASON.MOVED_ON)
    assertEquals(world.calls[2][1], "miss")
    assertEquals(world.calls[2][3], true, "no penalty")
    assertEquals(world.calls[2][4], true, "quiet: the notice says why")
    assertEquals(#world.notices, 1)
    assertEquals(world.notices[1].ttlMonths, TheContractorJobs.MOVED_ON_NOTICE_MONTHS)
end)

test("a job still due, an allocated one, or one on a player's field carries on", function()
    local world, jobs = setupMonthEnd()
    local STATE = TheContractorJob.STATE
    world:addField(1, { fruitTypeIndex = FruitType.WHEAT, growthState = 1 })
    world:addField(2, { fruitTypeIndex = FruitType.WHEAT, growthState = 2 })
    world:addField(3, { fruitTypeIndex = FruitType.WHEAT, growthState = WHEAT_CUT })
    world:addJob(1, "roll", 1, STATE.OFFERED)                                -- still just sown
    world:addJob(2, "roll", 2, STATE.ALLOCATED)                              -- its field doesn't grow
    world:addJob(3, "roll", 2, STATE.ACCEPTED, { wasUnallocated = true })   -- nor this one's
    world:addJob(4, "roll", 2, STATE.ACCEPTED, { ownField = true })
    world:addJob(5, "roll", 2, STATE.ACCEPTED, { customerFarmId = 2 })
    world:addJob(6, "mulch", 3, STATE.OFFERED)                               -- stubble stays stubble
    world:addJob(7, "lime", 2, STATE.OFFERED)                                -- not a type that ends so

    jobs:endJobsMovedOn()

    assertEquals(#world.calls, 0)
end)

test("a catch crop grown past what a mulcher takes ends its job; a different crop sown does too", function()
    local world, jobs = setupMonthEnd()
    local STATE = TheContractorJob.STATE
    world:addField(1, { fruitTypeIndex = FruitType.OILSEEDRADISH, growthState = RADISH_CUT + 1 })
    world:addField(2, { fruitTypeIndex = FruitType.OILSEEDRADISH, growthState = 3 })
    local radish = world:addJob(1, "mulch", 1, STATE.OFFERED)
    radish.fruitTypeName = "RADISH"
    world:addJob(2, "mulch", 2, STATE.OFFERED)                               -- booked for wheat
    TheContractorJobGeneration.getFruitTypeIndexByName = function(name)
        return name == "RADISH" and FruitType.OILSEEDRADISH or FruitType.WHEAT
    end

    jobs:endJobsMovedOn()

    assertEquals(#world.calls, 2)
    assertEquals(world.calls[1][2], 1)
    assertEquals(world.calls[2][2], 2)
end)

test("an offer withdrawn because the field moved on costs no relationship or reputation", function()
    setupMonthEnd()
    local relationships = TheContractorRelationships.new()
    local adjusted = false
    relationships.adjust = function() adjusted = true end
    relationships:onJobDeclined({ farmId = 1, customerId = 5 }, TheContractorRelationships.DECLINE_REASON.MOVED_ON)
    assertTrue(not adjusted)
    assertTrue(TheContractorRelationships.isBlameless(TheContractorRelationships.DECLINE_REASON.MOVED_ON))
    assertTrue(TheContractorRelationships.isBlameless(TheContractorRelationships.DECLINE_REASON.LAND_SOLD))
    assertEquals(TheContractorRelationships.isBlameless(TheContractorRelationships.DECLINE_REASON.LAPSED), false)
end)

test("finished, only the strips still needing rolling are rolled", function()
    local world = setup()
    world:addField(7, { fruitTypeIndex = FruitType.WHEAT, growthState = 1 })
    loadPreparation(world)

    local task = FieldUpdateTask.new()
    assertTrue(TCFieldPreparation.FINISHES.roll(task, job("roll", 7, { fruitTypeIndex = FruitType.WHEAT })))

    assertEquals(#task.filters, 1)
    assertEquals(task.filters[1].mapId, FieldDensityMap.ROLLER_LEVEL)
    assertEquals(task.filters[1].compare[1], DensityValueCompareType.GREATER)
    assertEquals(task.filters[1].compare[2], 0)
    assertEquals(task.values.setGroundType[1], FieldGroundType.ROLLER_LINES)
    assertEquals(task.values.setRollerLevel[1], 0)
end)

-- A mulch job's finish task, with the raw density writes it asked for.
local function finishMulch(world, fruitTypeIndex)
    local task = FieldUpdateTask.new()
    local writes = {}
    task.setValue = function(_, mapId, _, _, value, ...)
        table.insert(writes, { mapId = mapId, value = value, filters = { ... } })
    end
    local finished = TCFieldPreparation.FINISHES.mulch(task, job("mulch", 7, { fruitTypeIndex = fruitTypeIndex }))
    return finished, task, writes
end

local function setupMulchFinish()
    local world = setup()
    loadPreparation(world)
    FieldDensityMap.SPRAY_TYPE = "SPRAY_TYPE"
    DensityValueCompareType.NOTEQUAL = "NOTEQUAL"
    FieldChopperType = { getValueByType = function(chopperType) return chopperType == "STRAW" and 5 or nil end }
    world.crops[FruitType.WHEAT].terrainDataPlaneId = "wheatPlane"
    world.crops[FruitType.WHEAT].mulcherChopperType = "STRAW"
    world.crops[FruitType.OILSEEDRADISH].terrainDataPlaneId = "radishPlane"
    world.mapHasWeed = true
    g_currentMission.weedSystem = {
        getMapHasWeed = function() return world.mapHasWeed end,
        getDensityMapData = function() return "weeds", 0, 4 end,
        getMulcherReplacements = function() return { weed = { replacements = { [3] = 0 } } } end,
    }
    return world
end

test("finished, the strips missed get the mulcher's straw, and lose their weeds", function()
    local world = setupMulchFinish()
    local finished, task, writes = finishMulch(world, FruitType.WHEAT)

    assertTrue(finished)
    assertEquals(#writes, 3)
    assertEquals(writes[1].mapId, "SPRAY_TYPE")
    assertEquals(writes[1].value, 5)
    assertEquals(writes[1].filters[1].mapId, "wheatPlane", "straw only where there's crop to mulch")
    assertEquals(writes[1].filters[1].compare[1], DensityValueCompareType.BETWEEN)
    assertEquals(writes[1].filters[1].compare[2], 2)
    assertEquals(writes[1].filters[1].compare[3], WHEAT_CUT)
    assertEquals(writes[1].filters[2].compare[2], WHEAT_MULCHED)
    assertEquals(writes[2].mapId, "wheatPlane", "the crop after its straw")
    assertEquals(writes[2].value, WHEAT_MULCHED)
    assertEquals(writes[3].mapId, "weeds")
    assertEquals(writes[3].value, 0)
    assertEquals(writes[3].filters[1].compare[2], 3)
    assertEquals(task.values.clearCultivatedFruit, nil, "the mulched crop stays")
end)

test("finished, the whole field reads as mulched, tramlines and all", function()
    local world = setupMulchFinish()
    local _, task = finishMulch(world, FruitType.WHEAT)
    assertEquals(#(task.filters or {}), 0, "the level isn't held to the strips missed")
    assertEquals(task.values.setStubbleShredLevel[1], 1)
end)

test("finished, a crop with no mulched state goes, and one with no straw leaves none", function()
    local world = setupMulchFinish()
    world.mapHasWeed = false
    local finished, task, writes = finishMulch(world, FruitType.OILSEEDRADISH)
    assertTrue(finished)
    assertEquals(#writes, 0)
    assertTrue(task.values.clearCultivatedFruit ~= nil, "no crop left")
    assertEquals(task.values.setFruit, nil, "not the crop's type at state 0")
    assertEquals(task.values.setStubbleShredLevel[1], 1)

    assertEquals(finishMulch(world, nil), false, "no crop, nothing to finish")
end)

test("on the farm's own field, the levels the player's work left decide", function()
    local world = setup()
    world:load("src/util/TCOwnFieldJobs.lua")
    local rules = TCOwnFieldJobs.OWN_FIELD_RULES

    assertTrue(rules.roll({ fruitTypeIndex = FruitType.WHEAT, growthState = 1, rollerLevel = 1 }))
    assertEquals(rules.roll({ fruitTypeIndex = FruitType.WHEAT, growthState = 1, rollerLevel = 0 }), false,
        "rolled already")
    assertEquals(rules.roll({ fruitTypeIndex = FruitType.WHEAT, growthState = 2, rollerLevel = 1 }), false,
        "up already")

    assertTrue(rules.mulch({ fruitTypeIndex = FruitType.WHEAT, growthState = WHEAT_CUT, stubbleShredLevel = 0 }))
    assertEquals(rules.mulch({ fruitTypeIndex = FruitType.WHEAT, growthState = WHEAT_CUT, stubbleShredLevel = 1 }),
        false, "mulched since the harvest")
    assertEquals(rules.mulch({ fruitTypeIndex = FruitType.WHEAT, growthState = 3, stubbleShredLevel = 0 }), false,
        "a growing crop")
end)
