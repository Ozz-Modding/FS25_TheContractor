-- 201: agency temp staff. The agency's pool (capped, turning over by the
-- month, leaning experienced), its terms (months free for, the fewest
-- taken, the least rise to stay on), booking (a refused length stays
-- refused, the whole booking paid at the wage rate setting), what temps are
-- spared, overtime, the booking's end (a job halted, leaving once back),
-- a permanent offer (the same answer to the same offer, the fee, joining
-- at the end), the calendar, the stream and the save, and the console.
--
-- The real Staff, Agency, Worker, Settings, Morale, PayReviews, Holidays,
-- Training, WorkingHours and TCAgencyEvent; jobs, overheads and a new
-- candidate's look and name faked.

local TODAY = 100
local AUGUST = 6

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
    Season = { SPRING = 0, SUMMER = 1, AUTUMN = 2, WINTER = 3 }
    FSBaseMission.INGAME_NOTIFICATION_INFO = "info"
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    TheContractorJobGeneration = { JOB_PAY_BASELINE = 0.8 }
    TheContractorJob = { STATE = { ACCEPTED = "accepted", ALLOCATED = "allocated", IN_PROGRESS = "in_progress" } }
    TheContractorDrivers = { getModEnv = function() return nil end }

    world:load("src/util/TCWorkerAppearance.lua")
    world:load("src/util/TCNames.lua")
    world:load("src/util/TCConsole.lua")
    world:load("src/business/Settings.lua")
    world:load("src/business/Worker.lua")
    world:load("src/business/Staff.lua")
    world:load("src/business/Strikes.lua")
    world:load("src/business/Agency.lua")
    world:load("src/business/Office.lua")
    world:load("src/business/Workshop.lua")
    world:load("src/util/TCADSWorkshop.lua")
    world:load("src/business/WorkingHours.lua")
    world:load("src/business/Training.lua")
    world:load("src/business/Morale.lua")
    world:load("src/business/PayReviews.lua")
    world:load("src/business/Holidays.lua")
    world:load("src/events/TCAgencyEvent.lua")

    g_currentMission.environment = { currentYear = 1, currentPeriod = AUGUST, currentDayInPeriod = 1,
        daysPerPeriod = 1, plannedDaysPerPeriod = 1, currentMonotonicDay = TODAY, currentHour = 12,
        dayTime = 12 * 3600000 }

    world.broadcasts = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.broadcasts, event) end }
    TCStaffCandidateAddedEvent = { new = function(candidate) return { added = candidate.id } end }
    TCStaffCandidateRemovedEvent = { new = function(id) return { removed = id } end }
    TCWorkerHiredEvent = { new = function(worker) return { hired = worker.id } end }
    TCWorkerReleasedEvent = { new = function(farmId, workerId) return { released = workerId } end }
    TCWorkerStatusChangedEvent = {
        new = function(farmId, workerId, status) return { status = status, workerId = workerId } end,
        showNotification = function() end,
    }
    TCWorkerOvertimeEvent = { new = function() return { overtime = true } end }
    TCWorkerMoraleChangedEvent = {
        new = function() return { morale = true } end,
        showNotification = function() end,
    }
    TCWorkerHolidayChangedEvent = {
        new = function() return { holiday = true } end,
        showNotification = function() end,
    }

    world.balance = 1000000
    world.money = {}
    world.wages = 0
    g_farmManager.getFarmById = function()
        return { getBalance = function() return world.balance end }
    end
    g_farmManager.getFarmByUserId = function()
        return { farmId = 1 }
    end
    g_currentMission.addMoney = function(_, amount, farmId, moneyType)
        world.balance = world.balance + amount
        table.insert(world.money, { amount = amount, farmId = farmId, moneyType = moneyType })
    end

    local tc = g_currentMission.TheContractor
    tc.Settings = TheContractorSettings.new()
    tc.Staff = setmetatable({ workersByFarm = {}, candidatePool = {}, nextWorkerId = 1 }, TheContractorStaff_mt)
    tc.Agency = TheContractorAgency.new()
    tc.Office = TheContractorOffice.new()
    tc.WorkingHours = TheContractorWorkingHours.new()
    tc.Morale = TheContractorMorale.new()
    tc.PayReviews = TheContractorPayReviews.new()
    tc.Strikes = TheContractorStrikes.new()
    tc.Holidays = TheContractorHolidays.new()
    tc.Training = TheContractorTraining.new()
    tc.Company = { hasCompany = function() return true end }
    tc.Notices = { remove = function() end, publish = function() end }
    tc.Finances = {
        recordWages = function(_, farmId, amount)
            world.wages = world.wages + amount
        end,
    }
    world.ensured = 0
    tc.Overheads = { ensureRequired = function() world.ensured = world.ensured + 1 end }
    tc.Poaching = { onWorkerGone = function() end }
    world.posted = {}
    tc.Inbox = {
        getMessages = function() return {} end,
        postMessage = function(_, farmId, kind, titleKey, bodyKey, args)
            table.insert(world.posted, { kind = kind, args = args })
        end,
        removeMessage = function() end,
    }
    world.sickened = {}
    tc.HealthSafety = {
        getSicknessMultiplier = function() return 1 end,
        getExtraDayChance = function() return 0 end,
        onWorkerFellSick = function(_, farmId, worker) table.insert(world.sickened, worker.id) end,
    }

    -- Jobs: world.jobs, and unallocating sends the crew home through a
    -- cooldown (world.withCooldown) or straight back.
    world.jobs = {}
    function world:addJob(def)
        def.getTypeText = function() return "Plough" end
        def.getLocationText = function() return "Field 3" end
        table.insert(self.jobs, def)
        return def
    end
    world.unallocated = {}
    world.withCooldown = true
    tc.Jobs = {
        getAllJobs = function() return world.jobs end,
        getJob = function(_, farmId, jobId)
            for _, job in ipairs(world.jobs) do
                if job.id == jobId then
                    return job
                end
            end
            return nil
        end,
        unallocateJob = function(_, farmId, jobId)
            local job = tc.Jobs:getJob(farmId, jobId)
            table.insert(world.unallocated, jobId)
            job.state = TheContractorJob.STATE.ACCEPTED
            local workerId = job.assignedWorkerId
            job.assignedWorkerId = nil
            tc.Staff:setWorkerStatus(farmId, workerId, world.withCooldown and TheContractorWorker.STATUS.COOLDOWN or
                TheContractorWorker.STATUS.IDLE)
            return true
        end,
    }

    -- What a new candidate needs that the stubs don't have.
    TheContractorStaff.generateName = function() return "Agency Person" end
    TCWorkerAppearance.rollGender = function() return "male" end
    TCWorkerAppearance.roll = function() return {} end
    TCWorkerAppearance.writeStream = function() end
    TCWorkerAppearance.readStream = function() return {} end
    TCWorkerAppearance.writeXML = function() end
    TCWorkerAppearance.readXML = function() return {} end

    TCConsole.reset()
    TheContractorAgency.registerConsoleCommands()

    world.tc = tc
    return world, tc
end

-- One of the agency's people, with these terms (availableMonths, minMonths,
-- minUplift), stats fixed so their market value is known.
local function addAgencyPerson(tc, id, available, minMonths, minUplift)
    local person = TheContractorWorker.new(id, nil, "Person " .. id, 6, { small = 7, medium = 5 }, 0, 40, 0, 1, 0.5,
        { harvesting = 6, baling = 4 }, 5)
    person.salary = TheContractorPayReviews.getMarketValue(person)
    person.agency = { availableMonths = available, minMonths = minMonths, minUplift = minUplift }
    tc.Staff:applyCandidateAdded(person)
    return person
end

local function addWorker(tc, id)
    local worker = TheContractorWorker.new(id, 1, "Worker " .. id, 5, { small = 6 }, 2500, 30, 3, 1, 0.5,
        { harvesting = 5 }, 5)
    worker.hiredPeriod = 1
    worker.holidayYear = 1
    tc.Staff:registerWorker(worker)
    return worker
end

local function poolCount(tc)
    return #tc.Agency:getPool()
end

test("the terms: months free for, the fewest taken (a no stays a no) and the least rise to stay on", function()
    setup()
    local A = TheContractorAgency
    assertEquals(A.rollTerms(0.1, {}), 1, "1 month")
    assertEquals(A.rollTerms(0.5, {}), 2, "2 months")
    assertEquals(A.rollTerms(0.95, {}), 3, "3 months")
    local available, minMonths = A.rollTerms(0.95, { 0.1, 0.9 })
    assertEquals(available, 3)
    assertEquals(minMonths, 2, "a yes to 2, then a no to 1")
    _, minMonths = A.rollTerms(0.95, { 0.9, 0.1 })
    assertEquals(minMonths, 3, "a no to 2 means no to 1 too")
    _, minMonths = A.rollTerms(0.95, { 0.1, 0.1 })
    assertEquals(minMonths, 1)

    assertEquals(A.rollMinUplift(0.05), 0, "takes the market rate")
    assertEquals(A.rollMinUplift(0.11), 2)
    assertEquals(A.rollMinUplift(0.34), 10)
    assertEquals(A.rollMinUplift(0.5), nil, "never")
    local never, steps = 0, 1000
    for i = 0, steps - 1 do
        local uplift = A.rollMinUplift((i + 0.5) / steps)
        if uplift == nil then
            never = never + 1
        else
            assertTrue(A.isUpliftStep(uplift), "a step " .. uplift)
        end
    end
    assertTrue(never / steps >= 0.6, "most never want a permanent job: " .. never / steps)
end)

test("the agency's books: never past three, mostly new faces each month, none in the candidates' list", function()
    local world, tc = setup()
    math.randomseed(7)
    tc.Agency:ensureInitialPool()
    assertEquals(poolCount(tc), TheContractorAgency.POOL_MAX_SIZE, "full at the start")

    local seen, arrivals, months, days = {}, 0, 60, 28
    for _, person in ipairs(tc.Agency:getPool()) do
        seen[person.id] = true
    end
    local stays = {}
    local firstSeen = {}
    for day = 1, months * days do
        tc.Agency:updatePool(days)
        assertTrue(poolCount(tc) <= TheContractorAgency.POOL_MAX_SIZE, "cap")
        local present = {}
        for _, person in ipairs(tc.Agency:getPool()) do
            present[person.id] = true
            if not seen[person.id] then
                seen[person.id] = true
                firstSeen[person.id] = day
                arrivals = arrivals + 1
            end
        end
        for id, start in pairs(firstSeen) do
            if not present[id] then
                table.insert(stays, (day - start) / days)
                firstSeen[id] = nil
            end
        end
    end
    local total = 0
    for _, stay in ipairs(stays) do
        total = total + stay
    end
    local averageStay = total / #stays
    assertTrue(averageStay < 1, "about a month or less on the books: " .. averageStay)
    assertTrue(arrivals / months >= 2, "new faces a month: " .. arrivals / months)

    assertEquals(#tc.Staff:getCandidatePool(1), 0, "not candidates")
    assertEquals(tc.Staff:getOpenPoolCount(), 0, "not counted against the candidates' cap")
    for _, person in ipairs(tc.Agency:getPool()) do
        assertTrue(not TheContractorStaff.isCandidateFor(person, 1), "can't be hired")
        assertEquals(tc.Staff:hireWorker(1, person.id), nil, "hiring refused")
    end
    assertTrue(#world.money == 0, "nothing paid")
end)

test("the agency's people are mostly better than the open market's", function()
    local _, tc = setup()
    math.randomseed(3)
    local agencyPay, openPay = {}, {}
    for i = 1, 400 do
        tc.Staff.candidatePool = {}
        local person = tc.Agency:addCandidate()
        table.insert(agencyPay, person.salary)
        local candidate = tc.Staff:addCandidateToPool()
        table.insert(openPay, candidate.salary)
    end
    table.sort(agencyPay)
    table.sort(openPay)
    local agencyMedian, openMedian = agencyPay[200], openPay[200]
    TCLog.info("agency median %d, open market median %d", agencyMedian, openMedian)
    assertTrue(agencyMedian > openMedian * 1.15, "agency " .. agencyMedian .. ", open " .. openMedian)
    assertTrue(agencyPay[20] < openMedian, "but not always")
end)

test("booking: a refused length stays refused, and the whole booking's paid at the wage rate", function()
    local world, tc = setup()
    local person = addAgencyPerson(tc, 5, 3, 2, 6)
    local A = TheContractorAgency
    local ANSWER = A.ANSWER

    assertEquals(tc.Agency:book(1, 5, 1), ANSWER.TOO_SHORT)
    assertEquals(tc.Agency:book(1, 5, 1), ANSWER.TOO_SHORT, "and again")
    assertEquals(tc.Agency:book(1, 5, 4), ANSWER.TOO_LONG)
    assertEquals(tc.Agency:book(1, 99, 2), ANSWER.GONE)
    world.balance = 10
    assertEquals(tc.Agency:book(1, 5, 2), ANSWER.CANNOT_AFFORD)
    assertEquals(#world.money, 0, "nothing paid")
    world.balance = 1000000

    local market = TheContractorPayReviews.getMarketValue(person)
    local monthly = math.floor(market * 1.5 + 0.5)
    local answer, cost = tc.Agency:book(1, 5, 2)
    assertEquals(answer, ANSWER.BOOKED)
    assertEquals(cost, TheContractorStaff.scalePay(monthly) * 2)
    assertEquals(world.money[1].amount, -cost)
    assertEquals(world.money[1].moneyType, MoneyType.TC_AGENCY)
    assertEquals(world.wages, cost, "counted as wages")

    local worker = tc.Staff:getWorker(1, 5)
    assertTrue(TheContractorStaff.isTemp(worker), "a temp")
    assertEquals(tc.Staff:getCandidate(5), nil, "off the agency's books")
    assertEquals(worker.salary, monthly, "paid their temp rate")
    assertEquals(worker.agency.lastDay, TCCalendar.addMonths(TODAY, 2) - 1)
    assertEquals(worker.agency.minUplift, 6, "kept, for an offer")
    assertEquals(world.broadcasts[#world.broadcasts].hired, 5)
end)

test("the wage rate setting sets a candidate's rate; a booking keeps the one it was made at", function()
    local _, tc = setup()
    local person = addAgencyPerson(tc, 5, 2, 1, nil)
    local market = TheContractorPayReviews.getMarketValue(person)
    tc.Settings:set("tempWageRate", 2)
    assertEquals(TheContractorAgency.getMonthlyPay(person), market * 2)
    tc.Agency:book(1, 5, 1)
    tc.Settings:set("tempWageRate", 3)
    assertEquals(TheContractorAgency.getMonthlyPay(tc.Staff:getWorker(1, 5)), market * 2, "booked at 2x")
end)

test("temps are spared sickness, morale, holidays, training, growth, notice, the salary run and the headcount", function()
    local world, tc = setup()
    addAgencyPerson(tc, 5, 2, 1, nil)
    tc.Agency:book(1, 5, 2)
    local temp = tc.Staff:getWorker(1, 5)
    local staff = addWorker(tc, 6)

    assertEquals(tc.Staff:getHeadcount(1), 1, "the agency employs the temp")
    assertEquals(#tc.Staff:getPermanentRoster(1), 1)
    assertEquals(tc.Staff:getTotalSalary(1), TheContractorStaff.scalePay(staff.salary), "not in the salary run")

    -- Every roll comes up.
    local realRandom = math.random
    math.random = function(low, high)
        if low == nil then
            return 0
        end
        return low
    end
    temp.sicknessPropensity, staff.sicknessPropensity = 1, 1
    tc.Staff:updateSickness()
    assertEquals(temp.status, TheContractorWorker.STATUS.IDLE, "never sick")
    assertEquals(staff.status, TheContractorWorker.STATUS.SICK, "the staff can be")
    tc.Staff:makeWorkerSick(1, temp)
    assertEquals(temp.sickDaysRemaining, 0, "not even made sick")

    tc.Morale:adjust(1, { temp, staff }, -10)
    assertEquals(temp.morale, TheContractorWorker.MORALE_START, "morale never moves")
    assertTrue(staff.morale < TheContractorWorker.MORALE_START, "the staff's does")
    tc.Morale:onDayChanged()
    assertEquals(temp.hiredPeriod, nil, "no hire date")
    tc.Morale:onPeriodChanged()
    assertEquals(temp.morale, TheContractorWorker.MORALE_START, "no drift, no quitting")
    assertEquals(temp.leavesAtPeriod, nil)
    -- August: the harvest bonus is for the farm's own staff.
    assertEquals(#world.posted, 1, "the harvest bonus asked about")
    assertEquals(world.posted[1].args[3], 1, "for one worker")

    tc.Holidays:onDayChanged()
    assertEquals(temp.holidayYear, nil, "no holiday allowance")
    assertEquals(temp.holidayAllowance, 0)

    local booked = tc.Training:requestBooking(1, 5, "spraying")
    assertEquals(booked, false, "no training")
    assertEquals(temp.trainingCert, nil)

    local before = temp.workSpeed
    tc.Staff:growWorker(1, 5, "small", "harvesting", 1)
    assertEquals(temp.workSpeed, before, "no growth")
    assertEquals(temp.skills.harvesting, 6)
    assertEquals(tc.Staff:boostWorker(1, 5, "harvesting"), nil, "no step up")

    tc.Staff:announceLeaving(1, 5, 1, true)
    assertEquals(temp.leavesAtPeriod, nil, "no notice")
    assertEquals(tc.Staff:releaseWorker(1, 5), false, "no early release")
    assertTrue(tc.Staff:getWorker(1, 5) ~= nil)
    assertEquals(tc.PayReviews:requestRise(1, 5, "expected"), false, "no pay rise")
    assertEquals(tc.Morale:requestBonus(1, 5, 250), false, "no bonus")
    math.random = realRandom
end)

test("overtime builds up as usual and is paid as a temp leaves", function()
    local world, tc = setup()
    addAgencyPerson(tc, 5, 1, 1, nil)
    tc.Agency:book(1, 5, 1)
    local temp = tc.Staff:getWorker(1, 5)
    local rate = TheContractorWorkingHours.getHourlyRate(temp)
    assertNear(rate, TheContractorStaff.scalePay(temp.salary) /
        (g_currentMission.environment.daysPerPeriod * TheContractorWorkingHours.getHoursPerDay()) *
        TheContractorWorkingHours.OVERTIME_RATE, 1e-6, "on their temp pay")
    temp.overtimeOwed, temp.overtimeMinutes = 12.4, 60

    g_currentMission.environment.currentMonotonicDay = temp.agency.lastDay + 1
    local paidBefore = #world.money
    tc.Agency:onDayChanged()
    assertEquals(tc.Staff:getWorker(1, 5), nil, "back to the agency")
    assertEquals(#world.money, paidBefore + 1)
    assertEquals(world.money[#world.money].amount, -12, "their overtime")
    assertEquals(world.money[#world.money].moneyType, MoneyType.TC_WAGES)
    local released = false
    for _, event in ipairs(world.broadcasts) do
        released = released or event.released == 5
    end
    assertTrue(released, "everyone told")
end)

test("a temp's last day is worked; after it a job they're on is halted and they leave once back", function()
    local world, tc = setup()
    addAgencyPerson(tc, 5, 1, 1, nil)
    tc.Agency:book(1, 5, 1)
    local temp = tc.Staff:getWorker(1, 5)
    tc.Staff:setWorkerStatus(1, 5, TheContractorWorker.STATUS.ASSIGNED)
    world:addJob({ id = 31, farmId = 1, assignedWorkerId = 5, state = TheContractorJob.STATE.IN_PROGRESS })
    world:addJob({ id = 32, farmId = 1, assignedWorkerId = 6, state = TheContractorJob.STATE.IN_PROGRESS })

    g_currentMission.environment.currentMonotonicDay = temp.agency.lastDay
    tc.Agency:onDayChanged()
    assertEquals(#world.unallocated, 0, "their last day is a working day")

    g_currentMission.environment.currentMonotonicDay = temp.agency.lastDay + 1
    tc.Agency:onDayChanged()
    assertEquals(#world.unallocated, 1, "only their job")
    assertEquals(world.unallocated[1], 31)
    assertEquals(world.jobs[1].state, TheContractorJob.STATE.ACCEPTED, "back to allocate")
    assertTrue(tc.Staff:getWorker(1, 5) ~= nil, "still on their way back")
    assertEquals(temp.status, TheContractorWorker.STATUS.COOLDOWN)

    tc.Staff:setWorkerStatus(1, 5, TheContractorWorker.STATUS.IDLE)
    assertEquals(tc.Staff:getWorker(1, 5), nil, "gone once back")
end)

test("a temp sent straight back from a halted job leaves once, not twice", function()
    local world, tc = setup()
    world.withCooldown = false
    addAgencyPerson(tc, 5, 1, 1, nil)
    tc.Agency:book(1, 5, 1)
    local temp = tc.Staff:getWorker(1, 5)
    temp.overtimeOwed = 20
    tc.Staff:setWorkerStatus(1, 5, TheContractorWorker.STATUS.ASSIGNED)
    world:addJob({ id = 31, farmId = 1, assignedWorkerId = 5, state = TheContractorJob.STATE.ALLOCATED })

    g_currentMission.environment.currentMonotonicDay = temp.agency.lastDay + 1
    local paidBefore = #world.money
    tc.Agency:onDayChanged()
    assertEquals(tc.Staff:getWorker(1, 5), nil, "gone")
    assertEquals(#world.money, paidBefore + 1, "overtime paid once")
end)

test("a permanent job: the same offer gets the same answer, a better one can win them, and they join at the end", function()
    local world, tc = setup()
    local person = addAgencyPerson(tc, 5, 1, 1, 6)
    tc.Agency:book(1, 5, 1)
    local temp = tc.Staff:getWorker(1, 5)
    local ANSWER = TheContractorAgency.ANSWER
    local market = TheContractorPayReviews.getMarketValue(temp)
    local paid = #world.money

    assertEquals((tc.Agency:offerPermanent(1, 5, 0)), ANSWER.NO)
    assertEquals((tc.Agency:offerPermanent(1, 5, 0)), ANSWER.NO, "asked again")
    assertEquals((tc.Agency:offerPermanent(1, 5, 4)), ANSWER.NO)
    assertEquals((tc.Agency:offerPermanent(1, 5, 5)), ANSWER.NO, "not a step")
    assertEquals(#world.money, paid, "asking is free")
    assertTrue(not TheContractorAgency.isJoining(temp))

    local answer, salary = tc.Agency:offerPermanent(1, 5, 6)
    assertEquals(answer, ANSWER.YES)
    assertEquals(salary, math.floor(market * 1.06 + 0.5))
    assertEquals(temp.agency.permanentSalary, salary)
    assertEquals(world.money[#world.money].amount, -tc.Settings:scaleCost(TheContractorAgency.TRANSFER_FEE), "the fee")
    assertEquals(world.money[#world.money].moneyType, MoneyType.TC_AGENCY)
    assertEquals((tc.Agency:offerPermanent(1, 5, 10)), ANSWER.ALREADY)
    local agreed = world.broadcasts[#world.broadcasts]
    assertEquals(agreed.type, TCAgencyEvent.TYPE.AGREED)
    assertEquals(agreed.amount, salary)

    -- Out on a job when the booking ends: they carry on.
    tc.Staff:setWorkerStatus(1, 5, TheContractorWorker.STATUS.ASSIGNED)
    world:addJob({ id = 31, farmId = 1, assignedWorkerId = 5, state = TheContractorJob.STATE.IN_PROGRESS })
    g_currentMission.environment.currentMonotonicDay = temp.agency.lastDay + 1
    tc.Agency:onDayChanged()
    assertEquals(#world.unallocated, 0, "not taken off the job")
    assertTrue(not TheContractorStaff.isTemp(temp), "on the staff")
    assertEquals(temp.salary, salary)
    assertEquals(temp.expectedSalary, salary)
    assertEquals(temp.morale, TheContractorWorker.MORALE_START)
    assertEquals(temp.hiredPeriod, TCCalendar.getPeriodIndex())
    assertTrue(temp.holidayYear ~= nil, "a holiday allowance")
    assertEquals(world.money[#world.money].amount, -TheContractorStaff.scalePay(salary), "the first month")
    assertEquals(world.money[#world.money].moneyType, MoneyType.TC_WAGES)
    assertEquals(world.ensured, 1, "employer's liability")
    assertEquals(world.broadcasts[#world.broadcasts].type, TCAgencyEvent.TYPE.JOINED)
    assertEquals(tc.Staff:getHeadcount(1), 1)

    local never = addAgencyPerson(tc, 7, 1, 1, nil)
    tc.Agency:book(1, 7, 1)
    assertEquals((tc.Agency:offerPermanent(1, 7, 10)), ANSWER.NO, "some never will")
    assertEquals((tc.Agency:offerPermanent(1, 6, 0)), ANSWER.NOT_TEMP, "no one to ask")
end)

test("a joined temp's state reaches every machine", function()
    local world, tc = setup()
    addAgencyPerson(tc, 5, 1, 1, 0)
    tc.Agency:book(1, 5, 1)
    local temp = tc.Staff:getWorker(1, 5)
    tc.Agency:offerPermanent(1, 5, 0)
    g_currentMission.environment.currentMonotonicDay = temp.agency.lastDay + 1
    tc.Agency:onDayChanged()
    local joined = world.broadcasts[#world.broadcasts]

    local stream = world:newStream()
    joined:writeStream(stream)
    local copy = TCAgencyEvent.emptyNew()
    stream.position = 0
    local client = { agency = { lastDay = 1 }, farmId = 1, salary = 1 }
    copy.run = function() end
    copy:readStream(stream, {})
    TheContractorAgency.applyJoined(client, copy.state)
    assertEquals(client.agency, nil)
    assertEquals(client.salary, temp.salary)
    assertEquals(client.morale, temp.morale)
    assertEquals(client.hiredPeriod, temp.hiredPeriod)
    assertEquals(client.holidayAllowance, temp.holidayAllowance)
end)

test("a booking's last day keeps its date when the days per month change", function()
    local _, tc = setup()
    -- Booked in August at a day a month: the booking runs into autumn.
    addAgencyPerson(tc, 5, 3, 1, nil)
    tc.Agency:book(1, 5, 3)
    local temp = tc.Staff:getWorker(1, 5)
    local before = TCCalendar.getModel()
    local beforeDay = temp.agency.lastDay
    local beforeIndex = TCCalendar.getDayInfo(beforeDay, before)

    g_currentMission.environment.plannedDaysPerPeriod = 3
    local after = TCCalendar.getModel()
    tc.Agency:remapDates(before, after)
    local afterIndex, dayInPeriod, daysPerPeriod = TCCalendar.getDayInfo(temp.agency.lastDay, after)
    assertEquals(afterIndex, beforeIndex, "the same month")
    assertEquals(dayInPeriod, daysPerPeriod, "to its end")
    assertEquals(daysPerPeriod, 3, "autumn at the new length")
    assertTrue(temp.agency.lastDay > beforeDay, "a later day number")
end)

test("what's streamed and saved: the hidden terms stay on the server, and in the save", function()
    local world, tc = setup()
    local person = addAgencyPerson(tc, 5, 3, 2, 4)
    local nothing = function() end
    local stream = world:newStream()
    TheContractorStaff.writeWorker(stream, person)
    local read = TheContractorStaff.readWorker(stream)
    assertEquals(read.agency.availableMonths, 3)
    assertEquals(read.agency.minMonths, nil, "hidden")
    assertEquals(read.agency.minUplift, nil, "hidden")
    assertTrue(TheContractorAgency.isAgencyCandidate(read))

    local xml = {}
    TheContractorStaff.writeWorkerXML(xml, "w", person)
    local loaded = TheContractorStaff.readWorkerXML(xml, "w", nil)
    assertEquals(loaded.agency.availableMonths, 3)
    assertEquals(loaded.agency.minMonths, 2)
    assertEquals(loaded.agency.minUplift, 4)

    tc.Agency:book(1, 5, 3)
    local temp = tc.Staff:getWorker(1, 5)
    temp.agency.permanentSalary = 3100
    local stream2 = world:newStream()
    TheContractorStaff.writeWorker(stream2, temp)
    local readTemp = TheContractorStaff.readWorker(stream2)
    assertTrue(TheContractorAgency.isTemp(readTemp))
    assertEquals(readTemp.agency.lastDay, temp.agency.lastDay)
    assertEquals(readTemp.agency.permanentSalary, 3100)
    assertEquals(readTemp.agency.minUplift, nil, "hidden")

    local xml2 = {}
    TheContractorStaff.writeWorkerXML(xml2, "w", temp)
    local loadedTemp = TheContractorStaff.readWorkerXML(xml2, "w", 1)
    assertTrue(TheContractorAgency.isTemp(loadedTemp))
    assertEquals(loadedTemp.agency.lastDay, temp.agency.lastDay)
    assertEquals(loadedTemp.agency.minUplift, 4)
    assertEquals(loadedTemp.agency.permanentSalary, 3100)
    assertEquals(loadedTemp.salary, temp.salary, "their booked rate, not recomputed")

    local never = addAgencyPerson(tc, 8, 1, 1, nil)
    local xml3 = {}
    TheContractorStaff.writeWorkerXML(xml3, "w", never)
    assertEquals(TheContractorStaff.readWorkerXML(xml3, "w", nil).agency.minUplift, nil, "never stays never")

    local plain = addWorker(tc, 9)
    local stream3 = world:newStream()
    TheContractorStaff.writeWorker(stream3, plain)
    assertEquals(TheContractorStaff.readWorker(stream3).agency, nil)
    nothing()
end)

test("a booking or an offer from a client comes back to that client alone", function()
    local world, tc = setup()
    addAgencyPerson(tc, 5, 2, 2, nil)
    local sent = {}
    local connection = {
        getIsServer = function() return false end,
        sendEvent = function(_, event) table.insert(sent, event) end,
    }
    local request = TCAgencyEvent.newRequest(TCAgencyEvent.KIND.BOOK, 1, 5, 1, 42)
    request:run(connection)
    assertEquals(#sent, 1)
    assertEquals(sent[1].type, TCAgencyEvent.TYPE.ANSWER)
    assertEquals(sent[1].token, 42)
    assertEquals(sent[1].answer, TheContractorAgency.ANSWER.TOO_SHORT)

    -- Another farm's player can't book for farm 1.
    g_currentMission.connectionsToPlayer = { [connection] = { farmId = 2 } }
    TCAgencyEvent.newRequest(TCAgencyEvent.KIND.BOOK, 1, 5, 2, 43):run(connection)
    assertEquals(sent[2].answer, 0, "no answer")
    assertTrue(tc.Staff:getCandidate(5) ~= nil, "not booked")

    -- The answer, on the client.
    local fromServer = { getIsServer = function() return true end }
    TCAgencyEvent.newAnswer(7, TCAgencyEvent.KIND.BOOK, TheContractorAgency.ANSWER.BOOKED, 5, 900):run(fromServer)
    local answer = tc.Agency:takeAnswer(7)
    assertEquals(answer.answer, TheContractorAgency.ANSWER.BOOKED)
    assertEquals(answer.amount, 900)
    assertEquals(tc.Agency:takeAnswer(7), nil, "taken once")

    -- The host answers itself.
    g_currentMission.connectionsToPlayer = nil
    local token = tc.Agency:request(TCAgencyEvent.KIND.BOOK, 1, 5, 2)
    assertEquals(tc.Agency:takeAnswer(token).answer, TheContractorAgency.ANSWER.BOOKED)
end)

test("the console books from the agency and offers a permanent job", function()
    local world, tc = setup()
    addAgencyPerson(tc, 5, 2, 1, 2)
    local console = function(args)
        return TCConsole.dispatch(TCConsole.groups.worker, args)
    end
    console({ "book", "5", "4" })
    assertTrue(tc.Staff:getWorker(1, 5) == nil, "too long a booking for the command")
    console({ "book", "5", "2" })
    assertTrue(TheContractorStaff.isTemp(tc.Staff:getWorker(1, 5)), "booked")
    console({ "offerPermanent", "5", "3" })
    assertTrue(not TheContractorAgency.isJoining(tc.Staff:getWorker(1, 5)), "not a step")
    console({ "offerPermanent", "5", "2" })
    assertTrue(TheContractorAgency.isJoining(tc.Staff:getWorker(1, 5)), "staying on")
end)

test("every text the agency's dialogs and notices use is there", function()
    setup()
    local keys = { "tc_agency_bookedInfo", "tc_agency_goneInfo", "tc_agency_failedInfo", "tc_agency_cannotAfford",
        "tc_agency_cannotAffordNow", "tc_agency_permanentYes", "tc_agency_leftNotification",
        "tc_agency_joinedNotification", "tc_agency_haltedNotification", "tc_moneyType_agency", "finance_tcAgency",
        "tc_setting_tempWageRate", "tc_toolTip_tempWageRate" }
    for i = 1, TheContractorAgency.REASON_VARIANTS do
        table.insert(keys, "tc_agency_refuseShort_" .. i)
        table.insert(keys, "tc_agency_permanentNo_" .. i)
    end
    for _, key in ipairs(keys) do
        assertTrue(g_i18n:hasText(key), key)
    end
    for id = 1, 10 do
        local variant = TheContractorAgency.getReasonVariant({ id = id })
        assertTrue(variant >= 1 and variant <= TheContractorAgency.REASON_VARIANTS, "a variant")
    end
end)
