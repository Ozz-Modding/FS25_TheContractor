-- Broadcast-only: a hired worker's strikes changed on the server (211,
-- TheContractorStrikes) - one given, lapsed or cleared - or a mess-up's
-- strike question was put in the farm's Inbox (NOTIFY.ASKED: the list is
-- unchanged, sent anyway). Sends the whole list
-- (TheContractorStrikes.writeState), plus what to tell the farm about it.
-- See src/events/README.md for the general event conventions.

TCWorkerStrikesEvent = {}
local TCWorkerStrikesEvent_mt = Class(TCWorkerStrikesEvent, Event)

InitEventClass(TCWorkerStrikesEvent, "TCWorkerStrikesEvent")

function TCWorkerStrikesEvent.emptyNew()
    return Event.new(TCWorkerStrikesEvent_mt)
end

-- notify (TheContractorStrikes.NOTIFY) is only for the notification.
function TCWorkerStrikesEvent.new(worker, notify)
    local self = TCWorkerStrikesEvent.emptyNew()
    self.worker = worker
    self.notify = notify or TheContractorStrikes.NOTIFY.NONE
    return self
end

function TCWorkerStrikesEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.worker.farmId)
    streamWriteInt32(streamId, self.worker.id)
    TheContractorStrikes.writeState(streamId, self.worker)
    streamWriteUInt8(streamId, self.notify)
end

function TCWorkerStrikesEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.workerId = streamReadInt32(streamId)
    self.strikes = TheContractorStrikes.readState(streamId)
    self.notify = streamReadUInt8(streamId)
    self:run(connection)
end

function TCWorkerStrikesEvent:run(connection)
    local worker = g_currentMission.TheContractor.Staff:getWorker(self.farmId, self.workerId)
    if worker == nil then
        return
    end
    worker.strikes = self.strikes
    TCWorkerStrikesEvent.showNotification(worker, self.notify)
end

-- Only the worker's own farm hears about it. Shared by run() (remote
-- clients) and TheContractorStrikes:sendStrikesChanged (the host's own
-- copy, since the broadcast doesn't loop back to it).
function TCWorkerStrikesEvent.showNotification(worker, notify)
    if worker.farmId ~= g_currentMission:getFarmId() then
        return
    end
    local NOTIFY = TheContractorStrikes.NOTIFY
    if notify == NOTIFY.ASKED then
        g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_INFO,
            string.format(g_i18n:getText("tc_strike_askedNotice"), worker.name))
    elseif notify == NOTIFY.GIVEN then
        local count = TheContractorStrikes.getCount(worker)
        local key = count >= TheContractorStrikes.MAX_STRIKES and "tc_strike_finalNotice" or "tc_strike_givenNotice"
        g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_CRITICAL,
            string.format(g_i18n:getText(key), worker.name, count, TheContractorStrikes.MAX_STRIKES))
    end
end
