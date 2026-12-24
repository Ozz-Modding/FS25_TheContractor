-- Server -> clients (250): the farmer out working their own field (whose,
-- which field and work, how it's getting on and their machines' ids), or
-- nobody, whenever it changes. Also in the initial client state.

TCFarmersAtWorkEvent = {}
local TCFarmersAtWorkEvent_mt = Class(TCFarmersAtWorkEvent, Event)

InitEventClass(TCFarmersAtWorkEvent, "TCFarmersAtWorkEvent")

function TCFarmersAtWorkEvent.emptyNew()
    return Event.new(TCFarmersAtWorkEvent_mt)
end

-- outing: TheContractorFarmersAtWork's, nil for nobody.
function TCFarmersAtWorkEvent.new(outing)
    local self = TCFarmersAtWorkEvent.emptyNew()
    self.outing = outing
    return self
end

function TCFarmersAtWorkEvent:writeStream(streamId, connection)
    TheContractorFarmersAtWork.writeOuting(streamId, self.outing)
end

function TCFarmersAtWorkEvent:readStream(streamId, connection)
    self.outing = TheContractorFarmersAtWork.readOuting(streamId)
    self:run(connection)
end

function TCFarmersAtWorkEvent:run(connection)
    if not connection:getIsServer() then
        -- Only the server says who's out.
        return
    end
    local farmersAtWork = TheContractorFarmersAtWork.getInstance()
    if farmersAtWork ~= nil then
        farmersAtWork:applyOuting(self.outing)
    end
end
