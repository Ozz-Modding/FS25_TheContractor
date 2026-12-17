-- Broadcast-only (222): a roadside verge job's section is cut, as the
-- server measured it (TheContractorRoadsideVerges.getJobCompletion).
-- Clients mark it done, so the map fades its line. See src/events/README.md
-- for the general event conventions.

TCVergeSectionEvent = {}
local TCVergeSectionEvent_mt = Class(TCVergeSectionEvent, Event)

InitEventClass(TCVergeSectionEvent, "TCVergeSectionEvent")

function TCVergeSectionEvent.emptyNew()
    return Event.new(TCVergeSectionEvent_mt)
end

function TCVergeSectionEvent.new(farmId, jobId, sectionIndex)
    local self = TCVergeSectionEvent.emptyNew()
    self.farmId = farmId
    self.jobId = jobId
    self.sectionIndex = sectionIndex
    return self
end

function TCVergeSectionEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.jobId)
    streamWriteUInt16(streamId, self.sectionIndex)
end

function TCVergeSectionEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.jobId = streamReadInt32(streamId)
    self.sectionIndex = streamReadUInt16(streamId)
    self:run(connection)
end

function TCVergeSectionEvent:run(connection)
    TheContractorRoadsideVerges.applySectionDone(self.farmId, self.jobId, self.sectionIndex)
end
