-- Parking slot filters (086): a slot narrowed to some store categories or
-- machines. A vehicle tries the slots naming it first, then those taking
-- its category, then unfiltered ones, and never one whose filter shuts it
-- out. The filter saves by uniqueId, streams by object id, and the server
-- drops anything that doesn't belong. (TCZoneEvent is test_zones'.)

local CATEGORIES = {
    TRACTORSS = "Small Tractors",
    TRACTORSL = "Large Tractors",
    TRAILERS = "Trailers",
}

local world

local function setup()
    world = stubs.install()

    getWorldTranslation = function(node) return node.x, 0, node.z end
    getTerrainHeightAtWorldPos = function() return 0 end
    overlapBox = function() end
    g_terrainNode = {}
    MathUtil = {
        vector2Length = function(x, z) return math.sqrt(x * x + z * z) end,
        getYRotationFromDirection = function(dx, dz) return math.atan2(dx, dz) end,
    }
    CollisionFlag = { VEHICLE = 1, PLAYER = 2, DYNAMIC_OBJECT = 4, TREE = 8, STATIC_OBJECT = 16, BUILDING = 32 }
    GuiTopDownCursor = { getHitPlaceable = function() return nil end }
    VehiclePropertyState = { OWNED = 1, LEASED = 2, MISSION = 3 }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end

    -- configFileName is the category itself, so getItemByXMLFilename can
    -- hand back a store item for it.
    g_storeManager = {
        getItemByXMLFilename = function(_, filename)
            return { categoryName = filename }
        end,
        getCategoryByName = function(_, name)
            local title = CATEGORIES[name]
            return title ~= nil and { name = name, title = title } or nil
        end,
    }

    dofile("src/placeables/PlaceableTCParkingSlot.lua")
    dofile("src/placeables/PlaceableTCRepairZone.lua")
    dofile("src/placeables/PlaceableTCZone.lua")
    dofile("src/util/TCEquipmentClass.lua")
    dofile("src/util/TCBallast.lua")
    dofile("src/util/TCVehicleIds.lua")
    dofile("src/util/TCParking.lua")
    dofile("src/util/TCParkingSlotFilter.lua")
    g_currentMission.placeableSystem = { placeables = {} }
end

-- A slot with its start corner at x, 0: 4 m x 9 m, room for one tractor.
local function addSlot(farmId, x, slotType)
    local slot = { farmId = farmId }
    slot[PlaceableTCParkingSlot.KEY] = {
        startNode = { x = x, z = 0 },
        widthNode = { x = x + 4, z = 0 },
        heightNode = { x = x, z = 9 },
        slotType = slotType or PlaceableTCParkingSlot.SLOT_TYPE.VEHICLE,
        filter = PlaceableTCParkingSlot.newFilter(),
    }
    function slot:getOwnerFarmId() return self.farmId end
    world:register(slot)
    table.insert(g_currentMission.placeableSystem.placeables, slot)
    return slot
end

-- A farm machine of a store category; drivable unless it's a trailer.
local function addMachine(category, farmId, uniqueId)
    local vehicle = {
        name = category,
        farmId = farmId or 1,
        configFileName = category,
        size = { width = 2.5, length = 5 },
        spec_wearable = {},
        propertyState = VehiclePropertyState.OWNED,
        uniqueId = uniqueId,
    }
    if category ~= "TRAILERS" then
        vehicle.spec_drivable = {}
    end
    function vehicle:getOwnerFarmId() return self.farmId end
    function vehicle:getFullName() return self.name end
    function vehicle:getUniqueId() return self.uniqueId end
    world:register(vehicle)
    table.insert(g_currentMission.vehicleSystem.vehicles, vehicle)
    return vehicle
end

local function setFilter(slot, categories, vehicles)
    local vehicleIds = {}
    for _, vehicle in ipairs(vehicles or {}) do
        table.insert(vehicleIds, vehicle.id)
    end
    slot[PlaceableTCParkingSlot.KEY].filter = PlaceableTCParkingSlot.newFilter(categories, vehicleIds)
end

-- The x of the slot findSpot parks the vehicle in (each slot is 4 m wide
-- from its start x), or nil.
local function parkedSlotX(vehicle)
    local x = TCParking.findSpot(vehicle, 1)
    return x ~= nil and x - 2 or nil
end

-- Fills a slot, so the overlap test turns everything in it down.
local function fill(slotX)
    local previous = overlapBox
    overlapBox = function(x, y, z, rx, ry, rz, ex, ey, ez, callback, target)
        if x >= slotX and x <= slotX + 4 then
            target[callback](target, {})
        elseif previous ~= nil then
            previous(x, y, z, rx, ry, rz, ex, ey, ez, callback, target)
        end
    end
    g_currentMission.nodeToObject = {}
    g_currentMission.players = {}
    function g_currentMission:getNodeObject() return {} end
end

test("a vehicle tries slots naming it, then its category, then unfiltered", function()
    setup()
    local tractor = addMachine("TRACTORSS")
    -- Placed in the opposite order to their rank.
    addSlot(1, 0)
    local categorySlot = addSlot(1, 10)
    local namedSlot = addSlot(1, 20)
    setFilter(categorySlot, { "TRACTORSS" })
    setFilter(namedSlot, {}, { tractor })

    assertEquals(20, parkedSlotX(tractor), "the slot naming it")
    fill(20)
    assertEquals(10, parkedSlotX(tractor), "then the slot for its category")
    fill(10)
    assertEquals(0, parkedSlotX(tractor), "then the unfiltered slot")
end)

test("a filter shuts out everything else, with no fallback into it", function()
    setup()
    local big = addMachine("TRACTORSL")
    local slot = addSlot(1, 0)
    setFilter(slot, { "TRACTORSS" })
    assertTrue(TCParking.findSpot(big, 1) == nil, "large tractor kept out of a small tractor slot")

    addSlot(1, 10)
    assertEquals(10, parkedSlotX(big), "it takes the unfiltered slot instead")
end)

test("a slot named for one machine turns away another of the same category", function()
    setup()
    local mine = addMachine("TRACTORSS")
    local other = addMachine("TRACTORSS")
    local slot = addSlot(1, 0)
    setFilter(slot, {}, { mine })
    assertEquals(0, parkedSlotX(mine))
    assertTrue(TCParking.findSpot(other, 1) == nil, "only the named machine")
end)

test("a filter of only sold machines takes anything again", function()
    setup()
    local sold = addMachine("TRACTORSL")
    local tractor = addMachine("TRACTORSS")
    local slot = addSlot(1, 0)
    setFilter(slot, {}, { sold })
    assertTrue(TCParking.findSpot(tractor, 1) == nil, "kept for the large tractor")

    world.objects[sold.id] = nil
    assertEquals(0, parkedSlotX(tractor), "free for anything once it's gone")
end)

test("choices are the farm's machines and categories of the slot's type", function()
    setup()
    addMachine("TRACTORSS")
    addMachine("TRACTORSL")
    addMachine("TRACTORSL", 2)
    addMachine("TRAILERS")
    addMachine("TRACTORSS").isPallet = true
    addMachine("TRACTORSS").propertyState = VehiclePropertyState.MISSION

    assertEquals(2, #TCParkingSlotFilter.getEligibleVehicles("vehicle", 1))
    local names = TCParkingSlotFilter.getCategoryChoices("vehicle", 1, PlaceableTCParkingSlot.newFilter({ "TRAILERS" }))
    -- Sorted by title; a category already in the filter stays on offer.
    assertEquals("TRACTORSL,TRACTORSS,TRAILERS", table.concat(names, ","))
end)

test("the server drops what doesn't belong in a requested filter", function()
    setup()
    local tractor = addMachine("TRACTORSS")
    local otherFarms = addMachine("TRACTORSS", 2)
    local trailer = addMachine("TRAILERS")
    local filter = TCParkingSlotFilter.sanitise("vehicle", 1, PlaceableTCParkingSlot.newFilter(
        { "TRACTORSS", "NOSUCHCATEGORY" }, { tractor.id, otherFarms.id, trailer.id, 999 }))
    assertEquals("TRACTORSS", table.concat(filter.categories, ","))
    assertEquals(tostring(tractor.id), table.concat(filter.vehicleIds, ","))
end)

test("a filter streams by object id", function()
    setup()
    local stream = world:newStream()
    PlaceableTCParkingSlot.writeFilter(stream, PlaceableTCParkingSlot.newFilter({ "TRAILERS", "TRACTORSS" }, { 7, 3 }))
    local filter = PlaceableTCParkingSlot.readFilter(stream)
    assertEquals("TRACTORSS,TRAILERS", table.concat(filter.categories, ","))
    assertEquals("3,7", table.concat(filter.vehicleIds, ","))
end)

-- Park now's pick: what the slot takes, unless it's in one meant for it as
-- much already.
test("a machine is moved to a slot only when that's meant more for it than where it is", function()
    setup()
    local slot = addSlot(1, 0)
    local other = addSlot(1, 10)
    local tractor = addMachine("TRACTORSS")
    local trailer = addMachine("TRAILERS")
    tractor.rootNode = { x = 50, z = 50 }
    assertEquals(TCParking.getMoveRank(tractor, slot, 1), TCParking.RANK.ANY)
    assertEquals(TCParking.getMoveRank(trailer, slot, 1), nil, "wrong kind of slot")

    tractor.rootNode = { x = 12, z = 4 }
    assertEquals(TCParking.getMoveRank(tractor, slot, 1), nil, "as good where it is")
    setFilter(slot, {}, { tractor })
    assertEquals(TCParking.getMoveRank(tractor, slot, 1), TCParking.RANK.VEHICLE)
    setFilter(other, {}, { tractor })
    assertEquals(TCParking.getMoveRank(tractor, slot, 1), nil, "named there too")

    tractor.rootNode = { x = 2, z = 4 }
    assertEquals(TCParking.getMoveRank(tractor, slot, 1), nil, "already here")
    setFilter(slot, { "TRACTORSL" })
    tractor.rootNode = { x = 50, z = 50 }
    assertEquals(TCParking.getMoveRank(tractor, slot, 1), nil, "filtered out")
end)

test("a spot in one slot is never found in another", function()
    setup()
    local first, second = addSlot(1, 0), addSlot(1, 10)
    local tractor = addMachine("TRACTORSS")
    assertNear(TCParking.findSpot(tractor, 1, false, second), 12, 0.0001)
    fill(10)
    assertEquals(TCParking.findSpot(tractor, 1, false, second), nil)
    assertNear(TCParking.findSpot(tractor, 1, false, first), 2, 0.0001)
end)

test("someone on foot blocks a spot unless they're left out of it", function()
    setup()
    local slot = addSlot(1, 0)
    local tractor = addMachine("TRACTORSS")
    overlapBox = function(x, y, z, rx, ry, rz, ex, ey, ez, callback, target, mask)
        if math.floor(mask / CollisionFlag.PLAYER) % 2 == 1 then
            target[callback](target, {})
        end
    end
    g_currentMission.nodeToObject = {}
    g_currentMission.players = {}
    function g_currentMission:getNodeObject() return {} end
    assertEquals(TCParking.findSpot(tractor, 1, false, slot), nil)
    assertNear(TCParking.findSpot(tractor, 1, false, slot, true), 2, 0.0001)
end)
