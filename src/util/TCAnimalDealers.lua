-- 254: the map's animal dealers, and a farmer's livestock trailer kept out
-- of vanilla's animal menus.
--
-- A dealer is an AnimalLoadingTrigger with isDealer, usually built into the
-- map's own i3d. Vanilla keeps no list of them, so every animal trigger is
-- listed here as it loads (load for a map's, loadFromXML for a placeable's),
-- hence the hooks go in as the scripts are sourced, before any map loads.
--
-- Vanilla would sell a trailer's animals for whoever pulls it into a
-- dealer's trigger, or let them into that player's own barn at its trigger.
-- So a job's trailer (TheContractorYardAnimals.isJobTrailer) never becomes a
-- trigger's loading vehicle, and has no animal menu prompt of its own, on
-- every machine. Which livestock trailers are in which trigger is noted
-- whoever's they are, as one can be in it before its job is known (a load).

TCAnimalDealers = {}

-- Every live AnimalLoadingTrigger -> { [colliding node] = livestock trailer }.
TCAnimalDealers.triggers = {}

TCAnimalDealers.CHECK_MS = 500
TCAnimalDealers.accumulatedMs = 0

function TCAnimalDealers.add(trigger)
    TCAnimalDealers.triggers[trigger] = TCAnimalDealers.triggers[trigger] or {}
end

function TCAnimalDealers.remove(trigger)
    TCAnimalDealers.triggers[trigger] = nil
end

local function isJobTrailer(vehicle)
    return TheContractorYardAnimals ~= nil and TheContractorYardAnimals.isJobTrailer(vehicle)
end

-- Whether a trigger is a dealer that takes the type of animal (all of them,
-- if it names none).
function TCAnimalDealers.takesType(trigger, animalTypeIndex)
    if not trigger.isDealer or not trigger.isEnabled or trigger.triggerNode == nil then
        return false
    end
    if trigger.animalTypes == nil then
        return true
    end
    for _, typeIndex in ipairs(trigger.animalTypes) do
        if typeIndex == animalTypeIndex then
            return true
        end
    end
    return false
end

-- The dealer nearest (x, z) that takes the type: its x, z, or nil.
function TCAnimalDealers.findNearest(animalTypeIndex, x, z)
    local bestX, bestZ, bestDistanceSq = nil, nil, math.huge
    for trigger in pairs(TCAnimalDealers.triggers) do
        if TCAnimalDealers.takesType(trigger, animalTypeIndex) then
            local dealerX, _, dealerZ = getWorldTranslation(trigger.triggerNode)
            local distanceSq = (dealerX - x) ^ 2 + (dealerZ - z) ^ 2
            if distanceSq < bestDistanceSq then
                bestX, bestZ, bestDistanceSq = dealerX, dealerZ, distanceSq
            end
        end
    end
    return bestX, bestZ
end

-- Whether the trailer's in the trigger of a dealer that takes the type.
function TCAnimalDealers.isAtDealer(vehicle, animalTypeIndex)
    for trigger, inside in pairs(TCAnimalDealers.triggers) do
        if TCAnimalDealers.takesType(trigger, animalTypeIndex) then
            for _, other in pairs(inside) do
                if other == vehicle then
                    return true
                end
            end
        end
    end
    return false
end

-- Every machine: a job's trailer that got to be a trigger's loading vehicle
-- before we knew it was one is let go of.
function TCAnimalDealers.releaseJobTrailers()
    for trigger in pairs(TCAnimalDealers.triggers) do
        if trigger.loadingVehicle ~= nil and isJobTrailer(trigger.loadingVehicle) then
            trigger:setLoadingTrailer(nil)
        end
    end
end

function TCAnimalDealers.update(dt)
    TCAnimalDealers.accumulatedMs = TCAnimalDealers.accumulatedMs + dt
    if TCAnimalDealers.accumulatedMs >= TCAnimalDealers.CHECK_MS then
        TCAnimalDealers.accumulatedMs = 0
        TCAnimalDealers.releaseJobTrailers()
    end
end

-- AnimalLoadingTrigger:triggerCallback. Returns whether vanilla may have it.
function TCAnimalDealers.onTrigger(trigger, otherId, onEnter, onLeave)
    if not onEnter and not onLeave then
        return true
    end
    local vehicle = g_currentMission.nodeToObject[otherId]
    if vehicle == nil or vehicle.getSupportsAnimalType == nil then
        return true
    end
    local inside = TCAnimalDealers.triggers[trigger]
    if inside ~= nil then
        inside[otherId] = onEnter and vehicle or nil
    end
    -- Leaving is always vanilla's to see: it only lets go of the trailer.
    return onLeave or not isJobTrailer(vehicle)
end

if AnimalLoadingTrigger ~= nil and not AnimalLoadingTrigger.tcDealersHookInstalled then
    AnimalLoadingTrigger.load = Utils.overwrittenFunction(AnimalLoadingTrigger.load, function(trigger, superFunc, ...)
        local loaded = superFunc(trigger, ...)
        if loaded then
            TCAnimalDealers.add(trigger)
        end
        return loaded
    end)
    AnimalLoadingTrigger.loadFromXML = Utils.overwrittenFunction(AnimalLoadingTrigger.loadFromXML,
        function(trigger, superFunc, ...)
            local loaded = superFunc(trigger, ...)
            if loaded then
                TCAnimalDealers.add(trigger)
            end
            return loaded
        end)
    AnimalLoadingTrigger.delete = Utils.overwrittenFunction(AnimalLoadingTrigger.delete,
        function(trigger, superFunc, ...)
            TCAnimalDealers.remove(trigger)
            return superFunc(trigger, ...)
        end)
    AnimalLoadingTrigger.triggerCallback = Utils.overwrittenFunction(AnimalLoadingTrigger.triggerCallback,
        function(trigger, superFunc, triggerId, otherId, onEnter, onLeave, ...)
            if TCAnimalDealers.onTrigger(trigger, otherId, onEnter, onLeave) then
                return superFunc(trigger, triggerId, otherId, onEnter, onLeave, ...)
            end
        end)
    AnimalLoadingTrigger.tcDealersHookInstalled = true
end

if LivestockTrailerActivatable ~= nil and not LivestockTrailerActivatable.tcDealersHookInstalled then
    LivestockTrailerActivatable.getIsActivatable = Utils.overwrittenFunction(
        LivestockTrailerActivatable.getIsActivatable, function(activatable, superFunc, ...)
            if isJobTrailer(activatable.livestockTrailer) then
                return false
            end
            return superFunc(activatable, ...)
        end)
    LivestockTrailerActivatable.tcDealersHookInstalled = true
end
