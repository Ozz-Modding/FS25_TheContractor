-- Bale supply agreements (236, from 231): a farmer pleased with a delivery
-- of the farm's bales (124's call, or 233's advert reply) may ask for a
-- regular order of them, in the season they need them (the user's calls):
--   hay      once a year, in SCHEDULES' July and August (periods 5-6)
--   straw    once a year, August to October (periods 6-8)
--   silage   every three months, a month to deliver it in
-- Periods are the game's seasons, so a southern map's hay is in January and
-- February, its summer. Never a monthly order (the user's call).
--
-- The offer (server, onDeliveryEnded for a delivery that isn't itself an
-- agreement's): OFFER_CHANCE, from a farmer in the neutral band or above
-- (113, after the delivery's own change; the user's call), with no agreement or offer with the farm
-- already, for the delivery's fill type and bale size. An Inbox message from
-- them (fromFarmer) with Agree and Decline, for OFFER_DAYS; declining or
-- leaving it costs nothing. It names how many bales a delivery (BALE_COUNTS),
-- when, how many deliveries (DELIVERIES: years, or silage's quarters), and
-- the price a delivery. Agreeing opens TCBaleSupplyDialog (a client
-- action, onClientAction), where the player picks the bales a delivery
-- (getCountChoices: from the schedule's least up to OVER_ASK over the
-- farmer's ask, which is picked first; the user's call),
-- never the price; the server checks the count (requestAgree).
--
-- The price is fixed when it's agreed (the user's call): the rate per litre
-- is 124's on the day (the sell price x PRICE_FACTOR, under 231's shop cap),
-- kept for every delivery; each delivery is that rate on its litres plus
-- 124's call-out fee, both base amounts (EconomyScale's factor live, as any
-- job price).
--
-- An agreement: { id, farmId, farmerId, fillTypeName, baleSize, baleCount,
-- pricePerLiter, windowPeriods, cadencePeriods, nextPeriodIndex (the month
-- its next delivery's window opens), deliveriesLeft, deliveriesTotal,
-- misses, jobId (its delivery while one's open) }. Kept by period index,
-- which steps one a month whatever the days per month, so a calendar change
-- moves nothing (no remapDates); a delivery's deadline is its job's, which
-- Jobs remaps.
--
-- Deliveries (server, each day): once a window opens, the delivery is
-- 124's order (YardBales:createOrderJob, yard.supplyId the agreement's),
-- made already accepted, so the farmer's kit comes out and it's the farm's
-- to deliver by the window's last day (MIN_DUE_DAYS at least), with an
-- in-game notification on the farm's machines that it's due (the user's
-- call; Jobs:registerJob shows it rather than a new offer's ring). A farmer
-- whose telehandler's away (a repair job, another farm's order) has theirs
-- in the yard with no kit (yard.noKit: the player brings their own), and
-- one with no yard to use (none, no room, another of their jobs in it) at a
-- field's edge (234): nothing about the farmer holds it up (the user's
-- call). Only a farmer with no field it can go on either is tried again
-- the next day; a window that closes with no delivery made just passes, at
-- no cost.
--   delivered   the job's own reputation, relationship and goodwill, plus
--               KEPT_GOODWILL (225's earn: the good band only)
--   missed      the job's own miss (113's relationship knock); MISSES_TO_END
--               misses end the agreement, with a message from the farmer
--   all done    RENEWAL_CHANCE the farmer offers to carry on (a renewal: the
--               same bales, deliveries rolled again, today's rate, agreed as
--               any offer); otherwise a message to say thanks
-- A farmer who's fallen out with the farm (113's refusing band), or gone,
-- ends it too.
--
-- Cancelling (the Supplies tab's Bales view, TCBaleSupplyEvent): ends it
-- at CANCEL_LOSS to the relationship. A delivery already out stays the
-- farm's to deliver or miss; nothing more is counted against the agreement.
--
-- State is farm-scoped, server-authoritative: TCBaleSupplyStateEvent tells
-- every machine an agreement as it stands (or gone); saved, in the initial
-- client state, forgotten with a deleted farm, handed on when a farmer
-- retires (128, replacePerson), its delivery held in the save
-- (Jobs.getHeldJobIds).

TheContractorBaleSupply = {}
TheContractorBaleSupply_mt = Class(TheContractorBaleSupply)

TheContractorBaleSupply.MESSAGE_KIND = "baleSupply"
TheContractorBaleSupply.ACTION = { AGREE = "agree", DECLINE = "decline" }

-- By fill type: firstPeriod (a yearly window's first month, a seasonal
-- period), windowPeriods (months to deliver in), cadencePeriods (months
-- from one window to the next), DELIVERIES and BALE_COUNTS ranges.
TheContractorBaleSupply.SCHEDULES = {
    DRYGRASS_WINDROW = { firstPeriod = 5, windowPeriods = 2, cadencePeriods = 12, deliveries = { 2, 3 },
        baleCounts = { 12, 36 } },
    STRAW = { firstPeriod = 6, windowPeriods = 3, cadencePeriods = 12, deliveries = { 2, 3 },
        baleCounts = { 12, 40 } },
    SILAGE = { windowPeriods = 1, cadencePeriods = 3, deliveries = { 4, 8 }, baleCounts = { 6, 16 } },
}

-- The chance a delivery brings an offer, and how long it stands (days).
TheContractorBaleSupply.OFFER_CHANCE = 0.35
-- The chance an agreement kept to the end brings a renewal offer.
TheContractorBaleSupply.RENEWAL_CHANCE = 0.9
-- The dialog's bale counts go up in this step (the farmer's ask among them),
-- to this share over what the farmer asked (the user's call).
TheContractorBaleSupply.COUNT_STEP = 2
TheContractorBaleSupply.OVER_ASK = 0.2
TheContractorBaleSupply.OFFER_DAYS = 5
-- The relationship bands an offer comes from (not poor or fallen out).
TheContractorBaleSupply.OFFER_BANDS = { neutral = true, good = true, excellent = true }

TheContractorBaleSupply.MISSES_TO_END = 2
TheContractorBaleSupply.KEPT_GOODWILL = 3
TheContractorBaleSupply.CANCEL_LOSS = 20
TheContractorBaleSupply.CANCEL_REASON = "supplyCancelled"
-- A delivery made late in its window still gets this many days.
TheContractorBaleSupply.MIN_DUE_DAYS = 2

-- Why an agreement ended (the farmer's message, tc_baleSupply_<key>Title/Body).
TheContractorBaleSupply.END = {
    FINISHED = "finished",
    ENDED = "ended",
}

function TheContractorBaleSupply.new()
    local self = {}
    setmetatable(self, TheContractorBaleSupply_mt)

    -- id -> agreement.
    self.agreements = {}
    self.nextId = 1
    -- Server: tcDebug supplyOffer, the next offer roll always offers.
    self.forceOffer = false
    -- Server, for tests: the renewal roll's outcome (nil: rolled).
    self.forceRenewal = nil

    return self
end

-- Every machine, at load.
function TheContractorBaleSupply:register(inbox)
    inbox:registerMessageKind(TheContractorBaleSupply.MESSAGE_KIND, {
        category = "job",
        chipTone = "info",
        fromFarmer = true,
        onAction = function(farmId, message, actionKey)
            self:onOfferAnswered(farmId, message, actionKey)
        end,
        -- Agreeing picks the bales first (the dialog sends the answer).
        onClientAction = function(message, actionKey)
            if actionKey == TheContractorBaleSupply.ACTION.AGREE and message.payload ~= nil and
                    message.payload.offer and TCBaleSupplyDialog ~= nil then
                TCBaleSupplyDialog.show(message)
                return true
            end
            return false
        end,
        getArgs = function(message)
            return TheContractorBaleSupply.getMessageArgs(message)
        end,
    })
end

-- Reading (every machine) -------------------------------------------------------------

function TheContractorBaleSupply.getSchedule(fillTypeName)
    return TheContractorBaleSupply.SCHEDULES[fillTypeName or ""]
end

-- Whether a job is a supply agreement's delivery.
function TheContractorBaleSupply.isSupplyJob(job)
    return job ~= nil and job.yardDelivery ~= nil and job.yardDelivery.supplyId ~= nil
end

function TheContractorBaleSupply:getAgreement(id)
    return id ~= nil and self.agreements[id] or nil
end

-- The farm's agreements, by id: { agreement, ... }.
function TheContractorBaleSupply:getAgreements(farmId)
    local result = {}
    for _, agreement in pairs(self.agreements) do
        if agreement.farmId == farmId then
            table.insert(result, agreement)
        end
    end
    table.sort(result, function(a, b)
        return a.id < b.id
    end)
    return result
end

-- The farm's agreement with a farmer, or nil (one at a time each).
function TheContractorBaleSupply:getAgreementWith(farmId, farmerId)
    for _, agreement in pairs(self.agreements) do
        if agreement.farmId == farmId and agreement.farmerId == farmerId then
            return agreement
        end
    end
    return nil
end

-- The base price of one delivery: its litres at the agreed rate, plus 124's
-- call-out fee.
function TheContractorBaleSupply.getBaseDeliveryPrice(baleCount, baleSize, pricePerLiter)
    return TheContractorYardBales.getBasePrice((baleCount or 0) * (baleSize or 0), pricePerLiter or 0)
end

-- What a delivery pays today (EconomyScale's factor live).
function TheContractorBaleSupply.getDeliveryPrice(agreement)
    return TCEconomyScale.scale(TheContractorBaleSupply.getBaseDeliveryPrice(agreement.baleCount, agreement.baleSize,
        agreement.pricePerLiter))
end

-- The most bales a delivery can be agreed at: OVER_ASK over the farmer's
-- ask (never under it), or the schedule's most with no ask.
function TheContractorBaleSupply.getMaxCount(fillTypeName, asked)
    local schedule = TheContractorBaleSupply.getSchedule(fillTypeName)
    if schedule == nil then
        return nil
    end
    if asked == nil then
        return schedule.baleCounts[2]
    end
    return math.max(asked, math.floor(asked * (1 + TheContractorBaleSupply.OVER_ASK)))
end

-- The bale counts a delivery can be agreed at (the dialog's): from the
-- schedule's least to getMaxCount in COUNT_STEPs, with the farmer's ask
-- among them.
function TheContractorBaleSupply.getCountChoices(fillTypeName, asked)
    local schedule = TheContractorBaleSupply.getSchedule(fillTypeName)
    local choices = {}
    if schedule == nil then
        return choices
    end
    local low, high = math.min(schedule.baleCounts[1], asked or schedule.baleCounts[1]),
        TheContractorBaleSupply.getMaxCount(fillTypeName, asked)
    local seen = {}
    for count = low, high, TheContractorBaleSupply.COUNT_STEP do
        table.insert(choices, count)
        seen[count] = true
    end
    if not seen[high] then
        table.insert(choices, high)
        seen[high] = true
    end
    if asked ~= nil and asked >= low and asked <= high and not seen[asked] then
        table.insert(choices, asked)
    end
    table.sort(choices)
    return choices
end

-- Whether a bale count can be agreed for a fill type, against what the
-- farmer asked.
function TheContractorBaleSupply.isValidCount(fillTypeName, baleCount, asked)
    local schedule = TheContractorBaleSupply.getSchedule(fillTypeName)
    return schedule ~= nil and type(baleCount) == "number" and baleCount == math.floor(baleCount) and
        baleCount >= math.min(schedule.baleCounts[1], asked or schedule.baleCounts[1]) and
        baleCount <= TheContractorBaleSupply.getMaxCount(fillTypeName, asked)
end

local function getMonthName(period)
    return g_i18n:getText("ui_month" .. TCCalendar.getMonth((period - 1) % Environment.PERIODS_IN_YEAR + 1))
end

-- When the deliveries are: "July to August each year", or "every 3 months".
function TheContractorBaleSupply.getWhenText(windowPeriods, cadencePeriods, firstPeriod)
    if cadencePeriods == Environment.PERIODS_IN_YEAR and firstPeriod ~= nil then
        return string.format(g_i18n:getText("tc_baleSupply_whenYearly"), getMonthName(firstPeriod),
            getMonthName(firstPeriod + windowPeriods - 1))
    end
    return string.format(g_i18n:getText("tc_baleSupply_whenEvery"), cadencePeriods)
end

-- An agreement's window's first month (a seasonal period), from its next one.
function TheContractorBaleSupply.getFirstPeriod(agreement)
    return (agreement.nextPeriodIndex - 1) % Environment.PERIODS_IN_YEAR + 1
end

function TheContractorBaleSupply.getAgreementWhenText(agreement)
    return TheContractorBaleSupply.getWhenText(agreement.windowPeriods, agreement.cadencePeriods,
        TheContractorBaleSupply.getFirstPeriod(agreement))
end

-- How long it runs: "3 years", or "4 deliveries".
function TheContractorBaleSupply.getTermText(deliveries, cadencePeriods)
    if cadencePeriods == Environment.PERIODS_IN_YEAR then
        return string.format(g_i18n:getText("tc_baleSupply_termYears"), deliveries)
    end
    return string.format(g_i18n:getText("tc_baleSupply_termDeliveries"), deliveries)
end

-- The window a delivery's due in, as months: "July - August, Year 2".
function TheContractorBaleSupply.getNextWindowText(agreement)
    local first = agreement.nextPeriodIndex
    local last = first + agreement.windowPeriods - 1
    if last == first then
        return TCCalendar.formatPeriodIndex(first)
    end
    return string.format(g_i18n:getText("tc_baleSupply_window"), TCCalendar.formatMonth(first),
        TCCalendar.formatPeriodIndex(last))
end

-- The messages' args (client): an offer's the fill type, the bale count,
-- when, the term, the price a delivery, then the farmer's name as it is
-- now; an agreement's end's the fill type and the name.
function TheContractorBaleSupply.getMessageArgs(message)
    local payload = message.payload or {}
    local farmers = g_currentMission.TheContractor.Farmers
    local person = farmers ~= nil and farmers:getPerson(payload.farmerId) or nil
    local name = person ~= nil and person.name or g_i18n:getText("tc_inbox_customerUnknown")
    if not payload.offer then
        return { g_i18n:getText("tc_yardBales_fill_" .. tostring(payload.fillTypeName)), name }
    end
    local schedule = TheContractorBaleSupply.getSchedule(payload.fillTypeName)
    local cadence = payload.cadencePeriods or (schedule ~= nil and schedule.cadencePeriods) or 1
    local window = payload.windowPeriods or (schedule ~= nil and schedule.windowPeriods) or 1
    return {
        g_i18n:getText("tc_yardBales_fill_" .. tostring(payload.fillTypeName)),
        payload.baleCount or 0,
        TheContractorBaleSupply.getWhenText(window, cadence, schedule ~= nil and schedule.firstPeriod or nil),
        TheContractorBaleSupply.getTermText(payload.deliveries or 0, cadence),
        g_i18n:formatMoney(TCEconomyScale.scale(TheContractorBaleSupply.getBaseDeliveryPrice(payload.baleCount,
            payload.baleSize, payload.pricePerLiter)), 0, true, true),
        name,
    }
end

-- Every machine, from Jobs:registerJob as a delivery's made: the farm's
-- players are told it's due (where, and by when).
function TheContractorBaleSupply.showDueNotification(job)
    if g_currentMission:getFarmId() ~= job.farmId or g_currentMission.addIngameNotification == nil then
        return
    end
    local yard = job.yardDelivery
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_INFO,
        string.format(g_i18n:getText("tc_baleSupply_dueNotification"), yard.baleCount or 0,
            g_i18n:getText("tc_yardBales_fill_" .. tostring(yard.fillTypeName)), job:getLocationText(),
            TCCalendar.formatDay(job.deadlineDay)))
end

-- The offer (server) ----------------------------------------------------------------

-- The first window's month (a period index) for an agreement made today: a
-- yearly one's next firstPeriod after this month, any other's a cadence on.
function TheContractorBaleSupply.getFirstWindow(schedule, periodIndex)
    if schedule.firstPeriod ~= nil and schedule.cadencePeriods == Environment.PERIODS_IN_YEAR then
        local period = (periodIndex - 1) % Environment.PERIODS_IN_YEAR + 1
        return periodIndex + (schedule.firstPeriod - period - 1) % Environment.PERIODS_IN_YEAR + 1
    end
    return periodIndex + schedule.cadencePeriods
end

local function pickInRange(range, random)
    return range[1] + math.min(range[2] - range[1], math.floor(random() * (range[2] - range[1] + 1)))
end

-- What a farmer pleased with a delivery would ask for: { fillTypeName,
-- baleSize, baleCount, deliveries, pricePerLiter, windowPeriods,
-- cadencePeriods }, or nil when the fill type has no schedule.
function TheContractorBaleSupply.pickTerms(yard, random)
    local schedule = TheContractorBaleSupply.getSchedule(yard.fillTypeName)
    if schedule == nil or (yard.baleSize or 0) <= 0 then
        return nil
    end
    return {
        fillTypeName = yard.fillTypeName,
        baleSize = yard.baleSize,
        baleCount = pickInRange(schedule.baleCounts, random),
        deliveries = pickInRange(schedule.deliveries, random),
        pricePerLiter = TheContractorYardBales.getBasePricePerLiter(
            g_fillTypeManager:getFillTypeIndexByName(yard.fillTypeName)),
        windowPeriods = schedule.windowPeriods,
        cadencePeriods = schedule.cadencePeriods,
    }
end

-- Whether the farm has an offer standing from a farmer.
function TheContractorBaleSupply:hasOpenOffer(farmId, farmerId)
    local inbox = g_currentMission.TheContractor.Inbox
    for _, message in ipairs(inbox:getMessages(farmId)) do
        if message.kind == TheContractorBaleSupply.MESSAGE_KIND and message.payload.offer and
                message.payload.farmerId == farmerId then
            return true
        end
    end
    return false
end

-- Why a farmer won't offer the farm an agreement now (a word, for the log
-- and the console), or nil.
function TheContractorBaleSupply:getOfferProblem(farmId, farmer, fillTypeName)
    local tc = g_currentMission.TheContractor
    if farmer == nil or farmer.isOfficial then
        return "not a farmer"
    elseif TheContractorBaleSupply.getSchedule(fillTypeName) == nil then
        return "no schedule for " .. tostring(fillTypeName)
    elseif self:getAgreementWith(farmId, farmer.id) ~= nil then
        return "already has an agreement"
    elseif self:hasOpenOffer(farmId, farmer.id) then
        return "already has an offer standing"
    end
    local band = TheContractorRelationships.getBand(tc.Relationships:getScore(farmId, farmer.id))
    if not TheContractorBaleSupply.OFFER_BANDS[band.key] then
        return "relationship " .. band.key
    end
    return nil
end

-- Server: posts the farmer's offer (isRenewal: to carry an agreement on).
-- Returns the message's id.
function TheContractorBaleSupply:postOffer(farmId, farmer, terms, isRenewal)
    local inbox = g_currentMission.TheContractor.Inbox
    local payload = {
        offer = true,
        farmerId = farmer.id,
        fillTypeName = terms.fillTypeName,
        baleSize = terms.baleSize,
        baleCount = terms.baleCount,
        deliveries = terms.deliveries,
        pricePerLiter = terms.pricePerLiter,
        windowPeriods = terms.windowPeriods,
        cadencePeriods = terms.cadencePeriods,
        renewal = isRenewal == true or nil,
    }
    local key = isRenewal and "renew" or "offer"
    local messageId = inbox:postMessage(farmId, TheContractorBaleSupply.MESSAGE_KIND, "tc_baleSupply_" .. key .. "Title",
        "tc_baleSupply_" .. key .. "Body", {}, {
            { key = TheContractorBaleSupply.ACTION.AGREE, textKey = "tc_baleSupply_agreeButton" },
            { key = TheContractorBaleSupply.ACTION.DECLINE, textKey = "tc_inbox_declineButton" },
        }, payload, TheContractorBaleSupply.OFFER_DAYS)
    TCLog.info("TheContractor: farm %d: farmer #%d offers a supply agreement%s: %d %s bales of %.0f l, %d deliveries, %.4f a litre",
        farmId, farmer.id, isRenewal and " (renewal)" or "", terms.baleCount, terms.fillTypeName, terms.baleSize,
        terms.deliveries, terms.pricePerLiter)
    return messageId
end

-- Server: an offer's answer. Agreeing makes the agreement (unless one's
-- been made with the farmer since), at baleCount a delivery (the dialog's;
-- nil, the farmer's ask); declining costs nothing. Returns the agreement.
function TheContractorBaleSupply:onOfferAnswered(farmId, message, actionKey, baleCount)
    local payload = message.payload or {}
    if actionKey ~= TheContractorBaleSupply.ACTION.AGREE or not payload.offer then
        return nil
    end
    if self:getAgreementWith(farmId, payload.farmerId) ~= nil then
        return nil
    end
    local schedule = TheContractorBaleSupply.getSchedule(payload.fillTypeName)
    if schedule == nil then
        return nil
    end
    return self:addAgreement(farmId, payload.farmerId, {
        fillTypeName = payload.fillTypeName,
        baleSize = payload.baleSize,
        baleCount = baleCount or payload.baleCount,
        deliveries = payload.deliveries,
        pricePerLiter = payload.pricePerLiter,
        windowPeriods = payload.windowPeriods or schedule.windowPeriods,
        cadencePeriods = payload.cadencePeriods or schedule.cadencePeriods,
    })
end

-- Server (TCBaleSupplyEvent): the player agreed an offer in the dialog, at
-- baleCount a delivery. Checks it's the farm's offer and a count the
-- schedule allows, makes the agreement and takes the offer down. Returns
-- whether it did.
function TheContractorBaleSupply:requestAgree(farmId, messageId, baleCount)
    local inbox = g_currentMission.TheContractor.Inbox
    local message = inbox:getMessage(messageId)
    if not g_currentMission:getIsServer() or message == nil or message.farmId ~= farmId or
            message.kind ~= TheContractorBaleSupply.MESSAGE_KIND or message.payload == nil or
            not message.payload.offer or not TheContractorBaleSupply.isValidCount(message.payload.fillTypeName,
                baleCount, message.payload.baleCount) then
        return false
    end
    local agreement = self:onOfferAnswered(farmId, message, TheContractorBaleSupply.ACTION.AGREE, baleCount)
    inbox:removeMessage(messageId)
    return agreement ~= nil
end

-- Server: makes an agreement on terms, its first window from this month.
function TheContractorBaleSupply:addAgreement(farmId, farmerId, terms)
    local schedule = TheContractorBaleSupply.getSchedule(terms.fillTypeName)
    local agreement = {
        id = self.nextId,
        farmId = farmId,
        farmerId = farmerId,
        fillTypeName = terms.fillTypeName,
        baleSize = terms.baleSize,
        baleCount = terms.baleCount,
        pricePerLiter = terms.pricePerLiter,
        windowPeriods = terms.windowPeriods,
        cadencePeriods = terms.cadencePeriods,
        nextPeriodIndex = TheContractorBaleSupply.getFirstWindow(schedule, TCCalendar.getPeriodIndex()),
        deliveriesLeft = terms.deliveries,
        deliveriesTotal = terms.deliveries,
        misses = 0,
    }
    self.nextId = self.nextId + 1
    self:applyAgreement(agreement)
    self:broadcast(agreement)
    TCLog.info("TheContractor: farm %d supply agreement %d with farmer #%d: %d %s bales, %d deliveries, first in month %d",
        farmId, agreement.id, farmerId, agreement.baleCount, agreement.fillTypeName, agreement.deliveriesLeft,
        agreement.nextPeriodIndex)
    return agreement
end

-- Deliveries (server) --------------------------------------------------------------

-- Server, as a yard bale delivery ends (YardBales:finishDelivery once it's
-- completed, Jobs:missJob): an agreement's delivery is counted, and any
-- other delivered may bring an offer.
function TheContractorBaleSupply:onDeliveryEnded(job)
    if not g_currentMission:getIsServer() or job.yardDelivery == nil then
        return
    end
    local supplyId = job.yardDelivery.supplyId
    if supplyId ~= nil then
        local agreement = self:getAgreement(supplyId)
        if agreement ~= nil and agreement.jobId == job.id then
            self:settleDelivery(agreement, job)
        end
        return
    end
    if job.state ~= TheContractorJob.STATE.COMPLETED then
        return
    end
    local tc = g_currentMission.TheContractor
    local farmer = tc.Farmers:getPerson(job.yardDelivery.farmerId)
    local problem = self:getOfferProblem(job.farmId, farmer, job.yardDelivery.fillTypeName)
    local forced = self.forceOffer
    self.forceOffer = false
    if problem ~= nil or (not forced and math.random() >= TheContractorBaleSupply.OFFER_CHANCE) then
        TCLog.info("TheContractor: farm %d job %d: no supply agreement offer (%s)", job.farmId, job.id,
            problem or "the roll")
        return
    end
    local terms = TheContractorBaleSupply.pickTerms(job.yardDelivery, math.random)
    if terms ~= nil then
        self:postOffer(job.farmId, farmer, terms)
    end
end

-- Server: an agreement's delivery over, by how it ended (a completed job
-- kept, a missed one missed, anything else passed), and on to the next.
function TheContractorBaleSupply:settleDelivery(agreement, job)
    local S = TheContractorBaleSupply
    local tc = g_currentMission.TheContractor
    local state = job ~= nil and job.state or nil
    if state == TheContractorJob.STATE.COMPLETED then
        local farmer = tc.Farmers:getPerson(agreement.farmerId)
        if tc.Goodwill ~= nil and farmer ~= nil then
            tc.Goodwill:earn(agreement.farmId, farmer, S.KEPT_GOODWILL, "supplyKept")
        end
    elseif state == TheContractorJob.STATE.MISSED then
        agreement.misses = agreement.misses + 1
    end
    TCLog.info("TheContractor: farm %d supply agreement %d: delivery %s (%s)", agreement.farmId, agreement.id,
        tostring(agreement.jobId), tostring(state))
    self:advance(agreement)
end

-- Server: on to the next window. Ends the agreement on its misses, or once
-- every delivery's been.
function TheContractorBaleSupply:advance(agreement)
    local S = TheContractorBaleSupply
    agreement.jobId = nil
    agreement.deliveriesLeft = agreement.deliveriesLeft - 1
    agreement.nextPeriodIndex = agreement.nextPeriodIndex + agreement.cadencePeriods
    if agreement.misses >= S.MISSES_TO_END then
        self:endAgreement(agreement, S.END.ENDED)
    elseif agreement.deliveriesLeft <= 0 then
        -- Gone before the renewal's asked, which wants no agreement standing.
        self:endAgreement(agreement, nil)
        if not self:offerRenewal(agreement) then
            self:postEndMessage(agreement, S.END.FINISHED)
        end
    else
        self:broadcast(agreement)
    end
end

-- Server, an agreement kept to its end: RENEWAL_CHANCE the farmer offers
-- to carry on (the same bales a delivery, its deliveries rolled again, at
-- today's rate: it's a new deal), from neutral terms up as any offer.
-- Returns whether they did.
function TheContractorBaleSupply:offerRenewal(agreement)
    local S = TheContractorBaleSupply
    local farmer = g_currentMission.TheContractor.Farmers:getPerson(agreement.farmerId)
    local renews = self.forceRenewal
    if renews == nil then
        renews = math.random() < S.RENEWAL_CHANCE
    end
    local problem = self:getOfferProblem(agreement.farmId, farmer, agreement.fillTypeName)
    if not renews or problem ~= nil then
        TCLog.info("TheContractor: farm %d supply agreement %d: no renewal (%s)", agreement.farmId, agreement.id,
            problem or "the roll")
        return false
    end
    local terms = S.pickTerms({ fillTypeName = agreement.fillTypeName, baleSize = agreement.baleSize }, math.random)
    terms.baleCount = agreement.baleCount
    self:postOffer(agreement.farmId, farmer, terms, true)
    return true
end

-- Server: ends an agreement, with the farmer's message when there's a
-- reason (nil: quietly, the farmer gone, or kept to its end: advance
-- thanks or renews).
function TheContractorBaleSupply:endAgreement(agreement, reason)
    self:removeAgreement(agreement.id)
    self:broadcastRemoved(agreement)
    TCLog.info("TheContractor: farm %d supply agreement %d with farmer #%d ended (%s)", agreement.farmId,
        agreement.id, agreement.farmerId, tostring(reason))
    if reason ~= nil then
        self:postEndMessage(agreement, reason)
    end
end

-- Server: the farmer's message on an agreement's end (END).
function TheContractorBaleSupply:postEndMessage(agreement, reason)
    g_currentMission.TheContractor.Inbox:postMessage(agreement.farmId, TheContractorBaleSupply.MESSAGE_KIND,
        "tc_baleSupply_" .. reason .. "Title", "tc_baleSupply_" .. reason .. "Body", {}, nil,
        { farmerId = agreement.farmerId, fillTypeName = agreement.fillTypeName, baleCount = agreement.baleCount,
            baleSize = agreement.baleSize, pricePerLiter = agreement.pricePerLiter,
            deliveries = agreement.deliveriesTotal, windowPeriods = agreement.windowPeriods,
            cadencePeriods = agreement.cadencePeriods })
end

-- The last day of an agreement's next window, or MIN_DUE_DAYS from today if
-- that's later.
function TheContractorBaleSupply.getDeadlineDay(agreement)
    local lastPeriodIndex = agreement.nextPeriodIndex + agreement.windowPeriods - 1
    local windowEnd = TCCalendar.getMonotonicDay(lastPeriodIndex, math.huge)
    return math.max(windowEnd, g_currentMission.environment.currentMonotonicDay + TheContractorBaleSupply.MIN_DUE_DAYS)
end

-- Server: the agreement's delivery made today, already accepted (the
-- user's call: nothing about the farmer holds an agreed delivery up). In
-- their yard, with their telehandler and fork if they're free and without
-- them if not (a repair job, another farm's order: the player brings their
-- own kit); at the edge of one of their fields when there's no yard to use
-- (none, no room, or another of their jobs already in it). Only a farmer
-- with no field it can go on either waits for the next day. Returns the
-- job, or nil and why not (YardBales' ORDER_PROBLEM).
function TheContractorBaleSupply:makeDelivery(agreement)
    local tc = g_currentMission.TheContractor
    local P = TheContractorYardBales.ORDER_PROBLEM
    local farmer = tc.Farmers:getPerson(agreement.farmerId)
    if farmer == nil then
        return nil, P.NO_FARMER
    end
    local data = {
        fillTypeName = agreement.fillTypeName,
        baleSize = agreement.baleSize,
        baleCount = agreement.baleCount,
        pricePerLiter = agreement.pricePerLiter,
        supplyId = agreement.id,
        withoutKit = true,
    }
    local deadlineDay = TheContractorBaleSupply.getDeadlineDay(agreement)
    local _, openFarmers = TheContractorYardBales.getOpenJobs()
    local job, problem = nil, nil
    if TheContractorFieldBreakdowns.getUsableYard(farmer) == nil then
        problem = P.NO_YARD
    elseif openFarmers[farmer.id] then
        -- One job in a yard at a time: two drop areas could overlap.
        problem = P.BUSY
    else
        job, problem = tc.YardBales:createOrderJob(agreement.farmId, farmer, data, deadlineDay)
    end
    if job == nil then
        TCLog.info("TheContractor: farm %d supply agreement %d: not in farmer #%d's yard (%s), to a field instead",
            agreement.farmId, agreement.id, farmer.id, tostring(problem))
        data.fieldDrop = true
        job, problem = tc.YardBales:createOrderJob(agreement.farmId, farmer, data, deadlineDay)
    end
    if job == nil then
        TCLog.info("TheContractor: farm %d supply agreement %d: no delivery today (%s)", agreement.farmId,
            agreement.id, tostring(problem))
        return nil, problem
    end
    agreement.jobId = job.id
    tc.Jobs:transitionJobState(job.farmId, job.id, TheContractorJob.STATE.ACCEPTED)
    self:broadcast(agreement)
    return job
end

-- Server, each day: every agreement's delivery settled if it's ended
-- another way (taken back), made once its window's open, or passed once
-- the window's closed with none made. A farmer gone, or fallen out, ends it.
function TheContractorBaleSupply:onDayChanged()
    if not g_currentMission:getIsServer() then
        return
    end
    local tc = g_currentMission.TheContractor
    local periodIndex = TCCalendar.getPeriodIndex()
    local ids = {}
    for id in pairs(self.agreements) do
        table.insert(ids, id)
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local agreement = self.agreements[id]
        local farmer = tc.Farmers:getPerson(agreement.farmerId)
        if farmer == nil then
            self:endAgreement(agreement, nil)
        elseif tc.Relationships:refuses(agreement.farmId, agreement.farmerId) then
            self:endAgreement(agreement, TheContractorBaleSupply.END.ENDED)
        elseif agreement.jobId ~= nil then
            local job = tc.Jobs:getJob(agreement.farmId, agreement.jobId)
            if job == nil or job:isTerminal() then
                self:settleDelivery(agreement, job)
            end
        elseif periodIndex >= agreement.nextPeriodIndex + agreement.windowPeriods then
            TCLog.info("TheContractor: farm %d supply agreement %d: its window passed with no delivery",
                agreement.farmId, agreement.id)
            self:advance(agreement)
        elseif periodIndex >= agreement.nextPeriodIndex then
            self:makeDelivery(agreement)
        end
    end
end

function TheContractorBaleSupply:startDailyTick()
    if g_currentMission:getIsServer() then
        g_messageCenter:subscribe(MessageType.DAY_CHANGED, self.onDayChanged, self)
    end
end

function TheContractorBaleSupply:stopDailyTick()
    if g_messageCenter ~= nil then
        g_messageCenter:unsubscribeAll(self)
    end
end

-- Cancelling (server, TCBaleSupplyEvent) ----------------------------------------------

-- Server: the farm calls an agreement off, at CANCEL_LOSS to the
-- relationship. Returns whether it did.
function TheContractorBaleSupply:cancel(farmId, id)
    local agreement = self:getAgreement(id)
    if not g_currentMission:getIsServer() or agreement == nil or agreement.farmId ~= farmId then
        return false
    end
    g_currentMission.TheContractor.Relationships:adjust(farmId, agreement.farmerId,
        -TheContractorBaleSupply.CANCEL_LOSS, TheContractorBaleSupply.CANCEL_REASON)
    self:endAgreement(agreement, nil)
    return true
end

-- Every machine ---------------------------------------------------------------------

function TheContractorBaleSupply:applyAgreement(agreement)
    self.agreements[agreement.id] = agreement
    if agreement.id >= self.nextId then
        self.nextId = agreement.id + 1
    end
end

function TheContractorBaleSupply:removeAgreement(id)
    self.agreements[id] = nil
end

function TheContractorBaleSupply:broadcast(agreement)
    if g_server ~= nil then
        g_server:broadcastEvent(TCBaleSupplyStateEvent.new(agreement, false))
    end
end

function TheContractorBaleSupply:broadcastRemoved(agreement)
    if g_server ~= nil then
        g_server:broadcastEvent(TCBaleSupplyStateEvent.new(agreement, true))
    end
end

-- 128: a retired farmer's successor takes on their agreements.
function TheContractorBaleSupply:replacePerson(oldId, newId)
    for _, agreement in pairs(self.agreements) do
        if agreement.farmerId == oldId then
            agreement.farmerId = newId
        end
    end
end

-- A farm deleted in multiplayer (TCFarmDeletion), on every machine.
function TheContractorBaleSupply:forgetFarm(farmId)
    for id, agreement in pairs(self.agreements) do
        if agreement.farmId == farmId then
            self.agreements[id] = nil
        end
    end
end

-- Save and stream -------------------------------------------------------------------

local INT_FIELDS = { "id", "farmId", "farmerId", "baleCount", "windowPeriods", "cadencePeriods", "nextPeriodIndex",
    "deliveriesLeft", "deliveriesTotal", "misses" }
local FLOAT_FIELDS = { "baleSize", "pricePerLiter" }

function TheContractorBaleSupply.writeAgreement(streamId, agreement)
    streamWriteString(streamId, agreement.fillTypeName)
    for _, name in ipairs(INT_FIELDS) do
        streamWriteInt32(streamId, agreement[name] or 0)
    end
    for _, name in ipairs(FLOAT_FIELDS) do
        streamWriteFloat32(streamId, agreement[name] or 0)
    end
    streamWriteInt32(streamId, agreement.jobId or 0)
end

function TheContractorBaleSupply.readAgreement(streamId)
    local agreement = { fillTypeName = streamReadString(streamId) }
    for _, name in ipairs(INT_FIELDS) do
        agreement[name] = streamReadInt32(streamId)
    end
    for _, name in ipairs(FLOAT_FIELDS) do
        agreement[name] = streamReadFloat32(streamId)
    end
    local jobId = streamReadInt32(streamId)
    agreement.jobId = jobId ~= 0 and jobId or nil
    return agreement
end

function TheContractorBaleSupply:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    self.agreements = {}
    local base = TheContractor.SaveKey .. ".baleSupply"
    self.nextId = getXMLInt(xmlFile, base .. "#nextId") or 1
    local i = 0
    while true do
        local key = string.format("%s.agreement(%d)", base, i)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local agreement = { fillTypeName = getXMLString(xmlFile, key .. "#fillType") }
        for _, name in ipairs(INT_FIELDS) do
            agreement[name] = getXMLInt(xmlFile, key .. "#" .. name) or 0
        end
        for _, name in ipairs(FLOAT_FIELDS) do
            agreement[name] = getXMLFloat(xmlFile, key .. "#" .. name) or 0
        end
        agreement.jobId = getXMLInt(xmlFile, key .. "#jobId")
        if agreement.id > 0 and TheContractorBaleSupply.getSchedule(agreement.fillTypeName) ~= nil and
                agreement.cadencePeriods > 0 then
            self:applyAgreement(agreement)
        end
        i = i + 1
    end
end

function TheContractorBaleSupply:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local base = TheContractor.SaveKey .. ".baleSupply"
    setXMLInt(xmlFile, base .. "#nextId", self.nextId)
    local ids = {}
    for id in pairs(self.agreements) do
        table.insert(ids, id)
    end
    table.sort(ids)
    for index, id in ipairs(ids) do
        local agreement = self.agreements[id]
        local key = string.format("%s.agreement(%d)", base, index - 1)
        setXMLString(xmlFile, key .. "#fillType", agreement.fillTypeName)
        for _, name in ipairs(INT_FIELDS) do
            setXMLInt(xmlFile, key .. "#" .. name, agreement[name] or 0)
        end
        for _, name in ipairs(FLOAT_FIELDS) do
            setXMLFloat(xmlFile, key .. "#" .. name, agreement[name] or 0)
        end
        if agreement.jobId ~= nil then
            setXMLInt(xmlFile, key .. "#jobId", agreement.jobId)
        end
    end
end

function TheContractorBaleSupply:writeInitialClientState(streamId, connection)
    local ids = {}
    for id in pairs(self.agreements) do
        table.insert(ids, id)
    end
    table.sort(ids)
    streamWriteInt32(streamId, #ids)
    for _, id in ipairs(ids) do
        TheContractorBaleSupply.writeAgreement(streamId, self.agreements[id])
    end
end

function TheContractorBaleSupply:readInitialClientState(streamId, connection)
    self.agreements = {}
    for _ = 1, streamReadInt32(streamId) do
        self:applyAgreement(TheContractorBaleSupply.readAgreement(streamId))
    end
end

-- Console (tcDebug) -----------------------------------------------------------------

-- supplyNext's answer when no delivery's made (console only, English).
TheContractorBaleSupply.PROBLEM_TEXTS = {
    noFarmer = "the farmer's gone",
    noYard = "the farmer has no yard a player doesn't own",
    kitOut = "the farmer's telehandler and bale fork aren't free (out, or held by another job or offer: see tcFarmer fleet)",
    noRoom = "there's no room in the farmer's yard for the drop area",
    noField = "the farmer has no yard to use and no field the bales can go on (each is someone's, protected by a job or day out, or has a crop too tall)",
    busy = "the farmer has another job open with you",
}

function TheContractorBaleSupply.registerConsoleCommands()
    TCConsole.registerHint("agreement", "a supply agreement's id (tcDebug supplyList)")

    TCConsole.register("debug", "supplyList", {
        description = "List your farm's bale supply agreements",
        serverOnly = false,
        run = function(farmId)
            local supply = g_currentMission.TheContractor.BaleSupply
            local lines = {}
            for _, agreement in ipairs(supply:getAgreements(farmId)) do
                table.insert(lines, string.format(
                    "#%d farmer %d: %d %s bales of %.0f l, next window month %d (+%d), %d of %d left, %d missed, job %s",
                    agreement.id, agreement.farmerId, agreement.baleCount, agreement.fillTypeName, agreement.baleSize,
                    agreement.nextPeriodIndex, agreement.windowPeriods, agreement.deliveriesLeft,
                    agreement.deliveriesTotal, agreement.misses, tostring(agreement.jobId)))
            end
            if #lines == 0 then
                return "No supply agreements."
            end
            return table.concat(lines, "\n")
        end,
    })

    TCConsole.register("debug", "supplyOffer", {
        args = "<farmer> [straw|hay|silage]",
        description = "Have a farmer offer your farm a bale supply agreement now",
        run = function(farmId, args)
            if args[1] == nil then
                return false
            end
            local tc = g_currentMission.TheContractor
            local fillTypeName = "STRAW"
            local rest = {}
            for i, arg in ipairs(args) do
                local name = TheContractorYardBales.CONSOLE_FILL_TYPES[string.lower(arg)]
                if i > 1 and i == #args and name ~= nil then
                    fillTypeName = name
                else
                    table.insert(rest, arg)
                end
            end
            local wanted = string.lower(table.concat(rest, " "))
            local farmer = nil
            for _, person in ipairs(tc.Farmers:getFarmers()) do
                if tostring(person.id) == wanted or string.lower(person.name) == wanted then
                    farmer = person
                end
            end
            if farmer == nil then
                return "No farmer '" .. table.concat(rest, " ") .. "' (tcFarmer list)"
            end
            local supply = tc.BaleSupply
            if supply:getAgreementWith(farmId, farmer.id) ~= nil then
                return farmer.name .. " already has an agreement with you"
            end
            local terms = TheContractorBaleSupply.pickTerms({ fillTypeName = fillTypeName,
                baleSize = fillTypeName == "SILAGE" and 4000 or 2400 }, math.random)
            supply:postOffer(farmId, farmer, terms)
            return string.format("%s offers %d %s bales a delivery, %d deliveries: see the Inbox", farmer.name,
                terms.baleCount, fillTypeName, terms.deliveries)
        end,
    })

    TCConsole.register("debug", "supplyNext", {
        args = "<agreement>",
        description = "Open a bale supply agreement's next delivery window now",
        run = function(farmId, args)
            local supply = g_currentMission.TheContractor.BaleSupply
            local agreement = supply:getAgreement(tonumber(args[1] or ""))
            if agreement == nil or agreement.farmId ~= farmId then
                return args[1] ~= nil and ("No agreement #" .. args[1] .. " (tcDebug supplyList)") or false
            end
            if agreement.jobId ~= nil then
                return string.format("Agreement #%d's delivery is already out (job %d)", agreement.id, agreement.jobId)
            end
            agreement.nextPeriodIndex = TCCalendar.getPeriodIndex()
            local job, problem = supply:makeDelivery(agreement)
            if job == nil then
                supply:broadcast(agreement)
                return string.format("Agreement #%d's window is open, but no delivery today: %s. It's tried again each day of the window.",
                    agreement.id, TheContractorBaleSupply.PROBLEM_TEXTS[problem or ""] or tostring(problem))
            end
            return string.format("Agreement #%d's delivery is job %d", agreement.id, job.id)
        end,
    })
end
