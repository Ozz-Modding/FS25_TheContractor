-- 286: a plough job on a player farm's field can be done with a subsoiler,
-- and is measured by the field's plough level, when the field needs
-- ploughing. Never a customer's.

local PLOUGHED, TOP_LEVEL = 4, 1

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    TCVehicleIds = { saveList = function() end, loadList = function() return {} end }
    TCJobConsequences = { saveToXML = function() end, loadFromXML = function() end, writeReports = function() end,
        readReports = function() return {} end }
    FieldCourseSettings = { new = function() return {} end }
    Platform = { gameplay = { usePlowCounter = true } }
    DensityValueCompareType = { GREATER = 1, EQUAL = 2, BETWEEN = 3 }
    FieldDensityMap = { GROUND_TYPE = "ground", PLOW_LEVEL = "plowLevel" }
    FieldGroundType = { PLOWED = "PLOWED", getValueByType = function() return PLOUGHED end }
    WorkAreaType = { PLOW = 1, CULTIVATOR = 2 }
    AbstractMission = { SUCCESS_FACTOR = 0.98 }
    MathUtil = MathUtil or {}
    MathUtil.haToSqm = function(ha) return ha * 10000 end
    g_terrainNode = 1
    MissionManager = {}

    world:load("src/business/Job.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/business/Jobs.lua")
    world:load("src/util/TCEquipmentClass.lua")
    world:load("src/util/TCFieldAccess.lua")
    world:load("src/util/TCFieldPreparation.lua")
    world:load("src/util/TCJobProgress.lua")

    -- The share of the field at ploughed ground, and at the top plough level.
    world.shares = { ground = 0, plowLevel = 0 }
    g_currentMission.fieldGroundSystem = {
        getDensityMapData = function(_, map) return map, 0, 4 end,
        getMaxValue = function() return TOP_LEVEL end,
    }
    DensityMapModifier = { new = function(map)
        return {
            getPolygonMinMaxZ = function() return nil end,
            executeGet = function(_, filter)
                local wanted = map == "ground" and PLOUGHED or TOP_LEVEL
                assertEquals(filter.value, wanted)
                return 0, world.shares[map] * 100, 100
            end,
        }
    end }
    DensityMapFilter = { new = function()
        return { setValueCompareParams = function(self, _, value) self.value = value end }
    end }
    local field = {
        getDensityMapPolygon = function() return { applyToModifier = function() end } end,
        getAreaHa = function() return 1 end,
    }
    g_fieldManager = { getFieldById = function() return field end }
    return world
end

local function plowJob(values)
    local job = TheContractorJob.new(1, 1, "plow", 1, 1, 1, 1, 1000)
    for key, value in pairs(values or {}) do
        job[key] = value
    end
    return job
end

local SUBSOILER = { spec_cultivator = { isSubsoiler = true } }
local CULTIVATOR = { spec_cultivator = { isSubsoiler = false } }
local PLOUGH = { spec_plow = {} }

local function takes(job, vehicle)
    return TCEquipmentClass.isJobImplement(vehicle, TCEquipmentClass.getJobDef(job))
end

test("a subsoiler does a plough job on a player farm's field, a plain cultivator doesn't", function()
    setup()
    for _, values in ipairs({ { ownField = true }, { customerFarmId = 2 } }) do
        local job = plowJob(values)
        assertTrue(takes(job, SUBSOILER))
        assertTrue(takes(job, PLOUGH))
        assertEquals(takes(job, CULTIVATOR), false)
    end
end)

test("never on a customer's field, before or after allocation", function()
    setup()
    local job = plowJob()
    assertEquals(takes(job, SUBSOILER), false)
    TCFieldPreparation.recordSubsoiling(job)
    assertEquals(job.countsSubsoiling, nil)
    assertEquals(takes(job, SUBSOILER), false)
end)

test("subsoiled ground is progress, whatever the ground looks like", function()
    local world = setup()
    local job = plowJob({ ownField = true })
    TCFieldPreparation.recordSubsoiling(job)
    assertEquals(job.countsSubsoiling, true)
    world.shares.plowLevel = 0.49
    assertNear(TCJobProgress.getCompletion(job), 0.5, 1e-9)
    world.shares.plowLevel = 1
    assertEquals(TCJobProgress.getCompletion(job), 1)
    assertTrue(takes(job, SUBSOILER), "still its implement once it's done")
end)

test("a field that needs no ploughing takes a plough only, and counts ploughed ground", function()
    local world = setup()
    world.shares.plowLevel = 1
    local job = plowJob({ ownField = true })
    TCFieldPreparation.recordSubsoiling(job)
    assertEquals(job.countsSubsoiling, false)
    assertEquals(takes(job, SUBSOILER), false)
    assertEquals(TCJobProgress.getCompletion(job), 0)
    world.shares.ground = 0.49
    assertNear(TCJobProgress.getCompletion(job), 0.5, 1e-9)
end)

test("a resumed allocation keeps what the first one settled", function()
    local world = setup()
    local job = plowJob({ ownField = true })
    TCFieldPreparation.recordSubsoiling(job)
    world.shares.plowLevel = 0.99
    TCFieldPreparation.recordSubsoiling(job)
    assertEquals(job.countsSubsoiling, true)
end)

test("the job's field can be worked by a cultivator only when it counts", function()
    setup()
    local job = plowJob({ customerFarmId = 2, countsSubsoiling = true })
    assertEquals(TCFieldAccess.getWorkAreaTypeSet("plow", job)[WorkAreaType.CULTIVATOR], true)
    job.countsSubsoiling = false
    assertEquals(TCFieldAccess.getWorkAreaTypeSet("plow", job)[WorkAreaType.CULTIVATOR], nil)
end)
