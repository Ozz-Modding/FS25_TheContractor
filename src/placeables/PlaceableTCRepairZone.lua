-- Repair zone (100): a zone (258, PlaceableTCZone) with one of the repair
-- roles, marking where customers' machines turn up for repair or a service. A
-- repair zone is a placeable with the data below under KEY, which the zone
-- puts there, with a parking slot's footprint.
-- TheContractorRepairContracts decides what arrives and when.
--
-- Room: each customer's machine has a space of its own in the zone, a
-- rectangle its own size ({ x, z, width, length }, its corner from the
-- zone's root node along the zone's axes, so it stays put when a side's
-- moved). RepairContracts keeps them on its arrivals, jobs and collections;
-- findSpace finds the next. getStandardSpaces is only how the zone's size
-- sets how often customers come, and where a machine's put first: the player
-- never sees or sets it.
--
-- zoneType is "vehicle" (tractors) or "harvester" (self-propelled
-- harvesters), like a parking slot's slotType. The filter is a parking
-- slot's (PlaceableTCParkingSlot.newFilter) with no machines in it, since
-- customers' machines aren't the farm's.

PlaceableTCRepairZone = {}

PlaceableTCRepairZone.KEY = "tcRepairZoneData"

PlaceableTCRepairZone.ZONE_TYPE = {
    VEHICLE = "vehicle",
    HARVESTER = "harvester",
}

-- A standard space's width and length by zone type, in metres.
PlaceableTCRepairZone.STANDARD_SPACE = {
    vehicle = { width = 4, length = 9 },
    harvester = { width = 8, length = 13.5 },
}
-- How far apart the places findSpace tries are, in metres.
PlaceableTCRepairZone.SPACE_STEP = 0.5

function PlaceableTCRepairZone.isZone(object)
    return type(object) == "table" and object[PlaceableTCRepairZone.KEY] ~= nil
end

function PlaceableTCRepairZone.getZoneType(placeable)
    local data = placeable[PlaceableTCRepairZone.KEY]
    return data ~= nil and data.zoneType or PlaceableTCRepairZone.ZONE_TYPE.VEHICLE
end

-- The whole zone's rectangle (PlaceableTCParkingSlot.getAreaFromNodes'
-- shape), or nil.
function PlaceableTCRepairZone.getArea(placeable)
    return PlaceableTCParkingSlot.getAreaFromNodes(placeable[PlaceableTCRepairZone.KEY])
end

-- Room --------------------------------------------------------------------------

-- Where the zone's start corner is from its root node, along its axes.
local function getCorner(placeable)
    local bounds = placeable[PlaceableTCRepairZone.KEY].bounds
    if bounds == nil then
        return 0, 0
    end
    return bounds.minX, bounds.minZ
end

-- A space's rectangle in the world, or nil.
function PlaceableTCRepairZone.getSpaceArea(placeable, space)
    local area = PlaceableTCRepairZone.getArea(placeable)
    if area == nil or space == nil then
        return nil
    end
    local cornerX, cornerZ = getCorner(placeable)
    local u, v = space.x - cornerX, space.z - cornerZ
    return {
        x = area.x + area.uX * u + area.vX * v,
        z = area.z + area.uZ * u + area.vZ * v,
        uX = area.uX,
        uZ = area.uZ,
        vX = area.vX,
        vZ = area.vZ,
        width = space.width,
        length = space.length,
    }
end

-- The standard spaces the zone's divided into, along its width and then its
-- length. Always one, however small the zone.
function PlaceableTCRepairZone.getStandardSpaces(placeable)
    local area = PlaceableTCRepairZone.getArea(placeable)
    if area == nil then
        return {}
    end
    local standard = PlaceableTCRepairZone.STANDARD_SPACE[PlaceableTCRepairZone.getZoneType(placeable)]
    local columns = math.max(1, math.floor(area.width / standard.width + 0.001))
    local rows = math.max(1, math.floor(area.length / standard.length + 0.001))
    local width, length = area.width / columns, area.length / rows
    local cornerX, cornerZ = getCorner(placeable)
    local spaces = {}
    for row = 1, rows do
        for column = 1, columns do
            table.insert(spaces, { x = cornerX + (column - 1) * width, z = cornerZ + (row - 1) * length,
                width = width, length = length })
        end
    end
    return spaces
end

local function overlaps(a, b)
    local hair = 0.001
    return a.x + a.width > b.x + hair and b.x + b.width > a.x + hair and a.z + a.length > b.z + hair and
        b.z + b.length > a.z + hair
end

local function isFree(space, taken)
    for _, other in ipairs(taken) do
        if overlaps(space, other) then
            return false
        end
    end
    return true
end

-- A space width by length clear of the taken ones, or nil: in the middle of
-- a standard one if it fits, else the first place there's room.
function PlaceableTCRepairZone.findSpace(placeable, width, length, taken)
    local area = PlaceableTCRepairZone.getArea(placeable)
    if area == nil or width > area.width or length > area.length then
        return nil
    end
    for _, standard in ipairs(PlaceableTCRepairZone.getStandardSpaces(placeable)) do
        if width <= standard.width + 0.001 and length <= standard.length + 0.001 then
            local space = { x = standard.x + (standard.width - width) * 0.5,
                z = standard.z + (standard.length - length) * 0.5, width = width, length = length }
            if isFree(space, taken) then
                return space
            end
        end
    end
    local cornerX, cornerZ = getCorner(placeable)
    local step = PlaceableTCRepairZone.SPACE_STEP
    for row = 0, math.floor((area.length - length) / step) do
        for column = 0, math.floor((area.width - width) / step) do
            local space = { x = cornerX + column * step, z = cornerZ + row * step, width = width, length = length }
            if isFree(space, taken) then
                return space
            end
        end
    end
    return nil
end

-- Whether a space is all inside the zone's bounds.
function PlaceableTCRepairZone.isSpaceInside(space, bounds)
    local hair = 0.02
    return space.x >= bounds.minX - hair and space.x + space.width <= bounds.maxX + hair and
        space.z >= bounds.minZ - hair and space.z + space.length <= bounds.maxZ + hair
end

-- To and from TheContractor.xml (the legacy XML API); nil without one.
function PlaceableTCRepairZone.saveSpace(xmlFile, key, space)
    if space ~= nil then
        setXMLFloat(xmlFile, key .. ".space#x", space.x)
        setXMLFloat(xmlFile, key .. ".space#z", space.z)
        setXMLFloat(xmlFile, key .. ".space#width", space.width)
        setXMLFloat(xmlFile, key .. ".space#length", space.length)
    end
end

function PlaceableTCRepairZone.loadSpace(xmlFile, key)
    local space = {
        x = getXMLFloat(xmlFile, key .. ".space#x"),
        z = getXMLFloat(xmlFile, key .. ".space#z"),
        width = getXMLFloat(xmlFile, key .. ".space#width"),
        length = getXMLFloat(xmlFile, key .. ".space#length"),
    }
    if space.x == nil or space.z == nil or space.width == nil or space.length == nil then
        return nil
    end
    return space
end

-- The middle of a rectangle: x, z.
function PlaceableTCRepairZone.getAreaCentre(area)
    return area.x + (area.uX * area.width + area.vX * area.length) * 0.5,
        area.z + (area.uZ * area.width + area.vZ * area.length) * 0.5
end

-- Filter ------------------------------------------------------------------------

function PlaceableTCRepairZone.getFilter(placeable)
    local data = placeable[PlaceableTCRepairZone.KEY]
    return data ~= nil and data.filter or PlaceableTCParkingSlot.newFilter()
end

-- Whether the zone takes a store category (an unfiltered zone takes any).
function PlaceableTCRepairZone.takesCategory(placeable, categoryName)
    local filter = PlaceableTCRepairZone.getFilter(placeable)
    if #filter.categories == 0 then
        return true
    end
    return categoryName ~= nil and filter.categorySet[categoryName] == true
end
