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
    local groundValues = { STUBBLE_TILLAGE = 2, CULTIVATED = 3, SEEDBED = 4, PLOWED = 5, RIDGE = 7, SOWN = 8,
        DIRECT_SOWN = 9, PLANTED = 10, RIDGE_SOWN = 11 }
    FieldGroundType = { PLOWED = "PLOWED", CULTIVATED = "CULTIVATED", STUBBLE_TILLAGE = "STUBBLE_TILLAGE",
        SEEDBED = "SEEDBED", RIDGE = "RIDGE", SOWN = "SOWN", DIRECT_SOWN = "DIRECT_SOWN", PLANTED = "PLANTED",
        RIDGE_SOWN = "RIDGE_SOWN", getValueByType = function(groundType) return groundValues[groundType] end }
    FieldDensityMap = { LIME_LEVEL = "LIME_LEVEL", ROLLER_LEVEL = "ROLLER_LEVEL", GROUND_TYPE = "GROUND_TYPE" }
    DensityValueCompareType = { GREATER = "GREATER", EQUAL = "EQUAL", NOTEQUAL = "NOTEQUAL", BETWEEN = "BETWEEN" }
    DensityMapFilter = {
        new = function(mapId)
            return { mapId = mapId, setValueCompareParams = function(self, ...) self.compare = { ... } end }
        end,
    }
    Platform = { gameplay = { useRolling = true } }
    FieldSprayType = { NONE = "NONE" }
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
        -- Stubble tillage to ridge, as vanilla's.
        getSowableRange = function() return 2, 7 end,
    }
    g_currentMission.weedSystem = {
        getHerbicideReplacements = function() return { weed = { replacements = { [2] = 6, [3] = 7 } } } end,
        getDensityMapData = function() return "weedMap", 0, 4 end,
    }

    -- Every task that reaches the density maps, with what was set on it.
    world.tasks = {}
    FieldUpdateTask = {
        new = function()
            local task = { values = {}, filters = {}, sets = {} }
            function task:addFilter(filter) table.insert(self.filters, filter) end
            -- Raw density map sets, in order, with their own filters.
            function task:setValue(mapId, firstChannel, numChannels, value, ...)
                table.insert(self.sets, { mapId = mapId, value = value, filters = { ... } })
            end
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

-- 208: a sow job finishes only the strips its work didn't reach: the
-- spray layer cleared and the roller level, then the ground, where the
-- ground's still sowable, as vanilla's seeder writes them, then the crop
-- where its crop's plane has nothing. Each its own task: one task writes
-- its ground before its spray type and roller level, and sown ground no
-- longer passes the sowable filter.
local function assertSowableFilter(task)
    assertEquals(#task.filters, 1, "one filter")
    assertEquals(task.filters[1].mapId, "groundMap", "the ground, as the seeder reads it")
    assertEquals(task.filters[1].compare[1], DensityValueCompareType.BETWEEN)
    assertEquals(task.filters[1].compare[2], 2, "stubble tillage")
    assertEquals(task.filters[1].compare[3], 7, "to ridge")
end

local function assertUnsownFilter(task)
    assertEquals(#task.filters, 1, "one filter")
    assertEquals(task.filters[1].mapId, "oatPlane", "the crop's own plane")
    assertEquals(task.filters[1].compare[1], DensityValueCompareType.EQUAL)
    assertEquals(task.filters[1].compare[2], 0, "nothing on it yet")
end

test("a sow job's unsown strips get their soil, then their sowing ground, then the crop, each on its own", function()
    local world = setup()
    local soil = finished(world, job("sow", { fruitTypeIndex = FruitType.OAT }), 3)
    assertEquals(soil.setRollerLevel[1], ROLLER_MAX, "needs rolling, as the seeder leaves it")
    assertEquals(soil.setSprayType[1], FieldSprayType.NONE, "the lime or manure coat gone, as the seeder clears it")
    assertOnly(soil, { setField = true, setRollerLevel = true, setSprayType = true })
    assertSowableFilter(world.tasks[1])

    local ground = world.tasks[2]
    assertEquals(ground.values.setGroundType[1], "SOWN", "the crop's own sowing ground on a field with none")
    assertOnly(ground.values, { setField = true, setGroundType = true })
    assertSowableFilter(ground)

    local crop = world.tasks[3]
    assertEquals(crop.immediate, true)
    assertEquals(crop.values.setFruit[1], FruitType.OAT)
    assertEquals(crop.values.setFruit[2], TCFieldPreparation.SOWN_GROWTH_STATE)
    assertOnly(crop.values, { setField = true, setFruit = true })
    assertUnsownFilter(crop)
end)

test("a sow job's unsown strips get the ground the field's seeder left, not the crop's default", function()
    local world = setup()
    world.groundShares[8] = 0.05
    world.groundShares[10] = 0.8
    finished(world, job("sow", { fruitTypeIndex = FruitType.OAT }), 3)
    assertEquals(world.tasks[2].values.setGroundType[1], "PLANTED", "a planter's, like the rest of the field")
end)

test("a sow job's unsown strips need rolling only when the crop does and the game rolls", function()
    local world = setup()
    world.fruits[FruitType.OAT].needsRolling = false
    local values = finished(world, job("sow", { fruitTypeIndex = FruitType.OAT }), 3)
    assertEquals(values.setRollerLevel[1], 0, "a crop that needs no rolling")

    world = setup()
    Platform.gameplay.useRolling = false
    values = finished(world, job("sow", { fruitTypeIndex = FruitType.OAT }), 3)
    assertEquals(values.setRollerLevel, nil, "no rolling in this game: left alone")
    assertEquals(values.setSprayType[1], FieldSprayType.NONE, "the spray coat still cleared")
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

-- A map with weeds, on a save with them on unless weedsOff: the info
-- layer's blocking flag (value 1 on channel 3) and the sparse start state 1.
local function addWeeds(weedsOff)
    local weedSystem = g_currentMission.weedSystem
    weedSystem.getMapHasWeed = function() return true end
    weedSystem.getInfoLayerData = function() return "weedInfo", 0, 4 end
    weedSystem.getBlockingStateData = function() return 1, 3, 1 end
    weedSystem.getSparseStartState = function() return 1 end
    g_currentMission.missionInfo = g_currentMission.missionInfo or {}
    g_currentMission.missionInfo.weedsEnabled = not weedsOff
end

test("plough's missed strips lose their weeds, blocked from coming back", function()
    local world = setup()
    addWeeds()
    world.groundShares[5] = 0.9
    finished(world, job("plow"), 2)
    for _, task in ipairs(world.tasks) do
        assertEquals(task.values.setWeedState[1], 0, "weeds gone")
        assertEquals(#task.sets, 1, "one raw set")
        assertEquals(task.sets[1].mapId, "weedInfo", "the blocking flag")
        assertEquals(task.sets[1].value, 1)
        assertTrue(task.sets[1].filters[1] == task.filters[1], "only on the pass's strips")
    end
end)

test("cultivate's missed strips get the weeds a cultivator leaves", function()
    local world = setup()
    addWeeds()
    world.groundShares[3] = 0.9
    finished(world, job("cultivate"), 2)
    for _, task in ipairs(world.tasks) do
        assertEquals(task.values.setWeedState, nil, "set per blocking flag, below")
        assertEquals(#task.sets, 2)
        local cleared, sparse = task.sets[1], task.sets[2]
        assertEquals(cleared.mapId, "weedMap")
        assertEquals(cleared.value, 0, "none where blocked")
        assertEquals(cleared.filters[2].compare[1], DensityValueCompareType.EQUAL)
        assertEquals(sparse.mapId, "weedMap")
        assertEquals(sparse.value, 1, "sparse start elsewhere")
        assertEquals(sparse.filters[2].compare[1], DensityValueCompareType.NOTEQUAL)
        assertEquals(sparse.filters[2].mapId, "weedInfo")
        assertTrue(cleared.filters[1] == task.filters[1] and sparse.filters[1] == task.filters[1],
            "only on the pass's strips")
    end
end)

test("with weeds off for the save, tillage's missed strips are just cleared", function()
    for _, jobType in ipairs({ "plow", "cultivate" }) do
        local world = setup()
        addWeeds(true)
        finished(world, job(jobType), 2)
        assertEquals(world.tasks[1].values.setWeedState[1], 0, jobType)
        assertEquals(#world.tasks[1].sets, 0, jobType)
    end
end)

-- A map with stones on a save with them on, unless stonesOff (mask value 1,
-- levels 2 to 4), a spray type map, and the plough counter (top level 3).
local function addSoil(stonesOff, noPlowCounter)
    FieldDensityMap.SPRAY_TYPE = "SPRAY_TYPE"
    FieldDensityMap.PLOW_LEVEL = "PLOW_LEVEL"
    local fieldGroundSystem = g_currentMission.fieldGroundSystem
    local getMaxValue = fieldGroundSystem.getMaxValue
    fieldGroundSystem.getMaxValue = function(self, map)
        if map == FieldDensityMap.PLOW_LEVEL then
            return 3
        end
        return getMaxValue(self, map)
    end
    local mapIds = { GROUND_TYPE = "groundMap", SPRAY_TYPE = "sprayMap", PLOW_LEVEL = "plowMap" }
    fieldGroundSystem.getDensityMapData = function(_, map) return mapIds[map], 0, 4 end
    g_currentMission.stoneSystem = {
        getMapHasStones = function() return true end,
        getDensityMapData = function() return "stoneMap", 0, 3 end,
        getMinMaxValues = function() return 2, 4 end,
        getMaskValue = function() return 1 end,
    }
    g_currentMission.missionInfo = g_currentMission.missionInfo or {}
    g_currentMission.missionInfo.stonesEnabled = not stonesOff
    Platform.gameplay.usePlowCounter = not noPlowCounter
end

-- A task's raw sets on one map.
local function setsOn(task, mapId)
    local result = {}
    for _, set in ipairs(task.sets) do
        if set.mapId == mapId then
            table.insert(result, set)
        end
    end
    return result
end

test("plough's missed strips lose their spray, gain a stone level and don't need ploughing", function()
    local world = setup()
    addSoil()
    world.groundShares[5] = 0.9
    finished(world, job("plow"), 2)
    for _, task in ipairs(world.tasks) do
        local spray = setsOn(task, "sprayMap")
        assertEquals(#spray, 1)
        assertEquals(spray[1].value, 0, "spray type cleared")
        assertTrue(spray[1].filters[1] == task.filters[1], "only on the pass's strips")
        local plow = setsOn(task, "plowMap")
        assertEquals(#plow, 1)
        assertEquals(plow[1].value, 3, "plough level topped up")
        assertTrue(plow[1].filters[1] == task.filters[1], "only on the pass's strips")
        local stones = setsOn(task, "stoneMap")
        assertEquals(#stones, 3, "mask value and the two levels below the top")
        for i, from in ipairs({ 3, 2, 1 }) do
            assertEquals(stones[i].filters[2].compare[1], DensityValueCompareType.EQUAL)
            assertEquals(stones[i].filters[2].compare[2], from, "top first")
            assertEquals(stones[i].value, from + 1, "one level more")
            assertTrue(stones[i].filters[1] == task.filters[1], "only on the pass's strips")
        end
    end
end)

test("cultivate's missed strips lose their spray and gain a stone level, plough level left alone", function()
    local world = setup()
    addSoil()
    world.groundShares[3] = 0.9
    finished(world, job("cultivate"), 2)
    for _, task in ipairs(world.tasks) do
        assertEquals(#setsOn(task, "sprayMap"), 1)
        assertEquals(#setsOn(task, "stoneMap"), 3)
        assertEquals(#setsOn(task, "plowMap"), 0)
    end
end)

test("no stones with stones off, and no plough level without the plough counter", function()
    local world = setup()
    addSoil(true, true)
    finished(world, job("plow"), 2)
    assertEquals(#setsOn(world.tasks[1], "stoneMap"), 0)
    assertEquals(#setsOn(world.tasks[1], "plowMap"), 0)
    assertEquals(#setsOn(world.tasks[1], "sprayMap"), 1)
end)

-- A seeder's weeds: a crop that plants them gets the sparse start state on
-- sowable ground and the dense one (2 here) on stubble tillage, where weeds
-- aren't blocked; any other crop's strips lose theirs. All in the soil pass,
-- under its sowable filter, before the ground changes.
test("a sow job's missed strips get the weeds a seeder leaves for a crop that plants them", function()
    local world = setup()
    addWeeds()
    g_currentMission.weedSystem.getDenseStartState = function() return 2 end
    world.fruits[FruitType.OAT].plantsWeed = true
    finished(world, job("sow", { fruitTypeIndex = FruitType.OAT }), 3)
    local soil = world.tasks[1]
    assertEquals(#soil.sets, 2)
    local sparse, dense = soil.sets[1], soil.sets[2]
    assertEquals(sparse.mapId, "weedMap")
    assertEquals(sparse.value, 1, "sparse start on sowable ground")
    assertTrue(sparse.filters[1] == soil.filters[1], "only on the pass's sowable strips")
    assertEquals(sparse.filters[2].mapId, "weedInfo", "where weeds aren't blocked")
    assertEquals(sparse.filters[2].compare[1], DensityValueCompareType.NOTEQUAL)
    assertEquals(dense.value, 2, "dense start on stubble tillage")
    assertEquals(dense.filters[1].mapId, "groundMap")
    assertEquals(dense.filters[1].compare[1], DensityValueCompareType.EQUAL)
    assertEquals(dense.filters[1].compare[2], 2, "stubble tillage")
    assertEquals(#world.tasks[2].sets, 0, "nothing raw on the ground pass")
    assertEquals(#world.tasks[3].sets, 0, "nor on the crop pass")
end)

test("a sow job's missed strips lose their weeds for a crop that doesn't plant them, and keep them with weeds off", function()
    local world = setup()
    addWeeds()
    finished(world, job("sow", { fruitTypeIndex = FruitType.OAT }), 3)
    local soil = world.tasks[1]
    assertEquals(#soil.sets, 1)
    assertEquals(soil.sets[1].mapId, "weedMap")
    assertEquals(soil.sets[1].value, 0, "weeds gone")
    assertTrue(soil.sets[1].filters[1] == soil.filters[1], "only on the pass's sowable strips")

    world = setup()
    addWeeds(true)
    finished(world, job("sow", { fruitTypeIndex = FruitType.OAT }), 3)
    assertEquals(#world.tasks[1].sets, 0, "weeds off for the save: left as they are")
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
