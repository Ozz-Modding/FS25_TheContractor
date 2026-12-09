-- Server -> clients (205): the show's ball-throwing stall, whole
-- (ShowThrow.writeState: the day's leaderboard, the go on now with its
-- balls, and the last go's result), each time one changes or a new show
-- starts it again. Also the stall's part of the initial client state. A go
-- is asked for through TCShowTalkEvent (TCShowStands' REQUEST.THROW).

TCShowThrowEvent = {}
local TCShowThrowEvent_mt = Class(TCShowThrowEvent, Event)

InitEventClass(TCShowThrowEvent, "TCShowThrowEvent")

function TCShowThrowEvent.emptyNew()
    return Event.new(TCShowThrowEvent_mt)
end

-- stall: the server's TheContractorShowThrow.
function TCShowThrowEvent.new(stall)
    local self = TCShowThrowEvent.emptyNew()
    self.stall = stall
    return self
end

function TCShowThrowEvent:writeStream(streamId, connection)
    TheContractorShowThrow.writeState(streamId, self.stall)
end

function TCShowThrowEvent:readStream(streamId, connection)
    self.state = TheContractorShowThrow.readState(streamId)
    self:run(connection)
end

function TCShowThrowEvent:run(connection)
    if not connection:getIsServer() then
        -- Only the server runs the stall.
        return
    end
    local stall = g_currentMission.TheContractor ~= nil and g_currentMission.TheContractor.ShowThrow or nil
    if stall ~= nil and self.state ~= nil then
        stall:applyState(self.state)
    end
end
