-- A bare field nobody owns with no planned crop is given one plantable this
-- month before a roll, so it can be offered for sowing today. Vanilla only
-- plans a field at a monthly update, and its sow contract (like ours) needs
-- a plan. A plan the field already has is never changed.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    FruitType = { UNKNOWN = 0, WHEAT = 2, GRASS = 3, MAIZE = 4, CANOLA = 5 }

    world:load("src/business/Job.lua")
    world:load("src/business/Jobs.lua")
    world:load("src/business/CropSpill.lua")
    world:load("src/business/JobGeneration.lua")

    -- The months each crop can go in.
    world.plantable = { [FruitType.WHEAT] = { [7] = true }, [FruitType.GRASS] = { [3] = true, [7] = true },
        [FruitType.MAIZE] = { [3] = true }, [FruitType.CANOLA] = { [6] = true, [7] = true } }
    g_fruitTypeManager = {
        getFruitTypeByIndex = function(_, index)
            return { index = index, getIsPlantableInPeriod = function(_, _, period)
                return world.plantable[index] ~= nil and world.plantable[index][period] == true
            end }
        end,
        getFruitTypeNameByIndex = function(_, index) return "CROP" .. tostring(index) end,
    }
    g_currentMission.missionInfo.growthMode = 1
    g_currentMission.environment = g_currentMission.environment or {}
    g_currentMission.environment.currentPeriod = 7

    world.fields = {}
    function world:addField(id, extra)
        local fieldState = { isValid = true, fruitTypeIndex = FruitType.UNKNOWN }
        local field = {
            plannedFruitTypeIndex = FruitType.UNKNOWN,
            getId = function() return id end,
            getOwner = function() return 0 end,
            getFieldState = function() return fieldState end,
            updateState = function() end,
        }
        for key, value in pairs(extra or {}) do
            field[key] = value
        end
        table.insert(self.fields, field)
        return field
    end
    g_fieldManager = {
        getFields = function() return world.fields end,
        availableFruitTypeIndices = { FruitType.WHEAT, FruitType.MAIZE, FruitType.CANOLA },
    }

    local tc = g_currentMission.TheContractor
    tc.Jobs = TheContractorJobs.new()
    return world
end

test("a bare field with no plan gets a crop plantable this month", function()
    local world = setup()
    for id = 1, 20 do
        world:addField(id)
    end

    TheContractorJobGeneration.refreshFieldStates()

    for _, field in ipairs(world.fields) do
        local plan = field.plannedFruitTypeIndex
        assertTrue(plan == FruitType.WHEAT or plan == FruitType.CANOLA, "plantable in month 7, not maize")
    end
end)

test("a grass-only field is planned grass, as vanilla plans it", function()
    local world = setup()
    local field = world:addField(1, { grassMissionOnly = true })

    TheContractorJobGeneration.refreshFieldStates()

    assertEquals(field.plannedFruitTypeIndex, FruitType.GRASS)
end)

test("a plan the field has is kept, even out of season", function()
    local world = setup()
    local field = world:addField(1, { plannedFruitTypeIndex = FruitType.MAIZE })

    TheContractorJobGeneration.refreshFieldStates()

    assertEquals(field.plannedFruitTypeIndex, FruitType.MAIZE)
end)

test("nothing plantable this month, the field stays unplanned", function()
    local world = setup()
    g_currentMission.environment.currentPeriod = 12
    local field = world:addField(1)

    TheContractorJobGeneration.refreshFieldStates()

    assertEquals(field.plannedFruitTypeIndex, FruitType.UNKNOWN)
end)

test("a field with a crop, a player's field, one closed to work or one with a job isn't planned", function()
    local world = setup()
    local cropped = world:addField(1)
    cropped.getFieldState().fruitTypeIndex = FruitType.WHEAT
    local owned = world:addField(2, { getOwner = function() return 1 end })
    local closed = world:addField(3, { isMissionAllowed = false })
    local withJob = world:addField(4)
    local job = TheContractorJob.new(1, 1, "sow", 4, 1, 1, 1, 1000)
    job.state = TheContractorJob.STATE.OFFERED
    g_currentMission.TheContractor.Jobs.jobsByFarm[1] = { [1] = job }

    TheContractorJobGeneration.refreshFieldStates()

    for _, field in ipairs({ cropped, owned, closed, withJob }) do
        assertEquals(field.plannedFruitTypeIndex, FruitType.UNKNOWN, "field " .. field:getId())
    end
end)
