-- Leasing a farmer's land (259): a company rents a farmland from the farmer
-- who holds it, for a monthly rent over a fixed term, from its box on the
-- in-game map (TCLeaseMapAction). While it's leased the farmland is the
-- farm's own as far as vanilla knows (setLandOwnership), so helpers, other
-- mods and own-field jobs (203) all work there; TCLandLeaseHooks puts back
-- what owning it shouldn't allow (selling, building, borrowing against it).
--
-- A lease: { farmlandId, farmId, landlordId, rent, startPeriod, endPeriod,
-- years, paidUntil, nextRent, nextEnd, owed, missedMonths, hasMissed, noticed }
--   Periods are TCCalendar period indices, as an overhead's are. endPeriod
--   and paidUntil are the first month not leased and not yet charged for.
--   rent is a month's, before EconomyScale's factor (TCEconomyScale.scale
--   when it's charged or shown), fixed for the term.
--   nextRent and nextEnd are a renewal's: agreed, but not begun until
--   endPeriod, so the months before it stay at the old rent.
--   owed (as rent, unscaled) and missedMonths: arrears, 0 and 0 when paid up.
--   years (the term's length), hasMissed (a month's rent missed this term) and
--   noticed (the landlord's written that it's running out) are the server's.
--
-- The landlord's side (260):
--   rent      RENT_FACTORS off by relationship as it's signed or renewed, and
--             a farmer's own offer (TheContractorLandOffers) less again.
--   renewal   RENEW_MONTHS before the end they write, with Renew if they're
--             willing (LEASING_BANDS, asked again whenever it's renewed).
--   arrears   rent's only taken if the farm has it. Missed, it's owed: taken
--             before anything else as soon as there's money (looked at every
--             hour), or by Pay now. Missed WARNING_MONTHS running costs
--             some relationship; REPOSSESS_MONTHS, they take the land back,
--             and what's owed is charged then whatever the balance, as it is
--             however else a lease ends.
--   paid well a term with no month missed earns a little of both.
--   sold      128's sale of leased land only changes landlordId (setLandlord),
--             once the tenant's had first refusal (FarmerLandChanges).
--
-- The land leaves its farmer's farmlandIds while it's leased, as land that's
-- bought does, so nothing sends that farmer's work there. landlordId is what
-- remembers whose it is, and hand-back puts it in their farmlandIds before
-- the owner changes, so Farmers:reconcileWith leaves it with them.
--
-- The record is always on a machine before the land changes hands there
-- (applyLease), and gone before it goes back (applyRemoved), or listeners
-- would take a lease for a purchase. So one event (TCLandLeaseEvent)
-- carries both.
--
-- Tested in tests/test_landLeases.lua.

TheContractorLandLeases = {}
TheContractorLandLeases_mt = Class(TheContractorLandLeases)

TheContractorLandLeases.TERM_YEARS = { 1, 3, 5 }
TheContractorLandLeases.MONTHS_IN_YEAR = 12
-- A lease can be renewed, and the landlord writes, this many months before
-- it ends.
TheContractorLandLeases.RENEW_MONTHS = 2
-- Ending early costs this many months' rent (or what's left, if less).
TheContractorLandLeases.EARLY_END_MONTHS = 3
TheContractorLandLeases.ENDED_NOTICE_MONTHS = 1

-- The relationship bands (113) a farmer leases to.
TheContractorLandLeases.LEASING_BANDS = { excellent = true, good = true, neutral = true }

-- 260: the share of the going rent a farmer on these terms asks.
TheContractorLandLeases.RENT_FACTORS = { good = 0.95, excellent = 0.9 }

-- 260: rent missed this many months running costs some of the landlord's
-- trust, then the land.
TheContractorLandLeases.WARNING_MONTHS = 2
TheContractorLandLeases.REPOSSESS_MONTHS = 3
TheContractorLandLeases.WARNING_RELATIONSHIP = 10
TheContractorLandLeases.REPOSSESS_RELATIONSHIP = 25
-- 260: a full term with no rent missed.
TheContractorLandLeases.TERM_RELATIONSHIP = 5
TheContractorLandLeases.TERM_GOODWILL = 10
TheContractorLandLeases.REASON = { LATE = "rentLate", REPOSSESSED = "landTakenBack", PAID = "rentPaidWell" }

TheContractorLandLeases.MESSAGE_KIND = "landLease"
-- What a message is about (its payload's topic), so one can go on its own.
TheContractorLandLeases.TOPIC = { RENEWAL = "renewal", ARREARS = "arrears" }
TheContractorLandLeases.MESSAGE_ACTION = { RENEW = "renew", LET_GO = "letGo", PAY = "pay" }

-- What a player asks for; tc_lease_done_<action>.
TheContractorLandLeases.ACTION = { LEASE = "lease", RENEW = "renew", BUY = "buy", END = "end", PAY = "pay" }

-- Why not: tc_lease_problem_<problem>.
TheContractorLandLeases.PROBLEM = {
    NO_PERMISSION = "noPermission",
    NO_COMPANY = "noCompany",
    OFF = "off",
    OWNED = "owned",
    NO_LANDLORD = "noLandlord",
    RELATIONSHIP = "relationship",
    BUILDINGS = "buildings",
    IN_USE = "inUse",
    CANT_AFFORD = "cantAfford",
    NOT_LEASED = "notLeased",
    CANT_RENEW = "cantRenew",
    BAD_TERM = "badTerm",
    OWING = "owing",
}

table.insert(FinanceStats.statNames, "tcLandRent")
FinanceStats.statNameToIndex["tcLandRent"] = #FinanceStats.statNames

function TheContractorLandLeases.new()
    local self = {}
    setmetatable(self, TheContractorLandLeases_mt)

    -- farmlandId -> lease
    self.leases = {}
    -- Server: whether the loaded leases have been checked against the land.
    self.isChecked = false

    MoneyType.TC_LAND_RENT = MoneyType.register("tcLandRent", "tc_moneyType_landRent")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1

    return self
end

-- Every machine, at load.
function TheContractorLandLeases:registerMessageKinds(inbox)
    inbox:registerMessageKind(TheContractorLandLeases.MESSAGE_KIND, {
        fromFarmer = true,
        getArgs = function(message)
            return self:getMessageArgs(message)
        end,
        onClientAction = function(message, actionKey)
            return self:onMessageAction(message, actionKey)
        end,
        -- Let it go: the message goes, and the lease runs out.
        onAction = function() end,
    })
end

-- A message's args (client): the rent a renewal would be at, or what's owed,
-- as it is now.
function TheContractorLandLeases:getMessageArgs(message)
    local payload = message.payload or {}
    local TOPIC = TheContractorLandLeases.TOPIC
    local amount = nil
    if payload.topic == TOPIC.RENEWAL and payload.years ~= nil then
        amount = self:getMonthlyRent(message.farmId, payload.farmlandId)
    elseif payload.topic == TOPIC.ARREARS then
        local lease = self.leases[payload.farmlandId]
        amount = lease ~= nil and lease.owed or 0
    end
    if amount == nil then
        return message.args
    end
    local args = {}
    for i, arg in ipairs(message.args) do
        args[i] = arg
    end
    table.insert(args, "$money_" .. TCEconomyScale.scale(amount))
    return args
end

-- Renew and Pay now go as this player's own request (client), so their
-- permission's checked and a refusal is shown; the message goes once it's
-- done, not before.
function TheContractorLandLeases:onMessageAction(message, actionKey)
    local MESSAGE_ACTION = TheContractorLandLeases.MESSAGE_ACTION
    if actionKey ~= MESSAGE_ACTION.RENEW and actionKey ~= MESSAGE_ACTION.PAY then
        return false
    end
    local farmlandId, years = message.payload.farmlandId, message.payload.years
    local lease = self.leases[farmlandId]
    if lease == nil then
        TheContractorLandLeases.showProblem(TheContractorLandLeases.PROBLEM.NOT_LEASED)
    elseif actionKey == MESSAGE_ACTION.PAY then
        TheContractorLandLeases.request(TheContractorLandLeases.ACTION.PAY, farmlandId)
    elseif self:getRenewProblem(lease) ~= nil then
        TheContractorLandLeases.showProblem(self:getRenewProblem(lease))
    else
        YesNoDialog.show(function(_, yes)
            if yes then
                TheContractorLandLeases.request(TheContractorLandLeases.ACTION.RENEW, farmlandId, years)
            end
        end, self, self:getRenewConfirmText(lease, years))
    end
    return true
end

function TheContractorLandLeases:getRenewConfirmText(lease, years)
    local lastPeriod = lease.endPeriod + years * TheContractorLandLeases.MONTHS_IN_YEAR - 1
    return string.format(g_i18n:getText("tc_lease_renewConfirm"), TCCalendar.formatPeriodIndex(lastPeriod),
        g_i18n:formatMoney(TCEconomyScale.scale(self:getMonthlyRent(lease.farmId, lease.farmlandId)), 0, true, true))
end

-- Reading --------------------------------------------------------------------------

function TheContractorLandLeases:getLease(farmlandId)
    return self.leases[farmlandId]
end

-- A farm's leases (every farm's with none given), by farmland.
function TheContractorLandLeases:getLeases(farmId)
    local list = {}
    for _, lease in pairs(self.leases) do
        if farmId == nil or lease.farmId == farmId then
            table.insert(list, lease)
        end
    end
    table.sort(list, function(a, b) return a.farmlandId < b.farmlandId end)
    return list
end

-- Who a leased farmland belongs to, or nil.
function TheContractorLandLeases:getLandlord(farmlandId)
    local lease = self.leases[farmlandId]
    local farmers = g_currentMission.TheContractor.Farmers
    return lease ~= nil and farmers ~= nil and farmers:getPerson(lease.landlordId) or nil
end

function TheContractorLandLeases:isLandlord(farmerId, farmId)
    for _, lease in pairs(self.leases) do
        if lease.landlordId == farmerId and lease.farmId == farmId then
            return true
        end
    end
    return false
end

-- The fields on a farmland, by id.
function TheContractorLandLeases.getFields(farmlandId)
    local fields = {}
    for _, field in ipairs(g_fieldManager ~= nil and g_fieldManager:getFields() or {}) do
        local farmland = field.getFarmland ~= nil and field:getFarmland() or nil
        if farmland ~= nil and farmland:getId() == farmlandId then
            table.insert(fields, field)
        end
    end
    table.sort(fields, function(a, b) return TCFieldIds.isBefore(a:getId(), b:getId()) end)
    return fields
end

-- Its fields' numbers ("12, 13"), and their area in hectares.
function TheContractorLandLeases.getFieldsText(farmlandId)
    local ids, hectares = {}, 0
    for _, field in ipairs(TheContractorLandLeases.getFields(farmlandId)) do
        table.insert(ids, TCFieldIds.getName(field:getId()))
        hectares = hectares + field:getAreaHa()
    end
    return #ids > 0 and table.concat(ids, ", ") or "-", hectares
end

function TheContractorLandLeases.isValidTerm(years)
    for _, termYears in ipairs(TheContractorLandLeases.TERM_YEARS) do
        if termYears == years then
            return true
        end
    end
    return false
end

-- Rent -----------------------------------------------------------------------------

function TheContractorLandLeases.isOn()
    return g_currentMission.TheContractor.Settings:get("landRentPerAcre") > 0
end

-- What the farmland costs to buy. EconomyScale's factor is already in it.
function TheContractorLandLeases.getPrice(farmlandId)
    local farmland = g_farmlandManager:getFarmlandById(farmlandId)
    return farmland ~= nil and farmland.price or 0
end

-- The hectares rent's charged on (276): its fields', as woods and yards aren't
-- worth renting, or the whole farmland's if it has none.
function TheContractorLandLeases.getRentedHectares(farmlandId)
    local _, hectares = TheContractorLandLeases.getFieldsText(farmlandId)
    if hectares > 0 then
        return hectares
    end
    local farmland = g_farmlandManager:getFarmlandById(farmlandId)
    return farmland ~= nil and farmland.areaInHa or 0
end

-- A month's rent on a farmland at the setting's rate, unscaled.
function TheContractorLandLeases.getGoingRent(farmlandId)
    return TheContractorLandLeases.getRentedHectares(farmlandId) * TheContractorFarmerSplit.ACRES_PER_HA *
        g_currentMission.TheContractor.Settings:get("landRentPerAcre") / TheContractorLandLeases.MONTHS_IN_YEAR
end

-- A month's rent on a farmland if this farm signed (or renewed) for it today,
-- unscaled: less from a farmer who likes them (260), and less again on one
-- that farmer's offering them.
function TheContractorLandLeases:getMonthlyRent(farmId, farmlandId)
    local tc = g_currentMission.TheContractor
    local rent = TheContractorLandLeases.getGoingRent(farmlandId)
    local landlord = self:getLandlord(farmlandId) or tc.Farmers:getHolder(farmlandId)
    if landlord ~= nil then
        local band = TheContractorRelationships.getBand(tc.Relationships:getScore(farmId, landlord.id))
        rent = rent * (TheContractorLandLeases.RENT_FACTORS[band.key] or 1)
    end
    if tc.LandOffers ~= nil and tc.LandOffers:getOffer(farmlandId, farmId) ~= nil then
        rent = rent * TheContractorLandOffers.RENT_FACTOR
    end
    return rent
end

-- What's due for a month still to be charged, unscaled.
local function getMonthRent(lease, periodIndex)
    if periodIndex < lease.paidUntil then
        return 0
    elseif periodIndex < lease.endPeriod then
        return lease.rent
    elseif lease.nextEnd ~= nil and periodIndex < lease.nextEnd then
        return lease.nextRent
    end
    return 0
end

-- As charged.
function TheContractorLandLeases.getRentInPeriod(lease, periodIndex)
    return TCEconomyScale.scale(getMonthRent(lease, periodIndex))
end

-- 260: the rent a farm's behind with, as charged.
function TheContractorLandLeases.getOwed(lease)
    return TCEconomyScale.scale(lease.owed)
end

-- What ending it now costs, as charged.
function TheContractorLandLeases.getEndFee(lease)
    local fee = 0
    for i = 0, TheContractorLandLeases.EARLY_END_MONTHS - 1 do
        fee = fee + TheContractorLandLeases.getRentInPeriod(lease, lease.paidUntil + i)
    end
    return fee
end

-- What buying it now costs, as charged: its price, and any rent owed.
function TheContractorLandLeases.getBuyCost(lease)
    return TheContractorLandLeases.getPrice(lease.farmlandId) + TheContractorLandLeases.getOwed(lease)
end

-- A farm's rent falling in a month (049's forecast), what it owes with next
-- month's.
function TheContractorLandLeases:getForecastForPeriod(farmId, periodIndex)
    local total = 0
    for _, lease in pairs(self.leases) do
        if lease.farmId == farmId then
            total = total + TheContractorLandLeases.getRentInPeriod(lease, periodIndex)
            if periodIndex == TCCalendar.getPeriodIndex() + 1 then
                total = total + TheContractorLandLeases.getOwed(lease)
            end
        end
    end
    return total
end

-- The first month a lease can be renewed in.
function TheContractorLandLeases.getRenewPeriod(lease)
    return lease.endPeriod - TheContractorLandLeases.RENEW_MONTHS
end

-- The price of the land a farm only leases, which its equity leaves out.
function TheContractorLandLeases:getLeasedValue(farmId)
    local value = 0
    for farmlandId, lease in pairs(self.leases) do
        if lease.farmId == farmId and g_farmlandManager:getFarmlandOwner(farmlandId) == farmId then
            value = value + TheContractorLandLeases.getPrice(farmlandId)
        end
    end
    return value
end

-- Whether it's allowed --------------------------------------------------------------

local function canAfford(farmId, amount)
    local farm = g_farmManager:getFarmById(farmId)
    return farm ~= nil and farm:getBalance() >= amount
end

-- Whether a farmer thinks well enough of a farm to lease it land.
function TheContractorLandLeases.isWilling(farmId, farmerId)
    local score = g_currentMission.TheContractor.Relationships:getScore(farmId, farmerId)
    return TheContractorLandLeases.LEASING_BANDS[TheContractorRelationships.getBand(score).key] == true
end

-- Whether anything's going on on the farmland that a lease would cut short:
-- a job taken on, a day out, a farmer at work or another mod's contract. Not
-- an offer nobody's answered, which is withdrawn (Jobs:endJobsOnBoughtField).
function TheContractorLandLeases.isLandInUse(farmlandId)
    local jobs = g_currentMission.TheContractor.Jobs
    for _, field in ipairs(TheContractorLandLeases.getFields(farmlandId)) do
        if jobs:isFieldProtected(field:getId(), true) then
            return true
        end
    end
    local farmland = g_farmlandManager:getFarmlandById(farmlandId)
    return g_missionManager ~= nil and farmland ~= nil and g_missionManager:getIsMissionRunningOnFarmland(farmland)
end

-- Why a farm can't lease a farmland now (PROBLEM), or nil. Any machine, for
-- the map's button; the server decides.
function TheContractorLandLeases:getLeaseProblem(farmId, farmlandId)
    local tc = g_currentMission.TheContractor
    local problem = TheContractorLandLeases.PROBLEM
    if not tc.Company:hasCompany(farmId) then
        return problem.NO_COMPANY
    elseif not TheContractorLandLeases.isOn() then
        return problem.OFF
    elseif self.leases[farmlandId] ~= nil or
            (tc.LandLettings ~= nil and tc.LandLettings:getLetting(farmlandId) ~= nil) or
            g_farmlandManager:getFarmlandOwner(farmlandId) ~= FarmlandManager.NO_OWNER_FARM_ID then
        return problem.OWNED
    end
    local landlord = tc.Farmers:getHolder(farmlandId)
    -- Vanilla would hand its buildings over with the land.
    if tc.Yards:getYard(farmlandId) ~= nil or tc.Yards:hasBuildings(farmlandId) then
        return problem.BUILDINGS
    elseif landlord == nil then
        return problem.NO_LANDLORD
    end
    if not TheContractorLandLeases.isWilling(farmId, landlord.id) then
        return problem.RELATIONSHIP
    elseif TheContractorLandLeases.isLandInUse(farmlandId) then
        return problem.IN_USE
    elseif not canAfford(farmId, TCEconomyScale.scale(self:getMonthlyRent(farmId, farmlandId))) then
        return problem.CANT_AFFORD
    end
    return nil
end

function TheContractorLandLeases:getRenewProblem(lease)
    local problem = TheContractorLandLeases.PROBLEM
    if not TheContractorLandLeases.isOn() then
        return problem.OFF
    elseif lease.nextEnd ~= nil or TCCalendar.getPeriodIndex() < TheContractorLandLeases.getRenewPeriod(lease) then
        return problem.CANT_RENEW
    elseif lease.owed > 0 then
        return problem.OWING
    elseif not TheContractorLandLeases.isWilling(lease.farmId, lease.landlordId) then
        return problem.RELATIONSHIP
    end
    return nil
end

-- Changes (server) ------------------------------------------------------------------

local function broadcast(event)
    if g_server ~= nil then
        g_server:broadcastEvent(event)
    end
end

-- Applies a lease here, then on the clients.
function TheContractorLandLeases:commit(lease)
    self:applyLease(lease)
    broadcast(TCLandLeaseEvent.newState(lease))
end

function TheContractorLandLeases:charge(farmId, amount)
    if amount <= 0 or g_farmManager:getFarmById(farmId) == nil then
        return
    end
    g_currentMission:addMoney(-amount, farmId, MoneyType.TC_LAND_RENT, true, true)
    g_currentMission.TheContractor.Finances:recordOverheads(farmId, amount)
end

-- A player's request, their permission already checked. Returns the PROBLEM,
-- or nil once it's done.
function TheContractorLandLeases:handleRequest(farmId, action, farmlandId, years)
    local ACTION = TheContractorLandLeases.ACTION
    if action == ACTION.LEASE then
        local problem = self:sign(farmId, farmlandId, years)
        local offers = g_currentMission.TheContractor.LandOffers
        if problem ~= nil and offers ~= nil then
            offers:onLeaseRefused(farmId, farmlandId, problem)
        end
        return problem
    end
    local lease = self.leases[farmlandId]
    if lease == nil or lease.farmId ~= farmId then
        return TheContractorLandLeases.PROBLEM.NOT_LEASED
    end
    if action == ACTION.RENEW then
        return self:renew(lease, years)
    elseif action == ACTION.BUY then
        return self:buy(lease)
    elseif action == ACTION.END then
        return self:endEarly(lease)
    elseif action == ACTION.PAY then
        return self:pay(lease)
    end
    return TheContractorLandLeases.PROBLEM.NOT_LEASED
end

function TheContractorLandLeases:sign(farmId, farmlandId, years)
    if not TheContractorLandLeases.isValidTerm(years) then
        return TheContractorLandLeases.PROBLEM.BAD_TERM
    end
    local problem = self:getLeaseProblem(farmId, farmlandId)
    if problem ~= nil then
        return problem
    end
    local periodIndex = TCCalendar.getPeriodIndex()
    local lease = {
        farmlandId = farmlandId,
        farmId = farmId,
        landlordId = g_currentMission.TheContractor.Farmers:getHolder(farmlandId).id,
        rent = self:getMonthlyRent(farmId, farmlandId),
        years = years,
        owed = 0,
        missedMonths = 0,
        startPeriod = periodIndex,
        endPeriod = periodIndex + years * TheContractorLandLeases.MONTHS_IN_YEAR,
        paidUntil = periodIndex + 1,
    }
    self:charge(farmId, TCEconomyScale.scale(lease.rent))
    self:commit(lease)
    TCLog.info("TheContractor: farm %d leased farmland %d from farmer #%d for %d year(s), %.2f a month", farmId,
        farmlandId, lease.landlordId, years, lease.rent)
    return nil
end

function TheContractorLandLeases:renew(lease, years)
    if not TheContractorLandLeases.isValidTerm(years) then
        return TheContractorLandLeases.PROBLEM.BAD_TERM
    end
    local problem = self:getRenewProblem(lease)
    if problem ~= nil then
        return problem
    end
    lease.nextRent = self:getMonthlyRent(lease.farmId, lease.farmlandId)
    lease.nextEnd = lease.endPeriod + years * TheContractorLandLeases.MONTHS_IN_YEAR
    self:commit(lease)
    self:removeMessages(lease, TheContractorLandLeases.TOPIC.RENEWAL)
    TCLog.info("TheContractor: farm %d renewed its lease on farmland %d for %d year(s), %.2f a month", lease.farmId,
        lease.farmlandId, years, lease.nextRent)
    return nil
end

-- The land's the farm's already, so buying it only drops the lease.
function TheContractorLandLeases:buy(lease)
    local price = TheContractorLandLeases.getPrice(lease.farmlandId)
    if not canAfford(lease.farmId, TheContractorLandLeases.getBuyCost(lease)) then
        return TheContractorLandLeases.PROBLEM.CANT_AFFORD
    end
    g_currentMission:addMoney(-price, lease.farmId, MoneyType.FIELD_BUY, true, true)
    TCLog.info("TheContractor: farm %d bought farmland %d, which it was leasing", lease.farmId, lease.farmlandId)
    self:chargeOwed(lease)
    self:drop(lease, false)
    -- 260: a sale waiting on the tenant's first refusal is theirs.
    local landChanges = g_currentMission.TheContractor.FarmerLandChanges
    if landChanges ~= nil then
        landChanges:onTenantBought(lease.farmlandId, lease.farmId)
    end
    return nil
end

function TheContractorLandLeases:endEarly(lease)
    self:charge(lease.farmId, TheContractorLandLeases.getEndFee(lease))
    self:chargeOwed(lease)
    self:handBack(lease)
    return nil
end

-- Rent owed, now a lease is ending, whatever the balance.
function TheContractorLandLeases:chargeOwed(lease)
    self:charge(lease.farmId, TheContractorLandLeases.getOwed(lease))
    lease.owed, lease.missedMonths = 0, 0
end

-- 128: the landlord's sold leased land to another farmer, who takes the
-- lease on as it is. Their messages come from the new one.
function TheContractorLandLeases:setLandlord(lease, farmerId)
    TCLog.info("TheContractor: farmland %d, leased by farm %d, is farmer #%d's now", lease.farmlandId, lease.farmId,
        farmerId)
    lease.landlordId = farmerId
    self:commit(lease)
    self:refreshMessages(lease)
end

-- Puts a leased farmland back in its landlord's holding. Before the owner
-- changes: once it's nobody's, land no farmer has goes to a neighbour.
function TheContractorLandLeases:returnToLandlord(lease)
    g_currentMission.TheContractor.Farmers:takeOnFarmland(lease.landlordId, lease.farmlandId)
end

function TheContractorLandLeases:handBack(lease)
    TCLog.info("TheContractor: farm %d's lease on farmland %d is over, back to farmer #%s", lease.farmId,
        lease.farmlandId, tostring(lease.landlordId))
    self:returnToLandlord(lease)
    self:drop(lease, true)
end

-- Drops a lease on every machine, the land going back to nobody with it
-- (handsBack) or staying with whoever has it.
function TheContractorLandLeases:drop(lease, handsBack)
    self:removeMessages(lease)
    self:applyRemoved(lease.farmlandId, handsBack)
    broadcast(TCLandLeaseEvent.newRemoved(lease.farmlandId, handsBack))
end

-- Its landlord's messages about it: one topic's, or with none given all of
-- them, 128's first refusal too.
function TheContractorLandLeases:removeMessages(lease, topic)
    local inbox = g_currentMission.TheContractor.Inbox
    local ids = {}
    for _, message in ipairs(inbox:getMessages(lease.farmId)) do
        local isOurs = message.kind == TheContractorLandLeases.MESSAGE_KIND
        local isRefusal = TheContractorFarmerLandChanges ~= nil and
            message.kind == TheContractorFarmerLandChanges.FIRST_REFUSAL_KIND
        if message.payload.farmlandId == lease.farmlandId and
                (isOurs and (topic == nil or message.payload.topic == topic) or isRefusal and topic == nil) then
            table.insert(ids, message.id)
        end
    end
    for _, id in ipairs(ids) do
        inbox:removeMessage(id)
    end
end

-- The landlord's messages again, as things stand (a new landlord).
function TheContractorLandLeases:refreshMessages(lease)
    self:removeMessages(lease, TheContractorLandLeases.TOPIC.RENEWAL)
    if lease.noticed and lease.nextEnd == nil then
        self:postEndingMessage(lease)
    end
    self:updateArrearsMessage(lease)
end

-- What the farm owes, in place of any earlier one; none once it's paid.
function TheContractorLandLeases:updateArrearsMessage(lease)
    local TOPIC, ACTION = TheContractorLandLeases.TOPIC, TheContractorLandLeases.MESSAGE_ACTION
    self:removeMessages(lease, TOPIC.ARREARS)
    if lease.owed <= 0 then
        return
    end
    local stage = lease.missedMonths >= TheContractorLandLeases.WARNING_MONTHS and "Warning" or ""
    g_currentMission.TheContractor.Inbox:postMessage(lease.farmId, TheContractorLandLeases.MESSAGE_KIND,
        "tc_lease_arrearsTitle", "tc_lease_arrearsBody" .. stage,
        { (TheContractorLandLeases.getFieldsText(lease.farmlandId)) },
        { { key = ACTION.PAY, textKey = "tc_lease_payButton" } },
        { farmerId = lease.landlordId, farmlandId = lease.farmlandId, topic = TOPIC.ARREARS })
end

-- The lease is running out: an offer to renew it for as long again, or why
-- they won't (260), or with leasing turned off just that it's ending.
function TheContractorLandLeases:postEndingMessage(lease)
    local ACTION = TheContractorLandLeases.MESSAGE_ACTION
    local bodyKey, actions, years = "tc_lease_endingBody", nil, nil
    if TheContractorLandLeases.isOn() then
        if TheContractorLandLeases.isWilling(lease.farmId, lease.landlordId) then
            bodyKey, years = "tc_lease_renewBody", lease.years
            actions = { { key = ACTION.RENEW, textKey = "tc_lease_renewButton" },
                { key = ACTION.LET_GO, textKey = "tc_lease_letGoButton" } }
        else
            bodyKey = "tc_lease_refusedBody"
        end
    end
    local lastPeriod = lease.endPeriod - 1
    local days = TCCalendar.getMonotonicDay(lease.endPeriod, 1) - g_currentMission.environment.currentMonotonicDay
    g_currentMission.TheContractor.Inbox:postMessage(lease.farmId, TheContractorLandLeases.MESSAGE_KIND,
        "tc_lease_endingTitle", bodyKey, {
            TheContractorLandLeases.getFieldsText(lease.farmlandId),
            "$l10n_" .. TCCalendar.getMonthTextKey(lastPeriod),
            TCCalendar.getDisplayYearOfPeriodIndex(lastPeriod),
            years ~= nil and "$l10n_tc_lease_years_" .. years or nil,
        }, actions, { farmerId = lease.landlordId, farmlandId = lease.farmlandId, years = years,
            topic = TheContractorLandLeases.TOPIC.RENEWAL }, days)
end

-- Rent (server, 260) ---------------------------------------------------------------

-- Takes what a farm owes if it has it. Returns whether it did.
function TheContractorLandLeases:collectOwed(lease)
    local owed = TheContractorLandLeases.getOwed(lease)
    if lease.owed <= 0 or not canAfford(lease.farmId, owed) then
        return false
    end
    self:charge(lease.farmId, owed)
    lease.owed, lease.missedMonths = 0, 0
    TCLog.info("TheContractor: farm %d has paid the %d rent it owed on farmland %d", lease.farmId, owed,
        lease.farmlandId)
    return true
end

-- Pay now.
function TheContractorLandLeases:pay(lease)
    if lease.owed <= 0 then
        return nil
    elseif not self:collectOwed(lease) then
        return TheContractorLandLeases.PROBLEM.CANT_AFFORD
    end
    self:commit(lease)
    self:updateArrearsMessage(lease)
    return nil
end

-- A month's rent, after anything owed. What the farm hasn't got for is owed,
-- which in the end loses it the land. Returns whether it still has the lease.
function TheContractorLandLeases:takeRent(lease, rent)
    local total = TCEconomyScale.scale(lease.owed + rent)
    if canAfford(lease.farmId, total) then
        self:charge(lease.farmId, total)
        lease.owed, lease.missedMonths = 0, 0
        return true
    end
    self:collectOwed(lease)
    return self:missRent(lease, rent)
end

function TheContractorLandLeases:missRent(lease, rent)
    local L = TheContractorLandLeases
    lease.owed = lease.owed + rent
    lease.missedMonths = lease.missedMonths + 1
    lease.hasMissed = true
    TCLog.info("TheContractor: farm %d missed the rent on farmland %d, %d month(s) running", lease.farmId,
        lease.farmlandId, lease.missedMonths)
    if lease.missedMonths >= L.REPOSSESS_MONTHS then
        self:repossess(lease)
        return false
    elseif lease.missedMonths == L.WARNING_MONTHS then
        g_currentMission.TheContractor.Relationships:adjust(lease.farmId, lease.landlordId, -L.WARNING_RELATIONSHIP,
            L.REASON.LATE)
    end
    return true
end

-- The landlord's had enough: the land goes back, and what's owed is charged.
function TheContractorLandLeases:repossess(lease)
    local L = TheContractorLandLeases
    local tc = g_currentMission.TheContractor
    local owed = L.getOwed(lease)
    self:chargeOwed(lease)
    self:handBack(lease)
    tc.Relationships:adjust(lease.farmId, lease.landlordId, -L.REPOSSESS_RELATIONSHIP, L.REASON.REPOSSESSED)
    tc.Inbox:postMessage(lease.farmId, L.MESSAGE_KIND, "tc_lease_takenBackTitle", "tc_lease_takenBackBody",
        { (L.getFieldsText(lease.farmlandId)), "$money_" .. owed }, nil, { farmerId = lease.landlordId })
end

-- A term's over: its landlord's thanks if the rent never failed.
function TheContractorLandLeases:rewardTerm(lease)
    local L = TheContractorLandLeases
    local tc = g_currentMission.TheContractor
    local landlord = tc.Farmers:getPerson(lease.landlordId)
    if lease.hasMissed or landlord == nil then
        return
    end
    tc.Relationships:adjust(lease.farmId, landlord.id, L.TERM_RELATIONSHIP, L.REASON.PAID)
    if tc.Goodwill ~= nil then
        tc.Goodwill:earn(lease.farmId, landlord, L.TERM_GOODWILL, L.REASON.PAID)
    end
end

function TheContractorLandLeases:beginRenewedTerm(lease)
    self:rewardTerm(lease)
    lease.years = (lease.nextEnd - lease.endPeriod) / TheContractorLandLeases.MONTHS_IN_YEAR
    lease.startPeriod, lease.endPeriod, lease.rent = lease.endPeriod, lease.nextEnd, lease.nextRent
    lease.nextEnd, lease.nextRent, lease.noticed, lease.hasMissed = nil, nil, nil, nil
end

-- One lease brought up to this month: the rent for every month due, a
-- renewal's term begun, the landlord's messages, or the end.
function TheContractorLandLeases:process(lease)
    local periodIndex = TCCalendar.getPeriodIndex()
    local hasChanged, hadArrears = false, lease.owed > 0
    while lease.paidUntil <= periodIndex and lease.paidUntil < (lease.nextEnd or lease.endPeriod) do
        if lease.nextEnd ~= nil and lease.paidUntil >= lease.endPeriod then
            self:beginRenewedTerm(lease)
        end
        local rent = getMonthRent(lease, lease.paidUntil)
        lease.paidUntil = lease.paidUntil + 1
        hasChanged = true
        if not self:takeRent(lease, rent) then
            return
        end
    end

    if periodIndex >= lease.endPeriod then
        self:rewardTerm(lease)
        self:chargeOwed(lease)
        g_currentMission.TheContractor.Notices:publish(lease.farmId, string.format(
            g_i18n:getText("tc_lease_endedNotice"), (TheContractorLandLeases.getFieldsText(lease.farmlandId))),
            TheContractorLandLeases.ENDED_NOTICE_MONTHS)
        self:handBack(lease)
        return
    end
    if hasChanged then
        self:commit(lease)
        if hadArrears or lease.owed > 0 then
            self:updateArrearsMessage(lease)
        end
    end
    if not lease.noticed and lease.nextEnd == nil and
            periodIndex >= TheContractorLandLeases.getRenewPeriod(lease) then
        lease.noticed = true
        self:postEndingMessage(lease)
    end
end

function TheContractorLandLeases:onPeriodChanged()
    for _, lease in ipairs(self:getLeases()) do
        self:process(lease)
    end
end

-- 260: rent owed is taken as soon as there's money for it.
function TheContractorLandLeases:onHourChanged()
    for _, lease in ipairs(self:getLeases()) do
        if self:collectOwed(lease) then
            self:commit(lease)
            self:updateArrearsMessage(lease)
        end
    end
end

function TheContractorLandLeases:startListening()
    if g_currentMission:getIsServer() then
        g_messageCenter:subscribe(MessageType.HOUR_CHANGED, self.onHourChanged, self)
        g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, self.onPeriodChanged, self)
    end
end

function TheContractorLandLeases:stopListening()
    g_messageCenter:unsubscribe(MessageType.HOUR_CHANGED, self)
    g_messageCenter:unsubscribe(MessageType.PERIOD_CHANGED, self)
end

-- Server, from Farmers:onFarmlandOwnerChanged, before it finds farmers for
-- free land: leased land that changed hands some other way (vanilla freeing
-- a deleted farm's, a console command). Our own changes never get here with
-- a lease that doesn't match.
function TheContractorLandLeases:onFarmlandOwnerChanged(farmlandId, farmId)
    local lease = self.leases[farmlandId]
    if lease == nil or lease.farmId == farmId then
        return
    end
    TCLog.info("TheContractor: farmland %d went to farm %d, dropping farm %d's lease on it", farmlandId, farmId,
        lease.farmId)
    if farmId == FarmlandManager.NO_OWNER_FARM_ID then
        self:returnToLandlord(lease)
    end
    self:drop(lease, false)
end

-- Server, once the farmers have been made again (Farmers:regenerate): every
-- landlord's gone, so each farmland gets one by 110's rule.
function TheContractorLandLeases:repickLandlords()
    local farmers = g_currentMission.TheContractor.Farmers
    local land = TheContractorFarmers.getLand()
    local yards = TheContractorFarmers.getFreeYards()
    for _, lease in ipairs(self:getLeases()) do
        local farmland = land[lease.farmlandId]
        local landlord = farmland ~= nil and
            TheContractorFarmers.chooseHolder(farmers:getFarmers(), farmland, land, yards) or nil
        self:setLandlord(lease, landlord ~= nil and landlord.id or 0)
    end
end

-- Server, once a load's land and farmers are in place
-- (TheContractor:resolveSavedVehicles): a lease whose farmland isn't its
-- farm's any more goes. Then the loans, worked out before the leases loaded.
function TheContractorLandLeases:checkLoaded()
    if self.isChecked or not g_currentMission:getIsServer() then
        return
    end
    self.isChecked = true
    for _, lease in ipairs(self:getLeases()) do
        if g_farmlandManager:getFarmlandOwner(lease.farmlandId) ~= lease.farmId then
            TCLog.info("TheContractor: farm %d no longer has farmland %d, dropping its lease", lease.farmId,
                lease.farmlandId)
            self.leases[lease.farmlandId] = nil
        end
    end
    self:updateMaxLoans()
end

-- Every machine ----------------------------------------------------------------------

-- Vanilla only works a farm's biggest loan out as its property changes.
function TheContractorLandLeases:updateMaxLoans()
    for _, lease in pairs(self.leases) do
        local farm = g_farmManager:getFarmById(lease.farmId)
        if farm ~= nil then
            farm:updateMaxLoan()
        end
    end
end

local function publishPropertyChanged(farmId)
    if farmId ~= nil and farmId ~= FarmlandManager.NO_OWNER_FARM_ID then
        g_messageCenter:publish(MessageType.FARM_PROPERTY_CHANGED, farmId)
    end
end

-- As vanilla's FarmlandStateEvent does it. True if the land changed hands.
function TheContractorLandLeases.setOwner(farmlandId, farmId)
    local oldFarmId = g_farmlandManager:getFarmlandOwner(farmlandId)
    if oldFarmId == farmId then
        return false
    end
    g_farmlandManager:setLandOwnership(farmlandId, farmId)
    publishPropertyChanged(oldFarmId)
    publishPropertyChanged(farmId)
    return true
end

local function refreshMap()
    if TCLeaseMapAction ~= nil then
        TCLeaseMapAction.refresh()
    end
end

-- A lease, new or changed: the record, then the land.
function TheContractorLandLeases:applyLease(lease)
    self.leases[lease.farmlandId] = lease
    TheContractorLandLeases.setOwner(lease.farmlandId, lease.farmId)
    refreshMap()
end

function TheContractorLandLeases:applyRemoved(farmlandId, handsBack)
    local lease = self.leases[farmlandId]
    self.leases[farmlandId] = nil
    local hasMoved = handsBack and
        TheContractorLandLeases.setOwner(farmlandId, FarmlandManager.NO_OWNER_FARM_ID)
    -- Bought: the land counts towards the farm's loan from now on.
    if not hasMoved and lease ~= nil then
        publishPropertyChanged(lease.farmId)
    end
    refreshMap()
end

-- A landlord retired (Farmers:replacePersonReferences).
function TheContractorLandLeases:replacePerson(oldId, newId)
    for _, lease in pairs(self.leases) do
        if lease.landlordId == oldId then
            lease.landlordId = newId
        end
    end
end

-- A farm deleted in multiplayer (TCFarmDeletion). Vanilla frees its land
-- itself, before this or after: before, onFarmlandOwnerChanged has dealt
-- with it; after, the server's handed it back already.
function TheContractorLandLeases:forgetFarm(farmId)
    for _, lease in ipairs(self:getLeases(farmId)) do
        if g_currentMission:getIsServer() then
            self:handBack(lease)
        else
            self.leases[lease.farmlandId] = nil
        end
    end
end

-- The player's side -------------------------------------------------------------------

function TheContractorLandLeases.canLocalPlayerManage()
    return g_currentMission:getHasPlayerPermission("farmManager")
end

function TheContractorLandLeases.showProblem(problem)
    InfoDialog.show(g_i18n:getText("tc_lease_problem_" .. problem))
end

-- Asks the server; the answer comes back to onAnswer.
function TheContractorLandLeases.request(action, farmlandId, years)
    if not TheContractorLandLeases.canLocalPlayerManage() then
        TheContractorLandLeases.showProblem(TheContractorLandLeases.PROBLEM.NO_PERMISSION)
        return
    end
    g_client:getServerConnection():sendEvent(TCLandLeaseEvent.newRequest(action, farmlandId, years))
end

function TheContractorLandLeases:onAnswer(action, problem)
    if problem ~= nil then
        TheContractorLandLeases.showProblem(problem)
        return
    end
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_OK,
        g_i18n:getText("tc_lease_done_" .. action))
end

-- Wire and save -------------------------------------------------------------------------

function TheContractorLandLeases.writeLease(streamId, lease)
    streamWriteInt32(streamId, lease.farmlandId)
    streamWriteInt32(streamId, lease.farmId)
    streamWriteInt32(streamId, lease.landlordId)
    streamWriteFloat32(streamId, lease.rent)
    streamWriteInt32(streamId, lease.startPeriod)
    streamWriteInt32(streamId, lease.endPeriod)
    streamWriteInt32(streamId, lease.paidUntil)
    streamWriteFloat32(streamId, lease.owed)
    streamWriteUInt8(streamId, lease.missedMonths)
    if streamWriteBool(streamId, lease.nextEnd ~= nil) then
        streamWriteInt32(streamId, lease.nextEnd)
        streamWriteFloat32(streamId, lease.nextRent)
    end
end

function TheContractorLandLeases.readLease(streamId)
    local lease = {
        farmlandId = streamReadInt32(streamId),
        farmId = streamReadInt32(streamId),
        landlordId = streamReadInt32(streamId),
        rent = streamReadFloat32(streamId),
        startPeriod = streamReadInt32(streamId),
        endPeriod = streamReadInt32(streamId),
        paidUntil = streamReadInt32(streamId),
        owed = streamReadFloat32(streamId),
        missedMonths = streamReadUInt8(streamId),
    }
    if streamReadBool(streamId) then
        lease.nextEnd = streamReadInt32(streamId)
        lease.nextRent = streamReadFloat32(streamId)
    end
    return lease
end

-- A save from before 260 has no term's length: worked out from its dates, or
-- a year if they've been moved (tcDebug leaseEnd).
local function getTermYears(startPeriod, endPeriod)
    local years = (endPeriod - startPeriod) / TheContractorLandLeases.MONTHS_IN_YEAR
    return TheContractorLandLeases.isValidTerm(years) and years or TheContractorLandLeases.TERM_YEARS[1]
end

function TheContractorLandLeases:loadFromXMLFile(xmlFile)
    local index = 0
    while true do
        local key = string.format("%s.landLeases.lease(%d)", TheContractor.SaveKey, index)
        if not hasXMLProperty(xmlFile, key) then
            return
        end
        local farmlandId, farmId = getXMLInt(xmlFile, key .. "#farmlandId"), getXMLInt(xmlFile, key .. "#farmId")
        local endPeriod = getXMLInt(xmlFile, key .. "#endPeriod")
        if farmlandId ~= nil and farmId ~= nil and endPeriod ~= nil then
            local startPeriod = getXMLInt(xmlFile, key .. "#startPeriod") or endPeriod
            self.leases[farmlandId] = {
                farmlandId = farmlandId,
                farmId = farmId,
                landlordId = getXMLInt(xmlFile, key .. "#landlordId") or 0,
                rent = getXMLFloat(xmlFile, key .. "#rent") or 0,
                startPeriod = startPeriod,
                years = getXMLInt(xmlFile, key .. "#years") or getTermYears(startPeriod, endPeriod),
                owed = getXMLFloat(xmlFile, key .. "#owed") or 0,
                missedMonths = getXMLInt(xmlFile, key .. "#missedMonths") or 0,
                hasMissed = getXMLBool(xmlFile, key .. "#hasMissed"),
                endPeriod = endPeriod,
                paidUntil = getXMLInt(xmlFile, key .. "#paidUntil") or endPeriod,
                nextEnd = getXMLInt(xmlFile, key .. "#nextEnd"),
                nextRent = getXMLFloat(xmlFile, key .. "#nextRent"),
                noticed = getXMLBool(xmlFile, key .. "#noticed"),
            }
        end
        index = index + 1
    end
end

function TheContractorLandLeases:saveToXmlFile(xmlFile)
    for index, lease in ipairs(self:getLeases()) do
        local key = string.format("%s.landLeases.lease(%d)", TheContractor.SaveKey, index - 1)
        setXMLInt(xmlFile, key .. "#farmlandId", lease.farmlandId)
        setXMLInt(xmlFile, key .. "#farmId", lease.farmId)
        setXMLInt(xmlFile, key .. "#landlordId", lease.landlordId)
        setXMLFloat(xmlFile, key .. "#rent", lease.rent)
        setXMLInt(xmlFile, key .. "#startPeriod", lease.startPeriod)
        setXMLInt(xmlFile, key .. "#years", lease.years)
        setXMLFloat(xmlFile, key .. "#owed", lease.owed)
        setXMLInt(xmlFile, key .. "#missedMonths", lease.missedMonths)
        setXMLBool(xmlFile, key .. "#hasMissed", lease.hasMissed == true)
        setXMLInt(xmlFile, key .. "#endPeriod", lease.endPeriod)
        setXMLInt(xmlFile, key .. "#paidUntil", lease.paidUntil)
        if lease.nextEnd ~= nil then
            setXMLInt(xmlFile, key .. "#nextEnd", lease.nextEnd)
            setXMLFloat(xmlFile, key .. "#nextRent", lease.nextRent)
        end
        setXMLBool(xmlFile, key .. "#noticed", lease.noticed == true)
    end
end

function TheContractorLandLeases:writeInitialClientState(streamId, connection)
    local leases = self:getLeases()
    streamWriteInt32(streamId, #leases)
    for _, lease in ipairs(leases) do
        TheContractorLandLeases.writeLease(streamId, lease)
    end
end

-- Only the records: vanilla sends who owns what itself
-- (FarmlandInitialStateEvent), before this or after.
function TheContractorLandLeases:readInitialClientState(streamId, connection)
    self.leases = {}
    for _ = 1, streamReadInt32(streamId) do
        local lease = TheContractorLandLeases.readLease(streamId)
        self.leases[lease.farmlandId] = lease
    end
    self:updateMaxLoans()
end

-- Console commands (see TCConsole) --------------------------------------------------------

function TheContractorLandLeases.registerConsoleCommands()
    TCConsole.register("finance", "leases", {
        description = "The land you're leasing, letting out or advertising: its fields, farmer, rent and last month",
        serverOnly = false,
        run = function(farmId, args)
            local landLeases = g_currentMission.TheContractor.LandLeases
            local leases = landLeases:getLeases(farmId)
            local lines = { string.format("Farm %d leases %d farmland(s)", farmId, #leases) }
            for _, lease in ipairs(leases) do
                local landlord = landLeases:getLandlord(lease.farmlandId)
                table.insert(lines, string.format("  farmland %d (field %s) from %s: %d a month, last month %s%s%s",
                    lease.farmlandId, (TheContractorLandLeases.getFieldsText(lease.farmlandId)),
                    landlord ~= nil and landlord.name or "?", TCEconomyScale.scale(lease.rent),
                    TCCalendar.formatPeriodIndex(lease.endPeriod - 1), lease.nextEnd ~= nil and
                    string.format(", renewed until %s at %d", TCCalendar.formatPeriodIndex(lease.nextEnd - 1),
                    TCEconomyScale.scale(lease.nextRent)) or "", lease.owed > 0 and
                    string.format(", %d owed (%d month(s) missed)", TheContractorLandLeases.getOwed(lease),
                    lease.missedMonths) or ""))
            end
            table.insert(lines, g_currentMission.TheContractor.LandLettings:describe(farmId))
            return table.concat(lines, "\n")
        end,
    })

    TCConsole.register("debug", "leaseEnd", {
        args = "<farmlandId> <months>",
        description = "Make one of your leases end this many months from now (0: now), dropping any renewal",
        hints = { farmlandId = "a leased farmland's number (tcFinance leases)" },
        run = function(farmId, args)
            local landLeases = g_currentMission.TheContractor.LandLeases
            local farmlandId, months = tonumber(args[1]), tonumber(args[2])
            if farmlandId == nil or months == nil or months < 0 then
                return false
            end
            local lease = landLeases:getLease(farmlandId)
            if lease == nil or lease.farmId ~= farmId then
                return string.format("You aren't leasing farmland %d (tcFinance leases)", farmlandId)
            end
            lease.endPeriod = TCCalendar.getPeriodIndex() + math.floor(months)
            lease.paidUntil = math.min(lease.paidUntil, lease.endPeriod)
            lease.nextEnd, lease.nextRent, lease.noticed = nil, nil, nil
            landLeases:commit(lease)
            landLeases:process(lease)
            return landLeases:getLease(farmlandId) == nil and
                string.format("Farmland %d's lease has ended", farmlandId) or
                string.format("Farmland %d's last month is now %s", farmlandId,
                TCCalendar.formatPeriodIndex(lease.endPeriod - 1))
        end,
    })

    TCConsole.register("debug", "leaseMiss", {
        args = "<farmlandId>",
        description = "Miss a month's rent on one of your leases, as if you hadn't the money",
        hints = { farmlandId = "a leased farmland's number (tcFinance leases)" },
        run = function(farmId, args)
            local landLeases = g_currentMission.TheContractor.LandLeases
            local farmlandId = tonumber(args[1])
            if farmlandId == nil then
                return false
            end
            local lease = landLeases:getLease(farmlandId)
            if lease == nil or lease.farmId ~= farmId then
                return string.format("You aren't leasing farmland %d (tcFinance leases)", farmlandId)
            end
            if not landLeases:missRent(lease, lease.rent) then
                return string.format("Farmland %d's landlord has taken it back", farmlandId)
            end
            landLeases:commit(lease)
            landLeases:updateArrearsMessage(lease)
            return string.format("You owe %d on farmland %d, %d month(s) missed. It's taken within the hour if you " ..
                "have it", TheContractorLandLeases.getOwed(lease), farmlandId, lease.missedMonths)
        end,
    })
end
