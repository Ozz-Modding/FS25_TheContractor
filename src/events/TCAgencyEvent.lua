-- Agency temp staff (201), every message one event carries:
--   REQUEST  client -> server: book someone from the agency (BOOK, value =
--            months) or offer a temp a permanent job (OFFER, value = the
--            percent over market value), with the client's token. The
--            server checks it all again (TheContractorAgency:book/
--            offerPermanent) and answers that client alone.
--   ANSWER   server -> that client: an ANSWER and an amount (what it cost,
--            or the salary offered), kept under the token for the menu
--            (MenuContractor:checkPendingAgency).
--   AGREED   broadcast: a temp's agreed to stay on, at this salary.
--   JOINED   broadcast: a temp's booking ended and they've joined the
--            staff (Staff:startEmployment's fields).
--   NOTICE   broadcast: a booking ended (LEFT), or one ending took its
--            temp off a job (HALTED); the farm's players are told.
-- A booking itself goes out as TCWorkerHiredEvent, a temp leaving as
-- TCWorkerReleasedEvent. The host never comes through here for its own
-- requests (TheContractorAgency:request answers it directly).

TCAgencyEvent = {}
local TCAgencyEvent_mt = Class(TCAgencyEvent, Event)

InitEventClass(TCAgencyEvent, "TCAgencyEvent")

TCAgencyEvent.TYPE = {
    REQUEST = 1,
    ANSWER = 2,
    AGREED = 3,
    JOINED = 4,
    NOTICE = 5,
}

-- What a request asks.
TCAgencyEvent.KIND = {
    BOOK = 1,
    OFFER = 2,
}

-- What a NOTICE tells the farm.
TCAgencyEvent.NOTICE = {
    LEFT = 1,
    HALTED = 2,
    JOINED = 3,
}

function TCAgencyEvent.emptyNew()
    return Event.new(TCAgencyEvent_mt)
end

function TCAgencyEvent.newRequest(kind, farmId, personId, value, token)
    local self = TCAgencyEvent.emptyNew()
    self.type = TCAgencyEvent.TYPE.REQUEST
    self.kind = kind
    self.farmId = farmId
    self.personId = personId
    self.value = value or 0
    self.token = token or 0
    return self
end

function TCAgencyEvent.newAnswer(token, kind, answer, personId, amount)
    local self = TCAgencyEvent.emptyNew()
    self.type = TCAgencyEvent.TYPE.ANSWER
    self.token = token or 0
    self.kind = kind or 0
    self.answer = answer or 0
    self.personId = personId or 0
    self.amount = amount or 0
    return self
end

function TCAgencyEvent.newAgreed(farmId, workerId, salary)
    local self = TCAgencyEvent.emptyNew()
    self.type = TCAgencyEvent.TYPE.AGREED
    self.farmId = farmId
    self.personId = workerId
    self.amount = salary
    return self
end

-- worker: just joined (Staff:startEmployment has set it up).
function TCAgencyEvent.newJoined(worker)
    local self = TCAgencyEvent.emptyNew()
    self.type = TCAgencyEvent.TYPE.JOINED
    self.farmId = worker.farmId
    self.personId = worker.id
    self.state = {
        salary = worker.salary,
        morale = worker.morale,
        hiredPeriod = worker.hiredPeriod or 0,
        holidayAllowance = worker.holidayAllowance or 0,
    }
    return self
end

function TCAgencyEvent.newNotice(farmId, notice, worker, jobId)
    local self = TCAgencyEvent.emptyNew()
    self.type = TCAgencyEvent.TYPE.NOTICE
    self.farmId = farmId
    self.notice = notice
    self.personId = worker.id
    self.name = worker.name
    self.jobId = jobId or 0
    return self
end

function TCAgencyEvent:writeStream(streamId, connection)
    local TYPE = TCAgencyEvent.TYPE
    streamWriteUInt8(streamId, self.type)
    if self.type == TYPE.REQUEST then
        streamWriteUInt8(streamId, self.kind)
        streamWriteInt32(streamId, self.farmId)
        streamWriteInt32(streamId, self.personId)
        streamWriteInt32(streamId, self.value)
        streamWriteInt32(streamId, self.token)
    elseif self.type == TYPE.ANSWER then
        streamWriteInt32(streamId, self.token)
        streamWriteUInt8(streamId, self.kind)
        streamWriteUInt8(streamId, self.answer)
        streamWriteInt32(streamId, self.personId)
        streamWriteFloat32(streamId, self.amount)
    elseif self.type == TYPE.AGREED then
        streamWriteInt32(streamId, self.farmId)
        streamWriteInt32(streamId, self.personId)
        streamWriteFloat32(streamId, self.amount)
    elseif self.type == TYPE.JOINED then
        streamWriteInt32(streamId, self.farmId)
        streamWriteInt32(streamId, self.personId)
        streamWriteFloat32(streamId, self.state.salary)
        streamWriteFloat32(streamId, self.state.morale)
        streamWriteInt32(streamId, self.state.hiredPeriod)
        streamWriteFloat32(streamId, self.state.holidayAllowance)
    elseif self.type == TYPE.NOTICE then
        streamWriteInt32(streamId, self.farmId)
        streamWriteUInt8(streamId, self.notice)
        streamWriteInt32(streamId, self.personId)
        streamWriteString(streamId, self.name or "")
        streamWriteInt32(streamId, self.jobId)
    end
end

function TCAgencyEvent:readStream(streamId, connection)
    local TYPE = TCAgencyEvent.TYPE
    self.type = streamReadUInt8(streamId)
    if self.type == TYPE.REQUEST then
        self.kind = streamReadUInt8(streamId)
        self.farmId = streamReadInt32(streamId)
        self.personId = streamReadInt32(streamId)
        self.value = streamReadInt32(streamId)
        self.token = streamReadInt32(streamId)
    elseif self.type == TYPE.ANSWER then
        self.token = streamReadInt32(streamId)
        self.kind = streamReadUInt8(streamId)
        self.answer = streamReadUInt8(streamId)
        self.personId = streamReadInt32(streamId)
        self.amount = streamReadFloat32(streamId)
    elseif self.type == TYPE.AGREED then
        self.farmId = streamReadInt32(streamId)
        self.personId = streamReadInt32(streamId)
        self.amount = streamReadFloat32(streamId)
    elseif self.type == TYPE.JOINED then
        self.farmId = streamReadInt32(streamId)
        self.personId = streamReadInt32(streamId)
        local salary = streamReadFloat32(streamId)
        local morale = streamReadFloat32(streamId)
        local hiredPeriod = streamReadInt32(streamId)
        local holidayAllowance = streamReadFloat32(streamId)
        self.state = { salary = salary, morale = morale, hiredPeriod = hiredPeriod > 0 and hiredPeriod or nil,
            holidayAllowance = holidayAllowance }
    elseif self.type == TYPE.NOTICE then
        self.farmId = streamReadInt32(streamId)
        self.notice = streamReadUInt8(streamId)
        self.personId = streamReadInt32(streamId)
        self.name = streamReadString(streamId)
        self.jobId = streamReadInt32(streamId)
    end
    self:run(connection)
end

-- The farm a request's player is on.
local function getConnectionFarmId(connection)
    local player = g_currentMission.connectionsToPlayer ~= nil and g_currentMission.connectionsToPlayer[connection] or
        nil
    if player ~= nil then
        return player.farmId
    end
    return g_currentMission:getFarmId()
end

function TCAgencyEvent:run(connection)
    local tc = g_currentMission.TheContractor
    if tc == nil or tc.Agency == nil then
        return
    end
    local TYPE = TCAgencyEvent.TYPE

    if self.type == TYPE.REQUEST then
        if connection:getIsServer() then
            return
        end
        local answer, amount
        -- A player books and offers for their own farm only.
        if getConnectionFarmId(connection) == self.farmId then
            answer, amount = tc.Agency:handleRequest(self.kind, self.farmId, self.personId, self.value)
        end
        connection:sendEvent(TCAgencyEvent.newAnswer(self.token, self.kind, answer, self.personId, amount))
        return
    end

    if not connection:getIsServer() then
        return
    end
    if self.type == TYPE.ANSWER then
        tc.Agency:onAnswer(self.token, self.kind, self.answer ~= 0 and self.answer or nil, self.personId, self.amount)
    elseif self.type == TYPE.AGREED then
        TheContractorAgency.applyPermanentAgreed(tc.Staff:getWorker(self.farmId, self.personId), self.amount)
    elseif self.type == TYPE.JOINED then
        local worker = tc.Staff:getWorker(self.farmId, self.personId)
        TheContractorAgency.applyJoined(worker, self.state)
        TCAgencyEvent.showNotification(TCAgencyEvent.NOTICE.JOINED, worker)
    elseif self.type == TYPE.NOTICE then
        TCAgencyEvent.showNotification(self.notice, { id = self.personId, farmId = self.farmId, name = self.name },
            self.jobId ~= 0 and self.jobId or nil)
    end
end

-- Only the farm's own players hear about it. Shared by run() (remote
-- clients) and TheContractorAgency (the host's own).
function TCAgencyEvent.showNotification(notice, worker, jobId)
    if worker == nil or worker.farmId ~= g_currentMission:getFarmId() then
        return
    end
    local NOTICE = TCAgencyEvent.NOTICE
    local text
    if notice == NOTICE.LEFT then
        text = string.format(g_i18n:getText("tc_agency_leftNotification"), worker.name)
    elseif notice == NOTICE.JOINED then
        text = string.format(g_i18n:getText("tc_agency_joinedNotification"), worker.name)
    elseif notice == NOTICE.HALTED then
        local job = jobId ~= nil and g_currentMission.TheContractor.Jobs:getJob(worker.farmId, jobId) or nil
        if job ~= nil then
            text = string.format(g_i18n:getText("tc_agency_haltedNotification"), worker.name, job:getTypeText(),
                job:getLocationText())
        else
            text = string.format(g_i18n:getText("tc_agency_leftNotification"), worker.name)
        end
    end
    if text ~= nil then
        g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_INFO, text)
    end
end
