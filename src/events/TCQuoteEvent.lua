-- 214: client asks for an offer to be quoted at a share over its going rate,
-- from the Quote dialog (102's repair quote, for every quoted job). The
-- server re-checks it (a quotable offer of the farm's, one of the steps,
-- a workshop job inspected) and the customer answers once
-- (TheContractorJobs:proposeQuote): the job's accepted at that price, or
-- declined. Both go out to every client the usual way
-- (TCJobNegotiationUpdatedEvent for the price and quote,
-- TCJobStateChangedEvent for the state), so this needs no reply: the
-- asking client watches the job's state (MenuContractor's pending quote).
-- See src/events/README.md for the general event conventions.

TCQuoteEvent = {}
local TCQuoteEvent_mt = Class(TCQuoteEvent, Event)

InitEventClass(TCQuoteEvent, "TCQuoteEvent")

function TCQuoteEvent.emptyNew()
    return Event.new(TCQuoteEvent_mt)
end

function TCQuoteEvent.new(farmId, jobId, percent)
    local self = TCQuoteEvent.emptyNew()
    self.farmId = farmId
    self.jobId = jobId
    self.percent = percent
    return self
end

function TCQuoteEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.jobId)
    streamWriteFloat32(streamId, self.percent)
end

function TCQuoteEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.jobId = streamReadInt32(streamId)
    self.percent = streamReadFloat32(streamId)
    self:run(connection)
end

function TCQuoteEvent:run(connection)
    if not g_currentMission:getIsServer() then
        return
    end

    g_currentMission.TheContractor.Jobs:proposeQuote(self.farmId, self.jobId, self.percent)
end
