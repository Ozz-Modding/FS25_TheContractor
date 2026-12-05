-- Agency temp staff (201). A small pool of people on an agency's books, a
-- People view of its own beside the candidates, mostly (not only) more
-- experienced than the open market. Any farm can book one for 1 to 3
-- months; a temp works like any hired worker (allocation, dispatch, the
-- AI, overtime) but none of the permanent staff's systems apply to them.
--
-- The pool: agency people sit in Staff's candidatePool with an `agency`
-- table (so their look, age, events and save are a candidate's), but they
-- are never in the candidates' list (Staff.isCandidateFor). At most
-- POOL_MAX_SIZE, turning over fast: POOL_ARRIVALS_PER_MONTH new faces a
-- month and each leaves at POOL_LEAVE_RATE a month, split over the days as
-- 174's candidate pool is, so most are gone within a month. Each is rolled
-- through Staff:addCandidateToPool with EXPERIENCED_CHANCE of a full
-- career's experience whatever their age, and the best of STAT_ROLLS sets
-- of stats (by market value).
--
-- Their terms: available for up to 1-3 months (availableMonths, by
-- MONTH_WEIGHTS, shown). Hidden (server-only): the fewest months they'll
-- take (minMonths: each month shorter than they're after is taken at
-- SHORTER_ACCEPT_CHANCE, stopping at the first no, so a refused length
-- stays refused), and the smallest rise over market value that would make
-- them stay on permanently (minUplift, a percent from UPLIFT_STEPS, or nil
-- for never: WILLING_AT_MARKET take a permanent job at market value,
-- WILLING_WITH_RISE more for one of the rises, the rest never).
--
-- Booking: the whole booking is paid up front, at their market value x the
-- tempWageRate setting a month (fixed at booking: worker.salary becomes
-- that, so 097's overtime is paid on it as it is for anyone), scaled to
-- this month's pay (scalePay), under MoneyType.TC_AGENCY. They join the
-- roster with worker.agency = { lastDay, minUplift, permanentSalary }:
-- lastDay is a date (TCCalendar.addMonths, moved in remapDates), the last
-- day they work. There's no early release.
--
-- The booking's end: at the first day change after lastDay, a temp out on
-- an allocated or started job is taken off it (Jobs:unallocateJob, so the
-- crew comes home and the job's back to be allocated or taken over), and
-- leaves as soon as they're back (Staff:setWorkerStatus asks onBackIdle).
-- Anyone idle (or off on a break) leaves there and then, any overtime paid
-- as they go. One driving for the player (037) leaves when they stop.
--
-- A permanent job: the player offers market value plus one of
-- UPLIFT_STEPS; the same offer always gets the same answer (minUplift),
-- so asking again at a bigger rise can turn a no into a yes, and asking
-- is free. A yes charges TRANSFER_FEE (1x UK, Settings:scaleCost) at once
-- and fixes permanentSalary; they stay a temp until the booking ends,
-- then are hired as Staff:hireWorker hires (Staff:startEmployment: the
-- first month's salary up front, holiday allowance, morale and the rest)
-- instead of leaving, and aren't taken off a job for it.
--
-- What temps are spared (TheContractorStaff.isTemp): sickness (031) and
-- its inspection (055), injury (104), employer's liability and the H&S
-- programme's headcount (051, 055), growth (030), morale (056) and the
-- harvest bonus, pay reviews (058), poaching (083), holidays (040),
-- training (054, 092), retirement and notice (039), the salary run and
-- pension (036, 051), and the show's entrant and day off (170, 172).
--
-- State lives on the people (saved and streamed with them by Staff), so
-- this subsystem's own save and sync are stubs.

TheContractorAgency = {}
TheContractorAgency_mt = Class(TheContractorAgency)

TheContractorAgency.POOL_MAX_SIZE = 3
TheContractorAgency.POOL_ARRIVALS_PER_MONTH = 3
TheContractorAgency.POOL_LEAVE_RATE = 1.2
TheContractorAgency.EXPERIENCED_CHANCE = 0.8
TheContractorAgency.STAT_ROLLS = 2
TheContractorAgency.MAX_MONTHS = 3
-- Up to 1, 2 and 3 months.
TheContractorAgency.MONTH_WEIGHTS = { 0.3, 0.4, 0.3 }
TheContractorAgency.SHORTER_ACCEPT_CHANCE = 0.5
TheContractorAgency.UPLIFT_STEPS = { 0, 2, 4, 6, 8, 10 }
TheContractorAgency.WILLING_AT_MARKET = 0.1
TheContractorAgency.WILLING_WITH_RISE = 0.25
-- 1x UK, what an agency charges to take a temp on permanently.
TheContractorAgency.TRANSFER_FEE = 250
-- How many ways each kind of answer is put (tc_agency_refuseShort_<n>,
-- tc_agency_permanentNo_<n>), picked by the person's id.
TheContractorAgency.REASON_VARIANTS = 3

-- What a booking or an offer came to (the answer to the player who asked).
TheContractorAgency.ANSWER = {
    BOOKED = 1,
    GONE = 2,
    TOO_LONG = 3,
    TOO_SHORT = 4,
    CANNOT_AFFORD = 5,
    NO_COMPANY = 6,
    YES = 7,
    NO = 8,
    NOT_TEMP = 9,
    ALREADY = 10,
}

table.insert(FinanceStats.statNames, "tcAgency")
FinanceStats.statNameToIndex["tcAgency"] = #FinanceStats.statNames

function TheContractorAgency.new()
    local self = {}
    setmetatable(self, TheContractorAgency_mt)

    -- Client: answers to this machine's own requests, by token, until the
    -- menu takes them (MenuContractor:checkPendingAgency).
    self.answers = {}
    self.nextToken = 1

    MoneyType.TC_AGENCY = MoneyType.register("tcAgency", "tc_moneyType_agency")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1

    return self
end

-- Query API (every machine) ---------------------------------------------------

-- A temp: booked from the agency onto a farm's roster.
function TheContractorAgency.isTemp(worker)
    return worker ~= nil and worker.agency ~= nil and worker.farmId ~= nil
end

-- One of the agency's people, not booked yet.
function TheContractorAgency.isAgencyCandidate(candidate)
    return candidate ~= nil and candidate.agency ~= nil and candidate.farmId == nil
end

-- Everyone on the agency's books, by id.
function TheContractorAgency:getPool()
    local result = {}
    for _, candidate in pairs(g_currentMission.TheContractor.Staff.candidatePool) do
        if TheContractorAgency.isAgencyCandidate(candidate) then
            table.insert(result, candidate)
        end
    end
    table.sort(result, function(a, b)
        return a.id < b.id
    end)
    return result
end

-- The tempWageRate setting, 1.5 without settings (tests).
function TheContractorAgency.getWageRate()
    local tc = g_currentMission.TheContractor
    local settings = tc ~= nil and tc.Settings or nil
    local rate = settings ~= nil and settings.get ~= nil and settings:get("tempWageRate") or nil
    return rate or 1.5
end

-- An agency person's full-month pay (unscaled, as a salary is stored): a
-- candidate's at today's rate, a temp's what they were booked at.
function TheContractorAgency.getMonthlyPay(person)
    if TheContractorAgency.isTemp(person) then
        return person.salary
    end
    return math.floor(TheContractorPayReviews.getMarketValue(person) * TheContractorAgency.getWageRate() + 0.5)
end

-- What booking them for `months` costs today, in whole money.
function TheContractorAgency.getBookingCost(candidate, months)
    return TheContractorStaff.scalePay(TheContractorAgency.getMonthlyPay(candidate)) * months
end

-- The last day a booking from `startDay` for `months` works (inclusive).
function TheContractorAgency.getLastDay(startDay, months)
    return math.max(startDay, TCCalendar.addMonths(startDay, months) - 1)
end

-- A temp whose booking is over (past their last day).
function TheContractorAgency.isBookingOver(worker, today)
    today = today or g_currentMission.environment.currentMonotonicDay
    return TheContractorAgency.isTemp(worker) and worker.agency.lastDay ~= nil and today > worker.agency.lastDay
end

-- A temp who's agreed to stay on permanently when the booking ends.
function TheContractorAgency.isJoining(worker)
    return TheContractorAgency.isTemp(worker) and worker.agency.permanentSalary ~= nil
end

-- The salary a permanent offer of market value plus `uplift` percent is.
function TheContractorAgency.getPermanentSalary(worker, uplift)
    return math.floor(TheContractorPayReviews.getMarketValue(worker) * (1 + uplift / 100) + 0.5)
end

function TheContractorAgency.isUpliftStep(uplift)
    for _, step in ipairs(TheContractorAgency.UPLIFT_STEPS) do
        if step == uplift then
            return true
        end
    end
    return false
end

-- The transfer fee as it's charged today.
function TheContractorAgency.getTransferFee()
    local tc = g_currentMission.TheContractor
    if tc ~= nil and tc.Settings ~= nil then
        return tc.Settings:scaleCost(TheContractorAgency.TRANSFER_FEE)
    end
    return TheContractorAgency.TRANSFER_FEE
end

-- Which way an answer's put for this person (1..REASON_VARIANTS).
function TheContractorAgency.getReasonVariant(person)
    return (person.id % TheContractorAgency.REASON_VARIANTS) + 1
end

-- Rolling (server) ------------------------------------------------------------

-- Months available (1-MAX_MONTHS, MONTH_WEIGHTS) and the fewest they'll
-- take. monthRoll (0-1) and shorterRolls ({ 0-1, ... }, one a month
-- shorter) are for the tests; math.random() for any not given.
function TheContractorAgency.rollTerms(monthRoll, shorterRolls)
    monthRoll = monthRoll or math.random()
    local available = #TheContractorAgency.MONTH_WEIGHTS
    local total = 0
    for i, weight in ipairs(TheContractorAgency.MONTH_WEIGHTS) do
        total = total + weight
        if monthRoll < total then
            available = i
            break
        end
    end

    local minMonths = available
    local i = 1
    while minMonths > 1 do
        local roll = shorterRolls ~= nil and shorterRolls[i] or math.random()
        if roll >= TheContractorAgency.SHORTER_ACCEPT_CHANCE then
            break
        end
        minMonths = minMonths - 1
        i = i + 1
    end
    return available, minMonths
end

-- The least rise (a percent from UPLIFT_STEPS) that would keep them on
-- permanently, or nil for never. roll: 0-1, math.random() if nil.
function TheContractorAgency.rollMinUplift(roll)
    roll = roll or math.random()
    if roll < TheContractorAgency.WILLING_AT_MARKET then
        return 0
    end
    local rises = #TheContractorAgency.UPLIFT_STEPS - 1
    local share = (roll - TheContractorAgency.WILLING_AT_MARKET) / TheContractorAgency.WILLING_WITH_RISE
    if share < 1 and rises > 0 then
        return TheContractorAgency.UPLIFT_STEPS[2 + math.min(rises - 1, math.floor(share * rises))]
    end
    return nil
end

-- A new agency person's terms (Staff:addCandidateToPool's options.agency).
function TheContractorAgency.rollCandidateAgency()
    local available, minMonths = TheContractorAgency.rollTerms()
    return { availableMonths = available, minMonths = minMonths,
        minUplift = TheContractorAgency.rollMinUplift() }
end

-- The pool (server) -----------------------------------------------------------

-- Today's expected arrivals and each person's chance of leaving, as
-- Staff.getDailyPoolOdds.
function TheContractorAgency.getDailyPoolOdds(daysPerPeriod)
    daysPerPeriod = math.max(1, daysPerPeriod or 1)
    local arrivals = TheContractorAgency.POOL_ARRIVALS_PER_MONTH / daysPerPeriod
    local leaveChance = 1 - math.exp(-TheContractorAgency.POOL_LEAVE_RATE / daysPerPeriod)
    return arrivals, leaveChance
end

-- One new person on the agency's books, or nil at the cap.
function TheContractorAgency:addCandidate()
    if #self:getPool() >= TheContractorAgency.POOL_MAX_SIZE then
        return nil
    end
    local staff = g_currentMission.TheContractor.Staff
    return staff:addCandidateToPool({
        agency = TheContractorAgency.rollCandidateAgency(),
        experienced = math.random() < TheContractorAgency.EXPERIENCED_CHANCE,
        statRolls = TheContractorAgency.STAT_ROLLS,
    })
end

-- From Staff's daily tick: leavers, then arrivals, as 174's pool.
function TheContractorAgency:updatePool(daysPerPeriod)
    if not g_currentMission:getIsServer() then
        return
    end
    local arrivals, leaveChance = TheContractorAgency.getDailyPoolOdds(daysPerPeriod)
    local staff = g_currentMission.TheContractor.Staff
    for _, candidate in ipairs(self:getPool()) do
        if math.random() < leaveChance then
            staff:removeCandidateFromPool(candidate.id)
        end
    end

    local count = math.floor(arrivals)
    if math.random() < arrivals - count then
        count = count + 1
    end
    for _ = 1, count do
        if self:addCandidate() == nil then
            break
        end
    end
end

-- At load: a full pool, so there's someone to book straight away.
function TheContractorAgency:ensureInitialPool()
    if not g_currentMission:getIsServer() then
        return
    end
    while #self:getPool() < TheContractorAgency.POOL_MAX_SIZE do
        if self:addCandidate() == nil then
            break
        end
    end
end

-- Booking (server) ------------------------------------------------------------

-- Why `months` of this person can't be booked by farmId, or nil.
function TheContractorAgency.getBookingProblem(candidate, months, farmId)
    local ANSWER = TheContractorAgency.ANSWER
    if not TheContractorAgency.isAgencyCandidate(candidate) then
        return ANSWER.GONE
    end
    local tc = g_currentMission.TheContractor
    if tc.Company ~= nil and not tc.Company:hasCompany(farmId) then
        return ANSWER.NO_COMPANY
    end
    if months == nil or months < 1 or months > candidate.agency.availableMonths then
        return ANSWER.TOO_LONG
    end
    -- Server-only: clients never hold it, so they find out on asking.
    if candidate.agency.minMonths ~= nil and months < candidate.agency.minMonths then
        return ANSWER.TOO_SHORT
    end
    local farm = g_farmManager:getFarmById(farmId)
    if farm == nil or farm:getBalance() < TheContractorAgency.getBookingCost(candidate, months) then
        return ANSWER.CANNOT_AFFORD
    end
    return nil
end

-- Books an agency person onto farmId's roster for `months` (TCAgencyEvent's
-- server side). Returns an ANSWER and what it cost.
function TheContractorAgency:book(farmId, candidateId, months)
    if not g_currentMission:getIsServer() then
        return nil, 0
    end
    local staff = g_currentMission.TheContractor.Staff
    local candidate = staff:getCandidate(candidateId)
    local problem = TheContractorAgency.getBookingProblem(candidate, months, farmId)
    if problem ~= nil then
        TCLog.info("TheContractor: farm %d couldn't book agency candidate %d for %s month(s): answer %d", farmId,
            candidateId, tostring(months), problem)
        return problem, 0
    end

    local monthlyPay = TheContractorAgency.getMonthlyPay(candidate)
    local cost = TheContractorAgency.getBookingCost(candidate, months)
    g_currentMission:addMoney(-cost, farmId, MoneyType.TC_AGENCY, true, true)
    g_currentMission.TheContractor.Finances:recordWages(farmId, cost)

    local today = g_currentMission.environment.currentMonotonicDay
    candidate.farmId = farmId
    candidate.salary = monthlyPay
    candidate.expectedSalary = monthlyPay
    candidate.agency = {
        lastDay = TheContractorAgency.getLastDay(today, months),
        minUplift = candidate.agency.minUplift,
    }
    staff:applyWorkerHired(candidate)

    if g_server ~= nil then
        g_server:broadcastEvent(TCWorkerHiredEvent.new(candidate))
    end

    TCLog.info("TheContractor: farm %d booked agency temp %d (%s) for %d month(s), until day %d, at %.0f a month (%.0f paid)",
        farmId, candidate.id, candidate.name, months, candidate.agency.lastDay, monthlyPay, cost)
    return TheContractorAgency.ANSWER.BOOKED, cost
end

-- A permanent job (server) ----------------------------------------------------

-- TCAgencyEvent's server side: a permanent job at market value plus
-- `uplift` percent. Returns an ANSWER and the salary offered.
function TheContractorAgency:offerPermanent(farmId, workerId, uplift)
    if not g_currentMission:getIsServer() then
        return nil, 0
    end
    local ANSWER = TheContractorAgency.ANSWER
    local worker = g_currentMission.TheContractor.Staff:getWorker(farmId, workerId)
    if not TheContractorAgency.isTemp(worker) then
        return ANSWER.NOT_TEMP, 0
    end
    if TheContractorAgency.isJoining(worker) then
        return ANSWER.ALREADY, worker.agency.permanentSalary
    end
    if not TheContractorAgency.isUpliftStep(uplift) then
        return ANSWER.NO, 0
    end

    local salary = TheContractorAgency.getPermanentSalary(worker, uplift)
    local minUplift = worker.agency.minUplift
    if minUplift == nil or uplift < minUplift then
        TCLog.info("TheContractor: farm %d offered temp %d (%s) a permanent job at +%d%% (%.0f): no", farmId,
            workerId, worker.name, uplift, salary)
        return ANSWER.NO, salary
    end

    local fee = TheContractorAgency.getTransferFee()
    g_currentMission:addMoney(-fee, farmId, MoneyType.TC_AGENCY, true, true)
    g_currentMission.TheContractor.Finances:recordWages(farmId, fee)

    TheContractorAgency.applyPermanentAgreed(worker, salary)
    if g_server ~= nil then
        g_server:broadcastEvent(TCAgencyEvent.newAgreed(farmId, workerId, salary))
    end
    TCLog.info("TheContractor: farm %d offered temp %d (%s) a permanent job at +%d%% (%.0f): yes, joining after day %d (%.0f fee)",
        farmId, workerId, worker.name, uplift, salary, worker.agency.lastDay, fee)
    return ANSWER.YES, salary
end

-- Every machine.
function TheContractorAgency.applyPermanentAgreed(worker, salary)
    if TheContractorAgency.isTemp(worker) then
        worker.agency.permanentSalary = salary
    end
end

-- The end of a booking (server) -----------------------------------------------

-- From Staff's daily tick, before anything else looks at the staff: every
-- temp whose booking's over joins, or is taken off their job and leaves.
function TheContractorAgency:onDayChanged()
    if not g_currentMission:getIsServer() then
        return
    end
    local tc = g_currentMission.TheContractor
    local today = g_currentMission.environment.currentMonotonicDay
    local due = {}
    for _, farmWorkers in pairs(tc.Staff.workersByFarm) do
        for _, worker in pairs(farmWorkers) do
            if TheContractorAgency.isBookingOver(worker, today) then
                table.insert(due, worker)
            end
        end
    end
    table.sort(due, function(a, b)
        return a.id < b.id
    end)

    for _, worker in ipairs(due) do
        if TheContractorAgency.isJoining(worker) then
            self:joinPermanently(worker)
        else
            self:haltJobs(worker)
            -- Sent straight back by the halt, they've gone already.
            if tc.Staff:getWorker(worker.farmId, worker.id) == worker and TheContractorAgency.canLeaveNow(worker) then
                self:endBooking(worker)
            end
        end
    end
end

-- Free to go now: idle (a break counts), not out on a job, in its
-- cooldown or driving.
function TheContractorAgency.canLeaveNow(worker)
    return worker.status == TheContractorWorker.STATUS.IDLE
end

-- Takes a temp whose booking's over off any allocated or started job: the
-- job goes back to be allocated (094), the crew home through its cooldown.
function TheContractorAgency:haltJobs(worker)
    local tc = g_currentMission.TheContractor
    for _, job in ipairs(tc.Jobs:getAllJobs(worker.farmId)) do
        if (job.assignedWorkerId == worker.id or job.haulerWorkerId == worker.id) and
                (job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS) then
            if tc.Jobs:unallocateJob(worker.farmId, job.id) then
                TCLog.info("TheContractor: farm %d job %d halted: temp %d (%s)'s booking is over", worker.farmId,
                    job.id, worker.id, worker.name)
                self:notifyFarm(worker.farmId, TCAgencyEvent.NOTICE.HALTED, worker, job.id)
            end
        end
    end
end

-- From Staff:setWorkerStatus as a temp's set idle: one whose booking's
-- over leaves now (returns true: the status change is taken care of).
function TheContractorAgency:onBackIdle(worker)
    if not TheContractorAgency.isBookingOver(worker) then
        return false
    end
    if TheContractorAgency.isJoining(worker) then
        self:joinPermanently(worker)
        return false
    end
    self:endBooking(worker)
    return true
end

-- The temp goes back to the agency: any overtime paid, off the roster.
function TheContractorAgency:endBooking(worker)
    local tc = g_currentMission.TheContractor
    local farmId, workerId = worker.farmId, worker.id
    tc.WorkingHours:payLeaver(farmId, worker)
    TCLog.info("TheContractor: farm %d temp %d (%s)'s booking ended", farmId, workerId, worker.name)

    self:notifyFarm(farmId, TCAgencyEvent.NOTICE.LEFT, worker)
    local hadWorkshopRole = worker.workshopRole ~= nil
    tc.Staff:applyWorkerReleased(farmId, workerId)
    if g_server ~= nil then
        g_server:broadcastEvent(TCWorkerReleasedEvent.new(farmId, workerId))
    end
    tc.Staff:onWorkerGone(farmId, workerId)
    if hadWorkshopRole and TCADSWorkshop ~= nil and TCADSWorkshop.refresh ~= nil then
        TCADSWorkshop.refresh(farmId)
    end
end

-- The temp stays on as a permanent worker at the agreed salary, hired as
-- Staff:hireWorker hires (the first month's pay up front).
function TheContractorAgency:joinPermanently(worker)
    local tc = g_currentMission.TheContractor
    local farmId = worker.farmId
    local salary = worker.agency.permanentSalary
    worker.agency = nil
    worker.salary = salary
    tc.Staff:startEmployment(worker)

    local firstPay = TheContractorStaff.scalePay(salary)
    g_currentMission:addMoney(-firstPay, farmId, MoneyType.TC_WAGES, true, true)
    tc.Finances:recordWages(farmId, firstPay)

    TCLog.info("TheContractor: farm %d temp %d (%s) joined the staff at %.0f a month (%.0f paid)", farmId, worker.id,
        worker.name, salary, firstPay)

    TCAgencyEvent.showNotification(TCAgencyEvent.NOTICE.JOINED, worker)
    if g_server ~= nil then
        g_server:broadcastEvent(TCAgencyEvent.newJoined(worker))
    end
    tc.Overheads:ensureRequired(farmId)
end

-- Every machine: the hire's fields, as Staff:startEmployment set them.
function TheContractorAgency.applyJoined(worker, state)
    if worker == nil then
        return
    end
    worker.agency = nil
    worker.salary = state.salary
    worker.expectedSalary = state.salary
    worker.morale = state.morale
    worker.hiredPeriod = state.hiredPeriod
    worker.holidayAllowance = state.holidayAllowance
end

-- The host's notification and every other machine's, through the event.
function TheContractorAgency:notifyFarm(farmId, notice, worker, jobId)
    TCAgencyEvent.showNotification(notice, worker, jobId)
    if g_server ~= nil then
        g_server:broadcastEvent(TCAgencyEvent.newNotice(farmId, notice, worker, jobId))
    end
end

-- Requests (every machine) ----------------------------------------------------

-- Asks the server to book or offer, and returns the token its answer will
-- come back under (takeAnswer). The host answers itself straight away.
function TheContractorAgency:request(kind, farmId, personId, value)
    local token = self.nextToken
    self.nextToken = self.nextToken + 1
    if g_currentMission:getIsServer() then
        local answer, amount = self:handleRequest(kind, farmId, personId, value)
        self:onAnswer(token, kind, answer, personId, amount)
    else
        g_client:getServerConnection():sendEvent(TCAgencyEvent.newRequest(kind, farmId, personId, value, token))
    end
    return token
end

-- Server: one request, by kind (TCAgencyEvent.KIND).
function TheContractorAgency:handleRequest(kind, farmId, personId, value)
    if kind == TCAgencyEvent.KIND.BOOK then
        return self:book(farmId, personId, value)
    elseif kind == TCAgencyEvent.KIND.OFFER then
        return self:offerPermanent(farmId, personId, value)
    end
    return nil, 0
end

-- Client (or host): an answer to one of this machine's requests.
function TheContractorAgency:onAnswer(token, kind, answer, personId, amount)
    self.answers[token] = { kind = kind, answer = answer, personId = personId, amount = amount }
end

-- The answer under a token, taken (nil while it's still on its way).
function TheContractorAgency:takeAnswer(token)
    local answer = self.answers[token]
    self.answers[token] = nil
    return answer
end

-- Calendar (160, 161) ---------------------------------------------------------

-- Every machine: a booking's last day keeps its date.
function TheContractorAgency:remapDates(fromModel, toModel)
    for _, farmWorkers in pairs(g_currentMission.TheContractor.Staff.workersByFarm) do
        for _, worker in pairs(farmWorkers) do
            if TheContractorAgency.isTemp(worker) and worker.agency.lastDay ~= nil then
                worker.agency.lastDay = TCCalendar.remapDay(worker.agency.lastDay, fromModel, toModel, true)
            end
        end
    end
end

-- Stream and save (from Staff's writeWorker/readWorker and XML) ---------------

-- What clients see: a candidate's months available, a temp's last day and
-- any permanent salary agreed. minMonths and minUplift stay on the server.
function TheContractorAgency.writeState(streamId, worker)
    local agency = worker.agency
    if streamWriteBool(streamId, agency ~= nil) then
        streamWriteUInt8(streamId, agency.availableMonths or 0)
        streamWriteInt32(streamId, agency.lastDay or 0)
        streamWriteFloat32(streamId, agency.permanentSalary or 0)
    end
end

function TheContractorAgency.readState(streamId)
    if not streamReadBool(streamId) then
        return nil
    end
    local availableMonths = streamReadUInt8(streamId)
    local lastDay = streamReadInt32(streamId)
    local permanentSalary = streamReadFloat32(streamId)
    return {
        availableMonths = availableMonths > 0 and availableMonths or nil,
        lastDay = lastDay > 0 and lastDay or nil,
        permanentSalary = permanentSalary > 0 and permanentSalary or nil,
    }
end

function TheContractorAgency.writeXML(xmlFile, key, worker)
    local agency = worker.agency
    if agency == nil then
        return
    end
    key = key .. ".agency"
    setXMLBool(xmlFile, key .. "#temp", true)
    if agency.availableMonths ~= nil then
        setXMLInt(xmlFile, key .. "#availableMonths", agency.availableMonths)
    end
    if agency.minMonths ~= nil then
        setXMLInt(xmlFile, key .. "#minMonths", agency.minMonths)
    end
    -- -1: never.
    setXMLInt(xmlFile, key .. "#minUplift", agency.minUplift or -1)
    if agency.lastDay ~= nil then
        setXMLInt(xmlFile, key .. "#lastDay", agency.lastDay)
    end
    if agency.permanentSalary ~= nil then
        setXMLFloat(xmlFile, key .. "#permanentSalary", agency.permanentSalary)
    end
end

function TheContractorAgency.readXML(xmlFile, key, worker)
    key = key .. ".agency"
    if not hasXMLProperty(xmlFile, key) then
        return
    end
    local minUplift = getXMLInt(xmlFile, key .. "#minUplift")
    if minUplift ~= nil and minUplift < 0 then
        minUplift = nil
    end
    worker.agency = {
        availableMonths = getXMLInt(xmlFile, key .. "#availableMonths"),
        minMonths = getXMLInt(xmlFile, key .. "#minMonths"),
        minUplift = minUplift,
        lastDay = getXMLInt(xmlFile, key .. "#lastDay"),
        permanentSalary = getXMLFloat(xmlFile, key .. "#permanentSalary"),
    }
    if worker.farmId == nil then
        local months = worker.agency.availableMonths or 1
        worker.agency.availableMonths = math.max(1, math.min(TheContractorAgency.MAX_MONTHS, months))
        worker.agency.lastDay = nil
        worker.agency.permanentSalary = nil
    elseif worker.agency.lastDay == nil then
        -- A temp with no date: their booking ends today.
        worker.agency.lastDay = g_currentMission.environment.currentMonotonicDay
    end
end

-- The subsystem's own (its state is on the people).
function TheContractorAgency:loadFromXMLFile(xmlFile)
end

function TheContractorAgency:saveToXmlFile(xmlFile)
end

function TheContractorAgency:writeInitialClientState(streamId, connection)
end

function TheContractorAgency:readInitialClientState(streamId, connection)
end

-- Console (tcWorker, tcDebug) -------------------------------------------------

local function formatAnswer(answer)
    for name, value in pairs(TheContractorAgency.ANSWER) do
        if value == answer then
            return string.lower(name)
        end
    end
    return tostring(answer)
end

function TheContractorAgency.registerConsoleCommands()
    TCConsole.registerHint("agencyPerson", "someone on the agency's books: their id, or the start of their name (tcWorker agency)")
    TCConsole.registerHint("temp", "a temp on your roster: their id, or the start of their name (tcWorker list)")

    TCConsole.register("worker", "agency", {
        description = "The agency's people you can book: id, speed, monthly rate, months available, tractors, skills",
        serverOnly = false,
        run = function(farmId, args)
            local pool = g_currentMission.TheContractor.Agency:getPool()
            if #pool == 0 then
                return "No one's on the agency's books."
            end
            local lines = { string.format("Agency (rate %.2fx market value):", TheContractorAgency.getWageRate()) }
            for _, person in ipairs(pool) do
                table.insert(lines, string.format("#%d %s - speed %d, %.0f a month, up to %d month(s), tractors: %s, skills: %s",
                    person.id, person.name, person.workSpeed,
                    TheContractorStaff.scalePay(TheContractorAgency.getMonthlyPay(person)),
                    person.agency.availableMonths or 1,
                    TheContractorStaff.formatTierCapability(person.tierCapability),
                    TheContractorStaff.formatSkills(person.skills)))
            end
            return table.concat(lines, "\n")
        end,
    })

    TCConsole.register("worker", "book", {
        args = "<agencyPerson> <months>",
        description = "Book someone from the agency for 1-3 months, paid up front (they may turn a short booking down)",
        run = function(farmId, args)
            local agency = g_currentMission.TheContractor.Agency
            local person, problem = TCConsole.findPerson(agency:getPool(), args[1], "agency person")
            if person == nil then
                return problem or false
            end
            local months = TCConsole.toCount(args[2], nil)
            if months == nil or months < 1 or months > TheContractorAgency.MAX_MONTHS then
                return false
            end
            local name = person.name
            local answer, cost = agency:book(farmId, person.id, months)
            if answer == TheContractorAgency.ANSWER.BOOKED then
                return string.format("Booked %s (#%d) for %d month(s), until %s, for %.0f", name, person.id, months,
                    TCCalendar.formatDay(person.agency.lastDay), cost)
            end
            return string.format("%s (#%d) wasn't booked: %s", name, person.id, formatAnswer(answer))
        end,
    })

    TCConsole.register("worker", "offerPermanent", {
        args = "<temp> <percent: 0|2|4|6|8|10>",
        description = "Offer a temp a permanent job from the end of their booking (the agency's fee is charged if they say yes)",
        run = function(farmId, args)
            local worker, problem = TCConsole.findWorker(farmId, args[1])
            if worker == nil then
                return problem or false
            end
            local uplift = TCConsole.toCount(args[2], nil)
            if uplift == nil or not TheContractorAgency.isUpliftStep(uplift) then
                return false
            end
            local answer, salary = g_currentMission.TheContractor.Agency:offerPermanent(farmId, worker.id, uplift)
            return string.format("%s (#%d), offered %.0f a month: %s", worker.name, worker.id,
                TheContractorStaff.scalePay(salary or 0), formatAnswer(answer))
        end,
    })

    TCConsole.register("debug", "agency", {
        description = "The agency's hidden terms: each person's fewest months and the least rise they'd stay on for",
        run = function(farmId, args)
            local tc = g_currentMission.TheContractor
            local lines = {}
            local function minUpliftText(agency)
                return agency.minUplift ~= nil and string.format("+%d%%", agency.minUplift) or "never"
            end
            for _, person in ipairs(tc.Agency:getPool()) do
                table.insert(lines, string.format("pool #%d %s: up to %d month(s), takes %d or more, permanent at %s",
                    person.id, person.name, person.agency.availableMonths or 1, person.agency.minMonths or 1,
                    minUpliftText(person.agency)))
            end
            for _, worker in ipairs(tc.Staff:getRoster(farmId)) do
                if TheContractorAgency.isTemp(worker) then
                    table.insert(lines, string.format("temp #%d %s: last day %d (%s), permanent at %s%s", worker.id,
                        worker.name, worker.agency.lastDay or 0, TCCalendar.formatDay(worker.agency.lastDay or 0),
                        minUpliftText(worker.agency), worker.agency.permanentSalary ~= nil and
                        string.format(", joining at %.0f", worker.agency.permanentSalary) or ""))
                end
            end
            if #lines == 0 then
                return "No one on the agency's books and no temps."
            end
            return table.concat(lines, "\n")
        end,
    })

    TCConsole.register("debug", "endBooking", {
        args = "<temp>",
        description = "End a temp's booking now, as the day after their last day would",
        run = function(farmId, args)
            local worker, problem = TCConsole.findWorker(farmId, args[1])
            if worker == nil then
                return problem or false
            end
            if not TheContractorAgency.isTemp(worker) then
                return string.format("%s isn't a temp", worker.name)
            end
            local name = worker.name
            local today = g_currentMission.environment.currentMonotonicDay
            worker.agency.lastDay = today - 1
            g_currentMission.TheContractor.Agency:onDayChanged()
            local still = g_currentMission.TheContractor.Staff:getWorker(farmId, worker.id)
            if still == nil then
                return string.format("%s's booking has ended", name)
            elseif not TheContractorAgency.isTemp(still) then
                return string.format("%s has joined the staff", name)
            end
            return string.format("%s's booking has ended: they leave once they're back", name)
        end,
    })
end
