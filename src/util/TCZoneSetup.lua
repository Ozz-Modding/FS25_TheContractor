-- Setting a zone up (258): Shift+R (TCCustomizePrompt) while the local
-- player's on foot in one of their farm's zones opens TCParkingSlotDialog
-- with ADAPTER: what the zone's for (its role) first, then what it takes,
-- picked from what suits the role. A parking slot takes store categories and
-- the farm's own machines (TCParkingSlotFilter), a repair zone the
-- categories of the customers' machines that fit in it
-- (TheContractorRepairContracts:getCategoryChoices). Saving sends
-- TCZoneEvent, and Park now saves, then sends TCParkSlotEvent.

TCZoneSetup = {}

-- The local farm's zone holding x, z, the one whose middle's nearest if
-- there are several, and how far that is; or nil.
function TCZoneSetup.getOwnZoneAt(x, z)
    local best, bestDistance = nil, math.huge
    for _, zone in ipairs(TCParking.getZones(g_currentMission:getFarmId())) do
        local area = PlaceableTCZone.getArea(zone)
        if area ~= nil and PlaceableTCParkingSlot.isInArea(area, x, z) then
            local middleX, middleZ = PlaceableTCRepairZone.getAreaCentre(area)
            local distance = MathUtil.vector2Length(x - middleX, z - middleZ)
            if distance < bestDistance then
                best, bestDistance = zone, distance
            end
        end
    end
    return best, bestDistance
end

-- The roles on offer: the repair ones only with ADS's repair contracts, but
-- always the one the zone has.
function TCZoneSetup.getRoles(current)
    local roles = {}
    for _, role in ipairs(PlaceableTCZone.ROLES) do
        if role == current or not PlaceableTCZone.isRepairRole(role) or TCADSRepairContracts.isActive() then
            table.insert(roles, role)
        end
    end
    return roles
end

-- The dialog's rows for a role (see TCParkingSlotDialog.getRows). filter is
-- the zone's own, or none for a role it hasn't got: its categories stay on
-- offer.
function TCZoneSetup.getRows(zone, farmId, filter, role)
    local rows = {}
    local area = PlaceableTCZone.getArea(zone)
    local names
    if PlaceableTCZone.isRepairRole(role) then
        names = g_currentMission.TheContractor.RepairContracts:getCategoryChoices(PlaceableTCZone.REPAIR_TYPES[role],
            area, filter)
    else
        names = TCParkingSlotFilter.getCategoryChoices(role, farmId, filter)
    end
    for _, name in ipairs(names) do
        table.insert(rows, { kind = "category", key = name, title = TCParkingSlotFilter.getCategoryTitle(name) })
    end

    local vehicleRows = {}
    for _, vehicle in ipairs(TCParkingSlotFilter.getEligibleVehicles(role, farmId)) do
        local vehicleId = NetworkUtil.getObjectId(vehicle)
        if vehicleId ~= nil then
            local isHere = false
            if area ~= nil and vehicle.rootNode ~= nil then
                local x, _, z = getWorldTranslation(vehicle.rootNode)
                isHere = PlaceableTCParkingSlot.isInArea(area, x, z)
            end
            table.insert(vehicleRows, { kind = "vehicle", key = vehicleId, title = vehicle:getFullName(),
                isHere = isHere, fits = area ~= nil and TCParking.fitsInArea(vehicle, area),
                category = TCEquipmentClass.getCategory(vehicle) })
        end
    end
    table.sort(vehicleRows, function(a, b)
        if a.isHere ~= b.isHere then
            return a.isHere
        end
        return a.title < b.title
    end)
    for _, row in ipairs(vehicleRows) do
        table.insert(rows, row)
    end
    return rows
end

-- A machine row's chip: "here" standing in the zone, else "fits" or
-- "tooBig" for one the ticked filter takes, or nil for one it doesn't.
function TCZoneSetup.getRowStatus(row, filter)
    if row.kind ~= "vehicle" then
        return nil
    elseif row.isHere then
        return "here"
    end
    local isTaken = (#filter.categories == 0 and #filter.vehicleIds == 0) or filter.vehicleSet[row.key] == true or
        (row.category ~= nil and filter.categorySet[row.category] == true)
    if not isTaken then
        return nil
    end
    return row.fits and "fits" or "tooBig"
end

-- PlaceableTCZone is a specialization, which the game loads after this file:
-- only ever used inside a function here.
TCZoneSetup.ADAPTER = {
    getTitle = function()
        return g_i18n:getText("tc_zone_name")
    end,
    getHint = function(zone, role)
        if PlaceableTCZone.isRepairRole(role) then
            return g_i18n:getText("tc_repairZone_dialogHint_" .. PlaceableTCZone.REPAIR_TYPES[role])
        end
        return g_i18n:getText("tc_parkingSlot_dialogHint_" .. role)
    end,
    getEmptyKey = function(role)
        return PlaceableTCZone.isRepairRole(role) and "tc_repairZone_nothingFits" or "tc_parkingSlot_nothingToPick"
    end,
    getRole = function(zone)
        return PlaceableTCZone.getRole(zone)
    end,
    getRoles = TCZoneSetup.getRoles,
    getRoleText = function(role)
        return PlaceableTCZone.getRoleText(role)
    end,
    getRoleDescription = function(role)
        return g_i18n:getText("tc_zone_roleInfo_" .. role)
    end,
    getFilter = function(zone)
        return PlaceableTCZone.getFilter(zone)
    end,
    getRows = TCZoneSetup.getRows,
    getRowStatus = TCZoneSetup.getRowStatus,
    getSummary = function(zone, filter, role)
        return TCParkingSlotFilter.getSummary(role, filter)
    end,
    send = function(zone, farmId, filter, role)
        g_client:getServerConnection():sendEvent(TCZoneEvent.newSetup(NetworkUtil.getObjectId(zone), farmId, role,
            filter))
    end,
    canParkNow = function(role)
        return not PlaceableTCZone.isRepairRole(role)
    end,
    parkNow = function(zone, farmId)
        g_client:getServerConnection():sendEvent(TCParkSlotEvent.new(NetworkUtil.getObjectId(zone), farmId))
    end,
}
