-- Invoices and bad debt (049). A completed job is billed rather than paid
-- (TheContractorJobs:completeJob -> invoiceJob): the customer pays some
-- time later, sometimes late, sometimes never. Payment lands under
-- MoneyType.TC_JOB_PAYOUT on the daily tick. The Finances tab plans cash
-- flow around it, and this file also keeps the farm's year-to-date totals
-- (invoiced, received, written off, wages) for that tab.
--
-- Invoice: { id, farmId, jobId, amount, issuedDay, dueDay, status,
-- settledDay } - days are monotonic. dueDay is what the player is told.
-- Server-only, never streamed (so nobody can peek): paymentDay, the day it
-- will actually be paid (nil for a bad debt), and the isBadDebt/isLate
-- flags behind it. They're saved in the XML.
--
-- An overdue invoice could be a late payer or a bad debt - the player
-- can't tell which. One overdue for WRITE_OFF_AFTER_PERIODS is written off
-- automatically, with an Overview notice; the player can write one off
-- sooner from the Finances tab.
--
-- 053: or pursue it (requestPursuit) - free with legal cover, a solicitor's
-- fee without (see TheContractorAssociation). The invoice goes to
-- `pursuing` and isn't written off automatically. PURSUIT_MIN-MAX_PERIODS
-- later it resolves: a late payer always pays, a bad debt pays with
-- RECOVERY_CHANCE_COVERED/_SOLICITOR, otherwise it's written off. A late
-- payer whose own payment day comes first just pays then. Public pursuit
-- fields: pursuitStartDay, pursuitFee (0 under legal cover); the day it
-- resolves, pursuitResolveDay, stays on the server like paymentDay.
--
-- 057: an office administrator (TheContractorOffice, 090) swaps in
-- shorter delays and lower bad-debt and late-payer chances for the
-- invoices issued while they're employed.
--
-- 113: the customer's pay habit (TheContractorFarmers.PAY_HABITS, hidden
-- from the player) scales those two chances, so some farmers tend to pay
-- late. Pursuing an invoice costs the customer's relationship.
--
-- 270: a farmer can be asked about their overdue invoices in their yard
-- (130's chat, chaseInvoices): they pay there and then, or tomorrow
-- (paymentDay moved, always kept), or fob the player off. Each invoice can be
-- asked about once a month: chaseAgainDay, the first day it can be again
-- (nil: never asked), is server-only and saved like paymentDay.
--
-- A job type flagged paysPromptly (JOB_TYPES; 116's favours) is due some
-- day within the month (PROMPT_DELAY_WEIGHTS, administrator or not) and
-- never late or a bad debt, whatever the customer's habit.
--
-- With the lateInvoices setting off, invoiceJob pays on the spot (the
-- pre-049 behaviour) and no invoice is kept. Invoices already issued still
-- run their course.
--
-- 204: an invoice for another farm's posted job (TCOwnJobPosting) names
-- that farm as its payerFarmId. It's always due exactly a month on
-- (whatever the lateInvoices setting, with no late or bad debt roll and no
-- administrator's say), and paid that day: the payer's money is taken
-- (under TC_CONTRACT_WORK, whatever its balance) and the contractor paid.
-- A payer deleted with it unpaid is liquidated (liquidate): the contractor
-- is paid there and then, and the invoice marked liquidated.

TheContractorFinances = {}
TheContractorFinances_mt = Class(TheContractorFinances)

table.insert(FinanceStats.statNames, "tcContractWork")
FinanceStats.statNameToIndex["tcContractWork"] = #FinanceStats.statNames
-- 212: a fee for calling off a posted job, paid by one farm to the other.
table.insert(FinanceStats.statNames, "tcCallOffFee")
FinanceStats.statNameToIndex["tcCallOffFee"] = #FinanceStats.statNames

TheContractorFinances.STATUS = {
    OUTSTANDING = "outstanding",
    PAID = "paid",
    OVERDUE = "overdue",
    WRITTEN_OFF = "writtenOff",
    PURSUING = "pursuing",
}

-- Payment delay in whole periods, weighted toward shorter ones. A random
-- day within the period goes on top, so payments don't all land on a
-- period boundary. These and the two chances below are the numbers without
-- an office administrator (057).
TheContractorFinances.DELAY_WEIGHTS = {
    { periods = 0, weight = 35 },
    { periods = 1, weight = 35 },
    { periods = 2, weight = 20 },
    { periods = 3, weight = 10 },
}

-- A paysPromptly job type's delay: within the month it's done in.
TheContractorFinances.PROMPT_DELAY_WEIGHTS = {
    { periods = 0, weight = 1 },
}

-- Rolled at issue, hidden. A bad debt is never paid; a late payer (only
-- from the good debts) pays 1-2 periods after the due day.
TheContractorFinances.BAD_DEBT_CHANCE = 0.05
TheContractorFinances.LATE_PAYER_CHANCE = 0.15
TheContractorFinances.LATE_MIN_PERIODS = 1
TheContractorFinances.LATE_MAX_PERIODS = 2

-- Periods past its due day before an overdue invoice is written off.
TheContractorFinances.WRITE_OFF_AFTER_PERIODS = 6
-- How long the write-off notice stays on the Overview board.
TheContractorFinances.WRITE_OFF_NOTICE_MONTHS = 3

-- Pursuing an overdue invoice (053): how long it takes, and how likely a
-- bad debt is to pay up in the end, with legal cover or a solicitor.
TheContractorFinances.PURSUIT_MIN_PERIODS = 1
TheContractorFinances.PURSUIT_MAX_PERIODS = 2
TheContractorFinances.RECOVERY_CHANCE_COVERED = 0.8
TheContractorFinances.RECOVERY_CHANCE_SOLICITOR = 0.65

-- Asking a farmer about their overdue invoices in person (270): the chance
-- they agree to pay, by how they feel about the farm (Relationships.BANDS'
-- keys), before their pay habit's chaseBonus. A bad debt among them scales it.
TheContractorFinances.CHASE_CHANCES = {
    excellent = 0.85,
    good = 0.7,
    neutral = 0.6,
    poor = 0.3,
    fallenOut = 0.1,
}
TheContractorFinances.CHASE_BAD_DEBT_MULTIPLIER = 0.5
-- The share of those agreeing who pay on the spot; the rest pay tomorrow.
TheContractorFinances.CHASE_PAY_NOW_CHANCE = 0.5
-- Months before the same invoice can be asked about again.
TheContractorFinances.CHASE_COOLDOWN = 1

TheContractorFinances.CHASE_RESULT = {
    NOTHING_OWED = 1,
    ASKED = 2,          -- asked within the cooldown already
    PAID = 3,
    TOMORROW = 4,
    FOBBED_OFF = 5,
}

-- Settled (paid/written off) invoices are dropped from the save once
-- they're this many periods old. The Finances tab's invoice history lists
-- the same span (two years).
TheContractorFinances.KEEP_SETTLED_PERIODS = 24

-- The forecast covers this month and the next FORECAST_PERIODS - 1.
TheContractorFinances.FORECAST_PERIODS = 3

TheContractorFinances.YEAR_STAT_KEYS = { "invoiced", "received", "writtenOff", "wages", "overheads", "claims",
    "legal", "training", "fines", "insurancePayouts", "goodNews", "disposal" }

function TheContractorFinances.new()
    local self = {}
    setmetatable(self, TheContractorFinances_mt)

    -- invoicesById[id] = invoice. Ids are unique across all farms.
    self.invoicesById = {}
    self.nextInvoiceId = 1

    -- yearStatsByFarm[farmId] = { year, invoiced, received, writtenOff, wages,
    -- overheads, claims, legal, training, fines, insurancePayouts, goodNews,
    -- disposal }
    self.yearStatsByFarm = {}

    -- 204: a posting farm paying a contractor's invoice.
    MoneyType.TC_CONTRACT_WORK = MoneyType.register("tcContractWork", "tc_moneyType_contractWork")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1
    -- 212: a fee for calling off a posted job (TCOwnJobPosting).
    MoneyType.TC_CALL_OFF_FEE = MoneyType.register("tcCallOffFee", "tc_moneyType_callOffFee")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1

    return self
end

-- Query API -----------------------------------------------------------------

function TheContractorFinances:getInvoice(invoiceId)
    return self.invoicesById[invoiceId]
end

-- The farm's open invoices (outstanding, overdue and pursuing), oldest due
-- first.
function TheContractorFinances:getOpenInvoices(farmId)
    local result = {}
    for _, invoice in pairs(self.invoicesById) do
        if invoice.farmId == farmId and invoice.status ~= TheContractorFinances.STATUS.PAID and
            invoice.status ~= TheContractorFinances.STATUS.WRITTEN_OFF then
            table.insert(result, invoice)
        end
    end
    table.sort(result, function(a, b)
        if a.dueDay ~= b.dueDay then
            return a.dueDay < b.dueDay
        end
        return a.id < b.id
    end)
    return result
end

-- The farm's settled invoices (paid and written off) from the last
-- KEEP_SETTLED_PERIODS, latest settled first. Older ones are only dropped
-- at the next save, so they're left out here too.
function TheContractorFinances:getSettledInvoices(farmId)
    local environment = g_currentMission.environment
    local keepAfterDay = environment.currentMonotonicDay -
        TheContractorFinances.KEEP_SETTLED_PERIODS * environment.daysPerPeriod

    local result = {}
    for _, invoice in pairs(self.invoicesById) do
        if invoice.farmId == farmId and invoice.settledDay ~= nil and invoice.settledDay >= keepAfterDay then
            table.insert(result, invoice)
        end
    end
    table.sort(result, function(a, b)
        if a.settledDay ~= b.settledDay then
            return a.settledDay > b.settledDay
        end
        return a.id > b.id
    end)
    return result
end

-- 204: the unpaid invoices another farm's to pay (payerFarmId), oldest
-- due first.
function TheContractorFinances:getUnpaidInvoicesOwedBy(payerFarmId)
    local result = {}
    for _, invoice in pairs(self.invoicesById) do
        if invoice.payerFarmId == payerFarmId and invoice.settledDay == nil then
            table.insert(result, invoice)
        end
    end
    table.sort(result, function(a, b)
        return a.id < b.id
    end)
    return result
end

-- The invoice for one of the farm's jobs, or nil (none kept with the
-- lateInvoices setting off, or dropped from the save once settled).
function TheContractorFinances:getInvoiceForJob(farmId, jobId)
    for _, invoice in pairs(self.invoicesById) do
        if invoice.farmId == farmId and invoice.jobId == jobId then
            return invoice
        end
    end
    return nil
end

-- Total of the farm's invoices with this status.
function TheContractorFinances:getTotal(farmId, status)
    local total = 0
    for _, invoice in pairs(self.invoicesById) do
        if invoice.farmId == farmId and invoice.status == status then
            total = total + invoice.amount
        end
    end
    return total
end

-- This calendar year's totals for the farm; zeros if nothing's happened
-- this year. Keyed by the display year (TCCalendar.getDisplayYear), so they
-- run January to December, not the game's March to February.
function TheContractorFinances:getYearStats(farmId)
    local environment = g_currentMission.environment
    local year = TCCalendar.getDisplayYear(environment.currentYear, environment.currentPeriod)
    local stats = self.yearStatsByFarm[farmId]
    if stats == nil or stats.year ~= year then
        return { year = year, invoiced = 0, received = 0, writtenOff = 0, wages = 0,
            overheads = 0, claims = 0, legal = 0, training = 0, fines = 0, insurancePayouts = 0,
            goodNews = 0, disposal = 0 }
    end
    return stats
end

-- Cash-flow forecast: { periodIndex, income, wages, overheads } for this
-- month and the next FORECAST_PERIODS - 1. income is what outstanding
-- invoices are due to bring in that month, by their due day - overdue ones
-- aren't counted, since nobody knows if they'll pay - with the rent from
-- let land (261). wages is the current
-- salary bill plus pension (051), charged at the start of each month, so
-- this month's (already paid) is 0. overheads (051) are the policy charges
-- falling in that month, also charged at its start, with the rent on leased
-- land (259).
function TheContractorFinances:getForecast(farmId)
    local tc = g_currentMission.TheContractor
    local firstIndex = TCCalendar.getPeriodIndex()
    local wageBill = tc.Staff:getWageBill(farmId)

    local rows = {}
    for i = 1, TheContractorFinances.FORECAST_PERIODS do
        local periodIndex = firstIndex + i - 1
        table.insert(rows, {
            periodIndex = periodIndex,
            -- 261: from the tenants of let land, at the start of the month.
            income = i > 1 and tc.LandLettings ~= nil and
                tc.LandLettings:getForecastForPeriod(farmId, periodIndex) or 0,
            wages = i > 1 and wageBill or 0,
            overheads = i > 1 and tc.Overheads:getForecastForPeriod(farmId, periodIndex) +
                (tc.LandLeases ~= nil and tc.LandLeases:getForecastForPeriod(farmId, periodIndex) or 0) or 0,
        })
    end

    for _, invoice in pairs(self.invoicesById) do
        if invoice.farmId == farmId and invoice.status == TheContractorFinances.STATUS.OUTSTANDING then
            local periodIndex = TCCalendar.getDayInfo(invoice.dueDay)
            local row = rows[periodIndex - firstIndex + 1]
            if row ~= nil then
                row.income = row.income + invoice.amount
            end
        end
    end
    return rows
end

-- Invoicing (server-only) -------------------------------------------------

local function rollDelayPeriods(weights)
    local totalWeight = 0
    for _, entry in ipairs(weights) do
        totalWeight = totalWeight + entry.weight
    end
    local roll = math.random() * totalWeight
    for _, entry in ipairs(weights) do
        roll = roll - entry.weight
        if roll < 0 then
            return entry.periods
        end
    end
    return weights[#weights].periods
end

-- Whether a job's type is flagged paysPromptly (JOB_TYPES).
function TheContractorFinances.paysPromptly(job)
    local jobDef = TheContractorJobGeneration ~= nil and TheContractorJobGeneration.JOB_TYPES[job.jobType] or nil
    return jobDef ~= nil and jobDef.paysPromptly == true
end

-- Called from TheContractorJobs:completeJob with job.paymentAmount set.
-- Either invoices it (setting job.invoiceDueDay) or, with late/unpaid
-- invoices switched off, pays it now.
function TheContractorFinances:invoiceJob(job)
    if not g_currentMission:getIsServer() then
        return
    end

    local amount = job.paymentAmount
    -- 106: nothing to bill for a job done for nothing.
    if amount == nil or amount <= 0 then
        return
    end
    self:addToYearStats(job.farmId, "invoiced", amount)

    -- 204: another farm's posted job, on its own terms.
    if job.customerFarmId ~= nil then
        self:invoicePostedJob(job, amount)
        return
    end

    if not g_currentMission.TheContractor.Settings:get("lateInvoices") then
        g_currentMission:addMoney(amount, job.farmId, MoneyType.TC_JOB_PAYOUT, true, true)
        self:addToYearStats(job.farmId, "received", amount)
        return
    end

    local today = g_currentMission.environment.currentMonotonicDay
    -- 057: credit control, if they employ an office administrator.
    local administrator = g_currentMission.TheContractor.Office

    -- Some day in the month the delay lands in, by the calendar (161: a
    -- planned days-per-month change allowed for). At least a day, so even a
    -- prompt payer pays on a later day tick.
    local paysPromptly = TheContractorFinances.paysPromptly(job)
    local delayWeights = paysPromptly and TheContractorFinances.PROMPT_DELAY_WEIGHTS or
        administrator:getDelayWeights(job.farmId)
    local dueFrom = TCCalendar.addMonths(today, rollDelayPeriods(delayWeights))
    local dueDay = math.max(today + 1, dueFrom + math.random(0, TCCalendar.getDaysPerPeriodOn(dueFrom) - 1))

    local habit = g_currentMission.TheContractor.Farmers:getPayHabit(job.customerId)
    local isBadDebt = not paysPromptly and
        math.random() < administrator:getBadDebtChance(job.farmId) * habit.badDebtMultiplier
    local isLate = not paysPromptly and not isBadDebt and
        math.random() < administrator:getLatePayerChance(job.farmId) * habit.latePayerMultiplier
    local paymentDay = nil
    if isLate then
        paymentDay = math.random(TCCalendar.addMonths(dueDay, TheContractorFinances.LATE_MIN_PERIODS),
            TCCalendar.addMonths(dueDay, TheContractorFinances.LATE_MAX_PERIODS))
    elseif not isBadDebt then
        paymentDay = dueDay
    end

    local invoice = {
        id = self.nextInvoiceId,
        farmId = job.farmId,
        jobId = job.id,
        amount = amount,
        issuedDay = today,
        dueDay = dueDay,
        status = TheContractorFinances.STATUS.OUTSTANDING,
        settledDay = nil,
        paymentDay = paymentDay,
        isBadDebt = isBadDebt,
        isLate = isLate,
    }
    self:applyInvoiceIssued(invoice)
    job.invoiceDueDay = dueDay

    if g_server ~= nil then
        g_server:broadcastEvent(TCInvoiceIssuedEvent.new(invoice))
    end

    TCLog.info("TheContractor: farm %d invoice %d for job %d: %.0f due day %d (%s, a %s payer)", invoice.farmId,
        invoice.id, invoice.jobId, amount, dueDay,
        isBadDebt and "bad debt" or (isLate and ("late, pays day " .. paymentDay) or "on time"), habit.key)
end

-- 204: due exactly a month on and paid that day, by the farm it was for.
-- Server-only, from invoiceJob.
function TheContractorFinances:invoicePostedJob(job, amount)
    local today = g_currentMission.environment.currentMonotonicDay
    local dueDay = math.max(today + 1, TCCalendar.addMonths(today, 1))
    local invoice = {
        id = self.nextInvoiceId,
        farmId = job.farmId,
        jobId = job.id,
        amount = amount,
        issuedDay = today,
        dueDay = dueDay,
        status = TheContractorFinances.STATUS.OUTSTANDING,
        settledDay = nil,
        paymentDay = dueDay,
        isBadDebt = false,
        isLate = false,
        payerFarmId = job.customerFarmId,
    }
    self:applyInvoiceIssued(invoice)
    job.invoiceDueDay = dueDay

    if g_server ~= nil then
        g_server:broadcastEvent(TCInvoiceIssuedEvent.new(invoice))
    end

    TCLog.info("TheContractor: farm %d invoice %d for job %d: %.0f to farm %d, due and paid day %d", invoice.farmId,
        invoice.id, invoice.jobId, amount, invoice.payerFarmId, dueDay)
end

-- 161, every machine (TCCalendarChange): an unsettled invoice's days
-- moved to the same dates - its due day (and the job's copy, shown in its
-- summary), and on the server the day it'll really be paid and the day a
-- pursuit resolves - each to the end of its share of the month.
function TheContractorFinances:remapDates(fromModel, toModel)
    local jobs = g_currentMission.TheContractor.Jobs
    for _, invoice in pairs(self.invoicesById) do
        if invoice.settledDay == nil then
            invoice.dueDay = TCCalendar.remapDay(invoice.dueDay, fromModel, toModel, true)
            invoice.paymentDay = TCCalendar.remapDay(invoice.paymentDay, fromModel, toModel, true)
            invoice.pursuitResolveDay = TCCalendar.remapDay(invoice.pursuitResolveDay, fromModel, toModel, true)
            invoice.chaseAgainDay = TCCalendar.remapDay(invoice.chaseAgainDay, fromModel, toModel, true)
            local job = jobs ~= nil and jobs:getJob(invoice.farmId, invoice.jobId) or nil
            if job ~= nil and job.invoiceDueDay ~= nil then
                job.invoiceDueDay = invoice.dueDay
            end
        end
    end
end

function TheContractorFinances:applyInvoiceIssued(invoice)
    self.invoicesById[invoice.id] = invoice

    if invoice.id >= self.nextInvoiceId then
        self.nextInvoiceId = invoice.id + 1
    end
end

-- Server-only: moves an invoice on, applies locally, then broadcasts.
function TheContractorFinances:setInvoiceStatus(invoice, status)
    local settledDay = nil
    if status == TheContractorFinances.STATUS.PAID or status == TheContractorFinances.STATUS.WRITTEN_OFF then
        settledDay = g_currentMission.environment.currentMonotonicDay
    end

    self:applyInvoiceStatus(invoice.id, status, settledDay, invoice.pursuitStartDay, invoice.pursuitFee,
        invoice.liquidated)

    if g_server ~= nil then
        g_server:broadcastEvent(TCInvoiceStatusChangedEvent.new(invoice.id, status, settledDay,
            invoice.pursuitStartDay, invoice.pursuitFee, invoice.liquidated))
    end
end

-- The actual status change, run on whichever machine (server, or a client
-- receiving TCInvoiceStatusChangedEvent) is applying it. Tells the farm's
-- player when one's paid. pursuitStartDay/pursuitFee (053) are nil for an
-- invoice that was never pursued. liquidated (204): paid as its payer's
-- farm was deleted.
function TheContractorFinances:applyInvoiceStatus(invoiceId, status, settledDay, pursuitStartDay, pursuitFee,
                                                  liquidated)
    local invoice = self.invoicesById[invoiceId]
    if invoice == nil then
        return
    end

    invoice.status = status
    invoice.settledDay = settledDay
    invoice.pursuitStartDay = pursuitStartDay
    invoice.pursuitFee = pursuitFee
    invoice.liquidated = liquidated == true or nil

    if status == TheContractorFinances.STATUS.PAID and g_client ~= nil and
        g_currentMission:getFarmId() == invoice.farmId then
        g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_OK,
            string.format(g_i18n:getText(invoice.liquidated and "tc_finances_liquidatedNotification" or
                "tc_finances_paidNotification"), self:getInvoiceTitle(invoice),
                g_i18n:formatMoney(invoice.amount, 0, true, true)))
    end
end

-- "Plowing on Field 12", from the invoice's job.
function TheContractorFinances:getInvoiceTitle(invoice)
    local job = g_currentMission.TheContractor.Jobs:getJob(invoice.farmId, invoice.jobId)
    if job == nil then
        return string.format(g_i18n:getText("tc_finances_unknownJob"), invoice.jobId)
    end
    -- 100: a workshop job's title already names the machine.
    if job:isWorkshop() then
        return job:getDisplayTitle()
    end
    return string.format(g_i18n:getText("tc_finances_invoiceTitle"), job:getDisplayTitle(), job:getLocationText())
end

function TheContractorFinances:payInvoice(invoice)
    local wasPursued = invoice.status == TheContractorFinances.STATUS.PURSUING

    -- 204: the farm it was for pays it, whatever its balance (liquidated:
    -- its farm's gone, money and all).
    if invoice.payerFarmId ~= nil and not invoice.liquidated then
        g_currentMission:addMoney(-invoice.amount, invoice.payerFarmId, MoneyType.TC_CONTRACT_WORK, true, true)
        TCLog.info("TheContractor: farm %d paid farm %d's invoice %d (%.0f)", invoice.payerFarmId, invoice.farmId,
            invoice.id, invoice.amount)
    end
    g_currentMission:addMoney(invoice.amount, invoice.farmId, MoneyType.TC_JOB_PAYOUT, true, true)
    self:addToYearStats(invoice.farmId, "received", invoice.amount)
    self:setInvoiceStatus(invoice, TheContractorFinances.STATUS.PAID)
    TCLog.info("TheContractor: farm %d invoice %d paid (%.0f)", invoice.farmId, invoice.id, invoice.amount)

    -- 053: whether the pursuit did it or they'd have paid anyway, it's over.
    if wasPursued then
        g_currentMission.TheContractor.Inbox:postMessage(invoice.farmId, TheContractorAssociation.MESSAGE_KIND,
            "tc_legal_recoveredTitle", "tc_legal_recoveredBody", self:getPursuitMessageArgs(invoice), nil,
            { invoiceId = invoice.id })
    end
end

-- Server (204), as a farm's deleted (TCOwnJobPosting.onFarmDeleted), before
-- it's forgotten: every unpaid invoice it owes is paid to its contractor
-- now, from nobody (the farm's money went with it), and marked liquidated.
-- Returns how many.
function TheContractorFinances:liquidate(payerFarmId)
    local invoices = self:getUnpaidInvoicesOwedBy(payerFarmId)
    for _, invoice in ipairs(invoices) do
        invoice.liquidated = true
        TCLog.info("TheContractor: farm %d was deleted owing farm %d invoice %d (%.0f), paid in liquidation",
            payerFarmId, invoice.farmId, invoice.id, invoice.amount)
        self:payInvoice(invoice)
    end
    return #invoices
end

-- Server-only. isAutomatic: written off by the daily tick rather than by
-- the player, which puts a notice on the Overview board.
function TheContractorFinances:writeOffInvoice(invoice, isAutomatic)
    self:addToYearStats(invoice.farmId, "writtenOff", invoice.amount)
    self:setInvoiceStatus(invoice, TheContractorFinances.STATUS.WRITTEN_OFF)

    if isAutomatic then
        g_currentMission.TheContractor.Notices:publish(invoice.farmId,
            string.format(g_i18n:getText("tc_finances_writtenOffNotice"), self:getInvoiceTitle(invoice),
                g_i18n:formatMoney(invoice.amount, 0, true, true)),
            TheContractorFinances.WRITE_OFF_NOTICE_MONTHS)
    end

    TCLog.info("TheContractor: farm %d invoice %d written off (%.0f, %s)", invoice.farmId, invoice.id,
        invoice.amount, isAutomatic and "automatic" or "by the player")
end

-- Server side of TCWriteOffInvoiceEvent: only the farm's own overdue
-- invoices can be written off.
function TheContractorFinances:requestWriteOff(farmId, invoiceId)
    if not g_currentMission:getIsServer() then
        return
    end

    local invoice = self.invoicesById[invoiceId]
    if invoice == nil or invoice.farmId ~= farmId or invoice.status ~= TheContractorFinances.STATUS.OVERDUE then
        return
    end

    self:writeOffInvoice(invoice, false)
end

-- Asking in person (270) ----------------------------------------------------

-- Any machine: the farm's overdue invoices for a customer's jobs, by id. Not
-- ones being pursued (the lawyers have those) or another player farm's (204).
function TheContractorFinances:getOverdueInvoicesOf(farmId, customerId)
    local jobs = g_currentMission.TheContractor.Jobs
    local invoices = {}
    for _, invoice in pairs(self.invoicesById) do
        if invoice.farmId == farmId and invoice.payerFarmId == nil and
            invoice.status == TheContractorFinances.STATUS.OVERDUE then
            local job = jobs:getJob(farmId, invoice.jobId)
            if job ~= nil and job.customerId ~= nil and job.customerId == customerId then
                table.insert(invoices, invoice)
            end
        end
    end
    table.sort(invoices, function(a, b)
        return a.id < b.id
    end)
    return invoices
end

-- The chance a customer agrees to pay, from their score with the farm (113),
-- their PAY_HABITS entry and whether a bad debt's among the invoices.
function TheContractorFinances.getChaseChance(score, habit, hasBadDebt)
    local band = TheContractorRelationships.getBand(score).key
    local chance = TheContractorFinances.CHASE_CHANCES[band] + (habit.chaseBonus or 0)
    if hasBadDebt then
        chance = chance * TheContractorFinances.CHASE_BAD_DEBT_MULTIPLIER
    end
    return math.max(0, math.min(1, chance))
end

-- Server, from a chat in the customer's yard (YardTalk): asks about every
-- overdue invoice of theirs not asked about this month, with one answer for
-- them all. Asking again about one costs their opinion. Returns a
-- CHASE_RESULT.
function TheContractorFinances:chaseInvoices(farmId, customerId)
    local RESULT = TheContractorFinances.CHASE_RESULT
    local overdue = self:getOverdueInvoicesOf(farmId, customerId)
    if #overdue == 0 then
        return RESULT.NOTHING_OWED
    end

    local today = g_currentMission.environment.currentMonotonicDay
    local invoices = {}
    local hasBadDebt, askedBefore = false, false
    for _, invoice in ipairs(overdue) do
        if invoice.chaseAgainDay == nil or today >= invoice.chaseAgainDay then
            table.insert(invoices, invoice)
            hasBadDebt = hasBadDebt or invoice.isBadDebt == true
            askedBefore = askedBefore or invoice.chaseAgainDay ~= nil
        end
    end
    if #invoices == 0 then
        return RESULT.ASKED
    end

    local tc = g_currentMission.TheContractor
    local chance = TheContractorFinances.getChaseChance(tc.Relationships:getScore(farmId, customerId),
        tc.Farmers:getPayHabit(customerId), hasBadDebt)
    local roll = math.random()
    local result = RESULT.FOBBED_OFF
    if roll < chance then
        result = math.random() < TheContractorFinances.CHASE_PAY_NOW_CHANCE and RESULT.PAID or RESULT.TOMORROW
    end
    TCLog.info("TheContractor: farm %d asked farmer %d about %d overdue invoice(s): roll %.2f against %.2f, %s", farmId,
        customerId, #invoices, roll, chance,
        result == RESULT.PAID and "paid now" or (result == RESULT.TOMORROW and "pays tomorrow" or "fobbed off"))

    local askAgainDay = TCCalendar.addMonths(today, TheContractorFinances.CHASE_COOLDOWN)
    for _, invoice in ipairs(invoices) do
        invoice.chaseAgainDay = askAgainDay
        if result ~= RESULT.FOBBED_OFF then
            -- Agreed to, so it's only late now, even if it's pursued meanwhile.
            invoice.isBadDebt = false
            invoice.isLate = true
            invoice.paymentDay = result == RESULT.PAID and today or today + 1
        end
        if result == RESULT.PAID then
            self:payInvoice(invoice)
        end
    end
    if askedBefore then
        tc.Relationships:onInvoiceChasedAgain(farmId, customerId)
    end
    return result
end

-- Pursuing overdue invoices (053, server-only) ------------------------------

-- Server side of TCPursueInvoiceEvent: the farm's own overdue invoice, and
-- the solicitor's fee has to be affordable (nothing to pay with legal cover).
function TheContractorFinances:requestPursuit(farmId, invoiceId)
    if not g_currentMission:getIsServer() then
        return
    end

    local tc = g_currentMission.TheContractor
    local invoice = self.invoicesById[invoiceId]
    if invoice == nil or invoice.farmId ~= farmId or invoice.status ~= TheContractorFinances.STATUS.OVERDUE or
        not tc.Company:hasCompany(farmId) then
        return
    end

    local fee = tc.Association:getPursuitFee(farmId, invoice)
    local farm = g_farmManager:getFarmById(farmId)
    if farm == nil or farm:getBalance() < fee then
        return
    end

    if fee > 0 then
        g_currentMission:addMoney(-fee, farmId, MoneyType.TC_LEGAL, true, true)
        self:addToYearStats(farmId, "legal", fee)
    end

    local today = g_currentMission.environment.currentMonotonicDay
    invoice.pursuitStartDay = today
    invoice.pursuitFee = fee
    invoice.pursuitResolveDay = math.random(TCCalendar.addMonths(today, TheContractorFinances.PURSUIT_MIN_PERIODS),
        TCCalendar.addMonths(today, TheContractorFinances.PURSUIT_MAX_PERIODS))
    self:setInvoiceStatus(invoice, TheContractorFinances.STATUS.PURSUING)
    -- 113: the customer won't thank you for the solicitor's letter.
    tc.Relationships:onInvoicePursued(farmId, tc.Jobs:getJob(farmId, invoice.jobId))

    TCLog.info("TheContractor: farm %d pursuing invoice %d (%s, fee %.0f), resolves day %d", farmId, invoice.id,
        fee == 0 and "legal cover" or "solicitor", fee, invoice.pursuitResolveDay)
end

-- Inbox args for a pursuit's outcome: job type, field, amount, fee.
function TheContractorFinances:getPursuitMessageArgs(invoice)
    local job = g_currentMission.TheContractor.Jobs:getJob(invoice.farmId, invoice.jobId)
    return {
        job ~= nil and ("$l10n_tc_jobType_" .. job:getTypeLabel()) or "$l10n_tc_legal_unknownJob",
        job ~= nil and job:getLocationText() or "?",
        "$money_" .. invoice.amount,
        "$money_" .. (invoice.pursuitFee or 0),
    }
end

-- Its resolve day has come: a late payer pays, a bad debt rolls - paid, or
-- written off with a message and a notice.
function TheContractorFinances:resolvePursuit(invoice)
    local isCovered = (invoice.pursuitFee or 0) == 0
    local chance = isCovered and TheContractorFinances.RECOVERY_CHANCE_COVERED or
        TheContractorFinances.RECOVERY_CHANCE_SOLICITOR
    local roll = math.random()

    TCLog.info("TheContractor: farm %d invoice %d pursuit resolved: %s", invoice.farmId, invoice.id,
        invoice.isBadDebt and string.format("bad debt, roll %.3f vs %.2f", roll, chance) or "late payer, pays")

    if not invoice.isBadDebt or roll < chance then
        self:payInvoice(invoice)
        return
    end

    self:writeOffInvoice(invoice, false)

    local tc = g_currentMission.TheContractor
    tc.Inbox:postMessage(invoice.farmId, TheContractorAssociation.MESSAGE_KIND, "tc_legal_failedTitle",
        isCovered and "tc_legal_failedBodyCovered" or "tc_legal_failedBodySolicitor",
        self:getPursuitMessageArgs(invoice), nil, { invoiceId = invoice.id })
    tc.Notices:publish(invoice.farmId, string.format(g_i18n:getText("tc_legal_failedNotice"),
        self:getInvoiceTitle(invoice), g_i18n:formatMoney(invoice.amount, 0, true, true)),
        TheContractorFinances.WRITE_OFF_NOTICE_MONTHS)
end

-- Daily tick (server-only) --------------------------------------------------

function TheContractorFinances:startDailyTick()
    if not g_currentMission:getIsServer() then
        return
    end

    g_messageCenter:subscribe(MessageType.DAY_CHANGED, self.onDayChanged, self)
end

function TheContractorFinances:stopDailyTick()
    g_messageCenter:unsubscribe(MessageType.DAY_CHANGED, self)
end

-- Pays whatever's due, then marks the unpaid ones overdue, then resolves
-- pursuits (053) and writes off the ones that have been overdue too long
-- (never one being pursued).
function TheContractorFinances:onDayChanged()
    local today = g_currentMission.environment.currentMonotonicDay

    local invoices = {}
    for _, invoice in pairs(self.invoicesById) do
        table.insert(invoices, invoice)
    end
    table.sort(invoices, function(a, b)
        return a.id < b.id
    end)

    for _, invoice in ipairs(invoices) do
        local isUnpaid = invoice.status == TheContractorFinances.STATUS.OUTSTANDING or
            invoice.status == TheContractorFinances.STATUS.OVERDUE or
            invoice.status == TheContractorFinances.STATUS.PURSUING

        if isUnpaid and invoice.paymentDay ~= nil and invoice.paymentDay <= today then
            self:payInvoice(invoice)
        elseif invoice.status == TheContractorFinances.STATUS.OUTSTANDING and invoice.dueDay < today then
            -- The day after it's due: the due day is still theirs to pay on.
            self:setInvoiceStatus(invoice, TheContractorFinances.STATUS.OVERDUE)
        elseif invoice.status == TheContractorFinances.STATUS.PURSUING and
            (invoice.pursuitResolveDay == nil or invoice.pursuitResolveDay <= today) then
            self:resolvePursuit(invoice)
        elseif invoice.status == TheContractorFinances.STATUS.OVERDUE and
            today >= TCCalendar.addMonths(invoice.dueDay, TheContractorFinances.WRITE_OFF_AFTER_PERIODS) then
            self:writeOffInvoice(invoice, true)
        end
    end
end

-- Year-to-date totals ------------------------------------------------------

-- Server-only: adds to one of this year's totals (starting the year afresh
-- if it's moved on) and sends the farm's totals to the clients.
function TheContractorFinances:addToYearStats(farmId, key, amount)
    if not g_currentMission:getIsServer() or amount == 0 then
        return
    end

    local stats = self:getYearStats(farmId)
    stats[key] = stats[key] + amount
    self:applyYearStats(farmId, stats)

    if g_server ~= nil then
        g_server:broadcastEvent(TCFinanceYearStatsEvent.new(farmId, stats))
    end
end

function TheContractorFinances:applyYearStats(farmId, stats)
    self.yearStatsByFarm[farmId] = stats
end

-- Staff's wage charges (036) - per-period salaries (with pension, 051) and
-- a new hire's first period.
function TheContractorFinances:recordWages(farmId, amount)
    self:addToYearStats(farmId, "wages", amount)
end

-- Overhead charges (051), and rent on leased land (259).
function TheContractorFinances:recordOverheads(farmId, amount)
    self:addToYearStats(farmId, "overheads", amount)
end

-- Compensation claims paid (052): the excess, or the lot if uninsured.
function TheContractorFinances:recordClaims(farmId, amount)
    self:addToYearStats(farmId, "claims", amount)
end

-- Certification courses and retakes (054).
function TheContractorFinances:recordTraining(farmId, amount)
    self:addToYearStats(farmId, "training", amount)
end

-- Health and safety inspection fines (055).
function TheContractorFinances:recordFines(farmId, amount)
    self:addToYearStats(farmId, "fines", amount)
end

-- Machinery insurance claims paid out to the farm (070).
function TheContractorFinances:recordInsurancePayout(farmId, amount)
    self:addToYearStats(farmId, "insurancePayouts", amount)
end

-- Refunds and rebates from good news stories (073).
function TheContractorFinances:recordGoodNews(farmId, amount)
    self:addToYearStats(farmId, "goodNews", amount)
end

-- Tipping fees for fly-tipped debris taken to a skip (075).
function TheContractorFinances:recordDisposal(farmId, amount)
    self:addToYearStats(farmId, "disposal", amount)
end

-- Wire serialization ---------------------------------------------------------
-- Public fields only - paymentDay/isBadDebt/isLate/pursuitResolveDay/
-- chaseAgainDay stay on the server. settledDay/pursuitStartDay -1 = not settled/not pursued.

function TheContractorFinances.writeInvoice(streamId, invoice)
    streamWriteInt32(streamId, invoice.id)
    streamWriteInt32(streamId, invoice.farmId)
    streamWriteInt32(streamId, invoice.jobId)
    streamWriteFloat32(streamId, invoice.amount)
    streamWriteInt32(streamId, invoice.issuedDay)
    streamWriteInt32(streamId, invoice.dueDay)
    streamWriteString(streamId, invoice.status)
    streamWriteInt32(streamId, invoice.settledDay or -1)
    streamWriteInt32(streamId, invoice.pursuitStartDay or -1)
    streamWriteFloat32(streamId, invoice.pursuitFee or 0)
    -- 204. 0 stands in for "no payer farm".
    streamWriteInt32(streamId, invoice.payerFarmId or 0)
    streamWriteBool(streamId, invoice.liquidated == true)
end

function TheContractorFinances.readInvoice(streamId)
    local invoice = {
        id = streamReadInt32(streamId),
        farmId = streamReadInt32(streamId),
        jobId = streamReadInt32(streamId),
        amount = streamReadFloat32(streamId),
        issuedDay = streamReadInt32(streamId),
        dueDay = streamReadInt32(streamId),
        status = streamReadString(streamId),
        settledDay = streamReadInt32(streamId),
        pursuitStartDay = streamReadInt32(streamId),
        pursuitFee = streamReadFloat32(streamId),
    }
    local payerFarmId = streamReadInt32(streamId)
    invoice.payerFarmId = payerFarmId ~= 0 and payerFarmId or nil
    invoice.liquidated = streamReadBool(streamId) or nil
    if invoice.settledDay < 0 then
        invoice.settledDay = nil
    end
    if invoice.pursuitStartDay < 0 then
        invoice.pursuitStartDay = nil
        invoice.pursuitFee = nil
    end
    return invoice
end

function TheContractorFinances.writeYearStats(streamId, stats)
    streamWriteInt32(streamId, stats.year)
    for _, key in ipairs(TheContractorFinances.YEAR_STAT_KEYS) do
        streamWriteFloat32(streamId, stats[key])
    end
end

function TheContractorFinances.readYearStats(streamId)
    local stats = { year = streamReadInt32(streamId) }
    for _, key in ipairs(TheContractorFinances.YEAR_STAT_KEYS) do
        stats[key] = streamReadFloat32(streamId)
    end
    return stats
end

-- Persistence ------------------------------------------------------------------

-- A farm deleted in multiplayer (TCFarmDeletion), on every machine. 204:
-- an invoice it was the payer of (already liquidated on the server) names
-- it no more, or the next farm made with its id would look to owe it.
function TheContractorFinances:forgetFarm(farmId)
    for id, invoice in pairs(self.invoicesById) do
        if invoice.farmId == farmId then
            self.invoicesById[id] = nil
        elseif invoice.payerFarmId == farmId then
            invoice.payerFarmId = nil
        end
    end
    self.yearStatsByFarm[farmId] = nil
end

function TheContractorFinances:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then return end

    self.invoicesById = {}
    self.yearStatsByFarm = {}

    local rootKey = string.format("%s.finances", TheContractor.SaveKey)
    self.nextInvoiceId = Utils.getNoNil(getXMLInt(xmlFile, rootKey .. "#nextInvoiceId"), 1)

    local index = 0
    while true do
        local key = string.format("%s.invoice(%d)", rootKey, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end

        self:applyInvoiceIssued({
            id = getXMLInt(xmlFile, key .. "#id"),
            farmId = getXMLInt(xmlFile, key .. "#farmId"),
            jobId = getXMLInt(xmlFile, key .. "#jobId"),
            amount = getXMLFloat(xmlFile, key .. "#amount"),
            issuedDay = getXMLInt(xmlFile, key .. "#issuedDay"),
            dueDay = getXMLInt(xmlFile, key .. "#dueDay"),
            status = Utils.getNoNil(getXMLString(xmlFile, key .. "#status"), TheContractorFinances.STATUS.OUTSTANDING),
            settledDay = getXMLInt(xmlFile, key .. "#settledDay"),
            paymentDay = getXMLInt(xmlFile, key .. "#paymentDay"),
            isBadDebt = Utils.getNoNil(getXMLBool(xmlFile, key .. "#isBadDebt"), false),
            isLate = Utils.getNoNil(getXMLBool(xmlFile, key .. "#isLate"), false),
            pursuitStartDay = getXMLInt(xmlFile, key .. "#pursuitStartDay"),
            pursuitFee = getXMLFloat(xmlFile, key .. "#pursuitFee"),
            pursuitResolveDay = getXMLInt(xmlFile, key .. "#pursuitResolveDay"),
            -- 270.
            chaseAgainDay = getXMLInt(xmlFile, key .. "#chaseAgainDay"),
            -- 204.
            payerFarmId = getXMLInt(xmlFile, key .. "#payerFarmId"),
            liquidated = getXMLBool(xmlFile, key .. "#liquidated") or nil,
        })

        index = index + 1
    end

    index = 0
    while true do
        local key = string.format("%s.yearStats(%d)", rootKey, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end

        local stats = { year = Utils.getNoNil(getXMLInt(xmlFile, key .. "#year"), 1) }
        for _, statKey in ipairs(TheContractorFinances.YEAR_STAT_KEYS) do
            stats[statKey] = Utils.getNoNil(getXMLFloat(xmlFile, key .. "#" .. statKey), 0)
        end
        self.yearStatsByFarm[getXMLInt(xmlFile, key .. "#farmId")] = stats

        index = index + 1
    end
end

-- Drops long-settled invoices here rather than at load, when the
-- environment's day is certainly the savegame's. Clients keep their copies
-- until they next join, which does no harm.
function TheContractorFinances:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then return end

    local environment = g_currentMission.environment
    local keepAfterDay = environment.currentMonotonicDay -
        TheContractorFinances.KEEP_SETTLED_PERIODS * environment.daysPerPeriod

    local rootKey = string.format("%s.finances", TheContractor.SaveKey)
    setXMLInt(xmlFile, rootKey .. "#nextInvoiceId", self.nextInvoiceId)

    local index = 0
    for _, invoice in pairs(self.invoicesById) do
        if invoice.settledDay == nil or invoice.settledDay >= keepAfterDay then
            local key = string.format("%s.invoice(%d)", rootKey, index)
            setXMLInt(xmlFile, key .. "#id", invoice.id)
            setXMLInt(xmlFile, key .. "#farmId", invoice.farmId)
            setXMLInt(xmlFile, key .. "#jobId", invoice.jobId)
            setXMLFloat(xmlFile, key .. "#amount", invoice.amount)
            setXMLInt(xmlFile, key .. "#issuedDay", invoice.issuedDay)
            setXMLInt(xmlFile, key .. "#dueDay", invoice.dueDay)
            setXMLString(xmlFile, key .. "#status", invoice.status)
            if invoice.settledDay ~= nil then
                setXMLInt(xmlFile, key .. "#settledDay", invoice.settledDay)
            end
            if invoice.paymentDay ~= nil then
                setXMLInt(xmlFile, key .. "#paymentDay", invoice.paymentDay)
            end
            setXMLBool(xmlFile, key .. "#isBadDebt", invoice.isBadDebt)
            setXMLBool(xmlFile, key .. "#isLate", invoice.isLate)
            if invoice.pursuitStartDay ~= nil then
                setXMLInt(xmlFile, key .. "#pursuitStartDay", invoice.pursuitStartDay)
                setXMLFloat(xmlFile, key .. "#pursuitFee", invoice.pursuitFee or 0)
            end
            if invoice.pursuitResolveDay ~= nil then
                setXMLInt(xmlFile, key .. "#pursuitResolveDay", invoice.pursuitResolveDay)
            end
            -- 270.
            if invoice.chaseAgainDay ~= nil then
                setXMLInt(xmlFile, key .. "#chaseAgainDay", invoice.chaseAgainDay)
            end
            -- 204.
            if invoice.payerFarmId ~= nil then
                setXMLInt(xmlFile, key .. "#payerFarmId", invoice.payerFarmId)
            end
            if invoice.liquidated then
                setXMLBool(xmlFile, key .. "#liquidated", true)
            end
            index = index + 1
        end
    end

    index = 0
    for farmId, stats in pairs(self.yearStatsByFarm) do
        local key = string.format("%s.yearStats(%d)", rootKey, index)
        setXMLInt(xmlFile, key .. "#farmId", farmId)
        setXMLInt(xmlFile, key .. "#year", stats.year)
        for _, statKey in ipairs(TheContractorFinances.YEAR_STAT_KEYS) do
            setXMLFloat(xmlFile, key .. "#" .. statKey, stats[statKey])
        end
        index = index + 1
    end
end

function TheContractorFinances:writeInitialClientState(streamId, connection)
    local invoices = {}
    for _, invoice in pairs(self.invoicesById) do
        table.insert(invoices, invoice)
    end

    streamWriteInt32(streamId, #invoices)
    for _, invoice in ipairs(invoices) do
        TheContractorFinances.writeInvoice(streamId, invoice)
    end

    local farmIds = {}
    for farmId in pairs(self.yearStatsByFarm) do
        table.insert(farmIds, farmId)
    end

    streamWriteInt32(streamId, #farmIds)
    for _, farmId in ipairs(farmIds) do
        streamWriteInt32(streamId, farmId)
        TheContractorFinances.writeYearStats(streamId, self.yearStatsByFarm[farmId])
    end
end

function TheContractorFinances:readInitialClientState(streamId, connection)
    local invoiceCount = streamReadInt32(streamId)
    for _ = 1, invoiceCount do
        self:applyInvoiceIssued(TheContractorFinances.readInvoice(streamId))
    end

    local farmCount = streamReadInt32(streamId)
    for _ = 1, farmCount do
        local farmId = streamReadInt32(streamId)
        self:applyYearStats(farmId, TheContractorFinances.readYearStats(streamId))
    end
end

-- Console commands (tcDebug - see TCConsole) -----------------------------------------

function TheContractorFinances.registerConsoleCommands()
    -- Server-only, since it shows what clients never get: when (or whether)
    -- each invoice will really be paid.
    TCConsole.register("debug", "invoices", {
        description = "Your invoices, with the hidden late/bad-debt rolls and pursuit details",
        run = function(farmId, args)
            local lines = { string.format("Farm %d invoices (today is day %d):", farmId,
                g_currentMission.environment.currentMonotonicDay) }
            for _, invoice in pairs(g_currentMission.TheContractor.Finances.invoicesById) do
                if invoice.farmId == farmId then
                    local outcome = "pays on time"
                    if invoice.isBadDebt then
                        outcome = "bad debt, never pays"
                    elseif invoice.isLate then
                        outcome = string.format("late, pays day %d", invoice.paymentDay)
                    end
                    if invoice.status == TheContractorFinances.STATUS.PURSUING then
                        outcome = string.format("%s; pursued since day %d (%s), resolves day %d", outcome,
                            invoice.pursuitStartDay or -1, (invoice.pursuitFee or 0) == 0 and "legal cover" or
                            string.format("solicitor, fee %.0f", invoice.pursuitFee), invoice.pursuitResolveDay or -1)
                    end
                    if invoice.chaseAgainDay ~= nil then
                        outcome = string.format("%s; asked about in person, can be again from day %d", outcome,
                            invoice.chaseAgainDay)
                    end
                    if invoice.payerFarmId ~= nil then
                        outcome = string.format("%s; farm %d pays it", outcome, invoice.payerFarmId)
                    end
                    if invoice.liquidated then
                        outcome = outcome .. "; liquidated"
                    end
                    table.insert(lines, string.format("#%d job %d: %.0f, issued day %d, due day %d, %s (%s)", invoice.id,
                        invoice.jobId, invoice.amount, invoice.issuedDay, invoice.dueDay, invoice.status, outcome))
                end
            end
            return table.concat(lines, "\n")
        end,
    })
    TCConsole.registerHint("invoiceId", "an unpaid invoice's id (tcDebug invoices)")
    TCConsole.register("debug", "invoiceOverdue", {
        args = "<invoiceId> [bad]",
        description = "Makes an unpaid invoice overdue now, to ask its farmer about it (270); bad makes it a bad debt",
        run = function(farmId, args)
            local finances = g_currentMission.TheContractor.Finances
            local STATUS = TheContractorFinances.STATUS
            local invoiceId = tonumber(args[1])
            if invoiceId == nil or (args[2] ~= nil and args[2] ~= "bad") then
                return false
            end
            local invoice = finances:getInvoice(invoiceId)
            if invoice == nil or invoice.farmId ~= farmId or invoice.payerFarmId ~= nil or
                (invoice.status ~= STATUS.OUTSTANDING and invoice.status ~= STATUS.OVERDUE) then
                return string.format("Your farm has no unpaid invoice %d a customer owes (tcDebug invoices).", invoiceId)
            end
            local today = g_currentMission.environment.currentMonotonicDay
            invoice.isBadDebt = args[2] == "bad"
            invoice.isLate = not invoice.isBadDebt
            invoice.paymentDay = invoice.isLate and
                TCCalendar.addMonths(today, TheContractorFinances.LATE_MAX_PERIODS) or nil
            invoice.chaseAgainDay = nil
            finances:setInvoiceStatus(invoice, STATUS.OVERDUE)
            return string.format("Invoice %d is overdue (%s).", invoiceId, invoice.isBadDebt and "a bad debt" or
                string.format("late, pays day %d", invoice.paymentDay))
        end,
    })
end
