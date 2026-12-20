-- Broadcast-only: a hired crew's harvest on a player farm's field (203,
-- 204) went into another of the farm's silos, since the one picked for it
-- was full or has gone (TCCropSilo.onStoredElsewhere). Shown to that
-- farm's players as a base-game notification naming the field and both
-- silos. Same "no SP loopback" shape as TCBaleWrongStationEvent: the
-- server shows its own copy directly (see src/events/README.md). The
-- silos go as network object ids (0: the chosen one's gone) and are
-- looked up as it's shown.

TCCropSiloEvent = {}
local TCCropSiloEvent_mt = Class(TCCropSiloEvent, Event)

InitEventClass(TCCropSiloEvent, "TCCropSiloEvent")

function TCCropSiloEvent.emptyNew()
    return Event.new(TCCropSiloEvent_mt)
end

function TCCropSiloEvent.new(farmId, fieldId, chosenObjectId, usedObjectId)
    local self = TCCropSiloEvent.emptyNew()
    self.farmId = farmId
    self.fieldId = fieldId
    self.chosenObjectId = chosenObjectId
    self.usedObjectId = usedObjectId
    return self
end

function TCCropSiloEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.fieldId)
    streamWriteInt32(streamId, self.chosenObjectId)
    streamWriteInt32(streamId, self.usedObjectId)
end

function TCCropSiloEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.fieldId = streamReadInt32(streamId)
    self.chosenObjectId = streamReadInt32(streamId)
    self.usedObjectId = streamReadInt32(streamId)
    self:run(connection)
end

function TCCropSiloEvent:run(connection)
    TCCropSiloEvent.showNotification(self.farmId, self.fieldId, self.chosenObjectId, self.usedObjectId)
end

-- The notification's key and args: the field, the silo used and (full)
-- the chosen one. nil when there's nothing to name.
function TCCropSiloEvent.getNotification(fieldId, chosenObjectId, usedObjectId)
    local field = g_fieldManager:getFieldById(fieldId)
    local used = NetworkUtil.getObject(usedObjectId)
    if field == nil or used == nil then
        return nil
    end
    local chosen = chosenObjectId ~= 0 and NetworkUtil.getObject(chosenObjectId) or nil
    if chosen == nil then
        return "tc_cropSilo_notifyGone", { field:getName(), TCCropSilo.getName(used) }
    end
    return "tc_cropSilo_notifyFull", { field:getName(), TCCropSilo.getName(used), TCCropSilo.getName(chosen) }
end

function TCCropSiloEvent.showNotification(farmId, fieldId, chosenObjectId, usedObjectId)
    if g_currentMission.addIngameNotification == nil or farmId ~= g_currentMission:getFarmId() then
        return
    end
    local key, args = TCCropSiloEvent.getNotification(fieldId, chosenObjectId, usedObjectId)
    if key == nil then
        return
    end
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_INFO,
        string.format(g_i18n:getText(key), unpack(args)))
end
