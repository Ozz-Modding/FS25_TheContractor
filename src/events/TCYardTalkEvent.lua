-- A player talks to one of their staff on a spot or a farmer in their yard
-- (130), asks the farmer for work or takes on their favour or offer: client
-- -> server as a request, the server's answer back to that client alone (as
-- 171's TCShowTalkEvent). The server checks everything again
-- (YardTalk:handleRequest); what a chat changes reaches every machine in
-- the usual events (morale, a relationship, the job). The host's own
-- requests never come through here (TCYardTalkWorld.request calls the
-- server directly).

TCYardTalkEvent = {}
local TCYardTalkEvent_mt = Class(TCYardTalkEvent, Event)

InitEventClass(TCYardTalkEvent, "TCYardTalkEvent")

function TCYardTalkEvent.emptyNew()
    return Event.new(TCYardTalkEvent_mt)
end

-- Client to server. request: a TCYardTalk.REQUEST; personId: the member of
-- staff or the farmer; jobId: the job taken on (ACCEPT, else 0); token: the
-- client's, sent back with the answer.
function TCYardTalkEvent.newRequest(farmId, request, personId, jobId, token)
    local self = TCYardTalkEvent.emptyNew()
    self.isAnswer = false
    self.farmId = farmId
    self.request = request
    self.personId = personId or 0
    self.jobId = jobId or 0
    self.token = token or 0
    return self
end

-- Server to that client: a TCYardTalk.ANSWER and its value.
function TCYardTalkEvent.newAnswer(request, token, answer, value)
    local self = TCYardTalkEvent.emptyNew()
    self.isAnswer = true
    self.request = request
    self.token = token or 0
    self.answer = answer
    self.value = value or 0
    return self
end

function TCYardTalkEvent:writeStream(streamId, connection)
    streamWriteBool(streamId, self.isAnswer)
    streamWriteUInt8(streamId, self.request)
    streamWriteInt32(streamId, self.token)
    if self.isAnswer then
        streamWriteUInt8(streamId, self.answer)
        streamWriteInt32(streamId, self.value)
    else
        streamWriteInt32(streamId, self.farmId)
        streamWriteInt32(streamId, self.personId)
        streamWriteInt32(streamId, self.jobId)
    end
end

function TCYardTalkEvent:readStream(streamId, connection)
    self.isAnswer = streamReadBool(streamId)
    self.request = streamReadUInt8(streamId)
    self.token = streamReadInt32(streamId)
    if self.isAnswer then
        self.answer = streamReadUInt8(streamId)
        self.value = streamReadInt32(streamId)
    else
        self.farmId = streamReadInt32(streamId)
        self.personId = streamReadInt32(streamId)
        self.jobId = streamReadInt32(streamId)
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

function TCYardTalkEvent:run(connection)
    if self.isAnswer then
        if connection:getIsServer() and TCYardTalkWorld ~= nil then
            TCYardTalkWorld.onAnswer(self.request, self.token, self.answer, self.value)
        end
        return
    end
    local tc = g_currentMission.TheContractor
    if connection:getIsServer() or tc == nil or tc.YardTalk == nil then
        return
    end
    -- A player talks for their own farm only.
    if getConnectionFarmId(connection) ~= self.farmId then
        return
    end
    local playerName = TheContractorAllocation ~= nil and TheContractorAllocation.getConnectionPlayerName(connection) or
        nil
    local answer, value = tc.YardTalk:handleRequest(self.farmId, self.request,
        self.personId > 0 and self.personId or nil, { jobId = self.jobId > 0 and self.jobId or nil,
            playerName = playerName })
    connection:sendEvent(TCYardTalkEvent.newAnswer(self.request, self.token, answer, value))
end
