-- Broadcast-only (237): a farmer's pallets are out in their yard, by their
-- network object ids, with the load they came with, so every machine keeps
-- them off its lists of the farm's vehicles
-- (TheContractorRepairContracts.isContractVehicle) and shows the load. See
-- src/events/README.md.

TCYardPalletsEvent = {}
local TCYardPalletsEvent_mt = Class(TCYardPalletsEvent, Event)

InitEventClass(TCYardPalletsEvent, "TCYardPalletsEvent")

function TCYardPalletsEvent.emptyNew()
    return Event.new(TCYardPalletsEvent_mt)
end

function TCYardPalletsEvent.new(farmId, jobId, vehicleIds, liters, count)
    local self = TCYardPalletsEvent.emptyNew()
    self.farmId = farmId
    self.jobId = jobId
    self.vehicleIds = vehicleIds
    self.liters = liters
    self.count = count
    return self
end

function TCYardPalletsEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.jobId)
    TheContractorYardPallets.writeVehicleIds(streamId, self.vehicleIds)
    streamWriteFloat32(streamId, self.liters or 0)
    streamWriteInt32(streamId, self.count or 0)
end

function TCYardPalletsEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.jobId = streamReadInt32(streamId)
    self.vehicleIds = TheContractorYardPallets.readVehicleIds(streamId)
    self.liters = streamReadFloat32(streamId)
    self.count = streamReadInt32(streamId)
    self:run(connection)
end

function TCYardPalletsEvent:run(connection)
    g_currentMission.TheContractor.YardPallets:applyPallets(self.farmId, self.jobId, self.vehicleIds, self.liters,
        self.count)
end
