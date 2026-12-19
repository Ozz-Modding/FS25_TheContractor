-- 228: which of a farmer's machines are out, for the fleet dialog's chips.
-- Whether a machine's out (TheContractorFarmerFleet.isMachineOut) is the
-- server's alone, so the dialog asks when it opens (and again when the
-- fleet changes), and the server answers that connection only, with the
-- ids of the machines out (getOutMachineIds). A snapshot: nothing's sent
-- while the dialog's open. On the host the answer runs straight away.

TCFarmerFleetStatusEvent = {}
local TCFarmerFleetStatusEvent_mt = Class(TCFarmerFleetStatusEvent, Event)

InitEventClass(TCFarmerFleetStatusEvent, "TCFarmerFleetStatusEvent")

function TCFarmerFleetStatusEvent.emptyNew()
    return Event.new(TCFarmerFleetStatusEvent_mt)
end

-- Client to server: the farmer asked about.
function TCFarmerFleetStatusEvent.newRequest(personId)
    local self = TCFarmerFleetStatusEvent.emptyNew()
    self.isResult = false
    self.personId = personId
    return self
end

-- Server to the asking client: the ids of the farmer's machines out.
function TCFarmerFleetStatusEvent.newResult(personId, outIds)
    local self = TCFarmerFleetStatusEvent.emptyNew()
    self.isResult = true
    self.personId = personId
    self.outIds = outIds
    return self
end

function TCFarmerFleetStatusEvent:writeStream(streamId, connection)
    streamWriteBool(streamId, self.isResult)
    streamWriteInt32(streamId, self.personId)
    if self.isResult then
        streamWriteInt32(streamId, #self.outIds)
        for _, id in ipairs(self.outIds) do
            streamWriteInt32(streamId, id)
        end
    end
end

function TCFarmerFleetStatusEvent:readStream(streamId, connection)
    self.isResult = streamReadBool(streamId)
    self.personId = streamReadInt32(streamId)
    if self.isResult then
        self.outIds = {}
        for i = 1, streamReadInt32(streamId) do
            self.outIds[i] = streamReadInt32(streamId)
        end
    end
    self:run(connection)
end

function TCFarmerFleetStatusEvent:run(connection)
    if self.isResult then
        if connection:getIsServer() then
            TCFarmerFleetStatusEvent.onResult(self.personId, self.outIds)
        end
        return
    end
    if not g_currentMission:getIsServer() then
        return
    end
    local farmers = g_currentMission.TheContractor.Farmers
    local person = farmers ~= nil and farmers:getPerson(self.personId) or nil
    local outIds = person ~= nil and not person.isOfficial and TheContractorFarmerFleet.getOutMachineIds(person) or {}
    connection:sendEvent(TCFarmerFleetStatusEvent.newResult(self.personId, outIds))
end

-- The answer, on the asking machine: to the fleet dialog, which drops one
-- for a farmer it isn't showing.
function TCFarmerFleetStatusEvent.onResult(personId, outIds)
    if TCFarmerFleetDialog ~= nil and TCFarmerFleetDialog.INSTANCE ~= nil then
        TCFarmerFleetDialog.INSTANCE:onStatus(personId, outIds)
    end
end
