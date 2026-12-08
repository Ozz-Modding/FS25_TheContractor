-- Broadcast-only (204): an own-field job's post changed (TCOwnJobPosting):
-- posted, answered, taken on, back with the poster, or withdrawn (nil). The
-- whole post goes each time. See src/events/README.md for the general event
-- conventions.

TCJobPostingEvent = {}
local TCJobPostingEvent_mt = Class(TCJobPostingEvent, Event)

InitEventClass(TCJobPostingEvent, "TCJobPostingEvent")

function TCJobPostingEvent.emptyNew()
    return Event.new(TCJobPostingEvent_mt)
end

function TCJobPostingEvent.new(job)
    local self = TCJobPostingEvent.emptyNew()
    self.farmId = job.farmId
    self.jobId = job.id
    self.posting = job.posting
    return self
end

function TCJobPostingEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.jobId)
    TCOwnJobPosting.writePosting(streamId, self.posting)
end

function TCJobPostingEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.jobId = streamReadInt32(streamId)
    self.posting = TCOwnJobPosting.readPosting(streamId)
    self:run(connection)
end

function TCJobPostingEvent:run(connection)
    TCOwnJobPosting.applyPosting(self.farmId, self.jobId, self.posting)
end
