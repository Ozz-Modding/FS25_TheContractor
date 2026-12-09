-- Client asks for one of its farm's idle workers to drive a vehicle under
-- AutoDrive/Courseplay (037), from TCDriverPickerDialog. The server
-- re-validates and binds - see TheContractorDrivers:assignDriver - and the
-- result reaches every client as TCDriverBindingEvent plus the usual
-- TCWorkerStatusChangedEvent. The client sends the AD/CP start itself right
-- after this, on the same connection, so the server always has the binding
-- in place by the time the start arrives. isSelf (206): the sender wants to
-- drive it themselves ("Myself"), so there's no worker, and the server
-- takes who they are from the connection. See src/events/README.md for the
-- general event conventions.

TCAssignDriverEvent = {}
local TCAssignDriverEvent_mt = Class(TCAssignDriverEvent, Event)

InitEventClass(TCAssignDriverEvent, "TCAssignDriverEvent")

function TCAssignDriverEvent.emptyNew()
    return Event.new(TCAssignDriverEvent_mt)
end

-- vehicleId: the root vehicle's network object id. workerId nil when
-- isSelf.
function TCAssignDriverEvent.new(farmId, workerId, vehicleId, isSelf)
    local self = TCAssignDriverEvent.emptyNew()
    self.farmId = farmId
    self.workerId = workerId
    self.vehicleId = vehicleId
    self.isSelf = isSelf == true
    return self
end

function TCAssignDriverEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.workerId or 0)
    streamWriteInt32(streamId, self.vehicleId)
    streamWriteBool(streamId, self.isSelf)
end

function TCAssignDriverEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.workerId = streamReadInt32(streamId)
    self.vehicleId = streamReadInt32(streamId)
    self.isSelf = streamReadBool(streamId)
    self:run(connection)
end

function TCAssignDriverEvent:run(connection)
    if not g_currentMission:getIsServer() then
        return
    end
    local drivers = g_currentMission.TheContractor.Drivers
    local vehicle = NetworkUtil.getObject(self.vehicleId)
    if self.isSelf then
        local userManager = g_currentMission.userManager
        local userId = userManager ~= nil and connection ~= nil and userManager:getUserIdByConnection(connection) or nil
        if userId == nil then
            return
        end
        drivers:assignDriver(self.farmId, nil, vehicle, userId)
    else
        drivers:assignDriver(self.farmId, self.workerId, vehicle)
    end
end
