-- Broadcast-only (271, 272): a transport job's machines as they come out and
-- as each is delivered: their network object ids, where they stood and which
-- are done. 273: or its pallets of building materials. See src/events/README.md.

TCTransportEvent = {}
local TCTransportEvent_mt = Class(TCTransportEvent, Event)

InitEventClass(TCTransportEvent, "TCTransportEvent")

function TCTransportEvent.emptyNew()
    return Event.new(TCTransportEvent_mt)
end

function TCTransportEvent.new(farmId, jobId, transport)
    local self = TCTransportEvent.emptyNew()
    self.farmId = farmId
    self.jobId = jobId
    self.state = transport
    return self
end

function TCTransportEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.jobId)
    streamWriteInt32(streamId, self.state.vehicleId or 0)
    streamWriteInt32(streamId, self.state.oldVehicleId or 0)
    streamWriteBool(streamId, self.state.newDone == true)
    streamWriteBool(streamId, self.state.oldDone == true)
    for _, name in ipairs(TheContractorTransport.STATE_FLOATS) do
        streamWriteFloat32(streamId, self.state[name] or 0)
    end
    if streamWriteBool(streamId, TheContractorTransport.isMaterials(self.state)) then
        TheContractorMaterials.writePallets(streamId, self.state.pallets)
    end
end

function TCTransportEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.jobId = streamReadInt32(streamId)
    self.state = {
        vehicleId = streamReadInt32(streamId),
        oldVehicleId = streamReadInt32(streamId),
        newDone = streamReadBool(streamId),
        oldDone = streamReadBool(streamId),
    }
    for _, name in ipairs(TheContractorTransport.STATE_FLOATS) do
        self.state[name] = streamReadFloat32(streamId)
    end
    if streamReadBool(streamId) then
        self.state.pallets = TheContractorMaterials.readPallets(streamId)
    end
    self:run(connection)
end

function TCTransportEvent:run(connection)
    g_currentMission.TheContractor.Transport:applyState(self.farmId, self.jobId, self.state)
end
