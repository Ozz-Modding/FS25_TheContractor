-- The one resizable zone (258): its sides and bounds, its role deciding what
-- the rest of the mod sees it as, the save and the stream, the server's
-- checks on a change, the set-up dialog's rows, and zones from an older save
-- turned over as they load. The repair spaces are test_adsRepairContracts'.

local world

local function setup()
    world = stubs.install()
    world.sent, world.broadcasts, world.warnings, world.edits = {}, {}, {}, {}
    world.foreignX = math.huge

    -- A node's a table with its place; a child's is from its parent.
    getWorldTranslation = function(node)
        local x, z = node.x, node.z
        if node.parent ~= nil then
            -- The parent can only be turned by quarters.
            local turn = node.parent.turn or 0
            if turn == 1 then
                x, z = z, -x
            end
            x, z = x + node.parent.x, z + node.parent.z
        end
        return x, 0, z
    end
    setTranslation = function(node, x, _, z) node.x, node.z = x, z end
    setVisibility = function() end
    MathUtil = { vector2Length = function(x, z) return math.sqrt(x * x + z * z) end }
    CollisionFlag = { VEHICLE = 1, PLAYER = 2, DYNAMIC_OBJECT = 4, TREE = 8, STATIC_OBJECT = 16, BUILDING = 32 }
    GuiTopDownCursor = { getHitPlaceable = function() return nil end }
    VehiclePropertyState = { OWNED = 1, LEASED = 2, MISSION = 3 }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    g_storeManager = {
        getItemByXMLFilename = function(_, filename) return { categoryName = filename } end,
        getCategoryByName = function(_, name)
            return name ~= "BOGUS" and { name = name, title = name } or nil
        end,
    }
    TheContractor = { modName = "FS25_TheContractor" }
    PlaceableSystem = { loadPlaceableFromXML = function(_, xmlFile, key)
        return xmlFile:getString(key .. "#filename")
    end }
    TheContractorRepairContracts = { isZoneInUse = function(_, bounds)
        return world.inUse == true or (bounds ~= nil and world.inUse == "bounds")
    end }
    TCADSRepairContracts = { isActive = function() return world.hasADS == true end }
    ConstructionBrushPlaceable = { new = function(mt, cursor) return setmetatable({ cursor = cursor }, mt) end,
        updatePlaceablePosition = function(self) self.previews = (self.previews or 0) + 1 end,
        onButtonPrimary = function(self) self.placed = (self.placed or 0) + 1 end,
        canCancel = function() return false end, cancel = function() end, deactivate = function() end,
        getButtonPrimaryText = function() return "place" end }

    -- In the game's order: a specialization of our own loads after main.lua's.
    for _, name in ipairs({ "placeables/PlaceableTCParkingSlot", "placeables/PlaceableTCRepairZone",
        "util/TCEquipmentClass", "util/TCBallast", "util/TCVehicleIds",
        "util/TCPlaceableList", "util/TCParking", "util/TCParkingSlotFilter", "util/TCZoneSetup", "util/TCZonePort", "events/TCZoneEvent",
        "placeables/PlaceableTCZone", "placeables/PlaceableTCYardBay", "brush/TCZoneBrush" }) do
        dofile("src/" .. name .. ".lua")
    end
    -- The host or an admin, asked by the brush and by the server.
    TheContractorSettings = { getCanLocalPlayerChange = function() return world.isAdmin == true end,
        getCanConnectionChange = function() return world.isAdmin == true end }
    PlaceableTCYardCentre = { refreshYard = function(bay) table.insert(world.refreshed, bay) end }
    -- Farmland 1 is up to x = 99.
    g_farmlandManager = { getFarmlandIdAtWorldPosition = function(_, x) return math.floor(x / 100) + 1 end }
    world.refreshed = {}
    TCZoneBrush.superClass = function() return ConstructionBrushPlaceable end
    TCParking.updateVisuals = function() end
    TCZoneOutlines = { setEdit = function(zone, side, bounds)
        world.edit = zone ~= nil and { zone = zone, side = side, bounds = bounds } or nil
    end }

    g_currentMission.placeableSystem = { placeables = {} }
    g_currentMission.accessHandler = { canFarmAccessLand = function(_, _, x) return x < world.foreignX end }
    g_currentMission.showBlinkingWarning = function(_, text) table.insert(world.warnings, text) end
    g_currentMission.TheContractor = { RepairContracts = {
        getCategoryChoices = function() return { "TRACTORSS" } end } }
    g_server = { broadcastEvent = function(_, event) table.insert(world.broadcasts, event) end }
    world.connection = { sendEvent = function(_, event) table.insert(world.sent, event) end }
    g_client = { getServerConnection = function()
        return { sendEvent = function(_, event) table.insert(world.sent, event) end }
    end }
end

-- A zone as placed at x, z (turned a quarter: its width's along -Z), through
-- its own onLoad.
local function addZone(x, z, turn, farmId)
    local zone = { farmId = farmId or 1, rootNode = { x = x, z = z, turn = turn } }
    local nodes = {}
    zone.xmlFile = { getValue = function(_, path)
        nodes[path] = nodes[path] or { x = 0, z = 0, parent = zone.rootNode }
        return nodes[path]
    end }
    function zone:getOwnerFarmId() return self.farmId end
    PlaceableTCZone.onLoad(zone)
    world:register(zone)
    table.insert(g_currentMission.placeableSystem.placeables, zone)
    return zone
end

local function addMachine(category, x, z, width, length)
    local vehicle = { farmId = 1, configFileName = category, size = { width = width, length = length },
        spec_wearable = {}, spec_drivable = {}, propertyState = VehiclePropertyState.OWNED,
        rootNode = { x = x, z = z } }
    function vehicle:getOwnerFarmId() return self.farmId end
    function vehicle:getFullName() return category end
    function vehicle:getUniqueId() return "vehicle_" .. category end
    world:register(vehicle)
    table.insert(g_currentMission.vehicleSystem.vehicles, vehicle)
    return vehicle
end

-- vanilla's XMLFile object, as far as a zone uses it.
local function newXMLFile(values)
    values = values or {}
    local function set(_, path, value) values[path] = value end
    local function get(_, path) return values[path] end
    return { values = values, setString = set, getString = get, setFloat = set, getFloat = get }
end

local function describe(bounds)
    return string.format("%g,%g,%g,%g", bounds.minX, bounds.maxX, bounds.minZ, bounds.maxZ)
end

test("a side moves its own bound and no other, between the least and most it can be", function()
    setup()
    local bounds = { minX = -2, maxX = 2, minZ = -4.5, maxZ = 4.5 }
    assertEquals(describe(PlaceableTCZone.moveSide(bounds, "left", -10)), "-10,2,-4.5,4.5")
    assertEquals(describe(PlaceableTCZone.moveSide(bounds, "right", 7)), "-2,7,-4.5,4.5")
    assertEquals(describe(PlaceableTCZone.moveSide(bounds, "back", -6)), "-2,2,-6,4.5")
    assertEquals(describe(PlaceableTCZone.moveSide(bounds, "front", 0)), "-2,2,-4.5,0")
    local small = PlaceableTCZone.moveSide(bounds, "right", -50)
    assertEquals(small.maxX - small.minX, PlaceableTCZone.MIN_SIZE)
    local big = PlaceableTCZone.moveSide(bounds, "front", 5000)
    assertEquals(big.maxZ - big.minZ, PlaceableTCZone.MAX_SIZE)
    assertEquals(describe(bounds), "-2,2,-4.5,4.5", "the bounds handed in are left alone")
end)

test("the nearest side in reach is the one under the cursor", function()
    setup()
    local bounds = { minX = -2, maxX = 2, minZ = -4.5, maxZ = 4.5 }
    assertEquals(PlaceableTCZone.getSideAt(bounds, 1.6, 0, 1), "right")
    assertEquals(PlaceableTCZone.getSideAt(bounds, 2.4, 0, 1), "right", "from outside too")
    assertEquals(PlaceableTCZone.getSideAt(bounds, 0, -5, 1), "back")
    assertEquals(PlaceableTCZone.getSideAt(bounds, 0, 0, 1), nil)
    assertEquals(PlaceableTCZone.getSideAt(bounds, 2, 9, 1), nil, "in line with a side, but past its end")
end)

test("sizing a turned zone moves its area, and the root's terms still hold", function()
    setup()
    local zone = addZone(100, 50, 1)
    local bounds = { minX = -2, maxX = 6, minZ = -10, maxZ = 4.5 }
    local expected = PlaceableTCZone.getAreaFor(zone, bounds)
    PlaceableTCZone.setBounds(zone, bounds)
    local area = PlaceableTCParkingSlot.getArea(zone)
    for _, key in ipairs({ "x", "z", "uX", "uZ", "vX", "vZ", "width", "length" }) do
        assertNear(area[key], expected[key], 0.0001, key)
    end
    assertNear(area.width, 8, 0.0001)
    local x, z = PlaceableTCZone.toLocal(zone, 100, 50)
    assertNear(x, 0, 0.0001)
    assertNear(z, 0, 0.0001)
end)

test("the role decides what the rest of the mod takes a zone for", function()
    setup()
    local zone = addZone(0, 0)
    assertTrue(PlaceableTCParkingSlot.isSlot(zone))
    assertEquals(PlaceableTCParkingSlot.getSlotType(zone), "vehicle")
    PlaceableTCZone.setUp(zone, "repairHarvester", PlaceableTCParkingSlot.newFilter({ "HARVESTERS" }))
    assertTrue(not PlaceableTCParkingSlot.isSlot(zone))
    assertEquals(PlaceableTCRepairZone.getZoneType(zone), "harvester")
    assertTrue(PlaceableTCRepairZone.takesCategory(zone, "HARVESTERS"))
    PlaceableTCZone.setUp(zone, "implement")
    assertTrue(not PlaceableTCRepairZone.isZone(zone))
    assertEquals(PlaceableTCParkingSlot.getSlotType(zone), "implement")
    for _, role in ipairs(PlaceableTCZone.ROLES) do
        PlaceableTCZone.setUp(zone, role)
        PlaceableTCZone.getName(zone)
    end
end)

test("role, size and filter come back from the save, machines once they've loaded", function()
    setup()
    local tractor = addMachine("TRACTORSS", 0, 0, 2, 4)
    g_currentMission.vehicleSystem.getVehicleByUniqueId = function(_, uniqueId)
        return uniqueId == "vehicle_TRACTORSS" and tractor or nil
    end
    local zone = addZone(0, 0)
    PlaceableTCZone.setBounds(zone, { minX = -3, maxX = 2, minZ = -4.5, maxZ = 9 })
    PlaceableTCZone.setUp(zone, "vehicle", PlaceableTCParkingSlot.newFilter({ "TRACTORSL" }, { tractor.id }))
    local saved = newXMLFile()
    PlaceableTCZone.saveToXMLFile(zone, saved, "zone")

    local loaded = addZone(0, 0)
    PlaceableTCZone.loadFromXMLFile(loaded, saved, "zone")
    assertEquals(describe(PlaceableTCZone.getBounds(loaded)), "-3,2,-4.5,9")
    assertEquals(#PlaceableTCZone.getFilter(loaded).vehicleIds, 0, "vehicles load after it")
    -- Saved again before that, nothing's lost.
    local again = newXMLFile()
    PlaceableTCZone.saveToXMLFile(loaded, again, "zone")
    for path, value in pairs(saved.values) do
        assertEquals(again.values[path], value, path)
    end
    TCParking.resolveSavedVehicles()
    assertTrue(PlaceableTCZone.getFilter(loaded).vehicleSet[tractor.id])
    assertEquals(table.concat(PlaceableTCZone.getFilter(loaded).categories, ","), "TRACTORSL")

    PlaceableTCZone.setUp(zone, "repairVehicle", PlaceableTCParkingSlot.newFilter({ "TRACTORSL" }))
    PlaceableTCZone.saveToXMLFile(zone, saved, "repair")
    PlaceableTCZone.loadFromXMLFile(loaded, saved, "repair")
    assertEquals(PlaceableTCZone.getRole(loaded), "repairVehicle")
    assertTrue(not PlaceableTCRepairZone.takesCategory(loaded, "TRACTORSS"))
end)

test("a joining client gets a zone's role, size and filter", function()
    setup()
    local zone = addZone(0, 0)
    PlaceableTCZone.setBounds(zone, { minX = -30, maxX = 2, minZ = -4.5, maxZ = 9 })
    PlaceableTCZone.setUp(zone, "harvester", PlaceableTCParkingSlot.newFilter({ "HARVESTERS" }, { 7 }))
    local stream = world:newStream()
    PlaceableTCZone.onWriteStream(zone, stream)
    local joined = addZone(0, 0)
    PlaceableTCZone.onReadStream(joined, stream)
    assertEquals(PlaceableTCZone.getRole(joined), "harvester")
    assertEquals(describe(PlaceableTCZone.getBounds(joined)), "-30,2,-4.5,9")
    assertEquals(PlaceableTCZone.getFilter(joined).vehicleIds[1], 7)
end)

-- An event through the stream, run on the server for an asking client.
local function send(event)
    world.sent, world.broadcasts = {}, {}
    local stream = world:newStream()
    event:writeStream(stream)
    TCZoneEvent.emptyNew():readStream(stream, world.connection)
end

test("the server makes a change that's allowed and says why one isn't", function()
    setup()
    local zone = addZone(0, 0)
    local wide = { minX = -2, maxX = 10, minZ = -4.5, maxZ = 4.5 }
    send(TCZoneEvent.newSize(zone.id, 1, wide))
    assertEquals(describe(PlaceableTCZone.getBounds(zone)), "-2,10,-4.5,4.5")
    assertEquals(#world.broadcasts, 1)
    assertEquals(#world.sent, 0)

    local function assertRefused(event, reason)
        local before, role = describe(PlaceableTCZone.getBounds(zone)), PlaceableTCZone.getRole(zone)
        send(event)
        assertEquals(#world.broadcasts, 0)
        assertEquals(world.sent[1].reason, reason)
        assertEquals(describe(PlaceableTCZone.getBounds(zone)), before)
        assertEquals(PlaceableTCZone.getRole(zone), role)
    end
    assertRefused(TCZoneEvent.newSize(zone.id, 1, { minX = -2, maxX = -1, minZ = -4.5, maxZ = 4.5 }), "size")
    assertRefused(TCZoneEvent.newSize(zone.id, 1, { minX = 10, maxX = -2, minZ = -4.5, maxZ = 4.5 }), "size")
    world.foreignX = 8
    assertRefused(TCZoneEvent.newSize(zone.id, 1, { minX = -2, maxX = 12, minZ = -4.5, maxZ = 4.5 }), "land")
    -- Already reaching over the edge, it can still come in.
    send(TCZoneEvent.newSize(zone.id, 1, { minX = -2, maxX = 9, minZ = -4.5, maxZ = 4.5 }))
    assertEquals(PlaceableTCZone.getBounds(zone).maxX, 9)

    PlaceableTCZone.setUp(zone, "repairVehicle")
    world.inUse = "bounds"
    assertRefused(TCZoneEvent.newSize(zone.id, 1, { minX = -2, maxX = 2, minZ = -4.5, maxZ = 4.5 }), "inUse")
    world.inUse = true
    assertRefused(TCZoneEvent.newSetup(zone.id, 1, "vehicle", PlaceableTCParkingSlot.newFilter()), "inUse")
    send(TCZoneEvent.newSetup(zone.id, 1, "repairVehicle", PlaceableTCParkingSlot.newFilter({ "TRACTORSS", "BOGUS" })))
    assertEquals(table.concat(PlaceableTCZone.getFilter(zone).categories, ","), "TRACTORSS",
        "its filter still can, less what doesn't belong")

    send(TCZoneEvent.newSize(zone.id, 2, wide))
    assertEquals(#world.broadcasts + #world.sent, 0, "another farm's")
end)

test("a refusal reaches the asker as a warning", function()
    setup()
    for index = 1, #TCZoneEvent.REASONS do
        local stream = world:newStream()
        TCZoneEvent.newRefused(TCZoneEvent.REASONS[index]):writeStream(stream)
        TCZoneEvent.emptyNew():readStream(stream, world.connection)
        assertEquals(#world.warnings, index)
    end
end)

test("the set-up shows which of the farm's machines fit what's ticked", function()
    setup()
    local zone = addZone(0, 0)
    addMachine("TRACTORSS", 50, 0, 2.5, 5)
    addMachine("TRACTORSL", 50, 0, 6, 8)
    addMachine("TRACTORSM", 0, 1, 2.5, 5)
    local function getStatus(filter)
        local statuses = {}
        for _, row in ipairs(TCZoneSetup.getRows(zone, 1, filter, "vehicle")) do
            if row.kind == "vehicle" then
                statuses[row.title] = TCZoneSetup.getRowStatus(row, filter) or "none"
            end
        end
        return statuses
    end
    local all = getStatus(PlaceableTCParkingSlot.newFilter())
    assertEquals(all.TRACTORSS, "fits")
    assertEquals(all.TRACTORSL, "tooBig")
    assertEquals(all.TRACTORSM, "here")
    local filtered = getStatus(PlaceableTCParkingSlot.newFilter({ "TRACTORSL" }))
    assertEquals(filtered.TRACTORSS, "none", "the filter doesn't take it")
    assertEquals(filtered.TRACTORSL, "tooBig")

    assertEquals(#TCZoneSetup.getRoles("vehicle"), 3, "no repairs without ADS")
    assertEquals(#TCZoneSetup.getRoles("repairVehicle"), 4, "but the one it has stays")
    world.hasADS = true
    assertEquals(#TCZoneSetup.getRoles("vehicle"), 5)
    for _, role in ipairs(PlaceableTCZone.ROLES) do
        TCZoneSetup.ADAPTER.getHint(zone, role)
        TCZoneSetup.ADAPTER.getRoleDescription(role)
        g_i18n:getText(TCZoneSetup.ADAPTER.getEmptyKey(role))
    end
end)

test("every old zone in a save becomes one of its role and size, with its filter", function()
    setup()
    local count = 0
    for name, old in pairs(TCZonePort.OLD_ZONES) do
        count = count + 1
        local isRepair = PlaceableTCZone.isRepairRole(old[1])
        local oldKey = "p.FS25_TheContractor." .. (isRepair and "tcRepairZone" or "tcParkingSlot")
        local xmlFile = newXMLFile({
            ["p#filename"] = "$moddir$FS25_TheContractor/xml/" .. name .. ".xml",
            ["p#uniqueId"] = "placeable_" .. name,
            [oldKey .. ".filter.category(0)#name"] = "TRACTORSM",
            [oldKey .. ".filter.vehicle(0)#uniqueId"] = not isRepair and "vehicle_1" or nil,
        })
        assertEquals(PlaceableSystem:loadPlaceableFromXML(xmlFile, "p"), "$moddir$FS25_TheContractor/xml/zone.xml")
        assertEquals(xmlFile.values["p#uniqueId"], "placeable_" .. name)
        local zone = addZone(0, 0)
        PlaceableTCZone.loadFromXMLFile(zone, xmlFile, "p.FS25_TheContractor.tcZone")
        assertEquals(PlaceableTCZone.getRole(zone), old[1], name)
        local area = PlaceableTCZone.getArea(zone)
        assertNear(area.width, old[2], 0.0001, name)
        assertNear(area.length, old[3], 0.0001, name)
        assertEquals(PlaceableTCZone.getFilter(zone).categories[1], "TRACTORSM")
        local data = zone[PlaceableTCParkingSlot.KEY]
        assertEquals(data ~= nil and data.savedVehicleUniqueIds[1] or nil, not isRepair and "vehicle_1" or nil)
    end
    assertEquals(count, 14)

    for _, filename in ipairs({ "$moddir$FS25_TheContractor/xml/zone.xml", "$moddir$FS25_Other/xml/parkingSlot.xml",
        "$moddir$FS25_TheContractor/xml/standingSpot.xml" }) do
        local xmlFile = newXMLFile({ ["p#filename"] = filename })
        assertEquals(PlaceableSystem:loadPlaceableFromXML(xmlFile, "p"), filename, "anything else is left alone")
    end
end)

local function newBrush()
    local cursor = { getPosition = function(self) return self.x, 0, self.z end,
        setMessage = function() end, setErrorMessage = function(self) self.errors = (self.errors or 0) + 1 end }
    local brush = TCZoneBrush.new(nil, cursor)
    brush.setInputTextDirty = function() end
    brush.hasPlayerPermission = function() return true end
    return brush, cursor
end

local function moveTo(brush, x, z)
    brush.cursor.x, brush.cursor.z = x, z
    brush:updatePlaceablePosition()
end

test("the brush picks a side up, moves it with the cursor and puts it down", function()
    setup()
    local zone = addZone(0, 0)
    addZone(0, 20, nil, 2)
    local brush = newBrush()
    moveTo(brush, 30, 0)
    assertEquals(brush.previews, 1, "open ground's vanilla's")
    brush:onButtonPrimary()
    assertEquals(brush.placed, 1)
    moveTo(brush, 2, 20)
    assertEquals(brush.previews, 2, "another farm's zone isn't ours to size")

    moveTo(brush, 2.3, 0)
    assertEquals(brush.previews, 2)
    assertEquals(world.edit.side, "right")
    assertEquals(world.edit.bounds, nil)
    brush:onButtonPrimary()
    assertTrue(brush:canCancel())
    moveTo(brush, 7.04, 3)
    assertNear(world.edit.bounds.maxX, 7, 0.0001, "in tenths")
    brush.snappingActive = true
    moveTo(brush, 7.3, 3)
    assertNear(world.edit.bounds.maxX, 7.5, 0.0001, "in halves")
    assertEquals(#world.sent, 0)
    brush:onButtonPrimary()
    assertEquals(#world.sent, 1)
    assertNear(world.sent[1].bounds.maxX, 7.5, 0.0001)
    assertEquals(world.sent[1].zoneId, zone.id)
    assertEquals(brush.placed, 1)
    assertTrue(not brush:canCancel())
end)

test("a held side is dropped by Back, never put on others' land, and gone with its zone", function()
    setup()
    local zone = addZone(0, 0)
    world.foreignX = 5
    local brush, cursor = newBrush()
    moveTo(brush, 2, 0)
    brush:onButtonPrimary()
    moveTo(brush, 9, 0)
    assertEquals(cursor.errors, 1)
    brush:onButtonPrimary()
    assertTrue(brush.held ~= nil, "still held")
    brush:cancel()
    assertEquals(brush.held, nil)
    assertEquals(#world.sent, 0)

    moveTo(brush, 2, 0)
    brush:onButtonPrimary()
    zone.isDeleted = true
    g_currentMission.placeableSystem.placeables = {}
    moveTo(brush, 3, 0)
    assertEquals(brush.held, nil)
    assertEquals(world.edit, nil)
    assertEquals(#world.sent, 0)
end)

-- The set-up dialog, opened on a zone, with stand-ins for its elements and
-- vanilla's focus (a list says when it's highlighted).
local function openDialog(zone)
    local dialog
    local function element()
        return { setText = function(self, text) self.text = text end, setVisible = function(self, on) self.visible = on end,
            setDisabled = function(self, disabled) self.disabled = disabled end, setPosition = function() end,
            setSize = function() end, invalidateLayout = function() end, reloadData = function() end,
            setSelectedIndex = function(self, index) dialog:onListSelectionChanged(self, 1, index) end }
    end
    MessageDialog = { new = function(_, mt) return setmetatable({}, mt) end, onOpen = function() end }
    local focused = nil
    FocusManager = { getFocusedElement = function() return focused end,
        setFocus = function(_, target)
            focused = target
            dialog:onListSelectionChanged(target, 1, 1)
        end }
    dofile("src/gui/TCParkingSlotDialog.lua")
    TCParkingSlotDialog.superClass = function() return MessageDialog end
    g_pixelSizeScaledY = 1
    dialog = TCParkingSlotDialog.new()
    for _, id in ipairs({ "titleText", "headingText", "hintText", "emptyText", "roleList", "choiceBox", "choiceList",
        "toggleButton", "saveButton", "clearButton", "parkButton", "parkSeparator", "buttonBox", "frame" }) do
        dialog[id] = element()
    end
    dialog.fullHeight = 800
    dialog.close = function() end
    dialog.slot, dialog.adapter, dialog.farmId = zone, TCZoneSetup.ADAPTER, 1
    dialog:onOpen()
    return dialog
end

test("the dialog's first button changes the use while that's highlighted, and ticks in the list", function()
    setup()
    local dialog = openDialog(addZone(0, 0))
    addMachine("TRACTORSS", 50, 0, 2.5, 5)
    assertEquals(dialog:getToggleKey(), "tc_zone_changeRole")
    assertTrue(dialog.roleList.visible)
    assertTrue(dialog.saveButton.disabled)

    dialog:onClickOk()
    assertEquals(dialog.role, "implement")
    assertTrue(dialog.isOnRole, "still on the use")
    dialog:onClickOk()
    dialog:onClickOk()
    assertEquals(dialog.role, "vehicle", "round again")

    FocusManager:setFocus(dialog.choiceList)
    assertEquals(dialog:getToggleKey(), "tc_parkingSlot_tick")
    dialog:onClickOk()
    assertEquals(dialog.role, "vehicle")
    assertTrue(dialog:isTicked(dialog.rows[1]))
    FocusManager:setFocus(dialog.saveButton)
    assertTrue(not dialog.isOnRole, "a clicked button changes nothing")
    dialog:onClickSave()
    assertEquals(world.sent[1].role, "vehicle")
    assertEquals(#world.sent[1].filter.categories + #world.sent[1].filter.vehicleIds, 1)
end)

test("Park now saves what's changed before it parks, and isn't for a repair zone", function()
    setup()
    dofile("src/events/TCParkSlotEvent.lua")
    local zone = addZone(0, 0)
    local dialog = openDialog(zone)
    assertTrue(dialog.parkButton.visible)
    dialog:onClickPark()
    assertEquals(#world.sent, 1, "nothing changed, so nothing saved")
    assertEquals(world.sent[1].slotId, zone.id)

    world.sent = {}
    dialog = openDialog(zone)
    dialog:onClickOk()
    dialog:onClickPark()
    assertEquals(#world.sent, 2)
    assertEquals(world.sent[1].role, "implement")
    assertEquals(world.sent[2].slotId, zone.id)

    world.sent = {}
    dialog.role = PlaceableTCZone.ROLES[#PlaceableTCZone.ROLES]
    assertTrue(PlaceableTCZone.isRepairRole(dialog.role))
    dialog:refresh()
    assertTrue(dialog.parkButton.disabled)
    dialog:onClickPark()
    assertEquals(#world.sent, 0)
end)

test("without a use to set, the dialog's only the list", function()
    setup()
    local zone = addZone(0, 0)
    local zoneAdapter = TCZoneSetup.ADAPTER
    TCZoneSetup.ADAPTER = setmetatable({ getRows = function() return {} end, getSummary = function() return "" end,
        getHint = function() return "" end, emptyKey = "tc_standingSpot_nothingToPick" }, { __index = function(_, key)
        return (key == "getTitle" or key == "getFilter") and zoneAdapter[key] or nil
    end })
    local dialog = openDialog(zone)
    assertEquals(dialog.roleList.visible, false)
    assertEquals(dialog:getNumberOfItemsInSection(dialog.roleList, 1), 0)
    assertTrue(not dialog.isOnRole)
    assertTrue(dialog.toggleButton.disabled)
    assertEquals(dialog.parkButton.visible, false)
end)

-- Yard machine bays, sized the same way (183) ---------------------------------

local function addBay(x, z)
    local bay = { rootNode = { x = x, z = z } }
    local nodes = {}
    bay.xmlFile = { getValue = function(_, path)
        nodes[path] = nodes[path] or { x = 0, z = 0, parent = bay.rootNode }
        return nodes[path]
    end }
    function bay:getOwnerFarmId() return 2 end
    function bay:getFarmlandId() return 1 end
    PlaceableTCYardBay.onLoad(bay)
    world:register(bay)
    table.insert(g_currentMission.placeableSystem.placeables, bay)
    return bay
end

test("a yard machine bay keeps its size in the save and the stream", function()
    setup()
    local bay = addBay(50, 0)
    PlaceableTCZone.setBounds(bay, { minX = -3, maxX = 4, minZ = -5, maxZ = 9 })
    local xmlFile = newXMLFile({})
    PlaceableTCYardBay.saveToXMLFile(bay, xmlFile, "key")
    local loaded = addBay(50, 50)
    PlaceableTCYardBay.loadFromXMLFile(loaded, xmlFile, "key")
    local stream = world:newStream()
    PlaceableTCYardBay.onWriteStream(loaded, stream)
    local streamed = addBay(20, 50)
    PlaceableTCYardBay.onReadStream(streamed, stream)
    local area = PlaceableTCYardBay.getArea(streamed)
    assertNear(area.width, 7, 0.0001)
    assertNear(area.length, 14, 0.0001)
end)

test("only the host or an admin sizes a bay, whole on its farmland", function()
    setup()
    local bay = addBay(95, 0)
    local function send(maxX)
        world.sent, world.broadcasts = {}, {}
        TCZoneEvent.newSize(bay.id, 2, { minX = -2.5, maxX = maxX, minZ = -5.5, maxZ = 5.5 }):run(world.connection)
        return world.sent[1] ~= nil and world.sent[1].reason or nil
    end
    assertEquals(send(4), "noPermission")
    world.isAdmin = true
    assertEquals(send(8), "offYard")
    assertEquals(#world.refreshed, 0)
    assertEquals(send(4), nil)
    assertEquals(#world.broadcasts, 1)
    assertEquals(world.refreshed[1], bay, "its yard's spots keep out of the new size")
    assertNear(PlaceableTCYardBay.getArea(bay).width, 6.5, 0.0001)
end)

test("the brush moves a bay's side for the host or an admin, whichever farm placed it", function()
    setup()
    local bay = addBay(50, 0)
    local brush, cursor = newBrush()
    moveTo(brush, 52.5, 0)
    assertEquals(world.edit, nil, "not theirs to size")
    world.isAdmin = true
    moveTo(brush, 52.5, 0)
    assertEquals(world.edit.zone, bay)
    brush:onButtonPrimary()
    moveTo(brush, 101, 0)
    assertEquals(cursor.errors, 1, "off the yard's farmland")
    moveTo(brush, 54, 0)
    brush:onButtonPrimary()
    assertNear(world.sent[1].bounds.maxX, 4, 0.0001)
end)

test("bays from before they could be sized keep the size they had, and sized ones theirs", function()
    setup()
    local bayKey = "p.FS25_TheContractor.tcYardBay"
    for name, size in pairs({ yardBay = { 8, 13.5 }, yardBaySmall = { 5, 11 } }) do
        local xmlFile = newXMLFile({ ["p#filename"] = "$moddir$FS25_TheContractor/xml/" .. name .. ".xml" })
        assertEquals(PlaceableSystem:loadPlaceableFromXML(xmlFile, "p"), "$moddir$FS25_TheContractor/xml/yardBay.xml")
        local bay = addBay(0, 0)
        PlaceableTCYardBay.loadFromXMLFile(bay, xmlFile, bayKey)
        local area = PlaceableTCYardBay.getArea(bay)
        assertNear(area.width, size[1], 0.0001)
        assertNear(area.length, size[2], 0.0001)
    end
    local sized = newXMLFile({ ["p#filename"] = "$moddir$FS25_TheContractor/xml/yardBay.xml", [bayKey .. "#minX"] = -3 })
    PlaceableSystem:loadPlaceableFromXML(sized, "p")
    assertEquals(sized.values[bayKey .. "#minX"], -3)
end)
