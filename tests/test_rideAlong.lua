-- 219: ride along. When the player can ride (a hired crew working the job,
-- nobody observing, a free seat in the operator's vehicle, their own farm,
-- not already in it), the passenger seats switched on for the ride and off
-- again once nobody's in, our AI start check not counting a passenger, park
-- all treating a ridden machine as busy, and hiding a vehicle putting its
-- passenger out first.

local function setup()
    local world = stubs.install()
    TheContractorJob = { STATE = { ALLOCATED = "allocated", IN_PROGRESS = "in_progress", COOLDOWN = "cooldown" } }
    getWorldTranslation = function(node) return node.x or 0, 0, node.z or 0 end
    world.subscriptions = {}
    g_messageCenter = {
        subscribe = function(_, messageType, callback, target)
            world.subscriptions[target] = (world.subscriptions[target] or 0) + 1
        end,
        unsubscribe = function(_, messageType, target)
            world.subscriptions[target] = nil
        end,
    }
    MessageType = MessageType or {}
    MessageType.PLAYER_STYLE_CHANGED = MessageType.PLAYER_STYLE_CHANGED or "playerStyleChanged"
    g_currentMission.getFarmId = function() return 1 end
    world.jobsByFarm = { [1] = {} }
    g_currentMission.TheContractor.Jobs = { jobsByFarm = world.jobsByFarm }

    world:load("src/util/TCEquipmentVisibility.lua")
    world:load("src/util/TCFigures.lua")
    world:load("src/util/TCObserverSeats.lua")
    world:load("src/util/TCRideAlong.lua")
    return world
end

-- def: { aiActive, seats, available }
local function addVehicle(world, def)
    local vehicle = { rootNode = {}, aiActive = def.aiActive ~= false, spec_enterable = {} }
    function vehicle:getIsAIActive() return self.aiActive end
    function vehicle:getName() return "Tractor" end
    function vehicle.onPassengerPlayerStyleChanged() end
    local seats = {}
    for _ = 1, def.seats or 0 do
        table.insert(seats, { isUsed = false, vehicleCharacter = {} })
    end
    vehicle.spec_enterablePassenger = { passengerSeats = seats, available = def.available == true }
    world:register(vehicle)
    return vehicle
end

local function addJob(world, def)
    local job = {
        id = def.id or 1,
        farmId = def.farmId or 1,
        state = def.state or TheContractorJob.STATE.IN_PROGRESS,
        assignedWorkerId = 10,
        assignedEquipmentIds = def.equipmentIds or {},
        observerWorkerIds = def.observerIds or {},
    }
    world.jobsByFarm[1][job.id] = job
    return job
end

local function getVehicle(world)
    return function(id)
        return world.objects[id]
    end
end

local function addPlayer(world)
    local player = { requests = {}, left = 0 }
    function player:getCurrentVehicle() return self.vehicle end
    function player:requestToEnterVehicleAsPassenger(vehicle, seatIndex)
        table.insert(self.requests, { vehicle = vehicle, seatIndex = seatIndex })
    end
    function player:leaveVehicle()
        self.left = self.left + 1
        self.vehicle = nil
    end
    g_localPlayer = player
    return player
end

-- When the player can ride ---------------------------------------------------------------

test("a hired job being worked with nobody observing offers the operator's free seat", function()
    local world = setup()
    local tractor = addVehicle(world, { seats = 2 })
    tractor.spec_enterablePassenger.passengerSeats[1].isUsed = true
    local job = addJob(world, { equipmentIds = { tractor.id } })

    local vehicle, seatIndex = TCRideAlong.getSeat(job, getVehicle(world), 1, nil)
    assertTrue(vehicle == tractor)
    assertEquals(2, seatIndex)
end)

test("no ride with an observer, no free seat, before work starts, player-driven or another farm's", function()
    local world = setup()
    local tractor = addVehicle(world, { seats = 1 })
    local job = addJob(world, { equipmentIds = { tractor.id } })
    local lookup = getVehicle(world)
    assertTrue(TCRideAlong.getSeat(job, lookup, 1, nil) ~= nil)

    job.observerWorkerIds = { 20 }
    assertTrue(TCRideAlong.getSeat(job, lookup, 1, nil) == nil)
    job.observerWorkerIds = {}

    tractor.spec_enterablePassenger.passengerSeats[1].isUsed = true
    assertTrue(TCRideAlong.getSeat(job, lookup, 1, nil) == nil)
    tractor.spec_enterablePassenger.passengerSeats[1].isUsed = false

    job.state = TheContractorJob.STATE.ALLOCATED
    assertTrue(TCRideAlong.getSeat(job, lookup, 1, nil) == nil)
    job.state = TheContractorJob.STATE.IN_PROGRESS

    tractor.aiActive = false
    assertTrue(TCRideAlong.getSeat(job, lookup, 1, nil) == nil)
    tractor.aiActive = true

    job.assignedWorkerId = nil
    assertTrue(TCRideAlong.getSeat(job, lookup, 1, nil) == nil)
    job.assignedWorkerId = 10

    assertTrue(TCRideAlong.getSeat(job, lookup, 2, nil) == nil)
    assertTrue(TCRideAlong.getSeat(nil, lookup, 1, nil) == nil)
end)

test("no seat on a tractor without one, and none for a player already in it", function()
    local world = setup()
    local seatless = addVehicle(world, {})
    local job = addJob(world, { equipmentIds = { seatless.id } })
    assertTrue(TCRideAlong.getSeat(job, getVehicle(world), 1, nil) == nil)

    local tractor = addVehicle(world, { seats = 2 })
    job.assignedEquipmentIds = { tractor.id }
    assertTrue(TCRideAlong.getSeat(job, getVehicle(world), 1, tractor) == nil)
    -- In some other vehicle, they can still ride (vanilla gets them out).
    assertTrue(TCRideAlong.getSeat(job, getVehicle(world), 1, seatless) ~= nil)
end)

-- Riding ------------------------------------------------------------------------------------

test("riding asks vanilla for the seat with the seats switched on", function()
    local world = setup()
    local player = addPlayer(world)
    local tractor = addVehicle(world, { seats = 1 })
    local job = addJob(world, { equipmentIds = { tractor.id } })

    assertTrue(TCRideAlong.canRide(job))
    assertTrue(TCRideAlong.ride(job))
    assertEquals(1, #player.requests)
    assertTrue(player.requests[1].vehicle == tractor)
    assertEquals(1, player.requests[1].seatIndex)
    assertTrue(tractor.spec_enterablePassenger.available)
    assertEquals(1, world.subscriptions[tractor])
end)

test("seats go off again once nobody's in, and come on wherever someone's riding", function()
    local world = setup()
    local tractor = addVehicle(world, { seats = 1 })
    addJob(world, { equipmentIds = { tractor.id } })
    local seat = tractor.spec_enterablePassenger.passengerSeats[1]

    -- Another machine sees someone sit down.
    seat.isUsed = true
    TCRideAlong.update(16)
    assertTrue(tractor.spec_enterablePassenger.available)

    -- Still in: left on.
    TCRideAlong.update(TCRideAlong.CHECK_INTERVAL)
    assertTrue(tractor.spec_enterablePassenger.available)

    seat.isUsed = false
    TCRideAlong.update(TCRideAlong.CHECK_INTERVAL)
    assertTrue(not tractor.spec_enterablePassenger.available)
    assertTrue(world.subscriptions[tractor] == nil)
    assertTrue(next(TCRideAlong.switchedOn) == nil)
end)

test("seats that were already on are never switched off", function()
    local world = setup()
    local tractor = addVehicle(world, { seats = 1, available = true })
    local job = addJob(world, { equipmentIds = { tractor.id } })
    addPlayer(world)
    TCRideAlong.ride(job)
    TCRideAlong.update(TCRideAlong.CHECK_INTERVAL)
    assertTrue(tractor.spec_enterablePassenger.available)
    assertTrue(world.subscriptions[tractor] == nil)
end)

test("the AI start check runs with the seats off, and they're back on after", function()
    local world = setup()
    local tractor = addVehicle(world, { seats = 1, available = true })
    local seenAvailable
    local ok, reason = TCRideAlong.withSeatsOff(tractor, function()
        seenAvailable = tractor.spec_enterablePassenger.available
        return false, "why"
    end)
    assertEquals(false, seenAvailable)
    assertEquals(false, ok)
    assertEquals("why", reason)
    assertTrue(tractor.spec_enterablePassenger.available)

    local seatless = { }
    assertEquals(true, (TCRideAlong.withSeatsOff(seatless, function() return true end)))
end)

test("a vehicle with a passenger counts as having one", function()
    local world = setup()
    local tractor = addVehicle(world, { seats = 2 })
    assertTrue(not TCRideAlong.hasPassenger(tractor))
    tractor.spec_enterablePassenger.passengerSeats[2].isUsed = true
    assertTrue(TCRideAlong.hasPassenger(tractor))
    assertTrue(not TCRideAlong.hasPassenger({}))
end)

test("hiding a vehicle puts the passenger out first", function()
    local world = setup()
    TCBallast = { getWeights = function() return {} end }
    local player = addPlayer(world)
    local tractor = addVehicle(world, { seats = 1 })
    local order = {}
    function player:leaveVehicle()
        table.insert(order, "left")
        self.vehicle = nil
    end
    function tractor:removeFromPhysics() table.insert(order, "removed") end
    function tractor:setVisibility() end
    player.vehicle = tractor

    TCEquipmentVisibility.hideVehicle(tractor)
    assertEquals("left", order[1])
    assertEquals("removed", order[2])
end)

-- The driver from the passenger seat ---------------------------------------------------

-- A vehicle character as vanilla's updateVisibility leaves it: hidden, the
-- camera being within its min distance.
local function hookedCharacter(vehicle)
    local character = { vehicle = vehicle, isStyleLoaded = true }
    function character:updateVisibility() self.isVisible = false end
    function character:setCharacterVisibility(isVisible) self.isVisible = isVisible end
    return character
end

test("riding along, the driver stays shown however close the camera is", function()
    local world = setup()
    VehicleCharacter = { updateVisibility = function(self) self.isVisible = false end }
    world:load("src/util/TCRideAlong.lua")
    local tractor = addVehicle(world, { seats = 1 })
    local driver = hookedCharacter(tractor)
    local passenger = hookedCharacter(tractor)
    tractor.spec_enterable.vehicleCharacter = driver
    driver.updateVisibility = VehicleCharacter.updateVisibility
    passenger.updateVisibility = VehicleCharacter.updateVisibility

    driver:updateVisibility()
    assertEquals(false, driver.isVisible, "not riding: vanilla's")

    tractor.spec_enterablePassenger.passengerEntered = true
    driver:updateVisibility()
    passenger:updateVisibility()
    assertEquals(true, driver.isVisible, "the driver beside us")
    assertEquals(false, passenger.isVisible, "our own body stays vanilla's")

    -- 256: driving, with an observer in the seat.
    tractor.spec_enterablePassenger.passengerEntered = false
    tractor.spec_enterablePassenger.passengerSeats[1].vehicleCharacter = passenger
    TCObserverSeats.seated["1:20"] = { vehicle = tractor, seatIndex = 1, isReady = true }
    passenger:updateVisibility()
    assertEquals(false, passenger.isVisible, "not in this vehicle: vanilla's")
    tractor.spec_enterable.isEntered = true
    passenger:updateVisibility()
    driver:updateVisibility()
    assertEquals(true, passenger.isVisible, "the observer beside us")
    assertEquals(false, driver.isVisible, "our own body")
    VehicleCharacter = nil
end)
