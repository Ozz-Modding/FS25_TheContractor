-- A player at a dealer's stand at the show (194) buys its tractor: client
-- -> server as a request (the stand's index), the server's answer back to
-- that client alone (as TCBreederBuyEvent's). The server checks everything
-- again (ShowDealers:handleBuy, with the player's connection for vanilla's
-- buyVehicle permission); the sale reaches every machine in
-- TCShowDealersEvent. The server's own player never comes through here
-- (TCShowDealerWorld.request calls it directly). On hire purchase (196)
-- the request carries the terms picked, as indices only: the server works
-- the amounts out from the stand's price.

TCShowDealerBuyEvent = {}
local TCShowDealerBuyEvent_mt = Class(TCShowDealerBuyEvent, Event)

InitEventClass(TCShowDealerBuyEvent, "TCShowDealerBuyEvent")

function TCShowDealerBuyEvent.emptyNew()
    return Event.new(TCShowDealerBuyEvent_mt)
end

-- Client to server. index: the stand's; token: the client's, sent back;
-- finance: nil, or hire purchase's { deposit, years, plan } (indices of
-- TCShowDealers.FINANCE's).
function TCShowDealerBuyEvent.newRequest(farmId, index, token, finance)
    local self = TCShowDealerBuyEvent.emptyNew()
    self.isAnswer = false
    self.farmId = farmId
    self.index = index
    self.token = token or 0
    self.finance = finance
    return self
end

-- Server to that client: a TCShowDealers.ANSWER and what was paid.
function TCShowDealerBuyEvent.newAnswer(token, answer, value)
    local self = TCShowDealerBuyEvent.emptyNew()
    self.isAnswer = true
    self.token = token or 0
    self.answer = answer
    self.value = value or 0
    return self
end

function TCShowDealerBuyEvent:writeStream(streamId, connection)
    streamWriteBool(streamId, self.isAnswer)
    streamWriteInt32(streamId, self.token)
    if self.isAnswer then
        streamWriteUInt8(streamId, self.answer)
        streamWriteInt32(streamId, self.value)
    else
        streamWriteInt32(streamId, self.farmId)
        streamWriteUInt8(streamId, self.index or 0)
        streamWriteBool(streamId, self.finance ~= nil)
        if self.finance ~= nil then
            streamWriteUInt8(streamId, self.finance.deposit or 0)
            streamWriteUInt8(streamId, self.finance.years or 0)
            streamWriteUInt8(streamId, self.finance.plan or 0)
        end
    end
end

function TCShowDealerBuyEvent:readStream(streamId, connection)
    self.isAnswer = streamReadBool(streamId)
    self.token = streamReadInt32(streamId)
    if self.isAnswer then
        self.answer = streamReadUInt8(streamId)
        self.value = streamReadInt32(streamId)
    else
        self.farmId = streamReadInt32(streamId)
        self.index = streamReadUInt8(streamId)
        if streamReadBool(streamId) then
            self.finance = {
                deposit = streamReadUInt8(streamId),
                years = streamReadUInt8(streamId),
                plan = streamReadUInt8(streamId),
            }
        end
    end
    self:run(connection)
end

-- The farm a request's player is on.
local function getConnectionFarmId(connection)
    local player = g_currentMission.connectionsToPlayer ~= nil and g_currentMission.connectionsToPlayer[connection] or
        nil
    if player ~= nil then
        return player.farmId
    end
    return g_currentMission:getFarmId()
end

function TCShowDealerBuyEvent:run(connection)
    if self.isAnswer then
        if connection:getIsServer() and TCShowDealerWorld ~= nil then
            TCShowDealerWorld.onAnswer(self.token, self.answer, self.value)
        end
        return
    end
    local tc = g_currentMission.TheContractor
    if connection:getIsServer() or tc == nil or tc.ShowDealers == nil then
        return
    end
    -- A player buys for their own farm only.
    if getConnectionFarmId(connection) ~= self.farmId then
        return
    end
    local answer, value = tc.ShowDealers:handleBuy(self.farmId, self.index, connection, self.finance)
    connection:sendEvent(TCShowDealerBuyEvent.newAnswer(self.token, answer, value))
end
