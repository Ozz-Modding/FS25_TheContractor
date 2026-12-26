-- 217: observers in the passenger seat. Who sits where (the operator's
-- vehicle, its free seats in order, a player's seat skipped, never while the
-- job isn't in progress or the vehicle's hidden, never the hauler's truck),
-- and keeping it right on this machine: loaded near the camera, a player
-- sitting down moves the observer and getting up brings them back, a
-- vehicle reset re-seats them in the new one, a changed look reloads, and
-- the job ending takes them out.

local function setup()
    local world = stubs.install()
    TheContractorJob = { STATE = { ALLOCATED = "allocated", IN_PROGRESS = "in_progress", COOLDOWN = "cooldown" } }
    HumanModelLoadingState = { OK = 1 }
    MathUtil = { vector3Length = function(x, y, z) return math.sqrt(x * x + y * y + z * z) end }
    getWorldTranslation = function(node) return node.x or 0, 0, node.z or 0 end
    world.camera = { x = 0, z = 0 }
    g_cameraManager = { getActiveCamera = function() return world.camera end }
    g_currentMission.getIsClient = function() return true end
    g_dedicatedServer = nil

    world.styles = {}
    TCWorkerAppearance = { getPlayerStyle = function(worker) return world.styles[worker.id] end }
    world.workers = {}
    g_currentMission.TheContractor.Staff = {
        getWorker = function(_, farmId, workerId) return world.workers[workerId] end,
    }
    world.jobsByFarm = { [1] = {} }
    g_currentMission.TheContractor.Jobs = { jobsByFarm = world.jobsByFarm }

    dofile("src/util/TCEquipmentVisibility.lua")
    dofile("src/util/TCFigures.lua")
    dofile("src/util/TCObserverSeats.lua")
    return world
end

-- A seat's character: loading puts a model in it straight away (vanilla's
-- HumanModel.new) and reports back when world:finishLoads() is called.
local function newCharacter(world)
    local character = { loads = 0, updates = 0 }
    function character:loadCharacter(style, target, callback, args)
        self.loads = self.loads + 1
        self.playerModel = { style = style }
        world.pendingLoads = world.pendingLoads or {}
        table.insert(world.pendingLoads, function() callback(target, HumanModelLoadingState.OK, args) end)
    end
    function character:unloadCharacter() self.playerModel = nil end
    function character:updateVisibility() end
    function character:updateIKChains() end
    function character:update() self.updates = self.updates + 1 end
    return character
end

local function finishLoads(world)
    for _, finish in ipairs(world.pendingLoads or {}) do
        finish()
    end
    world.pendingLoads = {}
end

-- def: { enterable, aiActive, seats = number of seats with a character,
-- noCharacterSeats, x }
local function addVehicle(world, def)
    local vehicle = { rootNode = { x = def.x or 10, z = 0 }, aiActive = def.aiActive }
    if def.enterable ~= false then
        vehicle.spec_enterable = {}
    end
    function vehicle:getIsAIActive() return self.aiActive == true end
    local seats = {}
    for _ = 1, def.noCharacterSeats or 0 do
        table.insert(seats, { isUsed = false })
    end
    for _ = 1, def.seats or 0 do
        table.insert(seats, { isUsed = false, vehicleCharacter = newCharacter(world) })
    end
    if #seats > 0 then
        vehicle.spec_enterablePassenger = { passengerSeats = seats }
    end
    world:register(vehicle)
    return vehicle
end

local function addJob(world, def)
    local job = {
        id = def.id or 1,
        farmId = 1,
        state = def.state or TheContractorJob.STATE.IN_PROGRESS,
        assignedWorkerId = not def.isPlayers and (def.operatorId or 10) or nil,
        assignedEquipmentIds = def.equipmentIds or {},
        haulageEquipmentIds = def.haulageIds or {},
        observerWorkerIds = def.observerIds or {},
    }
    world.jobsByFarm[1][job.id] = job
    return job
end

local function addWorker(world, id)
    world.workers[id] = { id = id }
    world.styles[id] = { name = "look" .. id }
end

local function getVehicle(world)
    return function(id)
        local vehicle = world.objects[id]
        if vehicle ~= nil and TCEquipmentVisibility.isVehicleHidden(vehicle) then
            return nil
        end
        return vehicle
    end
end

local function plan(world)
    local jobs = {}
    for _, job in pairs(world.jobsByFarm[1]) do
        table.insert(jobs, job)
    end
    return TCObserverSeats.getPlan(jobs, getVehicle(world))
end

-- Planning -------------------------------------------------------------------------------

test("the operator's vehicle is the job's enterable with its AI running", function()
    local world = setup()
    local implement = addVehicle(world, { enterable = false, seats = 1 })
    local parked = addVehicle(world, { aiActive = false, seats = 1 })
    local tractor = addVehicle(world, { aiActive = true, seats = 1 })
    addJob(world, { equipmentIds = { implement.id, parked.id, tractor.id }, observerIds = { 20 } })

    local places = plan(world)
    assertEquals(1, #places)
    assertTrue(places[1].vehicle == tractor)
    assertEquals(1, places[1].seatIndex)
    assertEquals(20, places[1].workerId)
end)

test("observers fill free seats in order, skipping a player's and one with no character", function()
    local world = setup()
    local tractor = addVehicle(world, { aiActive = true, noCharacterSeats = 1, seats = 3 })
    tractor.spec_enterablePassenger.passengerSeats[2].isUsed = true
    addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20, 21 } })

    local places = plan(world)
    assertEquals(2, #places)
    assertEquals(20, places[1].workerId)
    assertEquals(3, places[1].seatIndex)
    assertEquals(21, places[2].workerId)
    assertEquals(4, places[2].seatIndex)
end)

test("observers past the free seats, and on a machine with none, aren't seated", function()
    local world = setup()
    local tractor = addVehicle(world, { aiActive = true, seats = 1 })
    addJob(world, { id = 1, equipmentIds = { tractor.id }, observerIds = { 20, 21 } })
    local bare = addVehicle(world, { aiActive = true })
    addJob(world, { id = 2, equipmentIds = { bare.id }, observerIds = { 22 } })

    local places = plan(world)
    assertEquals(1, #places)
    assertEquals(20, places[1].workerId)
end)

test("nobody's seated before the work starts, in cooldown or in a hidden vehicle", function()
    local world = setup()
    local tractor = addVehicle(world, { aiActive = true, seats = 1 })
    local job = addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })

    job.state = TheContractorJob.STATE.ALLOCATED
    assertEquals(0, #plan(world))
    job.state = TheContractorJob.STATE.COOLDOWN
    assertEquals(0, #plan(world))

    job.state = TheContractorJob.STATE.IN_PROGRESS
    tractor.tcIsHotspotHidden = true
    assertEquals(0, #plan(world))
    tractor.tcIsHotspotHidden = nil
    tractor.aiActive = false
    assertEquals(0, #plan(world))
end)

test("on a harvest and haul job the hauler's truck is never the operator's vehicle", function()
    local world = setup()
    local combine = addVehicle(world, { aiActive = true })
    local truck = addVehicle(world, { aiActive = true, seats = 1 })
    addJob(world, { equipmentIds = { combine.id }, haulageIds = { truck.id }, observerIds = { 20 } })

    assertEquals(0, #plan(world))
end)

-- 256: with the player.
test("with the player, it's the job machine they're in, and stays it when they get out", function()
    local world = setup()
    local bare = addVehicle(world, {})
    local first = addVehicle(world, { seats = 1 })
    local second = addVehicle(world, { seats = 1 })
    addJob(world, { isPlayers = true, state = TheContractorJob.STATE.ALLOCATED,
        equipmentIds = { bare.id, first.id, second.id }, observerIds = { 20 } })
    assertTrue(plan(world)[1].vehicle == first, "nobody's got in yet: waiting in the first with a seat")

    second.spec_enterable.isControlled = true
    assertTrue(plan(world)[1].vehicle == second)
    first.spec_enterable.isControlled = true
    assertTrue(plan(world)[1].vehicle == second, "still with the first player")
    second.spec_enterable.isControlled = false
    assertTrue(plan(world)[1].vehicle == first)
    first.spec_enterable.isControlled = false
    assertTrue(plan(world)[1].vehicle == first, "they've only got out")
end)

-- On this machine ------------------------------------------------------------------------

local function seatOf(vehicle, index)
    return vehicle.spec_enterablePassenger.passengerSeats[index]
end

test("a seated observer loads near the camera in their own look and is updated each frame", function()
    local world = setup()
    addWorker(world, 20)
    local tractor = addVehicle(world, { aiActive = true, seats = 1, x = 500 })
    addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })
    local character = seatOf(tractor, 1).vehicleCharacter

    TCObserverSeats.update(16)
    assertEquals(0, character.loads)

    tractor.rootNode.x = 20
    TCObserverSeats.update(16)
    assertEquals(1, character.loads)
    assertTrue(character.playerModel.style == world.styles[20])
    assertEquals(0, character.updates)

    finishLoads(world)
    TCObserverSeats.update(16)
    assertEquals(1, character.updates)
    assertTrue(seatOf(tractor, 1).isUsed == false)

    -- Driven out of range: freed.
    tractor.rootNode.x = 500
    TCObserverSeats.update(16)
    assertTrue(character.playerModel == nil)
end)

test("one load is started a frame", function()
    local world = setup()
    addWorker(world, 20)
    addWorker(world, 21)
    local tractor = addVehicle(world, { aiActive = true, seats = 2 })
    addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20, 21 } })

    TCObserverSeats.update(16)
    local loads = seatOf(tractor, 1).vehicleCharacter.loads + seatOf(tractor, 2).vehicleCharacter.loads
    assertEquals(1, loads)
    TCObserverSeats.update(16)
    loads = seatOf(tractor, 1).vehicleCharacter.loads + seatOf(tractor, 2).vehicleCharacter.loads
    assertEquals(2, loads)
end)

test("a player taking the seat moves the observer, and they come back when the player leaves", function()
    local world = setup()
    addWorker(world, 20)
    local tractor = addVehicle(world, { aiActive = true, seats = 2 })
    addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })
    TCObserverSeats.update(16)
    finishLoads(world)

    -- Vanilla's enterVehiclePassengerSeat: our character goes, the player's
    -- loads in its place.
    local first = seatOf(tractor, 1)
    first.vehicleCharacter:unloadCharacter()
    first.vehicleCharacter.playerModel = { player = true }
    first.isUsed = true

    TCObserverSeats.update(TCObserverSeats.CHECK_INTERVAL)
    TCObserverSeats.update(16)
    assertTrue(first.vehicleCharacter.playerModel.player == true)
    assertTrue(seatOf(tractor, 2).vehicleCharacter.playerModel ~= nil)
    assertEquals(2, TCObserverSeats.seated["1:20"].seatIndex)

    -- The player gets up (vanilla unloads theirs and puts nobody back): the
    -- observer's back in the first free seat.
    first.vehicleCharacter:unloadCharacter()
    first.isUsed = false
    TCObserverSeats.update(TCObserverSeats.CHECK_INTERVAL)
    TCObserverSeats.update(16)
    assertTrue(seatOf(tractor, 2).vehicleCharacter.playerModel == nil)
    assertTrue(first.vehicleCharacter.playerModel ~= nil)
    assertEquals(1, TCObserverSeats.seated["1:20"].seatIndex)
end)

test("taking the observer out never unloads a player who's in the seat", function()
    local world = setup()
    addWorker(world, 20)
    local tractor = addVehicle(world, { aiActive = true, seats = 1 })
    local job = addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })
    TCObserverSeats.update(16)
    finishLoads(world)

    local seat = seatOf(tractor, 1)
    seat.vehicleCharacter:unloadCharacter()
    seat.vehicleCharacter.playerModel = { player = true }
    seat.isUsed = true
    job.state = TheContractorJob.STATE.COOLDOWN
    TCObserverSeats.update(TCObserverSeats.CHECK_INTERVAL)

    assertTrue(seat.vehicleCharacter.playerModel.player == true)
    assertTrue(TCObserverSeats.seated["1:20"] == nil)
end)

test("the job going into cooldown takes the observer out", function()
    local world = setup()
    addWorker(world, 20)
    local tractor = addVehicle(world, { aiActive = true, seats = 1 })
    local job = addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })
    TCObserverSeats.update(16)
    finishLoads(world)

    job.state = TheContractorJob.STATE.COOLDOWN
    TCObserverSeats.update(TCObserverSeats.CHECK_INTERVAL)
    assertTrue(seatOf(tractor, 1).vehicleCharacter.playerModel == nil)
end)

test("a vehicle reset mid-job re-seats the observer in the new one", function()
    local world = setup()
    addWorker(world, 20)
    local old = addVehicle(world, { aiActive = true, seats = 1 })
    local job = addJob(world, { equipmentIds = { old.id }, observerIds = { 20 } })
    TCObserverSeats.update(16)
    finishLoads(world)

    -- TCVehicleReplace: the old one's deleted with its characters, the job
    -- holds the new id.
    old.isDeleted = true
    local new = addVehicle(world, { aiActive = true, seats = 1 })
    job.assignedEquipmentIds = { new.id }
    TCObserverSeats.update(16)
    TCObserverSeats.update(TCObserverSeats.CHECK_INTERVAL)
    TCObserverSeats.update(16)

    assertEquals(1, seatOf(new, 1).vehicleCharacter.loads)
    assertTrue(TCObserverSeats.seated["1:20"].vehicle == new)
end)

test("a changed look reloads the seated observer", function()
    local world = setup()
    addWorker(world, 20)
    local tractor = addVehicle(world, { aiActive = true, seats = 1 })
    addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })
    TCObserverSeats.update(16)
    finishLoads(world)

    world.styles[20] = { name = "new look" }
    TCObserverSeats.reloadLook(world.workers[20])
    TCObserverSeats.update(16)

    local character = seatOf(tractor, 1).vehicleCharacter
    assertEquals(2, character.loads)
    assertTrue(character.playerModel.style == world.styles[20])
end)

test("nothing's seated on a dedicated server", function()
    local world = setup()
    addWorker(world, 20)
    local tractor = addVehicle(world, { aiActive = true, seats = 1 })
    addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })
    g_dedicatedServer = {}

    TCObserverSeats.update(16)
    assertEquals(0, seatOf(tractor, 1).vehicleCharacter.loads)
    g_dedicatedServer = nil
end)
