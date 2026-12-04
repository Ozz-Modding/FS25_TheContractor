-- Client requests taking over one of its farm's hired crew's jobs where it
-- stands (200, from the Jobs tab's Job details). The server re-checks
-- (TheContractorJobs.getTakeOverProblem) and applies it with
-- TheContractorJobs:takeOverJob, in the name of the player on the other
-- end of the connection, which sends every client the job's new snapshot
-- (TCJobAllocatedEvent) - so this has no apply side of its own. Same shape
-- as TCUnallocateJobEvent. See src/events/README.md for the general event
-- conventions.

TCTakeOverJobEvent = {}
local TCTakeOverJobEvent_mt = Class(TCTakeOverJobEvent, Event)

InitEventClass(TCTakeOverJobEvent, "TCTakeOverJobEvent")

function TCTakeOverJobEvent.emptyNew()
    return Event.new(TCTakeOverJobEvent_mt)
end

function TCTakeOverJobEvent.new(farmId, jobId)
    local self = TCTakeOverJobEvent.emptyNew()
    self.farmId = farmId
    self.jobId = jobId
    return self
end

function TCTakeOverJobEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.jobId)
end

function TCTakeOverJobEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.jobId = streamReadInt32(streamId)
    self:run(connection)
end

function TCTakeOverJobEvent:run(connection)
    if g_currentMission:getIsServer() then
        g_currentMission.TheContractor.Jobs:takeOverJob(self.farmId, self.jobId,
            TheContractorAllocation.getConnectionPlayerName(connection))
    end
end
