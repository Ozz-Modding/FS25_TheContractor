-- Precision Farming on a job's field (TCPrecisionFarming): reported, a
-- fertilize job stayed at 0% with PF's auto rate on, because PF sprays
-- nothing where its map says the ground's at target, except on a
-- contract's field. A machine on one of its farm's job sites gets a
-- stand-in mission, as PF gives it on a vanilla contract's.

local SPEC = "spec_FS25_precisionFarming.precisionFarmingStatistic"

local function setup(onJobSite)
    local world = stubs.install()
    _G.getWorldTranslation = function(node) return node.x, 0, node.z end
    local env = {
        PrecisionFarmingStatistic = {
            SPEC_TABLE_NAME = SPEC,
            -- PF's own: looks the mission up and resets the distance.
            onUpdateTick = function(vehicle)
                local spec = vehicle[SPEC]
                if spec.moved then
                    spec.lastUpdateDistance = 0
                    spec.mission = nil
                else
                    spec.lastUpdateDistance = 0.2
                end
            end,
        },
    }
    TheContractorDrivers = { getModEnv = function(name) return name == "FS25_precisionFarming" and env or nil end }
    TCFieldAccess = {
        isJobSiteAt = function(farmId, x, z, workAreaType)
            return onJobSite and farmId == 1 and workAreaType == nil
        end,
    }
    world:load("src/util/TCPrecisionFarming.lua")
    TCPrecisionFarming.install()
    return env.PrecisionFarmingStatistic
end

local function addVehicle()
    local vehicle = { rootNode = { x = 10, z = 20 }, getActiveFarm = function() return 1 end }
    vehicle[SPEC] = { moved = true }
    return vehicle
end

test("a machine on its farm's job site is doing contract work", function()
    local class = setup(true)
    local vehicle = addVehicle()
    class.onUpdateTick(vehicle)
    assertEquals(vehicle[SPEC].mission, TCPrecisionFarming.JOB_MISSION)
end)

test("off a job site PF's own answer stands", function()
    local class = setup(false)
    local vehicle = addVehicle()
    class.onUpdateTick(vehicle)
    assertEquals(vehicle[SPEC].mission, nil)
end)

test("between PF's lookups nothing is looked up", function()
    local class = setup(true)
    local vehicle = addVehicle()
    vehicle[SPEC].moved = false
    class.onUpdateTick(vehicle)
    assertEquals(vehicle[SPEC].mission, nil)
end)

test("a vanilla contract's mission is left alone", function()
    local class = setup(true)
    local vehicle = addVehicle()
    local contract = {}
    class.onUpdateTick = function(v) v[SPEC].lastUpdateDistance = 0; v[SPEC].mission = contract end
    class.tcJobMissionHookInstalled = nil
    TCPrecisionFarming.install()
    class.onUpdateTick(vehicle)
    assertEquals(vehicle[SPEC].mission, contract)
end)

test("installed once, and not at all without PF", function()
    local class = setup(true)
    local wrapped = class.onUpdateTick
    TCPrecisionFarming.install()
    assertEquals(class.onUpdateTick, wrapped)
    TheContractorDrivers.getModEnv = function() return nil end
    TCPrecisionFarming.install()
end)
