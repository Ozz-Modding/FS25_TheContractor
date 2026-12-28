-- 259: leasing a farmer's land (TheContractorLandLeases).
--   REQUEST  client to server: a player asks to lease, renew, pay, buy or end.
--            Whose farm it's for and what it costs are the server's to work
--            out, never the client's to say.
--   ANSWER   server to the asker: the problem, or none (done).
--   STATE    server to all: a lease, new or changed. Applying it gives the
--            farm the land, with the record in place first.
--   REMOVED  server to all: a lease is over, and whether the land goes back
--            with it.

TCLandLeaseEvent = {}
local TCLandLeaseEvent_mt = Class(TCLandLeaseEvent, Event)

InitEventClass(TCLandLeaseEvent, "TCLandLeaseEvent")

TCLandLeaseEvent.KIND = { REQUEST = 1, ANSWER = 2, STATE = 3, REMOVED = 4 }
local KIND = TCLandLeaseEvent.KIND

function TCLandLeaseEvent.emptyNew()
    return Event.new(TCLandLeaseEvent_mt)
end

function TCLandLeaseEvent.newRequest(action, farmlandId, years)
    local self = TCLandLeaseEvent.emptyNew()
    self.kind = KIND.REQUEST
    self.action, self.farmlandId, self.years = action, farmlandId, years
    return self
end

function TCLandLeaseEvent.newAnswer(action, problem)
    local self = TCLandLeaseEvent.emptyNew()
    self.kind = KIND.ANSWER
    self.action, self.problem = action, problem
    return self
end

function TCLandLeaseEvent.newState(lease)
    local self = TCLandLeaseEvent.emptyNew()
    self.kind = KIND.STATE
    self.lease = lease
    return self
end

function TCLandLeaseEvent.newRemoved(farmlandId, handsBack)
    local self = TCLandLeaseEvent.emptyNew()
    self.kind = KIND.REMOVED
    self.farmlandId, self.handsBack = farmlandId, handsBack
    return self
end

function TCLandLeaseEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.kind)
    if self.kind == KIND.REQUEST then
        streamWriteString(streamId, self.action)
        streamWriteInt32(streamId, self.farmlandId)
        streamWriteUInt8(streamId, self.years or 0)
    elseif self.kind == KIND.ANSWER then
        streamWriteString(streamId, self.action)
        streamWriteString(streamId, self.problem or "")
    elseif self.kind == KIND.STATE then
        TheContractorLandLeases.writeLease(streamId, self.lease)
    else
        streamWriteInt32(streamId, self.farmlandId)
        streamWriteBool(streamId, self.handsBack)
    end
end

function TCLandLeaseEvent:readStream(streamId, connection)
    self.kind = streamReadUInt8(streamId)
    if self.kind == KIND.REQUEST then
        self.action = streamReadString(streamId)
        self.farmlandId = streamReadInt32(streamId)
        self.years = streamReadUInt8(streamId)
    elseif self.kind == KIND.ANSWER then
        self.action = streamReadString(streamId)
        local problem = streamReadString(streamId)
        self.problem = problem ~= "" and problem or nil
    elseif self.kind == KIND.STATE then
        self.lease = TheContractorLandLeases.readLease(streamId)
    else
        self.farmlandId = streamReadInt32(streamId)
        self.handsBack = streamReadBool(streamId)
    end
    self:run(connection)
end

function TCLandLeaseEvent:run(connection)
    local leases = g_currentMission.TheContractor.LandLeases
    if self.kind == KIND.REQUEST then
        if not g_currentMission:getIsServer() then
            return
        end
        -- As vanilla checks buying land (FarmlandStateEvent).
        local player = g_currentMission:getPlayerByConnection(connection)
        local problem
        if player == nil or player.farmId == FarmlandManager.NO_OWNER_FARM_ID or
                not g_currentMission:getHasPlayerPermission("farmManager", connection, player.farmId) then
            problem = TheContractorLandLeases.PROBLEM.NO_PERMISSION
        else
            problem = leases:handleRequest(player.farmId, self.action, self.farmlandId, self.years)
        end
        if problem ~= nil then
            TCLog.info("TheContractor: refused to %s farmland %d: %s", self.action, self.farmlandId, problem)
        end
        connection:sendEvent(TCLandLeaseEvent.newAnswer(self.action, problem))
    elseif not connection:getIsServer() then
        return
    elseif self.kind == KIND.ANSWER then
        leases:onAnswer(self.action, self.problem)
    elseif self.kind == KIND.STATE then
        leases:applyLease(self.lease)
    else
        leases:applyRemoved(self.farmlandId, self.handsBack)
    end
end
