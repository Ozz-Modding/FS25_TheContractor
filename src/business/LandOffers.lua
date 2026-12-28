-- A farmer offers the farm a field to lease (260), a random event (068) about
-- once a year on the map. They're on good terms with the farm
-- (Goodwill.EARN_BANDS) and the farmland's one 259 would lease them there and
-- then, never the farmer's last (land let to them, 261, isn't theirs); one near the farm's own land is preferred.
-- It's an Inbox message from them (fromFarmer) with Accept and Decline, for
-- ANSWER_PERIODS. Accept opens the lease dialog, where the player picks the
-- term; declining, or leaving it, costs nothing.
--
-- While it stands its rent is RENT_FACTOR of what they'd otherwise ask
-- (LandLeases:getMonthlyRent asks getOffer), so leasing it from the map is at
-- the same rent. It keeps the field out of other offers and 128's sales, but
-- anyone can still lease or buy it from the map: check() ends an offer whose
-- farmer no longer holds the land, and onLeaseRefused one the server found it
-- couldn't be leased after all.
--
-- State: none of its own, so nothing to save or stream. The incident's data
-- (068: farmerId, farmlandId, reason, messageId) is all of it, on every
-- machine. 068 and the inbox cover a deleted farm, and
-- Farmers:replacePersonReferences a retirement.

TheContractorLandOffers = {}
TheContractorLandOffers_mt = Class(TheContractorLandOffers)

TheContractorLandOffers.EVENT_TYPE = "landOffer"
TheContractorLandOffers.MESSAGE_KIND = "landOffer"

-- Expected offers a month on the whole map, shared between the company farms.
TheContractorLandOffers.RATE_PER_PERIOD = 0.08
TheContractorLandOffers.COOLDOWN_PERIODS = 6
TheContractorLandOffers.ANSWER_PERIODS = { 1, 1 }
TheContractorLandOffers.RENT_FACTOR = 0.9

-- Why they're offering it, each its own body (tc_landOffer_body_<reason>).
TheContractorLandOffers.REASONS = { "cuttingBack", "shortOfHelp", "unwell" }

TheContractorLandOffers.ACTION = { ACCEPT = "accept", DECLINE = "decline" }

function TheContractorLandOffers.new()
    local self = {}
    setmetatable(self, TheContractorLandOffers_mt)

    self.randomEvents = nil
    self.inbox = nil
    -- Set by the console (tcEvent trigger) around its trigger.
    self.forcedReason = nil
    self.forcedFarmerId = nil

    return self
end

-- Every machine, at load, before the save loads (068).
function TheContractorLandOffers:register(randomEvents, inbox)
    local O = TheContractorLandOffers
    self.randomEvents = randomEvents
    self.inbox = inbox

    randomEvents:registerEventType(O.EVENT_TYPE, {
        l10nKey = "tc_landOffer_eventName",
        cooldownPeriods = O.COOLDOWN_PERIODS,
        ratePerPeriod = function(farmId)
            return O.RATE_PER_PERIOD / TheContractorFarmerLandChanges.getCompanyCount()
        end,
        canTrigger = function(farmId)
            return self:pickOffer(farmId)
        end,
        stages = {
            { key = "offered", run = function(incident)
                return self:onOffered(incident)
            end },
            { key = "lapsed", delayPeriods = O.ANSWER_PERIODS, run = function(incident)
                self:removeMessage(incident)
                return TheContractorRandomEvents.DONE
            end },
        },
        console = {
            details = "[cuttingBack|shortOfHelp|unwell] [farmer]",
            prepareTrigger = function(farmId, details)
                return self:prepareTrigger(details)
            end,
            clearTrigger = function()
                self:clearTrigger()
            end,
        },
    })

    inbox:registerMessageKind(O.MESSAGE_KIND, {
        category = "message",
        fromFarmer = true,
        getArgs = function(message)
            return O.getMessageArgs(message)
        end,
        onClientAction = function(message, actionKey)
            return O.onClientAction(message, actionKey)
        end,
        -- Declined, or accepted when it can't be leased any more.
        onAction = function(farmId, message, actionKey)
            local incident = self.randomEvents:getIncident(message.payload.incidentId)
            if incident ~= nil then
                self:close(incident)
            end
        end,
    })
end

-- Reading (every machine) ---------------------------------------------------------

-- The offer standing on a farmland (to this farm, or with none given to
-- anyone), or nil.
function TheContractorLandOffers:getOffer(farmlandId, farmId)
    for _, incident in pairs(self.randomEvents ~= nil and self.randomEvents.incidents or {}) do
        if incident.eventType == TheContractorLandOffers.EVENT_TYPE and incident.data.farmlandId == farmlandId and
                (farmId == nil or incident.farmId == farmId) then
            return incident
        end
    end
    return nil
end

-- The fields and the rent, as they are now.
function TheContractorLandOffers.getMessageArgs(message)
    local farmlandId = message.payload.farmlandId
    local rent = g_currentMission.TheContractor.LandLeases:getMonthlyRent(message.farmId, farmlandId)
    return { (TheContractorLandLeases.getFieldsText(farmlandId)), "$money_" .. TCEconomyScale.scale(rent) }
end

-- Accept (client): the lease dialog, with the message left until it's
-- signed. Land that can't be leased any more is told to the server (false:
-- the action's sent), which takes the offer down.
function TheContractorLandOffers.onClientAction(message, actionKey)
    if actionKey ~= TheContractorLandOffers.ACTION.ACCEPT then
        return false
    end
    local PROBLEM = TheContractorLandLeases.PROBLEM
    local farmlandId = message.payload.farmlandId
    if not TheContractorLandLeases.canLocalPlayerManage() then
        TheContractorLandLeases.showProblem(PROBLEM.NO_PERMISSION)
        return true
    end
    local problem = g_currentMission.TheContractor.LandLeases:getLeaseProblem(message.farmId, farmlandId)
    if problem ~= nil then
        TheContractorLandLeases.showProblem(problem)
        return problem == PROBLEM.CANT_AFFORD
    end
    TCLeaseDialog.show(farmlandId)
    return true
end

-- Picking one (server) --------------------------------------------------------------

-- Every { farmerId, farmlandId, isNear } a farm could be offered.
function TheContractorLandOffers:getCandidates(farmId)
    local tc = g_currentMission.TheContractor
    local result = {}
    if tc.Farmers == nil or not tc.Farmers:hasGenerated() or not TheContractorLandLeases.isOn() or
            TCLeaseMapAction.hasOtherMod() then
        return result
    end
    local land = TheContractorFarmers.getLand()
    local function isNearFarm(farmland)
        for _, other in pairs(land) do
            local dx, dz = other.x - farmland.x, other.z - farmland.z
            if other.ownerFarmId == farmId and math.sqrt(dx * dx + dz * dz) <= TheContractorFarmers.NEAR_MARGIN then
                return true
            end
        end
        return false
    end
    for _, farmer in ipairs(tc.Farmers:getFarmers()) do
        local band = TheContractorRelationships.getBand(tc.Relationships:getScore(farmId, farmer.id)).key
        local isAsked = self.forcedFarmerId == farmer.id or
            self.forcedFarmerId == nil and TheContractorGoodwill.EARN_BANDS[band] == true
        if isAsked and tc.LandLettings:getOwnLandCount(farmer) > 1 then
            for _, farmlandId in ipairs(farmer.farmlandIds) do
                if land[farmlandId] ~= nil and self:getOffer(farmlandId) == nil and
                        tc.LandLeases:getLeaseProblem(farmId, farmlandId) == nil then
                    table.insert(result, { farmerId = farmer.id, farmlandId = farmlandId,
                        isNear = isNearFarm(land[farmlandId]) })
                end
            end
        end
    end
    return result
end

-- canTrigger (068): { farmerId, farmlandId, reason }, or nil.
function TheContractorLandOffers:pickOffer(farmId)
    local candidates, near = self:getCandidates(farmId), {}
    for _, candidate in ipairs(candidates) do
        if candidate.isNear then
            table.insert(near, candidate)
        end
    end
    if #near > 0 then
        candidates = near
    end
    if #candidates == 0 then
        return nil
    end
    local picked = candidates[math.random(1, #candidates)]
    local reasons = TheContractorLandOffers.REASONS
    return {
        farmerId = picked.farmerId,
        farmlandId = picked.farmlandId,
        reason = self.forcedReason or reasons[math.random(1, #reasons)],
    }
end

-- The offer's life (server) -----------------------------------------------------------

function TheContractorLandOffers:onOffered(incident)
    local O = TheContractorLandOffers
    local data = incident.data
    data.messageId = self.inbox:postMessage(incident.farmId, O.MESSAGE_KIND, "tc_landOffer_title",
        "tc_landOffer_body_" .. data.reason, {}, {
            { key = O.ACTION.ACCEPT, textKey = "tc_landOffer_acceptButton" },
            { key = O.ACTION.DECLINE, textKey = "tc_inbox_declineButton" },
        }, { incidentId = incident.id, farmerId = data.farmerId, farmlandId = data.farmlandId })
    TCLog.info("TheContractor: farm %d incident %d: farmer #%d offers farmland %d to lease (%s)", incident.farmId,
        incident.id, data.farmerId, data.farmlandId, data.reason)
    return nil
end

function TheContractorLandOffers:removeMessage(incident)
    self.inbox:removeMessage(incident.data.messageId)
    incident.data.messageId = nil
end

function TheContractorLandOffers:close(incident)
    self:removeMessage(incident)
    self.randomEvents:closeIncident(incident)
end

-- Land changed hands: offers whose farmer hasn't got it any more go, the
-- one just signed for among them.
function TheContractorLandOffers:check()
    if not g_currentMission:getIsServer() or self.randomEvents == nil then
        return
    end
    local over = {}
    for _, incident in pairs(self.randomEvents.incidents) do
        if incident.eventType == TheContractorLandOffers.EVENT_TYPE then
            local holder = g_currentMission.TheContractor.Farmers:getHolder(incident.data.farmlandId)
            if holder == nil or holder.id ~= incident.data.farmerId then
                table.insert(over, incident)
            end
        end
    end
    for _, incident in ipairs(over) do
        self:close(incident)
    end
end

-- From LandLeases:handleRequest: this farm couldn't lease a farmland. One it
-- was offered goes, unless it only needs the money or another term.
function TheContractorLandOffers:onLeaseRefused(farmId, farmlandId, problem)
    local PROBLEM = TheContractorLandLeases.PROBLEM
    local incident = self:getOffer(farmlandId, farmId)
    if incident ~= nil and problem ~= PROBLEM.CANT_AFFORD and problem ~= PROBLEM.BAD_TERM then
        self:close(incident)
    end
end

-- Console (068's tcEvent trigger, server) -------------------------------------------

-- details: a reason and a farmer's id or full name, in any order. A named
-- farmer offers on neutral terms too.
function TheContractorLandOffers:prepareTrigger(details)
    local rest = {}
    for _, detail in ipairs(details) do
        local found = nil
        for _, reason in ipairs(TheContractorLandOffers.REASONS) do
            if string.lower(detail) == string.lower(reason) then
                found = reason
            end
        end
        if found ~= nil then
            self.forcedReason = found
        else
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
    return "Usage: tcEvent trigger landOffer [cuttingBack|shortOfHelp|unwell] [farmer id or name] (tcFarmer list)"
end

function TheContractorLandOffers:clearTrigger()
    self.forcedReason = nil
    self.forcedFarmerId = nil
end
