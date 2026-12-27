-- Showing parking slots (086): slots show in the construction menu, and
-- everywhere else only while this machine's showParkingSlots setting is
-- on. That setting is a local item: kept in modSettings, never saved in the
-- savegame or streamed, and flipped by TC_TOGGLE_PARKING_SLOTS. Standing
-- spots show with them (120).

local world

local function setup()
    world = stubs.install()
    -- Vanilla keys Settings reads at load.
    world.texts.ui_on = "On"
    world.texts.ui_off = "Off"

    -- The legacy XML API on top of the stub's plain tables, by filename.
    world.files = {}
    fileExists = function(filename) return world.files[filename] ~= nil end
    createXMLFile = function(_, filename) return { filename = filename } end
    loadXMLFile = function(_, filename) return world.files[filename] end
    saveXMLFile = function(xmlFile) world.files[xmlFile.filename] = xmlFile end
    delete = function() end
    g_currentModSettingsDirectory = "modSettings/FS25_TheContractor/"

    GuiTopDownCursor = { getHitPlaceable = function() return nil end }
    CollisionFlag = { VEHICLE = 1, PLAYER = 2, DYNAMIC_OBJECT = 4, TREE = 8, STATIC_OBJECT = 16, BUILDING = 32 }
    FSBaseMission.INGAME_NOTIFICATION_INFO = "info"
    InputAction = { TC_TOGGLE_PARKING_SLOTS = "TC_TOGGLE_PARKING_SLOTS" }
    world.actionEvents = {}
    g_inputBinding = {
        registerActionEvent = function(_, action, target, callback)
            table.insert(world.actionEvents, { action = action, target = target, callback = callback })
            return true, #world.actionEvents
        end,
        setActionEventTextVisibility = function() end,
    }
    PlayerInputComponent = { registerGlobalPlayerActionEvents = function() end }
    TCSettingsMenu = { refreshControls = function() world.menuRefreshed = true end }

    world:load("src/placeables/PlaceableTCParkingSlot.lua")
    world:load("src/placeables/PlaceableTCStandingSpot.lua")
    world:load("src/placeables/PlaceableTCYardCentre.lua")
    world:load("src/placeables/PlaceableTCYardBay.lua")
    world:load("src/util/TCParking.lua")
    world:load("src/util/TCZoneOutlines.lua")
    world:load("src/business/Settings.lua")
    TheContractor = { SaveKey = "TheContractor" }

    g_currentMission.TheContractor.Settings = TheContractorSettings.new()
    g_currentMission.placeableSystem = { placeables = {} }
end

-- Pieces a zone on flat ground is drawn with: a rail and post a side, and
-- the arrow.
local PER_ZONE = 9

-- A 4 x 9 m marker with its start corner at x, y, 0, facing +Z.
local function addPlaceable(class, x, y)
    x, y = x or 0, y or 10
    local placeable = { [class.KEY] = { startNode = { x, y, 0 }, widthNode = { x + 4, y, 0 },
        heightNode = { x, y, 9 }, slotType = "vehicle" } }
    table.insert(g_currentMission.placeableSystem.placeables, placeable)
    return placeable
end

-- The ground's at 10; world.hits is what every ray down meets: { node, y }.
local function install()
    MathUtil = MathUtil or {}
    MathUtil.vector2Length = function(x, z) return math.sqrt(x * x + z * z) end
    CollisionFlag.ROAD = 128
    g_terrainNode = "terrain"
    g_dedicatedServer = nil
    g_constructionScreen = nil
    g_currentMission.getIsClient = function() return true end
    g_currentMission.getNodeObject = function(_, node) return type(node) == "table" and node.object or nil end
    entityExists = function() return true end
    getHasTrigger = function() return false end
    getTerrainHeightAtWorldPos = function() return 10 end
    getWorldTranslation = function(node) return node[1], node[2], node[3] end
    world.hits, world.rays = {}, 0
    raycastAll = function(_, y, _, _, _, _, maxDistance, callback, target)
        world.rays = world.rays + 1
        for _, hit in ipairs(world.hits) do
            if hit[2] <= y and hit[2] >= y - maxDistance then
                target[callback](target, hit[1], 0, hit[2], 0, y - hit[2])
            end
        end
    end
    -- Nodes are plain tables; world.drawings are the transform groups the
    -- pieces hang under.
    TheContractor.dir = ""
    world.drawings, world.i3dLoaded = {}, true
    local function finishLoading()
        world.callback(nil, { children = { { children = { { name = "rail" }, { name = "post" },
            { name = "arrow" } } } } })
    end
    world.finishLoading = finishLoading
    g_i3DManager = {
        loadSharedI3DFileAsync = function(_, _, _, _, callback)
            world.callback = callback
            if world.i3dLoaded then
                finishLoading()
            end
            return 1
        end,
        releaseSharedI3DFile = function() world.released = true end,
    }
    getChildAt = function(node, i) return node.children[i + 1] end
    getRootNode = function() return {} end
    createTransformGroup = function()
        local node = { children = {} }
        table.insert(world.drawings, node)
        return node
    end
    link = function(parent, node)
        if parent.children ~= nil then
            table.insert(parent.children, node)
        end
    end
    clone = function(node) return { name = node.name } end
    setVisibility = function(node, isVisible) node.visible = isVisible end
    setTranslation = function(node, x, y, z) node.x, node.y, node.z = x, y, z end
    setDirection = function() end
    setScale = function() end
    setShaderParameter = function() end
    delete = function(node) node.isDeleted = true end
end

local function getShown(drawing)
    local shown = {}
    for _, node in ipairs(drawing.children) do
        if node.visible then
            table.insert(shown, node)
        end
    end
    return shown
end

test("outlines are hidden outside the construction menu by default", function()
    setup()
    install()
    addPlaceable(PlaceableTCParkingSlot)
    TCZoneOutlines.update(16)
    assertEquals(false, g_currentMission.TheContractor.Settings:get("showParkingSlots"))
    assertEquals(0, #world.drawings)

    TCParking.isConstructionScreenOpen = true
    TCParking.updateVisuals()
    TCZoneOutlines.update(16)
    assertEquals(PER_ZONE, #getShown(world.drawings[1]))
    TCParking.isConstructionScreenOpen = false
    TCParking.updateVisuals()
    TCZoneOutlines.update(16)
    assertEquals(0, #getShown(world.drawings[1]))
end)

test("the setting shows slots and standing spots everywhere", function()
    setup()
    install()
    addPlaceable(PlaceableTCParkingSlot)
    addPlaceable(PlaceableTCStandingSpot)
    g_currentMission.TheContractor.Settings:setLocal("showParkingSlots", true)
    TCZoneOutlines.update(16)
    assertEquals(2 * PER_ZONE, #getShown(world.drawings[1]))

    -- Opening and closing the construction menu leaves them showing.
    TCParking.isConstructionScreenOpen = true
    TCParking.updateVisuals()
    TCParking.isConstructionScreenOpen = false
    TCParking.updateVisuals()
    TCZoneOutlines.update(16)
    assertEquals(2 * PER_ZONE, #getShown(world.drawings[1]))
end)

test("the setting is this machine's own: kept in modSettings, not the savegame or the stream", function()
    setup()
    local settings = g_currentMission.TheContractor.Settings
    settings:setLocal("showParkingSlots", true)

    local file = world.files["modSettings/FS25_TheContractor/localSettings.xml"]
    assertTrue(file ~= nil, "local file written")
    assertEquals(true, file["TheContractorLocal.showParkingSlots#value"])

    local savegame = {}
    settings:saveToXmlFile(savegame)
    for key in pairs(savegame) do
        assertTrue(not key:find("showParkingSlots"), "not in the savegame: " .. key)
    end
    local stream = world:newStream()
    TheContractorSettings.writeValues(stream, settings:copyValues())
    assertEquals(#TheContractorSettings.ITEMS, #stream.values, "only server settings streamed")

    -- A fresh load on this machine picks it back up.
    local loaded = TheContractorSettings.new()
    loaded:loadLocalFile()
    assertEquals(true, loaded:get("showParkingSlots"))
end)

test("the key toggles the setting, refreshes the menu and says so", function()
    setup()
    install()
    addPlaceable(PlaceableTCParkingSlot)
    TCZoneOutlines.update(16)

    -- The player's global action events include the toggle.
    PlayerInputComponent.registerGlobalPlayerActionEvents({})
    assertEquals(1, #world.actionEvents)
    local event = world.actionEvents[1]
    assertEquals("TC_TOGGLE_PARKING_SLOTS", event.action)

    event.callback(event.target)
    assertEquals(true, g_currentMission.TheContractor.Settings:get("showParkingSlots"))
    TCZoneOutlines.update(16)
    assertEquals(PER_ZONE, #getShown(world.drawings[1]))
    assertTrue(world.menuRefreshed, "settings page control updated")
    assertEquals(#world.notifications, 1, "told")

    event.callback(event.target)
    TCZoneOutlines.update(16)
    assertEquals(0, #getShown(world.drawings[1]))
    assertEquals(#world.notifications, 2, "told")
end)

-- The outlines (TCZoneOutlines, 257) -----------------------------------------

local function show()
    g_currentMission.TheContractor.Settings:setLocal("showParkingSlots", true)
    TCZoneOutlines.update(16)
    return world.drawings[1]
end

local function getPieces(name, getY, width, length)
    local found = {}
    local area = { x = 0, z = 0, uX = 1, uZ = 0, vX = 0, vZ = 1, width = width or 4, length = length or 9 }
    for _, piece in ipairs(TCZoneOutlines.getPieces(area, getY, true)) do
        if piece.piece == name then
            table.insert(found, piece)
        end
    end
    return found
end

local function getEnd(piece)
    local position, direction, length = piece.position, piece.direction, piece.scale[3]
    return { position[1] + direction[1] * length, position[2] + direction[2] * length,
        position[3] + direction[3] * length }
end

test("the rail is closed, inside the footprint and meets the top of a post at each corner", function()
    setup()
    -- Sloping both ways, so no side's flat.
    local rails = getPieces("rail", function(x, z) return x * 0.1 + z * 0.2 end)
    local posts = getPieces("post", function(x, z) return x * 0.1 + z * 0.2 end)
    assertEquals(4, #rails, "an even slope needs no bends")
    assertEquals(4, #posts)
    for i, rail in ipairs(rails) do
        local finish, nextStart = getEnd(rail), rails[i % 4 + 1].position
        for axis = 1, 3 do
            assertNear(nextStart[axis], finish[axis], 0.0001)
        end
        assertNear(posts[i].position[1], rail.position[1], 0.0001)
        assertNear(posts[i].position[2] + TCZoneOutlines.HEIGHT, rail.position[2], 0.0001)
        assertNear(posts[i].position[3], rail.position[3], 0.0001)
        assertTrue(rail.position[1] > 0 and rail.position[1] < 4 and rail.position[3] > 0 and rail.position[3] < 9)
    end
end)

test("the rail bends over a rise in the ground but not over small bumps", function()
    setup()
    local function hump(height)
        return function(_, z) return z > 3 and z < 6 and height or 0 end
    end
    assertEquals(4, #getPieces("rail", hump(TCZoneOutlines.BEND * 0.5)))
    local rails = getPieces("rail", hump(0.4))
    assertTrue(#rails > 4)
    local highest = 0
    for _, rail in ipairs(rails) do
        highest = math.max(highest, rail.position[2])
    end
    assertNear(0.4 + TCZoneOutlines.HEIGHT, highest, 0.0001)
end)

test("the arrow points to the front, in the middle or clear of someone on a spot", function()
    setup()
    local flat = function() return 0 end
    local arrow = getPieces("arrow", flat)[1]
    assertNear(1, arrow.direction[3], 0.0001)
    assertNear(2, arrow.position[1], 0.0001)
    assertNear(4.5, (arrow.position[3] + getEnd(arrow)[3]) * 0.5, 0.0001)
    local spotArrow = getPieces("arrow", flat, 2, 2)[1]
    assertNear(1, spotArrow.position[3], 0.0001)
    assertTrue(getEnd(spotArrow)[3] < 2)
end)

local function getHeight(drawing)
    for _, node in ipairs(getShown(drawing)) do
        if node.name == "rail" then
            return node.y
        end
    end
end

test("a shed's floor lifts them; a marker's own pick box, a roof and a wall the ray starts in don't", function()
    setup()
    install()
    local slot = addPlaceable(PlaceableTCParkingSlot)
    world.hits = { { { object = slot }, 10.1 }, { "wall", 10 + TCZoneOutlines.MAX_FLOOR }, { "roof", 14 } }
    local drawing = show()
    assertNear(10 + TCZoneOutlines.HEIGHT, getHeight(drawing), 0.0001)

    table.insert(world.hits, { "shedFloor", 10.25 })
    TCParking.updateVisuals()
    TCZoneOutlines.update(16)
    assertNear(10.25 + TCZoneOutlines.HEIGHT, getHeight(drawing), 0.0001)
end)

test("a zone placed on a floor high above the ground stands on that floor", function()
    setup()
    install()
    addPlaceable(PlaceableTCParkingSlot, 0, 12)
    world.hits = { { "floor", 12 } }
    assertNear(12 + TCZoneOutlines.HEIGHT, getHeight(show()), 0.0001)
end)

test("a yard centre has no arrow, and each kind has a colour", function()
    setup()
    install()
    addPlaceable(PlaceableTCYardCentre)
    assertEquals(PER_ZONE - 1, #getShown(show()))
    for _, slotType in pairs(PlaceableTCParkingSlot.SLOT_TYPE) do
        assertTrue(TCZoneOutlines.COLORS[slotType] ~= nil, slotType)
    end
    for _, class in ipairs({ PlaceableTCStandingSpot, PlaceableTCYardCentre, PlaceableTCYardBay, {} }) do
        assertTrue(TCZoneOutlines.COLORS[TCZoneOutlines.getKind({}, class)] ~= nil)
    end
end)

test("they wait for the model, then are only drawn again when something's changed", function()
    setup()
    install()
    addPlaceable(PlaceableTCParkingSlot)
    world.i3dLoaded = false
    assertEquals(nil, show())
    world.finishLoading()
    TCZoneOutlines.update(16)
    local drawing = world.drawings[1]
    assertEquals(PER_ZONE, #getShown(drawing))
    TCZoneOutlines.update(TCZoneOutlines.REFRESH_DELAY)

    local rays = world.rays
    TCZoneOutlines.update(TCZoneOutlines.REFRESH_DELAY)
    assertEquals(rays, world.rays)

    addPlaceable(PlaceableTCYardBay, 10)
    TCZoneOutlines.update(16)
    TCZoneOutlines.update(TCZoneOutlines.REFRESH_DELAY)
    assertEquals(2 * PER_ZONE, #getShown(drawing))
end)

test("the construction cursor's preview is outlined, follows it and goes with it", function()
    setup()
    install()
    local preview = addPlaceable(PlaceableTCParkingSlot)
    g_currentMission.placeableSystem.placeables = {}
    g_constructionScreen = { brush = { placeable = preview, cursor = { isVisible = true } } }
    TCZoneOutlines.update(16)
    assertEquals(0, #world.drawings, "not with the menu shut")

    TCParking.isConstructionScreenOpen = true
    TCParking.updateVisuals()
    TCZoneOutlines.update(16)
    local drawing = world.drawings[2]
    assertEquals(PER_ZONE, #getShown(drawing))

    local rays = world.rays
    TCZoneOutlines.update(16)
    assertEquals(rays, world.rays, "not redrawn while it's still")

    local data = preview[PlaceableTCParkingSlot.KEY]
    data.startNode, data.widthNode, data.heightNode = { 20, 10, 0 }, { 24, 10, 0 }, { 20, 10, 9 }
    TCZoneOutlines.update(16)
    assertEquals(PER_ZONE, #getShown(drawing))
    assertEquals(PER_ZONE, #drawing.children, "the same nodes, moved")
    for _, node in ipairs(drawing.children) do
        assertTrue(node.x >= 20)
    end

    g_constructionScreen.brush = {}
    TCZoneOutlines.update(16)
    assertEquals(0, #getShown(drawing))
end)

test("a zone being resized shows only the arrow of the size it would be", function()
    setup()
    install()
    local slot = addPlaceable(PlaceableTCParkingSlot)
    addPlaceable(PlaceableTCParkingSlot, 10)
    PlaceableTCZone = { getAreaFor = function(placeable) return PlaceableTCParkingSlot.getArea(placeable) end }
    local placed = show()

    TCZoneOutlines.setEdit(slot, "left")
    TCZoneOutlines.update(16)
    assertEquals(2 * PER_ZONE, #getShown(placed), "only under the cursor")

    TCZoneOutlines.setEdit(slot, "left", { minX = -3 })
    TCZoneOutlines.update(16)
    assertEquals(2 * PER_ZONE - 1, #getShown(placed))
    assertEquals(PER_ZONE + 1, #getShown(world.drawings[2]), "the new size and its side")

    TCZoneOutlines.setEdit(nil)
    TCZoneOutlines.update(16)
    assertEquals(2 * PER_ZONE, #getShown(placed))
end)

test("nothing's drawn on a dedicated server, and the outlines go with the map", function()
    setup()
    install()
    addPlaceable(PlaceableTCParkingSlot)
    g_dedicatedServer = {}
    g_currentMission.TheContractor.Settings:setLocal("showParkingSlots", true)
    TCZoneOutlines.update(16)
    assertEquals(0, #world.drawings)

    g_dedicatedServer = nil
    TCZoneOutlines.update(16)
    TCZoneOutlines.reset()
    assertEquals(true, world.drawings[1].isDeleted)
    assertTrue(world.released)
    TCZoneOutlines.update(16)
    assertEquals(PER_ZONE, #getShown(world.drawings[2]))
end)
