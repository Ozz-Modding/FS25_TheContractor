-- Broadcast-only (215): a growth step moved a hired worker's progress
-- towards their next points (TheContractorStaff:growWorker), and the
-- server sends every growable stat's progress as the whole percent players
-- see (TheContractorStaff.writeGrowthProgress). A whole point going up is
-- TCWorkerGrewEvent's. See src/events/README.md for the general event
-- conventions.

TCWorkerProgressEvent = {}
local TCWorkerProgressEvent_mt = Class(TCWorkerProgressEvent, Event)

InitEventClass(TCWorkerProgressEvent, "TCWorkerProgressEvent")

function TCWorkerProgressEvent.emptyNew()
    return Event.new(TCWorkerProgressEvent_mt)
end

function TCWorkerProgressEvent.new(farmId, worker)
    local self = TCWorkerProgressEvent.emptyNew()
    self.farmId = farmId
    self.worker = worker
    return self
end

function TCWorkerProgressEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.worker.id)
    TheContractorStaff.writeGrowthProgress(streamId, self.worker)
end

function TCWorkerProgressEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.workerId = streamReadInt32(streamId)
    self.progress = TheContractorStaff.readGrowthProgress(streamId)
    self:run(connection)
end

function TCWorkerProgressEvent:run(connection)
    local worker = g_currentMission.TheContractor.Staff:getWorker(self.farmId, self.workerId)
    if worker ~= nil then
        TheContractorStaff.applyGrowthProgress(worker, self.progress)
    end
end
