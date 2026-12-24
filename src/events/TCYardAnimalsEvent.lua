-- Broadcast-only (254): how a farmer's animals to sell stand: their trailer
-- (its network object id, 0 while it isn't out), how many it holds, the spot
-- it came out on (where it goes back to) and whether they're sold. Sent as
-- the trailer comes out and as they're sold. See src/events/README.md.

TCYardAnimalsEvent = {}
local TCYardAnimalsEvent_mt = Class(TCYardAnimalsEvent, Event)

InitEventClass(TCYardAnimalsEvent, "TCYardAnimalsEvent")

function TCYardAnimalsEvent.emptyNew()
    return Event.new(TCYardAnimalsEvent_mt)
end

function TCYardAnimalsEvent.new(farmId, jobId, animals)
    local self = TCYardAnimalsEvent.emptyNew()
    self.farmId = farmId
    self.jobId = jobId
    self.state = { trailerVehicleId = animals.trailerVehicleId, count = animals.count, x = animals.x, z = animals.z,
        rotY = animals.rotY, sold = animals.sold }
    return self
end

function TCYardAnimalsEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.jobId)
    streamWriteInt32(streamId, self.state.trailerVehicleId or 0)
    streamWriteInt32(streamId, self.state.count or 0)
    streamWriteFloat32(streamId, self.state.x or 0)
    streamWriteFloat32(streamId, self.state.z or 0)
    streamWriteFloat32(streamId, self.state.rotY or 0)
    streamWriteBool(streamId, self.state.sold == true)
end

function TCYardAnimalsEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.jobId = streamReadInt32(streamId)
    self.state = {
        trailerVehicleId = streamReadInt32(streamId),
        count = streamReadInt32(streamId),
        x = streamReadFloat32(streamId),
        z = streamReadFloat32(streamId),
        rotY = streamReadFloat32(streamId),
        sold = streamReadBool(streamId),
    }
    self:run(connection)
end

function TCYardAnimalsEvent:run(connection)
    g_currentMission.TheContractor.YardAnimals:applyState(self.farmId, self.jobId, self.state)
end
