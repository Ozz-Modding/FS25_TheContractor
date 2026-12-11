-- 207: FS25_SoilFertilizer's sprayer controls (Smart Sensor's nutrient
-- switch, variable rate, the AUTO target rate and the manual rate steps)
-- give the standard answer for a machine on one of its farm's customer job
-- sites, and the mod's own answer anywhere else (a player farm's field is
-- left out by TCFieldAccess's customersOnly, test_fieldGrace).

local function newClass()
    local class = {}
    class.__index = class
    return class
end

local function setup(modName)
    local world = stubs.install()
    _G.getWorldTranslation = function(node) return node.x, 0, node.z end

    -- The mod's own managers, as it builds them: per-vehicle state, methods
    -- on the class through the metatable.
    local SoilSensorManager = newClass()
    function SoilSensorManager.new() return setmetatable({ nutrient = {}, variable = {} }, SoilSensorManager) end
    function SoilSensorManager:isNutrientEnabled(id) return self.nutrient[id] == true end
    function SoilSensorManager:isVariableRateEnabled(id) return self.variable[id] == true end
    function SoilSensorManager:isPestEnabled(id) return true end

    local SprayerRateManager = newClass()
    function SprayerRateManager.new() return setmetatable({ auto = {}, mult = {} }, SprayerRateManager) end
    function SprayerRateManager:getAutoMode(id) return self.auto[id] == true end
    function SprayerRateManager:getMultiplier(id) return self.mult[id] or 1.0 end

    local env = { SoilSensorManager = SoilSensorManager, SprayerRateManager = SprayerRateManager }
    modName = modName or "FS25_SoilFertilizer"
    TheContractorDrivers = { getModEnv = function(name) return name == modName and env or nil end }

    -- Farm 1 has a customer's job site at x < 100.
    TCFieldAccess = {
        isJobSiteAt = function(farmId, x, z, workAreaType, customersOnly)
            return farmId == 1 and x < 100 and workAreaType == nil and customersOnly == true
        end,
    }
    world:load("src/util/TCSoilFertilizer.lua")
    TCSoilFertilizer.install()

    local sensors = SoilSensorManager.new()
    local rates = SprayerRateManager.new()
    return world, env, sensors, rates
end

local function addVehicle(id, x, farmId)
    local vehicle = { id = id, rootNode = { x = x, z = 0 }, getActiveFarm = function() return farmId or 1 end }
    table.insert(g_currentMission.vehicleSystem.vehicles, vehicle)
    return vehicle
end

-- Every switch the player can set, set on.
local function switchOn(sensors, rates, id)
    sensors.nutrient[id] = true
    sensors.variable[id] = true
    rates.auto[id] = true
    rates.mult[id] = 1.5
end

local function assertStandard(sensors, rates, id)
    assertEquals(sensors:isNutrientEnabled(id), false, "nutrient sensor")
    assertEquals(sensors:isVariableRateEnabled(id), false, "variable rate")
    assertEquals(rates:getAutoMode(id), false, "auto mode")
    assertEquals(rates:getMultiplier(id), 1.0, "rate step")
end

local function assertAsSet(sensors, rates, id)
    assertEquals(sensors:isNutrientEnabled(id), true, "nutrient sensor")
    assertEquals(sensors:isVariableRateEnabled(id), true, "variable rate")
    assertEquals(rates:getAutoMode(id), true, "auto mode")
    assertEquals(rates:getMultiplier(id), 1.5, "rate step")
end

test("a machine on its farm's customer job site gets the standard rate", function()
    local world, env, sensors, rates = setup()
    addVehicle(7, 50)
    switchOn(sensors, rates, 7)
    TCSoilFertilizer.update(TCSoilFertilizer.REFRESH_INTERVAL_MS)
    assertStandard(sensors, rates, 7)
end)

test("off the site, another farm's machine, or before the refresh: as the player set it", function()
    local world, env, sensors, rates = setup()
    addVehicle(7, 150)
    addVehicle(8, 50, 2)
    addVehicle(9, 50)
    switchOn(sensors, rates, 7)
    switchOn(sensors, rates, 8)
    switchOn(sensors, rates, 9)
    TCSoilFertilizer.update(TCSoilFertilizer.REFRESH_INTERVAL_MS - 1)
    assertAsSet(sensors, rates, 9)

    TCSoilFertilizer.update(1)
    assertAsSet(sensors, rates, 7)
    assertAsSet(sensors, rates, 8)
    assertStandard(sensors, rates, 9)
end)

test("leaving the site gives the machine its own settings back", function()
    local world, env, sensors, rates = setup()
    local vehicle = addVehicle(7, 50)
    switchOn(sensors, rates, 7)
    TCSoilFertilizer.refresh()
    assertStandard(sensors, rates, 7)
    vehicle.rootNode.x = 150
    TCSoilFertilizer.refresh()
    assertAsSet(sensors, rates, 7)
end)

test("the pest sensor and other switches are left alone", function()
    local world, env, sensors, rates = setup()
    addVehicle(7, 50)
    TCSoilFertilizer.refresh()
    assertEquals(sensors:isPestEnabled(7), true)
end)

test("installed once a session, under either of the mod's names", function()
    local world, env, sensors, rates = setup("FS25_SoilFertilizer_Refined")
    assertTrue(TCSoilFertilizer.installed)
    local wrapped = env.SoilSensorManager.isNutrientEnabled
    TCSoilFertilizer.install()
    assertEquals(env.SoilSensorManager.isNutrientEnabled, wrapped)
end)

test("nothing without the mod", function()
    local world, env, sensors, rates = setup()
    TheContractorDrivers = { getModEnv = function() return nil end }
    TCSoilFertilizer.install()
    assertTrue(not TCSoilFertilizer.installed)
    addVehicle(7, 50)
    TCSoilFertilizer.update(TCSoilFertilizer.REFRESH_INTERVAL_MS)
    assertEquals(TCSoilFertilizer.isOnCustomerJobSite(7), false)
end)
