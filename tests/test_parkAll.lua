-- Park all (159): the Logbook's button parks every free machine of the farm
-- that isn't already in a slot, one a pass, biggest first. Busy machines,
-- and any combination with a busy machine in it, are left alone, and a
-- machine with no room stays where it is (never hidden).

local function setup()
    local world = stubs.install()

    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    TheContractorInbox = { DISMISS_ACTION = { key = "dismiss" } }
    VehiclePropertyState = { OWNED = 1, LEASED = 2, MISSION = 3 }

    -- The spot finder hands out world.freeSpots places, then nothing.
    world.freeSpots = 0
    world.placed = {}
    world.unhitched = {}
    world.hiddenAny = false
    TCParking = {
        findSpot = function(_, _, _, _, ignorePlayers)
            if world.playerInWay then
                return ignorePlayers and 0 or nil
            end
            if world.freeSpots > 0 then
                world.freeSpots = world.freeSpots - 1
                return 0, 0, 0, 0
            end
            return nil
        end,
        isParked = function(vehicle)
            return vehicle.inSlot == true
        end,
        placeVehicle = function(vehicle)
            table.insert(world.placed, vehicle.id)
            vehicle.inSlot = true
        end,
    }
    TCJobSiteSetup = {
        unhitchVehicles = function(ids)
            for _, id in ipairs(ids) do
                table.insert(world.unhitched, id)
            end
        end,
    }
    TCEquipmentVisibility = {
        setVisibleEverywhere = function(_, isVisible)
            if not isVisible then
                world.hiddenAny = true
            end
        end,
        isHidden = function() return false end,
    }
    TCTrailerLoad = { isLoaded = function(vehicle) return vehicle.isLoaded == true end }
    TCVehicleLock = {
        refresh = function() end,
        isLocked = function(vehicle) return vehicle.locked == true end,
    }
    TheContractorDrivers = {
        isVehicleDriven = function(vehicle) return vehicle:getIsAIActive() end,
    }
    TheContractorRepairContracts = { isContractVehicle = function() return false end }

    local tc = g_currentMission.TheContractor
    tc.Cooldown = { isVehicleInCooldown = function() return false end }
    tc.Notices = { publish = function() return 1 end, remove = function() end }
    tc.Drivers = { hasDriver = function(_, vehicle) return vehicle.hasStaffDriver == true end }
    tc.Theft = { isStolen = function() return false end }

    dofile("src/events/TCParkingNoticeEvent.lua")
    dofile("src/util/TCFolding.lua")
    dofile("src/util/TCEquipmentClass.lua")
    dofile("src/util/TCBallast.lua")
    dofile("src/util/TCRideAlong.lua")
    dofile("src/business/Parking.lua")

    local parking = TheContractorParking.new()
    -- What the farm was told: { farmId, key, arg, isGood }.
    world.told = {}
    parking.notify = function(self, farmId, textKey, arg, isGood)
        table.insert(world.told, { farmId = farmId, key = textKey, arg = arg, isGood = isGood })
    end
    parking:register({
        registerMessageKind = function() end,
        postMessage = function() return 1 end,
        removeMessage = function() end,
    })
    tc.Parking = parking
    return world, parking
end

-- def: { name, farmId, width, length, isPallet, isAIActive, propertyState,
-- inSlot, locked }
local function addMachine(world, def)
    local vehicle = world:addVehicle(def)
    vehicle.size = { width = def.width or 3, length = def.length or 5 }
    vehicle.spec_wearable = {}
    vehicle.propertyState = def.propertyState or VehiclePropertyState.OWNED
    vehicle.inSlot = def.inSlot
    vehicle.locked = def.locked
    function vehicle:getFullName() return self.name end
    return vehicle
end

-- Hitches implement to tractor for the chain checks.
local function hitch(tractor, implement)
    local chain = { tractor, implement }
    function tractor:getRootVehicle() return tractor end
    function implement:getRootVehicle() return tractor end
    function tractor:getChildVehicles() return chain end
end

local function runAll(parking)
    for _ = 1, 50 do
        parking.parkAllAccumulatedMs = TheContractorParking.PARK_ALL_INTERVAL_MS
        parking:update(0)
    end
end

local function toldKeys(world)
    local keys = {}
    for _, told in ipairs(world.told) do
        table.insert(keys, told.key)
    end
    return table.concat(keys, ",")
end

test("parks the farm's free machines, biggest first, and says how many", function()
    local world, parking = setup()
    world.freeSpots = 10
    local small = addMachine(world, { name = "Roller", width = 3, length = 3 })
    local big = addMachine(world, { name = "Combine", width = 4, length = 10 })
    local middle = addMachine(world, { name = "Tractor", width = 3, length = 5 })

    assertEquals(parking:parkAll(1), 3)
    runAll(parking)

    assertEquals(table.concat(world.placed, ","), table.concat({ big.id, middle.id, small.id }, ","))
    assertEquals(toldKeys(world), "tc_parking_parkAllParked")
    assertEquals(world.told[1].arg, "3")
    assertTrue(world.told[1].isGood, "good news")
end)

test("leaves alone what's parked, busy, someone else's or not a machine", function()
    local world, parking = setup()
    world.freeSpots = 10
    local free = addMachine(world, { name = "Tractor" })
    addMachine(world, { name = "Parked", inSlot = true })
    addMachine(world, { name = "On a job", locked = true })
    addMachine(world, { name = "Helper", isAIActive = true })
    addMachine(world, { name = "Pallet", isPallet = true })
    addMachine(world, { name = "Courtesy", propertyState = VehiclePropertyState.MISSION })
    addMachine(world, { name = "Neighbour's", farmId = 2 })
    addMachine(world, { name = "Staff driven" }).hasStaffDriver = true
    -- 219: someone riding along in its passenger seat.
    addMachine(world, { name = "Ridden" }).spec_enterablePassenger = { passengerSeats = { { isUsed = true } } }

    assertEquals(parking:parkAll(1), 1)
    runAll(parking)

    assertEquals(table.concat(world.placed, ","), tostring(free.id))
end)

test("an implement on a busy tractor stays hitched where it is", function()
    local world, parking = setup()
    world.freeSpots = 10
    local tractor = addMachine(world, { name = "Tractor", isAIActive = true })
    local plough = addMachine(world, { name = "Plough" })
    hitch(tractor, plough)

    assertEquals(parking:parkAll(1), 0)
    assertEquals(#world.unhitched, 0)
    assertEquals(toldKeys(world), "tc_parking_parkAllNothing")
end)

test("a free combination is split up and each piece parked", function()
    local world, parking = setup()
    world.freeSpots = 10
    local tractor = addMachine(world, { name = "Tractor", length = 5 })
    local plough = addMachine(world, { name = "Plough", length = 3 })
    hitch(tractor, plough)

    parking:parkAll(1)
    runAll(parking)

    assertEquals(table.concat(world.unhitched, ","), table.concat({ tractor.id, plough.id }, ","))
    assertEquals(#world.placed, 2)
end)

test("a machine with no room is left where it is and named", function()
    local world, parking = setup()
    world.freeSpots = 1
    addMachine(world, { name = "Combine", width = 4, length = 10 })
    local trailer = addMachine(world, { name = "Trailer" })

    parking:parkAll(1)
    runAll(parking)

    assertEquals(#world.placed, 1)
    assertTrue(not world.hiddenAny, "nothing hidden")
    assertEquals(#world.unhitched, 1, "only what's placed is unhitched")
    assertTrue(not trailer.inSlot, "trailer stays put")
    assertEquals(toldKeys(world), "tc_parking_parkAllParked,tc_parking_parkAllNoRoom")
    assertEquals(world.told[2].arg, "Trailer")
end)

test("one run at a time, and a machine taken into use mid-run is skipped", function()
    local world, parking = setup()
    world.freeSpots = 10
    addMachine(world, { name = "Combine", width = 4, length = 10 })
    local tractor = addMachine(world, { name = "Tractor" })

    assertEquals(parking:parkAll(1), 2)
    assertEquals(parking:parkAll(1), 0, "second request while running")

    parking.parkAllAccumulatedMs = TheContractorParking.PARK_ALL_INTERVAL_MS
    parking:update(0)
    tractor.isAIActive = true
    runAll(parking)

    assertEquals(#world.placed, 1)
    assertTrue(not tractor.inSlot, "tractor left with its helper")
    assertEquals(toldKeys(world), "tc_parking_parkAllParked")
    tractor.isAIActive = false
    assertEquals(parking:parkAll(1), 1, "a new run once done")
end)

test("a deleted farm's run is dropped", function()
    local world, parking = setup()
    world.freeSpots = 10
    addMachine(world, { name = "Tractor" })

    parking:parkAll(1)
    parking:forgetFarm(1)
    runAll(parking)

    assertEquals(#world.placed, 0)
    assertEquals(#world.told, 0)
end)

test("a machine that folds is folded once it's put down", function()
    local world, parking = setup()
    world.freeSpots = 1
    local cultivator = addMachine(world, { name = "Cultivator" })
    cultivator.spec_foldable = {
        hasFoldingParts = true, turnOnFoldDirection = -1, foldAnimTime = 0, foldMoveDirection = 0,
        detachingMinLimit = 0, detachingMaxLimit = 1, attachingMinLimit = 0, attachingMaxLimit = 1,
    }
    function cultivator:setFoldState(direction)
        self.foldDirection = direction
        self.foldedAfterPlacing = #world.placed == 1
    end

    parking:parkAll(1)
    runAll(parking)

    assertEquals(cultivator.foldDirection, 1)
    assertTrue(cultivator.foldedAfterPlacing, "folded where it was put")
end)

-- A weight on its machine is parked with it, never pulled off on its own.
test("a weight hitched to a machine isn't parked by itself", function()
    local world, parking = setup()
    world.freeSpots = 10
    local tractor = addMachine(world, { name = "Tractor" })
    local weight = addMachine(world, { name = "Weight" })
    weight.typeName = "weight"
    function weight:getAttacherVehicle() return tractor end

    assertEquals(parking:parkAll(1), 1)
    runAll(parking)

    assertEquals(table.concat(world.placed, ","), tostring(tractor.id))
end)

-- A dispatch's run: what it unhitched is parked if there's room, left if
-- not, and nobody's told either way.
test("a quiet run parks what it's given and tells nobody", function()
    local world, parking = setup()
    world.freeSpots = 1
    local loader = addMachine(world, { name = "Loader" })
    local bucket = addMachine(world, { name = "Bucket" })

    assertEquals(parking:parkMachines(1, { loader.id, bucket.id }, true), 2)
    runAll(parking)

    assertEquals(table.concat(world.placed, ","), tostring(loader.id))
    assertTrue(not bucket.inSlot, "no room, left where it is")
    assertEquals(#world.told, 0)
    assertEquals(parking.parkAllByFarm[1], nil, "run over")
end)

test("park all joins a quiet run and the farm's told about the lot", function()
    local world, parking = setup()
    world.freeSpots = 10
    local loader = addMachine(world, { name = "Loader" })
    addMachine(world, { name = "Trailer" })

    parking:parkMachines(1, { loader.id }, true)
    assertEquals(parking:parkAll(1), 1, "only the machine not already in the run")
    assertEquals(parking:parkAll(1), 0, "a loud run is running now")
    runAll(parking)

    assertEquals(#world.placed, 2)
    assertEquals(toldKeys(world), "tc_parking_parkAllParked")
    assertEquals(world.told[1].arg, "2")
end)

-- Park now, on one slot ----------------------------------------------------------

local function addSlot(world, farmId)
    PlaceableTCParkingSlot = { isSlot = function(object) return object ~= nil and object.isSlot == true end }
    local slot = { isSlot = true, getOwnerFarmId = function() return farmId or 1 end }
    world:register(slot)
    TCParking.getMoveRank = function(vehicle)
        return not vehicle.inSlot and vehicle.rank or nil
    end
    return slot
end

test("park now takes what the slot does, those meant for it first", function()
    local world, parking = setup()
    world.freeSpots = 2
    local slot = addSlot(world)
    addMachine(world, { name = "Not for it" })
    local big = addMachine(world, { name = "Big", length = 10 })
    local named = addMachine(world, { name = "Named", length = 3 })
    local small = addMachine(world, { name = "Small", length = 4 })
    big.rank, named.rank, small.rank = 3, 1, 3

    assertEquals(parking:parkSlot(1, slot), 3)
    runAll(parking)

    assertEquals(table.concat(world.placed, ","), table.concat({ named.id, big.id }, ","))
    assertEquals(toldKeys(world), "tc_parking_parkAllParked", "what's left over isn't told")
    assertEquals(world.told[1].arg, "2")
    assertEquals(#parking.slotRuns, 0)
end)

test("park now says when there's no room or nothing to park", function()
    local world, parking = setup()
    local slot = addSlot(world)
    assertEquals(parking:parkSlot(1, slot), 0)
    assertEquals(toldKeys(world), "tc_parking_slotNothing")

    world.told = {}
    addMachine(world, { name = "Tractor" }).rank = 3
    assertEquals(parking:parkSlot(1, slot), 1)
    runAll(parking)
    assertEquals(toldKeys(world), "tc_parking_slotFull")
end)

test("park now asks whoever's in the way to step out, once, and parks when they have", function()
    local world, parking = setup()
    world.freeSpots = 10
    local slot = addSlot(world)
    addMachine(world, { name = "Tractor" }).rank = 3
    local asked = {}
    local connection = { sendEvent = function(_, event) table.insert(asked, event.textKey) end }
    world.playerInWay = true
    parking:parkSlot(1, slot, connection)
    runAll(parking)
    assertEquals(table.concat(asked, ","), "tc_parking_slotStepOut")
    assertEquals(#world.placed, 0)

    world.playerInWay = false
    for _ = 1, TheContractorParking.SLOT_RETRY_MS / TheContractorParking.PARK_ALL_INTERVAL_MS do
        parking:update(TheContractorParking.PARK_ALL_INTERVAL_MS)
    end
    assertEquals(#world.placed, 1, "within one retry")
    assertEquals(toldKeys(world), "tc_parking_parkAllParked")
end)

test("park now asks nobody to move when they're not in the way", function()
    local world, parking = setup()
    world.freeSpots = 10
    local slot = addSlot(world)
    addMachine(world, { name = "Tractor" }).rank = 3
    local asked = 0
    parking:parkSlot(1, slot, { sendEvent = function() asked = asked + 1 end })
    runAll(parking)
    assertEquals(#world.placed, 1)
    assertEquals(asked, 0)
end)

test("park now gives up quietly on someone who won't step out", function()
    local world, parking = setup()
    world.freeSpots = 10
    local slot = addSlot(world)
    addMachine(world, { name = "Tractor" }).rank = 3
    world.playerInWay = true
    parking:parkSlot(1, slot)
    for _ = 1, 4 do
        runAll(parking)
    end
    assertEquals(#parking.slotRuns, 0)
    world.playerInWay = false
    runAll(parking)
    assertEquals(#world.placed, 0)
    assertEquals(#world.told, 0)
end)

test("park now is for the farm's own slot, and stops if it's sold", function()
    local world, parking = setup()
    world.freeSpots = 10
    addMachine(world, { name = "Tractor" }).rank = 3
    assertEquals(parking:parkSlot(1, addSlot(world, 2)), 0)
    assertEquals(parking:parkSlot(1, nil), 0)

    local slot = addSlot(world)
    assertEquals(parking:parkSlot(1, slot), 1)
    slot.isDeleted = true
    runAll(parking)
    assertEquals(#world.placed, 0)
    assertEquals(#parking.slotRuns, 0)
end)

-- Never parked (267) -------------------------------------------------------------

local function setupNeverPark()
    local world, parking = setup()
    dofile("src/events/TCNeverParkEvent.lua")
    dofile("src/util/TCVehicleIds.lua")
    world.freeSpots = 10
    world.broadcast = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.broadcast, event) end }
    local fork = addMachine(world, { name = "Bale fork" })
    local tractor = addMachine(world, { name = "Tractor" })
    return world, parking, fork, tractor
end

test("a machine marked never to be parked is passed by, until the mark's taken off", function()
    local world, parking, fork, tractor = setupNeverPark()
    TCNeverParkEvent.new(1, fork.id, true):run()
    assertEquals(#world.broadcast, 1, "clients are told")
    assertTrue(parking:isNeverPark(1, fork.id))
    parking:parkAll(1)
    runAll(parking)
    assertEquals(table.concat(world.placed, ","), tostring(tractor.id))

    TCNeverParkEvent.new(1, fork.id, false):run()
    parking:parkAll(1)
    runAll(parking)
    assertEquals(world.placed[2], fork.id)
end)

test("park now passes a marked machine by, but a dispatch still parks it", function()
    local world, parking, fork = setupNeverPark()
    local slot = addSlot(world)
    fork.rank = 1
    parking:setNeverPark(1, fork.id, true)
    assertEquals(parking:parkSlot(1, slot), 0)

    assertEquals(parking:parkMachines(1, { fork.id }, true), 1)
    runAll(parking)
    assertEquals(world.placed[1], fork.id)
end)

test("a farm can only mark its own machines", function()
    local world, parking, fork = setupNeverPark()
    parking:setNeverPark(2, fork.id, true)
    parking:setNeverPark(1, 99999, true)
    assertEquals(next(parking.neverPark), nil)
    assertEquals(#world.broadcast, 0)
end)

test("the mark is saved, streamed, follows a reloaded machine and goes with its farm", function()
    local world, parking, fork, tractor = setupNeverPark()
    function fork:getUniqueId() return "fork" end
    parking:setNeverPark(1, fork.id, true)

    TheContractor = { SaveKey = "TheContractor" }
    TCEquipmentVisibility.hideVehicles = function() end
    local xmlFile = {}
    parking:saveToXmlFile(xmlFile)
    local loaded = TheContractorParking.new()
    loaded:loadFromXMLFile(xmlFile)
    loaded:resolveSavedVehicles()
    assertTrue(loaded:isNeverPark(1, fork.id))

    local streamId = world:newStream()
    parking:writeInitialClientState(streamId)
    local joined = TheContractorParking.new()
    joined:readInitialClientState(streamId)
    assertTrue(joined:isNeverPark(1, fork.id))

    parking:remapVehicle(fork.id, tractor.id)
    assertTrue(parking:isNeverPark(1, tractor.id) and not parking:isNeverPark(1, fork.id))
    parking:forgetFarm(1)
    assertEquals(next(parking.neverPark), nil)
end)

test("a machine with a load on is left where it stands, and the farm's told", function()
    local world, parking = setup()
    world.freeSpots = 10
    addMachine(world, { name = "Flatbed" }).isLoaded = true
    local tractor = addMachine(world, { name = "Tractor" })

    parking:parkAll(1)
    runAll(parking)

    assertEquals(table.concat(world.placed, ","), tostring(tractor.id))
    assertEquals(toldKeys(world), "tc_parking_leftLoaded,tc_parking_parkAllParked")
    assertEquals(world.told[1].arg, "Flatbed")
end)

test("a loaded trailer taken off as a tractor sets out is told of, though the run's quiet", function()
    local world, parking = setup()
    world.freeSpots = 10
    local flatbed = addMachine(world, { name = "Flatbed" })
    flatbed.isLoaded = true

    parking:parkMachines(1, { flatbed.id }, true)
    runAll(parking)

    assertEquals(#world.placed, 0)
    assertEquals(toldKeys(world), "tc_parking_leftLoaded")
end)

test("a loaded machine back from a job is unhitched and left in sight, the rest queued", function()
    local world, parking = setup()
    g_server = nil
    local flatbed = addMachine(world, { name = "Flatbed" })
    flatbed.isLoaded = true
    local tractor = addMachine(world, { name = "Tractor" })

    local rest = parking:leaveLoaded(1, { tractor.id, flatbed.id })

    assertEquals(table.concat(rest, ","), tostring(tractor.id))
    assertEquals(table.concat(world.unhitched, ","), tostring(flatbed.id))
    assertEquals(world.hiddenAny, false)
    assertEquals(toldKeys(world), "tc_parking_leftLoaded")
end)
