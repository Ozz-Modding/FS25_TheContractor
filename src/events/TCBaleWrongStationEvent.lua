-- Broadcast-only: a straw delivery's bale (067) was tipped at a station
-- other than the job's, and the bale trigger there refused it
-- (TCHaulage.getWrongStationJob). Shown to the job's own farm as a
-- base-game notification naming the job's place and its station. Same "no
-- SP loopback" shape as TCProtestDelayEvent: the server shows its own copy
-- directly (see src/events/README.md).

TCBaleWrongStationEvent = {}
local TCBaleWrongStationEvent_mt = Class(TCBaleWrongStationEvent, Event)

InitEventClass(TCBaleWrongStationEvent, "TCBaleWrongStationEvent")

function TCBaleWrongStationEvent.emptyNew()
    return Event.new(TCBaleWrongStationEvent_mt)
end

function TCBaleWrongStationEvent.new(farmId, jobId)
    local self = TCBaleWrongStationEvent.emptyNew()
    self.farmId = farmId
    self.jobId = jobId
    return self
end

function TCBaleWrongStationEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.jobId)
end

function TCBaleWrongStationEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.jobId = streamReadInt32(streamId)
    self:run(connection)
end

function TCBaleWrongStationEvent:run(connection)
    TCBaleWrongStationEvent.showNotification(self.farmId, self.jobId)
end

function TCBaleWrongStationEvent.showNotification(farmId, jobId)
    if g_currentMission.addIngameNotification == nil or farmId ~= g_currentMission:getFarmId() then
        return
    end
    local tc = g_currentMission.TheContractor
    local job = tc ~= nil and tc.Jobs ~= nil and tc.Jobs:getJobById(jobId) or nil
    if job == nil then
        return
    end
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_CRITICAL,
        string.format(g_i18n:getText("tc_haulage_baleWrongStation"), job:getLocationText(),
            tostring(job.deliveryStationName)))
end
