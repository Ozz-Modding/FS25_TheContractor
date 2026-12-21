-- Server tells every machine one of a farm's bale supply agreements (236)
-- as it now stands (made, a delivery out or settled), or that it's gone
-- (removed: ended or called off). Only ever sent by TheContractorBaleSupply.

TCBaleSupplyStateEvent = {}
local TCBaleSupplyStateEvent_mt = Class(TCBaleSupplyStateEvent, Event)

InitEventClass(TCBaleSupplyStateEvent, "TCBaleSupplyStateEvent")

function TCBaleSupplyStateEvent.emptyNew()
    return Event.new(TCBaleSupplyStateEvent_mt)
end

function TCBaleSupplyStateEvent.new(agreement, removed)
    local self = TCBaleSupplyStateEvent.emptyNew()
    self.agreement = agreement
    self.removed = removed == true
    return self
end

function TCBaleSupplyStateEvent:writeStream(streamId, connection)
    streamWriteBool(streamId, self.removed)
    TheContractorBaleSupply.writeAgreement(streamId, self.agreement)
end

function TCBaleSupplyStateEvent:readStream(streamId, connection)
    self.removed = streamReadBool(streamId)
    self.agreement = TheContractorBaleSupply.readAgreement(streamId)
    self:run(connection)
end

function TCBaleSupplyStateEvent:run(connection)
    local supply = g_currentMission.TheContractor.BaleSupply
    if self.removed then
        supply:removeAgreement(self.agreement.id)
    else
        supply:applyAgreement(self.agreement)
    end
end
