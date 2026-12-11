-- A completed job's field finished off (TCFieldPreparation.finishField), as
-- vanilla's contracts finish theirs: only what the job's work changes, over
-- the whole field (208: plough, cultivate and sow only where their work
-- didn't reach), then the field's state read again so the next offer sees
-- the work done, not the strip the threshold left at its centre.

local GRASS_CUT_STATE = 5
local OAT_CUT_STATE = 10
local LIME_MAX = 3
local ROLLER_MAX = 1

local function setup()
    local world = stubs.install()

    FruitType = { UNKNOWN = 0, GRASS = 1, OAT = 2 }
    local fruits = {
        [FruitType.GRASS] = { index = FruitType.GRASS, cutState = GRASS_CUT_STATE },
        [FruitType.OAT] = { index = FruitType.OAT, cutState = OAT_CUT_STATE, needsRolling = true,
            terrainDataPlaneId = "oatPlane", startStateChannel = 0, numStateChannels = 4,
            getDefaultSowingGroundType = function() return "SOWN" end },
    }
    world.fruits = fruits
    g_fruitTypeManager = { getFruitTypeByIndex = function(_, index) return fruits[index] end }
    local groundValues = { STUBBLE_TILLAGE = 2, CULTIVATED = 3, SEEDBED = 4, PLOWED = 5 }
    FieldGroundType = { PLOWED = "PLOWED", CULTIVATED = "CULTIVATED", STUBBLE_TILLAGE = "STUBBLE_TILLAGE",
        SEEDBED = "SEEDBED", getValueByType = function(groundType) return groundValues[groundType] end }
    FieldDensityMap = { LIME_LEVEL = "LIME_LEVEL", ROLLER_LEVEL = "ROLLER_LEVEL", GROUND_TYPE = "GROUND_TYPE" }
    DensityValueCompareType = { GREATER = "GREATER", EQUAL = "EQUAL", BETWEEN = "BETWEEN" }
    DensityMapFilter = {
        new = function(mapId)
            return { mapId = mapId, setValueCompareParams = function(self, ...) self.compare = { ... } end }
        end,
    }
    Platform = { gameplay = { useRolling = true } }
    FillType = { GRASS_WINDROW = 31, ALFALFA_WINDROW = 32, DRYGRASS_WINDROW = 33, DRYALFALFA_WINDROW = 34 }
    -- Fill type -> height type, the way the density height map knows them.
    local heightTypes = {
        [FillType.GRASS_WINDROW] = { index = 7 }, [FillType.ALFALFA_WINDROW] = { index = 8 },
        [FillType.DRYGRASS_WINDROW] = { index = 9 }, [FillType.DRYALFALFA_WINDROW] = { index = 10 },
    }
    g_densityMapHeightManager = {
        getDensityMapHeightTypeByFillTypeIndex = function(_, fillTypeIndex) return heightTypes[fillTypeIndex] end,
    }
    DensityMapHeightUtil = { terrainDetailHeightId = "heightMap", typeFirstChannel = 0, typeNumChannels = 5 }
    g_currentMission.fieldGroundSystem = {
        getMaxValue = function(_, map)
            if map == FieldDensityMap.LIME_LEVEL then
                return LIME_MAX
            end
            return map == FieldDensityMap.ROLLER_LEVEL and ROLLER_MAX or nil
        end,
        getDensityMapData = function(_, map) return map == FieldDensityMap.GROUND_TYPE and "groundMap" or nil, 0, 4 end,
    }
    g_currentMission.weedSystem = {
        getHerbicideReplacements = function() return { weed = { replacements = { [2] = 6, [3] = 7 } } } end,
        getDensityMapData = function() return "weedMap", 0, 4 end,
    }

    -- Every task that reaches the density maps, with what was set on it.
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
    world.refreshed = {}
    world.fields = {}
    g_fieldManager = {
        getFieldById = function(_, id) return world.fields[id] end,
        addFieldUpdateTask = function(_, task, immediate)
            task.immediate = immediate
            table.insert(world.tasks, task)
        end,
    }
    world.fields[9] = {
        getId = function() return 9 end,
        updateState = function() table.insert(world.refreshed, 9) end,
    }

    TheContractorJobGeneration = {
        JOB_TYPES = {
            harvest = {}, mow = {}, sow = {},
            plow = { doneGroundTypes = { "PLOWED" } },
            cultivate = { doneGroundTypes = { "STUBBLE_TILLAGE", "CULTIVATED", "SEEDBED" } },
            fertilize = {}, lime = {},
            herbicide = {}, weed = {}, hoe = {}, stonePick = {}, tedder = {}, bale = {},
            emergencyRefuel = { offField = true },
        },
        getGrassWindrows = function(fruitTypeIndex)
            return world.grassWindrows[fruitTypeIndex]
        end,
        getBaleWindrowFillType = function() return nil end,
    }
    world.grassWindrows = {}
    world:load("src/util/TCFieldPreparation.lua")
    -- 208: how much of the field is each ground type value, by value.
    world.groundShares = {}
    TCFieldPreparation.measureGroundShare = function(_, firstValue, lastValue)
        local share = 0
        for value = firstValue, lastValue do
            share = share + (world.groundShares[value] or 0)
        end
        return share
    end
    return world
end

local function job(jobType, extra)
    local result = { id = 22, jobType = jobType, fieldId = 9 }
    for key, value in pairs(extra or {}) do
        result[key] = value
    end
    function result:getFruitTypeIndex() return self.fruitTypeIndex end
    return result
end

-- The one task finishField sent, after checking it was applied at once and
-- the field read again.
local function finished(world, theJob, numTasks)
    assertTrue(TCFieldPreparation.finishField(theJob), "finished")
    assertEquals(#world.tasks, numTasks or 1, "tasks sent")
    assertEquals(world.tasks[1].immediate, true, "applied at once")
    assertEquals(world.refreshed[1], 9, "the field read again")
    return world.tasks[1].values
end

local function assertOnly(values, expected)
    for method in pairs(values) do
        assertTrue(expected[method], "nothing else set: " .. method)
    end
end

-- 208: a sow job finishes only where its crop's plane has nothing: the
-- ground and roller level first, then the crop, both under that filter.
local function assertUnsownFilter(task)
    assertEquals(#task.filters, 1, "one filter")
    assertEquals(task.filters[1].mapId, "oatPlane", "the crop's own plane")
    assertEquals(task.filters[1].compare[1], DensityValueCompareType.EQUAL)
    assertEquals(task.filters[1].compare[2], 0, "nothing on it yet")
end

test("a sow job's unsown strips get its crop, just sown, on its own sowing ground", function()
    local world = setup()
    local values = finished(world, job("sow", { fruitTypeIndex = FruitType.OAT }), 2)
    assertEquals(values.setGroundType[1], "SOWN", "the crop's own sowing ground, first")
    assertOnly(values, { setField = true, setGroundType = true, setRollerLevel = true })
    assertUnsownFilter(world.tasks[1])

    local crop = world.tasks[2]
    assertEquals(crop.immediate, true)
    assertEquals(crop.values.setFruit[1], FruitType.OAT)
    assertEquals(crop.values.setFruit[2], TCFieldPreparation.SOWN_GROWTH_STATE)
    assertOnly(crop.values, { setField = true, setFruit = true })
    assertUnsownFilter(crop)
end)

test("a sow job's unsown strips need rolling only when the crop does and the game rolls", function()
    local world = setup()
    local values = finished(world, job("sow", { fruitTypeIndex = FruitType.OAT }), 2)
    assertEquals(values.setRollerLevel[1], ROLLER_MAX, "needs rolling, as the seeder leaves it")

    world = setup()
    world.fruits[FruitType.OAT].needsRolling = false
    values = finished(world, job("sow", { fruitTypeIndex = FruitType.OAT }), 2)
    assertEquals(values.setRollerLevel[1], 0, "a crop that needs no rolling")

    world = setup()
    Platform.gameplay.useRolling = false
    values = finished(world, job("sow", { fruitTypeIndex = FruitType.OAT }), 2)
    assertEquals(values.setRollerLevel, nil, "no rolling in this game: left alone")
end)

test("a mow or harvest job's crop is left cut", function()
    local world = setup()
    local values = finished(world, job("mow", { fruitTypeIndex = FruitType.GRASS }), 2)
    assertEquals(values.setFruit[1], FruitType.GRASS)
    assertEquals(values.setFruit[2], GRASS_CUT_STATE)
    assertOnly(values, { setField = true, setFruit = true })

    world = setup()
    values = finished(world, job("harvest", { fruitTypeIndex = FruitType.OAT }))
    assertEquals(values.setFruit[2], OAT_CUT_STATE)
    assertOnly(values, { setField = true, setFruit = true })
end)

-- A clearing task (the second sent, by default): its height cleared, only
-- where the height map holds the given height type.
local function assertClearsWindrow(world, heightTypeIndex, taskIndex)
    local task = world.tasks[taskIndex or 2]
    assertEquals(task.immediate, true, "applied at once")
    assertOnly(task.values, { setField = true, clearHeight = true })
    assertTrue(task.values.clearHeight ~= nil, "height cleared")
    assertEquals(#task.filters, 1, "one filter")
    assertEquals(task.filters[1].mapId, "heightMap")
    assertEquals(task.filters[1].compare[1], DensityValueCompareType.EQUAL)
    assertEquals(task.filters[1].compare[2], heightTypeIndex)
end

test("a mow job's swaths are cleared off the field, as vanilla's mow contract does", function()
    local world = setup()
    finished(world, job("mow", { fruitTypeIndex = FruitType.GRASS }), 2)
    assertClearsWindrow(world, 7)
end)

test("a map's own grass has its own fresh windrow cleared", function()
    local world = setup()
    FruitType.ALFALFA = 3
    world.grassWindrows[FruitType.ALFALFA] = { fresh = FillType.ALFALFA_WINDROW, dry = 99 }
    local alfalfa = { index = FruitType.ALFALFA, cutState = 4 }
    local fruitByIndex = g_fruitTypeManager.getFruitTypeByIndex
    g_fruitTypeManager.getFruitTypeByIndex = function(manager, index)
        return index == FruitType.ALFALFA and alfalfa or fruitByIndex(manager, index)
    end
    finished(world, job("mow", { fruitTypeIndex = FruitType.ALFALFA }), 2)
    assertClearsWindrow(world, 8)
end)

-- A tedder job changes no ground state: only its windrows go.
local function tedded(world, theJob)
    assertTrue(TCFieldPreparation.finishField(theJob), "finished")
    assertEquals(#world.tasks, 2, "a clearing task per windrow, nothing else")
    assertEquals(world.refreshed[1], 9, "the field read again")
end

test("a tedder job's hay and the grass it left are cleared off the field, as vanilla's tedder contract does", function()
    local world = setup()
    tedded(world, job("tedder", { fruitTypeIndex = FruitType.GRASS }))
    assertClearsWindrow(world, 7, 1)
    assertClearsWindrow(world, 9, 2)
end)

test("a tedder job from before 181, with no crop, clears grass and hay", function()
    local world = setup()
    tedded(world, job("tedder"))
    assertClearsWindrow(world, 7, 1)
    assertClearsWindrow(world, 9, 2)
end)

test("a tedder job on a map's own grass clears its own fresh and dry windrows", function()
    local world = setup()
    FruitType.ALFALFA = 3
    world.grassWindrows[FruitType.ALFALFA] = { fresh = FillType.ALFALFA_WINDROW, dry = FillType.DRYALFALFA_WINDROW }
    tedded(world, job("tedder", { fruitTypeIndex = FruitType.ALFALFA }))
    assertClearsWindrow(world, 8, 1)
    assertClearsWindrow(world, 10, 2)
end)

test("a mow job's field is still finished when its windrow has no height type", function()
    local world = setup()
    g_densityMapHeightManager.getDensityMapHeightTypeByFillTypeIndex = function() return nil end
    finished(world, job("mow", { fruitTypeIndex = FruitType.GRASS }), 1)
end)

-- 208: a tillage pass: no crop and the given ground, only where the
-- ground type compares as given.
local function assertTillagePass(task, groundType, compare)
    assertEquals(task.immediate, true, "applied at once")
    assertEquals(task.values.setFruit[1], FruitType.UNKNOWN)
    assertEquals(task.values.setGroundType[1], groundType)
    assertOnly(task.values, { setField = true, setFruit = true, setGroundType = true })
    assertEquals(#task.filters, 1, "one filter")
    assertEquals(task.filters[1].mapId, "groundMap")
    for i, value in ipairs(compare) do
        assertEquals(task.filters[1].compare[i], value)
    end
end

test("plow finishes only the ground it didn't plough", function()
    local world = setup()
    world.groundShares[5] = 0.9
    finished(world, job("plow"), 2)
    assertTillagePass(world.tasks[1], FieldGroundType.PLOWED, { DensityValueCompareType.BETWEEN, 0, 4 })
    assertTillagePass(world.tasks[2], FieldGroundType.PLOWED, { DensityValueCompareType.GREATER, 5 })
end)

test("cultivate finishes the strips it missed with the tillage it left most of", function()
    local world = setup()
    world.groundShares[2] = 0.2
    world.groundShares[3] = 0.1
    world.groundShares[4] = 0.65
    finished(world, job("cultivate"), 2)
    assertTillagePass(world.tasks[1], FieldGroundType.SEEDBED, { DensityValueCompareType.BETWEEN, 0, 1 })
    assertTillagePass(world.tasks[2], FieldGroundType.SEEDBED, { DensityValueCompareType.GREATER, 4 })

    world = setup()
    world.groundShares[2] = 0.9
    finished(world, job("cultivate"), 2)
    assertEquals(world.tasks[1].values.setGroundType[1], FieldGroundType.STUBBLE_TILLAGE, "shallow cultivation")
end)

test("cultivate with no worked ground to go by leaves it cultivated", function()
    local world = setup()
    finished(world, job("cultivate"), 2)
    assertEquals(world.tasks[1].values.setGroundType[1], FieldGroundType.CULTIVATED)
    assertEquals(world.tasks[2].values.setGroundType[1], FieldGroundType.CULTIVATED)
end)

test("spreading jobs set only their own level", function()
    local world = setup()
    local values = finished(world, job("fertilize", { startState = 1 }))
    assertEquals(values.setSprayLevel[1], 2, "one up from the start, what the job counts")
    assertOnly(values, { setField = true, setSprayLevel = true })

    world = setup()
    values = finished(world, job("lime"))
    assertEquals(values.setLimeLevel[1], LIME_MAX)
    assertOnly(values, { setField = true, setLimeLevel = true })
end)

test("herbicide kills only the weeds there are", function()
    local world = setup()
    local values = finished(world, job("herbicide", { startState = 3 }))
    assertEquals(values.setWeedState[1], 7, "what herbicide turns them into")
    local filter = world.tasks[1].filters[1]
    assertEquals(filter.mapId, "weedMap")
    assertEquals(filter.compare[1], DensityValueCompareType.GREATER)
    assertEquals(filter.compare[2], 0)
end)

test("weeding, hoeing and stone picking clear what they clear", function()
    for _, jobType in ipairs({ "weed", "hoe" }) do
        local world = setup()
        local values = finished(world, job(jobType))
        assertEquals(values.setWeedState[1], 0, jobType)
        assertOnly(values, { setField = true, setWeedState = true })
    end
    local world = setup()
    local values = finished(world, job("stonePick"))
    assertEquals(values.setStoneLevel[1], 0)
    assertOnly(values, { setField = true, setStoneLevel = true })
end)

test("jobs with no field state of their own, or no field, are left alone", function()
    for _, theJob in ipairs({ job("bale"), job("emergencyRefuel"), job("unknownType") }) do
        local world = setup()
        assertEquals(TCFieldPreparation.finishField(theJob), false, theJob.jobType)
        assertEquals(#world.tasks, 0, theJob.jobType)
    end
    local world = setup()
    assertEquals(TCFieldPreparation.finishField(job("plow", { fieldId = 4 })), false, "a field that's gone")
    assertEquals(#world.tasks, 0)
end)

test("a job that can't say how its field ends up leaves it as it is", function()
    local cases = {
        job("sow"), job("mow", { fruitTypeIndex = 99 }), job("fertilize"), job("herbicide", { startState = 1 }),
    }
    for _, theJob in ipairs(cases) do
        local world = setup()
        assertEquals(TCFieldPreparation.finishField(theJob), false, theJob.jobType)
        assertEquals(#world.tasks, 0, theJob.jobType)
        assertEquals(#world.refreshed, 0, theJob.jobType)
    end
end)

test("only the server finishes a field", function()
    local world = setup()
    g_currentMission.getIsServer = function() return false end
    assertEquals(TCFieldPreparation.finishField(job("plow")), false)
    assertEquals(#world.tasks, 0)
end)
