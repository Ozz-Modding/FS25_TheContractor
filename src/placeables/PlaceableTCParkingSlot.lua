-- Parking slot (062): a zone (258, PlaceableTCZone) with one of the parking
-- roles, marking where equipment back from a job is parked (see
-- src/util/TCParking.lua and src/business/Parking.lua). A slot is a
-- placeable with the data below under KEY, which the zone puts there.
--
-- Footprint: three locator nodes, start/width/height, the idiom vanilla's
-- clearArea/levelArea use. Parked vehicles face from the start edge towards
-- the height node. Standing spots, yard centres and yard bays use the same
-- shape (getAreaFromNodes).
--
-- Slot types: a slot is for one kind of machine: "harvester" (a drivable
-- machine with a Combine spec: combines, forage and beet harvesters),
-- "vehicle" (anything else drivable: tractors, loaders, other self-propelled
-- machines) or "implement" (everything else: trailers, tools, headers). A
-- slot only ever takes its own kind (TCParking.findSpot).
--
-- Filter (086): the player can narrow a slot to some store categories (the
-- vehicle's primary one, TCEquipmentClass.getCategory) and/or some of the
-- farm's own machines. An empty filter takes anything of the slot's type.
-- Machines are object ids in memory and on the wire and uniqueIds in the
-- save; a loaded slot keeps the uniqueIds aside (placeables load before
-- vehicles) until resolveSavedVehicles. How a filter ranks slots is
-- TCParking.getSlotRank.

PlaceableTCParkingSlot = {}

PlaceableTCParkingSlot.KEY = "tcParkingSlotData"

PlaceableTCParkingSlot.SLOT_TYPE = {
    VEHICLE = "vehicle",
    IMPLEMENT = "implement",
    HARVESTER = "harvester",
}

function PlaceableTCParkingSlot.isSlot(object)
    return type(object) == "table" and object[PlaceableTCParkingSlot.KEY] ~= nil
end

-- The slot's SLOT_TYPE.
function PlaceableTCParkingSlot.getSlotType(placeable)
    local data = placeable[PlaceableTCParkingSlot.KEY]
    return data ~= nil and data.slotType or PlaceableTCParkingSlot.SLOT_TYPE.VEHICLE
end

-- The SLOT_TYPE a vehicle parks in: self-propelled harvesters in harvester
-- slots, other drivable machines in vehicle slots, everything else
-- (trailed harvesters too) in implement slots.
function PlaceableTCParkingSlot.getSlotTypeFor(vehicle)
    if vehicle.spec_drivable ~= nil then
        if vehicle.spec_combine ~= nil then
            return PlaceableTCParkingSlot.SLOT_TYPE.HARVESTER
        end
        return PlaceableTCParkingSlot.SLOT_TYPE.VEHICLE
    end
    return PlaceableTCParkingSlot.SLOT_TYPE.IMPLEMENT
end

-- The slot's rectangle at its current transform: the start corner (x, z),
-- unit axes along its width (uX, uZ) and towards the height node (vX, vZ),
-- and the two lengths. nil if the xml's nodes are missing.
function PlaceableTCParkingSlot.getArea(placeable)
    return PlaceableTCParkingSlot.getAreaFromNodes(placeable[PlaceableTCParkingSlot.KEY])
end

-- The same rectangle from any spec data with start/width/height nodes (065's
-- standing spots use it too).
function PlaceableTCParkingSlot.getAreaFromNodes(data)
    if data == nil or data.startNode == nil or data.widthNode == nil or data.heightNode == nil then
        return nil
    end

    local sx, _, sz = getWorldTranslation(data.startNode)
    local wx, _, wz = getWorldTranslation(data.widthNode)
    local hx, _, hz = getWorldTranslation(data.heightNode)
    local width = MathUtil.vector2Length(wx - sx, wz - sz)
    local length = MathUtil.vector2Length(hx - sx, hz - sz)
    if width <= 0 or length <= 0 then
        return nil
    end

    return {
        x = sx,
        z = sz,
        uX = (wx - sx) / width,
        uZ = (wz - sz) / width,
        vX = (hx - sx) / length,
        vZ = (hz - sz) / length,
        width = width,
        length = length,
    }
end

-- Whether x, z is inside an area from getArea/getAreaFromNodes.
function PlaceableTCParkingSlot.isInArea(area, x, z)
    local dx, dz = x - area.x, z - area.z
    local u = dx * area.uX + dz * area.uZ
    local v = dx * area.vX + dz * area.vZ
    return u >= 0 and u <= area.width and v >= 0 and v <= area.length
end

-- Filter (086) ----------------------------------------------------------------

-- { categories = sorted store category names, vehicleIds = sorted object
-- ids }, plus a set of each for lookups. Only built here, so the lists and
-- the sets always agree.
function PlaceableTCParkingSlot.newFilter(categories, vehicleIds)
    local filter = { categories = {}, vehicleIds = {}, categorySet = {}, vehicleSet = {} }
    for _, name in ipairs(categories or {}) do
        if not filter.categorySet[name] then
            filter.categorySet[name] = true
            table.insert(filter.categories, name)
        end
    end
    for _, vehicleId in ipairs(vehicleIds or {}) do
        if not filter.vehicleSet[vehicleId] then
            filter.vehicleSet[vehicleId] = true
            table.insert(filter.vehicleIds, vehicleId)
        end
    end
    table.sort(filter.categories)
    table.sort(filter.vehicleIds)
    return filter
end

-- Whether the filter narrows anything: a category, or a machine that still
-- exists. A filter of only sold machines takes anything again, rather than
-- nothing until the next save drops them.
function PlaceableTCParkingSlot.isFilterActive(filter)
    if #filter.categories > 0 then
        return true
    end
    for _, vehicleId in ipairs(filter.vehicleIds) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        if vehicle ~= nil and not vehicle.isDeleted then
            return true
        end
    end
    return false
end

function PlaceableTCParkingSlot.getFilter(placeable)
    local data = placeable[PlaceableTCParkingSlot.KEY]
    return data ~= nil and data.filter or PlaceableTCParkingSlot.newFilter()
end

function PlaceableTCParkingSlot.writeFilter(streamId, filter)
    streamWriteUInt16(streamId, #filter.categories)
    for _, name in ipairs(filter.categories) do
        streamWriteString(streamId, name)
    end
    streamWriteUInt16(streamId, #filter.vehicleIds)
    for _, vehicleId in ipairs(filter.vehicleIds) do
        streamWriteInt32(streamId, vehicleId)
    end
end

function PlaceableTCParkingSlot.readFilter(streamId)
    local categories = {}
    local count = streamReadUInt16(streamId)
    for _ = 1, count do
        table.insert(categories, streamReadString(streamId))
    end
    local vehicleIds = {}
    count = streamReadUInt16(streamId)
    for _ = 1, count do
        table.insert(vehicleIds, streamReadInt32(streamId))
    end
    return PlaceableTCParkingSlot.newFilter(categories, vehicleIds)
end

-- The uniqueIds to save for a slot's data. One whose saved machines haven't
-- been resolved yet gives them back as they were.
function PlaceableTCParkingSlot.getFilterUniqueIds(data)
    if data.savedVehicleUniqueIds ~= nil then
        return data.savedVehicleUniqueIds
    end
    local uniqueIds = {}
    for _, vehicleId in ipairs(data.filter.vehicleIds) do
        local uniqueId = TCVehicleIds.getUniqueId(vehicleId)
        if uniqueId ~= nil then
            table.insert(uniqueIds, uniqueId)
        end
    end
    return uniqueIds
end

-- To and from the zone's entry in placeables.xml (vanilla's XMLFile object).
function PlaceableTCParkingSlot.saveFilter(xmlFile, key, categories, uniqueIds)
    for i, name in ipairs(categories) do
        xmlFile:setString(string.format("%s.filter.category(%d)#name", key, i - 1), name)
    end
    for i, uniqueId in ipairs(uniqueIds) do
        xmlFile:setString(string.format("%s.filter.vehicle(%d)#uniqueId", key, i - 1), uniqueId)
    end
end

local function loadList(xmlFile, path)
    local list = {}
    while true do
        local value = xmlFile:getString(string.format(path, #list))
        if value == nil then
            return list
        end
        table.insert(list, value)
    end
end

-- Lists of category names and machine uniqueIds.
function PlaceableTCParkingSlot.loadFilter(xmlFile, key)
    return loadList(xmlFile, key .. ".filter.category(%d)#name"),
        loadList(xmlFile, key .. ".filter.vehicle(%d)#uniqueId")
end

-- Server, once vehicles exist (TCParking.resolveSavedVehicles). A machine
-- that's gone drops out of the filter.
function PlaceableTCParkingSlot.resolveSavedVehicles(placeable)
    local data = placeable[PlaceableTCParkingSlot.KEY]
    if data == nil or data.savedVehicleUniqueIds == nil then
        return
    end
    local vehicleIds = TCVehicleIds.resolveList(data.savedVehicleUniqueIds)
    data.filter = PlaceableTCParkingSlot.newFilter(data.filter.categories, vehicleIds)
    data.savedVehicleUniqueIds = nil
end
