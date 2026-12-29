-- 208: a plough, cultivate or sow job's field left as it's found at
-- allocation when it can still be worked for the job (at most 2% already
-- done, no growing crop; for a sow, no crop and sowable ground), forced to
-- the job's starting state otherwise; and a tedder job's grass laid spread,
-- as mown, rather than in windrows.

local SOWABLE_FIRST, SOWABLE_LAST = 2, 7

local function setup()
    local world = stubs.install()

    FruitType = { UNKNOWN = 0, WHEAT = 1, BARLEY = 2, CANOLA = 3 }
    -- Growing 1-4, harvestable 5-6, withered 7, cut 8. Wheat and barley
    -- share a density plane; canola has its own.
    local function crop(index, planeId)
        return { index = index, terrainDataPlaneId = planeId, startStateChannel = 0, numStateChannels = 4,
            getIsCut = function(_, growthState) return growthState == 8 end,
            getIsWithered = function(_, growthState) return growthState == 7 end }
    end
    local crops = {
        [FruitType.WHEAT] = crop(FruitType.WHEAT, "cerealPlane"),
        [FruitType.BARLEY] = crop(FruitType.BARLEY, "cerealPlane"),
        [FruitType.CANOLA] = crop(FruitType.CANOLA, "canolaPlane"),
    }
    g_fruitTypeManager = {
        getFruitTypeByIndex = function(_, index) return crops[index] end,
        getFruitTypes = function() return { crops[1], crops[2], crops[3] } end,
    }

    local groundValues = { STUBBLE_TILLAGE = 2, CULTIVATED = 3, SEEDBED = 4, PLOWED = 5 }
    FieldGroundType = { STUBBLE_TILLAGE = "STUBBLE_TILLAGE", CULTIVATED = "CULTIVATED", SEEDBED = "SEEDBED",
        PLOWED = "PLOWED", getValueByType = function(groundType) return groundValues[groundType] end }
    FieldDensityMap = { GROUND_TYPE = "GROUND_TYPE" }
    DensityValueCompareType = { GREATER = "GREATER", EQUAL = "EQUAL", BETWEEN = "BETWEEN" }
    g_currentMission.fieldGroundSystem = {
        getSowableRange = function() return SOWABLE_FIRST, SOWABLE_LAST end,
        getDensityMapData = function() return "groundMap", 0, 4 end,
    }

    world.tasks = {}
    FieldUpdateTask = {
        new = function()
            local task = { values = {} }
            return setmetatable(task, { __index = function(_, method)
                return function(self, ...) self.values[method] = { ... } end
            end })
        end,
    }
    world.fieldState = { isValid = true, fruitTypeIndex = FruitType.WHEAT, growthState = 8 }
    world.field = {
        getId = function() return 9 end,
        getAngle = function() return 0 end,
        getFieldState = function() return world.fieldState end,
    }
    g_fieldManager = {
        getFieldById = function(_, id) return id == 9 and world.field or nil end,
        addFieldUpdateTask = function(_, task) table.insert(world.tasks, task) end,
    }

    TheContractorJobGeneration = {
        JOB_TYPES = {
            plow = { doneGroundTypes = { "PLOWED" } },
            cultivate = { doneGroundTypes = { "STUBBLE_TILLAGE", "CULTIVATED", "SEEDBED" } },
            sow = {},
        },
    }
    FieldCourseSettings = { new = function() return {} end }
    world:load("src/util/TCFieldPreparation.lua")

    -- The field's ground, as a share per ground type value; its crops, as a
    -- share per density plane (each plane read is recorded).
    world.groundShares = {}
    TCFieldPreparation.measureGroundShare = function(_, firstValue, lastValue)
        local share = 0
        for value = firstValue, lastValue do
            share = share + (world.groundShares[value] or 0)
        end
        return share
    end
    world.planeShares = {}
    world.planesRead = {}
    TCFieldPreparation.measureShare = function(_, mapId, _, _, compareType, value)
        assertEquals(compareType, DensityValueCompareType.GREATER, "any crop, at any state")
        assertEquals(value, 0)
        table.insert(world.planesRead, mapId)
        return world.planeShares[mapId] or 0
    end
    return world
end

local function job(jobType)
    return { id = 22, jobType = jobType, fieldId = 9, spawnedBaleIds = {},
        getFruitTypeIndex = function() return nil end }
end

local function asFound(world, jobType)
    return (TCFieldPreparation.isUsableAsFound(job(jobType), world.field))
end

test("a stubble field nobody's touched is ploughed and cultivated as it is", function()
    local world = setup()
    world.groundShares[13] = 1
    assertTrue(asFound(world, "plow"), "plough")
    assertTrue(asFound(world, "cultivate"), "cultivate")
end)

test("a withered crop or a bare field can be worked as it is", function()
    local world = setup()
    world.fieldState.growthState = 7
    assertTrue(asFound(world, "cultivate"), "withered")
    world.fieldState.fruitTypeIndex = FruitType.UNKNOWN
    assertTrue(asFound(world, "plow"), "nothing growing")
end)

test("a field the work's already done on, past 2%, has moved on", function()
    local world = setup()
    world.groundShares[4] = 0.02
    assertTrue(asFound(world, "cultivate"), "2% is still untouched")
    world.groundShares[4] = 0.03
    assertEquals(asFound(world, "cultivate"), false, "seedbed counts as cultivated")
    assertTrue(asFound(world, "plow"), "but not as ploughed")
    world.groundShares[5] = 0.03
    assertEquals(asFound(world, "plow"), false)
end)

test("a field sown since the offer has moved on", function()
    local world = setup()
    world.fieldState.growthState = 3
    assertEquals(asFound(world, "plow"), false)
    assertEquals(asFound(world, "cultivate"), false)
end)

test("a sow job's field is sown as it is with no crop and sowable ground", function()
    local world = setup()
    world.groundShares[3] = 0.6
    world.groundShares[5] = 0.39
    world.groundShares[13] = 0.01
    assertTrue(asFound(world, "sow"))
    assertEquals(#world.planesRead, 2, "a shared density plane is read once")
end)

test("a sow job's field with a crop or unsowable ground has moved on", function()
    local world = setup()
    world.groundShares[3] = 1
    world.planeShares.canolaPlane = 0.03
    assertEquals(asFound(world, "sow"), false, "a crop on it")

    world = setup()
    world.groundShares[3] = 0.95
    world.groundShares[13] = 0.05
    assertEquals(asFound(world, "sow"), false, "stubble a seeder won't take")
end)

test("allocation leaves a usable field alone, and forces one that's moved on", function()
    local world = setup()
    world.groundShares[13] = 1
    assertTrue(TCFieldPreparation.prepareFieldForJob(job("cultivate")))
    assertEquals(#world.tasks, 0, "nothing painted")

    world.groundShares[3] = 0.5
    assertTrue(TCFieldPreparation.prepareFieldForJob(job("cultivate")))
    assertEquals(#world.tasks, 1)
    assertEquals(world.tasks[1].values.setGroundType[1], FieldGroundType.PLOWED, "the job's starting ground")
    assertTrue(world.tasks[1].values.clearCultivatedFruit ~= nil, "every crop's plane cleared")
end)

test("tedding's grass is spread in lanes, as mown, at least as thick as the ground shows", function()
    setup()
    local settings, dropWidth, litersPerMetre = TCFieldPreparation.getWindrowLayout(3, 4, true, 1)
    assertEquals(settings.implementWidth, TCFieldPreparation.SPREAD_COURSE_WIDTH)
    assertEquals(settings.numHeadlands, TCFieldPreparation.SPREAD_HEADLANDS)
    assertEquals(dropWidth, TCFieldPreparation.SPREAD_DROP_WIDTH)
    assertTrue(dropWidth < settings.implementWidth, "lanes overlap nowhere")
    assertNear(litersPerMetre, 4 * dropWidth, 0.001, "the crop's own rate over the drop")

    local _, _, thin = TCFieldPreparation.getWindrowLayout(3, 0.5, true, 1)
    assertNear(thin, 1 * dropWidth, 0.001, "raised to the least the height map shows")
end)

test("baling's crop still lies in windrows along the course", function()
    setup()
    local settings, dropWidth, litersPerMetre = TCFieldPreparation.getWindrowLayout(3, 4, false, 1)
    assertEquals(settings.implementWidth, TCFieldPreparation.WINDROW_COURSE_WIDTH)
    assertEquals(dropWidth, TCFieldPreparation.WINDROW_DROP_WIDTH)
    assertEquals(litersPerMetre, nil, "the field's worth spread over the course")
    settings = TCFieldPreparation.getWindrowLayout(8, 4, false, 1)
    assertEquals(settings.implementWidth, TCFieldPreparation.WINDROW_COURSE_WIDTH_LARGE, "a big field")
end)

-- A crop to be cut (harvest, mow, silage) stands at its best yield ---------------

-- Prepares a mow job's field for a crop with these yield scales by state
-- (harvestable from its first to its last) and returns the state it's set to.
local function preparedState(world, first, last, yieldScales)
    local fruitType = {
        maxHarvestingGrowthState = last,
        getMinHarvestingGrowthState = function() return first end,
        getIsHarvestReady = function(_, state) return state >= first and state <= last end,
        getYieldScale = function(_, state) return yieldScales[state] or 1 end,
        getDefaultSowingGroundType = function() return "SOWN" end,
    }
    g_fruitTypeManager.getFruitTypeByIndex = function() return fruitType end
    TheContractorJobGeneration.JOB_TYPES.mow = {}
    local mow = job("mow")
    mow.getFruitTypeIndex = function() return 4 end
    TCFieldPreparation.prepareFieldForJob(mow)
    return world.tasks[1].values.setFruit[2]
end

test("grass that gives half a stage early stands at its full yield", function()
    assertEquals(preparedState(setup(), 3, 4, { [3] = 0.5 }), 4)
end)

test("a crop that gives the same at every ripe stage stands at its first", function()
    assertEquals(preparedState(setup(), 5, 7, {}), 5)
end)
