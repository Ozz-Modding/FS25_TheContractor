-- Zone (258): the one placeable for parking slots (062) and repair zones
-- (100). The player places it, sizes it by its sides (src/brush/TCZoneBrush.lua)
-- and sets what it's for, its role, and its filter with Shift+R
-- (src/util/TCZoneSetup.lua). A marker only: no leveling, no foliage
-- clearing, no collision, and its outline is TCZoneOutlines'.
--
-- What the rest of the mod sees is the role's: a zone holds
-- PlaceableTCParkingSlot's data or PlaceableTCRepairZone's under that
-- class's KEY, never both, so it's a parking slot or a repair zone to
-- anything that asks (isSlot, isZone, getArea, getFilter).
--
-- Bounds: { minX, maxX, minZ, maxZ } from the root node, which stays where
-- the zone was placed whatever's done to the sides, so it can end up outside
-- them. Machines face +Z. The footprint's three nodes are moved to match.
--
-- Role, bounds and filter are saved in the placeable's entry in
-- placeables.xml, streamed with it and changed through TCZoneEvent. Zones
-- from before 258 are TCZonePort's.
--
-- A yard machine bay (183, PlaceableTCYardBay) is sized the same way: the
-- bounds functions here take one too (getSizedData), and nothing else does.
--
-- Loaded by the base game's placeable specialization manager (modDesc), not
-- sourced by main.lua.

PlaceableTCZone = {}

PlaceableTCZone.KEY = "tcZoneData"

-- In the order the setup dialog goes through them. The stream sends a
-- role's place here, so a new one goes on the end.
PlaceableTCZone.ROLES = { "vehicle", "implement", "harvester", "repairVehicle", "repairHarvester" }
PlaceableTCZone.DEFAULT_ROLE = "vehicle"
PlaceableTCZone.ROLE_BITS = 4

-- The repair roles' ZONE_TYPE. The others are SLOT_TYPEs themselves.
PlaceableTCZone.REPAIR_TYPES = {
    repairVehicle = "vehicle",
    repairHarvester = "harvester",
}

-- As placed, in metres.
PlaceableTCZone.DEFAULT_BOUNDS = { minX = -2, maxX = 2, minZ = -4.5, maxZ = 4.5 }
-- The least and most a zone's width or length can be, in metres.
PlaceableTCZone.MIN_SIZE = 2
PlaceableTCZone.MAX_SIZE = 60

-- The sides, and the bound each one moves.
PlaceableTCZone.SIDES = {
    left = { bound = "minX", opposite = "maxX", axis = "x", sign = -1 },
    right = { bound = "maxX", opposite = "minX", axis = "x", sign = 1 },
    back = { bound = "minZ", opposite = "maxZ", axis = "z", sign = -1 },
    front = { bound = "maxZ", opposite = "minZ", axis = "z", sign = 1 },
}

local BOUND_KEYS = { "minX", "maxX", "minZ", "maxZ" }

function PlaceableTCZone.prerequisitesPresent(specializations)
    return true
end

function PlaceableTCZone.registerXMLPaths(schema, basePath)
    schema:setXMLSpecializationType("TCZone")
    schema:register(XMLValueType.NODE_INDEX, basePath .. ".zone#startNode", "Footprint start node")
    schema:register(XMLValueType.NODE_INDEX, basePath .. ".zone#widthNode", "Footprint width node")
    schema:register(XMLValueType.NODE_INDEX, basePath .. ".zone#heightNode",
        "Footprint height node (machines face this way)")
    schema:setXMLSpecializationType()
end

function PlaceableTCZone.registerBounds(schema, basePath)
    for _, name in ipairs(BOUND_KEYS) do
        schema:register(XMLValueType.FLOAT, basePath .. "#" .. name, "Side, in metres from where it was placed")
    end
end

function PlaceableTCZone.registerSavegameXMLPaths(schema, basePath)
    schema:setXMLSpecializationType("TCZone")
    schema:register(XMLValueType.STRING, basePath .. "#role", "What the zone's for")
    PlaceableTCZone.registerBounds(schema, basePath)
    schema:register(XMLValueType.STRING, basePath .. ".filter.category(?)#name", "Store category the zone takes")
    schema:register(XMLValueType.STRING, basePath .. ".filter.vehicle(?)#uniqueId", "Machine the zone takes")
    schema:setXMLSpecializationType()
end

function PlaceableTCZone.registerOverwrittenFunctions(placeableType)
    SpecializationUtil.registerOverwrittenFunction(placeableType, "getName", PlaceableTCZone.getName)
end

function PlaceableTCZone.registerEventListeners(placeableType)
    SpecializationUtil.registerEventListener(placeableType, "onLoad", PlaceableTCZone)
    SpecializationUtil.registerEventListener(placeableType, "onReadStream", PlaceableTCZone)
    SpecializationUtil.registerEventListener(placeableType, "onWriteStream", PlaceableTCZone)
end

function PlaceableTCZone:onLoad(savegame)
    local xmlFile = self.xmlFile
    self[PlaceableTCZone.KEY] = {
        startNode = xmlFile:getValue("placeable.zone#startNode", nil, self.components, self.i3dMappings),
        widthNode = xmlFile:getValue("placeable.zone#widthNode", nil, self.components, self.i3dMappings),
        heightNode = xmlFile:getValue("placeable.zone#heightNode", nil, self.components, self.i3dMappings),
    }
    PlaceableTCZone.setBounds(self, PlaceableTCZone.DEFAULT_BOUNDS)
    PlaceableTCZone.setUp(self, PlaceableTCZone.DEFAULT_ROLE)
end

-- "Vehicle parking", "Tractor repair"...
function PlaceableTCZone:getName(superFunc)
    return PlaceableTCZone.getRoleText(PlaceableTCZone.getRole(self))
end

function PlaceableTCZone.isZone(object)
    return type(object) == "table" and object[PlaceableTCZone.KEY] ~= nil
end

-- Role -----------------------------------------------------------------------

function PlaceableTCZone.getRole(placeable)
    local data = placeable[PlaceableTCZone.KEY]
    return data ~= nil and data.role or PlaceableTCZone.DEFAULT_ROLE
end

function PlaceableTCZone.getRoleText(role)
    return g_i18n:getText("tc_zone_role_" .. role)
end

function PlaceableTCZone.isRole(role)
    for _, name in ipairs(PlaceableTCZone.ROLES) do
        if name == role then
            return true
        end
    end
    return false
end

function PlaceableTCZone.isRepairRole(role)
    return PlaceableTCZone.REPAIR_TYPES[role] ~= nil
end

-- What a role's data goes under and is made with.
local function newRoleData(data, role, filter)
    local roleData = {
        startNode = data.startNode,
        widthNode = data.widthNode,
        heightNode = data.heightNode,
        bounds = data.bounds,
    }
    if PlaceableTCZone.isRepairRole(role) then
        roleData.zoneType = PlaceableTCZone.REPAIR_TYPES[role]
        roleData.filter = PlaceableTCParkingSlot.newFilter(filter ~= nil and filter.categories or nil)
        return PlaceableTCRepairZone.KEY, roleData
    end
    roleData.slotType = role
    roleData.filter = filter or PlaceableTCParkingSlot.newFilter()
    return PlaceableTCParkingSlot.KEY, roleData
end

-- Every machine: what the zone's for, and its filter (nil: none).
function PlaceableTCZone.setUp(placeable, role, filter)
    local data = placeable[PlaceableTCZone.KEY]
    data.role = role
    local key, roleData = newRoleData(data, role, filter)
    placeable[PlaceableTCParkingSlot.KEY] = nil
    placeable[PlaceableTCRepairZone.KEY] = nil
    placeable[key] = roleData
end

function PlaceableTCZone.getFilter(placeable)
    if PlaceableTCRepairZone.isZone(placeable) then
        return PlaceableTCRepairZone.getFilter(placeable)
    end
    return PlaceableTCParkingSlot.getFilter(placeable)
end

-- Bounds ---------------------------------------------------------------------

-- What holds the bounds and the footprint's nodes: a zone's data or a yard
-- machine bay's. nil for anything that isn't sized.
function PlaceableTCZone.getSizedData(object)
    if type(object) ~= "table" then
        return nil
    end
    return object[PlaceableTCZone.KEY] or object[PlaceableTCYardBay.KEY]
end

function PlaceableTCZone.getBounds(placeable)
    return PlaceableTCZone.getSizedData(placeable).bounds
end

function PlaceableTCZone.copyBounds(bounds)
    return { minX = bounds.minX, maxX = bounds.maxX, minZ = bounds.minZ, maxZ = bounds.maxZ }
end

-- Every machine.
function PlaceableTCZone.setBounds(placeable, bounds)
    local data = PlaceableTCZone.getSizedData(placeable)
    data.bounds = PlaceableTCZone.copyBounds(bounds)
    for _, key in ipairs({ PlaceableTCParkingSlot.KEY, PlaceableTCRepairZone.KEY }) do
        if placeable[key] ~= nil then
            placeable[key].bounds = data.bounds
        end
    end
    if data.startNode ~= nil and data.widthNode ~= nil and data.heightNode ~= nil then
        setTranslation(data.startNode, bounds.minX, 0, bounds.minZ)
        setTranslation(data.widthNode, bounds.maxX, 0, bounds.minZ)
        setTranslation(data.heightNode, bounds.minX, 0, bounds.maxZ)
    end
end

-- The rectangle now, as PlaceableTCParkingSlot.getArea's.
function PlaceableTCZone.getArea(placeable)
    return PlaceableTCParkingSlot.getAreaFromNodes(PlaceableTCZone.getSizedData(placeable))
end

-- The rectangle the zone would have with other bounds.
function PlaceableTCZone.getAreaFor(placeable, bounds)
    local area = PlaceableTCZone.getArea(placeable)
    if area == nil then
        return nil
    end
    local current = PlaceableTCZone.getBounds(placeable)
    local u, v = bounds.minX - current.minX, bounds.minZ - current.minZ
    return {
        x = area.x + area.uX * u + area.vX * v,
        z = area.z + area.uZ * u + area.vZ * v,
        uX = area.uX,
        uZ = area.uZ,
        vX = area.vX,
        vZ = area.vZ,
        width = bounds.maxX - bounds.minX,
        length = bounds.maxZ - bounds.minZ,
    }
end

-- World x, z from the root, along the zone's own axes: the bounds' terms.
function PlaceableTCZone.toLocal(placeable, x, z)
    local area = PlaceableTCZone.getArea(placeable)
    if area == nil then
        return nil
    end
    local bounds = PlaceableTCZone.getBounds(placeable)
    local dx, dz = x - area.x, z - area.z
    return bounds.minX + dx * area.uX + dz * area.uZ, bounds.minZ + dx * area.vX + dz * area.vZ
end

-- The bounds with one side moved to a place along its axis (toLocal's x or
-- z), kept between MIN_SIZE and MAX_SIZE from the side across.
function PlaceableTCZone.moveSide(bounds, sideName, position)
    local side = PlaceableTCZone.SIDES[sideName]
    local opposite = bounds[side.opposite]
    local size = math.min(math.max((position - opposite) * side.sign, PlaceableTCZone.MIN_SIZE),
        PlaceableTCZone.MAX_SIZE)
    local moved = PlaceableTCZone.copyBounds(bounds)
    moved[side.bound] = opposite + size * side.sign
    return moved
end

-- The side nearest a local x, z, no more than reach off it, and how far off
-- it is; nil with none near enough.
function PlaceableTCZone.getSideAt(bounds, x, z, reach)
    if x < bounds.minX - reach or x > bounds.maxX + reach or z < bounds.minZ - reach or z > bounds.maxZ + reach then
        return nil
    end
    local best, bestDistance = nil, reach
    for name, side in pairs(PlaceableTCZone.SIDES) do
        local distance = math.abs((side.axis == "x" and x or z) - bounds[side.bound])
        -- By name at a corner, where two are as near, so it doesn't flicker.
        if distance < bestDistance or (distance == bestDistance and best ~= nil and name < best) then
            best, bestDistance = name, distance
        end
    end
    return best, best ~= nil and bestDistance or nil
end

-- Whether bounds could be a zone's: numbers, the right way round, no smaller
-- or bigger than it can be (and a hair, for what the network rounds).
function PlaceableTCZone.isValidBounds(bounds)
    for _, name in ipairs(BOUND_KEYS) do
        local value = bounds[name]
        if type(value) ~= "number" or value ~= value or math.abs(value) > 10000 then
            return false
        end
    end
    for _, size in ipairs({ bounds.maxX - bounds.minX, bounds.maxZ - bounds.minZ }) do
        if size < PlaceableTCZone.MIN_SIZE - 0.01 or size > PlaceableTCZone.MAX_SIZE + 0.01 then
            return false
        end
    end
    return true
end

-- How far apart isAllOver looks, in metres.
PlaceableTCZone.LAND_STEP = 2

-- Whether isRight(x, z) all over an area, its edges included.
function PlaceableTCZone.isAllOver(area, isRight)
    local columns = math.ceil(area.width / PlaceableTCZone.LAND_STEP)
    local rows = math.ceil(area.length / PlaceableTCZone.LAND_STEP)
    for i = 0, columns do
        for j = 0, rows do
            local u, v = area.width * i / columns, area.length * j / rows
            if not isRight(area.x + area.uX * u + area.vX * v, area.z + area.uZ * u + area.vZ * v) then
                return false
            end
        end
    end
    return true
end

-- Whether all of an area is on land the farm owns.
function PlaceableTCZone.isOnOwnLand(area, farmId)
    return PlaceableTCZone.isAllOver(area, function(x, z)
        return g_currentMission.accessHandler:canFarmAccessLand(farmId, x, z, true)
    end)
end

-- Whether bounds reach past others anywhere.
function PlaceableTCZone.isBigger(bounds, than)
    return bounds.minX < than.minX or bounds.maxX > than.maxX or bounds.minZ < than.minZ or bounds.maxZ > than.maxZ
end

-- Stream and save --------------------------------------------------------------

function PlaceableTCZone.writeRole(streamId, role)
    for index, name in ipairs(PlaceableTCZone.ROLES) do
        if name == role then
            streamWriteUIntN(streamId, index, PlaceableTCZone.ROLE_BITS)
            return
        end
    end
    streamWriteUIntN(streamId, 0, PlaceableTCZone.ROLE_BITS)
end

-- nil for one we don't know.
function PlaceableTCZone.readRole(streamId)
    return PlaceableTCZone.ROLES[streamReadUIntN(streamId, PlaceableTCZone.ROLE_BITS)]
end

function PlaceableTCZone.writeBounds(streamId, bounds)
    for _, name in ipairs(BOUND_KEYS) do
        streamWriteFloat32(streamId, bounds[name])
    end
end

function PlaceableTCZone.readBounds(streamId)
    local bounds = {}
    for _, name in ipairs(BOUND_KEYS) do
        bounds[name] = streamReadFloat32(streamId)
    end
    return bounds
end

-- The filter's machines go as object ids, so a zone from the save has its
-- uniqueIds resolved first (TheContractor:resolveSavedVehicles runs once;
-- vehicles have all loaded before anyone can join).
function PlaceableTCZone:onWriteStream(streamId, connection)
    local tc = g_currentMission.TheContractor
    if tc ~= nil and tc.resolveSavedVehicles ~= nil then
        tc:resolveSavedVehicles()
    end
    PlaceableTCZone.writeRole(streamId, PlaceableTCZone.getRole(self))
    PlaceableTCZone.writeBounds(streamId, PlaceableTCZone.getBounds(self))
    PlaceableTCParkingSlot.writeFilter(streamId, PlaceableTCZone.getFilter(self))
end

function PlaceableTCZone:onReadStream(streamId, connection)
    local role = PlaceableTCZone.readRole(streamId) or PlaceableTCZone.DEFAULT_ROLE
    PlaceableTCZone.setBounds(self, PlaceableTCZone.readBounds(streamId))
    PlaceableTCZone.setUp(self, role, PlaceableTCParkingSlot.readFilter(streamId))
end

-- Vanilla's placeable save (placeables.xml; key is this placeable's entry
-- plus the specialization's name, and xmlFile vanilla's XMLFile object).
function PlaceableTCZone:saveToXMLFile(xmlFile, key, usedModNames)
    xmlFile:setString(key .. "#role", PlaceableTCZone.getRole(self))
    PlaceableTCZone.saveBounds(xmlFile, key, PlaceableTCZone.getBounds(self))
    local data = self[PlaceableTCParkingSlot.KEY] or self[PlaceableTCRepairZone.KEY]
    PlaceableTCParkingSlot.saveFilter(xmlFile, key, data.filter.categories,
        PlaceableTCParkingSlot.getFilterUniqueIds(data))
end

function PlaceableTCZone.saveBounds(xmlFile, key, bounds)
    for _, name in ipairs(BOUND_KEYS) do
        xmlFile:setFloat(key .. "#" .. name, bounds[name])
    end
end

-- The saved size, if there's one that could be.
function PlaceableTCZone.loadBounds(placeable, xmlFile, key)
    local bounds = {}
    for _, name in ipairs(BOUND_KEYS) do
        bounds[name] = xmlFile:getFloat(key .. "#" .. name)
    end
    if PlaceableTCZone.isValidBounds(bounds) then
        PlaceableTCZone.setBounds(placeable, bounds)
    end
end

-- Server, as the placeable finishes loading from the save.
function PlaceableTCZone:loadFromXMLFile(xmlFile, key)
    PlaceableTCZone.loadBounds(self, xmlFile, key)
    local role = xmlFile:getString(key .. "#role")
    if not PlaceableTCZone.isRole(role) then
        role = PlaceableTCZone.DEFAULT_ROLE
    end
    local categories, uniqueIds = PlaceableTCParkingSlot.loadFilter(xmlFile, key)
    PlaceableTCZone.setUp(self, role, PlaceableTCParkingSlot.newFilter(categories))
    if self[PlaceableTCParkingSlot.KEY] ~= nil and #uniqueIds > 0 then
        self[PlaceableTCParkingSlot.KEY].savedVehicleUniqueIds = uniqueIds
    end
end
