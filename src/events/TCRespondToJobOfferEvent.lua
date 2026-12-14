-- Client requests accept/decline on an offered job from the
-- Inbox (013). Server re-validates the job belongs to the requesting farm
-- and is still in a respondable state, then drives the transition through
-- TheContractorJobs:transitionJobState — which already owns the state-machine
-- check, local apply, and TCJobStateChangedEvent broadcast to other clients
-- (TCCreateCompanyEvent has the same request/validate shape). Accept takes
-- a fixed-price job as it stands; any other is only ever quoted for
-- (TCQuoteEvent, 214), though it can be declined here. See src/events/README.md for the general event
-- conventions.

TCRespondToJobOfferEvent = {}
local TCRespondToJobOfferEvent_mt = Class(TCRespondToJobOfferEvent, Event)

InitEventClass(TCRespondToJobOfferEvent, "TCRespondToJobOfferEvent")

function TCRespondToJobOfferEvent.emptyNew()
    return Event.new(TCRespondToJobOfferEvent_mt)
end

function TCRespondToJobOfferEvent.new(farmId, jobId, accept)
    local self = TCRespondToJobOfferEvent.emptyNew()
    self.farmId = farmId
    self.jobId = jobId
    self.accept = accept
    return self
end

function TCRespondToJobOfferEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.jobId)
    streamWriteBool(streamId, self.accept)
end

function TCRespondToJobOfferEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.jobId = streamReadInt32(streamId)
    self.accept = streamReadBool(streamId)
    self:run(connection)
end

function TCRespondToJobOfferEvent:run(connection)
    if not g_currentMission:getIsServer() then
        return
    end

    local jobs = g_currentMission.TheContractor.Jobs
    local job = jobs:getJob(self.farmId, self.jobId)
    if job == nil or job.farmId ~= self.farmId then
        return
    end

    -- 214: the player names a quoted job's price (a field job, or 102's
    -- workshop job once inspected); it's never taken as offered. 116's
    -- favour has a fixed price, so it's accepted as it stands.
    if self.accept and TheContractorQuotes.isQuotedJob(job) then
        return
    end

    local newState = self.accept and TheContractorJob.STATE.ACCEPTED or TheContractorJob.STATE.DECLINED
    -- 107: who accepted it, for a job allocated to its players at once.
    local playerName = TheContractorAllocation ~= nil and TheContractorAllocation.getConnectionPlayerName(connection) or
        nil
    jobs:transitionJobState(self.farmId, self.jobId, newState, playerName)
end
