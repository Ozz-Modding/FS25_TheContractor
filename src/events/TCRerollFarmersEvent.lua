-- Client to server only (268, TCFarmerReroll): the settings page's button.
-- Carries nothing: the server checks the sender is the host or an admin and
-- uses its own farmerAcres setting. The new farmers go out in
-- TCFarmersEvent.

TCRerollFarmersEvent = {}
local TCRerollFarmersEvent_mt = Class(TCRerollFarmersEvent, Event)

InitEventClass(TCRerollFarmersEvent, "TCRerollFarmersEvent")

function TCRerollFarmersEvent.emptyNew()
    return Event.new(TCRerollFarmersEvent_mt)
end

function TCRerollFarmersEvent.new()
    return TCRerollFarmersEvent.emptyNew()
end

function TCRerollFarmersEvent:writeStream(streamId, connection)
end

function TCRerollFarmersEvent:readStream(streamId, connection)
    self:run(connection)
end

function TCRerollFarmersEvent:run(connection)
    if g_currentMission:getIsServer() and TheContractorSettings.getCanConnectionChange(connection) then
        TCFarmerReroll.run()
    end
end
