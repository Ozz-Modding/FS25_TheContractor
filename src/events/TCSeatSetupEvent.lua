-- 220: a vehicle model's passenger seat set-up. A client asks for the
-- vehicle it's at (whether it has a seat added, and every seat's offset
-- and pose);
-- the server checks the vehicle's free and the player's farm owns it,
-- stores the setting under the vehicle's model and broadcasts the result,
-- which every machine gives every vehicle of that model.

TCSeatSetupEvent = {}
local TCSeatSetupEvent_mt = Class(TCSeatSetupEvent, Event)

InitEventClass(TCSeatSetupEvent, "TCSeatSetupEvent")

function TCSeatSetupEvent.emptyNew()
    return Event.new(TCSeatSetupEvent_mt)
end

-- Client -> server: offsets = { [seatIndex] = { x, y, z } }, pose =
-- { [seatIndex] = { feetUp, feetForward, handsUp } }.
function TCSeatSetupEvent.newRequest(vehicle, added, offsets, pose)
    local self = TCSeatSetupEvent.emptyNew()
    self.isRequest = true
    self.vehicleId = NetworkUtil.getObjectId(vehicle)
    self.added = added == true
    self.offsets = offsets or {}
    self.pose = pose or {}
    return self
end

-- Server -> clients: the model's setting, nil for none.
function TCSeatSetupEvent.newApply(modelKey, setting)
    local self = TCSeatSetupEvent.emptyNew()
    self.isRequest = false
    self.modelKey = modelKey
    self.setting = setting
    return self
end

function TCSeatSetupEvent:writeStream(streamId, connection)
    streamWriteBool(streamId, self.isRequest)
    if self.isRequest then
        streamWriteInt32(streamId, self.vehicleId or 0)
        TheContractorSeatSetup.writeSetting(streamId, { added = self.added, offsets = self.offsets,
            pose = self.pose })
    else
        streamWriteString(streamId, self.modelKey)
        TheContractorSeatSetup.writeSetting(streamId, self.setting)
    end
end

function TCSeatSetupEvent:readStream(streamId, connection)
    self.isRequest = streamReadBool(streamId)
    if self.isRequest then
        self.vehicleId = streamReadInt32(streamId)
        local request = TheContractorSeatSetup.readSetting(streamId)
        self.added = request.added
        self.offsets = request.offsets
        self.pose = request.pose
    else
        self.modelKey = streamReadString(streamId)
        self.setting = TheContractorSeatSetup.readSetting(streamId)
    end
    self:run(connection)
end

-- The farm of the player on the other end of the connection, or the local
-- player's (single player and the host run their requests on a local
-- connection that may have no user of its own).
function TCSeatSetupEvent.getConnectionFarmId(connection)
    local userManager = g_currentMission.userManager
    local user = userManager ~= nil and connection ~= nil and userManager:getUserByConnection(connection) or nil
    local farm = user ~= nil and g_farmManager:getFarmByUserId(user:getId()) or nil
    if farm ~= nil then
        return farm.farmId
    end
    return g_currentMission:getFarmId()
end

function TCSeatSetupEvent:run(connection)
    local seatSetup = g_currentMission.TheContractor.SeatSetup
    if self.isRequest then
        if not g_currentMission:getIsServer() then
            return
        end
        local vehicle = NetworkUtil.getObject(self.vehicleId)
        -- Applies here and broadcasts to every client, the requester
        -- included (it only sent a request).
        seatSetup:request(vehicle, TCSeatSetupEvent.getConnectionFarmId(connection), self.added, self.offsets,
            self.pose)
    else
        seatSetup:applySetting(self.modelKey, self.setting)
    end
end
