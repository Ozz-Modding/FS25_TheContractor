-- FS25_SoilFertilizer's sprayer controls on a job's field (207): standard
-- rate on a customer's, as Precision Farming's is (TCPrecisionFarming).
--
-- Soil & Fertilizer keeps N, P and K for every field, an unowned one's
-- rolled for it. Its Smart Sensor (each sprayer's own switch) shuts a boom
-- section wherever its data has the product's nutrient well stocked, so on
-- a customer's field rolled that way a fertilize job put nothing down and
-- stayed at 0%. Its variable rate and its experimental target rate (the
-- sprayer's AUTO mode, which can refuse a dose and stop the AI) dose by the
-- same data, and its manual rate steps change the dose too. On a vanilla
-- contract a sprayer does the work at the standard rate; so here: while a
-- machine is on one of its farm's customer job sites, the four switches
-- below give the standard answer. Not on a player farm's field (203's own,
-- 204's posted job's): the soil and crop there are that farm's, so the
-- sensors work as set, and a spreading job there is done once the crew's
-- driven the field (TheContractorJobs.getDoneThreshold).
--
-- Everything else it does was checked and needs nothing: it sees a
-- customer's job farmland as a contract's (TCFieldAccess answers
-- getIsMissionRunningOnFarmland), its products finish our jobs
-- (JobGeneration's SOIL_FERTILIZER_PRODUCTS), its AI refill reads the
-- helper-buys settings 185 turns off, and its overlap, boundary and
-- See & Spray controls never stop a job. Its yield cut is absorbed by
-- TCHaulage's harvested target.
--
-- The switches are its manager classes' methods, looked up on the class
-- through the instances' metatable on every call, so wrapping the class
-- reaches every sprayer. They take a vehicle's id (Object's local id, not
-- a network id), so which vehicles are on a customer's job site is worked
-- out every REFRESH_INTERVAL_MS from the vehicle list, on every machine from
-- its own synced job data (the checks run on clients too, where the spray
-- is painted), as TCFieldAccess does. Nothing happens without the mod (it
-- switches itself off with Precision Farming in, so the two never meet).

TCSoilFertilizer = {}

-- The names the mod is published under.
TCSoilFertilizer.MOD_NAMES = { "FS25_SoilFertilizer", "FS25_SoilFertilizer_Refined" }

TCSoilFertilizer.REFRESH_INTERVAL_MS = 1000

-- What each wrapped method answers on a customer's job site: class name ->
-- method -> answer.
TCSoilFertilizer.STANDARD_ANSWERS = {
    SoilSensorManager = { isNutrientEnabled = false, isVariableRateEnabled = false },
    SprayerRateManager = { getAutoMode = false, getMultiplier = 1.0 },
}

-- vehicle id -> true, for vehicles on a customer's job site of their farm.
local onJobSite = {}
local accumulatedMs = 0

function TCSoilFertilizer.reset()
    onJobSite = {}
    accumulatedMs = 0
end

-- The mod's environment, or nil without it.
function TCSoilFertilizer.getEnv()
    for _, modName in ipairs(TCSoilFertilizer.MOD_NAMES) do
        local env = TheContractorDrivers.getModEnv(modName)
        if env ~= nil then
            return env
        end
    end
    return nil
end

function TCSoilFertilizer.isOnCustomerJobSite(vehicleId)
    return vehicleId ~= nil and onJobSite[vehicleId] == true
end

local function getFarmId(vehicle)
    if vehicle.getActiveFarm ~= nil then
        return vehicle:getActiveFarm()
    end
    if vehicle.getOwnerFarmId ~= nil then
        return vehicle:getOwnerFarmId()
    end
    return nil
end

function TCSoilFertilizer.refresh()
    local result = {}
    local vehicleSystem = g_currentMission ~= nil and g_currentMission.vehicleSystem or nil
    for _, vehicle in ipairs(vehicleSystem ~= nil and vehicleSystem.vehicles or {}) do
        if vehicle.id ~= nil and vehicle.rootNode ~= nil then
            local farmId = getFarmId(vehicle)
            -- 250: a farmer at work on their field too.
            if TCFarmerFieldAI ~= nil and TCFarmerFieldAI.getFarmerOnVehicle(vehicle) ~= nil then
                result[vehicle.id] = true
            elseif farmId ~= nil and farmId > 0 then
                local x, _, z = getWorldTranslation(vehicle.rootNode)
                if TCFieldAccess.isJobSiteAt(farmId, x, z, nil, true) then
                    result[vehicle.id] = true
                end
            end
        end
    end
    onJobSite = result
end

function TCSoilFertilizer.update(dt)
    if not TCSoilFertilizer.installed then
        return
    end
    accumulatedMs = accumulatedMs + dt
    if accumulatedMs < TCSoilFertilizer.REFRESH_INTERVAL_MS then
        return
    end
    accumulatedMs = 0
    TCSoilFertilizer.refresh()
end

local function wrap(class, methodName, answer)
    local original = class[methodName]
    if original == nil then
        return false
    end
    class[methodName] = function(self, vehicleId, ...)
        if TCSoilFertilizer.isOnCustomerJobSite(vehicleId) then
            return answer
        end
        return original(self, vehicleId, ...)
    end
    return true
end

-- Every loadMap; each class is wrapped once per game session (flagged on it).
function TCSoilFertilizer.install()
    TCSoilFertilizer.installed = false
    local env = TCSoilFertilizer.getEnv()
    if env == nil then
        return
    end
    for className, answers in pairs(TCSoilFertilizer.STANDARD_ANSWERS) do
        local class = env[className]
        if class ~= nil then
            if not class.tcJobSiteHookInstalled then
                for methodName, answer in pairs(answers) do
                    wrap(class, methodName, answer)
                end
                class.tcJobSiteHookInstalled = true
            end
            TCSoilFertilizer.installed = true
        end
    end
    if TCSoilFertilizer.installed then
        TCLog.info("TheContractor: Soil & Fertilizer found - job fields sprayed at the standard rate")
    end
end
