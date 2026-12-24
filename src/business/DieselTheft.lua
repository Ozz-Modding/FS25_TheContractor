-- Diesel theft (078), a random event (068). Thieves come overnight and
-- either drain the yard's diesel tank or siphon a few parked machines. It's
-- found in the morning, between 07:00 and 09:00 (the framework's
-- triggerHours), as staff arrive. The litres are simply gone: no police
-- follow-up, no recovery, no insurance. The next hired-worker job that
-- needs diesel the farm no longer has goes on 063's noStock hold by itself.
--
--   tank     the farm's fullest diesel storage loses TANK_SHARE_MIN-MAX of
--            what's in it, at most TANK_MAX_LITERS
--   siphon   SIPHON_MIN_VEHICLES-MAX of the farm's parked drivables (069's
--            theft eligibility: owned, unhitched, nobody in it, not on a
--            job, in a cooldown, the parking queue, hidden, locked or
--            stolen) with diesel in the tank each lose SIPHON_SHARE_MIN-MAX
--            of it
--
-- canTrigger picks the version (TANK_CHANCE when both are possible) and
-- the stage does the taking, then records liters (and vehicleCount) on the
-- incident's data. No cooldown: it can strike twice in quick succession.
-- No state of its own (like Joyriders, nothing to save or stream): vanilla
-- syncs and saves the fill levels.
--
-- 223: the farm's dog (TCDoghouse) guards what's near its kennel. The rate
-- falls with the guarded share of what thieves would come for (the tank
-- version's share if the tank's guarded, the siphon version's by its
-- guarded machines), siphoning takes the unguarded machines first, and a
-- guarded target (the tank, or only guarded machines to siphon) is seen off
-- at TCDoghouse.FOIL_CHANCE: the dog's message and no incident.

TheContractorDieselTheft = {}
TheContractorDieselTheft_mt = Class(TheContractorDieselTheft)

TheContractorDieselTheft.EVENT_TYPE = "dieselTheft"
TheContractorDieselTheft.MESSAGE_KIND = "dieselTheft"

TheContractorDieselTheft.VARIANT = {
    TANK = "tank",
    SIPHON = "siphon",
}

-- About once every 3 years.
TheContractorDieselTheft.RATE_PER_PERIOD = 0.03
TheContractorDieselTheft.TRIGGER_HOURS = { 7, 9 }

TheContractorDieselTheft.TANK_CHANCE = 0.6
TheContractorDieselTheft.TANK_SHARE_MIN = 0.4
TheContractorDieselTheft.TANK_SHARE_MAX = 0.9
TheContractorDieselTheft.TANK_MAX_LITERS = 3000
-- Less than this in the tank isn't worth the trip.
TheContractorDieselTheft.TANK_MIN_LITERS = 100

TheContractorDieselTheft.SIPHON_MIN_VEHICLES = 2
TheContractorDieselTheft.SIPHON_MAX_VEHICLES = 5
TheContractorDieselTheft.SIPHON_SHARE_MIN = 0.5
TheContractorDieselTheft.SIPHON_SHARE_MAX = 0.9
TheContractorDieselTheft.SIPHON_MIN_LITERS = 20

TheContractorDieselTheft.NOTICE_MONTHS = 1

function TheContractorDieselTheft.new()
    local self = {}
    setmetatable(self, TheContractorDieselTheft_mt)
    return self
end

-- Every machine, at load, before the save loads (068). theft (069) is whose
-- eligibility decides which machines can be siphoned.
function TheContractorDieselTheft:register(randomEvents, inbox, theft)
    self.theft = theft

    randomEvents:registerEventType(TheContractorDieselTheft.EVENT_TYPE, {
        l10nKey = "tc_dieselTheft_eventName",
        triggerHours = TheContractorDieselTheft.TRIGGER_HOURS,
        ratePerPeriod = function(farmId)
            return self:getRatePerPeriod(farmId)
        end,
        canTrigger = function(farmId)
            return self:pickVariant(farmId, math.random())
        end,
        stages = {
            { key = "discovered", run = function(incident)
                return self:onDiscovered(incident)
            end },
        },
    })

    inbox:registerMessageKind(TheContractorDieselTheft.MESSAGE_KIND, {
        category = "crime",
        chipTone = "bad",
    })
end

-- What there is to take (server) ----------------------------------------------------

local function randomBetween(min, max)
    return min + math.random() * (max - min)
end

-- The farm's fullest storage holding diesel (or FS25_RedDiesel's red),
-- how much is in it and which, or nil. Storages only, not IBC pallets.
function TheContractorDieselTheft.getTank(farmId)
    local best, bestLevel, bestFillType = nil, 0, nil
    for _, storage in pairs(g_currentMission.storageSystem:getStorages()) do
        if storage.getOwnerFarmId ~= nil and storage:getOwnerFarmId() == farmId and
                storage.getIsFillTypeSupported ~= nil then
            for _, fillType in ipairs(TCJobSupplies.getDieselFillTypes()) do
                if storage:getIsFillTypeSupported(fillType) then
                    local level = storage:getFillLevel(fillType) or 0
                    if level > bestLevel then
                        best, bestLevel, bestFillType = storage, level, fillType
                    end
                end
            end
        end
    end
    if best == nil or bestLevel < TheContractorDieselTheft.TANK_MIN_LITERS then
        return nil, 0
    end
    return best, bestLevel, bestFillType
end

-- The farm's parked machines that could be siphoned: { vehicle,
-- fillUnitIndex, fillType, level, guarded (223) }...
function TheContractorDieselTheft:getSiphonable(farmId)
    local result = {}
    if self.theft == nil then
        return result
    end
    for _, candidate in ipairs(self.theft:getEligibleVehicles(farmId)) do
        local vehicle = candidate.vehicle
        local consumer = TCJobSupplies.getDieselConsumer(vehicle)
        if consumer ~= nil then
            local level = vehicle:getFillUnitFillLevel(consumer.fillUnitIndex) or 0
            if level >= TheContractorDieselTheft.SIPHON_MIN_LITERS then
                table.insert(result, { vehicle = vehicle, fillUnitIndex = consumer.fillUnitIndex,
                    fillType = consumer.fillType, level = level,
                    guarded = TCDoghouse.isVehicleGuarded(farmId, vehicle) })
            end
        end
    end
    return result
end

local function countGuarded(candidates)
    local count = 0
    for _, candidate in ipairs(candidates) do
        if candidate.guarded then
            count = count + 1
        end
    end
    return count
end

-- 223: how much (0-1) of what thieves would come for the dog guards.
function TheContractorDieselTheft:getGuardedShare(farmId)
    local storage = TheContractorDieselTheft.getTank(farmId)
    local tankShare = storage ~= nil and TCDoghouse.isNodeGuarded(farmId, storage.rootNode) and 1 or 0
    local siphonable = self:getSiphonable(farmId)
    local siphonShare = #siphonable > 0 and countGuarded(siphonable) / #siphonable or 0
    if storage ~= nil and #siphonable > 0 then
        return TheContractorDieselTheft.TANK_CHANCE * tankShare + (1 - TheContractorDieselTheft.TANK_CHANCE) * siphonShare
    elseif storage ~= nil then
        return tankShare
    end
    return siphonShare
end

function TheContractorDieselTheft:getRatePerPeriod(farmId)
    if TheContractorDieselTheft.getTank(farmId) == nil and #self:getSiphonable(farmId) == 0 then
        return 0
    end
    return TheContractorDieselTheft.RATE_PER_PERIOD * TCDoghouse.getRateFactor(self:getGuardedShare(farmId))
end

-- canTrigger (068): { variant }, or nil with nothing to take, or (223) when
-- the dog sees the thieves off. roll (0-1) picks when both are possible.
function TheContractorDieselTheft:pickVariant(farmId, roll)
    local storage = TheContractorDieselTheft.getTank(farmId)
    local siphonable = self:getSiphonable(farmId)
    local hasTank = storage ~= nil
    local canSiphon = #siphonable > 0
    local variant = nil
    if hasTank and canSiphon then
        variant = roll < TheContractorDieselTheft.TANK_CHANCE and TheContractorDieselTheft.VARIANT.TANK or
            TheContractorDieselTheft.VARIANT.SIPHON
    elseif hasTank then
        variant = TheContractorDieselTheft.VARIANT.TANK
    elseif canSiphon then
        variant = TheContractorDieselTheft.VARIANT.SIPHON
    end
    if variant == nil then
        return nil
    end

    -- targetNode: whose dog is named (any siphoned machine will do).
    local guarded, targetNode
    if variant == TheContractorDieselTheft.VARIANT.TANK then
        targetNode = storage.rootNode
        guarded = TCDoghouse.isNodeGuarded(farmId, targetNode)
    else
        targetNode = siphonable[1].vehicle.rootNode
        guarded = countGuarded(siphonable) == #siphonable
    end
    if guarded and TCDoghouse.isFoiled(math.random()) then
        TCDoghouse.postFoiled(farmId, TheContractorDieselTheft.EVENT_TYPE, targetNode)
        return nil
    end
    return { variant = variant }
end

-- Taking it (server) ----------------------------------------------------------------

-- Litres taken from the tank.
function TheContractorDieselTheft.drainTank(farmId)
    local storage, level, fillType = TheContractorDieselTheft.getTank(farmId)
    if storage == nil then
        return 0
    end
    local share = randomBetween(TheContractorDieselTheft.TANK_SHARE_MIN, TheContractorDieselTheft.TANK_SHARE_MAX)
    local taken = math.floor(math.min(level * share, TheContractorDieselTheft.TANK_MAX_LITERS))
    storage:setFillLevel(level - taken, fillType)
    return taken
end

-- Litres taken, and from how many machines.
function TheContractorDieselTheft:siphonVehicles(farmId)
    local candidates = self:getSiphonable(farmId)
    local wanted = math.random(TheContractorDieselTheft.SIPHON_MIN_VEHICLES,
        TheContractorDieselTheft.SIPHON_MAX_VEHICLES)

    -- 223: the unguarded machines first, each lot in a random order.
    local unguarded, guarded = {}, {}
    for _, candidate in ipairs(candidates) do
        table.insert(candidate.guarded and guarded or unguarded, candidate)
    end

    local taken, count = 0, 0
    while (#unguarded > 0 or #guarded > 0) and count < wanted do
        local from = #unguarded > 0 and unguarded or guarded
        local candidate = table.remove(from, math.random(1, #from))
        local share = randomBetween(TheContractorDieselTheft.SIPHON_SHARE_MIN,
            TheContractorDieselTheft.SIPHON_SHARE_MAX)
        local applied = candidate.vehicle:addFillUnitFillLevel(farmId, candidate.fillUnitIndex,
            -math.floor(candidate.level * share), candidate.fillType, ToolType.UNDEFINED, nil)
        taken = taken + math.abs(applied or 0)
        count = count + 1
    end
    return math.floor(taken), count
end

-- Stage (server) ----------------------------------------------------------------------

function TheContractorDieselTheft:onDiscovered(incident)
    local farmId = incident.farmId
    local data = incident.data
    local tc = g_currentMission.TheContractor

    local isTank = data.variant == TheContractorDieselTheft.VARIANT.TANK
    if isTank then
        data.liters = TheContractorDieselTheft.drainTank(farmId)
        data.vehicleCount = 0
    else
        data.liters, data.vehicleCount = self:siphonVehicles(farmId)
    end
    TCLog.info("TheContractor: farm %d incident %d: diesel theft (%s), %d l taken%s", farmId, incident.id,
        tostring(data.variant), data.liters,
        isTank and "" or string.format(" from %d machine(s)", data.vehicleCount))

    -- Nothing left to take by the morning: nobody notices.
    if data.liters <= 0 then
        return TheContractorRandomEvents.DONE
    end

    local volume = "$volume_" .. data.liters
    if isTank then
        tc.Inbox:postMessage(farmId, TheContractorDieselTheft.MESSAGE_KIND, "tc_dieselTheft_tankTitle",
            "tc_dieselTheft_tankBody", { volume }, nil, { incidentId = incident.id })
    else
        tc.Inbox:postMessage(farmId, TheContractorDieselTheft.MESSAGE_KIND, "tc_dieselTheft_siphonTitle",
            "tc_dieselTheft_siphonBody", { data.vehicleCount, volume }, nil, { incidentId = incident.id })
    end
    tc.Notices:publish(farmId, string.format(g_i18n:getText("tc_dieselTheft_notice"),
        g_i18n:formatVolume(data.liters, 0)), TheContractorDieselTheft.NOTICE_MONTHS)

    return TheContractorRandomEvents.DONE
end

