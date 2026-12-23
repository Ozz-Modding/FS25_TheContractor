-- Passenger seats as set up by the player (220): a seat added to a vehicle
-- with none of its own (at most one), and offsets on any seat's position,
-- per model (tc.SeatSetup). This is the vehicle side, on every machine:
-- building, moving and removing seats so every machine has the same ones.
--
-- An added seat is vanilla's own: we create its nodes, hand them to
-- vanilla's VehicleCharacter and VehicleCamera loaders through a small seat
-- xml naming them (a mapping that's a table, { nodeId }, is taken as the
-- node itself by I3DUtil.indexToObject), and append it to
-- spec_enterablePassenger.passengerSeats. So 217's observers, 219's ride
-- along and vanilla's enter prompt use it like any other. Its layout is the
-- International CV's front passenger seat's (hands on the thighs, feet on
-- the floor), started beside the driver's character.
--
-- Moving a seat moves its character node and its hand and foot targets
-- together (or the legs would stretch), by an offset in the vehicle's own
-- frame (x left, y up, z forward) from where they first were. A node under
-- another one moved is left to it. An added seat moves as one, its camera
-- with it. A vanilla seat's cameras stay put: VehicleCamera keeps its
-- position from load, so moving its node would be undone.
--
-- The feet can be moved on their own as well (242), as a cab's floor may be
-- nearer or further below the seat: { up, forward } on top of the seat's
-- offset. An added seat's hands follow the thighs; a vanilla seat's stay
-- where they are, as they may be holding something. Either's hands can be
-- raised or lowered on top. Together that's a seat's pose: { feetUp,
-- feetForward, handsUp }.
--
-- The stream: vanilla writes and reads one entry per seat when a vehicle
-- streams to a joining client, and a client may not have added our seat yet
-- (our state comes in its own event), so both sides leave the added seat out
-- of it. Who's sitting in an added seat goes in our initial state instead.

TCPassengerSeats = {}

-- How far an offset may go from a seat's own position, and from an added
-- seat's start.
TCPassengerSeats.MAX_OFFSET = 0.5
TCPassengerSeats.MAX_ADDED_OFFSET = 1.0
-- An added seat's start from the driver's character node, in the vehicle's
-- frame: to the driver's left, a little lower and forward, where a
-- tractor's instructor seat usually is.
TCPassengerSeats.ADDED_START = { 0.45, -0.10, 0.25 }
TCPassengerSeats.CHECK_INTERVAL = 1000
-- How far the feet and hands may go from their own place either way, and how near and
-- far from the hips they can be: past the far one the leg can't reach and
-- the ankle would stretch.
TCPassengerSeats.MAX_POSE = 0.4
TCPassengerSeats.MIN_REACH = 0.35
TCPassengerSeats.MAX_REACH = 0.80
-- A seated character's legs, in metres: how far the hips are above the
-- character node, a thigh's (and a shin's) length, and how far along the
-- thigh the hands rest. Fitted to vanilla's own passenger seats, whose hands
-- all sit about 15 cm above the line this gives.
TCPassengerSeats.HIP_HEIGHT = 0.07
TCPassengerSeats.LEG_SEGMENT = 0.43
TCPassengerSeats.HAND_ON_THIGH = 0.9

-- The added seat's nodes under its own seat node: { name, x, y, z, rx,
-- ry, rz } (rotations in degrees), from the CV's passengerSeatFrontRight.
TCPassengerSeats.RIG = {
    skin = { "tcSeatSkin", 0, -0.027, -0.060, -5, 0, 0 },
    leftHand = { "tcSeatLeftHand", 0.107, 0.341, 0.372, 0, -90, 0 },
    rightHand = { "tcSeatRightHand", -0.156, 0.342, 0.342, 0, 90, 0 },
    leftFoot = { "tcSeatLeftFoot", 0.087, -0.243, 0.505, 0, 10, 0 },
    rightFoot = { "tcSeatRightFoot", -0.156, -0.243, 0.502, 0, -10, 0 },
    camera = { "tcSeatCamera", 0, 0.766, -0.053, -15, 180, 0 },
}
TCPassengerSeats.CAMERA_FOV = 75
TCPassengerSeats.SEAT_NODE_NAME = "tcSeat"

local SEAT_KEY = "vehicle.enterable.passengerSeats.passengerSeat(0)"
-- Vanilla's own paths (Vehicle.xmlSchema has them registered), naming the
-- nodes TCPassengerSeats.addSeat makes.
TCPassengerSeats.SEAT_XML = [[<?xml version="1.0" encoding="utf-8" standalone="no" ?>
<vehicle>
    <enterable>
        <passengerSeats>
            <passengerSeat node="tcSeat">
                <camera node="tcSeatCamera" rotatable="true" limit="true" rotMinX="-1.1" rotMaxX="0.4" transMin="0" transMax="0" useMirror="true" isInside="true" positionSmoothingParameter="0"/>
                <characterNode node="tcSeatSkin" cameraMinDistance="0.5">
                    <target ikChain="leftArm" targetNode="tcSeatLeftHand" poseId="flatFingers"/>
                    <target ikChain="rightArm" targetNode="tcSeatRightHand" poseId="flatFingers"/>
                    <target ikChain="leftFoot" targetNode="tcSeatLeftFoot"/>
                    <target ikChain="rightFoot" targetNode="tcSeatRightFoot"/>
                </characterNode>
            </passengerSeat>
        </passengerSeats>
    </enterable>
</vehicle>]]

local ZERO = { 0, 0, 0 }
-- What a vehicle with no setting has applied (spec.tcAppliedSetting).
local NONE = {}

TCPassengerSeats.checkTimer = 0
-- Something may need applying: a vehicle loaded or a setting changed.
TCPassengerSeats.dirty = true
-- A joining client: who's in which vehicle's added seat, from the server,
-- until the vehicle and player are here ({ vehicleId, userId }).
TCPassengerSeats.pendingOccupants = {}
-- The vehicle the local player's setting up (TCSeatEditor), left alone by
-- the check until they're done.
TCPassengerSeats.editingVehicle = nil

-- Models ------------------------------------------------------------------------------

-- A vehicle xml's path, the same on every machine and across saves: a mod's
-- from its own folder or zip name, the game's from data/ (as
-- FS25_UniversalCropSensors keys its presets).
function TCPassengerSeats.normalizeModelKey(filename)
    if filename == nil or filename == "" then
        return nil
    end
    local path = string.gsub(filename, "\\", "/")
    local lower = string.lower(path)
    local _, modsEnd = string.find(lower, "/mods/", 1, true)
    if modsEnd ~= nil then
        return string.sub(path, modsEnd + 1)
    end
    local _, virtualEnd = string.find(lower, "virtualactivemods_[^/]+/")
    if virtualEnd ~= nil then
        return string.sub(path, virtualEnd + 1)
    end
    local pdlcStart = string.find(lower, "pdlc/", 1, true)
    if pdlcStart ~= nil then
        return string.sub(path, pdlcStart)
    end
    local dataStart = string.find(lower, "data/", 1, true)
    if dataStart ~= nil then
        return string.sub(path, dataStart)
    end
    return path
end

function TCPassengerSeats.getModelKey(vehicle)
    return vehicle ~= nil and TCPassengerSeats.normalizeModelKey(vehicle.configFileName) or nil
end

-- Seats ----------------------------------------------------------------------------------

local function getSpec(vehicle)
    return vehicle ~= nil and vehicle.spec_enterablePassenger or nil
end

local function getSeats(vehicle)
    local spec = getSpec(vehicle)
    return spec ~= nil and spec.passengerSeats or nil
end

-- How many seats the vehicle's own xml gave it.
function TCPassengerSeats.getVanillaSeatCount(vehicle)
    local spec = getSpec(vehicle)
    if spec == nil or spec.passengerSeats == nil then
        return 0
    end
    if spec.tcVanillaSeatCount ~= nil then
        return spec.tcVanillaSeatCount
    end
    return #spec.passengerSeats
end

-- The added seat's index, or nil.
function TCPassengerSeats.getAddedSeatIndex(vehicle)
    local seats = getSeats(vehicle)
    if seats == nil then
        return nil
    end
    local index = TCPassengerSeats.getVanillaSeatCount(vehicle) + 1
    local seat = seats[index]
    if seat ~= nil and seat.tcAdded then
        return index
    end
    return nil
end

function TCPassengerSeats.hasAddedSeat(vehicle)
    return TCPassengerSeats.getAddedSeatIndex(vehicle) ~= nil
end

-- The driver's character node, an added seat's anchor.
local function getDriverCharacterNode(vehicle)
    local enterable = vehicle ~= nil and vehicle.spec_enterable or nil
    local character = enterable ~= nil and enterable.vehicleCharacter or nil
    return character ~= nil and character.characterNode or nil
end

-- Whether a seat can be added: the passenger spec, no seat of its own and
-- a driver's character node to start it beside.
function TCPassengerSeats.canAddSeat(vehicle)
    return getSeats(vehicle) ~= nil and TCPassengerSeats.getVanillaSeatCount(vehicle) == 0 and
        getDriverCharacterNode(vehicle) ~= nil
end

-- How many seats there are to set up (its own, or the added one).
function TCPassengerSeats.getSeatCount(vehicle)
    local seats = getSeats(vehicle)
    return seats ~= nil and #seats or 0
end

function TCPassengerSeats.isSeatUsed(vehicle, seatIndex)
    local seats = getSeats(vehicle)
    local seat = seats ~= nil and seats[seatIndex] or nil
    return seat ~= nil and seat.isUsed == true
end

-- Moving ----------------------------------------------------------------------------------

local function isUnder(node, ancestor)
    local parent = getParent(node)
    while parent ~= nil and parent ~= 0 do
        if parent == ancestor then
            return true
        end
        parent = getParent(parent)
    end
    return false
end

-- The nodes that move a seat: an added seat's own node, else the character
-- node and its IK targets, leaving out any under another of them.
function TCPassengerSeats.getMovedNodes(vehicle, seatIndex)
    local seats = getSeats(vehicle)
    local seat = seats ~= nil and seats[seatIndex] or nil
    if seat == nil then
        return {}
    end
    if seat.tcRoot ~= nil then
        return { seat.tcRoot }
    end
    local character = seat.vehicleCharacter
    if character == nil or character.characterNode == nil then
        return {}
    end

    local candidates = { character.characterNode }
    local seen = { [character.characterNode] = true }
    local targetNodes = {}
    for _, target in pairs(character.ikChainTargets or {}) do
        if target.targetNode ~= nil and not seen[target.targetNode] then
            seen[target.targetNode] = true
            table.insert(targetNodes, target.targetNode)
        end
    end
    -- pairs gives no order: sort by the chain's node so every machine moves
    -- them the same way (the result's the same either way).
    table.sort(targetNodes, function(a, b) return tostring(a) < tostring(b) end)
    for _, node in ipairs(targetNodes) do
        table.insert(candidates, node)
    end

    local nodes = {}
    for _, node in ipairs(candidates) do
        local underAnother = false
        for _, other in ipairs(candidates) do
            if other ~= node and isUnder(node, other) then
                underAnother = true
                break
            end
        end
        if not underAnother then
            table.insert(nodes, node)
        end
    end
    return nodes
end

-- An offset kept within reach of the seat's own position.
function TCPassengerSeats.clampOffset(offset, isAdded)
    local limit = isAdded and TCPassengerSeats.MAX_ADDED_OFFSET or TCPassengerSeats.MAX_OFFSET
    local clamped = {}
    for axis = 1, 3 do
        local value = tonumber(offset ~= nil and offset[axis] or 0) or 0
        clamped[axis] = math.max(-limit, math.min(limit, value))
    end
    return clamped
end

function TCPassengerSeats.getOffset(vehicle, seatIndex)
    local seats = getSeats(vehicle)
    local seat = seats ~= nil and seats[seatIndex] or nil
    local offset = seat ~= nil and seat.tcOffset or nil
    if offset == nil then
        return { 0, 0, 0 }
    end
    return { offset[1], offset[2], offset[3] }
end

-- Feet ------------------------------------------------------------------------------------

local function getTargetNode(seat, chain)
    local character = seat ~= nil and seat.vehicleCharacter or nil
    local target = character ~= nil and character.ikChainTargets ~= nil and character.ikChainTargets[chain] or nil
    return target ~= nil and target.targetNode or nil
end

-- Whether a seat's feet can be moved: it has a target for each.
function TCPassengerSeats.hasFeet(vehicle, seatIndex)
    local seats = getSeats(vehicle)
    local seat = seats ~= nil and seats[seatIndex] or nil
    return getTargetNode(seat, "leftFoot") ~= nil and getTargetNode(seat, "rightFoot") ~= nil
end

-- Whether a seat's hands can be moved: it has a target for each.
function TCPassengerSeats.hasHands(vehicle, seatIndex)
    local seats = getSeats(vehicle)
    local seat = seats ~= nil and seats[seatIndex] or nil
    return getTargetNode(seat, "leftArm") ~= nil and getTargetNode(seat, "rightArm") ~= nil
end

-- A pose ({ feetUp, feetForward, handsUp }) kept within the limit.
function TCPassengerSeats.clampPose(pose)
    local limit = TCPassengerSeats.MAX_POSE
    local clamped = {}
    for axis = 1, 3 do
        local value = tonumber(pose ~= nil and pose[axis] or 0) or 0
        clamped[axis] = math.max(-limit, math.min(limit, value))
    end
    return clamped
end

function TCPassengerSeats.getPose(vehicle, seatIndex)
    local seats = getSeats(vehicle)
    local seat = seats ~= nil and seats[seatIndex] or nil
    local pose = seat ~= nil and seat.tcPose or nil
    if pose == nil then
        return { 0, 0, 0 }
    end
    return { pose[1], pose[2], pose[3] }
end

-- How far outside a leg's reach a foot is, sideways and up from the
-- character node (0: within it).
local function getReachError(side, up, forward)
    local hipUp = up - TCPassengerSeats.HIP_HEIGHT
    local distance = math.sqrt(side * side + hipUp * hipUp + forward * forward)
    return math.max(TCPassengerSeats.MIN_REACH - distance, distance - TCPassengerSeats.MAX_REACH, 0)
end

-- Whether both legs reach if the feet, where they are now, move by up and
-- forward (vehicle frame). A seat whose own feet are outside our limits may
-- still have them moved back towards them.
function TCPassengerSeats.canMoveFeet(vehicle, seatIndex, up, forward)
    if not TCPassengerSeats.hasFeet(vehicle, seatIndex) then
        return false
    end
    local seat = getSeats(vehicle)[seatIndex]
    local cx, cy, cz = getWorldTranslation(seat.vehicleCharacter.characterNode)
    for _, chain in ipairs({ "leftFoot", "rightFoot" }) do
        local fx, fy, fz = getWorldTranslation(getTargetNode(seat, chain))
        local x, y, z = worldDirectionToLocal(vehicle.rootNode, fx - cx, fy - cy, fz - cz)
        local problem = getReachError(x, y + up, z + forward)
        if problem > 0 and problem >= getReachError(x, y, z) then
            return false
        end
    end
    return true
end

-- Where the hands rest on the thighs with the feet at up, forward from the
-- character node: the knee bends up and forward of the line from hip to
-- foot. Returns up, forward.
function TCPassengerSeats.getThighPoint(up, forward)
    local hip, segment = TCPassengerSeats.HIP_HEIGHT, TCPassengerSeats.LEG_SEGMENT
    local down = hip - up
    local distance = math.max(math.sqrt(down * down + forward * forward), 0.01)
    local bend = math.sqrt(math.max(segment * segment - distance * distance * 0.25, 0))
    local kneeUp = hip - down * 0.5 + bend * forward / distance
    local kneeForward = forward * 0.5 + bend * down / distance
    local along = TCPassengerSeats.HAND_ON_THIGH
    return hip + (kneeUp - hip) * along, kneeForward * along
end

-- How far an added seat's hands move (up, forward) to stay on the thighs
-- with its feet moved.
function TCPassengerSeats.getHandShift(pose)
    local rig = TCPassengerSeats.RIG
    local up, forward = rig.leftFoot[3] - rig.skin[3], rig.leftFoot[4] - rig.skin[4]
    local fromUp, fromForward = TCPassengerSeats.getThighPoint(up, forward)
    local toUp, toForward = TCPassengerSeats.getThighPoint(up + pose[1], forward + pose[2])
    return toUp - fromUp, toForward - fromForward
end

-- The seat's character redone after its nodes moved, if one's loaded.
local function refreshCharacter(seat)
    local character = seat.vehicleCharacter
    if character == nil or character.playerModel == nil or not character.playerModel.isLoaded then
        return
    end
    if character.setDirty ~= nil then
        character:setDirty(true)
    end
    if character.updateIKChains ~= nil then
        character:updateIKChains()
    end
end

-- Puts a seat at its own position plus offset (vehicle frame, metres), its
-- feet and hands moved by pose ({ feetUp, feetForward, handsUp }, nil for
-- none) on top.
function TCPassengerSeats.applyOffset(vehicle, seatIndex, offset, pose)
    local seats = getSeats(vehicle)
    local seat = seats ~= nil and seats[seatIndex] or nil
    if seat == nil then
        return
    end
    offset = TCPassengerSeats.clampOffset(offset, seat.tcAdded == true)
    pose = TCPassengerSeats.clampPose(pose)
    if not TCPassengerSeats.hasFeet(vehicle, seatIndex) then
        pose[1], pose[2] = 0, 0
    end
    if not TCPassengerSeats.hasHands(vehicle, seatIndex) then
        pose[3] = 0
    end
    local isZero = offset[1] == 0 and offset[2] == 0 and offset[3] == 0
    local isPoseZero = pose[1] == 0 and pose[2] == 0 and pose[3] == 0
    if isZero and isPoseZero and seat.tcOriginals == nil then
        return
    end

    -- How far each node goes in the vehicle's frame. The feet and hands may
    -- move with the seat as well, themselves or by a node they're under.
    local shifts = {}
    local function addShift(node, x, y, z)
        local shift = shifts[node] or { 0, 0, 0 }
        shifts[node] = { shift[1] + x, shift[2] + y, shift[3] + z }
    end
    for _, node in ipairs(TCPassengerSeats.getMovedNodes(vehicle, seatIndex)) do
        addShift(node, offset[1], offset[2], offset[3])
    end
    if TCPassengerSeats.hasFeet(vehicle, seatIndex) then
        addShift(getTargetNode(seat, "leftFoot"), 0, pose[1], pose[2])
        addShift(getTargetNode(seat, "rightFoot"), 0, pose[1], pose[2])
        if seat.tcAdded then
            local up, forward = TCPassengerSeats.getHandShift(pose)
            for _, chain in ipairs({ "leftArm", "rightArm" }) do
                local node = getTargetNode(seat, chain)
                if node ~= nil then
                    addShift(node, 0, up, forward)
                end
            end
        end
    end

    if pose[3] ~= 0 then
        addShift(getTargetNode(seat, "leftArm"), 0, pose[3], 0)
        addShift(getTargetNode(seat, "rightArm"), 0, pose[3], 0)
    end

    seat.tcOriginals = seat.tcOriginals or {}
    for node, shift in pairs(shifts) do
        local original = seat.tcOriginals[node]
        if original == nil then
            local x, y, z = getTranslation(node)
            original = { x, y, z }
            seat.tcOriginals[node] = original
        end
        local wx, wy, wz = localDirectionToWorld(vehicle.rootNode, shift[1], shift[2], shift[3])
        local dx, dy, dz = worldDirectionToLocal(getParent(node), wx, wy, wz)
        setTranslation(node, original[1] + dx, original[2] + dy, original[3] + dz)
    end
    seat.tcOffset = not isZero and offset or nil
    seat.tcPose = not isPoseZero and pose or nil
    refreshCharacter(seat)
end

-- Adding and removing ---------------------------------------------------------------

local function createRigNode(def, parent, isCamera)
    local node
    if isCamera then
        node = createCamera(def[1], math.rad(TCPassengerSeats.CAMERA_FOV), 0.1, 5000)
    else
        node = createTransformGroup(def[1])
    end
    link(parent, node)
    setTranslation(node, def[2], def[3], def[4])
    setRotation(node, math.rad(def[5]), math.rad(def[6]), math.rad(def[7]))
    return node
end

-- Builds the added seat's nodes beside the driver's character: its seat
-- node, under the driver's character node's parent (so it rides with a
-- sprung cab), and the rig under it. Returns the seat node and the name ->
-- { nodeId } mappings the seat xml names them by.
function TCPassengerSeats.buildRig(vehicle)
    local driverNode = getDriverCharacterNode(vehicle)
    local parent = getParent(driverNode)
    local root = createTransformGroup(TCPassengerSeats.SEAT_NODE_NAME)
    link(parent, root)
    local x, y, z = getTranslation(driverNode)
    local start = TCPassengerSeats.ADDED_START
    local wx, wy, wz = localDirectionToWorld(vehicle.rootNode, start[1], start[2], start[3])
    local dx, dy, dz = worldDirectionToLocal(parent, wx, wy, wz)
    setTranslation(root, x + dx, y + dy, z + dz)
    setRotation(root, getRotation(driverNode))

    local mappings = { [TCPassengerSeats.SEAT_NODE_NAME] = { nodeId = root, rootNode = vehicle.rootNode } }
    for key, def in pairs(TCPassengerSeats.RIG) do
        local node = createRigNode(def, root, key == "camera")
        mappings[def[1]] = { nodeId = node, rootNode = vehicle.rootNode }
    end
    return root, mappings
end

-- Adds the seat, as vanilla's onLoad builds one from xml. Returns its
-- index, or nil.
function TCPassengerSeats.addSeat(vehicle)
    if not TCPassengerSeats.canAddSeat(vehicle) or TCPassengerSeats.hasAddedSeat(vehicle) then
        return nil
    end
    local spec = getSpec(vehicle)
    local handle = loadXMLFileFromMemory("tcPassengerSeat", TCPassengerSeats.SEAT_XML)
    if handle == nil or handle == 0 then
        TCLog.warning("TheContractor: couldn't build a passenger seat for '%s'", tostring(vehicle.configFileName))
        return nil
    end
    local xmlFile = XMLFile.new("tcPassengerSeat", "", handle, Vehicle.xmlSchema)

    local root, mappings = TCPassengerSeats.buildRig(vehicle)
    local seat = { node = root, exitPoint = vehicle.spec_enterable.exitPoint, cameras = {}, camIndex = 1,
        nicknameOffset = 1.5, isUsed = false, playerStyle = nil, lastUserId = nil, userId = nil,
        tcAdded = true, tcRoot = root }

    -- Vanilla's loaders look nodes up in the vehicle's own mappings.
    local vehicleMappings = vehicle.i3dMappings
    vehicle.i3dMappings = mappings

    local outdoorCameras = vehicle.spec_enterable.cameras
    if outdoorCameras ~= nil and outdoorCameras[1] ~= nil and not outdoorCameras[1].isInside then
        table.insert(seat.cameras, outdoorCameras[1])
    end
    local camera = VehicleCamera.new(vehicle)
    if camera:loadFromXML(xmlFile, SEAT_KEY .. ".camera(0)", nil, 1) then
        camera.isPassengerCamera = true
        table.insert(seat.cameras, camera)
    end
    seat.vehicleCharacter = VehicleCharacter.new(vehicle)
    if seat.vehicleCharacter ~= nil and not seat.vehicleCharacter:load(xmlFile, SEAT_KEY .. ".characterNode") then
        seat.vehicleCharacter = nil
    end

    vehicle.i3dMappings = vehicleMappings
    xmlFile:delete()

    seat.tcOriginals = { [root] = { getTranslation(root) } }
    table.insert(spec.passengerSeats, seat)
    TCLog.info("TheContractor: added a passenger seat to '%s'", vehicle:getName())
    return #spec.passengerSeats
end

-- Takes the added seat out again. False while someone's in it.
function TCPassengerSeats.removeSeat(vehicle)
    local index = TCPassengerSeats.getAddedSeatIndex(vehicle)
    if index == nil then
        return true
    end
    local seats = getSeats(vehicle)
    local seat = seats[index]
    if seat.isUsed then
        return false
    end
    for _, camera in ipairs(seat.cameras) do
        if camera.isPassengerCamera then
            camera:delete()
        end
    end
    if seat.vehicleCharacter ~= nil then
        seat.vehicleCharacter:delete()
    end
    delete(seat.tcRoot)
    table.remove(seats, index)
    TCLog.info("TheContractor: took the added passenger seat out of '%s'", vehicle:getName())
    return true
end

-- Applying a model's setting ---------------------------------------------------------

-- Gives the vehicle the setting ({ added, offsets = { [seatIndex] =
-- {x, y, z} }, pose = { [seatIndex] = {feetUp, feetForward, handsUp} } }, or nil for none):
-- adds or removes the seat and puts every seat where it says. False if it couldn't (the added seat's in use).
function TCPassengerSeats.applySetting(vehicle, setting)
    if getSeats(vehicle) == nil then
        return true
    end
    local wantAdded = setting ~= nil and setting.added == true and TCPassengerSeats.canAddSeat(vehicle)
    local hasAdded = TCPassengerSeats.hasAddedSeat(vehicle)
    if wantAdded and not hasAdded then
        TCPassengerSeats.addSeat(vehicle)
    elseif not wantAdded and hasAdded and not TCPassengerSeats.removeSeat(vehicle) then
        return false
    end
    local offsets = setting ~= nil and setting.offsets or {}
    local pose = setting ~= nil and setting.pose or {}
    for seatIndex = 1, TCPassengerSeats.getSeatCount(vehicle) do
        TCPassengerSeats.applyOffset(vehicle, seatIndex, offsets[seatIndex] or ZERO, pose[seatIndex])
    end
    return true
end

-- Every vehicle of the model gets its setting again (a change, a load).
function TCPassengerSeats.markDirty()
    TCPassengerSeats.dirty = true
    TCPassengerSeats.checkTimer = 0
end

-- Whether a vehicle's ready to be given its setting here: a client waits
-- until it's synchronised.
local function isReady(vehicle)
    if vehicle.isDeleted then
        return false
    end
    if g_currentMission:getIsServer() then
        return true
    end
    return vehicle.getIsSynchronized == nil or vehicle:getIsSynchronized()
end

-- Gives every vehicle whose model's setting has changed the new one.
function TCPassengerSeats.check()
    local tc = g_currentMission.TheContractor
    local seatSetup = tc ~= nil and tc.SeatSetup or nil
    if seatSetup == nil or g_currentMission.vehicleSystem == nil then
        return
    end
    TCPassengerSeats.dirty = false
    for _, vehicle in ipairs(g_currentMission.vehicleSystem.vehicles) do
        local spec = getSpec(vehicle)
        if spec ~= nil and spec.passengerSeats ~= nil and vehicle ~= TCPassengerSeats.editingVehicle then
            local setting = seatSetup:getSetting(TCPassengerSeats.getModelKey(vehicle)) or NONE
            if spec.tcAppliedSetting ~= setting then
                if not isReady(vehicle) then
                    TCPassengerSeats.dirty = true
                elseif TCPassengerSeats.applySetting(vehicle, setting ~= NONE and setting or nil) then
                    spec.tcAppliedSetting = setting
                else
                    TCPassengerSeats.dirty = true
                end
            end
        end
    end
end

-- The vehicle is given its saved setting again on the next check (the
-- editor's done with it).
function TCPassengerSeats.forget(vehicle)
    local spec = getSpec(vehicle)
    if spec ~= nil then
        spec.tcAppliedSetting = nil
    end
    TCPassengerSeats.markDirty()
end

function TCPassengerSeats.update(dt)
    if #TCPassengerSeats.pendingOccupants > 0 then
        TCPassengerSeats.seatPendingOccupants()
    end
    if not TCPassengerSeats.dirty then
        return
    end
    TCPassengerSeats.checkTimer = TCPassengerSeats.checkTimer - dt
    if TCPassengerSeats.checkTimer > 0 then
        return
    end
    TCPassengerSeats.checkTimer = TCPassengerSeats.CHECK_INTERVAL
    TCPassengerSeats.check()
end

function TCPassengerSeats.reset()
    TCPassengerSeats.dirty = true
    TCPassengerSeats.checkTimer = 0
    TCPassengerSeats.pendingOccupants = {}
    TCPassengerSeats.editingVehicle = nil
end

-- Who's in an added seat (a joining client) -----------------------------------------

-- Server: every added seat someone's sitting in.
function TCPassengerSeats.writeOccupants(streamId)
    local occupants = {}
    local vehicles = g_currentMission.vehicleSystem ~= nil and g_currentMission.vehicleSystem.vehicles or {}
    for _, vehicle in ipairs(vehicles) do
        local index = TCPassengerSeats.getAddedSeatIndex(vehicle)
        local seat = index ~= nil and vehicle.spec_enterablePassenger.passengerSeats[index] or nil
        local vehicleId = NetworkUtil.getObjectId(vehicle)
        if seat ~= nil and seat.isUsed and seat.userId ~= nil and vehicleId ~= nil then
            table.insert(occupants, { vehicleId = vehicleId, userId = seat.userId })
        end
    end
    streamWriteInt32(streamId, #occupants)
    for _, occupant in ipairs(occupants) do
        streamWriteInt32(streamId, occupant.vehicleId)
        User.streamWriteUserId(streamId, occupant.userId)
    end
end

function TCPassengerSeats.readOccupants(streamId)
    local count = streamReadInt32(streamId)
    for _ = 1, count do
        local vehicleId = streamReadInt32(streamId)
        local userId = User.streamReadUserId(streamId)
        table.insert(TCPassengerSeats.pendingOccupants, { vehicleId = vehicleId, userId = userId })
    end
end

-- Seats each pending occupant once their vehicle (with its added seat) and
-- player are here, as vanilla's onReadStream does for its own seats.
function TCPassengerSeats.seatPendingOccupants()
    local remaining = {}
    for _, occupant in ipairs(TCPassengerSeats.pendingOccupants) do
        local vehicle = NetworkUtil.getObject(occupant.vehicleId)
        local index = vehicle ~= nil and TCPassengerSeats.getAddedSeatIndex(vehicle) or nil
        local playerSystem = g_currentMission.playerSystem
        local player = playerSystem ~= nil and playerSystem:getPlayerByUserId(occupant.userId) or nil
        if vehicle ~= nil and vehicle.isDeleted then
            -- Gone: nothing to seat.
        elseif index ~= nil and player ~= nil then
            player:onEnterVehicleAsPassenger(vehicle, index)
        else
            table.insert(remaining, occupant)
        end
    end
    TCPassengerSeats.pendingOccupants = remaining
end

-- Vanilla hooks -----------------------------------------------------------------------

-- Runs fn with the added seat out of the vehicle's list, for vanilla's
-- stream (both sides then agree on the seat count, whenever ours is added).
function TCPassengerSeats.withoutAddedSeat(vehicle, fn)
    local index = TCPassengerSeats.getAddedSeatIndex(vehicle)
    if index == nil then
        return fn()
    end
    local seats = vehicle.spec_enterablePassenger.passengerSeats
    local seat = table.remove(seats, index)
    fn()
    table.insert(seats, index, seat)
end

-- After vanilla's onLoad: how many seats the xml gave, before we add any.
function TCPassengerSeats.onPassengerLoad(vehicle)
    local spec = getSpec(vehicle)
    if spec ~= nil and spec.passengerSeats ~= nil then
        spec.tcVanillaSeatCount = #spec.passengerSeats
    end
    TCPassengerSeats.markDirty()
end

-- Installed once: the class outlives a savegame, and the wrappers look
-- TCPassengerSeats up by name when they run. Vanilla calls a spec's
-- listeners by name (SpecializationUtil.raiseEvent), so these reach every
-- vehicle type.
if EnterablePassenger ~= nil and not EnterablePassenger.tcPassengerSeatsHookInstalled then
    EnterablePassenger.onLoad = Utils.appendedFunction(EnterablePassenger.onLoad, function(vehicle)
        TCPassengerSeats.onPassengerLoad(vehicle)
    end)
    EnterablePassenger.onWriteStream = Utils.overwrittenFunction(EnterablePassenger.onWriteStream,
        function(vehicle, superFunc, streamId, connection)
            TCPassengerSeats.withoutAddedSeat(vehicle, function()
                superFunc(vehicle, streamId, connection)
            end)
        end)
    EnterablePassenger.onReadStream = Utils.overwrittenFunction(EnterablePassenger.onReadStream,
        function(vehicle, superFunc, streamId, connection)
            TCPassengerSeats.withoutAddedSeat(vehicle, function()
                superFunc(vehicle, streamId, connection)
            end)
        end)
    EnterablePassenger.tcPassengerSeatsHookInstalled = true
end
