-- Client asks for its farm's free machines to be parked in one slot (the
-- zone set-up dialog's Park now). The server checks the slot's the farm's
-- and starts the run (TheContractorParking:parkSlot); vehicle positions
-- replicate by themselves and the farm hears how it went through
-- TCParkingNoticeEvent, so there's no apply side. The asker alone is told to
-- step out of the slot if someone's in the way. See src/events/README.md.

TCParkSlotEvent = {}
local TCParkSlotEvent_mt = Class(TCParkSlotEvent, Event)

InitEventClass(TCParkSlotEvent, "TCParkSlotEvent")

function TCParkSlotEvent.emptyNew()
    return Event.new(TCParkSlotEvent_mt)
end

function TCParkSlotEvent.new(slotId, farmId)
    local self = TCParkSlotEvent.emptyNew()
    self.slotId, self.farmId = slotId, farmId
    return self
end

function TCParkSlotEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.slotId)
    streamWriteInt32(streamId, self.farmId)
end

function TCParkSlotEvent:readStream(streamId, connection)
    self.slotId = streamReadInt32(streamId)
    self.farmId = streamReadInt32(streamId)
    self:run(connection)
end

function TCParkSlotEvent:run(connection)
    if not g_currentMission:getIsServer() then
        return
    end
    g_currentMission.TheContractor.Parking:parkSlot(self.farmId, NetworkUtil.getObject(self.slotId), connection)
end
