-- TCTrailerLoad: whether a machine has bales or pallets on it that parking
-- would leave behind. Nodes are { x, y, z }, nothing's turned.

local function setup()
    local world = stubs.install()
    Bale = {}
    world.hidden = {}
    TCEquipmentVisibility = { isHidden = function(id) return world.hidden[id] == true end }
    getWorldTranslation = function(node) return node[1], node[2], node[3] end
    worldToLocal = function(node, x, y, z) return x - node[1], y - node[2], z - node[3] end
    localToLocal = function(node, other) return node[1] - other[1], node[2] - other[2], node[3] - other[3] end
    getTerrainHeightAtWorldPos = function() return 10 end
    g_currentMission.itemSystem = { itemsToSave = {} }
    world:load("src/util/TCTrailerLoad.lua")

    local trailer = world:addVehicle({ name = "Flatbed" })
    trailer.rootNode = { 100, 10.5, 100 }
    trailer.size = { width = 2.5, length = 10, widthOffset = 0, lengthOffset = 1 }
    return world, trailer
end

local function addBale(x, y, z)
    local bale = { nodeId = { x, y, z }, isa = function(_, class) return class == Bale end }
    table.insert(g_currentMission.itemSystem.itemsToSave, { item = bale })
    return bale
end

test("an empty trailer isn't loaded", function()
    local _, trailer = setup()
    assertEquals(TCTrailerLoad.isLoaded(trailer), false)
end)

test("a loose bale on the bed is a load; on the ground, or beside it, isn't", function()
    local _, trailer = setup()
    addBale(100, 10.9, 100)
    addBale(102, 11.6, 100)
    addBale(100, 11.6, 107)
    assertEquals(TCTrailerLoad.isLoaded(trailer), false)
    addBale(100.5, 11.6, 105.5)
    assertEquals(TCTrailerLoad.isLoaded(trailer), true)
end)

test("a bale another machine carries isn't this one's", function()
    local _, trailer = setup()
    addBale(100, 11.6, 100).mountObject = {}
    assertEquals(TCTrailerLoad.isLoaded(trailer), false)
end)

test("a pallet on the bed is a load, one on the ground isn't", function()
    local world, trailer = setup()
    local pallet = world:addVehicle({ name = "Pallet" })
    pallet.isPallet = true
    pallet.rootNode = { 100, 10.05, 100 }
    assertEquals(TCTrailerLoad.isLoaded(trailer), false)
    pallet.rootNode = { 100, 11, 100 }
    assertEquals(TCTrailerLoad.isLoaded(trailer), true)
end)

test("strapped down, or held on a fork", function()
    local _, trailer = setup()
    trailer.spec_tensionBelts = { objectsToJoint = { [5] = {} } }
    assertEquals(TCTrailerLoad.isLoaded(trailer), true)
    trailer.spec_tensionBelts = nil
    trailer.spec_dynamicMountAttacher = { dynamicMountedObjects = { [{}] = true } }
    assertEquals(TCTrailerLoad.isLoaded(trailer), true)
end)

test("the straps are asked over the whole gap to the next", function()
    local _, trailer = setup()
    trailer.spec_tensionBelts = { hasTensionBelts = true, objectsToJoint = {},
        sortedBelts = { { id = 1, startNode = { 0, 0, 0 } }, { id = 2, startNode = { 2, 0, 0 } } } }
    local asked = {}
    trailer.getObjectToMount = function(_, belt)
        table.insert(asked, belt)
        return {}, belt.id == 2 and 1 or 0
    end
    assertEquals(TCTrailerLoad.isLoaded(trailer), true)
    assertEquals(asked[1].offsetLeft, nil)
    assertEquals(asked[1].offsetRight, 2)
    assertEquals(asked[2].offsetLeft, 2)
end)

test("a bale trailer, a baler and a hidden machine are never loaded", function()
    local world, trailer = setup()
    addBale(100, 11.6, 100)
    trailer.spec_baleLoader = {}
    assertEquals(TCTrailerLoad.isLoaded(trailer), false)
    trailer.spec_baleLoader, trailer.spec_baler = nil, {}
    assertEquals(TCTrailerLoad.isLoaded(trailer), false)
    trailer.spec_baler = nil
    world.hidden[trailer.id] = true
    assertEquals(TCTrailerLoad.isLoaded(trailer), false)
end)
