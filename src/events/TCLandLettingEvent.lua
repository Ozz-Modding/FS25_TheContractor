-- 261: letting the farm's land to a farmer (TheContractorLandLettings).
--   REQUEST          client to server: a player asks to advertise land, take
--                    the advert down, accept a reply, renew or end a letting.
--                    Whose farm it's for and every amount are the server's.
--   ANSWER           server to the asker: the problem, or none (done).
--   LETTING          server to all: a letting, new or changed. Applying it
--                    takes the land off the farm, with the record in place first.
--   LETTING_REMOVED  server to all: one's over, and whether the land comes
--                    back with it.
--   ADVERT, ADVERT_REMOVED  server to all.

TCLandLettingEvent = {}
local TCLandLettingEvent_mt = Class(TCLandLettingEvent, Event)

InitEventClass(TCLandLettingEvent, "TCLandLettingEvent")

TCLandLettingEvent.KIND = { REQUEST = 1, ANSWER = 2, LETTING = 3, LETTING_REMOVED = 4, ADVERT = 5, ADVERT_REMOVED = 6 }
local KIND = TCLandLettingEvent.KIND

function TCLandLettingEvent.emptyNew()
    return Event.new(TCLandLettingEvent_mt)
end

function TCLandLettingEvent.newRequest(action, farmlandId, options)
    local self = TCLandLettingEvent.emptyNew()
    self.kind = KIND.REQUEST
    self.action, self.farmlandId, self.options = action, farmlandId, options or {}
    return self
end

function TCLandLettingEvent.newAnswer(action, problem)
    local self = TCLandLettingEvent.emptyNew()
    self.kind = KIND.ANSWER
    self.action, self.problem = action, problem
    return self
end

function TCLandLettingEvent.newLetting(letting)
    local self = TCLandLettingEvent.emptyNew()
    self.kind = KIND.LETTING
    self.letting = letting
    return self
end

function TCLandLettingEvent.newLettingRemoved(farmlandId, comesBack)
    local self = TCLandLettingEvent.emptyNew()
    self.kind = KIND.LETTING_REMOVED
    self.farmlandId, self.comesBack = farmlandId, comesBack
    return self
end

function TCLandLettingEvent.newAdvert(advert)
    local self = TCLandLettingEvent.emptyNew()
    self.kind = KIND.ADVERT
    self.advert = advert
    return self
end

function TCLandLettingEvent.newAdvertRemoved(farmlandId)
    local self = TCLandLettingEvent.emptyNew()
    self.kind = KIND.ADVERT_REMOVED
    self.farmlandId = farmlandId
    return self
end

function TCLandLettingEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.kind)
    if self.kind == KIND.REQUEST then
        streamWriteString(streamId, self.action)
        streamWriteInt32(streamId, self.farmlandId)
        streamWriteUInt8(streamId, self.options.years or 0)
        streamWriteUInt8(streamId, self.options.percent or 0)
        streamWriteInt32(streamId, self.options.farmerId or 0)
    elseif self.kind == KIND.ANSWER then
        streamWriteString(streamId, self.action)
        streamWriteString(streamId, self.problem or "")
    elseif self.kind == KIND.LETTING then
        TheContractorLandLettings.writeLetting(streamId, self.letting)
    elseif self.kind == KIND.ADVERT then
        TheContractorLandLettings.writeAdvert(streamId, self.advert)
    else
        streamWriteInt32(streamId, self.farmlandId)
        streamWriteBool(streamId, self.comesBack == true)
    end
end

function TCLandLettingEvent:readStream(streamId, connection)
    self.kind = streamReadUInt8(streamId)
    if self.kind == KIND.REQUEST then
        self.action = streamReadString(streamId)
        self.farmlandId = streamReadInt32(streamId)
        self.options = {
            years = streamReadUInt8(streamId),
            percent = streamReadUInt8(streamId),
            farmerId = streamReadInt32(streamId),
        }
    elseif self.kind == KIND.ANSWER then
        self.action = streamReadString(streamId)
        local problem = streamReadString(streamId)
        self.problem = problem ~= "" and problem or nil
    elseif self.kind == KIND.LETTING then
        self.letting = TheContractorLandLettings.readLetting(streamId)
    elseif self.kind == KIND.ADVERT then
        self.advert = TheContractorLandLettings.readAdvert(streamId)
    else
        self.farmlandId = streamReadInt32(streamId)
        self.comesBack = streamReadBool(streamId)
    end
    self:run(connection)
end

function TCLandLettingEvent:run(connection)
    local lettings = g_currentMission.TheContractor.LandLettings
    if self.kind == KIND.REQUEST then
        if not g_currentMission:getIsServer() then
            return
        end
        -- As vanilla checks buying land (FarmlandStateEvent).
        local player = g_currentMission:getPlayerByConnection(connection)
        local problem
        if player == nil or player.farmId == FarmlandManager.NO_OWNER_FARM_ID or
                not g_currentMission:getHasPlayerPermission("farmManager", connection, player.farmId) then
            problem = TheContractorLandLettings.PROBLEM.NO_PERMISSION
        else
            problem = lettings:handleRequest(player.farmId, self.action, self.farmlandId, self.options)
        end
        if problem ~= nil then
            TCLog.info("TheContractor: refused to %s the letting of farmland %d: %s", self.action, self.farmlandId,
                problem)
        end
        connection:sendEvent(TCLandLettingEvent.newAnswer(self.action, problem))
    elseif not connection:getIsServer() then
        return
    elseif self.kind == KIND.ANSWER then
        lettings:onAnswer(self.action, self.problem)
    elseif self.kind == KIND.LETTING then
        lettings:applyLetting(self.letting)
    elseif self.kind == KIND.LETTING_REMOVED then
        lettings:applyLettingRemoved(self.farmlandId, self.comesBack)
    elseif self.kind == KIND.ADVERT then
        lettings:applyAdvert(self.advert)
    else
        lettings:applyAdvertRemoved(self.farmlandId)
    end
end
