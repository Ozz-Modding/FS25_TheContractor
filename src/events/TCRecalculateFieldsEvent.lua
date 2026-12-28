-- 265: recalculating a farmland's fields (TheContractorFields).
--   REQUEST  client to server: a farm manager asks for a farmland. Whose
--            farm it's for is the server's to work out.
--   ANSWER   server to the asker, once the ground's been read: the problem,
--            or what came of it.
--   STATE    server to all: what's changed of a farmland's fields, each its
--            new outline, or none (the map's own again, or an extra field
--            that's gone, 266).

TCRecalculateFieldsEvent = {}
local TCRecalculateFieldsEvent_mt = Class(TCRecalculateFieldsEvent, Event)

InitEventClass(TCRecalculateFieldsEvent, "TCRecalculateFieldsEvent")

TCRecalculateFieldsEvent.KIND = { REQUEST = 1, ANSWER = 2, STATE = 3 }
local KIND = TCRecalculateFieldsEvent.KIND

function TCRecalculateFieldsEvent.emptyNew()
    return Event.new(TCRecalculateFieldsEvent_mt)
end

function TCRecalculateFieldsEvent.newRequest(farmlandId)
    local self = TCRecalculateFieldsEvent.emptyNew()
    self.kind = KIND.REQUEST
    self.farmlandId = farmlandId
    return self
end

-- answer: { farmlandId, problem } or { farmlandId, result, beforeHa, afterHa,
-- fields = { { fieldId, areaHa } } }.
function TCRecalculateFieldsEvent.newAnswer(answer)
    local self = TCRecalculateFieldsEvent.emptyNew()
    self.kind = KIND.ANSWER
    self.farmlandId, self.answer = answer.farmlandId, answer
    return self
end

function TCRecalculateFieldsEvent.newState(farmlandId, changes)
    local self = TCRecalculateFieldsEvent.emptyNew()
    self.kind = KIND.STATE
    self.farmlandId, self.changes = farmlandId, changes
    return self
end

function TCRecalculateFieldsEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.kind)
    streamWriteInt32(streamId, self.farmlandId)
    if self.kind == KIND.ANSWER then
        local answer = self.answer
        streamWriteString(streamId, answer.problem or "")
        if answer.problem == nil then
            streamWriteString(streamId, answer.result)
            streamWriteFloat32(streamId, answer.beforeHa or 0)
            streamWriteFloat32(streamId, answer.afterHa or 0)
            streamWriteUInt16(streamId, #(answer.fields or {}))
            for _, field in ipairs(answer.fields or {}) do
                streamWriteInt32(streamId, field.fieldId)
                streamWriteFloat32(streamId, field.areaHa)
            end
        end
    elseif self.kind == KIND.STATE then
        streamWriteUInt16(streamId, #self.changes)
        for _, change in ipairs(self.changes) do
            streamWriteInt32(streamId, change.fieldId)
            if streamWriteBool(streamId, change.points ~= nil) then
                TheContractorFields.writePoints(streamId, change.points)
            end
        end
    end
end

function TCRecalculateFieldsEvent:readStream(streamId, connection)
    self.kind = streamReadUInt8(streamId)
    self.farmlandId = streamReadInt32(streamId)
    if self.kind == KIND.ANSWER then
        local problem = streamReadString(streamId)
        self.answer = { farmlandId = self.farmlandId }
        if problem ~= "" then
            self.answer.problem = problem
        else
            self.answer.result = streamReadString(streamId)
            self.answer.beforeHa = streamReadFloat32(streamId)
            self.answer.afterHa = streamReadFloat32(streamId)
            self.answer.fields = {}
            for i = 1, streamReadUInt16(streamId) do
                local fieldId = streamReadInt32(streamId)
                self.answer.fields[i] = { fieldId = fieldId, areaHa = streamReadFloat32(streamId) }
            end
        end
    elseif self.kind == KIND.STATE then
        self.changes = {}
        for i = 1, streamReadUInt16(streamId) do
            local change = { fieldId = streamReadInt32(streamId) }
            if streamReadBool(streamId) then
                change.points = TheContractorFields.readPoints(streamId)
            end
            self.changes[i] = change
        end
    end
    self:run(connection)
end

function TCRecalculateFieldsEvent:run(connection)
    local fields = g_currentMission.TheContractor.Fields
    if self.kind == KIND.REQUEST then
        if not g_currentMission:getIsServer() then
            return
        end
        -- As TCLandLeaseEvent checks a lease's.
        local player = g_currentMission:getPlayerByConnection(connection)
        local problem
        if player == nil or player.farmId == FarmlandManager.NO_OWNER_FARM_ID or
                not g_currentMission:getHasPlayerPermission("farmManager", connection, player.farmId) then
            problem = TheContractorFields.PROBLEM.NO_PERMISSION
        else
            problem = fields:startRequest(player.farmId, self.farmlandId, connection)
        end
        if problem ~= nil then
            TCLog.info("TheContractor: refused to recalculate farmland %d's fields: %s", self.farmlandId, problem)
            fields:sendAnswer(connection, { farmlandId = self.farmlandId, problem = problem })
        end
    elseif not connection:getIsServer() then
        return
    elseif self.kind == KIND.ANSWER then
        fields:onAnswer(self.answer)
    else
        fields:applyChanges(self.changes)
    end
end
