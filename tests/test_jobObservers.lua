-- 216, 256: observers on jobs. Who can go (own staff only, free, not on the
-- crew, with a hired crew or the player on field work, never on an attend
-- job), one a job; they go busy
-- with the crew and come back with it (the cooldown takes them too);
-- unallocating, a take-over and a miss send them home with nothing learnt;
-- someone leaving the roster comes off the job; a completed job teaches them
-- a share of the operator's step, only where the operator's better and
-- never past a point under the operator, and the player's own driving counts
-- as a set lead over the observer, for the share of it they saw; and the list goes to clients and
-- into the save.

-- Jobs, Allocation and Observers for real; the staff faked, recording
-- statuses. -----------------------------------------------------------------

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
    TheContractorWorker = {
        STATUS = { ASSIGNED = "assigned", IDLE = "idle", COOLDOWN = "cooldown" },
        MAX_SKILL = 10,
    }
    TheContractorStaff = { isTemp = function(worker) return worker ~= nil and worker.agency ~= nil end }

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
    world:load("src/business/Observers.lua")
    world:load("src/util/TCADSWorkerRefusal.lua")
    TCADSWorkerRefusal.getEnv = function() return nil end
    world:load("src/business/WorkingHours.lua")
    -- 097: midday, so idle workers are at work.
    g_currentMission.environment = { currentMonotonicDay = 1, dayTime = 12 * 3600000, daysPerPeriod = 1 }

    TCFieldPreparation = { recordSubsoiling = function() end, prepareFieldForJob = function() end, clearUpAfterJob = function() end }
    TCJobProgress = { clearJob = function() end }
    TCFieldAccess = { refresh = function() end }
    TCVehicleLock = { refresh = function() end }
    TCJobSupplies = { topUp = function() end }
    TCHaulage = {
        startDelivery = function() end,
        resumeDelivery = function() end,
        stopDelivery = function() end,
        emptyHarvestersAfterJob = function() end,
    }
    world.broadcasts = {}
    TCJobAllocatedEvent = { new = function(job) return { allocated = job.id } end }
    g_server = { broadcastEvent = function(_, event) table.insert(world.broadcasts, event) end }
    AIMessageSuccessStoppedByUser = { new = function() return {} end }
    TCEquipmentClass = {
        isTractor = function() return true end,
        isHarvester = function() return false end,
        isTrailerFor = function() return false end,
    }

    local tc = g_currentMission.TheContractor
    tc.Jobs = TheContractorJobs.new()
    tc.Allocation = TheContractorAllocation.new()
    tc.Allocation.getMissingFromSelection = function() return {} end
    tc.Allocation.isVehicleFree = function() return true end
    tc.Allocation.previewWorkerCapability = function() return TheContractorAllocation.CAPABILITY.CAPABLE end
    tc.Parking = { leaveLoaded = function(_, _, vehicleIds) return vehicleIds end,
        isPending = function() return false end,
        sendToShop = function() return {} end,
        returnVehicles = function() end,
        returnHiddenVehicles = function() end,
    }
    tc.Logbook = { onCrewChanged = function() end }

    world.workers = {}
    world.statuses = {}
    tc.Staff = {
        getWorker = function(_, farmId, workerId)
            return world.workers[workerId]
        end,
        getRoster = function(_, farmId)
            local roster = {}
            for _, worker in pairs(world.workers) do
                table.insert(roster, worker)
            end
            table.sort(roster, function(a, b) return a.id < b.id end)
            return roster
        end,
        setWorkerStatus = function(_, farmId, workerId, status)
            world.statuses[workerId] = status
            if world.workers[workerId] ~= nil then
                world.workers[workerId].status = status
            end
        end,
    }
    -- active: the crew's out (on the road, or the AI running).
    world.active = {}
    tc.Dispatch = {
        isJobActive = function(_, job) return world.active[job.id] == true end,
        stopJob = function() end,
        takeRanOutOfFill = function() end,
        startJobForWorker = function() end,
    }
    -- Takes whoever the job sends home, as the real one does.
    world.cooldowns = {}
    tc.Cooldown = {
        startCooldown = function(_, job, crewOnly)
            table.insert(world.cooldowns, { workerIds = job:getCrewAndObserverIds(), crewOnly = crewOnly })
        end,
    }
    return world, tc
end

local function addWorker(world, id, def)
    def = def or {}
    local worker = { id = id, farmId = 1, name = "Worker " .. id, status = def.status or "idle", agency = def.agency }
    function worker:isIdle() return self.status == "idle" end
    world.workers[id] = worker
    return worker
end

local function addJob(tc, def)
    def = def or {}
    local job = TheContractorJob.new(def.id or 1, 1, def.jobType or "cultivate", 7, 1, 1, 1, 1000)
    job.state = def.state or TheContractorJob.STATE.ACCEPTED
    tc.Jobs:registerJob(job, false)
    return job
end

-- A job allocated to worker 1 with observers 2 and 3.
local function allocateWithObservers(world, tc, observerIds)
    addWorker(world, 1)
    addWorker(world, 2)
    addWorker(world, 3)
    local job = addJob(tc)
    local tractor = world:addVehicle({ name = "Tractor" })
    assertTrue(tc.Allocation:allocateJob(1, job.id, { 1 }, { tractor.id }, {}, false, "Farmhand",
        observerIds or { 2 }))
    return job
end

-- Who can go -------------------------------------------------------------------

test("a crew's job takes observers, or the player's on field work, never an attend job", function()
    local _, tc = setup()
    local job = addJob(tc)
    assertTrue(TheContractorObservers.canHaveObservers(job, 1))
    assertTrue(TheContractorObservers.canHaveObservers(job, nil), "the player, on a field")
    for i, jobType in ipairs({ "flyTipping", "strawDelivery", "yardBales", "roadsideVerge" }) do
        local other = addJob(tc, { id = 10 + i, jobType = jobType })
        assertTrue(not TheContractorObservers.canHaveObservers(other, nil), jobType)
    end
    local wrap = addJob(tc, { id = 20, jobType = "baleWrap" })
    assertTrue(TheContractorObservers.canHaveObservers(wrap, nil), "field work only the player can do")

    local attend = addJob(tc, { id = 2, jobType = "attendAuction" })
    assertTrue(not TheContractorObservers.canHaveObservers(attend, 1), "nothing riding on it")

    local workshop = addJob(tc, { id = 3 })
    workshop.workshop = { vehicleName = "Tractor" }
    assertTrue(not TheContractorObservers.canHaveObservers(workshop, 1), "a workshop job has no crew")
end)

test("an observer is one of the farm's own, free, and not on the crew", function()
    local world, tc = setup()
    local job = addJob(tc)
    local free = addWorker(world, 2)
    local temp = addWorker(world, 3, { agency = { availableMonths = 1 } })
    local busy = addWorker(world, 4, { status = "assigned" })

    assertTrue(TheContractorObservers.isEligible(job, free, { 1 }, {}))
    assertTrue(not TheContractorObservers.isEligible(job, temp, { 1 }, {}), "a temp")
    assertTrue(not TheContractorObservers.isEligible(job, busy, { 1 }, {}), "busy elsewhere")
    assertTrue(TheContractorObservers.isEligible(job, busy, { 1 }, { 4 }), "busy observing this one")
    assertTrue(not TheContractorObservers.isEligible(job, free, { 2 }, {}), "on the crew")
end)

test("allocating takes the observer along, busy with the crew, one at most", function()
    local world, tc = setup()
    addWorker(world, 4)
    local job = allocateWithObservers(world, tc, { 2, 3, 4 })

    assertEquals(#job.observerWorkerIds, 1, "one at most")
    assertEquals(job.observerWorkerIds[1], 2)
    assertEquals(world.statuses[1], "assigned")
    assertEquals(world.statuses[2], "assigned")
    assertEquals(world.statuses[3], nil, "left behind")
    assertEquals(world.statuses[4], nil, "left behind")
    assertEquals(TheContractorObservers.getObservedJob(1, 2), job)
    assertEquals(TheContractorObservers.getObservedJob(1, 1), nil, "crew, not observing")
    assertTrue(TheContractorObservers.isEligible(job, world.workers[4], { 1 }, {}), "the one left behind is still free")
end)

test("someone who can't go is left behind without refusing the allocation", function()
    local world, tc = setup()
    addWorker(world, 1)
    addWorker(world, 2, { agency = { availableMonths = 1 } })
    local job = addJob(tc)
    local tractor = world:addVehicle({ name = "Tractor" })

    assertTrue(tc.Allocation:allocateJob(1, job.id, { 1 }, { tractor.id }, {}, false, "Farmhand", { 2, 1 }))
    assertEquals(#job.observerWorkerIds, 0, "a temp, and the operator")
    assertEquals(world.statuses[2], nil)
end)

-- 256: a job the player does themselves, with observer 2.
local function allocateToPlayer(world, tc)
    addWorker(world, 2)
    addWorker(world, 3)
    local job = addJob(tc)
    local tractor = world:addVehicle({ name = "Tractor" })
    assertTrue(tc.Allocation:allocateJob(1, job.id, {}, { tractor.id }, {}, false, "Farmhand", { 2 }))
    return job
end

test("the player can take an observer, changed at any time while it's theirs", function()
    local world, tc = setup()
    local job = allocateToPlayer(world, tc)
    assertEquals(table.concat(job.observerWorkerIds, ","), "2")
    assertEquals(world.statuses[2], "assigned")
    assertTrue(job:isPlayerDriven())

    job.completionPercentage = 40
    TheContractorObservers.noteDriving(job, 1000, true)
    assertTrue(TheContractorObservers.setObservers(1, job.id, { 3 }))
    assertEquals(world.statuses[2], "idle")
    assertEquals(world.statuses[3], "assigned")
    assertEquals(TheContractorObservers.getObservedShare(job), 0, "nothing seen by the new one yet")
    TheContractorObservers.noteDriving(job, 1000, true)
    assertNear(TheContractorObservers.getObservedShare(job), 0.6, 1e-9, "only what was left")
end)

test("what's observed is the player's share of the driving", function()
    local world, tc = setup()
    local job = allocateToPlayer(world, tc)
    assertEquals(TheContractorObservers.getObservedShare(job), 0, "no driving")
    TheContractorObservers.noteDriving(job, 3000, true)
    assertEquals(TheContractorObservers.getObservedShare(job), 1)
    TheContractorObservers.noteDriving(job, 1000, false)
    assertNear(TheContractorObservers.getObservedShare(job), 0.75, 1e-9)

    -- The same request again changes nothing.
    TheContractorObservers.setObservers(1, job.id, { 2 })
    assertNear(TheContractorObservers.getObservedShare(job), 0.75, 1e-9)

    local xmlFile = {}
    tc.Jobs:saveToXmlFile(xmlFile)
    local loaded = TheContractorJobs.new()
    loaded:loadFromXMLFile(xmlFile)
    assertNear(TheContractorObservers.getObservedShare(loaded:getJob(1, 1)), 0.75, 1e-9, "saved")
end)

test("unallocating the player's job sends the observer home with nothing seen", function()
    local world, tc = setup()
    local job = allocateToPlayer(world, tc)
    TheContractorObservers.noteDriving(job, 3000, true)
    assertTrue(tc.Jobs:unallocateJob(1, job.id))
    assertEquals(world.statuses[2], "idle")
    assertEquals(job.observing, nil)
end)

test("an observer with the player works overtime only while a player's driving", function()
    local world, tc = setup()
    allocateToPlayer(world, tc)
    local driving = false
    TCStaffDrivenJobs = { isPlayerDriving = function() return driving end }
    assertTrue(not TheContractorWorkingHours.isWorking(world.workers[2]))
    driving = true
    assertTrue(TheContractorWorkingHours.isWorking(world.workers[2]))
    TCStaffDrivenJobs = nil
end)

test("observers change while the job's allocated, not once it's started", function()
    local world, tc = setup()
    addWorker(world, 4)
    local job = allocateWithObservers(world, tc, { 2 })

    assertTrue(TheContractorObservers.setObservers(1, job.id, { 4 }))
    assertEquals(#job.observerWorkerIds, 1)
    assertEquals(job.observerWorkerIds[1], 4)
    assertEquals(world.statuses[2], "idle", "taken off")
    assertEquals(world.statuses[4], "assigned", "sent")
    assertEquals(world.broadcasts[#world.broadcasts].allocated, job.id, "everyone sees the new list")

    job.state = TheContractorJob.STATE.IN_PROGRESS
    assertTrue(not TheContractorObservers.canChangeObservers(job))
    assertTrue(not TheContractorObservers.setObservers(1, job.id, {}))
    assertEquals(#job.observerWorkerIds, 1, "unchanged")
    assertTrue(TheContractorObservers.setObservers(1, job.id, {}, true), "the console can")
    assertEquals(#job.observerWorkerIds, 0)
end)

-- Busy with the job ---------------------------------------------------------------

test("unallocating sends them home with the crew and clears the list", function()
    local world, tc = setup()
    local job = allocateWithObservers(world, tc)

    assertTrue(tc.Jobs:unallocateJob(1, job.id))
    assertEquals(world.statuses[1], "idle")
    assertEquals(world.statuses[2], "idle")
    assertEquals(world.statuses[3], nil, "never on the job")
    assertEquals(#job.observerWorkerIds, 0)
    assertEquals(job.state, TheContractorJob.STATE.ACCEPTED)
end)

test("work done before unallocating: the observers go through the cooldown too", function()
    local world, tc = setup()
    local job = allocateWithObservers(world, tc)
    job.completionPercentage = 30

    tc.Jobs:unallocateJob(1, job.id)
    assertEquals(#world.cooldowns, 1)
    assertEquals(table.concat(world.cooldowns[1].workerIds, ","), "1,2")
end)

test("a take-over sends them home with the crew and clears the list", function()
    local world, tc = setup()
    local job = allocateWithObservers(world, tc)
    TheContractorJobs.getTakeOverProblem = function() return nil end

    assertTrue(tc.Jobs:takeOverJob(1, job.id, "Farmhand"))
    assertEquals(#world.cooldowns, 1)
    assertTrue(world.cooldowns[1].crewOnly)
    assertEquals(table.concat(world.cooldowns[1].workerIds, ","), "1,2")
    assertEquals(#job.observerWorkerIds, 0)
    assertTrue(job:isPlayerDriven())
end)

test("a missed job's release takes the observers home as well", function()
    local world, tc = setup()
    local job = allocateWithObservers(world, tc)

    tc.Jobs:releaseMissedJobResources(job)
    assertEquals(world.statuses[2], "idle")
end)

test("an observer leaving the roster comes off the live job, not a finished one", function()
    local world, tc = setup()
    local job = allocateWithObservers(world, tc)
    local finished = addJob(tc, { id = 2, state = TheContractorJob.STATE.COMPLETED })
    finished.observerWorkerIds = { 2 }

    TheContractorObservers.onWorkerGone(1, 2)
    assertEquals(#job.observerWorkerIds, 0)
    assertEquals(world.broadcasts[#world.broadcasts].allocated, job.id)
    assertEquals(table.concat(finished.observerWorkerIds, ","), "2", "its record")
end)

test("an observer out with the crew is working, for overtime", function()
    local world, tc = setup()
    local job = allocateWithObservers(world, tc)
    world.active[job.id] = true
    assertTrue(TheContractorWorkingHours.isWorking(world.workers[2]))
    world.active[job.id] = nil
    assertTrue(not TheContractorWorkingHours.isWorking(world.workers[2]), "not set off yet")
end)

-- Stream and save ---------------------------------------------------------------

test("the list goes to clients and survives a save", function()
    local world, tc = setup()
    local job = allocateWithObservers(world, tc)
    local other = addJob(tc, { id = 2 })

    local stream = world:newStream()
    TheContractorJobs.writeJob(stream, job)
    TheContractorJobs.writeJob(stream, other)
    assertEquals(table.concat(TheContractorJobs.readJob(stream).observerWorkerIds, ","), "2")
    assertEquals(#TheContractorJobs.readJob(stream).observerWorkerIds, 0)

    local xmlFile = {}
    tc.Jobs:saveToXmlFile(xmlFile)
    local loaded = TheContractorJobs.new()
    loaded:loadFromXMLFile(xmlFile)
    assertEquals(table.concat(loaded:getJob(1, 1).observerWorkerIds, ","), "2")
    assertEquals(#loaded:getJob(1, 2).observerWorkerIds, 0)
end)

-- The real cooldown: observers in it and back with the crew. -----------------------

test("the cooldown holds the observers and frees them with the crew", function()
    local fakes = dofile("tests/fakes.lua")
    local world = stubs.install()
    fakes.installContractor(world)
    world.statuses = {}
    TCEquipmentVisibility = { hideVehicles = function() end }
    TheContractorJobs = { getSlowestWorker = function() return nil end }
    TheContractorWorker = {
        STATUS = { COOLDOWN = "cooldown", IDLE = "idle" },
        scaleBySpeed = function(_, slowest, fastest) return fastest end,
    }
    TCEquipmentCooldownStartedEvent = { new = function(entry) return entry end }
    TCEquipmentCooldownEndedEvent = { new = function() return {} end }
    local tc = g_currentMission.TheContractor
    tc.Parking = { leaveLoaded = function(_, _, vehicleIds) return vehicleIds end, removeVehicles = function() end, returnVehicles = function() end }
    tc.Staff = {
        setWorkerStatus = function(_, farmId, workerId, status)
            world.statuses[workerId] = status
        end,
    }
    world:load("src/business/Cooldown.lua")
    tc.Cooldown = TheContractorCooldown.new()

    local tractor = world:addVehicle({})
    world:addJob({ workerId = 3, vehicles = { tractor } })
    local job = world.jobs[1]
    job.observerWorkerIds = { 5 }

    tc.Cooldown:startCooldown(job)
    assertEquals(world.statuses[3], "cooldown")
    assertEquals(world.statuses[5], "cooldown")
    assertEquals(tc.Cooldown:getWorkerReturnTime(1, 5, 600), tc.Cooldown:getWorkerReturnTime(1, 3, 600),
        "back when the crew is")

    -- Nothing to wash.
    tc.Jobs.getJobById = function() return nil end
    local _, farmEntries = next(tc.Cooldown.entriesByFarm)
    local id = next(farmEntries)
    tc.Cooldown:endCooldown(1, id)
    assertEquals(world.statuses[3], "idle")
    assertEquals(world.statuses[5], "idle")

    -- 256: with the player there's no cooldown.
    world.statuses = {}
    job.assignedWorkerId = nil
    job.haulerWorkerId = nil
    tc.Cooldown:startCooldown(job)
    assertEquals(world.statuses[5], "idle", "free straight away")
end)

-- Learning: the real Staff and Worker. ---------------------------------------------

local function setupStaff()
    local world = stubs.install()
    world.texts.ui_on = "On"
    world.texts.ui_off = "Off"
    for month = 1, 12 do
        world.texts["ui_month" .. month] = "Month " .. month
    end
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    Environment = { PERIODS_IN_YEAR = 12 }
    MoneyType = { TC_WAGES = "wages", LAST_ID = 0, register = function(name) return name end }
    TheContractor = { SaveKey = "TheContractor" }
    Enterable = {}
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    TheContractorJobGeneration = { JOB_PAY_BASELINE = 0.8 }
    TheContractorDrivers = { getModEnv = function() return nil end }

    world:load("src/util/TCWorkerAppearance.lua")
    world:load("src/util/TCConsole.lua")
    world:load("src/business/Settings.lua")
    world:load("src/business/Worker.lua")
    world:load("src/business/Staff.lua")
    world:load("src/business/Strikes.lua")
    world:load("src/business/Agency.lua")
    world:load("src/business/Workshop.lua")
    world:load("src/util/TCADSWorkshop.lua")
    world:load("src/business/WorkingHours.lua")
    world:load("src/business/Training.lua")
    world:load("src/business/Morale.lua")
    world:load("src/business/PayReviews.lua")
    world:load("src/business/Holidays.lua")
    world:load("src/business/Job.lua")
    world:load("src/business/Observers.lua")
    world:load("src/events/TCWorkerProgressEvent.lua")

    local staff = setmetatable({ workersByFarm = { [1] = {} } }, TheContractorStaff_mt)
    world.logbookGrowth = {}
    g_currentMission.TheContractor = {
        Staff = staff,
        -- The operator's ratings on a small tractor, baling.
        Allocation = {
            getWorkerJobRatings = function(_, worker)
                return {
                    tractorTier = "small",
                    tractorRating = worker:getTierCapability("small"),
                    operationSkill = "baling",
                    operationRating = worker:getSkill("baling"),
                }
            end,
        },
        Logbook = {
            applyGrowth = function(_, farmId, jobId, workerId, stat, oldValue, newValue)
                table.insert(world.logbookGrowth, { jobId = jobId, workerId = workerId, stat = stat, to = newValue })
            end,
        },
    }
    TCWorkerGrewEvent = {
        new = function() return {} end,
        showNotification = function() end,
    }
    g_server = { broadcastEvent = function() end }
    return world, staff
end

local function makeSkills(value)
    local skills = {}
    for _, skill in ipairs(TheContractorWorker.SKILLS) do
        skills[skill] = value
    end
    return skills
end

local function addStaffWorker(staff, id, small, baling, potential)
    local skills = makeSkills(5)
    skills.baling = baling
    local worker = TheContractorWorker.new(id, 1, "Worker " .. id, 5, { small = small }, 2000, 30, potential or 10, 1,
        0, skills, 5)
    staff.workersByFarm[1][id] = worker
    return worker
end

local function addCompletedJob(operatorId, observerIds)
    local job = TheContractorJob.new(1, 1, "bale", 7, 3, 1, 1, 1000)
    job.state = TheContractorJob.STATE.COMPLETED
    job.assignedWorkerId = operatorId
    job.observerWorkerIds = observerIds
    job.qualityScore = 85
    return job
end

test("an observer's step: a share of a crew step, bigger for a wider gap, no work speed", function()
    setupStaff()
    local observer = TheContractorWorker.new(2, 1, "Observer", 5, { small = 3 }, 2000, 30, 10, 1, 0,
        makeSkills(3), 5)
    local ratings = { tractorTier = "small", tractorRating = 8, operationSkill = "baling", operationRating = 6 }
    local gains = TheContractorStaff.getObserverGains(observer, ratings, 0.3)

    local byStat = {}
    for _, entry in ipairs(gains) do
        byStat[entry.option.stat] = entry.gain
    end
    local W = TheContractorStaff.GROWTH_WEIGHTS
    local total = W.skill + W.tier + W.workSpeed
    local share = TheContractorStaff.OBSERVER_SHARE
    local level = TheContractorStaff.GROWTH_LEVEL_MULTIPLIERS[3]
    -- Baling: the operator 3 better, so 2 past the first point.
    assertNear(byStat.baling, W.skill / total * share * 0.3 * TheContractorStaff.getObserverGapMultiplier(3) * level,
        1e-9, "baling")
    assertNear(byStat.small, W.tier / total * share * 0.3 * TheContractorStaff.getObserverGapMultiplier(5) * level,
        1e-9, "small")
    assertEquals(byStat.workSpeed, nil, "not learnt by watching")

    assertEquals(TheContractorStaff.getObserverGapMultiplier(1), 1)
    assertNear(TheContractorStaff.getObserverGapMultiplier(3), 1 + 2 * TheContractorStaff.OBSERVER_GAP_BONUS, 1e-9)
    assertEquals(TheContractorStaff.getObserverGapMultiplier(10), 1 + TheContractorStaff.OBSERVER_GAP_BONUS_MAX,
        "capped")
end)

test("only where the operator's better, and never up to the operator", function()
    setupStaff()
    local observer = TheContractorWorker.new(2, 1, "Observer", 5, { small = 6 }, 2000, 30, 10, 1, 0,
        makeSkills(4), 5)
    -- Baling: one better, so the next point would reach the operator.
    -- Small: the observer's better.
    local ratings = { tractorTier = "small", tractorRating = 5, operationSkill = "baling", operationRating = 5 }
    assertEquals(#TheContractorStaff.getObserverGains(observer, ratings, 0.3), 0)

    ratings.operationRating = 6
    local gains = TheContractorStaff.getObserverGains(observer, ratings, 0.3)
    assertEquals(#gains, 1)
    assertEquals(gains[1].option.stat, "baling", "two better: the next point's allowed")
end)

test("a completed job moves an observer's progress and leaves the operator's alone", function()
    local _, staff = setupStaff()
    local operator = addStaffWorker(staff, 1, 8, 7)
    local observer = addStaffWorker(staff, 2, 3, 3)
    local job = addCompletedJob(1, { 2 })

    staff:applyObserverGrowth(job, 2)
    assertTrue(observer:getGrowthProgress("baling") > 0, "baling")
    assertTrue(observer:getGrowthProgress("small") > 0, "small")
    assertEquals(observer:getGrowthProgress("workSpeed"), 0, "work speed")
    assertEquals(operator:getGrowthProgress("baling"), 0, "the operator gets nothing for teaching")
end)

test("a point learnt goes on the job's logbook entry, and stops a point under the operator", function()
    local world, staff = setupStaff()
    addStaffWorker(staff, 1, 3, 6)
    local observer = addStaffWorker(staff, 2, 3, 4)
    observer:setGrowthProgress("baling", 0.99)
    local job = addCompletedJob(1, { 2 })

    staff:applyObserverGrowth(job, 2)
    assertEquals(observer:getSkill("baling"), 5, "up to the ceiling")
    assertEquals(world.logbookGrowth[1].jobId, job.id)
    assertEquals(world.logbookGrowth[1].workerId, 2)
    assertEquals(world.logbookGrowth[1].stat, "baling")

    local before = observer:getGrowthProgress("baling")
    for _ = 1, 20 do
        staff:applyObserverGrowth(job, 2)
    end
    assertEquals(observer:getSkill("baling"), 5, "never past it")
    assertEquals(observer:getGrowthProgress("baling"), before, "no more progress there")
end)

test("no potential left: only the free stats move", function()
    local _, staff = setupStaff()
    addStaffWorker(staff, 1, 9, 9)
    local observer = addStaffWorker(staff, 2, 2, 5, 0)
    local job = addCompletedJob(1, { 2 })

    staff:applyObserverGrowth(job, 2)
    assertTrue(observer:getGrowthProgress("small") > 0, "small 2 is free")
    assertEquals(observer:getGrowthProgress("baling"), 0, "baling 5 would cost potential")
end)

test("nothing learnt with the operator gone", function()
    local _, staff = setupStaff()
    local observer = addStaffWorker(staff, 2, 3, 3)
    local job = addCompletedJob(1, { 2 })

    staff:applyObserverGrowth(job, 2)
    assertEquals(observer:getGrowthProgress("baling"), 0)
end)

-- 256: watching the player.
test("the player counts as a set lead over the observer, up to the top rating", function()
    local _, staff = setupStaff()
    local observer = addStaffWorker(staff, 2, 3, 8)
    local ratings = TheContractorStaff.getPlayerOperatorRatings(observer, nil, {})
    assertEquals(ratings.tractorRating, 3 + TheContractorStaff.OBSERVER_PLAYER_LEAD)
    assertEquals(ratings.operationRating, TheContractorWorker.MAX_SKILL)
    assertEquals(ratings.tractorTier, "small")
    assertEquals(ratings.operationSkill, "baling")
end)

test("watching the player teaches by the share of the job seen, and stops at 9", function()
    local _, staff = setupStaff()
    local function learn(id, share, baling)
        local observer = addStaffWorker(staff, id, 3, baling)
        local job = addCompletedJob(nil, { id })
        job.observing = { fromPercent = 0, ms = 1000, playerMs = 1000 * share }
        staff:applyObserverGrowth(job, id)
        return observer:getGrowthProgress("baling")
    end
    local all = learn(2, 1, 5)
    assertTrue(all > 0)
    assertNear(learn(3, 0.5, 5), all / 2, 1e-6)
    assertEquals(learn(4, 0, 5), 0, "staff drove it all")
    assertTrue(learn(5, 1, 8) > 0, "8 can reach 9")
    assertEquals(learn(6, 1, 9), 0, "9 is as far as it goes")
end)

-- 221: the allocation screen's and Job details' preview of what watching
-- teaches, in whole percent of a point.
local function previewByStat(observer, operator)
    local ratings = g_currentMission.TheContractor.Allocation:getWorkerJobRatings(operator)
    local byStat = {}
    for _, entry in ipairs(TheContractorStaff.getObserverPreview(observer, ratings)) do
        byStat[entry.stat] = entry.percent
    end
    return byStat
end

test("the preview is what a job of ordinary quality teaches", function()
    local _, staff = setupStaff()
    local operator = addStaffWorker(staff, 1, 8, 7)
    local observer = addStaffWorker(staff, 2, 3, 3)
    local preview = previewByStat(observer, operator)

    -- 85 is the reference quality: the growth multiplier's 1.
    local job = addCompletedJob(1, { 2 })
    staff:applyObserverGrowth(job, 2)
    assertEquals(preview.baling, math.floor(observer:getGrowthProgress("baling") * 100 + 0.5), "baling")
    assertEquals(preview.small, math.floor(observer:getGrowthProgress("small") * 100 + 0.5), "small")
    assertEquals(preview.workSpeed, nil, "work speed isn't learnt by watching")
end)

test("the preview leaves potential out, since it's hidden", function()
    local _, staff = setupStaff()
    local operator = addStaffWorker(staff, 1, 9, 9)
    local observer = addStaffWorker(staff, 2, 2, 5, 0)
    assertTrue(previewByStat(observer, operator).baling > 0, "shown as if they had some")
    assertEquals(observer.growthPotential, 0, "and none spent")
end)

test("the preview is empty with nothing to learn, and never rounds a gain to nothing", function()
    local _, staff = setupStaff()
    local operator = addStaffWorker(staff, 1, 4, 5)
    local observer = addStaffWorker(staff, 2, 4, 4)
    assertEquals(next(previewByStat(observer, operator)), nil, "one point better isn't enough")

    -- An 8 watching a 10 learns slowly, but it still shows.
    operator = addStaffWorker(staff, 3, 10, 10)
    observer = addStaffWorker(staff, 4, 8, 8)
    local preview = previewByStat(observer, operator)
    assertTrue(preview.baling >= 1, "baling")
    assertTrue(preview.small >= 1, "small")
end)
