-- Client asks to place (or replace) one of its farm's bale adverts (233),
-- or with baleCount 0 to withdraw it. The server validates (canPlace) and
-- applies, which broadcasts the result in TCBaleAdvertStateEvent. See
-- src/events/README.md, and TCCreateCompanyEvent.lua for the shape.

TCBaleAdvertEvent = {}
local TCBaleAdvertEvent_mt = Class(TCBaleAdvertEvent, Event)

InitEventClass(TCBaleAdvertEvent, "TCBaleAdvertEvent")

function TCBaleAdvertEvent.emptyNew()
    return Event.new(TCBaleAdvertEvent_mt)
end

function TCBaleAdvertEvent.new(farmId, fillTypeName, baleCount, durationPeriods)
    local self = TCBaleAdvertEvent.emptyNew()
    self.farmId = farmId
    self.fillTypeName = fillTypeName
    self.baleCount = baleCount
    self.durationPeriods = durationPeriods
    return self
end

function TCBaleAdvertEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteString(streamId, self.fillTypeName)
    streamWriteInt32(streamId, self.baleCount)
    streamWriteInt32(streamId, self.durationPeriods)
end

function TCBaleAdvertEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.fillTypeName = streamReadString(streamId)
    self.baleCount = streamReadInt32(streamId)
    self.durationPeriods = streamReadInt32(streamId)
    self:run(connection)
end

function TCBaleAdvertEvent:run(connection)
    if not g_currentMission:getIsServer() then
        return
    end
    local adverts = g_currentMission.TheContractor.BaleAdverts
    if self.baleCount <= 0 then
        adverts:withdraw(self.farmId, self.fillTypeName)
        return
    end
    local ok, problem = adverts:canPlace(self.farmId, self.fillTypeName, self.baleCount, self.durationPeriods)
    if ok then
        adverts:place(self.farmId, self.fillTypeName, self.baleCount, self.durationPeriods)
    else
        TCLog.info("TheContractor: farm %d's %s bale advert refused: %s", self.farmId, self.fillTypeName,
            tostring(problem))
    end
end
