-- 211: strikes against staff, on the real Strikes, Staff (release cost and
-- releaseWorker), Worker, Claims (a botch claim's delivery) and
-- TCWorkerStrikesEvent. A mess-up asks the Inbox (and tells the farm in a
-- notification), never for a temp; a job under the quality threshold asks
-- about each of its crew, never an own field's; giving, letting go and not
-- answering; strikes lapsing after a year; a third strike's free release
-- with no colleague knock; the save, the stream and the console. The Inbox,
-- Morale and the leaving bookkeeping are faked.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    Environment = { PERIODS_IN_YEAR = 12 }
    Enterable = {}
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { register = function() return {} end, LAST_ID = 0, TC_WAGES = "wages", TC_CLAIMS = "claims" }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    g_farmManager.getFarmByUserId = function()
        return { farmId = 1 }
    end
    g_currentMission.environment = {
        currentYear = 1, currentPeriod = 2, currentDayInPeriod = 1, daysPerPeriod = 3, currentMonotonicDay = 10,
    }
    world.money = {}
    g_currentMission.addMoney = function(_, amount, farmId, moneyType)
        table.insert(world.money, { amount = amount, farmId = farmId, moneyType = moneyType })
    end

    world:load("src/util/TCCalendar.lua")
    world:load("src/util/TCConsole.lua")
    world:load("src/util/TCJobConsequences.lua")
    world:load("src/util/TCNames.lua")
    world:load("src/util/TCWorkerAppearance.lua")
    world:load("src/business/Worker.lua")
    world:load("src/business/Staff.lua")
    world:load("src/business/Strikes.lua")
    world:load("src/events/TCWorkerStrikesEvent.lua")

    local tc = g_currentMission.TheContractor
    world.tc = tc
    tc.Staff = setmetatable({ workersByFarm = {}, candidatePool = {} }, TheContractorStaff_mt)
    TheContractorStaff.getPayFactor = function() return 1 end
    TCEconomyScale = { getFactor = function() return 1 end }
    -- 201: a temp is a worker with an agency booking.
    TheContractorAgency = { isTemp = function(worker) return worker ~= nil and worker.agency ~= nil end }

    -- The Inbox: posted messages kept, answered by the test.
    world.posted = {}
    tc.Inbox = {
        nextId = 1,
        postMessage = function(inbox, farmId, kind, titleKey, bodyKey, args, actions, payload, expiresInDays)
            local message = { id = inbox.nextId, farmId = farmId, kind = kind, titleKey = titleKey, bodyKey = bodyKey,
                args = args, actions = actions, payload = payload, expiresInDays = expiresInDays }
            inbox.nextId = inbox.nextId + 1
            table.insert(world.posted, message)
            return message.id
        end,
        getMessages = function(_, farmId)
            local list = {}
            for _, message in ipairs(world.posted) do
                if message.farmId == farmId then
                    table.insert(list, message)
                end
            end
            return list
        end,
        removeMessage = function(_, id)
            for i, message in ipairs(world.posted) do
                if message.id == id then
                    table.remove(world.posted, i)
                    return
                end
            end
        end,
        registerMessageKind = function(_, kind, definition)
            world.kind = definition
        end,
    }
    world.morale = {}
    tc.Morale = {
        adjust = function(_, farmId, workers, delta)
            for _, worker in ipairs(workers) do
                table.insert(world.morale, { workerId = worker.id, delta = delta })
            end
        end,
    }
    world.colleagueKnocks = 0
    tc.Morale.onColleagueReleased = function()
        world.colleagueKnocks = world.colleagueKnocks + 1
    end
    -- releaseWorker's bookkeeping.
    world.wages = 0
    tc.Finances = { recordWages = function(_, farmId, amount) world.wages = world.wages + amount end }
    tc.Notices = { remove = function() end }
    tc.WorkingHours = { payLeaver = function() end }
    local nothing = { refreshNotices = function() end, removeMessagesFor = function() end,
        onWorkerGone = function() end }
    tc.Holidays, tc.Training, tc.PayReviews, tc.Poaching = nothing, nothing, nothing, nothing

    tc.Strikes = TheContractorStrikes.new()
    tc.Strikes:register(tc.Inbox)
    TCConsole.reset()
    TheContractorStrikes.registerConsoleCommands()
    world.console = function(args)
        return TCConsole.dispatch(TCConsole.groups.worker, args)
    end
    world.debugConsole = function(args)
        return TCConsole.dispatch(TCConsole.groups.debug, args)
    end

    function world:addWorker(id, name)
        local worker = TheContractorWorker.new(id, 1, name, 5, { small = 6 }, 2000, 30, 0, 1, 0, {}, 5)
        worker.hiredPeriod = 2
        worker.morale = 60
        tc.Staff.workersByFarm[1] = tc.Staff.workersByFarm[1] or {}
        tc.Staff.workersByFarm[1][id] = worker
        return worker
    end

    -- Moves the calendar on to period index p (year 1 is 1-12).
    function world:setPeriod(p)
        g_currentMission.environment.currentYear = math.floor((p - 1) / 12) + 1
        g_currentMission.environment.currentPeriod = (p - 1) % 12 + 1
    end

    return world, tc
end

local REASON

-- Strikes and their lapsing (pure) -----------------------------------------------------------

test("a strike counts for twelve months from the month it was given, then lapses", function()
    setup()
    REASON = TheContractorStrikes.REASON
    local worker = { strikes = { { period = 2, reason = "botch" }, { period = 5, reason = "quality" } } }
    assertEquals(TheContractorStrikes.getCount(worker, 2), 2)
    assertEquals(TheContractorStrikes.getCount(worker, 13), 2, "eleven months on")
    assertEquals(TheContractorStrikes.getCount(worker, 14), 1, "a year on, the first's gone")
    assertEquals(TheContractorStrikes.getNextLapse(worker, 13), 14)
    assertEquals(TheContractorStrikes.getNextLapse(worker, 14), 17)
    assertEquals(TheContractorStrikes.getCount(worker, 17), 0)
    assertEquals(TheContractorStrikes.getNextLapse(worker, 17), nil)
    assertEquals(TheContractorStrikes.getCount({}, 1), 0, "an old save's worker has none")

    worker.strikes[3] = { period = 6, reason = "sprayDrift" }
    assertEquals(TheContractorStrikes.isDismissable(worker, 13), true, "three live")
    assertEquals(TheContractorStrikes.isDismissable(worker, 14), false, "two once one's lapsed")
end)

-- Asking -------------------------------------------------------------------------------------

test("a mess-up asks the Inbox for a month and tells the farm; never for a temp or someone gone", function()
    local world, tc = setup()
    local amy = world:addWorker(1, "Amy Hall")
    local id = tc.Strikes:onMessUp(1, 1, REASON.ROAD_ACCIDENT, { 7 })
    assertTrue(id ~= nil)
    local message = world.posted[1]
    assertEquals(message.kind, TheContractorStrikes.MESSAGE_KIND)
    assertEquals(message.bodyKey, "tc_strike_body_roadAccident")
    assertEquals(message.args[1], amy.name)
    assertEquals(message.args[2], 7, "the field")
    assertEquals(message.args[3], 0, "strikes so far")
    assertEquals(message.args[4], TheContractorStrikes.MAX_STRIKES)
    assertEquals(message.payload.workerId, 1)
    assertEquals(message.payload.reason, REASON.ROAD_ACCIDENT)
    assertEquals(message.expiresInDays, 3, "a month")
    assertEquals(message.actions[1].key, TheContractorStrikes.ACTION.STRIKE)
    assertEquals(message.actions[2].key, TheContractorStrikes.ACTION.LET_GO)
    assertEquals(world.kind.category, "staff")
    assertEquals(#world.notifications, 1, "the farm's told it's in the Inbox")
    assertEquals(world.notifications[1].type, FSBaseMission.INGAME_NOTIFICATION_INFO)

    local temp = world:addWorker(2, "Tess Agency")
    temp.agency = { untilDay = 20 }
    assertEquals(tc.Strikes:onMessUp(1, 2, REASON.QUALITY, {}), nil, "a temp")
    assertEquals(tc.Strikes:onMessUp(1, 9, REASON.QUALITY, {}), nil, "nobody")
    assertEquals(tc.Strikes:onMessUp(2, 1, REASON.QUALITY, {}), nil, "another farm's")
    assertEquals(tc.Strikes:onMessUp(1, 1, "nonsense", {}), nil, "no such reason")
    assertEquals(#world.posted, 1)
    assertEquals(#world.notifications, 1)
end)

test("a job under the quality threshold asks about each of its crew; 80 and an own field's don't", function()
    local world, tc = setup()
    world:addWorker(1, "Amy Hall")
    world:addWorker(2, "Ben Ward")
    local job = {
        farmId = 1, qualityScore = 79, assignedWorkerId = 1, haulerWorkerId = 2,
        isOwnField = function(self) return self.ownField == true end,
        getTypeLabel = function() return "harvest" end,
        getLocationText = function() return "12" end,
    }
    tc.Strikes:onJobCompleted(job)
    assertEquals(#world.posted, 2, "the operator and the hauler")
    assertEquals(world.posted[1].bodyKey, "tc_strike_body_quality")
    assertEquals(world.posted[1].payload.workerId, 1)
    assertEquals(world.posted[2].payload.workerId, 2)
    assertEquals(world.posted[1].args[2], "$l10n_tc_jobType_harvest")
    assertEquals(world.posted[1].args[4], 79)

    job.qualityScore = 80
    tc.Strikes:onJobCompleted(job)
    assertEquals(#world.posted, 2, "80 is good enough")
    job.qualityScore, job.ownField = 10, true
    tc.Strikes:onJobCompleted(job)
    assertEquals(#world.posted, 2, "the farm's own field")
    job.ownField, job.qualityScore = false, nil
    tc.Strikes:onJobCompleted(job)
    assertEquals(#world.posted, 2, "no score")
end)

test("a botch claim arriving asks about whoever botched it", function()
    local world, tc = setup()
    world:addWorker(1, "Amy Hall")
    world:load("src/business/Claims.lua")
    tc.Settings = { scaleCost = function(_, amount) return amount end }
    tc.Reputation = { addReputation = function() end }
    tc.Logbook = { recordClaim = function() end }
    world.notices = 0
    tc.Notices.publish = function() world.notices = world.notices + 1 end
    tc.Finances.recordClaims = function() end
    g_farmManager.getFarmById = function() return {} end
    local claims = TheContractorClaims.new()
    claims:deliverClaim({ farmId = 1, jobId = 4, jobType = "plow", typeLabel = "plow", fieldId = 3, workerId = 1,
        workerName = "Amy Hall", cause = "ruts", amount = 500, insured = false, reputationPenalty = 2,
        notifyDay = 10 })
    local strike = world.posted[#world.posted]
    assertEquals(strike.kind, TheContractorStrikes.MESSAGE_KIND)
    assertEquals(strike.payload.reason, REASON.BOTCH)
    assertEquals(strike.args[2], "$l10n_tc_jobType_plow")
    assertEquals(strike.args[3], "3")

    -- A claim saved before 211 has no worker: nothing asked.
    local before = #world.posted
    claims:deliverClaim({ farmId = 1, jobId = 5, jobType = "plow", fieldId = 3, workerName = "Amy Hall",
        cause = "ruts", amount = 500, insured = false, reputationPenalty = 2, notifyDay = 10 })
    assertEquals(#world.posted, before + 1, "only the claim itself")
end)

-- Answers ------------------------------------------------------------------------------------

test("give a strike adds it and knocks morale; let it go, or no answer, lifts it", function()
    local world, tc = setup()
    local amy = world:addWorker(1, "Amy Hall")
    tc.Strikes:onMessUp(1, 1, REASON.TIPPED_TRAILER, { 4 })
    world.kind.onAction(1, world.posted[1], TheContractorStrikes.ACTION.STRIKE)
    assertEquals(TheContractorStrikes.getCount(amy), 1)
    assertEquals(amy.strikes[1].period, 2, "given this month")
    assertEquals(amy.strikes[1].reason, REASON.TIPPED_TRAILER)
    assertEquals(world.morale[1].delta, TheContractorStrikes.STRIKE_MORALE)
    assertEquals(world.notifications[#world.notifications].type, FSBaseMission.INGAME_NOTIFICATION_CRITICAL)

    world.kind.onAction(1, world.posted[1], TheContractorStrikes.ACTION.LET_GO)
    assertEquals(TheContractorStrikes.getCount(amy), 1, "nothing added")
    assertEquals(world.morale[2].delta, TheContractorStrikes.LET_GO_MORALE)

    world.kind.onExpire(1, world.posted[1])
    assertEquals(TheContractorStrikes.getCount(amy), 1)
    assertEquals(world.morale[3].delta, TheContractorStrikes.LET_GO_MORALE, "not answering is letting it go")

    -- Gone from the roster since: nothing happens, and their questions go.
    tc.Staff.workersByFarm[1][1] = nil
    world.kind.onAction(1, world.posted[1], TheContractorStrikes.ACTION.STRIKE)
    assertEquals(#world.morale, 3)
    tc.Strikes:removeMessagesFor(1, 1)
    assertEquals(#world.posted, 0)
end)

test("strikes lapse at the month tick a year after they were given", function()
    local world, tc = setup()
    local amy = world:addWorker(1, "Amy Hall")
    tc.Strikes:giveStrike(amy, REASON.BOTCH)
    world:setPeriod(5)
    tc.Strikes:giveStrike(amy, REASON.QUALITY)
    world:setPeriod(13)
    tc.Strikes:onPeriodChanged()
    assertEquals(#amy.strikes, 2, "eleven months on")
    world:setPeriod(14)
    tc.Strikes:onPeriodChanged()
    assertEquals(#amy.strikes, 1)
    assertEquals(amy.strikes[1].reason, REASON.QUALITY)
    world:setPeriod(17)
    tc.Strikes:onPeriodChanged()
    assertEquals(#amy.strikes, 0)
end)

-- Three strikes --------------------------------------------------------------------------------

test("with three strikes letting them go costs nothing and nobody minds; with two it's paid as usual", function()
    local world, tc = setup()
    local amy = world:addWorker(1, "Amy Hall")
    world:addWorker(2, "Ben Ward")
    world:setPeriod(30)
    amy.strikes = { { period = 28, reason = "botch" }, { period = 29, reason = "quality" } }
    local cost = TheContractorStaff.getReleaseCost(amy)
    assertTrue(not cost.dismissed)
    assertTrue(cost.total > 0, "notice and redundancy after two years")

    amy.strikes[3] = { period = 30, reason = "sprayDrift" }
    cost = TheContractorStaff.getReleaseCost(amy)
    assertEquals(cost.dismissed, true)
    assertEquals(cost.total, 0)

    assertEquals(tc.Staff:releaseWorker(1, 1), true)
    assertEquals(#world.money, 0, "nothing paid")
    assertEquals(world.colleagueKnocks, 0, "nobody minds")

    local ben = tc.Staff:getWorker(1, 2)
    ben.strikes = { { period = 29, reason = "botch" }, { period = 30, reason = "botch" } }
    assertEquals(tc.Staff:releaseWorker(1, 2), true)
    assertEquals(#world.money, 1)
    assertTrue(world.money[1].amount < 0)
    assertEquals(world.colleagueKnocks, 1)
end)

-- Save, stream and console --------------------------------------------------------------------

test("strikes are saved and streamed with the worker, and the event updates a client's copy", function()
    local world, tc = setup()
    local amy = world:addWorker(1, "Amy Hall")
    amy.strikes = { { period = 2, reason = "botch" }, { period = 3, reason = "quality" } }
    local xmlFile = {}
    TheContractorStrikes.writeXML(xmlFile, "w", amy)
    local loaded = {}
    TheContractorStrikes.readXML(xmlFile, "w", loaded)
    assertEquals(#loaded.strikes, 2)
    assertEquals(loaded.strikes[2].period, 3)
    assertEquals(loaded.strikes[2].reason, "quality")
    local old = {}
    TheContractorStrikes.readXML({}, "w", old)
    assertEquals(#old.strikes, 0, "an old save's worker has none")

    local stream = world:newStream()
    TCWorkerStrikesEvent.new(amy, TheContractorStrikes.NOTIFY.NONE):writeStream(stream)
    amy.strikes = {}
    TCWorkerStrikesEvent.emptyNew():readStream(stream, {})
    assertEquals(#amy.strikes, 2)
    assertEquals(amy.strikes[1].reason, "botch")
end)

test("the console lists a worker's strikes, asks about one and clears them", function()
    local world, tc = setup()
    local amy = world:addWorker(1, "Amy Hall")
    assertTrue(world.console({ "strikes", "1" }) ~= false)
    assertTrue(world.debugConsole({ "strike", "1", "sprayDrift" }) ~= false)
    assertEquals(world.posted[1].payload.reason, REASON.SPRAY_DRIFT)
    world.debugConsole({ "strike", "1" })
    assertEquals(world.posted[2].payload.reason, REASON.QUALITY, "quality by default")
    world.debugConsole({ "strike", "1", "nonsense" })
    assertEquals(#world.posted, 2, "no such reason")
    tc.Strikes:giveStrike(amy, REASON.BOTCH)
    world.debugConsole({ "clearStrikes", "1" })
    assertEquals(TheContractorStrikes.getCount(amy), 0)
end)

-- Years and weeks in the release texts (with 210's chat) ---------------------------------------

test("service and notice in the release texts are singular or plural as the numbers are", function()
    setup()
    assertEquals(TheContractorStaff.getServiceKey(0), "tc_staff_serviceUnderYear")
    assertEquals(TheContractorStaff.getServiceKey(1), "tc_staff_serviceYear")
    assertEquals(TheContractorStaff.getServiceKey(2), "tc_staff_serviceYears")
    assertEquals(TheContractorStaff.getNoticeKey(1), "tc_staff_noticeWeek")
    assertEquals(TheContractorStaff.getNoticeKey(1.02), "tc_staff_noticeWeek", "shown as 1")
    assertEquals(TheContractorStaff.getNoticeKey(4.33), "tc_staff_noticeWeeks")
    assertEquals(TheContractorStaff.getNoticeKey(0.5), "tc_staff_noticeWeeks")
end)
