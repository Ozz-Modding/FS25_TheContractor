-- Weed and hoe jobs on a crop that's grown on since the offer: vanilla's
-- weeders (FSDensityMapUtil.updateWeederArea) only clear weeds in a crop up
-- to its last weedable state (maxWeederState, maxWeederHoeState for a hoe)
-- or a cut one, so a crop that's ripened or withered since is put back to
-- that state when the job's taken on, as 179 does for herbicide.

local currentWorld

local function setup()
    local world = stubs.install()
    currentWorld = world
    TheContractor = { SaveKey = "TheContractor" }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    TheContractorNegotiation = { rollInitialEagerness = function() return 1 end }
    FruitType = { UNKNOWN = 0, BEANS = 2 }

    world:load("src/business/Job.lua")
    world:load("src/business/Jobs.lua")
    world:load("src/business/CropSpill.lua")
    world:load("src/business/JobGeneration.lua")

    -- Green beans: weeder up to 3, hoe up to 4, ready 6, withered 8, cut 9.
    world.crops = {
        [FruitType.BEANS] = { index = FruitType.BEANS, maxWeederState = 3, maxWeederHoeState = 4, cutState = 9 },
    }
    g_fruitTypeManager = { getFruitTypeByIndex = function(_, index) return world.crops[index] end }

    TCJobProgress = { POLL_INTERVAL_MS = 3000, clearJob = function() end }
    FieldGroundType = {}
    world:load("src/util/TCFieldPreparation.lua")
    return world
end

local function beans()
    return currentWorld.crops[FruitType.BEANS]
end

test("a crop past its last weedable state goes back to it, by the job's tool", function()
    setup()
    assertEquals(TCFieldPreparation.getWeederGrowthState(beans(), 6, true), 4, "ripe, hoe")
    assertEquals(TCFieldPreparation.getWeederGrowthState(beans(), 6, false), 3, "ripe, weeder")
    assertEquals(TCFieldPreparation.getWeederGrowthState(beans(), 8, true), 4, "withered, hoe")
end)

test("a crop the tool still works, a cut one or none is left as it is", function()
    setup()
    assertEquals(TCFieldPreparation.getWeederGrowthState(beans(), 4, true), nil, "last hoeable")
    assertEquals(TCFieldPreparation.getWeederGrowthState(beans(), 2, false), nil, "weedable")
    assertEquals(TCFieldPreparation.getWeederGrowthState(beans(), 9, true), nil, "cut")
    assertEquals(TCFieldPreparation.getWeederGrowthState(beans(), 0, true), nil, "nothing sown")
    assertEquals(TCFieldPreparation.getWeederGrowthState(nil, 6, true), nil, "no crop")
    assertEquals(TCFieldPreparation.getWeederGrowthState({ maxWeederState = 0, maxWeederHoeState = 0 }, 6, true),
        nil, "a crop no weeder works")
end)

local function prepare(jobType, state)
    -- Every weed state visible and cleared by both tools; the weed area
    -- reading isn't what's under test.
    g_currentMission.weedSystem = {
        getColors = function() return { { states = { 1, 2, 3 } } } end,
        getWeederReplacements = function() return { weed = { replacements = { [1] = 0, [2] = 0, [3] = 0 } } } end,
        getDensityMapData = function() return 1, 0, 4 end,
    }
    DensityMapModifier = { new = function()
        return { executeGet = function() return 0, 100 end }
    end }
    DensityMapFilter = { new = function() return { setValueCompareParams = function() end } end }
    DensityValueCompareType = { GREATER = 1 }

    local fieldState = { isValid = true, fruitTypeIndex = FruitType.BEANS, growthState = 3, weedState = 2 }
    for key, value in pairs(state) do
        fieldState[key] = value
    end
    function fieldState:createFieldUpdateTask()
        local task = { growthState = self.growthState, weedState = self.weedState }
        function task:setField() end
        function task:setGroundAngle() end
        function task:clearHeight() end
        return task
    end
    local field = {
        getFieldState = function() return fieldState end,
        getAngle = function() return 0 end,
        getDensityMapPolygon = function() return { applyToModifier = function() end } end,
    }
    local applied = {}
    g_fieldManager = {
        getFieldById = function() return field end,
        addFieldUpdateTask = function(_, task) table.insert(applied, task) end,
    }
    local job = TheContractorJob.new(1, 1, jobType, 7, 1, 1, 1, 1000)
    job.startState = 2
    assertTrue(TCFieldPreparation.prepareFieldForJob(job))
    assertEquals(#applied, 1)
    return applied[1]
end

test("a hoe job taken on after the crop ripened: back to its last hoeable state, weeds as offered", function()
    setup()
    local task = prepare("hoe", { growthState = 6, weedState = 0 })
    assertEquals(task.growthState, 4)
    assertEquals(task.weedState, 2)
end)

test("a weed job goes back to the weeder's last state", function()
    setup()
    assertEquals(prepare("weed", { growthState = 6 }).growthState, 3)
end)

test("a crop the hoe can still work is left as it is", function()
    setup()
    assertEquals(prepare("hoe", { growthState = 3 }).growthState, 3)
end)
