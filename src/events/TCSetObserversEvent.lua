-- Client requests a new list of observers (216) for one of its farm's
-- allocated jobs whose work hasn't started (from the Jobs tab's Job
-- details). The server re-checks and applies it with
-- TheContractorObservers.setObservers, which sends every client the job's
-- new snapshot (TCJobAllocatedEvent) - so this has no apply side of its
-- own. See src/events/README.md for the general event conventions.

TCSetObserversEvent = {}
local TCSetObserversEvent_mt = Class(TCSetObserversEvent, Event)

InitEventClass(TCSetObserversEvent, "TCSetObserversEvent")

function TCSetObserversEvent.emptyNew()
    return Event.new(TCSetObserversEvent_mt)
end

function TCSetObserversEvent.new(farmId, jobId, observerIds)
    local self = TCSetObserversEvent.emptyNew()
    self.farmId = farmId
    self.jobId = jobId
    self.observerIds = observerIds or {}
    return self
end

function TCSetObserversEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.jobId)
    streamWriteString(streamId, TheContractorJobs.encodeIdList(self.observerIds))
end

function TCSetObserversEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.jobId = streamReadInt32(streamId)
    self.observerIds = TheContractorJobs.decodeIdList(streamReadString(streamId))
    self:run(connection)
end

function TCSetObserversEvent:run(connection)
    if g_currentMission:getIsServer() then
        TheContractorObservers.setObservers(self.farmId, self.jobId, self.observerIds)
    end
end
