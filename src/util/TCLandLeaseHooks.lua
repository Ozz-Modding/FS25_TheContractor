-- What leasing a farmland (259) mustn't allow, though vanilla has it down as
-- the farm's own:
--   Selling it: refused on the server, whoever asks (the map's Sell button
--   is hidden too, TCLeaseMapAction).
--   Borrowing against it: left out of the farm's equity.
--   Building on it. Vanilla asks in three places: along lines (placeables'
--   areas, fences, orchards, rice fields), at a landscaping brush's corners,
--   and by point with contractors ruled out, which only construction does.
--   FarmlandManager:getIsOwnedByFarmAtWorldPosition is left alone, since
--   field work and wheels ask it too.

--
-- And the other way round, land a farm's let to a farmer (261), which vanilla
-- has down as nobody's: nobody can buy it, its own farm included, and it
-- still counts in that farm's equity.

TCLandLeaseHooks = {}

-- Metres between the points checked along a line.
TCLandLeaseHooks.LINE_STEP = 2

local function getLeases()
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    return tc ~= nil and tc.LandLeases or nil
end

local function getLettings()
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    return tc ~= nil and tc.LandLettings or nil
end

function TCLandLeaseHooks.isLeasedAt(x, z)
    local leases = getLeases()
    return leases ~= nil and next(leases.leases) ~= nil and
        leases:getLease(g_farmlandManager:getFarmlandIdAtWorldPosition(x, z)) ~= nil
end

function TCLandLeaseHooks.isLeasedAlong(x1, z1, x2, z2)
    local leases = getLeases()
    if leases == nil or next(leases.leases) == nil then
        return false
    end
    local dx, dz = x2 - x1, z2 - z1
    local steps = math.max(1, math.ceil(math.sqrt(dx * dx + dz * dz) / TCLandLeaseHooks.LINE_STEP))
    for i = 0, steps do
        if TCLandLeaseHooks.isLeasedAt(x1 + dx * i / steps, z1 + dz * i / steps) then
            return true
        end
    end
    return false
end

function TCLandLeaseHooks.runFarmlandState(event, superFunc, connection)
    local leases = getLeases()
    if leases ~= nil and not connection:getIsServer() and event.farmId == FarmlandManager.NO_OWNER_FARM_ID and
            leases:getLease(event.id) ~= nil then
        TCLog.info("TheContractor: refused to sell farmland %d, which is only leased", event.id)
        return
    end
    local lettings = getLettings()
    if lettings ~= nil and not connection:getIsServer() and event.farmId ~= FarmlandManager.NO_OWNER_FARM_ID and
            lettings:getLetting(event.id) ~= nil then
        TCLog.info("TheContractor: refused to sell farm %d farmland %d, which is let", event.farmId, event.id)
        return
    end
    superFunc(event, connection)
end

function TCLandLeaseHooks.getEquity(farm, superFunc)
    local equity = superFunc(farm)
    local leases, lettings = getLeases(), getLettings()
    if leases ~= nil then
        equity = equity - leases:getLeasedValue(farm.farmId)
    end
    if lettings ~= nil then
        equity = equity + lettings:getLetValue(farm.farmId)
    end
    return equity
end

function TCLandLeaseHooks.getIsOwnedByFarmAlongLine(manager, superFunc, farmId, x1, z1, x2, z2)
    return superFunc(manager, farmId, x1, z1, x2, z2) and not TCLandLeaseHooks.isLeasedAlong(x1, z1, x2, z2)
end

-- Not a method: x takes the place of self.
function TCLandLeaseHooks.isModificationAreaOnOwnedLand(x, superFunc, z, radius, farmId)
    return superFunc(x, z, radius, farmId) and not (TCLandLeaseHooks.isLeasedAt(x - radius, z - radius) or
        TCLandLeaseHooks.isLeasedAt(x - radius, z + radius) or TCLandLeaseHooks.isLeasedAt(x + radius, z - radius) or
        TCLandLeaseHooks.isLeasedAt(x + radius, z + radius))
end

function TCLandLeaseHooks.canFarmAccessLand(handler, superFunc, farmId, x, z, disallowContracting)
    return superFunc(handler, farmId, x, z, disallowContracting) and
        not (disallowContracting == true and TCLandLeaseHooks.isLeasedAt(x, z))
end

FarmlandStateEvent.run = Utils.overwrittenFunction(FarmlandStateEvent.run, TCLandLeaseHooks.runFarmlandState)
Farm.getEquity = Utils.overwrittenFunction(Farm.getEquity, TCLandLeaseHooks.getEquity)
FarmlandManager.getIsOwnedByFarmAlongLine = Utils.overwrittenFunction(FarmlandManager.getIsOwnedByFarmAlongLine,
    TCLandLeaseHooks.getIsOwnedByFarmAlongLine)
Landscaping.isModificationAreaOnOwnedLand = Utils.overwrittenFunction(Landscaping.isModificationAreaOnOwnedLand,
    TCLandLeaseHooks.isModificationAreaOnOwnedLand)
AccessHandler.canFarmAccessLand = Utils.overwrittenFunction(AccessHandler.canFarmAccessLand,
    TCLandLeaseHooks.canFarmAccessLand)
