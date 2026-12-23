-- Client requests a new company for its farm (name + implicit cost);
-- server validates funds and applies, then broadcasts the resulting state
-- to the other clients on that farm. See src/events/README.md for the
-- general event conventions.
--
-- 240: in single player it also carries the name style picked in the
-- dialog, which becomes the setting, and everyone's names are re-rolled in
-- it. Never in multiplayer, where creating a company isn't the start of the
-- game: the style isn't streamed, and a listen server's own is ignored.

TCCreateCompanyEvent = {}
local TCCreateCompanyEvent_mt = Class(TCCreateCompanyEvent, Event)

InitEventClass(TCCreateCompanyEvent, "TCCreateCompanyEvent")

function TCCreateCompanyEvent.emptyNew()
    return Event.new(TCCreateCompanyEvent_mt)
end

function TCCreateCompanyEvent.new(farmId, name, nameStyle)
    local self = TCCreateCompanyEvent.emptyNew()
    self.farmId = farmId
    self.name = name
    self.nameStyle = nameStyle
    return self
end

function TCCreateCompanyEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteString(streamId, self.name)
end

function TCCreateCompanyEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.name = streamReadString(streamId)
    self:run(connection)
end

function TCCreateCompanyEvent:run(connection)
    local company = g_currentMission.TheContractor.Company

    if g_currentMission:getIsServer() then
        if company:canCreateCompany(self.farmId) then
            -- Before the company exists, so anything it's sent has the new names.
            if self.nameStyle ~= nil and TCNameReroll.isSinglePlayer() then
                g_currentMission.TheContractor.Settings:set("nameStyle", self.nameStyle)
                TCSettingsMenu.refreshControls()
                TCNameReroll.run()
            end
            -- Apply directly rather than relying on the broadcast to loop
            -- back to us — it won't, in single-player (see events/README.md).
            company:createCompany(self.farmId, self.name)
            -- To every client, the requester included: it only sent a
            -- request and hasn't applied anything itself (unlike
            -- TCSettingsEvent's sender, which is why that one excludes it).
            g_server:broadcastEvent(TCCreateCompanyEvent.new(self.farmId, self.name))
        end
    else
        company:applyCompanyCreation(self.farmId, self.name)
    end
end
