-- The "Set repair zone filter" prompt (100), offered while the local player
-- is on foot inside one of their farm's zones. It opens 086's
-- TCParkingSlotDialog with ZONE_ADAPTER: store categories only, from the
-- models the zone can get (TheContractorRepairContracts:getCategoryChoices).
-- 130: no longer an activatable on R; TCCustomizePrompt offers it on its own
-- key (Shift+R) from getOwnZoneAt and getAreaCentre.

TCRepairZoneActivatable = {}

TCRepairZoneActivatable.ZONE_ADAPTER = {
    getTitle = function()
        return g_i18n:getText("tc_repairZone_dialogTitle")
    end,
    getHint = function(zone)
        return g_i18n:getText("tc_repairZone_dialogHint_" .. PlaceableTCRepairZone.getZoneType(zone))
    end,
    getFilter = function(zone)
        return PlaceableTCRepairZone.getFilter(zone)
    end,
    getCategoryChoices = function(zone, farmId, filter)
        return g_currentMission.TheContractor.RepairContracts:getCategoryChoices(zone, filter)
    end,
    getEligibleVehicles = function(zone, farmId)
        return {}
    end,
    getArea = function(zone)
        return PlaceableTCRepairZone.getArea(zone)
    end,
    getSummary = function(zone, filter)
        return TCRepairZoneActivatable.getSummary(zone, filter)
    end,
    send = function(zone, farmId, filter)
        g_client:getServerConnection():sendEvent(TCRepairZoneFilterEvent.new(NetworkUtil.getObjectId(zone), farmId,
            filter))
    end,
}

-- "Any tractor", or the categories' titles, or a count.
function TCRepairZoneActivatable.getSummary(zone, filter)
    if #filter.categories == 0 then
        return g_i18n:getText("tc_repairZone_takesAny_" .. PlaceableTCRepairZone.getZoneType(zone))
    end
    if #filter.categories > TCParkingSlotFilter.SUMMARY_MAX_NAMES then
        return string.format(g_i18n:getText("tc_parkingSlot_takesCount"), #filter.categories)
    end
    local names = {}
    for _, name in ipairs(filter.categories) do
        table.insert(names, TCParkingSlotFilter.getCategoryTitle(name))
    end
    return table.concat(names, ", ")
end

-- Server: the requested filter with categories the store doesn't know
-- dropped.
function TCRepairZoneActivatable.sanitise(filter)
    local categories = {}
    for _, name in ipairs(filter.categories) do
        if g_storeManager:getCategoryByName(name) ~= nil then
            table.insert(categories, name)
        end
    end
    return PlaceableTCParkingSlot.newFilter(categories)
end

-- The local farm's zone holding x, z, or nil.
function TCRepairZoneActivatable.getOwnZoneAt(x, z)
    for _, zone in ipairs(TheContractorRepairContracts.getZones(g_currentMission:getFarmId())) do
        local area = PlaceableTCRepairZone.getArea(zone)
        if area ~= nil and PlaceableTCParkingSlot.isInArea(area, x, z) then
            return zone
        end
    end
    return nil
end
