-- 279: buying bales from farmers (TheContractorBaleSales).
--   REQUEST  client to server: a player buys so many bales of a lot, for the
--            farm they're on. The price is the server's to work out.
--   ANSWER   server to the asker: the problem, or none (done).
--   STATE    server to all: the lots and collections as they stand.

TCBaleSalesEvent = {}
local TCBaleSalesEvent_mt = Class(TCBaleSalesEvent, Event)

InitEventClass(TCBaleSalesEvent, "TCBaleSalesEvent")

TCBaleSalesEvent.KIND = { REQUEST = 1, ANSWER = 2, STATE = 3 }
local KIND = TCBaleSalesEvent.KIND

function TCBaleSalesEvent.emptyNew()
    return Event.new(TCBaleSalesEvent_mt)
end

function TCBaleSalesEvent.newRequest(lotId, baleCount)
    local self = TCBaleSalesEvent.emptyNew()
    self.kind = KIND.REQUEST
    self.lotId, self.baleCount = lotId, baleCount
    return self
end

function TCBaleSalesEvent.newAnswer(problem)
    local self = TCBaleSalesEvent.emptyNew()
    self.kind = KIND.ANSWER
    self.problem = problem
    return self
end

function TCBaleSalesEvent.newState()
    local self = TCBaleSalesEvent.emptyNew()
    self.kind = KIND.STATE
    return self
end

function TCBaleSalesEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.kind)
    if self.kind == KIND.REQUEST then
        streamWriteInt32(streamId, self.lotId)
        streamWriteInt32(streamId, self.baleCount)
    elseif self.kind == KIND.ANSWER then
        streamWriteString(streamId, self.problem or "")
    else
        g_currentMission.TheContractor.BaleSales:writeStream(streamId)
    end
end

function TCBaleSalesEvent:readStream(streamId, connection)
    self.kind = streamReadUInt8(streamId)
    if self.kind == KIND.REQUEST then
        self.lotId = streamReadInt32(streamId)
        self.baleCount = streamReadInt32(streamId)
    elseif self.kind == KIND.ANSWER then
        local problem = streamReadString(streamId)
        self.problem = problem ~= "" and problem or nil
    else
        g_currentMission.TheContractor.BaleSales:readStream(streamId)
    end
    self:run(connection)
end

function TCBaleSalesEvent:run(connection)
    if self.kind == KIND.REQUEST then
        if not g_currentMission:getIsServer() then
            return
        end
        -- As vanilla checks buying from the shop.
        local player = g_currentMission:getPlayerByConnection(connection)
        local problem
        if player == nil or not g_currentMission:getHasPlayerPermission("buyVehicle", connection, player.farmId) then
            problem = TheContractorBaleSales.PROBLEM.PERMISSION
        else
            problem = g_currentMission.TheContractor.BaleSales:requestBuy(player.farmId, self.lotId, self.baleCount)
        end
        connection:sendEvent(TCBaleSalesEvent.newAnswer(problem))
    elseif self.kind == KIND.ANSWER and connection:getIsServer() then
        TheContractorBaleSales.onAnswer(self.problem)
    end
end
