-- Guard dog (223): a farm's base-game dog house puts thieves off the part
-- of the yard round its kennel. Vehicle theft (069) and diesel theft (078)
-- ask here what's guarded:
--
--   deterrence   a dog is seen and heard, so thieves know it's there
--                (unlike 096's anti-theft system): an event's monthly rate
--                is multiplied by getRateFactor(guarded share), 1 -
--                DETERRENCE x the share
--   weighting    a guarded vehicle counts GUARD_WEIGHT of its weight when
--                one's picked (069), and siphoning (078) works through the
--                unguarded machines first
--   seen off     when the target picked is guarded, FOIL_CHANCE of the
--                attempts come to nothing: the event's canTrigger posts the
--                dogFoiled message (postFoiled) and returns nil, so there's
--                no incident and no cooldown
--
-- Vanilla registers a farm's one dog house on every machine
-- (g_currentMission:getDoghouse) and saves and streams the dog. Nothing
-- here is saved or synced: rates and canTrigger run on the server. Without
-- a dog house nothing changes.

TCDoghouse = {}

TCDoghouse.MESSAGE_KIND = "dogFoiled"
-- The dog's own abandonRange: as far as it strays from the kennel.
TCDoghouse.GUARD_RADIUS = 100
TCDoghouse.DETERRENCE = 0.5
TCDoghouse.GUARD_WEIGHT = 0.3
TCDoghouse.FOIL_CHANCE = 0.5

-- tcDebug doghouse: whether the next guarded attempt is seen off.
TCDoghouse.FOIL = {
    ALWAYS = "always",
    NEVER = "never",
    ROLL = "roll",
}
-- Server-only, not saved: nil rolls as usual.
TCDoghouse.forcedFoil = nil

-- Every machine, at load (the inbox needs every kind on every machine).
function TCDoghouse.register(inbox)
    inbox:registerMessageKind(TCDoghouse.MESSAGE_KIND, {
        category = "crime",
        chipTone = "good",
    })
end

-- The farm's dog house placeable, or nil.
function TCDoghouse.get(farmId)
    local mission = g_currentMission
    if mission == nil or mission.getDoghouse == nil or farmId == nil then
        return nil
    end
    local doghouse = mission:getDoghouse(farmId)
    if doghouse == nil or doghouse.isDeleted then
        return nil
    end
    return doghouse
end

-- Where the farm's dog guards from (the kennel's dog spawn node, else the
-- placeable), as x, z, or nil.
function TCDoghouse.getGuardPosition(farmId)
    local doghouse = TCDoghouse.get(farmId)
    if doghouse == nil then
        return nil
    end
    local node = doghouse.getSpawnNode ~= nil and doghouse:getSpawnNode() or nil
    if node == nil or node == 0 then
        node = doghouse.rootNode
    end
    if node == nil or node == 0 then
        return nil
    end
    local x, _, z = getWorldTranslation(node)
    return x, z
end

function TCDoghouse.isGuardedAt(farmId, x, z)
    if x == nil or z == nil then
        return false
    end
    local gx, gz = TCDoghouse.getGuardPosition(farmId)
    if gx == nil then
        return false
    end
    local dx, dz = x - gx, z - gz
    return dx * dx + dz * dz <= TCDoghouse.GUARD_RADIUS * TCDoghouse.GUARD_RADIUS
end

-- Something with a root node (a vehicle, a storage) is within the radius.
function TCDoghouse.isNodeGuarded(farmId, node)
    if node == nil or node == 0 or TCDoghouse.get(farmId) == nil then
        return false
    end
    local x, _, z = getWorldTranslation(node)
    return TCDoghouse.isGuardedAt(farmId, x, z)
end

function TCDoghouse.isVehicleGuarded(farmId, vehicle)
    return vehicle ~= nil and TCDoghouse.isNodeGuarded(farmId, vehicle.rootNode)
end

-- An event's rate multiplier for this share (0-1) of its targets guarded.
function TCDoghouse.getRateFactor(guardedShare)
    local share = math.min(1, math.max(0, guardedShare or 0))
    return 1 - TCDoghouse.DETERRENCE * share
end

-- A guarded attempt is seen off: roll (0-1), unless the console forced it.
function TCDoghouse.isFoiled(roll)
    if TCDoghouse.forcedFoil == TCDoghouse.FOIL.ALWAYS then
        return true
    elseif TCDoghouse.forcedFoil == TCDoghouse.FOIL.NEVER then
        return false
    end
    return roll < TCDoghouse.FOIL_CHANCE
end

-- The dog's name as an inbox arg: its own, or "Your dog".
function TCDoghouse.getDogNameArg(farmId)
    local doghouse = TCDoghouse.get(farmId)
    local dog = doghouse ~= nil and doghouse.getDog ~= nil and doghouse:getDog() or nil
    local name = dog ~= nil and dog.name or nil
    if name == nil or name == "" then
        return "$l10n_tc_dogFoiled_unnamed"
    end
    return name
end

-- Server: tells the farm the dog saw off an attempt (eventType: whose).
function TCDoghouse.postFoiled(farmId, eventType)
    TCLog.info("TheContractor: farm %d %s attempt seen off by the dog", farmId, tostring(eventType))
    local tc = g_currentMission.TheContractor
    tc.Inbox:postMessage(farmId, TCDoghouse.MESSAGE_KIND, "tc_dogFoiled_title", "tc_dogFoiled_body",
        { TCDoghouse.getDogNameArg(farmId) }, nil, { eventType = eventType })
end

-- Console -----------------------------------------------------------------------------

function TCDoghouse.registerConsoleCommands()
    TCConsole.register("debug", "doghouse", {
        args = "[always|never|roll]",
        description = "The farm's dog house and what it guards; or whether the next guarded theft is seen off",
        run = function(farmId, args)
            local choice = args[1] ~= nil and string.lower(args[1]) or nil
            if choice ~= nil then
                if choice ~= TCDoghouse.FOIL.ALWAYS and choice ~= TCDoghouse.FOIL.NEVER and
                        choice ~= TCDoghouse.FOIL.ROLL then
                    return false
                end
                TCDoghouse.forcedFoil = choice ~= TCDoghouse.FOIL.ROLL and choice or nil
                return string.format("Guarded theft attempts: %s", choice == TCDoghouse.FOIL.ALWAYS and
                    "always seen off" or choice == TCDoghouse.FOIL.NEVER and "never seen off" or
                    string.format("seen off %d%% of the time", TCDoghouse.FOIL_CHANCE * 100))
            end

            local gx, gz = TCDoghouse.getGuardPosition(farmId)
            if gx == nil then
                return string.format("Farm %d has no dog house: nothing is guarded.", farmId)
            end
            local tc = g_currentMission.TheContractor
            local lines = {
                string.format("Farm %d's dog (%s) guards %d m round %.0f, %.0f. Seen off: %s", farmId,
                    TCDoghouse.getDogNameArg(farmId), TCDoghouse.GUARD_RADIUS, gx, gz,
                    TCDoghouse.forcedFoil or string.format("%d%%", TCDoghouse.FOIL_CHANCE * 100)),
            }
            if tc.Theft ~= nil then
                local eligible = tc.Theft:getEligibleVehicles(farmId)
                local guarded = 0
                for _, candidate in ipairs(eligible) do
                    if candidate.guarded then
                        guarded = guarded + 1
                    end
                    table.insert(lines, string.format("  %s: %s, weight %.2f", candidate.vehicle:getFullName(),
                        candidate.guarded and "guarded" or "not guarded", candidate.weight))
                end
                table.insert(lines, string.format("Vehicle theft: %d of %d guarded, %.4f a month", guarded, #eligible,
                    tc.Theft:getRatePerPeriod(farmId)))
            end
            if tc.DieselTheft ~= nil then
                local storage = TheContractorDieselTheft.getTank(farmId)
                table.insert(lines, string.format("Diesel theft: tank %s, %.4f a month", storage == nil and "none" or
                    TCDoghouse.isNodeGuarded(farmId, storage.rootNode) and "guarded" or "not guarded",
                    tc.DieselTheft:getRatePerPeriod(farmId)))
            end
            return table.concat(lines, "\n")
        end,
    })
end
