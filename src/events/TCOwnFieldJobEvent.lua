-- 203: a job on the farm's own field (TCOwnFieldJobs), made or taken back.
--   REQUEST  client -> server: make one (CREATE: field, type, a sow job's
--            crop, start, deadline, 204's price if it's posted as it's made,
--            a harvest's silo as its object id), take
--            one back (REMOVE: job id), or (204) post one (POST: job id,
--            price) or withdraw its post (WITHDRAW: job id), or (212) call
--            off a taken post (CALL_OFF) or hand a contractor's copy back
--            (HAND_BACK: the contractor's own job id), with the
--            client's token. The server checks it again for the player's
--            own farm and answers that client alone. The job itself goes
--            out as TCJobCreatedEvent / TCJobRemovedEvent.
--   ANSWER   server -> that client: the problem key ("" for done) and the
--            job's id, kept under the token for the menu.
-- The host never comes through here (TCOwnFieldJobs.request answers it).

TCOwnFieldJobEvent = {}
local TCOwnFieldJobEvent_mt = Class(TCOwnFieldJobEvent, Event)

InitEventClass(TCOwnFieldJobEvent, "TCOwnFieldJobEvent")

TCOwnFieldJobEvent.TYPE = {
    REQUEST = 1,
    ANSWER = 2,
}

function TCOwnFieldJobEvent.emptyNew()
    return Event.new(TCOwnFieldJobEvent_mt)
end

function TCOwnFieldJobEvent.newRequest(request, token)
    local self = TCOwnFieldJobEvent.emptyNew()
    self.type = TCOwnFieldJobEvent.TYPE.REQUEST
    self.request = request
    self.token = token or 0
    return self
end

function TCOwnFieldJobEvent.newAnswer(token, problem, jobId)
    local self = TCOwnFieldJobEvent.emptyNew()
    self.type = TCOwnFieldJobEvent.TYPE.ANSWER
    self.token = token or 0
    self.problem = problem
    self.jobId = jobId
    return self
end

function TCOwnFieldJobEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.type)
    streamWriteInt32(streamId, self.token)
    if self.type == TCOwnFieldJobEvent.TYPE.REQUEST then
        local request = self.request
        streamWriteUInt8(streamId, request.kind)
        streamWriteInt32(streamId, request.farmId)
        streamWriteInt32(streamId, request.fieldId or 0)
        streamWriteString(streamId, request.jobType or "")
        streamWriteString(streamId, request.fruitTypeName or "")
        streamWriteInt32(streamId, request.deadlineDay or -1)
        streamWriteInt32(streamId, request.jobId or 0)
        streamWriteInt32(streamId, request.pricePercent or 0)
        streamWriteInt32(streamId, request.startDay or -1)
        streamWriteInt32(streamId, request.siloObjectId or 0)
    else
        streamWriteString(streamId, self.problem or "")
        streamWriteInt32(streamId, self.jobId or 0)
    end
end

function TCOwnFieldJobEvent:readStream(streamId, connection)
    self.type = streamReadUInt8(streamId)
    self.token = streamReadInt32(streamId)
    if self.type == TCOwnFieldJobEvent.TYPE.REQUEST then
        local request = {}
        request.kind = streamReadUInt8(streamId)
        request.farmId = streamReadInt32(streamId)
        request.fieldId = streamReadInt32(streamId)
        local jobType = streamReadString(streamId)
        request.jobType = jobType ~= "" and jobType or nil
        local fruitTypeName = streamReadString(streamId)
        request.fruitTypeName = fruitTypeName ~= "" and fruitTypeName or nil
        local deadlineDay = streamReadInt32(streamId)
        request.deadlineDay = deadlineDay >= 0 and deadlineDay or nil
        request.jobId = streamReadInt32(streamId)
        local pricePercent = streamReadInt32(streamId)
        request.pricePercent = pricePercent ~= 0 and pricePercent or nil
        local startDay = streamReadInt32(streamId)
        request.startDay = startDay >= 0 and startDay or nil
        local siloObjectId = streamReadInt32(streamId)
        request.siloObjectId = siloObjectId ~= 0 and siloObjectId or nil
        self.request = request
    else
        local problem = streamReadString(streamId)
        self.problem = problem ~= "" and problem or nil
        local jobId = streamReadInt32(streamId)
        self.jobId = jobId ~= 0 and jobId or nil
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

function TCOwnFieldJobEvent:run(connection)
    if self.type == TCOwnFieldJobEvent.TYPE.REQUEST then
        if connection:getIsServer() then
            return
        end
        local problem, jobId = "tc_ownJob_problemNotNow", nil
        -- A player asks for their own farm only.
        if getConnectionFarmId(connection) == self.request.farmId then
            problem, jobId = TCOwnFieldJobs.handleRequest(self.request)
        end
        connection:sendEvent(TCOwnFieldJobEvent.newAnswer(self.token, problem, jobId))
        return
    end
    if connection:getIsServer() then
        TCOwnFieldJobs.onAnswer(self.token, self.problem, self.jobId)
    end
end
