-- Server -> every client (191): a farm placed at the county show, shown on
-- screen to that farm's players only, as vanilla's notification ("You won
-- at the county show! 1st in Ploughing match."), or its ploughing match
-- run wasn't placed. Broadcast, each client
-- checking the farm; the server shows its own (a broadcast doesn't loop
-- back, see src/events/README.md). Carries the placing's keys, not text,
-- so each machine words it in its own language.

TCShowPlacingEvent = {}
local TCShowPlacingEvent_mt = Class(TCShowPlacingEvent, Event)

InitEventClass(TCShowPlacingEvent, "TCShowPlacingEvent")

function TCShowPlacingEvent.emptyNew()
    return Event.new(TCShowPlacingEvent_mt)
end

-- placing: 1-4 (4 highly commended), or 0 for an entry that wasn't placed
-- (its scorecard's in the inbox); titleKey and titleArg as a show
-- placing's (TheContractorShow:getPlacingTitle); paid: the prize money (0
-- for none, or not paid yet).
function TCShowPlacingEvent.new(farmId, placing, titleKey, titleArg, paid)
    local self = TCShowPlacingEvent.emptyNew()
    self.farmId = farmId
    self.placing = placing
    self.titleKey = titleKey
    self.titleArg = titleArg
    self.paid = paid
    return self
end

function TCShowPlacingEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteUInt8(streamId, self.placing)
    streamWriteString(streamId, self.titleKey or "")
    streamWriteString(streamId, self.titleArg or "")
    streamWriteInt32(streamId, self.paid or 0)
end

function TCShowPlacingEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.placing = streamReadUInt8(streamId)
    self.titleKey = streamReadString(streamId)
    self.titleArg = streamReadString(streamId)
    self.paid = streamReadInt32(streamId)
    self:run(connection)
end

function TCShowPlacingEvent:run(connection)
    if connection:getIsServer() then
        TCShowPlacingEvent.show(self.farmId, self.placing, self.titleKey, self.titleArg, self.paid)
    end
end

-- The notification's text key and args (pure on the keys): { key, args }.
function TCShowPlacingEvent.getText(placing, title, paid)
    if placing == 0 then
        return { key = "tc_show_placingNotify0", args = { title } }
    end
    local placingNumber = math.max(1, math.min(4, placing or 4))
    local args = { title }
    if placingNumber == 2 or placingNumber == 3 then
        args = { g_i18n:getText(TheContractorShow.getPlacingNameKey(placingNumber)), title }
    end
    return { key = "tc_show_placingNotify" .. placingNumber, args = args, paid = (paid or 0) > 0 and paid or nil }
end

-- This machine: shown if its player's on the farm.
function TCShowPlacingEvent.show(farmId, placing, titleKey, titleArg, paid)
    if g_currentMission.addIngameNotification == nil or g_currentMission:getFarmId() ~= farmId then
        return
    end
    local show = g_currentMission.TheContractor ~= nil and g_currentMission.TheContractor.Show or nil
    local title = show ~= nil and show:getPlacingTitle({ titleKey = titleKey, titleArg = titleArg }) or "-"
    local text = TCShowPlacingEvent.getText(placing, title, paid)
    local message = string.format(g_i18n:getText(text.key), unpack(text.args))
    if text.paid ~= nil then
        message = message .. " " .. string.format(g_i18n:getText("tc_show_placingNotifyPrize"),
            g_i18n:formatMoney(text.paid, 0, true, true))
    end
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_OK, message)
end

-- Server: tells the farm's players, here and on every client.
function TCShowPlacingEvent.send(farmId, placing, titleKey, titleArg, paid)
    if farmId == nil or farmId <= 0 then
        return
    end
    TCShowPlacingEvent.show(farmId, placing, titleKey, titleArg, paid)
    if g_server ~= nil then
        g_server:broadcastEvent(TCShowPlacingEvent.new(farmId, placing, titleKey, titleArg, paid))
    end
end
