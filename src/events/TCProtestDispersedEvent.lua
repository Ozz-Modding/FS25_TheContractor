-- Broadcast-only: a protest's group (151) has been sent off with slurry or
-- manure (281). Shown to the farm that spread it as a base-game
-- notification, one or the other by whether they were covered in it. The
-- group's going itself is in the incident's synced data. Same "no SP
-- loopback" shape as TCProtestDelayEvent: the server shows its own copy
-- directly (see src/events/README.md).

TCProtestDispersedEvent = {}
local TCProtestDispersedEvent_mt = Class(TCProtestDispersedEvent, Event)

InitEventClass(TCProtestDispersedEvent, "TCProtestDispersedEvent")

function TCProtestDispersedEvent.emptyNew()
    return Event.new(TCProtestDispersedEvent_mt)
end

function TCProtestDispersedEvent.new(farmId, isCovered)
    local self = TCProtestDispersedEvent.emptyNew()
    self.farmId = farmId
    self.isCovered = isCovered == true
    return self
end

function TCProtestDispersedEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteBool(streamId, self.isCovered)
end

function TCProtestDispersedEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.isCovered = streamReadBool(streamId)
    self:run(connection)
end

function TCProtestDispersedEvent:run(connection)
    TCProtestDispersedEvent.showNotification(self.farmId, self.isCovered)
end

function TCProtestDispersedEvent.showNotification(farmId, isCovered)
    if g_currentMission.addIngameNotification == nil or farmId ~= g_currentMission:getFarmId() then
        return
    end
    if isCovered then
        g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_CRITICAL,
            g_i18n:getText("tc_protest_covered"))
    else
        g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_OK,
            g_i18n:getText("tc_protest_dispersed"))
    end
end
