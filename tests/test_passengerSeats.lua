-- 220: passenger seats set up by the player. The vehicle side (a model's
-- key, which nodes move a seat and by how much in the vehicle's frame, an
-- added seat built from vanilla's own loaders and taken out again, vanilla's
-- stream leaving the added seat out, every vehicle of a model given its
-- setting), the setting itself (when a vehicle can be set up, what the
-- server takes, save and sync), and the editor's sums (a step, a held key,
-- the nearest vehicle).

-- Scene nodes: tables with a parent, a translation and a yaw (rotation
-- about y, enough to tell frames apart). getParent of a top node is 0, as
-- the engine's.
local function installNodes(world)
    world.deleted = {}
    local function rotate(yaw, x, z)
        return x * math.cos(yaw) + z * math.sin(yaw), -x * math.sin(yaw) + z * math.cos(yaw)
    end
    local function worldYaw(node)
        local yaw = 0
        while node ~= nil and node ~= 0 do
            yaw = yaw + (node.yaw or 0)
            node = node.parent
        end
        return yaw
    end
    function world.newNode(name, parent, x, y, z, yaw)
        local node = { name = name, t = { x or 0, y or 0, z or 0 }, yaw = yaw or 0, parent = parent or 0 }
        return node
    end
    createTransformGroup = function(name) return world.newNode(name) end
    createCamera = function(name) local node = world.newNode(name); node.isCamera = true; return node end
    link = function(parent, node) node.parent = parent end
    getParent = function(node) return node.parent or 0 end
    setTranslation = function(node, x, y, z) node.t = { x, y, z } end
    getTranslation = function(node) return node.t[1], node.t[2], node.t[3] end
    setRotation = function(node, rx, ry, rz) node.yaw = ry end
    getRotation = function(node) return 0, node.yaw, 0 end
    delete = function(node) table.insert(world.deleted, node) end
    getWorldTranslation = function(node)
        local x, y, z = 0, 0, 0
        while node ~= nil and node ~= 0 do
            local rx, rz = rotate(-(node.yaw or 0), x, z)
            x, y, z = rx + node.t[1], y + node.t[2], rz + node.t[3]
            node = node.parent
        end
        return x, y, z
    end
    localDirectionToWorld = function(node, x, y, z)
        local wx, wz = rotate(-worldYaw(node), x, z)
        return wx, y, wz
    end
    worldDirectionToLocal = function(node, x, y, z)
        local lx, lz = rotate(worldYaw(node), x, z)
        return lx, y, lz
    end
end

local function setup()
    local world = stubs.install()
    installNodes(world)
    TheContractorJob = { STATE = { ALLOCATED = "allocated", IN_PROGRESS = "in_progress", COOLDOWN = "cooldown" } }
    HumanModelLoadingState = { OK = 1 }
    VehiclePropertyState = { OWNED = 1, LEASED = 2, MISSION = 3 }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    Vehicle = { xmlSchema = { name = "vehicle" } }
    TheContractor = { SaveKey = "TheContractor" }
    User = {
        streamWriteUserId = function(streamId, userId) streamWriteInt32(streamId, userId) end,
        streamReadUserId = function(streamId) return streamReadInt32(streamId) end,
    }

    -- Vanilla's loaders: each checks the seat xml names nodes the vehicle's
    -- mappings have while it loads, and records what it loaded.
    world.loads = {}
    XMLFile = {
        new = function(objectName, filename, handle, schema)
            local file = { handle = handle, schema = schema }
            function file:delete() world.xmlDeleted = (world.xmlDeleted or 0) + 1 end
            return file
        end,
    }
    loadXMLFileFromMemory = function(name, text) return { text = text } end
    local function namesIn(text)
        local names = {}
        for name in string.gmatch(text, "[nN]ode=\"([%w_]+)\"") do
            table.insert(names, name)
        end
        return names
    end
    local function checkMappings(vehicle, xmlFile)
        for _, name in ipairs(namesIn(xmlFile.handle.text)) do
            local mapping = vehicle.i3dMappings[name]
            assertTrue(mapping ~= nil and mapping.nodeId ~= nil, "the seat xml's node " .. name .. " is mapped")
        end
    end
    VehicleCamera = {
        new = function(vehicle)
            local camera = { vehicle = vehicle }
            function camera:loadFromXML(xmlFile, key)
                checkMappings(self.vehicle, xmlFile)
                table.insert(world.loads, key)
                self.cameraNode = self.vehicle.i3dMappings.tcSeatCamera.nodeId
                return true
            end
            function camera:delete() self.isDeleted = true end
            return camera
        end,
    }
    VehicleCharacter = {
        new = function(vehicle)
            local character = { vehicle = vehicle }
            function character:load(xmlFile, key)
                checkMappings(self.vehicle, xmlFile)
                table.insert(world.loads, key)
                self.characterNode = self.vehicle.i3dMappings.tcSeatSkin.nodeId
                self.ikChainTargets = {
                    leftArm = { targetNode = self.vehicle.i3dMappings.tcSeatLeftHand.nodeId },
                    rightArm = { targetNode = self.vehicle.i3dMappings.tcSeatRightHand.nodeId },
                    leftFoot = { targetNode = self.vehicle.i3dMappings.tcSeatLeftFoot.nodeId },
                    rightFoot = { targetNode = self.vehicle.i3dMappings.tcSeatRightFoot.nodeId },
                }
                return true
            end
            function character:delete() self.isDeleted = true end
            return character
        end,
    }

    -- What SeatSetup's checks read, faked.
    world.locked = {}
    world.passengers = {}
    TCVehicleLock = { isLocked = function(vehicle) return world.locked[vehicle] == true end }
    TCRideAlong = { hasPassenger = function(vehicle) return world.passengers[vehicle] == true end }
    world.jobsByFarm = { [1] = {} }
    world.cooldown = {}
    world.parking = {}
    world.stolen = {}
    g_currentMission.TheContractor.Jobs = { jobsByFarm = world.jobsByFarm }
    g_currentMission.TheContractor.Cooldown = {
        isVehicleInCooldown = function(_, vehicleId) return world.cooldown[vehicleId] == true end,
    }
    g_currentMission.TheContractor.Parking = {
        isPending = function(_, vehicleId) return world.parking[vehicleId] == true end,
    }
    g_currentMission.TheContractor.Theft = {
        isStolen = function(_, vehicleId) return world.stolen[vehicleId] == true end,
    }
    world.broadcasts = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.broadcasts, event) end }

    -- Vanilla's own passenger spec: its stream writes a flag a seat.
    EnterablePassenger = {
        onLoad = function(vehicle) end,
        onWriteStream = function(vehicle, streamId)
            for _, seat in ipairs(vehicle.spec_enterablePassenger.passengerSeats) do
                streamWriteBool(streamId, seat.isUsed)
            end
        end,
        onReadStream = function(vehicle, streamId)
            world.readSeats = 0
            for _ = 1, #vehicle.spec_enterablePassenger.passengerSeats do
                streamReadBool(streamId)
                world.readSeats = world.readSeats + 1
            end
        end,
    }

    world:load("src/util/TCEquipmentVisibility.lua")
    world:load("src/util/TCPassengerSeats.lua")
    world:load("src/business/SeatSetup.lua")
    world:load("src/events/TCSeatSetupEvent.lua")
    world:load("src/util/TCSeatEditor.lua")
    g_currentMission.TheContractor.SeatSetup = TheContractorSeatSetup.new()
    return world
end

-- A vehicle: def { file, seats (vanilla seats, each a character node and
-- a hand target under a seat node), driver (has a driver's character node),
-- farmId, propertyState, yaw }. Runs vanilla's onLoad (ours appended).
local function addVehicle(world, def)
    local rootNode = world.newNode("root", nil, 0, 0, 0, def.yaw or 0)
    local cab = world.newNode("cab", rootNode, 0, 1, 0, def.cabYaw or 0)
    local vehicle = {
        configFileName = def.file or "C:/Users/me/Documents/My Games/FarmingSimulator2025/mods/FS25_Tractor/tractor.xml",
        rootNode = rootNode,
        farmId = def.farmId or 1,
        propertyState = def.propertyState or VehiclePropertyState.OWNED,
        i3dMappings = { original = true },
        spec_enterable = { exitPoint = world.newNode("exit", rootNode), cameras = { { isInside = false } } },
    }
    if def.driver ~= false then
        vehicle.spec_enterable.vehicleCharacter = { characterNode = world.newNode("driverSkin", cab, 0.4, 0.5, 0.6) }
    end
    function vehicle:getName() return "Tractor" end
    function vehicle:getOwnerFarmId() return self.farmId end
    function vehicle:getIsControlled() return self.isControlled == true end
    function vehicle:getIsAIActive() return self.isAIActive == true end
    function vehicle:getIsSynchronized() return self.isSynchronized ~= false end
    local seats = {}
    for _ = 1, def.seats or 0 do
        local seatNode = world.newNode("seat", cab, -0.4, 0.5, 0.6)
        local skin = world.newNode("skin", seatNode, 0, 0, 0)
        local hand = world.newNode("hand", seatNode, 0.1, 0.3, 0.4)
        -- A foot target under the character node itself: moved with it.
        local foot = world.newNode("foot", skin, 0.1, -0.2, 0.5)
        table.insert(seats, { node = seatNode, isUsed = false, cameras = {}, vehicleCharacter = {
            characterNode = skin, ikChainTargets = { leftArm = { targetNode = hand }, leftFoot = { targetNode = foot } },
        } })
    end
    vehicle.spec_enterablePassenger = { passengerSeats = seats }
    world:register(vehicle)
    table.insert(g_currentMission.vehicleSystem.vehicles, vehicle)
    EnterablePassenger.onLoad(vehicle)
    return vehicle
end

local function translation(node)
    return node.t[1], node.t[2], node.t[3]
end

-- Models ------------------------------------------------------------------------------

test("a model's key is its xml path from the mod's folder or the game's data", function()
    setup()
    assertEquals(TCPassengerSeats.normalizeModelKey("C:\\Users\\me\\Documents\\My Games\\FarmingSimulator2025\\mods\\FS25_MF7400\\xml\\mf7400.xml"),
        "FS25_MF7400/xml/mf7400.xml")
    assertEquals(TCPassengerSeats.normalizeModelKey("D:/game/data/vehicles/fendt/vario700/vario700.xml"),
        "data/vehicles/fendt/vario700/vario700.xml")
    assertEquals(TCPassengerSeats.normalizeModelKey("C:/x/virtualActiveMods_abc/FS25_MF7400/mf7400.xml"),
        "FS25_MF7400/mf7400.xml")
    assertEquals(TCPassengerSeats.normalizeModelKey("D:/game/pdlc/someDlc/vehicles/a.xml"), "pdlc/someDlc/vehicles/a.xml")
    assertEquals(TCPassengerSeats.normalizeModelKey(nil), nil)
end)

-- Moving -----------------------------------------------------------------------------------

test("a seat's character and its targets move, but not a node under another moved one", function()
    local world = setup()
    local vehicle = addVehicle(world, { seats = 1 })
    local seat = vehicle.spec_enterablePassenger.passengerSeats[1]
    local nodes = TCPassengerSeats.getMovedNodes(vehicle, 1)
    assertEquals(#nodes, 2)
    local moved = {}
    for _, node in ipairs(nodes) do
        moved[node.name] = true
    end
    assertTrue(moved.skin and moved.hand, "the character node and the hand target")
    assertTrue(not moved.foot, "the foot target goes with the character node it's under")
    assertTrue(not moved.seat, "never the seat node")
    assertTrue(seat.node ~= nil)
end)

test("an offset is in the vehicle's frame, from the seat's own position", function()
    local world = setup()
    local vehicle = addVehicle(world, { seats = 1, yaw = 0.3, cabYaw = math.pi / 2 })
    local skin = vehicle.spec_enterablePassenger.passengerSeats[1].vehicleCharacter.characterNode

    -- 10 cm left and 5 down in the vehicle's frame: in a cab turned a
    -- quarter that's along the cab's z, and back in the vehicle's frame
    -- it's exactly the offset.
    TCPassengerSeats.applyOffset(vehicle, 1, { 0.1, -0.05, 0 })
    local x, y, z = translation(skin)
    assertNear(x, 0, 0.0001)
    assertNear(math.abs(z), 0.1, 0.0001)
    local wx, wy, wz = localDirectionToWorld(skin.parent, x, y, z)
    local vx, vy, vz = worldDirectionToLocal(vehicle.rootNode, wx, wy, wz)
    assertNear(vx, 0.1, 0.0001)
    assertNear(vy, -0.05, 0.0001)
    assertNear(vz, 0, 0.0001)

    -- A second offset replaces the first, it doesn't add to it.
    TCPassengerSeats.applyOffset(vehicle, 1, { 0, 0.02, 0 })
    x, y, z = translation(skin)
    assertNear(x, 0, 0.0001)
    assertNear(y, 0.02, 0.0001)
    assertNear(z, 0, 0.0001)
    assertNear(TCPassengerSeats.getOffset(vehicle, 1)[2], 0.02, 0.0001)

    -- Back to nothing is the seat's own position.
    TCPassengerSeats.applyOffset(vehicle, 1, { 0, 0, 0 })
    x, y, z = translation(skin)
    assertNear(x, 0, 0.0001)
    assertNear(y, 0, 0.0001)
    assertNear(z, 0, 0.0001)
    assertNear(TCPassengerSeats.getOffset(vehicle, 1)[2], 0, 0.0001)
end)

test("an offset is kept within reach of the seat", function()
    local world = setup()
    local vehicle = addVehicle(world, { seats = 1 })
    TCPassengerSeats.applyOffset(vehicle, 1, { 0, -2, 0.3 })
    local offset = TCPassengerSeats.getOffset(vehicle, 1)
    assertNear(offset[2], -TCPassengerSeats.MAX_OFFSET, 0.0001)
    assertNear(offset[3], 0.3, 0.0001)
    assertNear(TCPassengerSeats.clampOffset({ 0, -2, 0 }, true)[2], -TCPassengerSeats.MAX_ADDED_OFFSET, 0.0001)
end)

-- Feet --------------------------------------------------------------------------------------

-- A vanilla seat with both feet: one under the character node, one beside it.
local function addSeatWithFeet(world, def)
    def.seats = 1
    local vehicle = addVehicle(world, def)
    local seat = vehicle.spec_enterablePassenger.passengerSeats[1]
    local targets = seat.vehicleCharacter.ikChainTargets
    targets.rightFoot = { targetNode = world.newNode("rightFoot", seat.node, -0.1, -0.2, 0.5) }
    return vehicle, targets
end

test("the feet move on top of the seat's offset, whatever they're under, and go back", function()
    local world = setup()
    local vehicle, targets = addSeatWithFeet(world, { yaw = 0.3, cabYaw = math.pi / 2 })
    local function inVehicle(node)
        local x, y, z = getWorldTranslation(node)
        return { worldDirectionToLocal(vehicle.rootNode, x, y, z) }
    end
    local names = { "leftFoot", "rightFoot", "leftArm" }
    local before = {}
    for _, name in ipairs(names) do
        before[name] = inVehicle(targets[name].targetNode)
    end

    TCPassengerSeats.applyOffset(vehicle, 1, { 0.1, -0.05, 0 }, { -0.12, 0.07 })
    TCPassengerSeats.applyOffset(vehicle, 1, { 0.1, -0.05, 0 }, { -0.12, 0.07 })
    for _, name in ipairs(names) do
        local now = inVehicle(targets[name].targetNode)
        -- A vanilla seat's hands go with the seat only.
        local isFoot = name ~= "leftArm"
        assertNear(now[1] - before[name][1], 0.1, 0.0001)
        assertNear(now[2] - before[name][2], isFoot and -0.17 or -0.05, 0.0001)
        assertNear(now[3] - before[name][3], isFoot and 0.07 or 0, 0.0001)
    end
    assertNear(TCPassengerSeats.getPose(vehicle, 1)[1], -0.12, 0.0001)

    TCPassengerSeats.applyOffset(vehicle, 1, { 0, 0, 0 })
    for _, name in ipairs(names) do
        local now = inVehicle(targets[name].targetNode)
        for axis = 1, 3 do
            assertNear(now[axis], before[name][axis], 0.0001)
        end
    end
    assertEquals(TCPassengerSeats.getPose(vehicle, 1)[1], 0)
end)

test("a seat without both foot targets has no feet to move", function()
    local world = setup()
    local vehicle = addVehicle(world, { seats = 1 })
    assertTrue(not TCPassengerSeats.hasFeet(vehicle, 1))
    TCPassengerSeats.applyOffset(vehicle, 1, { 0, 0, 0 }, { 0.1, 0 })
    assertEquals(TCPassengerSeats.getPose(vehicle, 1)[1], 0)
    assertTrue(not TCPassengerSeats.canMoveFeet(vehicle, 1, 0.01, 0))
end)

test("an added seat's hands stay on its thighs as the feet move", function()
    local world = setup()
    local vehicle = addVehicle(world, {})
    TCPassengerSeats.addSeat(vehicle)
    local targets = vehicle.spec_enterablePassenger.passengerSeats[1].vehicleCharacter.ikChainTargets
    local hand = TCPassengerSeats.RIG.leftHand
    -- Feet up: the knees and hands rise. Feet down: they drop.
    TCPassengerSeats.applyOffset(vehicle, 1, { 0, 0, 0 }, { 0.2, 0 })
    assertTrue(targets.leftArm.targetNode.t[2] > hand[3] + 0.05)
    TCPassengerSeats.applyOffset(vehicle, 1, { 0, 0, 0 }, { -0.1, 0 })
    assertTrue(targets.leftArm.targetNode.t[2] < hand[3] - 0.02)
    TCPassengerSeats.applyOffset(vehicle, 1, { 0, 0, 0 }, { 0, 0 })
    assertNear(targets.leftArm.targetNode.t[2], hand[3], 0.0001)
    assertNear(targets.leftArm.targetNode.t[3], hand[4], 0.0001)

    -- Raised on top of that, both of them, and back; the feet stay.
    local foot = targets.leftFoot.targetNode.t[2]
    TCPassengerSeats.applyOffset(vehicle, 1, { 0, 0, 0 }, { 0, 0, 0.08 })
    assertNear(targets.leftArm.targetNode.t[2], hand[3] + 0.08, 0.0001)
    assertNear(targets.rightArm.targetNode.t[2], TCPassengerSeats.RIG.rightHand[3] + 0.08, 0.0001)
    assertNear(targets.leftFoot.targetNode.t[2], foot, 0.0001)
    TCPassengerSeats.applyOffset(vehicle, 1, { 0, 0, 0 })
    assertNear(targets.leftArm.targetNode.t[2], hand[3], 0.0001)

    -- The sum itself against vanilla seats' own feet and hands (up and
    -- forward from the character node): the hands about 15 cm over the thigh.
    for _, seat in ipairs({
        { -0.22, 0.56, 0.37 }, -- International CV
        { -0.44, 0.37, 0.14 }, -- Volvo VNX
        { -0.245, 0.58, 0.30 }, -- Skoda Kodiaq
        { -0.34, 0.55, 0.17 }, -- Prinoth Leitwolf
    }) do
        local up = TCPassengerSeats.getThighPoint(seat[1], seat[2])
        assertNear(seat[3] - up, 0.15, 0.06)
    end
end)

test("the feet stop where the legs can't reach, and can always come back", function()
    local world = setup()
    local vehicle = addVehicle(world, {})
    TCPassengerSeats.addSeat(vehicle)
    assertTrue(TCPassengerSeats.canMoveFeet(vehicle, 1, -0.05, 0))
    assertTrue(not TCPassengerSeats.canMoveFeet(vehicle, 1, -0.35, 0.35), "too far")
    assertTrue(not TCPassengerSeats.canMoveFeet(vehicle, 1, 0.4, -0.35), "folded up")
    TCPassengerSeats.applyOffset(vehicle, 1, { 0, 0, 0 }, { -0.35, 0.35 })
    assertTrue(TCPassengerSeats.canMoveFeet(vehicle, 1, 0.01, 0))
    assertTrue(not TCPassengerSeats.canMoveFeet(vehicle, 1, -0.01, 0))
    assertNear(TCPassengerSeats.clampPose({ -2, 0.1, 0 })[1], -TCPassengerSeats.MAX_POSE, 0.0001)
end)

-- Adding and removing -------------------------------------------------------------------

test("a seat is added to a vehicle with none, through vanilla's loaders, beside the driver", function()
    local world = setup()
    local vehicle = addVehicle(world, {})
    assertTrue(TCPassengerSeats.canAddSeat(vehicle))
    local index = TCPassengerSeats.addSeat(vehicle)
    assertEquals(index, 1)
    assertEquals(TCPassengerSeats.getAddedSeatIndex(vehicle), 1)
    assertEquals(TCPassengerSeats.getVanillaSeatCount(vehicle), 0)

    local seat = vehicle.spec_enterablePassenger.passengerSeats[1]
    assertTrue(seat.tcAdded and seat.tcRoot ~= nil)
    assertTrue(seat.vehicleCharacter ~= nil and seat.vehicleCharacter.characterNode.name == "tcSeatSkin")
    assertTrue(seat.exitPoint == vehicle.spec_enterable.exitPoint, "gets out where the driver does")
    -- The driver's outdoor camera, then its own (deleted with the vehicle).
    assertEquals(#seat.cameras, 2)
    assertTrue(seat.cameras[2].isPassengerCamera)
    assertEquals(world.loads[1], "vehicle.enterable.passengerSeats.passengerSeat(0).camera(0)")
    assertEquals(world.loads[2], "vehicle.enterable.passengerSeats.passengerSeat(0).characterNode")
    assertTrue(vehicle.i3dMappings.original, "the vehicle's own mappings are put back")
    assertEquals(world.xmlDeleted, 1)

    -- Under the driver's character node's parent, at its start beside it.
    local driverNode = vehicle.spec_enterable.vehicleCharacter.characterNode
    assertTrue(seat.tcRoot.parent == driverNode.parent)
    local x, y, z = translation(seat.tcRoot)
    assertNear(x, 0.4 + TCPassengerSeats.ADDED_START[1], 0.0001)
    assertNear(y, 0.5 + TCPassengerSeats.ADDED_START[2], 0.0001)
    assertNear(z, 0.6 + TCPassengerSeats.ADDED_START[3], 0.0001)

    -- Only one, and none where there's a seat already or no driver.
    assertEquals(TCPassengerSeats.addSeat(vehicle), nil)
    assertTrue(not TCPassengerSeats.canAddSeat(addVehicle(world, { seats = 1 })))
    assertTrue(not TCPassengerSeats.canAddSeat(addVehicle(world, { driver = false })))
end)

test("an added seat moves as one from its start", function()
    local world = setup()
    local vehicle = addVehicle(world, {})
    TCPassengerSeats.addSeat(vehicle)
    local root = vehicle.spec_enterablePassenger.passengerSeats[1].tcRoot
    local x0, y0, z0 = translation(root)
    TCPassengerSeats.applyOffset(vehicle, 1, { 0, -0.08, 0.7 })
    local x, y, z = translation(root)
    assertNear(x, x0, 0.0001)
    assertNear(y, y0 - 0.08, 0.0001)
    -- An added seat may go further from its start than a seat from its own.
    assertNear(z, z0 + 0.7, 0.0001)
    local nodes = TCPassengerSeats.getMovedNodes(vehicle, 1)
    assertEquals(#nodes, 1)
    assertTrue(nodes[1] == root)
end)

test("an added seat comes out again, but not while someone's in it", function()
    local world = setup()
    local vehicle = addVehicle(world, {})
    TCPassengerSeats.addSeat(vehicle)
    local seat = vehicle.spec_enterablePassenger.passengerSeats[1]
    seat.isUsed = true
    assertTrue(not TCPassengerSeats.removeSeat(vehicle))
    assertEquals(#vehicle.spec_enterablePassenger.passengerSeats, 1)
    seat.isUsed = false
    assertTrue(TCPassengerSeats.removeSeat(vehicle))
    assertEquals(#vehicle.spec_enterablePassenger.passengerSeats, 0)
    assertTrue(seat.vehicleCharacter.isDeleted and seat.cameras[2].isDeleted)
    assertTrue(world.deleted[1] == seat.tcRoot)
    assertTrue(not seat.cameras[1].isDeleted, "the driver's outdoor camera stays")
end)

-- The stream ---------------------------------------------------------------------------------

test("vanilla's stream leaves the added seat out, so a client without it reads in step", function()
    local world = setup()
    local server = addVehicle(world, {})
    TCPassengerSeats.addSeat(server)
    local stream = { values = {}, position = 0 }
    EnterablePassenger.onWriteStream(server, stream, nil)
    streamWriteInt32(stream, 42)
    assertEquals(#server.spec_enterablePassenger.passengerSeats, 1, "the seat's back after writing")

    -- A client that hasn't added the seat yet reads none and then our value.
    local client = addVehicle(world, {})
    EnterablePassenger.onReadStream(client, stream, nil)
    assertEquals(world.readSeats, 0)
    assertEquals(streamReadInt32(stream), 42)

    -- A vehicle with its own seats streams them all.
    local withSeats = addVehicle(world, { seats = 2 })
    local stream2 = { values = {}, position = 0 }
    EnterablePassenger.onWriteStream(withSeats, stream2, nil)
    assertEquals(#stream2.values, 2)
end)

test("a joining client is told who's in an added seat, and seats them once they're here", function()
    local world = setup()
    local vehicle = addVehicle(world, {})
    TCPassengerSeats.addSeat(vehicle)
    local seat = vehicle.spec_enterablePassenger.passengerSeats[1]
    seat.isUsed = true
    seat.userId = 7
    local stream = { values = {}, position = 0 }
    TCPassengerSeats.writeOccupants(stream)

    world.entered = {}
    g_currentMission.playerSystem = { players = {}, getPlayerByUserId = function(self, userId) return self.players[userId] end }
    TCPassengerSeats.readOccupants(stream)
    -- Not here yet: kept.
    TCPassengerSeats.seatPendingOccupants()
    assertEquals(#TCPassengerSeats.pendingOccupants, 1)
    g_currentMission.playerSystem.players[7] = {
        onEnterVehicleAsPassenger = function(_, enteredVehicle, seatIndex)
            table.insert(world.entered, { vehicle = enteredVehicle, seatIndex = seatIndex })
        end,
    }
    TCPassengerSeats.seatPendingOccupants()
    assertEquals(#TCPassengerSeats.pendingOccupants, 0)
    assertTrue(world.entered[1].vehicle == vehicle)
    assertEquals(world.entered[1].seatIndex, 1)
end)

-- A model's setting on every vehicle ----------------------------------------------------

test("every vehicle of a model gets its setting, and loses it again", function()
    local world = setup()
    local seatSetup = g_currentMission.TheContractor.SeatSetup
    local first = addVehicle(world, {})
    local second = addVehicle(world, {})
    local other = addVehicle(world, { file = "D:/game/data/vehicles/other/other.xml" })
    local modelKey = TCPassengerSeats.getModelKey(first)

    seatSetup:applySetting(modelKey, { added = true, offsets = { [1] = { 0, -0.05, 0 } } })
    TCPassengerSeats.check()
    assertTrue(TCPassengerSeats.hasAddedSeat(first) and TCPassengerSeats.hasAddedSeat(second))
    assertTrue(not TCPassengerSeats.hasAddedSeat(other))
    assertNear(TCPassengerSeats.getOffset(second, 1)[2], -0.05, 0.0001)

    -- Unchanged: nothing's done again.
    local loads = #world.loads
    TCPassengerSeats.check()
    assertEquals(#world.loads, loads)

    -- Taken away: out, but not from a vehicle someone's sitting in, which
    -- is tried again later.
    second.spec_enterablePassenger.passengerSeats[1].isUsed = true
    seatSetup:applySetting(modelKey, nil)
    TCPassengerSeats.check()
    assertTrue(not TCPassengerSeats.hasAddedSeat(first))
    assertTrue(TCPassengerSeats.hasAddedSeat(second))
    assertTrue(TCPassengerSeats.dirty)
    second.spec_enterablePassenger.passengerSeats[1].isUsed = false
    TCPassengerSeats.check()
    assertTrue(not TCPassengerSeats.hasAddedSeat(second))
end)

test("the vehicle being set up is left alone, and a client waits for a vehicle to sync", function()
    local world = setup()
    local seatSetup = g_currentMission.TheContractor.SeatSetup
    local editing = addVehicle(world, { seats = 1 })
    local modelKey = TCPassengerSeats.getModelKey(editing)
    TCPassengerSeats.editingVehicle = editing
    seatSetup:applySetting(modelKey, { added = false, offsets = { [1] = { 0, 0.1, 0 } } })
    TCPassengerSeats.check()
    assertNear(TCPassengerSeats.getOffset(editing, 1)[2], 0, 0.0001)
    TCPassengerSeats.editingVehicle = nil
    TCPassengerSeats.forget(editing)
    TCPassengerSeats.check()
    assertNear(TCPassengerSeats.getOffset(editing, 1)[2], 0.1, 0.0001)

    g_currentMission.getIsServer = function() return false end
    local streaming = addVehicle(world, { seats = 1 })
    streaming.isSynchronized = false
    TCPassengerSeats.check()
    assertNear(TCPassengerSeats.getOffset(streaming, 1)[2], 0, 0.0001)
    assertTrue(TCPassengerSeats.dirty)
    streaming.isSynchronized = true
    TCPassengerSeats.check()
    assertNear(TCPassengerSeats.getOffset(streaming, 1)[2], 0.1, 0.0001)
end)

-- When a vehicle can be set up ---------------------------------------------------------

test("a vehicle can be set up only when it's the farm's, free and has a seat or room for one", function()
    local world = setup()
    local PROBLEM = TheContractorSeatSetup.PROBLEM
    local getProblem = TheContractorSeatSetup.getProblem
    local free = addVehicle(world, {})
    assertEquals(getProblem(free, 1), nil)
    assertEquals(getProblem(addVehicle(world, { seats = 1 }), 1), nil)

    assertEquals(getProblem(addVehicle(world, { driver = false }), 1), PROBLEM.NO_SEAT)
    assertEquals(getProblem(free, 2), PROBLEM.NOT_OWN)
    assertEquals(getProblem(addVehicle(world, { propertyState = VehiclePropertyState.MISSION }), 1), PROBLEM.NOT_OWN)
    assertEquals(getProblem(addVehicle(world, { propertyState = VehiclePropertyState.LEASED }), 1), nil)

    local driven = addVehicle(world, {})
    driven.isControlled = true
    assertEquals(getProblem(driven, 1), PROBLEM.OCCUPIED)
    local ridden = addVehicle(world, { seats = 1 })
    world.passengers[ridden] = true
    assertEquals(getProblem(ridden, 1), PROBLEM.OCCUPIED)
    local aiDriven = addVehicle(world, {})
    aiDriven.isAIActive = true
    assertEquals(getProblem(aiDriven, 1), PROBLEM.AI)

    local onJob = addVehicle(world, {})
    world.jobsByFarm[1][1] = { state = TheContractorJob.STATE.ALLOCATED,
        getAllEquipmentIds = function() return { onJob.id } end }
    assertEquals(getProblem(onJob, 1), PROBLEM.ON_JOB)
    local cooling = addVehicle(world, {})
    world.cooldown[cooling.id] = true
    assertEquals(getProblem(cooling, 1), PROBLEM.ON_JOB)
    local queued = addVehicle(world, {})
    world.parking[queued.id] = true
    assertEquals(getProblem(queued, 1), PROBLEM.ON_JOB)
    local locked = addVehicle(world, {})
    world.locked[locked] = true
    assertEquals(getProblem(locked, 1), PROBLEM.LOCKED)
    local hidden = addVehicle(world, {})
    hidden.tcIsHotspotHidden = true
    assertEquals(getProblem(hidden, 1), PROBLEM.HIDDEN)
    local stolen = addVehicle(world, {})
    world.stolen[stolen.id] = true
    assertEquals(getProblem(stolen, 1), PROBLEM.STOLEN)
end)

-- What the server takes ---------------------------------------------------------------

test("the server stores a request under the vehicle's model and sends it to everyone", function()
    local world = setup()
    local seatSetup = g_currentMission.TheContractor.SeatSetup
    local vehicle = addVehicle(world, {})
    local modelKey = TCPassengerSeats.getModelKey(vehicle)

    -- Zero offsets aren't kept; clamped ones are.
    assertTrue(seatSetup:request(vehicle, 1, true, { [1] = { 0, -0.04, 3 } }))
    local setting = seatSetup:getSetting(modelKey)
    assertTrue(setting.added)
    assertNear(setting.offsets[1][2], -0.04, 0.0001)
    assertNear(setting.offsets[1][3], TCPassengerSeats.MAX_ADDED_OFFSET, 0.0001)
    assertEquals(#world.broadcasts, 1)
    assertEquals(world.broadcasts[1].modelKey, modelKey)
    assertTrue(world.broadcasts[1].setting == setting)

    -- Nothing left to keep: none.
    TCPassengerSeats.check()
    assertTrue(seatSetup:request(vehicle, 1, false, { [1] = { 0, 0, 0 } }))
    assertEquals(seatSetup:getSetting(modelKey), nil)
    assertEquals(world.broadcasts[2].setting, nil)

    -- Another farm's vehicle, or a busy one, is refused.
    assertTrue(not seatSetup:request(vehicle, 2, true, {}))
    vehicle.isAIActive = true
    assertTrue(not seatSetup:request(vehicle, 1, true, {}))
    assertEquals(#world.broadcasts, 2)
end)

test("a seat is only added to a model with none, and not taken out while someone's in one", function()
    local world = setup()
    local seatSetup = g_currentMission.TheContractor.SeatSetup
    local withSeat = addVehicle(world, { seats = 1, file = "D:/game/data/vehicles/a/a.xml" })
    seatSetup:request(withSeat, 1, true, { [1] = { 0, -0.03, 0 } })
    local setting = seatSetup:getSetting(TCPassengerSeats.getModelKey(withSeat))
    assertTrue(not setting.added, "moved, never added to")

    local first = addVehicle(world, {})
    local second = addVehicle(world, {})
    seatSetup:request(first, 1, true, {})
    TCPassengerSeats.check()
    second.spec_enterablePassenger.passengerSeats[1].isUsed = true
    local modelKey, problem = seatSetup:checkRequest(first, 1, false, {})
    assertEquals(modelKey, nil)
    assertEquals(problem, TheContractorSeatSetup.PROBLEM.ADDED_IN_USE)
    assertTrue(not seatSetup:resetModel(TCPassengerSeats.getModelKey(first)))
    second.spec_enterablePassenger.passengerSeats[1].isUsed = false
    assertTrue(seatSetup:resetModel(TCPassengerSeats.getModelKey(first)))
    assertEquals(seatSetup:getSetting(TCPassengerSeats.getModelKey(first)), nil)
end)

test("a client's request reaches the server's set-up with the player's farm", function()
    local world = setup()
    local seatSetup = g_currentMission.TheContractor.SeatSetup
    local vehicle = addVehicle(world, {})
    local request = TCSeatSetupEvent.newRequest(vehicle, true, { [1] = { 0.02, 0, 0 } })
    local stream = { values = {}, position = 0 }
    request:writeStream(stream, nil)
    local received = TCSeatSetupEvent.emptyNew()
    received:readStream(stream, nil)
    local setting = seatSetup:getSetting(TCPassengerSeats.getModelKey(vehicle))
    assertTrue(setting ~= nil and setting.added)
    assertNear(setting.offsets[1][1], 0.02, 0.0001)

    -- And the server's answer lands on a client.
    g_currentMission.getIsServer = function() return false end
    local apply = world.broadcasts[1]
    local stream2 = { values = {}, position = 0 }
    apply:writeStream(stream2, nil)
    seatSetup.models = {}
    local answer = TCSeatSetupEvent.emptyNew()
    answer:readStream(stream2, nil)
    assertTrue(seatSetup:getSetting(TCPassengerSeats.getModelKey(vehicle)).added)
end)

-- Save and sync ---------------------------------------------------------------------------

test("the set-up survives a save and a joining client", function()
    setup()
    local seatSetup = g_currentMission.TheContractor.SeatSetup
    seatSetup:applySetting("FS25_A/a.xml", { added = true, offsets = { [1] = { 0, -0.05, 0.1 } } })
    seatSetup:applySetting("data/b.xml", { added = false, offsets = { [2] = { 0.01, 0, 0 } } })
    local xmlFile = {}
    seatSetup:saveToXmlFile(xmlFile)

    local loaded = TheContractorSeatSetup.new()
    loaded:loadFromXMLFile(xmlFile)
    assertTrue(loaded:getSetting("FS25_A/a.xml").added)
    assertNear(loaded:getSetting("FS25_A/a.xml").offsets[1][3], 0.1, 0.0001)
    assertTrue(not loaded:getSetting("data/b.xml").added)
    assertNear(loaded:getSetting("data/b.xml").offsets[2][1], 0.01, 0.0001)

    local stream = { values = {}, position = 0 }
    loaded:writeInitialClientState(stream, nil)
    local client = TheContractorSeatSetup.new()
    client:readInitialClientState(stream, nil)
    assertEquals(#client:getModelKeys(), 2)
    assertNear(client:getSetting("FS25_A/a.xml").offsets[1][2], -0.05, 0.0001)
end)

test("moved feet are saved, sent and requested, with or without the seat moved", function()
    local world = setup()
    local seatSetup = g_currentMission.TheContractor.SeatSetup
    local vehicle = addVehicle(world, {})
    local modelKey = TCPassengerSeats.getModelKey(vehicle)
    local stream = { values = {}, position = 0 }
    TCSeatSetupEvent.newRequest(vehicle, true, {}, { [1] = { -0.06, 3, 0.05 } }):writeStream(stream, nil)
    TCSeatSetupEvent.emptyNew():readStream(stream, nil)
    assertNear(seatSetup:getSetting(modelKey).pose[1][1], -0.06, 0.0001)
    assertNear(seatSetup:getSetting(modelKey).pose[1][2], TCPassengerSeats.MAX_POSE, 0.0001)
    TCPassengerSeats.check()
    assertNear(TCPassengerSeats.getPose(vehicle, 1)[1], -0.06, 0.0001)

    -- Feet alone are enough to keep a model's setting.
    seatSetup:applySetting("data/b.xml", TheContractorSeatSetup.normalize(false, {}, nil, { [2] = { 0, 0.1, 0 } }))
    local xmlFile = {}
    seatSetup:saveToXmlFile(xmlFile)
    local loaded = TheContractorSeatSetup.new()
    loaded:loadFromXMLFile(xmlFile)
    assertNear(loaded:getSetting(modelKey).pose[1][1], -0.06, 0.0001)
    assertNear(loaded:getSetting(modelKey).pose[1][3], 0.05, 0.0001)
    assertNear(loaded:getSetting("data/b.xml").pose[2][2], 0.1, 0.0001)

    local stream2 = { values = {}, position = 0 }
    loaded:writeInitialClientState(stream2, nil)
    local client = TheContractorSeatSetup.new()
    client:readInitialClientState(stream2, nil)
    assertNear(client:getSetting("data/b.xml").pose[2][2], 0.1, 0.0001)
    assertNear(client:getSetting(modelKey).pose[1][3], 0.05, 0.0001)
end)

-- The editor's sums ---------------------------------------------------------------------

test("a press steps a centimetre, and holding it moves steadily after a moment", function()
    setup()
    assertNear(TCSeatEditor.getAxisMove(1, 0, 16), TCSeatEditor.STEP, 0.00001)
    assertNear(TCSeatEditor.getAxisMove(-1, 0, 16), -TCSeatEditor.STEP, 0.00001)
    assertEquals(TCSeatEditor.getAxisMove(1, 100, 16), 0)
    assertNear(TCSeatEditor.getAxisMove(1, TCSeatEditor.HOLD_DELAY + 1, 500), TCSeatEditor.HOLD_SPEED * 0.5, 0.00001)
    assertEquals(TCSeatEditor.getAxisMove(0, 0, 16), 0)

    local offset = TCSeatEditor.stepOffset({ 0, 0.49, 0 }, 2, 0.05, false)
    assertNear(offset[2], TCPassengerSeats.MAX_OFFSET, 0.00001)
    assertEquals(TCSeatEditor.toCentimetres(-0.046), -5)
    assertEquals(TCSeatEditor.toCentimetres(0.044), 4)
end)

test("the key sets up the nearest vehicle in reach that's free", function()
    local world = setup()
    local near = addVehicle(world, {})
    local nearer = addVehicle(world, {})
    local nearestBusy = addVehicle(world, {})
    nearestBusy.isAIActive = true
    local far = addVehicle(world, {})
    local distances = { [near] = 3, [nearer] = 2, [nearestBusy] = 1, [far] = 10 }
    local vehicles = g_currentMission.vehicleSystem.vehicles
    local function getDistance(vehicle) return distances[vehicle] end
    assertTrue(TCSeatEditor.findTarget(vehicles, 1, getDistance) == nearer)
    distances[nearer] = 20
    distances[near] = 20
    assertEquals(TCSeatEditor.findTarget(vehicles, 1, getDistance), nil)
end)

-- The panel -----------------------------------------------------------------------------

local function same(pixels) return pixels / 1000 end

local function buttonIds(layout)
    local ids = {}
    for _, button in ipairs(layout.buttons) do
        ids[button.id] = button
    end
    return ids
end

-- What opening the panel needs on this machine: the player on foot by the
-- vehicle, the input binding (recording the cursor) and the server link.
local function setupPanel(world)
    world.cursor = {}
    world.sent = {}
    world.warnings = {}
    InputAction = {}
    Input = { MOUSE_BUTTON_LEFT = 1, MOUSE_BUTTON_RIGHT = 3 }
    PlayerInputComponent = { INPUT_CONTEXT_NAME = "PLAYER" }
    MathUtil = { vector3Length = function(x, y, z) return math.sqrt(x * x + y * y + z * z) end }
    g_gui = { getIsGuiVisible = function() return false end }
    g_inputBinding = {
        setShowMouseCursor = function(_, isShown) table.insert(world.cursor, isShown) end,
        beginActionEventsModification = function() end,
        endActionEventsModification = function() end,
        removeActionEvent = function() end,
    }
    g_localPlayer = {
        getCurrentVehicle = function() return nil end,
        getPosition = function() return 1, 0, 1 end,
        graphicsComponent = { getStyle = function() return nil end },
    }
    g_client = { getServerConnection = function()
        return { sendEvent = function(_, event) table.insert(world.sent, event) end }
    end }
    g_currentMission.showBlinkingWarning = function(_, text) table.insert(world.warnings, text) end
end

local function centre(button)
    return button.x + button.w * 0.5, button.y + button.h * 0.5
end

test("the panel has - and + for each axis, Reset and Save, and Next and Remove only where they apply", function()
    local world = setup()
    local vehicle = addVehicle(world, { seats = 1 })
    local session = { vehicle = vehicle, seatIndex = 1, offsets = { { 0, 0.03, 0 } }, added = false }
    local layout = TCSeatEditor.getLayout(session, 0.1, 0.2, same, same)
    local ids = buttonIds(layout)
    for _, id in ipairs({ "close", "minus1", "plus1", "minus2", "plus2", "minus3", "plus3", "reset", "save" }) do
        assertTrue(ids[id] ~= nil, id)
    end
    assertTrue(ids.remove == nil and ids["next"] == nil)
    assertEquals(ids.plus2.axis, 2)
    assertEquals(ids.plus2.sign, 1)
    assertEquals(ids.minus2.sign, -1)

    -- Every button inside the panel, and found where it's drawn.
    for _, button in ipairs(layout.buttons) do
        local x, y = centre(button)
        assertTrue(TCSeatEditor.isOnPanel(layout, x, y), button.id .. " on the panel")
        assertTrue(TCSeatEditor.getButtonAt(layout, x, y) == button, button.id .. " found at its centre")
    end
    assertEquals(TCSeatEditor.getButtonAt(layout, 0, 0), nil)

    local twoSeats = addVehicle(world, { seats = 2 })
    local twoLayout = TCSeatEditor.getLayout({ vehicle = twoSeats, seatIndex = 1, offsets = {}, added = false },
        0, 0, same, same)
    assertTrue(buttonIds(twoLayout)["next"] ~= nil)

    local seatless = addVehicle(world, {})
    TCPassengerSeats.addSeat(seatless)
    local addedLayout = TCSeatEditor.getLayout({ vehicle = seatless, seatIndex = 1, offsets = {}, added = true },
        0, 0, same, same)
    assertTrue(buttonIds(addedLayout).remove ~= nil)
end)

test("the panel takes the mouse: a click steps the seat, holding moves it, the right button looks round", function()
    local world = setup()
    setupPanel(world)
    local vehicle = addVehicle(world, { seats = 1 })
    assertTrue(TCSeatEditor.open(vehicle))
    assertEquals(world.cursor[#world.cursor], true)
    assertTrue(TCSeatEditor.hasMouse())
    local session = TCSeatEditor.session
    session.layout = TCSeatEditor.getLayout(session, 0.1, 0.2, same, same)
    local ids = buttonIds(session.layout)

    -- Down on +, one frame: a centimetre up.
    local x, y = centre(ids.plus2)
    TCSeatEditor.mouseEvent(x, y, true, false, 1)
    TCSeatEditor.update(16)
    assertNear(TCPassengerSeats.getOffset(vehicle, 1)[2], 0.01, 0.0001)
    -- Held, nothing more until the delay, then steadily.
    TCSeatEditor.update(16)
    assertNear(TCPassengerSeats.getOffset(vehicle, 1)[2], 0.01, 0.0001)
    TCSeatEditor.update(TCSeatEditor.HOLD_DELAY)
    TCSeatEditor.update(500)
    assertTrue(TCPassengerSeats.getOffset(vehicle, 1)[2] > 0.04)
    TCSeatEditor.mouseEvent(x, y, false, true, 1)
    local after = TCPassengerSeats.getOffset(vehicle, 1)[2]
    TCSeatEditor.update(500)
    assertNear(TCPassengerSeats.getOffset(vehicle, 1)[2], after, 0.0001)

    -- The right button held gives the mouse back to looking.
    TCSeatEditor.mouseEvent(0.5, 0.5, true, false, 3)
    assertTrue(not TCSeatEditor.hasMouse())
    assertEquals(world.cursor[#world.cursor], false)
    TCSeatEditor.mouseEvent(0.5, 0.5, false, true, 3)
    assertTrue(TCSeatEditor.hasMouse())
    assertEquals(world.cursor[#world.cursor], true)

    -- Reset puts it back.
    x, y = centre(ids.reset)
    TCSeatEditor.mouseEvent(x, y, true, false, 1)
    TCSeatEditor.mouseEvent(x, y, false, true, 1)
    assertNear(TCPassengerSeats.getOffset(vehicle, 1)[2], 0, 0.0001)
end)

test("Save on the panel asks the server and closes, giving the mouse back", function()
    local world = setup()
    setupPanel(world)
    local vehicle = addVehicle(world, {})
    assertTrue(TCSeatEditor.open(vehicle))
    assertTrue(TCPassengerSeats.hasAddedSeat(vehicle), "added for the preview")
    local session = TCSeatEditor.session
    session.layout = TCSeatEditor.getLayout(session, 0.1, 0.2, same, same)
    local ids = buttonIds(session.layout)

    local x, y = centre(ids.minus3)
    TCSeatEditor.mouseEvent(x, y, true, false, 1)
    TCSeatEditor.update(16)
    TCSeatEditor.mouseEvent(x, y, false, true, 1)

    -- A press that ends off the button does nothing.
    x, y = centre(ids.save)
    TCSeatEditor.mouseEvent(x, y, true, false, 1)
    TCSeatEditor.mouseEvent(0, 0, false, true, 1)
    assertTrue(TCSeatEditor.session ~= nil)

    TCSeatEditor.mouseEvent(x, y, true, false, 1)
    TCSeatEditor.mouseEvent(x, y, false, true, 1)
    assertEquals(TCSeatEditor.session, nil)
    assertEquals(world.cursor[#world.cursor], false)
    assertEquals(#world.sent, 1)
    assertTrue(world.sent[1].isRequest and world.sent[1].added)
    assertNear(world.sent[1].offsets[1][3], -0.01, 0.0001)
    assertTrue(TCPassengerSeats.editingVehicle == nil)
end)

test("the panel moves the feet on a seat that has them, no further than the legs reach", function()
    local world = setup()
    setupPanel(world)
    local footless = addVehicle(world, { seats = 1 })
    local footlessLayout = TCSeatEditor.getLayout({ vehicle = footless, seatIndex = 1, offsets = {}, pose = {} },
        0, 0, same, same)
    assertTrue(buttonIds(footlessLayout).plus4 == nil and buttonIds(footlessLayout).plus6 == nil)

    local vehicle = addVehicle(world, {})
    assertTrue(TCSeatEditor.open(vehicle))
    local session = TCSeatEditor.session
    session.layout = TCSeatEditor.getLayout(session, 0.1, 0.2, same, same)
    for _, button in ipairs(session.layout.buttons) do
        local bx, by = centre(button)
        assertTrue(TCSeatEditor.isOnPanel(session.layout, bx, by), button.id .. " on the panel")
    end
    local ids = buttonIds(session.layout)
    local x, y = centre(ids.minus4)
    TCSeatEditor.mouseEvent(x, y, true, false, 1)
    TCSeatEditor.update(16)
    assertNear(TCPassengerSeats.getPose(vehicle, 1)[1], -0.01, 0.0001)
    assertNear(TCPassengerSeats.getOffset(vehicle, 1)[2], 0, 0.0001)
    TCSeatEditor.update(TCSeatEditor.HOLD_DELAY)
    for _ = 1, 100 do
        TCSeatEditor.update(100)
    end
    TCSeatEditor.mouseEvent(x, y, false, true, 1)
    local lowest = TCPassengerSeats.getPose(vehicle, 1)[1]
    assertTrue(lowest < -0.1 and lowest > -TCPassengerSeats.MAX_POSE, "stopped by the legs")

    -- The hands move whatever the legs are doing.
    x, y = centre(ids.plus6)
    TCSeatEditor.mouseEvent(x, y, true, false, 1)
    TCSeatEditor.update(16)
    TCSeatEditor.mouseEvent(x, y, false, true, 1)
    assertNear(TCPassengerSeats.getPose(vehicle, 1)[3], 0.01, 0.0001)

    TCSeatEditor.onSave()
    assertNear(world.sent[1].pose[1][1], lowest, 0.0001)
    assertNear(world.sent[1].pose[1][3], 0.01, 0.0001)
end)

test("the panel's X cancels without asking the server", function()
    local world = setup()
    setupPanel(world)
    local vehicle = addVehicle(world, {})
    assertTrue(TCSeatEditor.open(vehicle))
    local session = TCSeatEditor.session
    session.layout = TCSeatEditor.getLayout(session, 0.1, 0.2, same, same)
    local x, y = centre(buttonIds(session.layout).close)
    TCSeatEditor.mouseEvent(x, y, true, false, 1)
    TCSeatEditor.mouseEvent(x, y, false, true, 1)
    assertEquals(TCSeatEditor.session, nil)
    assertEquals(#world.sent, 0)
    -- The preview's seat comes out again on the next check.
    TCPassengerSeats.check()
    assertTrue(not TCPassengerSeats.hasAddedSeat(vehicle))
end)
