-- Server tells every machine one of a farm's bale adverts (233) as it now
-- stands: placed, shrunk by an accepted reply, or (baleCount 0) gone,
-- withdrawn or run out. Only ever sent by TheContractorBaleAdverts.

TCBaleAdvertStateEvent = {}
local TCBaleAdvertStateEvent_mt = Class(TCBaleAdvertStateEvent, Event)

InitEventClass(TCBaleAdvertStateEvent, "TCBaleAdvertStateEvent")

function TCBaleAdvertStateEvent.emptyNew()
    return Event.new(TCBaleAdvertStateEvent_mt)
end

function TCBaleAdvertStateEvent.new(farmId, fillTypeName, baleCount, endPeriodIndex)
    local self = TCBaleAdvertStateEvent.emptyNew()
    self.farmId = farmId
    self.fillTypeName = fillTypeName
    self.baleCount = baleCount
    self.endPeriodIndex = endPeriodIndex
    return self
end

function TCBaleAdvertStateEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteString(streamId, self.fillTypeName)
    streamWriteInt32(streamId, self.baleCount)
    streamWriteInt32(streamId, self.endPeriodIndex)
end

function TCBaleAdvertStateEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.fillTypeName = streamReadString(streamId)
    self.baleCount = streamReadInt32(streamId)
    self.endPeriodIndex = streamReadInt32(streamId)
    self:run(connection)
end

function TCBaleAdvertStateEvent:run(connection)
    g_currentMission.TheContractor.BaleAdverts:applyAdvert(self.farmId, self.fillTypeName, self.baleCount,
        self.endPeriodIndex)
end
