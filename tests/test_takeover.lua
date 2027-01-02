-- 200: taking a hired crew's job over where it stands. Only once the crew's
-- machines are out on the job's field; the AI's stopped and the crew goes
-- home through a cooldown with no machines in it, the machines stay where
-- they are, and the job carries on as the player's (allocated, progress
-- kept, nothing re-prepared). A haulage job's rig is brought out first and
-- joins the job's equipment, the player delivering the share left; if it
-- can't be, nothing changes.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    TCJobConsequences = {
        saveToXML = function() end,
        loadFromXML = function() end,
        writeReports = function() end,
        readReports = function() return {} end,
    }
    TCVehicleIds = { saveList = function() end, loadList = function() return {} end }
    math.clamp = math.clamp or function(value, low, high)
        return math.max(low, math.min(high, value))
    end

    world:load("src/business/Job.lua")
    world:load("src/business/Jobs.lua")
    world:load("src/business/YardBales.lua")
    world:load("src/business/YardHaul.lua")
    world:load("src/business/YardPallets.lua")
    world:load("src/business/YardAnimals.lua")
    world:load("src/business/Transport.lua")
    world:load("src/business/EmergencyRefuel.lua")
    world:load("src/util/TCLotInspections.lua")
    world:load("src/util/TCOwnJobPosting.lua")
    world:load("src/util/TCCropSilo.lua")
    world:load("src/util/TCVergeScan.lua")
    world:load("src/business/RoadsideVerges.lua")
    world:load("src/business/CropSpill.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/business/Allocation.lua")
    world:load("src/business/Logbook.lua")

    world.calls = {}
    local function record(name, result)
        return function(...)
            table.insert(world.calls, { name = name, args = { ... } })
            return result
        end
    end
    function world.called(name)
        for _, call in ipairs(world.calls) do
            if call.name == name then
                return call
            end
        end
        return nil
    end

    -- Positions: a vehicle's rootNode is itself, at its x, z.
    getWorldTranslation = function(node)
        return node.x or 0, 0, node.z or 0
    end
    -- Field 7 is on farmland 70, everywhere x < 100; the yard's beyond.
    local field = { getFarmland = function() return { id = 70 } end }
    g_fieldManager = {
        getFieldById = function(_, fieldId)
            return fieldId == 7 and field or nil
        end,
    }
    g_farmlandManager = {
        getFarmlandIdAtWorldPosition = function(_, x, z)
            return x < 100 and 70 or 1
        end,
    }

    world.hidden = {}
    TCEquipmentVisibility = {
        isVehicleHidden = function(vehicle) return world.hidden[vehicle.id] == true end,
    }
    TCVehicleLock = { refresh = record("refreshLock") }
    TCFieldPreparation = {
        recordSubsoiling = function() end, prepareFieldForJob = record("prepareField"),
        clearUpAfterJob = record("clearUp"),
    }
    TCJobProgress = { clearJob = record("clearProgress") }
    TCFieldAccess = { refresh = record("refreshAccess") }
    TCJobSupplies = { topUp = record("topUp") }
    TCJobAllocatedEvent = { new = function(job) return { job = job } end }
    AIMessageSuccessStoppedByUser = { new = function() return {} end }
    TheContractorWorker = { STATUS = { ASSIGNED = "assigned", IDLE = "idle", COOLDOWN = "cooldown" }, MAX_SKILL = 10 }
    -- The rig's brought out (or not, world.rigFails).
    TCJobSiteSetup = {
        bringOutHaulageRig = function(job, anchor)
            table.insert(world.calls, { name = "bringOutRig", anchor = anchor })
            return not world.rigFails
        end,
    }

    world:load("src/util/TCHaulage.lua")
    TCHaulage.emptyHarvestersAfterJob = record("emptyHarvesters")
    TCHaulage.resolveDeliveryStation = function() return { missions = {} } end
    TCHaulage.getDeliveryFillType = function() return 1 end
    TCHaulage.getRequiredLiters = function() return 10000 end

    local tc = g_currentMission.TheContractor
    tc.Jobs = TheContractorJobs.new()
    tc.Allocation = TheContractorAllocation.new()
    tc.Logbook = TheContractorLogbook.new()
    tc.Inbox = { removeMessagesForJob = function() end }

    world.workers = {}
    world.statuses = {}
    tc.Staff = {
        getWorker = function(_, farmId, workerId)
            return world.workers[workerId]
        end,
        setWorkerStatus = function(_, farmId, workerId, status)
            world.statuses[workerId] = status
        end,
    }
    tc.Dispatch = {
        isJobActive = function() return true end,
        stopJob = record("stopJob"),
        takeRanOutOfFill = record("forgetRanOut"),
        startJobForWorker = record("dispatch"),
    }
    -- Like the real one, takes the job's crew as it is now.
    tc.Cooldown = {
        startCooldown = function(_, job, crewOnly)
            table.insert(world.calls, { name = "cooldown", workerIds = job:getWorkerIds(), crewOnly = crewOnly })
        end,
    }
    tc.Parking = {
        returnVehicles = record("parkVehicles"),
        returnHiddenVehicles = record("parkHidden"),
    }
    return world, tc
end

local function addWorker(world, id, name)
    world.workers[id] = { id = id, name = name }
    return id
end

-- A hired crew's job on field 7, its tractor (self-propelled) and plough
-- out on the field unless def.x says otherwise.
local function addJob(world, tc, def)
    local job = TheContractorJob.new(def.id or 1, 1, def.jobType or "cultivate", 7, 1, 1, 1, 1000)
    job.state = def.state or TheContractorJob.STATE.IN_PROGRESS
    job.assignedWorkerId = def.workerId
    job.haulerWorkerId = def.haulerId
    job.completionPercentage = def.done or 0
    job.isTravelling = def.isTravelling == true
    job.includesHaulage = def.includesHaulage == true
    local tractor = world:addVehicle({ name = "Tractor" })
    tractor.spec_motorized = tractor.spec_motorized or {}
    tractor.x, tractor.z = def.x or 20, 20
    tractor.rootNode = tractor
    local plough = world:addVehicle({ name = "Plough" })
    plough.x, plough.z = (def.x or 20) - 5, 20
    plough.rootNode = plough
    job.assignedEquipmentIds = { tractor.id, plough.id }
    tc.Jobs:registerJob(job, false)
    return job, tractor, plough
end

-- When it can be taken over -------------------------------------------------------

test("a hired crew's job on the field can be taken over, allocated or in progress", function()
    local world, tc = setup()
    addWorker(world, 4, "Tom Smith")
    for i, state in ipairs({ TheContractorJob.STATE.ALLOCATED, TheContractorJob.STATE.IN_PROGRESS }) do
        local job = addJob(world, tc, { id = i, workerId = 4, state = state })
        assertEquals(TheContractorJobs.getTakeOverProblem(job), nil, state)
    end
end)

test("not while the crew's on the road, the kit's hidden, or it's back in the yard", function()
    local world, tc = setup()
    addWorker(world, 4, "Tom Smith")

    local travelling = addJob(world, tc, { id = 1, workerId = 4, isTravelling = true })
    assertEquals(TheContractorJobs.getTakeOverProblem(travelling), "tc_takeOver_problemNotThere")

    local rigging, _, plough = addJob(world, tc, { id = 2, workerId = 4 })
    world.hidden[plough.id] = true
    assertEquals(TheContractorJobs.getTakeOverProblem(rigging), "tc_takeOver_problemNotThere")

    local inYard = addJob(world, tc, { id = 3, workerId = 4, x = 500 })
    assertEquals(TheContractorJobs.getTakeOverProblem(inYard), "tc_takeOver_problemNotThere")

    -- A machine a client hasn't streamed in yet.
    local unseen = addJob(world, tc, { id = 4, workerId = 4 })
    world.objects[unseen.assignedEquipmentIds[2]] = nil
    assertEquals(TheContractorJobs.getTakeOverProblem(unseen), "tc_takeOver_problemNotThere")
    assertTrue(not tc.Jobs:takeOverJob(1, rigging.id, "Farmhand"), "the server refuses too")
    assertEquals(rigging.assignedWorkerId, 4)
end)

test("not a player's own job, an unallocated or finished one, or another farm's", function()
    local world, tc = setup()
    addWorker(world, 4, "Tom Smith")
    local playerJob = addJob(world, tc, { id = 1, state = TheContractorJob.STATE.ALLOCATED })
    assertEquals(TheContractorJobs.getTakeOverProblem(playerJob), "tc_takeOver_problemPlayer")

    for i, state in ipairs({ TheContractorJob.STATE.ACCEPTED, TheContractorJob.STATE.COMPLETED,
        TheContractorJob.STATE.MISSED }) do
        local job = addJob(world, tc, { id = 10 + i, workerId = 4, state = state })
        assertEquals(TheContractorJobs.getTakeOverProblem(job), "tc_takeOver_problemState", state)
        assertTrue(not tc.Jobs:takeOverJob(1, job.id, "Farmhand"))
    end
    assertEquals(TheContractorJobs.getTakeOverProblem(nil), "tc_takeOver_problemGone")

    local job = addJob(world, tc, { id = 20, workerId = 4 })
    assertTrue(not tc.Jobs:takeOverJob(2, job.id, "Farmhand"), "another farm's")
    assertEquals(job.assignedWorkerId, 4)
end)

-- Taking over ---------------------------------------------------------------

test("the job carries on as the player's, its machines and progress kept", function()
    local world, tc = setup()
    addWorker(world, 4, "Tom Smith")
    local job, tractor, plough = addJob(world, tc, { workerId = 4, done = 45 })

    assertTrue(tc.Jobs:takeOverJob(1, job.id, "Farmhand"))
    assertEquals(job.state, TheContractorJob.STATE.ALLOCATED)
    assertTrue(job:isPlayerDriven())
    assertEquals(job.allocatedPlayerName, "Farmhand")
    assertEquals(job.completionPercentage, 45, "progress kept")
    assertEquals(job.assignedEquipmentIds[1], tractor.id)
    assertEquals(job.assignedEquipmentIds[2], plough.id)
    assertTrue(not job.wasUnallocated)

    assertTrue(world.called("stopJob") ~= nil, "the AI's stopped")
    assertEquals(world.called("prepareField"), nil, "nothing re-prepared")
    assertEquals(world.called("clearUp"), nil)
    assertEquals(world.called("emptyHarvesters"), nil, "the crop in the tank is the player's")
    assertEquals(world.called("parkVehicles"), nil, "the machines aren't sent home")
    assertEquals(world.called("parkHidden"), nil)
    assertTrue(world.called("refreshLock") ~= nil, "unlocked")
    assertTrue(world.called("refreshAccess") ~= nil)
    assertEquals(world.called("bringOutRig"), nil, "no haulage rig on this job")
end)

test("the crew goes home through a cooldown with no machines in it", function()
    local world, tc = setup()
    addWorker(world, 4, "Tom Smith")
    addWorker(world, 5, "Ann Jones")
    local job = addJob(world, tc, { workerId = 4, haulerId = 5, done = 0 })

    tc.Jobs:takeOverJob(1, job.id, "Farmhand")
    local cooldown = world.called("cooldown")
    assertTrue(cooldown ~= nil, "even with nothing done: they're out on the field")
    assertTrue(cooldown.crewOnly)
    assertEquals(#cooldown.workerIds, 2)
    assertEquals(job.assignedWorkerId, nil)
    assertEquals(job.haulerWorkerId, nil)
end)

test("a job on hold (supplies, or ADS) is taken over with its hold cleared", function()
    local world, tc = setup()
    addWorker(world, 4, "Tom Smith")
    local job = addJob(world, tc, { workerId = 4, done = 30 })
    job.supplyStatus = "needsService"
    job.supplyFillTypeName = "Tractor"

    assertTrue(tc.Jobs:takeOverJob(1, job.id, "Farmhand"))
    assertEquals(job.supplyStatus, nil)
end)

test("tcJob state <job> allocated from in progress is a take-over", function()
    local world, tc = setup()
    addWorker(world, 4, "Tom Smith")
    local job = addJob(world, tc, { workerId = 4, done = 20 })

    assertTrue(tc.Jobs:forceJobState(1, job.id, TheContractorJob.STATE.ALLOCATED, "Farmhand"))
    assertTrue(job:isPlayerDriven())
    assertEquals(job.allocatedPlayerName, "Farmhand")

    local inYard = addJob(world, tc, { id = 2, workerId = 4, x = 500 })
    assertTrue(not tc.Jobs:forceJobState(1, inYard.id, TheContractorJob.STATE.ALLOCATED, "Farmhand"))
    assertEquals(inYard.state, TheContractorJob.STATE.IN_PROGRESS)
end)

-- Haulage ---------------------------------------------------------------------

test("a haulage job's rig is brought out beside the field machine and joins the job", function()
    local world, tc = setup()
    addWorker(world, 4, "Tom Smith")
    addWorker(world, 5, "Ann Jones")
    local job, combine = addJob(world, tc, { jobType = "harvest", includesHaulage = true, workerId = 4,
        haulerId = 5, done = 60 })
    local haulTractor = world:addVehicle({ name = "Haul tractor" })
    local trailer = world:addVehicle({ name = "Trailer" })
    job.haulageEquipmentIds = { haulTractor.id, trailer.id }
    job.requiredLiters = 5000

    assertTrue(tc.Jobs:takeOverJob(1, job.id, "Farmhand"))
    assertEquals(world.called("bringOutRig").anchor, combine, "beside the self-propelled machine")
    assertEquals(#job.haulageEquipmentIds, 0)
    assertEquals(#job.assignedEquipmentIds, 4)
    assertEquals(job.assignedEquipmentIds[3], haulTractor.id)
    assertEquals(job.assignedEquipmentIds[4], trailer.id)

    -- The crew's carting didn't count: the player delivers what's left.
    assertTrue(job:needsPlayerDelivery())
    assertNear(job.requiredLiters, 4000, 0.01)
    assertEquals(job.deliveredLiters, 0)
end)

test("a rig that can't be brought out leaves everything as it was", function()
    local world, tc = setup()
    addWorker(world, 4, "Tom Smith")
    addWorker(world, 5, "Ann Jones")
    local job = addJob(world, tc, { jobType = "harvest", includesHaulage = true, workerId = 4, haulerId = 5 })
    local haulTractor = world:addVehicle({ name = "Haul tractor" })
    job.haulageEquipmentIds = { haulTractor.id }
    world.rigFails = true

    assertTrue(not tc.Jobs:takeOverJob(1, job.id, "Farmhand"))
    assertEquals(job.assignedWorkerId, 4)
    assertEquals(job.state, TheContractorJob.STATE.IN_PROGRESS)
    assertEquals(#job.haulageEquipmentIds, 1)
    assertEquals(world.called("stopJob"), nil)
    assertEquals(world.called("cooldown"), nil)
end)

-- Logbook and save -----------------------------------------------------------------

test("the crew goes on the logbook as the earlier crew, the tanks staying with the job", function()
    local world, tc = setup()
    addWorker(world, 4, "Tom Smith")
    local job = addJob(world, tc, { workerId = 4, done = 30 })
    tc.Logbook.pendingByJobId[job.id] = { start = {}, supplies = { SEEDS = 500 }, tanksCounted = true }

    tc.Jobs:takeOverJob(1, job.id, "Farmhand")
    local pending = tc.Logbook.pendingByJobId[job.id]
    assertEquals(pending.earlierCrew, "Tom Smith")
    assertTrue(pending.tanksCounted, "what's in the tanks is taken off when the job ends")
    assertEquals(pending.supplies.SEEDS, 500)
end)

test("a taken-over job saves as the player's", function()
    local world, tc = setup()
    addWorker(world, 4, "Tom Smith")
    local job = addJob(world, tc, { workerId = 4, done = 40 })
    tc.Jobs:takeOverJob(1, job.id, "Farmhand")

    local xmlFile = {}
    tc.Jobs:saveToXmlFile(xmlFile)
    local loaded = TheContractorJobs.new()
    loaded:loadFromXMLFile(xmlFile)
    local copy = loaded:getJob(1, job.id)
    assertEquals(copy.state, TheContractorJob.STATE.ALLOCATED)
    assertTrue(copy:isPlayerDriven())
    assertEquals(copy.allocatedPlayerName, "Farmhand")
    assertEquals(copy.completionPercentage, 40)
end)

test("a field done enough is finished by the crew as their AI stops, not taken over", function()
    local world, tc = setup()
    addWorker(world, 4, "Tom Smith")
    local job = addJob(world, tc, { workerId = 4, done = 99 })
    -- The clean stop's judged a finish (Dispatch:onAIJobStopped).
    tc.Dispatch.stopJob = function()
        job.state = TheContractorJob.STATE.COMPLETED
    end

    assertTrue(not tc.Jobs:takeOverJob(1, job.id, "Farmhand"))
    assertEquals(job.assignedWorkerId, 4, "theirs to the end")
    assertEquals(world.called("cooldown"), nil, "the completion sends them home")
    assertEquals(tc.Logbook.pendingByJobId[job.id], nil)
end)
