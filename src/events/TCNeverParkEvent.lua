-- Client asks for one of its farm's machines to be left out of Park all and
-- Park now, or put back in (267, TCParkingDialog). The server
-- checks the machine's the farm's, applies it and broadcasts the result
-- (TheContractorParking:setNeverPark). See src/events/README.md for the
-- general event conventions.

TCNeverParkEvent = {}
local TCNeverParkEvent_mt = Class(TCNeverParkEvent, Event)

InitEventClass(TCNeverParkEvent, "TCNeverParkEvent")

function TCNeverParkEvent.emptyNew()
    return Event.new(TCNeverParkEvent_mt)
end

function TCNeverParkEvent.new(farmId, vehicleId, isNeverPark)
    local self = TCNeverParkEvent.emptyNew()
    self.farmId = farmId
    self.vehicleId = vehicleId
    self.isNeverPark = isNeverPark
    return self
end

function TCNeverParkEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.vehicleId)
    streamWriteBool(streamId, self.isNeverPark)
end

function TCNeverParkEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.vehicleId = streamReadInt32(streamId)
    self.isNeverPark = streamReadBool(streamId)
    self:run(connection)
end

function TCNeverParkEvent:run(connection)
    local parking = g_currentMission.TheContractor.Parking
    if g_currentMission:getIsServer() then
        parking:setNeverPark(self.farmId, self.vehicleId, self.isNeverPark)
    else
        parking:applyNeverPark(self.farmId, self.vehicleId, self.isNeverPark)
    end
end
