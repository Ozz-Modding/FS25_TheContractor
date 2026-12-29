-- Broadcast-only: the server's new target for a chopped silage job's bunker
-- (275, TheContractorSilage:applyChoppedTargets), once the field's done and
-- gave less than expected. Clients apply it directly: their own progress is
-- read against it. See src/events/README.md for the general event
-- conventions.

TCSilageTargetEvent = {}
local TCSilageTargetEvent_mt = Class(TCSilageTargetEvent, Event)

InitEventClass(TCSilageTargetEvent, "TCSilageTargetEvent")

function TCSilageTargetEvent.emptyNew()
    return Event.new(TCSilageTargetEvent_mt)
end

function TCSilageTargetEvent.new(farmId, jobId, targetLiters)
    local self = TCSilageTargetEvent.emptyNew()
    self.farmId = farmId
    self.jobId = jobId
    self.targetLiters = targetLiters
    return self
end

function TCSilageTargetEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.jobId)
    streamWriteFloat32(streamId, self.targetLiters)
end

function TCSilageTargetEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.jobId = streamReadInt32(streamId)
    self.targetLiters = streamReadFloat32(streamId)
    self:run(connection)
end

function TCSilageTargetEvent:run(connection)
    TheContractorSilage.applyTarget(self.farmId, self.jobId, self.targetLiters)
end
