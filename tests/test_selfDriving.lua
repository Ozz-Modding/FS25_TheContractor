-- Driving it yourself (206): "Myself" in 037's driver picker. A self
-- binding is the vehicle's driver (no wage, no picker on a hand-off) but no
-- worker's: no status, growth or logbook session. Leaving the cab stops the
-- vehicle and tells that player; a vehicle saved self-driven isn't resumed
-- after the load.

local function setup()
    local world = stubs.install()

    -- Recorded before the module wraps it (vanilla clears the controller).
    Enterable = {
        onPlayerLeaveVehicle = function(vehicle)
            vehicle.spec_enterable.isControlled = false
            vehicle.spec_enterable.controllerUserId = 0
        end,
    }
    AIMessageSuccessStoppedByUser = {
        new = function()
            return { stoppedByUser = true }
        end,
    }
    world.notices = {}
    world.sent = {}
    TCDriverNoticeEvent = {
        new = function(farmId, textKey, vehicleName)
            return { farmId = farmId, textKey = textKey }
        end,
        showNotification = function(farmId, textKey)
            table.insert(world.notices, { farmId = farmId, textKey = textKey })
        end,
    }
    TCDriverBindingEvent = {
        new = function(vehicleId, farmId, workerId, isBound, userId)
            return { vehicleId = vehicleId, workerId = workerId, userId = userId, isBound = isBound }
        end,
    }
    TCVehicleLock = {
        isLocked = function()
            return false
        end,
    }
    world.adDriving = {}
    TCAutoDrive = {
        isDriving = function(vehicle)
            return world.adDriving[vehicle] == true
        end,
    }
    TheContractorWorker = { STATUS = { DRIVING = "driving", IDLE = "idle" } }
    TheContractor = { SaveKey = "theContractor" }
    TheContractorWorkingHours = {
        isAvailable = function()
            return true
        end,
    }

    world:load("src/business/Drivers.lua")

    world.statuses = {}
    world.rolls = 0
    world.logbookSessions = 0
    world.workers = { [1] = { id = 1, name = "John White" } }
    g_currentMission.getEffectiveTimeScale = function()
        return 1
    end
    g_currentMission.playerUserId = 5
    world.users = {}
    g_currentMission.userManager = {
        getUserByUserId = function(_, userId)
            return world.users[userId]
        end,
    }
    g_currentMission.TheContractor = {
        Company = {
            hasCompany = function()
                return true
            end,
        },
        Staff = {
            workersByFarm = { [1] = world.workers },
            getWorker = function(_, farmId, workerId)
                return world.workers[workerId]
            end,
            setWorkerStatus = function(_, farmId, workerId, status)
                table.insert(world.statuses, { workerId = workerId, status = status })
            end,
            growWorker = function()
                world.rolls = world.rolls + 1
            end,
        },
        Logbook = {
            onDriverBound = function()
                world.logbookSessions = world.logbookSessions + 1
            end,
            onDriverReleased = function() end,
            noteDriverActivity = function() end,
        },
        resolveSavedVehicles = function() end,
    }

    local drivers = TheContractorDrivers.new()
    drivers.loadedBindings = nil
    g_currentMission.TheContractor.Drivers = drivers
    return world, drivers
end

-- A tractor with userId in its cab (or nobody, userId nil).
local function addTractor(world, userId)
    local vehicle = {
        isServer = true,
        isAIActive = false,
        uniqueId = "vehicle" .. world.nextObjectId,
        spec_enterable = { isControlled = userId ~= nil, controllerUserId = userId or 0 },
        stopped = {},
    }
    function vehicle:getRootVehicle()
        return self
    end
    function vehicle:getChildVehicles()
        return { self }
    end
    function vehicle:getOwnerFarmId()
        return 1
    end
    function vehicle:getFullName()
        return "Tractor"
    end
    function vehicle:getUniqueId()
        return self.uniqueId
    end
    function vehicle:getIsAIActive()
        return self.isAIActive
    end
    function vehicle:stopCurrentAIJob(aiMessage)
        self.isAIActive = false
        table.insert(self.stopped, aiMessage)
    end
    function vehicle:stopAutoDrive()
        world.adDriving[self] = nil
        self.adStopped = true
    end
    world:register(vehicle)
    table.insert(g_currentMission.vehicleSystem.vehicles, vehicle)
    return vehicle
end

test("the player in the cab can drive it themselves, as its driver but no worker's", function()
    local world, drivers = setup()
    local tractor = addTractor(world, 5)

    assertTrue(drivers:assignDriver(1, nil, tractor, 5), "assigned")

    local binding = drivers:getBinding(tractor)
    assertTrue(TheContractorDrivers.isSelfBinding(binding), "self binding")
    assertEquals(binding.workerId, nil)
    assertTrue(drivers:hasDriver(tractor), "a driver for the gates and the wage")
    assertEquals(drivers:getStartCheck(tractor), TheContractorDrivers.START.ALLOWED, "a hand-off needs no picker")
    assertEquals(#world.statuses, 0, "no worker status")
    assertEquals(world.logbookSessions, 0, "no staff driver session")
end)

test("someone who isn't in the cab can't drive it themselves", function()
    local world, drivers = setup()
    local tractor = addTractor(world, 7)

    assertEquals(drivers:assignDriver(1, nil, tractor, 5), false)
    assertEquals(drivers:getBinding(tractor), nil)
    assertEquals(world.notices[1].textKey, "tc_drivers_notInCab")
end)

test("driving yourself for hours grows nobody", function()
    local world, drivers = setup()
    local tractor = addTractor(world, 5)
    drivers:assignDriver(1, nil, tractor, 5)
    tractor.isAIActive = true

    for _ = 1, 30 do
        drivers:update(10 * 60 * 1000)
    end
    tractor.isAIActive = false
    drivers:update(TheContractorDrivers.RELEASE_GRACE_MS)

    assertEquals(drivers:getBinding(tractor), nil, "released once nothing drives it")
    assertEquals(world.rolls, 0)
    assertEquals(#world.statuses, 0)
end)

test("leaving the cab stops the AI and tells the player", function()
    local world, drivers = setup()
    local tractor = addTractor(world, 5)
    drivers:assignDriver(1, nil, tractor, 5)
    tractor.isAIActive = true

    Enterable.onPlayerLeaveVehicle(tractor)

    assertEquals(tractor.isAIActive, false, "AI stopped")
    assertTrue(tractor.stopped[1].stoppedByUser, "as stopped by the user")
    assertEquals(drivers:getBinding(tractor), nil, "freed at once")
    assertEquals(#world.notices, 1)
    assertEquals(world.notices[1].textKey, "tc_drivers_selfLeftCab")
end)

test("leaving stops AutoDrive too, and a joined player is told on their own machine", function()
    local world, drivers = setup()
    local connection = {
        sendEvent = function(_, event)
            table.insert(world.sent, event)
        end,
    }
    world.users[9] = {
        getConnection = function()
            return connection
        end,
    }
    local tractor = addTractor(world, 9)
    drivers:assignDriver(1, nil, tractor, 9)
    world.adDriving[tractor] = true

    Enterable.onPlayerLeaveVehicle(tractor)

    assertTrue(tractor.adStopped, "AutoDrive stopped")
    assertEquals(#world.notices, 0, "not the host's notice")
    assertEquals(#world.sent, 1)
    assertEquals(world.sent[1].textKey, "tc_drivers_selfLeftCab")
end)

test("leaving a vehicle a worker's driving changes nothing", function()
    local world, drivers = setup()
    local tractor = addTractor(world, 5)
    drivers:assignDriver(1, 1, tractor)
    tractor.isAIActive = true

    Enterable.onPlayerLeaveVehicle(tractor)

    assertEquals(tractor.isAIActive, true)
    assertEquals(drivers:getBinding(tractor).workerId, 1)
    assertEquals(#world.notices, 0)
end)

test("saved while driven yourself, it isn't resumed after the load", function()
    local world, drivers = setup()
    local tractor = addTractor(world, 5)
    local workerTractor = addTractor(world, nil)
    drivers:assignDriver(1, nil, tractor, 5)
    drivers:assignDriver(1, 1, workerTractor)

    local xmlFile = {}
    drivers:saveToXmlFile(xmlFile)

    local loaded = TheContractorDrivers.new()
    g_currentMission.TheContractor.Drivers = loaded
    loaded:loadFromXMLFile(xmlFile)

    assertTrue(loaded:wasSelfDrivenAtSave(tractor), "marked")
    assertEquals(loaded:getBinding(tractor), nil, "nobody's driving it")
    assertEquals(loaded:getBinding(workerTractor).workerId, 1, "the worker's binding comes back")
    assertEquals(loaded:wasSelfDrivenAtSave(workerTractor), false)

    loaded:update(TheContractorDrivers.LOAD_RELEASE_GRACE_MS)
    assertEquals(loaded:wasSelfDrivenAtSave(tractor), false, "forgotten after the load's grace")
end)

test("a self binding reaches a joining client", function()
    local world, drivers = setup()
    local tractor = addTractor(world, 5)
    drivers:assignDriver(1, nil, tractor, 5)

    local stream = world:newStream()
    drivers:writeInitialClientState(stream)
    local client = TheContractorDrivers.new()
    client:readInitialClientState(stream)

    local binding = client.bindingsByVehicleId[tractor.id]
    assertEquals(binding.userId, 5)
    assertEquals(binding.workerId, nil)
end)

test("Myself is offered first, only to a player in the vehicle", function()
    local world, drivers = setup()
    MessageDialog = { new = function() return {} end }
    world:load("src/gui/TCDriverPickerDialog.lua")
    local tractor = addTractor(world, 5)
    local workers = { { name = "Zoe" }, { name = "Adam" } }

    g_localPlayer = { getCurrentVehicle = function() return tractor end }
    local rows = TCDriverPickerDialog.getRows(tractor, workers)
    assertEquals(#rows, 3)
    assertTrue(rows[1].isSelf, "Myself first")
    assertEquals(rows[2].worker.name, "Adam")

    g_localPlayer = { getCurrentVehicle = function() return nil end }
    rows = TCDriverPickerDialog.getRows(tractor, workers)
    assertEquals(#rows, 2, "on foot: staff only")
    assertEquals(#TCDriverPickerDialog.getRows(tractor, {}), 0, "on foot with no staff: nothing")

    g_localPlayer = { getCurrentVehicle = function() return tractor end }
    assertEquals(#TCDriverPickerDialog.getRows(tractor, {}), 1, "in the cab with no staff: Myself")
end)

test("driving yourself keeps your own character in the seat", function()
    local world, drivers = setup()
    Enterable.setRandomVehicleCharacter = function() end
    world:load("src/util/TCWorkerAppearance.lua")
    local tractor = addTractor(world, 5)
    tractor.spec_enterable.vehicleCharacter = {}
    tractor.setVehicleCharacter = function(self, style)
        self.characterSet = style
    end
    drivers:assignDriver(1, nil, tractor, 5)

    local helperUsed = false
    TCWorkerAppearance.setRandomVehicleCharacter(tractor, function()
        helperUsed = true
    end, {})

    assertEquals(helperUsed, false, "no helper")
    assertEquals(tractor.characterSet, nil, "seat left as it is")
    assertEquals(TCWorkerAppearance.getWorkerOnVehicle(tractor), nil, "no worker on it")
end)
