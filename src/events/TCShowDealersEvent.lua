-- Server -> clients (194): the show's dealers' stands, whole
-- (ShowDealers.writeState: the show they're for and each stand's brand,
-- tractor model, discount, prices, the tractor's object id, its buyer and
-- whether it's away), each time they're picked, a tractor's out, one's
-- sold or they're cleared. Also the stands' part of the initial client
-- state.

TCShowDealersEvent = {}
local TCShowDealersEvent_mt = Class(TCShowDealersEvent, Event)

InitEventClass(TCShowDealersEvent, "TCShowDealersEvent")

function TCShowDealersEvent.emptyNew()
    return Event.new(TCShowDealersEvent_mt)
end

-- dealers: the server's TheContractorShowDealers.
function TCShowDealersEvent.new(dealers)
    local self = TCShowDealersEvent.emptyNew()
    self.dealers = dealers
    return self
end

function TCShowDealersEvent:writeStream(streamId, connection)
    TheContractorShowDealers.writeState(streamId, self.dealers)
end

function TCShowDealersEvent:readStream(streamId, connection)
    self.state = TheContractorShowDealers.readState(streamId)
    self:run(connection)
end

function TCShowDealersEvent:run(connection)
    if not connection:getIsServer() then
        -- Only the server says what's on the stands.
        return
    end
    local dealers = g_currentMission.TheContractor ~= nil and g_currentMission.TheContractor.ShowDealers or nil
    if dealers ~= nil and self.state ~= nil then
        dealers:applyState(self.state)
    end
end
