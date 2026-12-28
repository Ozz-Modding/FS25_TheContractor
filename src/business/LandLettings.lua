-- Letting the farm's land to a farmer (261), the other way round from 259's
-- leases: the farm advertises a farmland it owns from its box on the map
-- (TCLeaseMapAction), farmers nearby reply in the Inbox, and the one it
-- accepts works the land as their own and pays rent for it each month.
--
-- While it's let the farmland is nobody's to vanilla and in the tenant's
-- farmlandIds, so offers, monthly field work and farmers at work (250) treat
-- it as any of theirs. The record here is all that says it's still the
-- farm's: TCLandLeaseHooks refuses it to buyers and keeps it in the farm's
-- equity, and anything that treats a farmer's land as theirs to part with
-- (128's sales, 260's offers) asks getLetting first. The tenant is whoever
-- holds it (getTenant), so a retirement or a new land split needs nothing.
--
-- A letting: { farmlandId, farmId, rent, percent, years, startPeriod,
-- endPeriod, paidUntil, nextRent, nextEnd, noticed, isHeld }
--   The dates, rent and renewal are as a lease's (LandLeases, whose
--   getRentInPeriod, getEndFee and getRenewPeriod read either), rent with no
--   discount by relationship: percent of the going rate, as advertised.
--   It's due back from endPeriod (ended early, that's moved up to now). If
--   something's going on there then it's held, still paying rent, and comes
--   back once that's over (looked at every hour).
--   years, noticed (the tenant's written that it's running out) and isHeld
--   (the farm's been told it's waiting) are the server's.
--
-- An advert: { farmlandId, farmId, years, percent, rent, hoursLeft, pending,
-- hasReplied, isClosing }
--   pending: { farmerId, hours } for each reply still to come, picked as the
--   advert's placed (rollReplies). A reply that's arrived is its Inbox
--   message and nothing else. After a month with none it's over; otherwise
--   the replies stand for another month (isClosing). Counted in hours, not
--   days, so a calendar change moves nothing. Clients hold the first five
--   fields only.
--
-- As for a lease, the record's on a machine before the land leaves the farm
-- there and gone before it comes back.
--
-- Tested in tests/test_landLettings.lua.

TheContractorLandLettings = {}
TheContractorLandLettings_mt = Class(TheContractorLandLettings)

-- The rents a farm can ask, as percentages of the going rate, and the chance
-- a farmer nearby is interested at each on neutral terms.
TheContractorLandLettings.PERCENTS = { 80, 100, 120 }
TheContractorLandLettings.INTEREST = { [80] = 0.85, [100] = 0.6, [120] = 0.3 }
-- Better terms add to it.
TheContractorLandLettings.BAND_INTEREST = { good = 0.15, excellent = 0.3 }
TheContractorLandLettings.MAX_REPLIES = 3
TheContractorLandLettings.HOURS_IN_DAY = 24

-- What ending one early costs with the tenant, besides the rent.
TheContractorLandLettings.END_RELATIONSHIP = 5
TheContractorLandLettings.END_REASON = "lettingEnded"
TheContractorLandLettings.NOTICE_MONTHS = 1

TheContractorLandLettings.MESSAGE_KIND = "landLetting"
-- Nobody's replied: from the paper, not a farmer.
TheContractorLandLettings.NO_REPLY_KIND = "landLettingNoReply"
TheContractorLandLettings.TOPIC = { REPLY = "reply", RENEWAL = "renewal" }
TheContractorLandLettings.MESSAGE_ACTION = { ACCEPT = "accept", DECLINE = "decline", RENEW = "renew",
    LET_GO = "letGo" }

TheContractorLandLettings.ACTION = { ADVERTISE = "advertise", WITHDRAW = "withdraw", ACCEPT = "accept",
    RENEW = "renew", END = "end" }
-- What's said once each is done.
TheContractorLandLettings.DONE_KEYS = { advertise = "tc_letting_done_advertise", withdraw = "tc_letting_done_withdraw",
    accept = "tc_letting_done_accept", renew = "tc_lease_done_renew", ["end"] = "tc_letting_done_end" }

-- Why not: each its text's key, some of them 259's.
TheContractorLandLettings.PROBLEM = {
    NO_PERMISSION = "tc_lease_problem_noPermission",
    NO_COMPANY = "tc_lease_problem_noCompany",
    OFF = "tc_lease_problem_off",
    IN_USE = "tc_lease_problem_inUse",
    BAD_TERM = "tc_lease_problem_badTerm",
    CANT_RENEW = "tc_lease_problem_cantRenew",
    NOT_OWNED = "tc_letting_problem_notOwned",
    LEASED = "tc_letting_problem_leased",
    NO_FIELD = "tc_letting_problem_noField",
    BUILDINGS = "tc_letting_problem_buildings",
    GONE = "tc_letting_problem_gone",
    NOT_LET = "tc_letting_problem_notLet",
}

table.insert(FinanceStats.statNames, "tcLettingIncome")
FinanceStats.statNameToIndex["tcLettingIncome"] = #FinanceStats.statNames

function TheContractorLandLettings.new()
    local self = {}
    setmetatable(self, TheContractorLandLettings_mt)

    -- farmlandId -> letting, and farmlandId -> advert.
    self.lettings = {}
    self.adverts = {}
    -- Server: whether the loaded ones have been checked against the land.
    self.isChecked = false

    MoneyType.TC_LETTING_INCOME = MoneyType.register("tcLettingIncome", "tc_moneyType_lettingIncome")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1

    return self
end

-- Every machine, at load.
function TheContractorLandLettings:registerMessageKinds(inbox)
    inbox:registerMessageKind(TheContractorLandLettings.MESSAGE_KIND, {
        fromFarmer = true,
        getArgs = function(message)
            return self:getMessageArgs(message)
        end,
        onClientAction = function(message, actionKey)
            return self:onMessageAction(message, actionKey)
        end,
        onAction = function(farmId, message, actionKey)
            if actionKey == TheContractorLandLettings.MESSAGE_ACTION.DECLINE then
                self:onReplyDeclined(message)
            end
        end,
    })
    inbox:registerMessageKind(TheContractorLandLettings.NO_REPLY_KIND, {})
end

-- A message's args (client), the rent as it is now.
function TheContractorLandLettings:getMessageArgs(message)
    local TOPIC = TheContractorLandLettings.TOPIC
    local payload = message.payload
    local rent = nil
    if payload.topic == TOPIC.REPLY and self.adverts[payload.farmlandId] ~= nil then
        rent = self.adverts[payload.farmlandId].rent
    elseif payload.topic == TOPIC.RENEWAL and payload.years ~= nil and self.lettings[payload.farmlandId] ~= nil then
        rent = TheContractorLandLettings.getRent(payload.farmlandId, self.lettings[payload.farmlandId].percent)
    end
    if rent == nil then
        return message.args
    end
    local args = {}
    for i, arg in ipairs(message.args) do
        args[i] = arg
    end
    -- Always the last.
    args[#args] = "$money_" .. TCEconomyScale.scale(rent)
    return args
end

-- Accept and Renew go as this player's own request (client), after a Yes; the
-- message goes once it's done.
function TheContractorLandLettings:onMessageAction(message, actionKey)
    local L = TheContractorLandLettings
    local farmlandId, farmerId = message.payload.farmlandId, message.payload.farmerId
    if actionKey == L.MESSAGE_ACTION.RENEW then
        self:askRenew(farmlandId)
        return true
    elseif actionKey ~= L.MESSAGE_ACTION.ACCEPT then
        return false
    end
    local advert = self.adverts[farmlandId]
    local farmer = g_currentMission.TheContractor.Farmers:getPerson(farmerId)
    local problem = self:getLetProblem(message.farmId, farmlandId)
    if advert == nil or farmer == nil then
        problem = L.PROBLEM.GONE
    end
    if problem ~= nil then
        L.showProblem(problem)
        return true
    end
    local text = string.format(g_i18n:getText("tc_letting_acceptConfirm"), farmer.name,
        g_i18n:getText("tc_lease_years_" .. advert.years),
        g_i18n:formatMoney(TCEconomyScale.scale(advert.rent), 0, true, true))
    if L.hasPrecisionFarming() then
        text = text .. "\n" .. g_i18n:getText("tc_letting_precisionFarming")
    end
    YesNoDialog.show(function(_, yes)
        if yes then
            L.request(L.ACTION.ACCEPT, farmlandId, { farmerId = farmerId })
        end
    end, self, text)
    return true
end

-- Asks the player, then the server, to renew (client). onSent (optional) runs
-- once the request's gone.
function TheContractorLandLettings:askRenew(farmlandId, onSent)
    local L = TheContractorLandLettings
    local letting = self.lettings[farmlandId]
    local problem = L.PROBLEM.NOT_LET
    if letting ~= nil then
        problem = self:getRenewProblem(letting)
    end
    if problem ~= nil then
        L.showProblem(problem)
        return
    end
    local rent = TCEconomyScale.scale(L.getRent(farmlandId, letting.percent))
    local lastPeriod = L.getRenewedEnd(letting) - 1
    YesNoDialog.show(function(_, yes)
        if yes then
            L.request(L.ACTION.RENEW, farmlandId)
            if onSent ~= nil then
                onSent()
            end
        end
    end, self, string.format(g_i18n:getText("tc_lease_renewConfirm"), TCCalendar.formatPeriodIndex(lastPeriod),
        g_i18n:formatMoney(rent, 0, true, true)))
end

-- Reading --------------------------------------------------------------------------

function TheContractorLandLettings:getLetting(farmlandId)
    return self.lettings[farmlandId]
end

function TheContractorLandLettings:getAdvert(farmlandId)
    return self.adverts[farmlandId]
end

local function getSorted(records, farmId)
    local list = {}
    for _, record in pairs(records) do
        if farmId == nil or record.farmId == farmId then
            table.insert(list, record)
        end
    end
    table.sort(list, function(a, b) return a.farmlandId < b.farmlandId end)
    return list
end

-- A farm's let land (every farm's with none given), by farmland.
function TheContractorLandLettings:getLettings(farmId)
    return getSorted(self.lettings, farmId)
end

function TheContractorLandLettings:getAdverts(farmId)
    return getSorted(self.adverts, farmId)
end

-- The farmer who has a let farmland, or nil.
function TheContractorLandLettings:getTenant(farmlandId)
    return self.lettings[farmlandId] ~= nil and
        g_currentMission.TheContractor.Farmers:getHolder(farmlandId) or nil
end

-- How many of a farmer's farmlands are their own, not let to them.
function TheContractorLandLettings:getOwnLandCount(farmer)
    local count = 0
    for _, farmlandId in ipairs(farmer.farmlandIds) do
        if self.lettings[farmlandId] == nil then
            count = count + 1
        end
    end
    return count
end

-- A month's rent at a percentage of the going rate, unscaled.
function TheContractorLandLettings.getRent(farmlandId, percent)
    return TheContractorLandLeases.getGoingRent(farmlandId) * percent / 100
end

-- Whether its time is up: it comes back as soon as it's free.
function TheContractorLandLettings.isDue(letting)
    return TCCalendar.getPeriodIndex() >= letting.endPeriod and letting.nextEnd == nil
end

-- The last month it's let for, as far as anyone knows: this one while it's
-- held past its end.
function TheContractorLandLettings.getLastPeriod(letting)
    return math.max(letting.endPeriod - 1, TCCalendar.getPeriodIndex())
end

function TheContractorLandLettings.getRenewedEnd(letting)
    return letting.endPeriod + (letting.years or 1) * TheContractorLandLeases.MONTHS_IN_YEAR
end

-- What ending it now costs, as charged.
function TheContractorLandLettings.getEndFee(letting)
    return TheContractorLandLettings.isDue(letting) and 0 or TheContractorLandLeases.getEndFee(letting)
end

-- A farm's rent coming in in a month (049's forecast).
function TheContractorLandLettings:getForecastForPeriod(farmId, periodIndex)
    local total = 0
    for _, letting in pairs(self.lettings) do
        if letting.farmId == farmId then
            total = total + TheContractorLandLeases.getRentInPeriod(letting, periodIndex)
        end
    end
    return total
end

-- The price of a farm's let land, which vanilla no longer counts as its own.
function TheContractorLandLettings:getLetValue(farmId)
    local value = 0
    for farmlandId, letting in pairs(self.lettings) do
        if letting.farmId == farmId and g_farmlandManager:getFarmlandOwner(farmlandId) ~= farmId then
            value = value + TheContractorLandLeases.getPrice(farmlandId)
        end
    end
    return value
end

function TheContractorLandLettings.hasPrecisionFarming()
    return TCPrecisionFarming ~= nil and TCPrecisionFarming.getStatisticClass() ~= nil
end

local function isInList(list, value)
    for _, entry in ipairs(list) do
        if entry == value then
            return true
        end
    end
    return false
end

-- Whether it's allowed --------------------------------------------------------------

-- Why a farm can't let a farmland now (PROBLEM), or nil. Any machine, for the
-- map's button; the server decides, as it's advertised and again as a reply's
-- accepted.
function TheContractorLandLettings:getLetProblem(farmId, farmlandId)
    local tc = g_currentMission.TheContractor
    local PROBLEM = TheContractorLandLettings.PROBLEM
    if not tc.Company:hasCompany(farmId) then
        return PROBLEM.NO_COMPANY
    elseif not TheContractorLandLeases.isOn() then
        return PROBLEM.OFF
    elseif tc.LandLeases:getLease(farmlandId) ~= nil then
        return PROBLEM.LEASED
    elseif self.lettings[farmlandId] ~= nil or g_farmlandManager:getFarmlandOwner(farmlandId) ~= farmId then
        return PROBLEM.NOT_OWNED
    elseif #TheContractorLandLeases.getFields(farmlandId) == 0 then
        return PROBLEM.NO_FIELD
    elseif g_currentMission.placeableSystem:getArePlaceablesOnFarmland(farmId, farmlandId, true) then
        return PROBLEM.BUILDINGS
    elseif TheContractorLandLeases.isLandInUse(farmlandId) then
        return PROBLEM.IN_USE
    end
    return nil
end

function TheContractorLandLettings:getRenewProblem(letting)
    local PROBLEM = TheContractorLandLettings.PROBLEM
    if not TheContractorLandLeases.isOn() then
        return PROBLEM.OFF
    end
    local period = TCCalendar.getPeriodIndex()
    local tenant = self:getTenant(letting.farmlandId)
    if letting.nextEnd ~= nil or period < TheContractorLandLeases.getRenewPeriod(letting) or
            period >= letting.endPeriod or tenant == nil or
            not TheContractorLandLeases.isWilling(letting.farmId, tenant.id) then
        return PROBLEM.CANT_RENEW
    end
    return nil
end

-- Changes (server) ------------------------------------------------------------------

local function broadcast(event)
    if g_server ~= nil then
        g_server:broadcastEvent(event)
    end
end

local function getInbox()
    return g_currentMission.TheContractor.Inbox
end

function TheContractorLandLettings:commit(letting)
    self:applyLetting(letting)
    broadcast(TCLandLettingEvent.newLetting(letting))
end

-- Money in, or with a negative amount out.
local function pay(farmId, amount)
    if amount ~= 0 and g_farmManager:getFarmById(farmId) ~= nil then
        g_currentMission:addMoney(amount, farmId, MoneyType.TC_LETTING_INCOME, true, true)
    end
end

-- A player's request, their permission already checked. Returns the PROBLEM,
-- or nil once it's done.
function TheContractorLandLettings:handleRequest(farmId, action, farmlandId, options)
    local ACTION, PROBLEM = TheContractorLandLettings.ACTION, TheContractorLandLettings.PROBLEM
    if action == ACTION.ADVERTISE then
        return self:advertise(farmId, farmlandId, options.years, options.percent)
    elseif action == ACTION.WITHDRAW or action == ACTION.ACCEPT then
        local advert = self.adverts[farmlandId]
        if advert == nil or advert.farmId ~= farmId then
            return PROBLEM.GONE
        elseif action == ACTION.ACCEPT then
            return self:accept(advert, options.farmerId)
        end
        self:dropAdvert(advert)
        return nil
    end
    local letting = self.lettings[farmlandId]
    if letting == nil or letting.farmId ~= farmId then
        return PROBLEM.NOT_LET
    elseif action == ACTION.RENEW then
        return self:renew(letting)
    elseif action == ACTION.END then
        self:endEarly(letting)
        return nil
    end
    return PROBLEM.NOT_LET
end

-- Adverts ----------------------------------------------------------------------------

local function getHoursInMonth()
    return g_currentMission.environment.daysPerPeriod * TheContractorLandLettings.HOURS_IN_DAY
end

function TheContractorLandLettings:advertise(farmId, farmlandId, years, percent)
    local L = TheContractorLandLettings
    if not TheContractorLandLeases.isValidTerm(years) or not isInList(L.PERCENTS, percent) then
        return L.PROBLEM.BAD_TERM
    end
    local problem = self:getLetProblem(farmId, farmlandId)
    if problem ~= nil then
        return problem
    end
    -- A second advert for the same land takes the first's place.
    if self.adverts[farmlandId] ~= nil then
        self:dropAdvert(self.adverts[farmlandId])
    end
    local advert = {
        farmlandId = farmlandId,
        farmId = farmId,
        years = years,
        percent = percent,
        rent = L.getRent(farmlandId, percent),
        hoursLeft = getHoursInMonth(),
    }
    self:rollReplies(advert)
    self:applyAdvert(advert)
    broadcast(TCLandLettingEvent.newAdvert(advert))
    TCLog.info("TheContractor: farm %d is letting farmland %d for %d year(s) at %d%% (%.2f a month), %d reply(ies) " ..
        "to come", farmId, farmlandId, years, percent, advert.rent, #advert.pending)
    return nil
end

-- The farmers near a farmland who'd deal with the farm, the one with the
-- fewest acres for their target first (chooseHolder's order).
function TheContractorLandLettings:getCandidates(farmId, farmlandId)
    local willing = {}
    for _, farmer in ipairs(g_currentMission.TheContractor.Farmers:getFarmers()) do
        if TheContractorLandLeases.isWilling(farmId, farmer.id) then
            table.insert(willing, farmer)
        end
    end
    local land = TheContractorFarmers.getLand()
    if land[farmlandId] == nil then
        return {}
    end
    return TheContractorFarmers.getNearestFarmers(willing, land[farmlandId], land, TheContractorFarmers.getFreeYards())
end

function TheContractorLandLettings.getInterest(farmId, farmerId, percent)
    local L = TheContractorLandLettings
    local band = TheContractorRelationships.getBand(
        g_currentMission.TheContractor.Relationships:getScore(farmId, farmerId))
    return L.INTEREST[percent] + (L.BAND_INTEREST[band.key] or 0)
end

-- Who'll reply to an advert, and in how many hours.
function TheContractorLandLettings:rollReplies(advert)
    local L = TheContractorLandLettings
    advert.pending = {}
    for _, farmer in ipairs(self:getCandidates(advert.farmId, advert.farmlandId)) do
        if #advert.pending >= L.MAX_REPLIES then
            return
        end
        if math.random() < L.getInterest(advert.farmId, farmer.id, advert.percent) then
            table.insert(advert.pending, { farmerId = farmer.id,
                hours = math.random(1, math.max(1, advert.hoursLeft - 1)) })
        end
    end
end

-- The replies waiting for the farm's answer.
function TheContractorLandLettings:getReplies(advert)
    local replies = {}
    for _, message in ipairs(getInbox():getMessages(advert.farmId)) do
        if message.kind == TheContractorLandLettings.MESSAGE_KIND and
                message.payload.topic == TheContractorLandLettings.TOPIC.REPLY and
                message.payload.farmlandId == advert.farmlandId then
            table.insert(replies, message)
        end
    end
    return replies
end

function TheContractorLandLettings:postReply(advert, farmerId)
    local L = TheContractorLandLettings
    advert.hasReplied = true
    getInbox():postMessage(advert.farmId, L.MESSAGE_KIND, "tc_letting_replyTitle", "tc_letting_replyBody", {
        (TheContractorLandLeases.getFieldsText(advert.farmlandId)),
        "$l10n_tc_lease_years_" .. advert.years,
        "$money_" .. TCEconomyScale.scale(advert.rent),
    }, {
        { key = L.MESSAGE_ACTION.ACCEPT, textKey = "tc_landOffer_acceptButton" },
        { key = L.MESSAGE_ACTION.DECLINE, textKey = "tc_inbox_declineButton" },
    }, { farmerId = farmerId, farmlandId = advert.farmlandId, topic = L.TOPIC.REPLY })
end

-- Turned down (the message is still there): with nobody left to hear from,
-- the advert's over.
function TheContractorLandLettings:onReplyDeclined(message)
    local advert = self.adverts[message.payload.farmlandId]
    if advert ~= nil and #advert.pending == 0 and #self:getReplies(advert) <= 1 then
        self:dropAdvert(advert)
    end
end

-- An hour of an advert: the replies due, and the end of its month.
function TheContractorLandLettings:updateAdvert(advert)
    local farmers = g_currentMission.TheContractor.Farmers
    local waiting = {}
    for _, reply in ipairs(advert.pending) do
        reply.hours = reply.hours - 1
        if reply.hours > 0 then
            table.insert(waiting, reply)
        elseif farmers:getPerson(reply.farmerId) ~= nil and
                TheContractorLandLeases.isWilling(advert.farmId, reply.farmerId) then
            self:postReply(advert, reply.farmerId)
        end
    end
    advert.pending = waiting

    advert.hoursLeft = advert.hoursLeft - 1
    if advert.hoursLeft > 0 then
        return
    end
    if not advert.hasReplied then
        getInbox():postMessage(advert.farmId, TheContractorLandLettings.NO_REPLY_KIND, "tc_letting_noReplyTitle",
            "tc_letting_noReplyBody", { (TheContractorLandLeases.getFieldsText(advert.farmlandId)) })
        self:dropAdvert(advert)
    elseif not advert.isClosing and #self:getReplies(advert) > 0 then
        advert.isClosing = true
        advert.hoursLeft = getHoursInMonth()
    else
        self:dropAdvert(advert)
    end
end

function TheContractorLandLettings:dropAdvert(advert)
    TCLog.info("TheContractor: farm %d's advert to let farmland %d is over", advert.farmId, advert.farmlandId)
    for _, message in ipairs(self:getReplies(advert)) do
        getInbox():removeMessage(message.id)
    end
    self:applyAdvertRemoved(advert.farmlandId)
    broadcast(TCLandLettingEvent.newAdvertRemoved(advert.farmlandId))
end

-- Lettings -----------------------------------------------------------------------------

-- A reply accepted: the farmer has the land from today, the first month paid.
function TheContractorLandLettings:accept(advert, farmerId)
    local hasReplied = false
    for _, message in ipairs(self:getReplies(advert)) do
        hasReplied = hasReplied or message.payload.farmerId == farmerId
    end
    local farmers = g_currentMission.TheContractor.Farmers
    if not hasReplied or farmers:getPerson(farmerId) == nil or
            not TheContractorLandLeases.isWilling(advert.farmId, farmerId) then
        return TheContractorLandLettings.PROBLEM.GONE
    end
    local problem = self:getLetProblem(advert.farmId, advert.farmlandId)
    if problem ~= nil then
        return problem
    end
    local period = TCCalendar.getPeriodIndex()
    local letting = {
        farmlandId = advert.farmlandId,
        farmId = advert.farmId,
        rent = advert.rent,
        percent = advert.percent,
        years = advert.years,
        startPeriod = period,
        endPeriod = period + advert.years * TheContractorLandLeases.MONTHS_IN_YEAR,
        paidUntil = period + 1,
    }
    self:dropAdvert(advert)
    -- Theirs before it's nobody's, or it would go to a neighbour.
    farmers:takeOnFarmland(farmerId, letting.farmlandId)
    self:commit(letting)
    pay(letting.farmId, TCEconomyScale.scale(letting.rent))
    -- 121: more land can bring machines.
    TheContractorFarmerFleet.ensureAll()
    TCLog.info("TheContractor: farm %d let farmland %d to farmer #%d for %d year(s), %.2f a month", letting.farmId,
        letting.farmlandId, farmerId, letting.years, letting.rent)
    return nil
end

function TheContractorLandLettings:renew(letting)
    local problem = self:getRenewProblem(letting)
    if problem ~= nil then
        return problem
    end
    letting.nextRent = TheContractorLandLettings.getRent(letting.farmlandId, letting.percent)
    letting.nextEnd = TheContractorLandLettings.getRenewedEnd(letting)
    self:commit(letting)
    self:removeMessages(letting)
    TCLog.info("TheContractor: farm %d renewed farmland %d's letting, %.2f a month", letting.farmId,
        letting.farmlandId, letting.nextRent)
    return nil
end

-- The tenant's paid off, and it's due back now.
function TheContractorLandLettings:endEarly(letting)
    if TheContractorLandLettings.isDue(letting) then
        return
    end
    pay(letting.farmId, -TheContractorLandLettings.getEndFee(letting))
    local tenant = self:getTenant(letting.farmlandId)
    if tenant ~= nil then
        g_currentMission.TheContractor.Relationships:adjust(letting.farmId, tenant.id,
            -TheContractorLandLettings.END_RELATIONSHIP, TheContractorLandLettings.END_REASON)
    end
    letting.endPeriod = TCCalendar.getPeriodIndex()
    letting.nextEnd, letting.nextRent = nil, nil
    self:removeMessages(letting)
    self:commit(letting)
    self:process(letting)
end

-- Its tenant's messages.
function TheContractorLandLettings:removeMessages(letting)
    local ids = {}
    for _, message in ipairs(getInbox():getMessages(letting.farmId)) do
        if message.kind == TheContractorLandLettings.MESSAGE_KIND and
                message.payload.farmlandId == letting.farmlandId then
            table.insert(ids, message.id)
        end
    end
    for _, id in ipairs(ids) do
        getInbox():removeMessage(id)
    end
end

-- It's running out: the tenant asks to stay on for as long again, or says
-- they won't.
function TheContractorLandLettings:postEndingMessage(letting)
    local L = TheContractorLandLettings
    local tenant = self:getTenant(letting.farmlandId)
    if tenant == nil then
        return
    end
    local lastPeriod = letting.endPeriod - 1
    local args = {
        (TheContractorLandLeases.getFieldsText(letting.farmlandId)),
        "$l10n_" .. TCCalendar.getMonthTextKey(lastPeriod),
        TCCalendar.getDisplayYearOfPeriodIndex(lastPeriod),
    }
    local bodyKey, actions, years = "tc_letting_leavingBody", nil, nil
    if self:getRenewProblem(letting) == nil then
        bodyKey, years = "tc_letting_renewBody", letting.years
        table.insert(args, "$l10n_tc_lease_years_" .. years)
        table.insert(args, "$money_" .. TCEconomyScale.scale(L.getRent(letting.farmlandId, letting.percent)))
        actions = { { key = L.MESSAGE_ACTION.RENEW, textKey = "tc_lease_renewButton" },
            { key = L.MESSAGE_ACTION.LET_GO, textKey = "tc_lease_letGoButton" } }
    end
    local days = TCCalendar.getMonotonicDay(letting.endPeriod, 1) - g_currentMission.environment.currentMonotonicDay
    getInbox():postMessage(letting.farmId, L.MESSAGE_KIND, "tc_letting_endingTitle", bodyKey, args, actions,
        { farmerId = tenant.id, farmlandId = letting.farmlandId, years = years, topic = L.TOPIC.RENEWAL }, days)
end

local function publishNotice(letting, key)
    g_currentMission.TheContractor.Notices:publish(letting.farmId, string.format(g_i18n:getText(key),
        (TheContractorLandLeases.getFieldsText(letting.farmlandId))), TheContractorLandLettings.NOTICE_MONTHS)
end

-- One letting brought up to this month: the rent for every month due, a
-- renewal's term begun, the tenant's message, or the end.
function TheContractorLandLettings:process(letting)
    local period = TCCalendar.getPeriodIndex()
    local hasChanged = false
    local function payMonth()
        pay(letting.farmId, TCEconomyScale.scale(letting.rent))
        letting.paidUntil = letting.paidUntil + 1
        hasChanged = true
    end

    while letting.paidUntil <= period do
        if letting.paidUntil >= letting.endPeriod then
            if letting.nextEnd == nil then
                break
            end
            letting.startPeriod, letting.endPeriod, letting.rent = letting.endPeriod, letting.nextEnd, letting.nextRent
            letting.nextEnd, letting.nextRent, letting.noticed = nil, nil, nil
        end
        payMonth()
    end

    if TheContractorLandLettings.isDue(letting) then
        if not TheContractorLandLeases.isLandInUse(letting.farmlandId) then
            publishNotice(letting, "tc_letting_returnedNotice")
            self:drop(letting, true)
            return
        end
        while letting.paidUntil <= period do
            payMonth()
        end
        if not letting.isHeld then
            letting.isHeld = true
            publishNotice(letting, "tc_letting_heldNotice")
        end
    elseif not letting.noticed and letting.nextEnd == nil and
            period >= TheContractorLandLeases.getRenewPeriod(letting) then
        letting.noticed = true
        self:postEndingMessage(letting)
    end
    if hasChanged then
        self:commit(letting)
    end
end

-- Drops a letting on every machine, the land coming back to its farm with it
-- (comesBack) or staying with whoever has it.
function TheContractorLandLettings:drop(letting, comesBack)
    TCLog.info("TheContractor: farm %d's letting of farmland %d is over%s", letting.farmId, letting.farmlandId,
        comesBack and ", the land comes back" or "")
    self:removeMessages(letting)
    self:applyLettingRemoved(letting.farmlandId, comesBack)
    broadcast(TCLandLettingEvent.newLettingRemoved(letting.farmlandId, comesBack))
end

function TheContractorLandLettings:onPeriodChanged()
    for _, letting in ipairs(self:getLettings()) do
        self:process(letting)
    end
end

function TheContractorLandLettings:onHourChanged()
    for _, letting in ipairs(self:getLettings()) do
        if TheContractorLandLettings.isDue(letting) then
            self:process(letting)
        end
    end
    for _, advert in ipairs(self:getAdverts()) do
        self:updateAdvert(advert)
    end
end

-- Land that changed hands some other way (sold while it's advertised, a
-- console command, vanilla freeing a deleted farm's). Our own changes never
-- get here with a record that doesn't match.
function TheContractorLandLettings:onFarmlandOwnerChanged(farmlandId, farmId, loadFromSavegame)
    if loadFromSavegame then
        return
    end
    local letting, advert = self.lettings[farmlandId], self.adverts[farmlandId]
    if letting ~= nil and farmId ~= FarmlandManager.NO_OWNER_FARM_ID then
        self:drop(letting, false)
    end
    if advert ~= nil and advert.farmId ~= farmId then
        self:dropAdvert(advert)
    end
end

function TheContractorLandLettings:startListening()
    if g_currentMission:getIsServer() then
        g_messageCenter:subscribe(MessageType.HOUR_CHANGED, self.onHourChanged, self)
        g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, self.onPeriodChanged, self)
        g_messageCenter:subscribe(MessageType.FARMLAND_OWNER_CHANGED, self.onFarmlandOwnerChanged, self)
    end
end

function TheContractorLandLettings:stopListening()
    g_messageCenter:unsubscribe(MessageType.HOUR_CHANGED, self)
    g_messageCenter:unsubscribe(MessageType.PERIOD_CHANGED, self)
    g_messageCenter:unsubscribe(MessageType.FARMLAND_OWNER_CHANGED, self)
end

-- Server, once the farmers have been made again (Farmers:regenerate): the
-- split has given let land to one of them, who's its tenant now. Replies were
-- from people who've gone, so adverts get new ones.
function TheContractorLandLettings:onNewSplit()
    local farmers = g_currentMission.TheContractor.Farmers
    local isAnyoneMissing = false
    for farmlandId in pairs(self.lettings) do
        isAnyoneMissing = isAnyoneMissing or farmers:getHolder(farmlandId) == nil
    end
    if isAnyoneMissing then
        farmers:reconcileLand()
    end
    for _, letting in ipairs(self:getLettings()) do
        self:removeMessages(letting)
        if letting.noticed and letting.nextEnd == nil and not TheContractorLandLettings.isDue(letting) then
            self:postEndingMessage(letting)
        end
    end
    for _, advert in ipairs(self:getAdverts()) do
        for _, message in ipairs(self:getReplies(advert)) do
            getInbox():removeMessage(message.id)
        end
        advert.hasReplied, advert.isClosing = nil, nil
        self:rollReplies(advert)
    end
end

-- Server, once a load's land and farmers are in place
-- (TheContractor:resolveSavedVehicles): records the land no longer bears out
-- go. Then the loans, worked out before these loaded.
function TheContractorLandLettings:checkLoaded()
    if self.isChecked or not g_currentMission:getIsServer() then
        return
    end
    self.isChecked = true
    for _, letting in ipairs(self:getLettings()) do
        if g_farmlandManager:getFarmlandOwner(letting.farmlandId) ~= FarmlandManager.NO_OWNER_FARM_ID then
            TCLog.info("TheContractor: farmland %d has an owner, dropping farm %d's letting", letting.farmlandId,
                letting.farmId)
            self.lettings[letting.farmlandId] = nil
        end
    end
    for _, advert in ipairs(self:getAdverts()) do
        if g_farmlandManager:getFarmlandOwner(advert.farmlandId) ~= advert.farmId then
            self.adverts[advert.farmlandId] = nil
        end
    end
    self:updateMaxLoans()
end

-- Every machine ----------------------------------------------------------------------

-- Vanilla only works a farm's biggest loan out as its property changes.
function TheContractorLandLettings:updateMaxLoans()
    for _, letting in pairs(self.lettings) do
        local farm = g_farmManager:getFarmById(letting.farmId)
        if farm ~= nil then
            farm:updateMaxLoan()
        end
    end
end

local function refreshMap()
    if TCLeaseMapAction ~= nil then
        TCLeaseMapAction.refresh()
    end
end

-- A letting, new or changed: the record, then the land.
function TheContractorLandLettings:applyLetting(letting)
    self.lettings[letting.farmlandId] = letting
    TheContractorLandLeases.setOwner(letting.farmlandId, FarmlandManager.NO_OWNER_FARM_ID)
    refreshMap()
end

function TheContractorLandLettings:applyLettingRemoved(farmlandId, comesBack)
    local letting = self.lettings[farmlandId]
    self.lettings[farmlandId] = nil
    if comesBack and letting ~= nil then
        TheContractorLandLeases.setOwner(farmlandId, letting.farmId)
    end
    refreshMap()
end

function TheContractorLandLettings:applyAdvert(advert)
    self.adverts[advert.farmlandId] = advert
    refreshMap()
end

function TheContractorLandLettings:applyAdvertRemoved(farmlandId)
    self.adverts[farmlandId] = nil
    refreshMap()
end

-- A farmer retired (Farmers:replacePersonReferences): their reply comes from
-- whoever took over. Clients have none waiting.
function TheContractorLandLettings:replacePerson(oldId, newId)
    for _, advert in pairs(self.adverts) do
        for _, reply in ipairs(advert.pending or {}) do
            if reply.farmerId == oldId then
                reply.farmerId = newId
            end
        end
    end
end

-- A farm deleted in multiplayer (TCFarmDeletion): its let land stays with the
-- tenants, as their own.
function TheContractorLandLettings:forgetFarm(farmId)
    for _, letting in ipairs(self:getLettings(farmId)) do
        self.lettings[letting.farmlandId] = nil
    end
    for _, advert in ipairs(self:getAdverts(farmId)) do
        self.adverts[advert.farmlandId] = nil
    end
end

-- The player's side -------------------------------------------------------------------

function TheContractorLandLettings.showProblem(problem)
    InfoDialog.show(g_i18n:getText(problem))
end

-- Asks the server; the answer comes back to onAnswer. options: years and
-- percent (ADVERTISE), farmerId (ACCEPT).
function TheContractorLandLettings.request(action, farmlandId, options)
    if not TheContractorLandLeases.canLocalPlayerManage() then
        TheContractorLandLettings.showProblem(TheContractorLandLettings.PROBLEM.NO_PERMISSION)
        return
    end
    g_client:getServerConnection():sendEvent(TCLandLettingEvent.newRequest(action, farmlandId, options))
end

function TheContractorLandLettings:onAnswer(action, problem)
    if problem ~= nil then
        TheContractorLandLettings.showProblem(problem)
        return
    end
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_OK,
        g_i18n:getText(TheContractorLandLettings.DONE_KEYS[action]))
end

-- What a farm's let or advertised land offers, from the map or the Finances
-- tab: the letting's dialog, or taking the advert down. onSent (optional) runs
-- once a request's gone.
function TheContractorLandLettings:manage(farmlandId, onSent)
    local L = TheContractorLandLettings
    local advert = self.adverts[farmlandId]
    if self.lettings[farmlandId] ~= nil then
        TCManageLettingDialog.show(farmlandId, onSent)
    elseif advert ~= nil then
        YesNoDialog.show(function(_, yes)
            if yes then
                L.request(L.ACTION.WITHDRAW, farmlandId)
                if onSent ~= nil then
                    onSent()
                end
            end
        end, self, string.format(g_i18n:getText("tc_letting_withdrawConfirm"),
            g_i18n:formatMoney(TCEconomyScale.scale(advert.rent), 0, true, true)))
    end
end

-- Wire and save -------------------------------------------------------------------------

function TheContractorLandLettings.writeLetting(streamId, letting)
    streamWriteInt32(streamId, letting.farmlandId)
    streamWriteInt32(streamId, letting.farmId)
    streamWriteFloat32(streamId, letting.rent)
    streamWriteUInt8(streamId, letting.percent)
    streamWriteUInt8(streamId, letting.years)
    streamWriteInt32(streamId, letting.startPeriod)
    streamWriteInt32(streamId, letting.endPeriod)
    streamWriteInt32(streamId, letting.paidUntil)
    if streamWriteBool(streamId, letting.nextEnd ~= nil) then
        streamWriteInt32(streamId, letting.nextEnd)
        streamWriteFloat32(streamId, letting.nextRent)
    end
end

function TheContractorLandLettings.readLetting(streamId)
    local letting = {
        farmlandId = streamReadInt32(streamId),
        farmId = streamReadInt32(streamId),
        rent = streamReadFloat32(streamId),
        percent = streamReadUInt8(streamId),
        years = streamReadUInt8(streamId),
        startPeriod = streamReadInt32(streamId),
        endPeriod = streamReadInt32(streamId),
        paidUntil = streamReadInt32(streamId),
    }
    if streamReadBool(streamId) then
        letting.nextEnd = streamReadInt32(streamId)
        letting.nextRent = streamReadFloat32(streamId)
    end
    return letting
end

-- Never who's going to reply.
function TheContractorLandLettings.writeAdvert(streamId, advert)
    streamWriteInt32(streamId, advert.farmlandId)
    streamWriteInt32(streamId, advert.farmId)
    streamWriteUInt8(streamId, advert.years)
    streamWriteUInt8(streamId, advert.percent)
    streamWriteFloat32(streamId, advert.rent)
end

function TheContractorLandLettings.readAdvert(streamId)
    return {
        farmlandId = streamReadInt32(streamId),
        farmId = streamReadInt32(streamId),
        years = streamReadUInt8(streamId),
        percent = streamReadUInt8(streamId),
        rent = streamReadFloat32(streamId),
    }
end

local function getKey(name, index)
    return string.format("%s.landLettings.%s(%d)", TheContractor.SaveKey, name, index)
end

function TheContractorLandLettings:loadFromXMLFile(xmlFile)
    local index = 0
    while hasXMLProperty(xmlFile, getKey("letting", index)) do
        local key = getKey("letting", index)
        local farmlandId, farmId = getXMLInt(xmlFile, key .. "#farmlandId"), getXMLInt(xmlFile, key .. "#farmId")
        local endPeriod = getXMLInt(xmlFile, key .. "#endPeriod")
        if farmlandId ~= nil and farmId ~= nil and endPeriod ~= nil then
            self.lettings[farmlandId] = {
                farmlandId = farmlandId,
                farmId = farmId,
                rent = getXMLFloat(xmlFile, key .. "#rent") or 0,
                percent = getXMLInt(xmlFile, key .. "#percent") or 100,
                years = getXMLInt(xmlFile, key .. "#years") or 1,
                startPeriod = getXMLInt(xmlFile, key .. "#startPeriod") or endPeriod,
                endPeriod = endPeriod,
                paidUntil = getXMLInt(xmlFile, key .. "#paidUntil") or endPeriod,
                nextEnd = getXMLInt(xmlFile, key .. "#nextEnd"),
                nextRent = getXMLFloat(xmlFile, key .. "#nextRent"),
                noticed = getXMLBool(xmlFile, key .. "#noticed"),
                isHeld = getXMLBool(xmlFile, key .. "#isHeld"),
            }
        end
        index = index + 1
    end

    index = 0
    while hasXMLProperty(xmlFile, getKey("advert", index)) do
        local key = getKey("advert", index)
        local farmlandId, farmId = getXMLInt(xmlFile, key .. "#farmlandId"), getXMLInt(xmlFile, key .. "#farmId")
        if farmlandId ~= nil and farmId ~= nil then
            local advert = {
                farmlandId = farmlandId,
                farmId = farmId,
                years = getXMLInt(xmlFile, key .. "#years") or 1,
                percent = getXMLInt(xmlFile, key .. "#percent") or 100,
                rent = getXMLFloat(xmlFile, key .. "#rent") or 0,
                hoursLeft = getXMLInt(xmlFile, key .. "#hoursLeft") or 1,
                hasReplied = getXMLBool(xmlFile, key .. "#hasReplied"),
                isClosing = getXMLBool(xmlFile, key .. "#isClosing"),
                pending = {},
            }
            local replyIndex = 0
            while hasXMLProperty(xmlFile, string.format("%s.reply(%d)", key, replyIndex)) do
                local replyKey = string.format("%s.reply(%d)", key, replyIndex)
                table.insert(advert.pending, { farmerId = getXMLInt(xmlFile, replyKey .. "#farmerId") or 0,
                    hours = getXMLInt(xmlFile, replyKey .. "#hours") or 1 })
                replyIndex = replyIndex + 1
            end
            self.adverts[farmlandId] = advert
        end
        index = index + 1
    end
end

function TheContractorLandLettings:saveToXmlFile(xmlFile)
    for index, letting in ipairs(self:getLettings()) do
        local key = getKey("letting", index - 1)
        setXMLInt(xmlFile, key .. "#farmlandId", letting.farmlandId)
        setXMLInt(xmlFile, key .. "#farmId", letting.farmId)
        setXMLFloat(xmlFile, key .. "#rent", letting.rent)
        setXMLInt(xmlFile, key .. "#percent", letting.percent)
        setXMLInt(xmlFile, key .. "#years", letting.years)
        setXMLInt(xmlFile, key .. "#startPeriod", letting.startPeriod)
        setXMLInt(xmlFile, key .. "#endPeriod", letting.endPeriod)
        setXMLInt(xmlFile, key .. "#paidUntil", letting.paidUntil)
        if letting.nextEnd ~= nil then
            setXMLInt(xmlFile, key .. "#nextEnd", letting.nextEnd)
            setXMLFloat(xmlFile, key .. "#nextRent", letting.nextRent)
        end
        setXMLBool(xmlFile, key .. "#noticed", letting.noticed == true)
        setXMLBool(xmlFile, key .. "#isHeld", letting.isHeld == true)
    end
    for index, advert in ipairs(self:getAdverts()) do
        local key = getKey("advert", index - 1)
        setXMLInt(xmlFile, key .. "#farmlandId", advert.farmlandId)
        setXMLInt(xmlFile, key .. "#farmId", advert.farmId)
        setXMLInt(xmlFile, key .. "#years", advert.years)
        setXMLInt(xmlFile, key .. "#percent", advert.percent)
        setXMLFloat(xmlFile, key .. "#rent", advert.rent)
        setXMLInt(xmlFile, key .. "#hoursLeft", advert.hoursLeft)
        setXMLBool(xmlFile, key .. "#hasReplied", advert.hasReplied == true)
        setXMLBool(xmlFile, key .. "#isClosing", advert.isClosing == true)
        for i, reply in ipairs(advert.pending) do
            local replyKey = string.format("%s.reply(%d)", key, i - 1)
            setXMLInt(xmlFile, replyKey .. "#farmerId", reply.farmerId)
            setXMLInt(xmlFile, replyKey .. "#hours", reply.hours)
        end
    end
end

function TheContractorLandLettings:writeInitialClientState(streamId, connection)
    local lettings, adverts = self:getLettings(), self:getAdverts()
    streamWriteInt32(streamId, #lettings)
    for _, letting in ipairs(lettings) do
        TheContractorLandLettings.writeLetting(streamId, letting)
    end
    streamWriteInt32(streamId, #adverts)
    for _, advert in ipairs(adverts) do
        TheContractorLandLettings.writeAdvert(streamId, advert)
    end
end

-- Only the records: vanilla sends who owns what itself.
function TheContractorLandLettings:readInitialClientState(streamId, connection)
    self.lettings, self.adverts = {}, {}
    for _ = 1, streamReadInt32(streamId) do
        local letting = TheContractorLandLettings.readLetting(streamId)
        self.lettings[letting.farmlandId] = letting
    end
    for _ = 1, streamReadInt32(streamId) do
        local advert = TheContractorLandLettings.readAdvert(streamId)
        self.adverts[advert.farmlandId] = advert
    end
    self:updateMaxLoans()
end

-- Console commands (see TCConsole) --------------------------------------------------------

-- A farm's let land and adverts, for tcFinance leases.
function TheContractorLandLettings:describe(farmId)
    local lettings, adverts = self:getLettings(farmId), self:getAdverts(farmId)
    local lines = { string.format("Farm %d lets out %d farmland(s) and is advertising %d", farmId, #lettings,
        #adverts) }
    for _, letting in ipairs(lettings) do
        local tenant = self:getTenant(letting.farmlandId)
        table.insert(lines, string.format("  farmland %d (field %s) to %s: %d a month, last month %s%s%s",
            letting.farmlandId, (TheContractorLandLeases.getFieldsText(letting.farmlandId)),
            tenant ~= nil and tenant.name or "?", TCEconomyScale.scale(letting.rent),
            TCCalendar.formatPeriodIndex(TheContractorLandLettings.getLastPeriod(letting)), letting.nextEnd ~= nil and
            string.format(", renewed until %s at %d", TCCalendar.formatPeriodIndex(letting.nextEnd - 1),
            TCEconomyScale.scale(letting.nextRent)) or "",
            TheContractorLandLettings.isDue(letting) and ", due back once it's free" or ""))
    end
    for _, advert in ipairs(adverts) do
        table.insert(lines, string.format("  farmland %d (field %s) advertised for %d year(s) at %d a month",
            advert.farmlandId, (TheContractorLandLeases.getFieldsText(advert.farmlandId)), advert.years,
            TCEconomyScale.scale(advert.rent)))
    end
    return table.concat(lines, "\n")
end

function TheContractorLandLettings.registerConsoleCommands()
    TCConsole.register("debug", "letReply", {
        args = "<farmlandId>",
        description = "Bring a reply to one of your adverts to let land now, making one if nobody was going to",
        hints = { farmlandId = "advertised land's farmland number (tcFinance leases)" },
        run = function(farmId, args)
            local lettings = g_currentMission.TheContractor.LandLettings
            local farmlandId = tonumber(args[1])
            if farmlandId == nil then
                return false
            end
            local advert = lettings:getAdvert(farmlandId)
            if advert == nil or advert.farmId ~= farmId then
                return string.format("You aren't advertising farmland %d (tcFinance leases)", farmlandId)
            end
            local farmerId = nil
            if #advert.pending > 0 then
                farmerId = table.remove(advert.pending, 1).farmerId
            else
                local hasReplied = {}
                for _, message in ipairs(lettings:getReplies(advert)) do
                    hasReplied[message.payload.farmerId] = true
                end
                for _, farmer in ipairs(lettings:getCandidates(farmId, farmlandId)) do
                    if farmerId == nil and not hasReplied[farmer.id] then
                        farmerId = farmer.id
                    end
                end
            end
            if farmerId == nil then
                return "There's nobody else nearby on neutral terms or better to reply"
            end
            lettings:postReply(advert, farmerId)
            return string.format("%s has replied (Inbox)",
                g_currentMission.TheContractor.Farmers:getPerson(farmerId).name)
        end,
    })

    TCConsole.register("debug", "letEnd", {
        args = "<farmlandId> <months>",
        description = "Make land you're letting come back this many months from now (0: now), dropping any renewal",
        hints = { farmlandId = "let land's farmland number (tcFinance leases)" },
        run = function(farmId, args)
            local lettings = g_currentMission.TheContractor.LandLettings
            local farmlandId, months = tonumber(args[1]), tonumber(args[2])
            if farmlandId == nil or months == nil or months < 0 then
                return false
            end
            local letting = lettings:getLetting(farmlandId)
            if letting == nil or letting.farmId ~= farmId then
                return string.format("You aren't letting farmland %d (tcFinance leases)", farmlandId)
            end
            letting.endPeriod = TCCalendar.getPeriodIndex() + math.floor(months)
            letting.nextEnd, letting.nextRent, letting.noticed = nil, nil, nil
            lettings:removeMessages(letting)
            lettings:commit(letting)
            lettings:process(letting)
            if lettings:getLetting(farmlandId) == nil then
                return string.format("Farmland %d has come back to you", farmlandId)
            elseif TheContractorLandLettings.isDue(letting) then
                return string.format("Farmland %d is in use: it comes back once that's over", farmlandId)
            end
            return string.format("Farmland %d's last month is now %s", farmlandId,
                TCCalendar.formatPeriodIndex(letting.endPeriod - 1))
        end,
    })
end
