-- 215: growth builds up progress towards each stat's next point instead of
-- rolling for it. Each stat on offer gets its weight's share of the step,
-- the rest carries over a point, no potential means only the free stats
-- build up, the last point of potential goes to the most overflow, a head
-- start or a maximum clears progress, and it's streamed (as whole percents)
-- and saved.
--
-- The real Worker, Staff (with the modules a worker's stream and save use)
-- and TCWorkerProgressEvent.

local function setup()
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
    world:load("src/events/TCWorkerProgressEvent.lua")

    local staff = setmetatable({ workersByFarm = {} }, TheContractorStaff_mt)
    g_currentMission.TheContractor = { Staff = staff }

    world.grown = {}
    TCWorkerGrewEvent = {
        new = function(farmId, workerId, stat, value) return { grew = stat, value = value } end,
        showNotification = function(worker, stat, oldValue, newValue)
            table.insert(world.grown, { stat = stat, oldValue = oldValue, newValue = newValue })
        end,
    }
    world.broadcasts = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.broadcasts, event) end }
    return world, staff
end

local function makeSkills(value)
    local skills = {}
    for _, skill in ipairs(TheContractorWorker.SKILLS) do
        skills[skill] = value
    end
    return skills
end

local function addWorker(staff, workSpeed, tiers, skills, potential)
    local worker = TheContractorWorker.new(1, 1, "John White", workSpeed, tiers, 2000, 30, potential, 1, 0,
        skills or makeSkills(5), 5)
    staff.workersByFarm[1] = { [1] = worker }
    return worker
end

local function progressEvents(world)
    local count = 0
    for _, event in ipairs(world.broadcasts) do
        if getmetatable(event) ~= nil and event.worker ~= nil then
            count = count + 1
        end
    end
    return count
end

test("each stat on offer builds up its weight's share of the step", function()
    local world, staff = setup()
    -- All at 5 (the base multiplier), so a step's gain is its chance x share.
    local worker = addWorker(staff, 5, { small = 5, medium = 5, large = 5 }, nil, 10)
    staff:growWorker(1, worker.id, "small", "baling", 0.3)

    local W = TheContractorStaff.GROWTH_WEIGHTS
    local total = W.skill + W.tier + W.workSpeed
    assertNear(worker:getGrowthProgress("baling"), 0.3 * W.skill / total, 1e-9, "baling")
    assertNear(worker:getGrowthProgress("small"), 0.3 * W.tier / total, 1e-9, "small")
    assertNear(worker:getGrowthProgress("workSpeed"), 0.3 * W.workSpeed / total, 1e-9, "work speed")
    assertEquals(worker:getGrowthProgress("medium"), 0, "not driven")
    assertEquals(worker:getGrowthProgress("harvesting"), 0, "not used")
    assertEquals(#world.grown, 0, "nothing's gone up")
    assertEquals(progressEvents(world), 1, "everyone told")
end)

test("a stat goes up at 1 and keeps the rest", function()
    local world, staff = setup()
    local worker = addWorker(staff, 10, { small = 5 }, nil, 10)
    worker:setGrowthProgress("baling", 0.8)
    -- Baling is the only stat on offer (work speed maxed, no tier), so it
    -- gets the whole step.
    staff:growWorker(1, worker.id, nil, "baling", 0.3)

    assertEquals(worker:getSkill("baling"), 6, "up a point")
    assertNear(worker:getGrowthProgress("baling"), 0.1, 1e-9, "the rest carried over")
    assertEquals(worker.growthPotential, 9, "a point spent")
    assertEquals(world.grown[1].stat, "baling")
    assertEquals(TheContractorStaff.getProgressPercent(worker, "baling"), 10)
end)

test("with no potential only the free stats build up", function()
    local _, staff = setup()
    local skills = makeSkills(5)
    skills.baling = 2
    local worker = addWorker(staff, 5, { small = 7 }, skills, 0)
    staff:growWorker(1, worker.id, "small", "baling", 0.3)

    assertTrue(worker:getGrowthProgress("baling") > 0, "baling at 2 is free")
    assertEquals(worker:getGrowthProgress("small"), 0, "small needs potential")
    assertEquals(worker:getGrowthProgress("workSpeed"), 0, "so does work speed")
end)

test("the last point of potential goes to the most overflow, the other is held", function()
    local world, staff = setup()
    local worker = addWorker(staff, 5, { small = 5 }, nil, 1)
    worker:setGrowthProgress("baling", 0.99)
    worker:setGrowthProgress("small", 0.95)
    staff:growWorker(1, worker.id, "small", "baling", 0.9)

    assertEquals(worker:getSkill("baling"), 6, "baling had the most")
    assertEquals(worker:getTierCapability("small"), 5, "no potential left for small")
    assertEquals(worker:getGrowthProgress("small"), TheContractorStaff.GROWTH_PROGRESS_HELD, "held")
    assertEquals(TheContractorStaff.getProgressPercent(worker, "small"), 99, "never reads 100")
    assertEquals(worker.growthPotential, 0)
    assertEquals(#world.grown, 1, "one point")

    staff:growWorker(1, worker.id, "small", "baling", 0.9)
    assertEquals(worker:getGrowthProgress("small"), TheContractorStaff.GROWTH_PROGRESS_HELD, "builds up no further")
end)

test("a head start starts the next size again, and a maximum has no progress", function()
    local _, staff = setup()
    local worker = addWorker(staff, 10, { small = 9, medium = 6, large = 1 }, makeSkills(10), 10)
    worker:setGrowthProgress("medium", 0.95)
    worker:setGrowthProgress("large", 0.5)
    staff:growWorker(1, worker.id, "medium", nil, 0.3)

    assertEquals(worker:getTierCapability("medium"), 7)
    assertEquals(worker:getTierCapability("large"), TheContractorStaff.HEAD_START_RATING, "head start")
    assertEquals(worker:getGrowthProgress("large"), 0, "from no progress")

    worker.tierCapability.small = 9
    worker:setGrowthProgress("small", 0.99)
    staff:growWorker(1, worker.id, "small", nil, 0.3)
    assertEquals(worker:getTierCapability("small"), 10)
    assertEquals(worker:getGrowthProgress("small"), 0, "nothing left to build up")
    assertEquals(TheContractorStaff.getProgressPercent(worker, "small"), nil, "maxed")
end)

test("a guaranteed growth is a whole point and leaves progress alone", function()
    local _, staff = setup()
    local worker = addWorker(staff, 10, { small = 5 }, nil, 10)
    worker:setGrowthProgress("baling", 0.4)
    staff:growWorker(1, worker.id, nil, "baling")
    assertEquals(worker:getSkill("baling"), 6)
    assertNear(worker:getGrowthProgress("baling"), 0.4, 1e-9)
end)

test("temps build up nothing", function()
    local _, staff = setup()
    local worker = addWorker(staff, 5, { small = 5 }, nil, 10)
    worker.agency = { lastDay = 200 }
    staff:growWorker(1, worker.id, "small", "baling", 0.3)
    assertEquals(worker:getGrowthProgress("baling"), 0)
end)

test("progress is streamed as whole percents and saved exactly", function()
    local world, staff = setup()
    local worker = addWorker(staff, 5, { small = 5 }, nil, 10)
    worker:setGrowthProgress("baling", 0.276)
    worker:setGrowthProgress("small", 0.29)

    local stream = world:newStream()
    TheContractorStaff.writeWorker(stream, worker)
    local read = TheContractorStaff.readWorker(stream)
    assertEquals(TheContractorStaff.getProgressPercent(read, "baling"), 27, "rounded down")
    assertEquals(TheContractorStaff.getProgressPercent(read, "small"), 29)
    assertEquals(read:getGrowthProgress("harvesting"), 0)

    local xml = {}
    TheContractorStaff.writeWorkerXML(xml, "w", worker)
    local loaded = TheContractorStaff.readWorkerXML(xml, "w", 1)
    assertNear(loaded:getGrowthProgress("baling"), 0.276, 1e-6, "exact on the server")
    assertEquals(loaded:getGrowthProgress("medium"), 0)

    -- The event, landing on a client that has the worker.
    local client = addWorker(staff, 5, { small = 5 }, nil, 0)
    local eventStream = world:newStream()
    TCWorkerProgressEvent.new(1, worker):writeStream(eventStream)
    TCWorkerProgressEvent.emptyNew():readStream(eventStream)
    assertEquals(TheContractorStaff.getProgressPercent(client, "baling"), 27)
end)
