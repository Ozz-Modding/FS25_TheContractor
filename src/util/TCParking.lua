-- Parking (062): where equipment back from a job is put down. The player
-- marks out the spots by placing zones (PlaceableTCZone) with a parking
-- role, each a parking slot (PlaceableTCParkingSlot); a farm's equipment
-- only ever goes in that farm's slots. The return queue that decides when to park what is
-- TheContractorParking (src/business/Parking.lua) - this is the geometry.
--
-- findSpot works on a rectangle of any size. Each slot's rectangle
-- comes from its start/width/height nodes, and a parked vehicle faces from
-- the start edge towards the height node (the slot's arrow), except an
-- implement that hitches at its back (a front mower), which is turned round
-- so its hitch faces the arrow like every other implement's. Self-propelled
-- harvesters only go in harvester slots, other drivable machines only in
-- vehicle slots and everything else only in implement slots
-- (PlaceableTCParkingSlot.SLOT_TYPE), and a slot's filter (086) can narrow
-- that further (getSlotRank, getSlotsFor). The rectangle
-- is scanned in rows as deep as the vehicle, starting at the arrow end, and
-- each row is stepped along. A row or column with room for only one
-- vehicle uses the middle, so a single slot parks its vehicle centred, and
-- it only has to be the vehicle's listed size: mods list that with room to
-- spare already. CLEARANCE is for vehicles sharing a slot.
-- Since parked vehicles always face the slot's way, a candidate's footprint
-- is inside the rectangle by construction - only the overlap test can turn
-- one down.
--
-- The overlap test is a box the vehicle's own size standing just off the
-- ground, so a slot inside a shed works: the floor is below it and a roof
-- the vehicle fits under is above it, while posts and walls in the way
-- still block. It filters like vanilla's PlacementUtil.collisionTestCallback:
-- only hits that resolve to an object (a vehicle, a player, a placeable...)
-- block. Terrain doesn't, and neither do the slots themselves, which have no
-- collision and are skipped by name too. Hidden equipment is out of physics, so it never
-- blocks either.
--
-- Server only, apart from the construction-menu visibility at the bottom.

TCParking = {}

-- Gap (metres) left between vehicles sharing a slot.
TCParking.CLEARANCE = 0.5
-- A slot this much (metres) too small still fits: a turned one measures a
-- hair under.
TCParking.FIT_TOLERANCE = 0.001
-- Step along a row, in metres.
TCParking.ROW_STEP = 0.5
-- How far above the terrain a vehicle is put down (it drops the rest).
TCParking.PLACE_HEIGHT_OFFSET = 0.3
-- The overlap box is the vehicle's own size: its footprint, from
-- GROUND_GAP above the terrain (so a shed's floor slab doesn't count) up to
-- its height plus HEIGHT_CLEARANCE (so a roof it fits under doesn't
-- either). DEFAULT_HEIGHT is for a vehicle with no size.height.
TCParking.GROUND_GAP = 0.2
TCParking.HEIGHT_CLEARANCE = 0.2
TCParking.DEFAULT_HEIGHT = 4

-- FindPlaceTask.DEFAULT_COLLISION_MASK.
TCParking.COLLISION_MASK = CollisionFlag.VEHICLE + CollisionFlag.PLAYER + CollisionFlag.DYNAMIC_OBJECT +
    CollisionFlag.TREE + CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING

-- Shop placement minimums, as vanilla's VehicleLoadingData uses for a reset.
TCParking.SHOP_MIN_WIDTH = 4
TCParking.SHOP_MIN_LENGTH = 4
TCParking.SHOP_MIN_HEIGHT = 3
TCParking.SHOP_WIDTH_OFFSET = 1

-- Slots -------------------------------------------------------------------

-- 100: a repair zone. Nil-safe for the tests that load this without it.
function TCParking.isRepairZone(object)
    return PlaceableTCRepairZone ~= nil and PlaceableTCRepairZone.isZone(object)
end

-- The farm's placed parking slots, in placement order. slotType (a
-- PlaceableTCParkingSlot.SLOT_TYPE) keeps only that kind; nil gives all.
function TCParking.getSlots(farmId, slotType)
    local slots = {}
    local placeableSystem = g_currentMission.placeableSystem
    if placeableSystem == nil then
        return slots
    end
    for _, placeable in ipairs(placeableSystem.placeables) do
        if PlaceableTCParkingSlot.isSlot(placeable) and not placeable.isDeleted and
            not placeable.markedForDeletion and placeable:getOwnerFarmId() == farmId and
            (slotType == nil or PlaceableTCParkingSlot.getSlotType(placeable) == slotType) then
            table.insert(slots, placeable)
        end
    end
    return slots
end

-- Finding a spot ------------------------------------------------------------

local overlapHit = false

-- Anything solid but the ground is in the way, as for vanilla's
-- FindPlaceTask: a node with no object (a map's own fences and walls) too.
-- Only our slots and zones themselves, and triggers, aren't.
function TCParking:onOverlap(nodeId)
    if nodeId == 0 or nodeId == g_terrainNode or (getHasTrigger ~= nil and getHasTrigger(nodeId)) then
        return true
    end
    local mission = g_currentMission
    local object = mission.nodeToObject[nodeId] or mission.players[nodeId] or mission:getNodeObject(nodeId)
    if object ~= nil and (PlaceableTCParkingSlot.isSlot(object) or TCParking.isRepairZone(object)) then
        return true
    end
    overlapHit = true
    return false
end

-- Whether a width x length x height box standing on the ground, centred on
-- x, z and facing rotY, is clear of vehicles, players, objects and the
-- map's own buildings, walls and fences. ignorePlayers leaves people on foot
-- out of it. floorY: the height it stands at, if not the ground's.
local function isClear(x, z, rotY, width, length, height, ignorePlayers, floorY)
    local terrainY = floorY or getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    local halfHeight = (height + TCParking.HEIGHT_CLEARANCE - TCParking.GROUND_GAP) * 0.5
    local mask = TCParking.COLLISION_MASK - (ignorePlayers and CollisionFlag.PLAYER or 0)
    overlapHit = false
    overlapBox(x, terrainY + TCParking.GROUND_GAP + halfHeight, z, 0, rotY, 0, width * 0.5, halfHeight, length * 0.5,
        "onOverlap", TCParking, mask, true, true, true, true)
    return not overlapHit
end

-- 100: the same test for a place in a repair zone, before a customer's machine
-- is spawned in it. 272: floorY, as isClear's (paving at the shop).
function TCParking.isAreaClear(x, z, rotY, width, length, height, floorY)
    return isClear(x, z, rotY, width, length, height or TCParking.DEFAULT_HEIGHT, false, floorY)
end

-- Positions along a span for something `size` long, and the room each takes:
-- the middle and its own size if there's room for only one, else with
-- CLEARANCE too, end to end (isPacked) or every ROW_STEP.
local function getPositions(span, size, isPacked)
    if size > span + TCParking.FIT_TOLERANCE then
        return {}, size
    end
    local room = size + TCParking.CLEARANCE
    if span + TCParking.FIT_TOLERANCE < room * 2 then
        return { span * 0.5 }, size
    end
    local positions = {}
    local position = room * 0.5
    while position <= span - room * 0.5 + TCParking.FIT_TOLERANCE do
        table.insert(positions, position)
        position = position + (isPacked and room or TCParking.ROW_STEP)
    end
    return positions, room
end

-- A vehicle's footprint size and its height. Weights it carries (TCBallast)
-- are parked on it, so they're in it.
local function getFootprint(vehicle)
    return TCBallast.getFootprint(vehicle, 3, 5, TCParking.DEFAULT_HEIGHT)
end

-- 258: whether a vehicle fits in an empty rectangle, as findSpot judges it.
function TCParking.fitsInArea(vehicle, area)
    local width, length = getFootprint(vehicle)
    return width <= area.width + TCParking.FIT_TOLERANCE and length <= area.length + TCParking.FIT_TOLERANCE
end

local function shuffle(list)
    for i = #list, 2, -1 do
        local j = math.random(i)
        list[i], list[j] = list[j], list[i]
    end
end

-- The first free spot in one rectangle (PlaceableTCParkingSlot.getArea's
-- shape), as the footprint's centre and the facing. isRandom tries the
-- candidates in random order instead.
local function findSpotInArea(area, width, length, height, isRandom, ignorePlayers)
    local rotY = MathUtil.getYRotationFromDirection(area.vX, area.vZ)
    local rows, rowRoom = getPositions(area.length, length, true)
    local columns, columnRoom = getPositions(area.width, width, false)
    -- Front (arrow) row first.
    local candidates = {}
    for i = #rows, 1, -1 do
        for _, u in ipairs(columns) do
            table.insert(candidates, { u = u, v = rows[i] })
        end
    end
    if isRandom then
        shuffle(candidates)
    end

    for _, candidate in ipairs(candidates) do
        local x = area.x + area.uX * candidate.u + area.vX * candidate.v
        local z = area.z + area.uZ * candidate.u + area.vZ * candidate.v
        if isClear(x, z, rotY, columnRoom, rowRoom, height, ignorePlayers) then
            return x, z, rotY
        end
    end
    return nil
end

-- Filters (086) ---------------------------------------------------------------
-- A slot's filter only ever narrows what it takes, and a vehicle tries the
-- slots meant most for it first: those naming it, then those taking its
-- store category, then unfiltered ones. A vehicle whose own slots are full
-- falls back to an unfiltered slot rather than waiting.

TCParking.RANK = {
    VEHICLE = 1,
    CATEGORY = 2,
    ANY = 3,
}

-- How well a slot's filter suits the vehicle (a TCParking.RANK), or nil if
-- the filter shuts it out. Type isn't checked here; getSlots does that.
function TCParking.getSlotRank(slot, vehicle)
    local filter = PlaceableTCParkingSlot.getFilter(slot)
    if not PlaceableTCParkingSlot.isFilterActive(filter) then
        return TCParking.RANK.ANY
    end
    local vehicleId = NetworkUtil.getObjectId(vehicle)
    if vehicleId ~= nil and filter.vehicleSet[vehicleId] then
        return TCParking.RANK.VEHICLE
    end
    local category = TCEquipmentClass.getCategory(vehicle)
    if category ~= nil and filter.categorySet[category] then
        return TCParking.RANK.CATEGORY
    end
    return nil
end

-- The farm's slots of the vehicle's kind that will take it, best rank
-- first, placement order within a rank (shuffled within it if isRandom).
function TCParking.getSlotsFor(vehicle, farmId, isRandom)
    local byRank = { {}, {}, {} }
    for _, slot in ipairs(TCParking.getSlots(farmId, PlaceableTCParkingSlot.getSlotTypeFor(vehicle))) do
        local rank = TCParking.getSlotRank(slot, vehicle)
        if rank ~= nil then
            table.insert(byRank[rank], slot)
        end
    end
    local slots = {}
    for _, rankSlots in ipairs(byRank) do
        if isRandom then
            shuffle(rankSlots)
        end
        for _, slot in ipairs(rankSlots) do
            table.insert(slots, slot)
        end
    end
    return slots
end

-- Server, once vehicles exist: slots loaded from the save get their
-- filters' machines back (TheContractor:resolveSavedVehicles).
function TCParking.resolveSavedVehicles()
    local placeableSystem = g_currentMission.placeableSystem
    if placeableSystem == nil then
        return
    end
    for _, placeable in ipairs(placeableSystem.placeables) do
        if PlaceableTCParkingSlot.isSlot(placeable) then
            PlaceableTCParkingSlot.resolveSavedVehicles(placeable)
        end
    end
end

-- Every machine (TCVehicleReplace): a machine reloaded as a new object
-- stays in the slot filters that name it.
function TCParking.remapVehicle(oldId, newId)
    local placeableSystem = g_currentMission.placeableSystem
    if placeableSystem == nil then
        return
    end
    for _, placeable in ipairs(placeableSystem.placeables) do
        local data = PlaceableTCParkingSlot.isSlot(placeable) and placeable[PlaceableTCParkingSlot.KEY] or nil
        if data ~= nil and data.filter ~= nil and data.filter.vehicleSet[oldId] then
            local vehicleIds = table.clone(data.filter.vehicleIds)
            TCVehicleIds.replaceInList(vehicleIds, oldId, newId)
            data.filter = PlaceableTCParkingSlot.newFilter(data.filter.categories, vehicleIds)
        end
    end
end

-- Whether an implement hitches on at its back, as a front mower or a header
-- does: every hitch it has is behind its origin. Parked facing the slot's
-- way its hitch would face the start edge, away from every other
-- implement's, so findSpot turns it round to be driven up to like the rest.
function TCParking.hitchesAtBack(vehicle)
    if vehicle.spec_drivable ~= nil or vehicle.rootNode == nil or vehicle.getInputAttacherJoints == nil then
        return false
    end
    local joints = vehicle:getInputAttacherJoints()
    if joints == nil or #joints == 0 then
        return false
    end
    for _, joint in ipairs(joints) do
        if joint.node == nil then
            return false
        end
        local _, _, z = localToLocal(joint.node, vehicle.rootNode, 0, 0, 0)
        if z >= 0 then
            return false
        end
    end
    return true
end

-- A free spot for the vehicle in one of farmId's slots of its kind (vehicle,
-- implement or harvester) whose filter takes it (getSlotsFor): x, y, z, rotY
-- for setAbsolutePosition, or nil. isRandom (the tcDebug park command) picks
-- a random free spot rather than the first, still in rank order. Every
-- implement's hitch faces the slot's arrow, so one that hitches at its back
-- (hitchesAtBack) is parked facing the start edge. onlySlot looks in that
-- one slot, which the caller's checked takes the vehicle. ignorePlayers is
-- for asking whether someone on foot is all that's in the way.
function TCParking.findSpot(vehicle, farmId, isRandom, onlySlot, ignorePlayers)
    local width, length, widthOffset, lengthOffset, height = getFootprint(vehicle)
    local isReversed = TCParking.hitchesAtBack(vehicle)
    local slots = onlySlot ~= nil and { onlySlot } or TCParking.getSlotsFor(vehicle, farmId, isRandom)
    for _, slot in ipairs(slots) do
        local area = PlaceableTCParkingSlot.getArea(slot)
        if area ~= nil then
            local x, z, rotY = findSpotInArea(area, width, length, height, isRandom, ignorePlayers)
            if x ~= nil then
                -- The footprint's centre sits widthOffset to the vehicle's
                -- right and lengthOffset ahead of its origin (as in
                -- PlacementUtil.getPlace). Turned round, its right and ahead
                -- are the slot's left and back.
                local sign = 1
                if isReversed then
                    sign = -1
                    rotY = rotY + math.pi
                end
                local originX = x - sign * (area.uX * widthOffset + area.vX * lengthOffset)
                local originZ = z - sign * (area.uZ * widthOffset + area.vZ * lengthOffset)
                local y = getTerrainHeightAtWorldPos(g_terrainNode, originX, 0, originZ) + TCParking.PLACE_HEIGHT_OFFSET
                return originX, y, originZ, rotY
            end
        end
    end
    return nil
end

-- 159: whether the vehicle already stands in one of farmId's slots that
-- would take it (getSlotsFor), so park all leaves it be.
function TCParking.isParked(vehicle, farmId)
    if vehicle.rootNode == nil then
        return false
    end
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    for _, slot in ipairs(TCParking.getSlotsFor(vehicle, farmId)) do
        local area = PlaceableTCParkingSlot.getArea(slot)
        if area ~= nil and PlaceableTCParkingSlot.isInArea(area, x, z) then
            return true
        end
    end
    return false
end

-- Whether Park now on a slot should bring the vehicle to it: the slot takes
-- it, and it isn't standing there already, nor in another slot that's meant
-- for it as much (a TCParking.RANK). Gives the slot's rank, or nil.
function TCParking.getMoveRank(vehicle, slot, farmId)
    if PlaceableTCParkingSlot.getSlotType(slot) ~= PlaceableTCParkingSlot.getSlotTypeFor(vehicle) then
        return nil
    end
    local rank = TCParking.getSlotRank(slot, vehicle)
    if rank == nil or vehicle.rootNode == nil then
        return rank
    end
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    for _, other in ipairs(TCParking.getSlotsFor(vehicle, farmId)) do
        local area = PlaceableTCParkingSlot.getArea(other)
        if area ~= nil and PlaceableTCParkingSlot.isInArea(area, x, z) and
            (other == slot or TCParking.getSlotRank(other, vehicle) <= rank) then
            return nil
        end
    end
    return rank
end

-- A spot at the shop, from the same reset places vanilla's vehicle reset
-- uses, marked used so the next one doesn't land on it. x, y, z, rotY, or
-- nil if the shop's full.
function TCParking.findShopSpot(vehicle)
    local size = vehicle.size or {}
    local placeSize = {
        width = math.max(size.width or 3, TCParking.SHOP_MIN_WIDTH) + TCParking.SHOP_WIDTH_OFFSET,
        length = math.max(size.length or 5, TCParking.SHOP_MIN_LENGTH),
        height = math.max(size.height or 3, TCParking.SHOP_MIN_HEIGHT),
        widthOffset = size.widthOffset or 0,
        lengthOffset = size.lengthOffset or 0,
    }
    local usage = g_currentMission.usedLoadPlaces
    local x, y, z, place, usedWidth = PlacementUtil.getPlace(g_currentMission:getResetPlaces(), placeSize, usage,
        true, true, false, true)
    if x == nil then
        return nil
    end
    PlacementUtil.markPlaceUsed(usage, place, usedWidth)
    return x, y, z, MathUtil.getYRotationFromDirection(place.dirPerpX, place.dirPerpZ)
end

-- Puts a hidden vehicle down and reveals it on every machine. Its position
-- replicates to clients by itself.
function TCParking.placeVehicle(vehicle, x, y, z, rotY)
    -- Its weights go with it (setAbsolutePosition moves only the vehicle),
    -- and back into physics as it's revealed.
    local weights = TCBallast.captureOffsets(vehicle)
    vehicle:removeFromPhysics()
    vehicle:setAbsolutePosition(x, y, z, 0, rotY, 0)
    TCBallast.restoreOffsets(vehicle, weights)
    TCEquipmentVisibility.setVisibleEverywhere({ NetworkUtil.getObjectId(vehicle) }, true)
end

-- Zones (the dev panel's Parking page) ----------------------------------------
-- Every parking slot and repair zone a farm has placed, and where each is in
-- the minimap's coordinates (0, 0 the map's corner, as gsTeleport takes
-- them). A zone that can't be picked in the construction menu to sell (a
-- building or another placeable's collision over it) is sold from there
-- instead (tcDebug removeZone).

-- A parking slot or a repair zone.
function TCParking.isZone(object)
    return PlaceableTCParkingSlot.isSlot(object) or TCParking.isRepairZone(object)
end

-- The farm's slots and zones, in placement order.
function TCParking.getZones(farmId)
    local zones = {}
    local placeableSystem = g_currentMission.placeableSystem
    if placeableSystem == nil then
        return zones
    end
    for _, placeable in ipairs(placeableSystem.placeables) do
        if TCParking.isZone(placeable) and not placeable.isDeleted and not placeable.markedForDeletion and
            placeable:getOwnerFarmId() == farmId then
            table.insert(zones, placeable)
        end
    end
    return zones
end

-- What it is, plain English (a testing tool's text, not l10n).
function TCParking.getZoneKind(placeable)
    if TCParking.isRepairZone(placeable) then
        if PlaceableTCRepairZone.getZoneType(placeable) == PlaceableTCRepairZone.ZONE_TYPE.HARVESTER then
            return "Harvester repair zone"
        end
        return "Repair zone"
    end
    local slotType = PlaceableTCParkingSlot.getSlotType(placeable)
    return string.upper(string.sub(slotType, 1, 1)) .. string.sub(slotType, 2) .. " slot"
end

-- The middle of its rectangle, or its root node without one: world x, z.
function TCParking.getZoneCentre(placeable)
    local area
    if TCParking.isRepairZone(placeable) then
        area = PlaceableTCRepairZone.getArea(placeable)
    else
        area = PlaceableTCParkingSlot.getArea(placeable)
    end
    if area ~= nil then
        return area.x + (area.uX * area.width + area.vX * area.length) * 0.5,
            area.z + (area.uZ * area.width + area.vZ * area.length) * 0.5
    end
    if placeable.rootNode ~= nil then
        local x, _, z = getWorldTranslation(placeable.rootNode)
        return x, z
    end
    return nil
end

-- World x, z in the minimap's coordinates.
function TCParking.toMapCoordinates(x, z)
    local half = (g_currentMission.terrainSize or 0) * 0.5
    return x + half, z + half
end

-- The farm's zones as rows, by id: { placeable, id, kind, name, x, z (world),
-- mapX, mapZ, distance }, and the index of the one nearest px, pz (distance
-- and the index are nil without a position).
function TCParking.getZoneRows(farmId, px, pz)
    local rows = {}
    for _, placeable in ipairs(TCParking.getZones(farmId)) do
        local x, z = TCParking.getZoneCentre(placeable)
        if x ~= nil then
            local mapX, mapZ = TCParking.toMapCoordinates(x, z)
            table.insert(rows, {
                placeable = placeable,
                id = NetworkUtil.getObjectId(placeable),
                kind = TCParking.getZoneKind(placeable),
                name = placeable:getName(),
                x = x,
                z = z,
                mapX = mapX,
                mapZ = mapZ,
                distance = px ~= nil and pz ~= nil and MathUtil.vector2Length(x - px, z - pz) or nil,
            })
        end
    end
    table.sort(rows, function(a, b)
        return (a.id or 0) < (b.id or 0)
    end)
    local nearestIndex
    for index, row in ipairs(rows) do
        if row.distance ~= nil and (nearestIndex == nil or row.distance < rows[nearestIndex].distance) then
            nearestIndex = index
        end
    end
    return rows, nearestIndex
end

-- Server: sells a zone as the construction menu would (SellPlaceableEvent),
-- at its sell price, to its owner. Returns the price.
function TCParking.removeZone(placeable)
    local farmId = placeable:getOwnerFarmId()
    local sellPrice = placeable.getSellPrice ~= nil and placeable:getSellPrice() or 0
    if placeable.onSell ~= nil then
        placeable:onSell()
    end
    if sellPrice > 0 then
        g_currentMission:addMoney(sellPrice, farmId, MoneyType.SHOP_PROPERTY_SELL, true, true)
    end
    placeable:delete()
    return sellPrice
end

-- Construction menu ---------------------------------------------------------
-- Slots show while the construction menu is open, and outside it too while
-- the player's showParkingSlots setting (086) is on, toggled from the
-- settings page or TC_TOGGLE_PARKING_SLOTS (right ctrl + P). On each
-- machine by itself - never networked. Standing spots (065) show with the
-- slots too (since 120, when they got a prompt of their own and needed
-- finding). TCZoneOutlines draws them all, placed or being placed.

-- Whether the construction menu is open.
TCParking.isConstructionScreenOpen = false

-- The local showParkingSlots setting (false before the settings exist).
function TCParking.getShowSlotsSetting()
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    return tc ~= nil and tc.Settings ~= nil and tc.Settings:get("showParkingSlots") == true
end

-- Whether parking slots should show on this machine now.
function TCParking.areSlotsShown()
    return TCParking.isConstructionScreenOpen or TCParking.getShowSlotsSetting()
end

-- The specialization of a placeable whose markings show with the slots: a
-- parking slot, standing spot (065), yard centre (146), yard machine bay
-- (183) or repair zone (100). nil for anything else.
function TCParking.getMarkerClass(object)
    if object == nil then
        return nil
    elseif PlaceableTCParkingSlot.isSlot(object) then
        return PlaceableTCParkingSlot
    elseif PlaceableTCStandingSpot.isSpot(object) then
        return PlaceableTCStandingSpot
    elseif PlaceableTCYardCentre.isMarker(object) then
        return PlaceableTCYardCentre
    elseif PlaceableTCYardBay.isBay(object) then
        return PlaceableTCYardBay
    elseif TCParking.isRepairZone(object) then
        return PlaceableTCRepairZone
    end
    return nil
end

function TCParking.updateVisuals()
    TCZoneOutlines.refresh()
end

local function onConstructionScreenOpen()
    TCParking.isConstructionScreenOpen = true
    TCParking.updateVisuals()
end

local function onConstructionScreenClose()
    TCParking.isConstructionScreenOpen = false
    TCParking.updateVisuals()
end

-- Hooking ConstructionScreen.onOpen/onClose on the class does nothing: when
-- the screen's xml loads (at game start, before any mod), GuiElement:
-- addCallback copies the target's functions into the screen element's
-- onOpenCallback/onCloseCallback. Opening always goes through the element
-- (Gui:changeScreen calls screenElement:onOpen), so its copy is wrapped.
-- Closing usually doesn't: the screen closes itself with
-- self:changeScreen(nil), and Gui:changeScreen then calls onClose on the
-- controller (sourceScreen) directly, never raising the element's
-- onCloseCallback. So the controller instance, g_constructionScreen, gets
-- its own onClose wrapper too; the element's onCloseCallback is still
-- wrapped for a close with no source screen. The GUI outlives a savegame,
-- so the originals are kept and each load wraps them afresh rather than
-- stacking on the last load's wrapper.
function TCParking.installConstructionScreenHook()
    TCParking.isConstructionScreenOpen = false
    local element = g_gui ~= nil and g_gui.screens[ConstructionScreen] or nil
    if element == nil then
        TCLog.warning("[TheContractor] Construction screen not found; parking slots won't show in it.")
        return
    end
    if element.tcOriginalOnOpenCallback == nil then
        element.tcOriginalOnOpenCallback = element.onOpenCallback or false
        element.tcOriginalOnCloseCallback = element.onCloseCallback or false
    end
    element.onOpenCallback = Utils.appendedFunction(element.tcOriginalOnOpenCallback or nil, onConstructionScreenOpen)
    element.onCloseCallback = Utils.appendedFunction(element.tcOriginalOnCloseCallback or nil, onConstructionScreenClose)

    local screen = g_constructionScreen
    if screen ~= nil then
        if screen.tcOriginalOnClose == nil then
            screen.tcOriginalOnClose = rawget(screen, "onClose") or false
        end
        screen.onClose = Utils.appendedFunction(screen.tcOriginalOnClose or ConstructionScreen.onClose,
            onConstructionScreenClose)
    end
end

-- The slot, standing spot (065), repair zone (100) or yard centre marker
-- (146) (any farm's) whose
-- rectangle holds x, z, or nil.
function TCParking.getSlotAt(x, z)
    local placeableSystem = g_currentMission ~= nil and g_currentMission.placeableSystem or nil
    if placeableSystem == nil then
        return nil
    end
    for _, placeable in ipairs(placeableSystem.placeables) do
        if not placeable.isDeleted and not placeable.markedForDeletion then
            local class = TCParking.getMarkerClass(placeable)
            local area = class ~= nil and class.getArea(placeable) or nil
            if area ~= nil and PlaceableTCParkingSlot.isInArea(area, x, z) then
                return placeable
            end
        end
    end
    return nil
end

-- How far above the ground, or above where the zone was placed, a hit can
-- be and still be on a floor the zone's on.
TCParking.FLOOR_REACH = 0.6

-- Selecting a slot or standing spot (to sell it) with the construction
-- cursor, which picks placeables by raycasting for their collision. A zone
-- has none, and a standing spot's is only a thin slab that a slope's ground
-- covers. So in selection mode a hit on the ground inside one, or (258) on
-- the floor of a building over it, counts as it. The building's still picked
-- by its walls and roof.
function TCParking.getHitPlaceable(cursor, superFunc)
    local placeable = superFunc(cursor)
    local x, y, z = cursor.currentHitX, cursor.currentHitY, cursor.currentHitZ
    if not cursor.selectionMode or cursor.currentHitId == nil or x == nil or
        TCParking.getMarkerClass(placeable) ~= nil then
        return placeable
    end
    local zone = TCParking.getSlotAt(x, z)
    if zone == nil or (cursor.currentHitId ~= g_terrainNode and not TCParking.isOnZoneFloor(zone, x, y, z)) then
        return placeable
    end
    return zone
end

-- Whether a hit at a height is on the ground or floor the zone's on.
function TCParking.isOnZoneFloor(zone, x, y, z)
    local floorY = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    if zone.rootNode ~= nil then
        local _, rootY, _ = getWorldTranslation(zone.rootNode)
        floorY = math.max(floorY, rootY)
    end
    return y <= floorY + TCParking.FLOOR_REACH
end

GuiTopDownCursor.getHitPlaceable = Utils.overwrittenFunction(GuiTopDownCursor.getHitPlaceable,
    TCParking.getHitPlaceable)

-- Show/hide toggle (086) ----------------------------------------------------
-- TC_TOGGLE_PARKING_SLOTS (modDesc <actions>, right ctrl + P by default)
-- flips this machine's showParkingSlots setting, registered with the
-- player's global action events as FS25_MoistureSystem's menu key is.

function TCParking.onToggleSlotsAction()
    local tc = g_currentMission.TheContractor
    if tc == nil or tc.Settings == nil then
        return
    end
    local isShown = not TCParking.getShowSlotsSetting()
    tc.Settings:setLocal("showParkingSlots", isShown)
    TCSettingsMenu.refreshControls()
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_INFO,
        g_i18n:getText(isShown and "tc_parking_slotsShown" or "tc_parking_slotsHidden"))
end

function TCParking.registerToggleAction(inputComponent, superFunc, ...)
    superFunc(inputComponent, ...)
    if InputAction.TC_TOGGLE_PARKING_SLOTS == nil then
        return
    end
    local _, eventId = g_inputBinding:registerActionEvent(InputAction.TC_TOGGLE_PARKING_SLOTS, TCParking,
        TCParking.onToggleSlotsAction, false, true, false, true)
    if eventId ~= nil then
        g_inputBinding:setActionEventTextVisibility(eventId, false)
    end
end

-- Installed once: the class outlives a savegame, and the wrapper looks
-- TCParking up by name when it runs.
if PlayerInputComponent ~= nil and not PlayerInputComponent.tcToggleSlotsHookInstalled then
    PlayerInputComponent.registerGlobalPlayerActionEvents = Utils.overwrittenFunction(
        PlayerInputComponent.registerGlobalPlayerActionEvents, function(inputComponent, superFunc, ...)
            TCParking.registerToggleAction(inputComponent, superFunc, ...)
        end)
    PlayerInputComponent.tcToggleSlotsHookInstalled = true
end
