-- Zones from before 258: ten parking slots and four repair zones, each its
-- own placeable, now one that's sized and set up (PlaceableTCZone). A save
-- with them is turned over as it loads, in the loaded XML only, before
-- vanilla looks the old store item up (it drops a placeable without one).
-- Where it stands, its farm and its uniqueId are vanilla's and stay as they
-- were, so repair jobs still find their zone. The file itself changes only
-- when the player saves.
--
-- A customer's machine in an old zone was kept by its bay's number: that's
-- RepairContracts:portBays'.

TCZonePort = {}

TCZonePort.ZONE_FILENAME = "xml/zone.xml"

-- The old xml's name -> role, width and length in metres.
TCZonePort.OLD_ZONES = {
    parkingSlot = { "vehicle", 4, 9 },
    parkingSlotMedium = { "vehicle", 12, 9 },
    parkingSlotLarge = { "vehicle", 24, 9 },
    parkingSlotVehicleXL = { "vehicle", 8, 13.5 },
    parkingSlotImplement = { "implement", 4, 9 },
    parkingSlotImplementMedium = { "implement", 12, 9 },
    parkingSlotImplementLarge = { "implement", 24, 9 },
    parkingSlotImplementXL = { "implement", 8, 13.5 },
    parkingSlotImplementXXLLong = { "implement", 8, 22 },
    parkingSlotHarvester = { "harvester", 8, 13.5 },
    repairZone = { "repairVehicle", 4, 9 },
    repairZoneMedium = { "repairVehicle", 12, 9 },
    repairZoneLarge = { "repairVehicle", 24, 9 },
    repairZoneHarvester = { "repairHarvester", 8, 13.5 },
}

-- A yard machine bay (183) was two store items of fixed sizes, now one that's
-- sized. The big one's xml is the one that stayed, so its entry only lacks a
-- size.
TCZonePort.BAY_FILENAME = "xml/yardBay.xml"
TCZonePort.OLD_BAYS = {
    ["xml/yardBay.xml"] = { 8, 13.5 },
    ["xml/yardBaySmall.xml"] = { 5, 11 },
}

local function getBoundsFor(width, length)
    return { minX = -width * 0.5, maxX = width * 0.5, minZ = -length * 0.5, maxZ = length * 0.5 }
end

-- An old zone's role and bounds from a placeable's filename as the save has
-- it ("$moddir$FS25_TheContractor/xml/parkingSlot.xml"), and the new
-- zone's. nil for anything else.
function TCZonePort.getZone(filename)
    local prefix = "$moddir$" .. TheContractor.modName .. "/"
    if filename == nil or string.sub(filename, 1, #prefix) ~= prefix then
        return nil
    end
    local name = string.match(string.sub(filename, #prefix + 1), "^xml/(%w+)%.xml$")
    local old = name ~= nil and TCZonePort.OLD_ZONES[name] or nil
    if old == nil then
        return nil
    end
    return old[1], getBoundsFor(old[2], old[3]), prefix .. TCZonePort.ZONE_FILENAME
end

-- As port, for an old yard machine bay.
function TCZonePort.portBay(xmlFile, key)
    local prefix = "$moddir$" .. TheContractor.modName .. "/"
    local filename = xmlFile:getString(key .. "#filename")
    local bayKey = key .. "." .. TheContractor.modName .. ".tcYardBay"
    if filename == nil or string.sub(filename, 1, #prefix) ~= prefix or xmlFile:getFloat(bayKey .. "#minX") ~= nil then
        return false
    end
    local size = TCZonePort.OLD_BAYS[string.sub(filename, #prefix + 1)]
    if size == nil then
        return false
    end
    xmlFile:setString(key .. "#filename", prefix .. TCZonePort.BAY_FILENAME)
    PlaceableTCZone.saveBounds(xmlFile, bayKey, getBoundsFor(size[1], size[2]))
    TCLog.info("TheContractor: yard machine bay %s from an older version is now %g x %g m",
        tostring(xmlFile:getString(key .. "#uniqueId")), size[1], size[2])
    return true
end

-- Turns a placeable's entry over, if it's an old zone's. Whether it was.
function TCZonePort.port(xmlFile, key)
    local role, bounds, filename = TCZonePort.getZone(xmlFile:getString(key .. "#filename"))
    if role == nil then
        return TCZonePort.portBay(xmlFile, key)
    end
    local modKey = key .. "." .. TheContractor.modName
    local oldKey = modKey .. (PlaceableTCZone.isRepairRole(role) and ".tcRepairZone" or ".tcParkingSlot")
    local newKey = modKey .. ".tcZone"
    local categories, uniqueIds = PlaceableTCParkingSlot.loadFilter(xmlFile, oldKey)
    xmlFile:setString(key .. "#filename", filename)
    xmlFile:setString(newKey .. "#role", role)
    PlaceableTCZone.saveBounds(xmlFile, newKey, bounds)
    PlaceableTCParkingSlot.saveFilter(xmlFile, newKey, categories, uniqueIds)
    TCLog.info("TheContractor: %s from an older version is now a %s zone, %g x %g m",
        tostring(xmlFile:getString(key .. "#uniqueId")), role, bounds.maxX - bounds.minX, bounds.maxZ - bounds.minZ)
    return true
end

-- Installed once: the class outlives a savegame, and the wrapper looks
-- TCZonePort up by name when it runs. Only a server loads placeables from
-- XML.
if PlaceableSystem ~= nil and PlaceableSystem.loadPlaceableFromXML ~= nil and
        not PlaceableSystem.tcZonePortInstalled then
    PlaceableSystem.loadPlaceableFromXML = Utils.overwrittenFunction(PlaceableSystem.loadPlaceableFromXML,
        function(placeableSystem, superFunc, xmlFile, key, ...)
            TCZonePort.port(xmlFile, key)
            return superFunc(placeableSystem, xmlFile, key, ...)
        end)
    PlaceableSystem.tcZonePortInstalled = true
end
