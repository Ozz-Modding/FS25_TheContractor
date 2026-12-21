-- Client asks something of a bale supply agreement (236): to call one of
-- its farm's off (new), or to agree a farmer's offer at a bale count picked
-- in TCBaleSupplyDialog (newAgree). The server checks it's the farm's and
-- acts (TheContractorBaleSupply:cancel, requestAgree), which tells every
-- machine in TCBaleSupplyStateEvent. See src/events/README.md, and
-- TCCreateCompanyEvent.lua for the shape.

TCBaleSupplyEvent = {}
local TCBaleSupplyEvent_mt = Class(TCBaleSupplyEvent, Event)

InitEventClass(TCBaleSupplyEvent, "TCBaleSupplyEvent")

TCBaleSupplyEvent.REQUEST = { CANCEL = 1, AGREE = 2 }

function TCBaleSupplyEvent.emptyNew()
    return Event.new(TCBaleSupplyEvent_mt)
end

-- Call off an agreement.
function TCBaleSupplyEvent.new(farmId, agreementId)
    local self = TCBaleSupplyEvent.emptyNew()
    self.request = TCBaleSupplyEvent.REQUEST.CANCEL
    self.farmId = farmId
    self.id = agreementId
    self.baleCount = 0
    return self
end

-- Agree an offer (its inbox message) at so many bales a delivery.
function TCBaleSupplyEvent.newAgree(farmId, messageId, baleCount)
    local self = TCBaleSupplyEvent.emptyNew()
    self.request = TCBaleSupplyEvent.REQUEST.AGREE
    self.farmId = farmId
    self.id = messageId
    self.baleCount = baleCount
    return self
end

function TCBaleSupplyEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.request)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.id)
    streamWriteInt32(streamId, self.baleCount)
end

function TCBaleSupplyEvent:readStream(streamId, connection)
    self.request = streamReadUInt8(streamId)
    self.farmId = streamReadInt32(streamId)
    self.id = streamReadInt32(streamId)
    self.baleCount = streamReadInt32(streamId)
    self:run(connection)
end

function TCBaleSupplyEvent:run(connection)
    if not g_currentMission:getIsServer() then
        return
    end
    local supply = g_currentMission.TheContractor.BaleSupply
    if self.request == TCBaleSupplyEvent.REQUEST.AGREE then
        if not supply:requestAgree(self.farmId, self.id, self.baleCount) then
            TCLog.info("TheContractor: farm %d can't agree supply offer %d at %d bales", self.farmId, self.id,
                self.baleCount)
        end
    elseif not supply:cancel(self.farmId, self.id) then
        TCLog.info("TheContractor: farm %d can't cancel supply agreement %d", self.farmId, self.id)
    end
end
