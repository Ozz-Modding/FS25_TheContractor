-- Land changing hands between farmers (128): two rare random events (068)
-- so the farming community moves on by itself, not only when a player buys
-- or sells (110).
--
--   fieldSold         a farmer with more than one farmland lets one go (not
--                     their yard's, and none a player owns). It goes by
--                     110's rule (chooseHolder), as if it were free land:
--                     the nearby farmer with the fewest acres for their
--                     target. When that rule would give it straight back to
--                     the seller, it's no sale, so holdings stay even. The
--                     reason (REASONS) is picked at the roll and kept in the
--                     incident. Open jobs there keep their customer.
--                     260: a landlord can sell land a farm's leasing (259)
--                     too, on that farm's own roll. The tenant has first
--                     refusal at its price for REFUSAL_PERIODS (an Inbox
--                     message, the incident waiting): bought, it's 259's
--                     purchase (onTenantBought); turned down or unanswered,
--                     the buyer's the landlord, on the same terms. The
--                     notice goes out once it's settled.
--                     261: land a farm's let to a farmer isn't theirs to
--                     sell, nor one of their "more than one".
--   farmerRetirement  only with the farmerRetirements setting on (off by
--                     default) or from the console: a farmer (never the
--                     official) hands everything to a successor
--                     (TheContractorFarmers:retireFarmer).
--
-- People are server-wide, but events are rolled per company farm, so each
-- rate is shared out between the company farms: the map sees the same
-- number whatever the farm count. Every company farm gets the notice.
-- Nothing of this module's own is saved or streamed: the change is the
-- farmers', the incident the framework's.

TheContractorFarmerLandChanges = {}
TheContractorFarmerLandChanges_mt = Class(TheContractorFarmerLandChanges)

TheContractorFarmerLandChanges.FIELD_SOLD_EVENT = "fieldSold"
TheContractorFarmerLandChanges.RETIREMENT_EVENT = "farmerRetirement"
TheContractorFarmerLandChanges.FIELD_SOLD_KIND = "fieldSold"
TheContractorFarmerLandChanges.RETIREMENT_KIND = "farmerRetirement"
-- 260: a tenant's first refusal, how long it stands and its answers.
TheContractorFarmerLandChanges.FIRST_REFUSAL_KIND = "firstRefusal"
TheContractorFarmerLandChanges.REFUSAL_PERIODS = { 1, 1 }
TheContractorFarmerLandChanges.ACTION = { BUY = "buy", DECLINE = "decline" }

-- Expected events a month on the map: a field sold once or twice a year, a
-- retirement once every year or two.
TheContractorFarmerLandChanges.FIELD_SOLD_RATE = 0.12
TheContractorFarmerLandChanges.RETIREMENT_RATE = 0.06
TheContractorFarmerLandChanges.FIELD_SOLD_COOLDOWN = 3
TheContractorFarmerLandChanges.RETIREMENT_COOLDOWN = 6

-- Why a field's sold, each its own body (tc_fieldSold_body_<reason>).
TheContractorFarmerLandChanges.REASONS = { "retiring", "selling", "bereavement" }

function TheContractorFarmerLandChanges.new()
    local self = {}
    setmetatable(self, TheContractorFarmerLandChanges_mt)

    -- Set by the console (tcEvent trigger) around its trigger.
    self.forcedReason = nil
    self.forcedFarmerId = nil
    self.forceRetirement = false
    self.onlyLeased = false

    self.randomEvents = nil

    return self
end

-- Every machine, at load, before the save loads (068).
function TheContractorFarmerLandChanges:register(randomEvents, inbox)
    local L = TheContractorFarmerLandChanges
    self.randomEvents = randomEvents
    randomEvents:registerEventType(L.FIELD_SOLD_EVENT, {
        l10nKey = "tc_fieldSold_eventName",
        cooldownPeriods = L.FIELD_SOLD_COOLDOWN,
        ratePerPeriod = function(farmId)
            return L.FIELD_SOLD_RATE / L.getCompanyCount()
        end,
        canTrigger = function(farmId)
            return self:pickSale(farmId)
        end,
        -- tcEvent trigger fieldSold [retiring|selling|bereavement] [leased] [farmer]
        console = {
            details = "[retiring|selling|bereavement] [leased] [farmer]",
            prepareTrigger = function(farmId, details)
                return self:prepareTrigger(details, true)
            end,
            clearTrigger = function()
                self:clearTrigger()
            end,
        },
        stages = {
            { key = "sold", run = function(incident)
                return self:onSold(incident)
            end },
            -- 260: leased land only, the tenant's first refusal lapsing.
            { key = "lapsed", delayPeriods = L.REFUSAL_PERIODS },
            { key = "settled", run = function(incident)
                return self:settle(incident)
            end },
        },
    })

    randomEvents:registerEventType(L.RETIREMENT_EVENT, {
        l10nKey = "tc_farmerRetirement_eventName",
        cooldownPeriods = L.RETIREMENT_COOLDOWN,
        ratePerPeriod = function(farmId)
            if not L.isRetirementOn() then
                return 0
            end
            return L.RETIREMENT_RATE / L.getCompanyCount()
        end,
        canTrigger = function(farmId)
            return self:pickRetirement()
        end,
        -- tcEvent trigger farmerRetirement [farmer], setting on or off.
        console = {
            details = "[farmer]",
            prepareTrigger = function(farmId, details)
                self.forceRetirement = true
                return self:prepareTrigger(details, false)
            end,
            clearTrigger = function()
                self:clearTrigger()
            end,
        },
        stages = {
            { key = "retired", run = function(incident)
                return self:onRetired(incident)
            end },
        },
    })

    inbox:registerMessageKind(L.FIELD_SOLD_KIND, {
        category = "message",
        getArgs = function(message)
            return L.getFieldSoldArgs(message)
        end,
    })
    inbox:registerMessageKind(L.RETIREMENT_KIND, {
        category = "message",
    })
    inbox:registerMessageKind(L.FIRST_REFUSAL_KIND, {
        category = "message",
        fromFarmer = true,
        getArgs = function(message)
            return self:getFirstRefusalArgs(message)
        end,
        onClientAction = function(message, actionKey)
            return self:onFirstRefusalAction(message, actionKey)
        end,
        onAction = function(farmId, message, actionKey)
            self:onFirstRefusalDeclined(message)
        end,
    })
end

-- Queries --------------------------------------------------------------------

function TheContractorFarmerLandChanges.getCompanyCount()
    local count = 0
    local company = g_currentMission.TheContractor.Company
    for _ in pairs(company ~= nil and company.companyNames or {}) do
        count = count + 1
    end
    return math.max(1, count)
end

function TheContractorFarmerLandChanges.isRetirementOn()
    local settings = g_currentMission.TheContractor.Settings
    return settings ~= nil and settings:get("farmerRetirements") == true
end

-- A farmer's farmlands on the map that no player owns, let ones (261) apart.
-- land: getLand's map.
local function getFreeFarmlandIds(farmer, land, lettings)
    local ids = {}
    for _, farmlandId in ipairs(farmer.farmlandIds) do
        local farmland = land[farmlandId]
        if farmland ~= nil and farmland.ownerFarmId == FarmlandManager.NO_OWNER_FARM_ID and
                (lettings == nil or lettings[farmlandId] == nil) then
            table.insert(ids, farmlandId)
        end
    end
    return ids
end

-- Every sale there could be (pure): { sellerId, farmlandId, buyerId } for
-- each farmland of a farmer with more than one, not their yard's, whose
-- holder by 110's rule (chooseHolder, the farmland taken off the seller)
-- would be someone else. farmers: getFarmers'; land: getLand's map; yards:
-- getFreeYards'. leases (260, optional): every farm's leases, whose land
-- counts as its landlord's; farmId's own can be sold too (isLeased).
-- lettings (261, optional): the farms' land let to farmers, by farmland id.
function TheContractorFarmerLandChanges.findSales(farmers, land, yards, leases, farmId, lettings)
    local sales = {}
    for index, seller in ipairs(farmers) do
        local farmlandIds = getFreeFarmlandIds(seller, land, lettings)
        local leasedCount = 0
        for _, lease in ipairs(leases or {}) do
            if lease.landlordId == seller.id then
                leasedCount = leasedCount + 1
            end
        end
        if #farmlandIds + leasedCount > 1 then
            -- It's out of the seller's holding already.
            for _, lease in ipairs(leases or {}) do
                if lease.landlordId == seller.id and lease.farmId == farmId and land[lease.farmlandId] ~= nil then
                    local buyer = TheContractorFarmers.chooseHolder(farmers, land[lease.farmlandId], land, yards)
                    if buyer ~= nil and buyer.id ~= seller.id then
                        table.insert(sales, { sellerId = seller.id, farmlandId = lease.farmlandId, buyerId = buyer.id,
                            isLeased = true })
                    end
                end
            end
            for _, farmlandId in ipairs(farmlandIds) do
                if farmlandId ~= seller.yardFarmlandId then
                    local without = {}
                    for _, id in ipairs(seller.farmlandIds) do
                        if id ~= farmlandId then
                            table.insert(without, id)
                        end
                    end
                    local candidates = {}
                    for i, farmer in ipairs(farmers) do
                        candidates[i] = farmer
                    end
                    candidates[index] = { id = seller.id, farmlandIds = without, yardFarmlandId = seller.yardFarmlandId,
                        targetAcres = seller.targetAcres }
                    local buyer = TheContractorFarmers.chooseHolder(candidates, land[farmlandId], land, yards)
                    if buyer ~= nil and buyer.id ~= seller.id then
                        table.insert(sales, { sellerId = seller.id, farmlandId = farmlandId, buyerId = buyer.id })
                    end
                end
            end
        end
    end
    return sales
end

-- The field a farmland's notice names: its only field's id, or nil when it
-- has several (the notice names the farmland then).
function TheContractorFarmerLandChanges.getOnlyFieldId(farmlandId)
    local found = nil
    for _, field in ipairs(g_fieldManager ~= nil and g_fieldManager:getFields() or {}) do
        local farmland = field.getFarmland ~= nil and field:getFarmland() or nil
        if farmland ~= nil and farmland:getId() == farmlandId then
            if found ~= nil then
                return nil
            end
            found = field:getId()
        end
    end
    return found
end

-- The field sold notice's args (client): seller, the place in the reader's
-- language, buyer.
function TheContractorFarmerLandChanges.getFieldSoldArgs(message)
    local args = message.args or {}
    local payload = message.payload or {}
    local place
    if payload.fieldId ~= nil then
        place = string.format(g_i18n:getText("tc_fieldSold_placeField"), TCFieldIds.getName(payload.fieldId))
    else
        place = string.format(g_i18n:getText("tc_fieldSold_placeFarmland"), tostring(payload.farmlandId))
    end
    return { args[1] or "", place, args[2] or "" }
end

-- canTrigger (server) -----------------------------------------------------------

-- The open sale of a farmland whose tenant has first refusal, or nil (260).
function TheContractorFarmerLandChanges:getOpenSale(farmlandId)
    for _, incident in pairs(self.randomEvents ~= nil and self.randomEvents.incidents or {}) do
        if incident.eventType == TheContractorFarmerLandChanges.FIELD_SOLD_EVENT and
                incident.data.farmlandId == farmlandId then
            return incident
        end
    end
    return nil
end

-- fieldSold's: { sellerId, buyerId, farmlandId, reason }, or nil. Not land
-- being sold already, nor land a farmer's offering to lease (260).
function TheContractorFarmerLandChanges:pickSale(farmId)
    local tc = g_currentMission.TheContractor
    local farmers = tc.Farmers
    if farmers == nil or not farmers:hasGenerated() then
        return nil
    end
    local sales = TheContractorFarmerLandChanges.findSales(farmers:getFarmers(), TheContractorFarmers.getLand(),
        TheContractorFarmers.getFreeYards(), tc.LandLeases ~= nil and tc.LandLeases:getLeases() or nil, farmId,
        tc.LandLettings ~= nil and tc.LandLettings.lettings or nil)
    local kept = {}
    for _, sale in ipairs(sales) do
        if (self.forcedFarmerId == nil or sale.sellerId == self.forcedFarmerId) and
                (sale.isLeased or not self.onlyLeased) and self:getOpenSale(sale.farmlandId) == nil and
                (tc.LandOffers == nil or tc.LandOffers:getOffer(sale.farmlandId) == nil) then
            table.insert(kept, sale)
        end
    end
    sales = kept
    if #sales == 0 then
        TCLog.info("TheContractor: fieldSold: no farmer has a farmland a neighbour would take")
        return nil
    end
    local sale = sales[math.random(1, #sales)]
    local reasons = TheContractorFarmerLandChanges.REASONS
    return {
        sellerId = sale.sellerId,
        buyerId = sale.buyerId,
        farmlandId = sale.farmlandId,
        reason = self.forcedReason or reasons[math.random(1, #reasons)],
    }
end

-- farmerRetirement's: { farmerId }, or nil. Only with the setting on,
-- unless the console asked.
function TheContractorFarmerLandChanges:pickRetirement()
    if not self.forceRetirement and not TheContractorFarmerLandChanges.isRetirementOn() then
        return nil
    end
    local farmers = g_currentMission.TheContractor.Farmers
    if farmers == nil or not farmers:hasGenerated() then
        return nil
    end
    local candidates = {}
    for _, farmer in ipairs(farmers:getFarmers()) do
        if self.forcedFarmerId == nil or self.forcedFarmerId == farmer.id then
            table.insert(candidates, farmer)
        end
    end
    if #candidates == 0 then
        return nil
    end
    return { farmerId = candidates[math.random(1, #candidates)].id }
end

-- Stages (server) ------------------------------------------------------------------

-- Every company farm hears of it.
local function postToAll(kind, titleKey, bodyKey, args, payload)
    local tc = g_currentMission.TheContractor
    for _, farmId in ipairs(tc.RandomEvents:getCompanyFarmIds()) do
        tc.Inbox:postMessage(farmId, kind, titleKey, bodyKey, args, nil, payload)
    end
end

-- The lease the seller has out on the land being sold (259), or nil.
local function getSellersLease(data)
    local leases = g_currentMission.TheContractor.LandLeases
    local lease = leases ~= nil and leases:getLease(data.farmlandId) or nil
    return lease ~= nil and lease.landlordId == data.sellerId and lease or nil
end

-- Everyone hears who's sold it, and who to.
local function postSold(data, bodyKey, sellerName, buyerName)
    postToAll(TheContractorFarmerLandChanges.FIELD_SOLD_KIND, "tc_fieldSold_title", bodyKey,
        { sellerName, buyerName },
        { farmlandId = data.farmlandId, fieldId = TheContractorFarmerLandChanges.getOnlyFieldId(data.farmlandId) })
end

-- Sold there and then, or if it's leased (260) the tenant's asked first.
function TheContractorFarmerLandChanges:onSold(incident)
    local lease = getSellersLease(incident.data)
    if lease == nil then
        return self:settle(incident)
    end
    local L = TheContractorFarmerLandChanges
    local data = incident.data
    data.messageId = g_currentMission.TheContractor.Inbox:postMessage(lease.farmId, L.FIRST_REFUSAL_KIND,
        "tc_firstRefusal_title", "tc_firstRefusal_body", {}, {
            { key = L.ACTION.BUY, textKey = "tc_lease_buyButton" },
            { key = L.ACTION.DECLINE, textKey = "tc_inbox_declineButton" },
        }, { farmerId = data.sellerId, farmlandId = data.farmlandId, incidentId = incident.id })
    TCLog.info("TheContractor: farm %d incident %d: first refusal on farmland %d, which it leases", incident.farmId,
        incident.id, data.farmlandId)
    return nil
end

-- The land goes to the buyer: still leased, they're the landlord; else it's
-- theirs to farm.
function TheContractorFarmerLandChanges:settle(incident)
    local tc = g_currentMission.TheContractor
    local data = incident.data
    tc.Inbox:removeMessage(data.messageId)
    data.messageId = nil
    local seller = tc.Farmers:getPerson(data.sellerId)
    local buyer = tc.Farmers:getPerson(data.buyerId)
    local lease = getSellersLease(data)
    if seller ~= nil and buyer ~= nil and lease ~= nil then
        tc.LandLeases:setLandlord(lease, buyer.id)
        postSold(data, "tc_fieldSold_body_leased", seller.name, buyer.name)
        return TheContractorRandomEvents.DONE
    end
    if seller == nil or buyer == nil or tc.Farmers:getHolder(data.farmlandId) ~= seller or
            not tc.Farmers:transferFarmland(data.farmlandId, buyer.id) then
        TCLog.info("TheContractor: farm %d incident %d: farmland %s no longer farmer #%s's to sell", incident.farmId,
            incident.id, tostring(data.farmlandId), tostring(data.sellerId))
        return TheContractorRandomEvents.DONE
    end
    postSold(data, "tc_fieldSold_body_" .. tostring(data.reason), seller.name, buyer.name)
    return TheContractorRandomEvents.DONE
end

-- First refusal (260) ---------------------------------------------------------------

-- Its message's args (client), live: the fields, the price and who gets it
-- otherwise.
function TheContractorFarmerLandChanges:getFirstRefusalArgs(message)
    local farmlandId = message.payload.farmlandId
    local incident = self:getOpenSale(farmlandId)
    local buyer = incident ~= nil and g_currentMission.TheContractor.Farmers:getPerson(incident.data.buyerId) or nil
    return {
        (TheContractorLandLeases.getFieldsText(farmlandId)),
        "$money_" .. TheContractorLandLeases.getPrice(farmlandId),
        buyer ~= nil and buyer.name or g_i18n:getText("tc_inbox_customerUnknown"),
    }
end

-- Buy (client) is 259's purchase, as Manage lease asks for it; the message
-- goes once it's done.
function TheContractorFarmerLandChanges:onFirstRefusalAction(message, actionKey)
    if actionKey ~= TheContractorFarmerLandChanges.ACTION.BUY then
        return false
    end
    local farmlandId = message.payload.farmlandId
    local lease = g_currentMission.TheContractor.LandLeases:getLease(farmlandId)
    if lease == nil then
        TheContractorLandLeases.showProblem(TheContractorLandLeases.PROBLEM.NOT_LEASED)
        return true
    end
    YesNoDialog.show(function(_, yes)
        if yes then
            TheContractorLandLeases.request(TheContractorLandLeases.ACTION.BUY, farmlandId)
        end
    end, self, string.format(g_i18n:getText("tc_lease_buyConfirm"),
        g_i18n:formatMoney(TheContractorLandLeases.getBuyCost(lease), 0, true, true)))
    return true
end

-- Server: turned down, so the sale goes through now.
function TheContractorFarmerLandChanges:onFirstRefusalDeclined(message)
    local incident = self:getOpenSale(message.payload.farmlandId)
    if incident ~= nil and incident.id == message.payload.incidentId then
        self.randomEvents:goToStage(incident, "settled")
    end
end

-- Server, from LandLeases:buy (the message has gone with the lease): a
-- tenant's bought the land they lease, so a sale waiting on them is off.
function TheContractorFarmerLandChanges:onTenantBought(farmlandId, farmId)
    local incident = self:getOpenSale(farmlandId)
    if incident == nil then
        return
    end
    local tc = g_currentMission.TheContractor
    local seller = tc.Farmers:getPerson(incident.data.sellerId)
    if seller ~= nil then
        postSold(incident.data, "tc_fieldSold_body_tenant", seller.name, tc.Company:getCompanyName(farmId) or "")
    end
    self.randomEvents:closeIncident(incident)
end

function TheContractorFarmerLandChanges:onRetired(incident)
    local tc = g_currentMission.TheContractor
    local farmer = tc.Farmers:getPerson(incident.data.farmerId)
    if farmer == nil or farmer.isOfficial then
        return TheContractorRandomEvents.DONE
    end
    local oldName = farmer.name
    local successor = tc.Farmers:retireFarmer(farmer.id)
    if successor == nil then
        return TheContractorRandomEvents.DONE
    end
    postToAll(TheContractorFarmerLandChanges.RETIREMENT_KIND, "tc_farmerRetirement_title",
        "tc_farmerRetirement_body", { oldName, successor.name })
    return TheContractorRandomEvents.DONE
end

-- Persistence and the wire: nothing of its own (see the header).

function TheContractorFarmerLandChanges:loadFromXMLFile(xmlFile)
end

function TheContractorFarmerLandChanges:saveToXmlFile(xmlFile)
end

function TheContractorFarmerLandChanges:writeInitialClientState(streamId, connection)
end

function TheContractorFarmerLandChanges:readInitialClientState(streamId, connection)
end

-- Console (068's tcEvent trigger, server) -------------------------------------------

-- details: a reason and "leased" (fieldSold only) and a farmer's id or full
-- name, in any order. Sets them for the trigger, or returns the usage.
function TheContractorFarmerLandChanges:prepareTrigger(details, withReason)
    local rest = {}
    for _, detail in ipairs(details) do
        local isReason = false
        if withReason then
            for _, reason in ipairs(TheContractorFarmerLandChanges.REASONS) do
                if string.lower(detail) == reason then
                    self.forcedReason = reason
                    isReason = true
                end
            end
            if string.lower(detail) == "leased" then
                self.onlyLeased = true
                isReason = true
            end
        end
        if not isReason then
            table.insert(rest, detail)
        end
    end
    if #rest == 0 then
        return nil
    end
    local wanted = table.concat(rest, " ")
    for _, farmer in ipairs(g_currentMission.TheContractor.Farmers:getFarmers()) do
        if tostring(farmer.id) == wanted or string.lower(farmer.name) == string.lower(wanted) then
            self.forcedFarmerId = farmer.id
            return nil
        end
    end
    self:clearTrigger()
    if withReason then
        return "Usage: tcEvent trigger fieldSold [retiring|selling|bereavement] [leased] [farmer id or name] " ..
            "(tcFarmer list)"
    end
    return "Usage: tcEvent trigger farmerRetirement [farmer id or name] (tcFarmer list)"
end

function TheContractorFarmerLandChanges:clearTrigger()
    self.forcedReason = nil
    self.forcedFarmerId = nil
    self.forceRetirement = false
    self.onlyLeased = false
end
