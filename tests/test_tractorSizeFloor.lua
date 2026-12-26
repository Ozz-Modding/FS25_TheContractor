-- 213: every worker can drive every tractor size. Ratings on every size
-- (a floor, small's own higher one, and a head start over a size at the
-- threshold), rolled as a ladder; a size at the floor isn't paid for; a
-- size never blocks allocation, only warns; reaching the threshold lifts
-- the next size to its head start. And a job the player took on
-- themselves is judged on who really drove it (TCStaffDrivenJobs).

local function setup()
    local world = stubs.install()
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    Environment = { PERIODS_IN_YEAR = 12 }
    TCWorkerAppearance = { GENDER = { MALE = "male", FEMALE = "female" } }
    world:load("src/business/Worker.lua")
    world:load("src/business/Staff.lua")

    local staff = setmetatable({ workersByFarm = {} }, TheContractorStaff_mt)
    g_currentMission.TheContractor = { Staff = staff }

    world.grown = {}
    TCWorkerGrewEvent = {
        showNotification = function(worker, stat, oldValue, newValue)
            table.insert(world.grown, { stat = stat, oldValue = oldValue, newValue = newValue })
        end,
    }
    return world, staff
end

local function addWorker(staff, tierCapability, potential, skills)
    local worker = TheContractorWorker.new(1, 1, "John White", 3, tierCapability, 1725, 34, potential or 5, 1, 0,
        skills)
    staff.workersByFarm[1] = { [1] = worker }
    return worker
end

-- Rolls and floors --------------------------------------------------------------------------------

test("rolled tractor experience: every size rated, a ladder below the top size, floors above it", function()
    setup()
    math.randomseed(42)
    local S, W = TheContractorStaff, TheContractorWorker
    local threshold = S.HEAD_START_THRESHOLD
    local topCounts = { small = 0, medium = 0, large = 0 }

    for _ = 1, 5000 do
        local caps = S.rollTierCapability()
        assertTrue(caps.small >= S.MIN_SMALL_RATING, "small at its floor")
        -- The top size: up the ladder while the size below is at the
        -- threshold.
        local top = "small"
        for i, tier in ipairs(W.TIERS) do
            local rating = caps[tier]
            assertTrue(rating ~= nil and rating >= S.getTierFloor(caps, tier) and rating <= W.MAX_SKILL,
                "every size rated, at its floor or better")
            if i > 1 and caps[W.TIERS[i - 1]] >= threshold and top == W.TIERS[i - 1] then
                top = tier
            end
        end
        local next = S.getNextTier(top)
        if next ~= nil then
            assertTrue(caps[top] < threshold, "top size under the threshold unless it's the biggest")
            assertEquals(caps[next], W.TIER_FLOOR, "the size above the top one at the floor")
        end
        topCounts[top] = topCounts[top] + 1
    end

    assertTrue(topCounts.small > 0 and topCounts.medium > 0 and topCounts.large > 0, "every top size turns up")
end)

test("a save from before the floors is raised to them, head starts included; others are kept", function()
    setup()
    local S, W = TheContractorStaff, TheContractorWorker

    local none = {}
    assertTrue(S.applyTierFloors(none), "none raised")
    assertEquals(none.small, S.MIN_SMALL_RATING)
    assertEquals(none.medium, W.TIER_FLOOR)
    assertEquals(none.large, W.TIER_FLOOR)

    local oldLadder = { small = 9, medium = 8 }
    assertTrue(S.applyTierFloors(oldLadder), "large added")
    assertEquals(oldLadder.large, S.HEAD_START_RATING, "a head start over medium at the threshold")

    local ok = { small = 9, medium = 2, large = 5 }
    assertTrue(not S.applyTierFloors(ok), "kept")
    assertEquals(ok.medium, 2)
    assertEquals(ok.large, 5)
end)

test("a size at the floor adds nothing to pay; anything over it is paid as before", function()
    setup()
    local S, W = TheContractorStaff, TheContractorWorker
    local skills = { tillage = 5 }
    assertEquals(S.getSalary(5, { small = 6, medium = W.TIER_FLOOR, large = W.TIER_FLOOR }, skills),
        S.getSalary(5, { small = 6 }, skills))
    assertTrue(S.getSalary(5, { small = 6, medium = 2 }, skills) > S.getSalary(5, { small = 6 }, skills),
        "a 2 is paid")
end)

test("a worker with no rating for a size reads as the floor", function()
    local _, staff = setup()
    local worker = addWorker(staff, { small = 5 })
    assertEquals(worker:getTierCapability("large"), TheContractorWorker.TIER_FLOOR)
    assertEquals(worker:getStat("medium"), TheContractorWorker.TIER_FLOOR)
    assertEquals(worker:getTierCapability(nil), nil, "no size, nothing to rate")
end)

-- Growth ------------------------------------------------------------------------------------------

test("growing medium to the threshold lifts large to its head start for the same point", function()
    local world, staff = setup()
    local worker = addWorker(staff, { small = 9, medium = 6, large = 1 }, 5)

    math.randomseed(1)
    TheContractorStaff.pickGrowth = function() return "medium", 7 end
    staff:growWorker(1, worker.id, "medium", nil)

    assertEquals(worker:getTierCapability("medium"), 7, "medium")
    assertEquals(worker:getTierCapability("large"), TheContractorStaff.HEAD_START_RATING, "large")
    assertEquals(worker.growthPotential, 4, "one point spent")
    assertEquals(world.grown[#world.grown].stat, "large", "told about large")
    assertEquals(world.grown[#world.grown].oldValue, 1, "from the floor")
end)

test("growth below the threshold, or with the next size past its head start, lifts nothing", function()
    local _, staff = setup()
    local pickGrowth = TheContractorStaff.pickGrowth
    TheContractorStaff.pickGrowth = function() return "medium", 5 end
    local worker = addWorker(staff, { small = 9, medium = 4, large = 1 })
    staff:growWorker(1, worker.id, "medium", nil)
    assertEquals(worker:getTierCapability("large"), 1, "below the threshold")

    TheContractorStaff.pickGrowth = function() return "medium", 9 end
    worker = addWorker(staff, { small = 9, medium = 8, large = 5 })
    staff:growWorker(1, worker.id, "medium", nil)
    assertEquals(worker:getTierCapability("large"), 5, "large left as it was")
    TheContractorStaff.pickGrowth = pickGrowth
end)

test("a tractor rating grows to the skill maximum, whatever work speed's maximum is", function()
    local _, staff = setup()
    local W = TheContractorWorker
    local maxWorkSpeed = W.MAX_WORK_SPEED
    W.MAX_WORK_SPEED = 5
    local worker = addWorker(staff, { small = 7, medium = 1, large = 1 }, 5)
    worker.workSpeed = 5

    math.randomseed(3)
    local sawSmall = false
    for _ = 1, 200 do
        local stat, value = TheContractorStaff.pickGrowth(worker, "small", 7, nil, false)
        if stat == "small" then
            sawSmall = true
            assertEquals(value, 8)
        end
    end
    assertTrue(sawSmall, "a 7 can still grow")

    for _ = 1, 200 do
        assertEquals(TheContractorStaff.pickGrowth(worker, "small", W.MAX_SKILL, nil, false), nil, "a 10 can't")
    end
    W.MAX_WORK_SPEED = maxWorkSpeed
end)

-- Allocation --------------------------------------------------------------------------------------

local function setupAllocation()
    local world, staff = setup()
    TheContractorJobGeneration = { JOB_TYPES = { plough = {}, herbicide = { certification = "spraying" } } }
    TCEquipmentClass = {
        getSizeTier = function(vehicle)
            return vehicle.tier
        end,
    }
    world:load("src/business/Allocation.lua")
    return world, staff, TheContractorAllocation.new()
end

local function ploughJob(jobType)
    return {
        id = 1,
        farmId = 1,
        jobType = jobType or "plough",
        requiredSkillLevel = 6,
        assignedEquipmentIds = {},
        haulageEquipmentIds = {},
        getOperationSkill = function()
            return "tillage"
        end,
    }
end

test("a tractor size they've barely driven warns, it never blocks; a certificate still does", function()
    local world, staff, allocation = setupAllocation()
    local CAP = TheContractorAllocation.CAPABILITY
    local tractor = world:register({ tier = "large" })
    local worker = addWorker(staff, { small = 9, medium = 8, large = 1 }, 5, { tillage = 9, cropCare = 9 })

    assertEquals(allocation:previewWorkerCapability(worker, ploughJob(), { tractor }, false), CAP.WARN)
    local ratings = allocation:getWorkerJobRatings(worker, ploughJob(), { tractor }, false)
    assertEquals(TheContractorAllocation.getWeakestRating(ratings), 1, "judged on the real rating")

    worker.tierCapability.large = 6
    assertEquals(allocation:previewWorkerCapability(worker, ploughJob(), { tractor }, false), CAP.OK)
    assertEquals(allocation:previewWorkerCapability(worker, ploughJob("herbicide"), { tractor }, false), CAP.BLOCKED,
        "no spraying certificate")
end)

-- Judging a player-driven job on who drove it -----------------------------------------------------

local function setupDriving()
    local world, staff = setup()
    world:load("src/business/Job.lua")
    TheContractorJobGeneration = { JOB_TYPES = { plough = {}, attend = { noConsequences = true } } }
    TCEquipmentClass = {
        getSizeTier = function(vehicle)
            return vehicle.tier
        end,
    }
    world:load("src/business/Allocation.lua")
    world:load("src/business/Jobs.lua")
    world:load("src/util/TCStaffDrivenJobs.lua")
    g_currentMission.getEffectiveTimeScale = function()
        return 1
    end

    local tc = g_currentMission.TheContractor
    tc.Allocation = TheContractorAllocation.new()
    tc.Jobs = setmetatable({ jobsByFarm = { [1] = {} } }, { __index = TheContractorJobs })
    staff.workersByFarm[1] = {}

    -- world.bindings[root] = { workerId } or { userId }; a rig's
    -- aiActive is whether anything's driving it.
    world.bindings = {}
    tc.Drivers = {
        getBinding = function(_, vehicle)
            return world.bindings[vehicle]
        end,
    }
    TheContractorDrivers = {
        isVehicleDriven = function(vehicle)
            return vehicle.aiActive == true
        end,
        isSelfBinding = function(binding)
            return binding ~= nil and binding.userId ~= nil
        end,
    }
    return world, staff, tc
end

local function addRig(world, tier)
    local rig = { tier = tier, spec_enterable = { isControlled = false } }
    rig.getRootVehicle = function()
        return rig
    end
    rig.getChildVehicles = function()
        return { rig }
    end
    world:register(rig)
    return rig
end

local function addStaff(staff, id, tiers, tillage)
    local worker = TheContractorWorker.new(id, 1, "Worker " .. id, 3, tiers, 1725, 34, 5, 1, 0,
        { tillage = tillage, haulage = tillage })
    staff.workersByFarm[1][id] = worker
    return worker
end

local function addPlayerJob(tc, rigs, haulRigs, def)
    def = def or {}
    local job = TheContractorJob.new(1, 1, def.jobType or "plough", 1, def.required or 6, 1, 1, 1000)
    job.state = TheContractorJob.STATE.IN_PROGRESS
    job.operationSkill = "tillage"
    job.ownField = def.ownField
    job.assignedWorkerId = def.workerId
    for _, rig in ipairs(rigs) do
        table.insert(job.assignedEquipmentIds, rig.id)
    end
    for _, rig in ipairs(haulRigs or {}) do
        table.insert(job.haulageEquipmentIds, rig.id)
    end
    tc.Jobs.jobsByFarm[1][job.id] = job
    return job
end

local function tick(seconds)
    for _ = 1, seconds do
        TCStaffDrivenJobs.update(1000)
    end
end

local function factorFor(rating, required)
    return TheContractorJobs.getSkillFactorFor(rating, required)
end

test("a job the player drove alone scores in full", function()
    local world, _, tc = setupDriving()
    local rig = addRig(world, "large")
    local job = addPlayerJob(tc, { rig })
    rig.spec_enterable.isControlled = true
    tick(5)
    assertEquals(job.staffDriving.field.staffMs, 0)
    assertNear(tc.Jobs:getCrewSkillFactor(job), 1, 1e-9)
    assertNear(tc.Jobs:getCrewSkillFactor(addPlayerJob(tc, {})), 1, 1e-9, "nothing noted at all")
end)

test("a job one staff driver drove is judged on them, the tractor size included", function()
    local world, staff, tc = setupDriving()
    local rig = addRig(world, "large")
    local job = addPlayerJob(tc, { rig })
    addStaff(staff, 7, { small = 9, medium = 8, large = 2 }, 9)
    world.bindings[rig] = { workerId = 7 }
    rig.aiActive = true
    tick(4)
    assertNear(tc.Jobs:getCrewSkillFactor(job), factorFor(2, 6), 1e-9)
end)

test("a mix is weighted by time; a staff driver's share outlives them", function()
    local world, staff, tc = setupDriving()
    local rig = addRig(world, "medium")
    local job = addPlayerJob(tc, { rig })
    addStaff(staff, 7, { small = 9, medium = 3 }, 9)

    rig.spec_enterable.isControlled = true
    tick(3)
    rig.spec_enterable.isControlled = false
    world.bindings[rig] = { workerId = 7 }
    rig.aiActive = true
    tick(1)
    local expected = (3 + factorFor(3, 6)) / 4
    assertNear(tc.Jobs:getCrewSkillFactor(job), expected, 1e-9)

    -- They leave: their share stands, and nobody driving adds nothing.
    staff.workersByFarm[1][7] = nil
    world.bindings[rig] = nil
    rig.aiActive = false
    tick(3)
    assertNear(tc.Jobs:getCrewSkillFactor(job), expected, 1e-9)
end)

test("the player on a Myself binding counts as the player", function()
    local world, _, tc = setupDriving()
    local rig = addRig(world, "large")
    local job = addPlayerJob(tc, { rig })
    world.bindings[rig] = { userId = 3 }
    rig.aiActive = true
    tick(2)
    assertEquals(job.staffDriving.field.ms, 2000)
    assertEquals(job.staffDriving.field.staffMs, 0)
    assertNear(tc.Jobs:getCrewSkillFactor(job), 1, 1e-9)
end)

test("the haul is its own role, the field work counting for the operator's weight", function()
    local world, staff, tc = setupDriving()
    local rig = addRig(world, nil)
    local haulRig = addRig(world, "medium")
    local job = addPlayerJob(tc, { rig }, { haulRig })
    addStaff(staff, 7, { small = 9, medium = 9 }, 3)
    rig.spec_enterable.isControlled = true
    world.bindings[haulRig] = { workerId = 7 }
    haulRig.aiActive = true
    tick(2)
    local weight = TheContractorJobs.OPERATOR_SCORE_WEIGHT
    assertNear(tc.Jobs:getCrewSkillFactor(job), weight + (1 - weight) * factorFor(3, 6), 1e-9,
        "the hauler judged on haulage")
end)

test("an observer sees the player's driving, not the staff's, on the farm's own field too", function()
    local world, staff, tc = setupDriving()
    world:load("src/business/Observers.lua")
    addStaff(staff, 7, { small = 9 }, 9)
    local rig = addRig(world, "small")
    local haulRig = addRig(world, "small")
    local job = addPlayerJob(tc, { rig }, { haulRig }, { ownField = true })
    job.observing = { fromPercent = 0, ms = 0, playerMs = 0 }

    assertTrue(not TCStaffDrivenJobs.isPlayerDriving(job))
    rig.spec_enterable.isControlled = true
    assertTrue(TCStaffDrivenJobs.isPlayerDriving(job))
    tick(3)
    rig.spec_enterable.isControlled = false
    haulRig.spec_enterable.isControlled = true
    tick(2)
    haulRig.spec_enterable.isControlled = false
    world.bindings[rig] = { workerId = 7 }
    rig.aiActive = true
    tick(1)
    assertEquals(job.observing.playerMs, 3000, "the field machine only")
    assertEquals(job.observing.ms, 4000)
    assertEquals(job.staffDriving, nil, "own-field work isn't scored")
end)

test("only live, player-driven jobs that are scored are noted", function()
    local world, staff, tc = setupDriving()
    addStaff(staff, 7, { small = 9 }, 9)
    local rig = addRig(world, "small")
    world.bindings[rig] = { workerId = 7 }
    rig.aiActive = true

    local crewJob = addPlayerJob(tc, { rig }, nil, { workerId = 7 })
    tick(1)
    assertEquals(crewJob.staffDriving, nil, "a crew's job")

    tc.Jobs.jobsByFarm[1] = {}
    local ownField = addPlayerJob(tc, { rig }, nil, { ownField = true })
    tick(1)
    assertEquals(ownField.staffDriving, nil, "the farm's own field")

    tc.Jobs.jobsByFarm[1] = {}
    local attend = addPlayerJob(tc, { rig }, nil, { jobType = "attend" })
    tick(1)
    assertEquals(attend.staffDriving, nil, "nothing riding on it")

    tc.Jobs.jobsByFarm[1] = {}
    local done = addPlayerJob(tc, { rig })
    done.state = TheContractorJob.STATE.COMPLETED
    tick(1)
    assertEquals(done.staffDriving, nil, "finished")
end)
