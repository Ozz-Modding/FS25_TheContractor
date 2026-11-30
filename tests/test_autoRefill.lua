-- The autoRefill setting: on (the default), job tanks are filled from the
-- farm's stock (032, 063); off, nothing is ever put in for the player, an
-- empty tank holds the job as "needsFill", and a hired worker carries on a
-- minute after the player has filled it.

local fakes = dofile("tests/fakes.lua")

local function setup(autoRefill)
    local world = stubs.install()
    fakes.installContractor(world)
    -- Settings.lua reads vanilla's on/off texts as it loads.
    local getText = g_i18n.getText
    g_i18n.getText = function(i18n, key)
        if key == "ui_on" or key == "ui_off" then
            return key
        end
        return getText(i18n, key)
    end
    world:load("src/business/Settings.lua")
    g_i18n.getText = getText
    local settings = TheContractorSettings.new()
    if autoRefill ~= nil then
        settings:set("autoRefill", autoRefill)
    end
    g_currentMission.TheContractor.Settings = settings
    return world
end

local function poll()
    TCJobSupplies.update(TCJobSupplies.POLL_INTERVAL_MS)
end

local function addTractor(world, dieselLevel)
    return world:addVehicle({ name = "Tractor", dieselUsagePerHour = 40, dieselCapacity = 400, dieselLevel = dieselLevel })
end

local function dieselLevel(vehicle)
    return vehicle:getFillUnitFillLevel(vehicle.spec_motorized.consumersByFillType[FillType.DIESEL].fillUnitIndex)
end

local function addSprayer(world, level)
    fakes.JOB_TYPES.fertilize = { implementSpec = "spec_sprayer", supplyFillTypeNames = { "FERTILIZER" } }
    TCEquipmentClass.isJobImplement = function(vehicle)
        return vehicle.spec_sprayer ~= nil
    end
    local sprayer = world:addVehicle({ name = "Sprayer", fillUnits = { { capacity = 1000, level = level,
        fillType = level > 0 and FillType.FERTILIZER or nil, supported = { FillType.FERTILIZER } } } })
    sprayer.spec_sprayer = { fillUnitIndex = 1 }
    return sprayer
end

test("by default a hired worker's low tank is still topped up from stock", function()
    local world = setup()
    local tractor = addTractor(world, 90)
    world:addStorage({ levels = { [FillType.DIESEL] = 250 } })
    world:addJob({ workerId = 3, vehicles = { tractor }, working = true })

    poll()

    assertEquals(dieselLevel(tractor), 340, "tank")
end)

test("off: a low tank is left alone while the worker carries on", function()
    local world = setup(false)
    local tractor = addTractor(world, 90)
    local storage = world:addStorage({ levels = { [FillType.DIESEL] = 250 } })
    local job = world:addJob({ workerId = 3, vehicles = { tractor }, working = true })

    poll()

    assertEquals(dieselLevel(tractor), 90, "tank")
    assertEquals(storage:getFillLevel(FillType.DIESEL), 250, "storage")
    assertEquals(job.supplyStatus, nil, "status")
    assertEquals(#world.paused, 0, "paused")
end)

test("off: a tank run dry holds the job for the player to fill, though there's stock, with no restock notice",
    function()
        local world = setup(false)
        local tractor = addTractor(world, 0)
        local storage = world:addStorage({ levels = { [FillType.DIESEL] = 250 } })
        local job = world:addJob({ workerId = 3, vehicles = { tractor }, working = true })

        poll()

        assertEquals(job.supplyStatus, TCJobSupplies.STATUS.NEEDS_FILL, "status")
        assertEquals(job.supplyFillTypeName, "DIESEL", "fill type")
        assertEquals(world.paused[1], job.id, "paused")
        assertEquals(dieselLevel(tractor), 0, "tank")
        assertEquals(storage:getFillLevel(FillType.DIESEL), 250, "storage")
        assertEquals(#g_currentMission.TheContractor.Notices:getNotices(1), 0, "notices")
    end)

test("off: setting off loads nothing, so there's no loading time", function()
    local world = setup(false)
    local sprayer = addSprayer(world, 400)
    local storage = world:addStorage({ levels = { [FillType.FERTILIZER] = 5000 } })
    local job = world:addJob({ jobType = "fertilize", workerId = 3, vehicles = { sprayer },
        state = TheContractorJob.STATE.ALLOCATED })

    local loaded, status, _, fuelLoaded = TCJobSupplies.topUp(job)

    assertEquals(loaded, 0, "loaded")
    assertEquals(fuelLoaded, 0, "diesel loaded")
    assertEquals(status, nil, "status")
    assertEquals(sprayer.fillUnits[1].level, 400, "sprayer")
    assertEquals(storage:getFillLevel(FillType.FERTILIZER), 5000, "storage")
    assertEquals(#world.suppliesLogged, 0, "nothing logged as loaded")
end)

test("off: a player-driven job's empty sprayer isn't filled at allocation, and the job shows it needs filling",
    function()
        local world = setup(false)
        local sprayer = addSprayer(world, 0)
        world:addStorage({ levels = { [FillType.FERTILIZER] = 5000 } })
        local job = world:addJob({ jobType = "fertilize", vehicles = { sprayer } })

        local loaded, status, fillTypeName = TCJobSupplies.topUp(job)

        assertEquals(loaded, 0, "loaded")
        assertEquals(status, TCJobSupplies.STATUS.NEEDS_FILL, "status")
        assertEquals(fillTypeName, "FERTILIZER", "fill type")
        assertEquals(sprayer.fillUnits[1].level, 0, "sprayer")
    end)

test("off: a tank holding the wrong product is still called out as that", function()
    local world = setup(false)
    local sprayer = addSprayer(world, 0)
    sprayer.fillUnits[1].level = 300
    sprayer.fillUnits[1].fillType = FillType.DIESEL
    local job = world:addJob({ jobType = "fertilize", vehicles = { sprayer } })

    local _, status = TCJobSupplies.topUp(job)

    assertEquals(status, TCJobSupplies.STATUS.WRONG_FILL, "status")
end)

-- Dispatch: the worker carries on a minute after the player's filled it -----

local function setupDispatch()
    local world = setup(false)
    world:load("src/business/Dispatch.lua")
    TCJobSiteSetup = { selectJobSeed = function() end, detachForeignImplements = function() return {} end }
    TCADSWorkerRefusal = {
        getRefusedVehicle = function() return nil end,
        isHoldStatus = function() return false end,
    }
    TCEquipmentVisibility = { setVisibleEverywhere = function() end }
    TCVehicleLock = { refresh = function() end }
    TCJobConsequences = { recordStartCondition = function() end }
    local tc = g_currentMission.TheContractor
    tc.Parking = { removeVehicles = function() end, parkMachines = function() end }
    tc.Jobs.markWorkStarted = function() end
    return world, TheContractorDispatch.new()
end

test("off: a held worker waits a minute from the tank being filled, and the wait starts over if it's empty again",
    function()
        local world, dispatch = setupDispatch()
        local tractor = addTractor(world, 0)
        local job = world:addJob({ workerId = 3, vehicles = { tractor } })

        g_time = 1000
        dispatch:startJobForWorker(job, true)
        assertEquals(job.supplyStatus, TCJobSupplies.STATUS.NEEDS_FILL, "held")
        assertEquals(dispatch:isJobActive(job), false, "not out")

        -- The player fills it.
        tractor.fillUnits[1].level = 200
        g_time = 2000
        dispatch:startJobForWorker(job, true)
        assertEquals(job.supplyStatus, TCJobSupplies.STATUS.NEEDS_FILL, "waiting out the minute")
        assertEquals(dispatch:isJobActive(job), false, "still not out")

        -- Empty again part-way (they took it back out): the wait starts over.
        tractor.fillUnits[1].level = 0
        g_time = 30000
        dispatch:startJobForWorker(job, true)
        tractor.fillUnits[1].level = 200
        g_time = 40000
        dispatch:startJobForWorker(job, true)
        g_time = 40000 + TheContractorDispatch.FILL_GRACE_MS - 1
        dispatch:startJobForWorker(job, true)
        assertEquals(dispatch:isJobActive(job), false, "a minute from the second fill, not the first")

        g_time = 40000 + TheContractorDispatch.FILL_GRACE_MS
        dispatch:startJobForWorker(job, true)
        assertEquals(job.supplyStatus, nil, "off hold")
        assertTrue(dispatch:isJobActive(job), "back out to work")
        g_time = nil
    end)

test("off: a worker whose tanks have something in sets off straight away", function()
    local world, dispatch = setupDispatch()
    local job = world:addJob({ workerId = 3, vehicles = { addTractor(world, 200) } })

    dispatch:startJobForWorker(job, true)

    assertEquals(job.supplyStatus, nil, "status")
    assertTrue(dispatch:isJobActive(job), "out to work")
end)
