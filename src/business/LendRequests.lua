-- Farmers borrowing the farm's machines (227), a random event (068). Now and
-- then a farmer the farm's on good terms with (Goodwill.EARN_BANDS) asks to
-- borrow a machine that suits the time of year: a baler at hay time, a
-- plough after harvest, a tractor when everyone's busy (KINDS). It's an Inbox message from them
-- (fromFarmer) with Lend and Decline. Declining costs nothing. Left
-- unanswered for ANSWER_PERIODS, the request lapses, also at no cost.
--
-- Which machine (getEligibleVehicles): one of the farm's own (OWNED, so a
-- courtesy or borrowed machine is out) that's free: nobody in or driving
-- it or what it's hitched to, nothing in its chain on a job, in a cooldown,
-- waiting for parking, hidden, locked or stolen (Theft:isChainBusy), not a
-- customer's repair-contract machine, not a ballast weight, not already lent.
-- An implement kind with a fleet role (121) is only asked for by a farmer
-- whose fleet has none; the others (sprayers, rollers, mulchers) no farmer
-- has. A tractor of any size can be asked for by anyone (a second pair of
-- hands at a busy time), the user's call.
--
-- Lent: checked again (it may have gone out since), unhitched and hidden on
-- every machine (TCEquipmentVisibility, its ballast with it) and locked
-- (TCVehicleLock: never allocated or sold) for LEND_PERIODS. There's no
-- calling it back early (the user's call). Then it's back through the
-- parking queue (062) with FUEL_USED of its tank gone (a drivable only;
-- nothing else, with or without ADS, 099), and the farmer gives LEND_GOODWILL
-- (through Goodwill:earn, so only in the good band or above) and
-- LEND_RELATIONSHIP. No longer free when Lend is pressed: a message saying
-- so, nothing more.
--
-- State: none of its own. The incident's data (saved and synced by 068) has
-- the vehicle's object id and uniqueId, its name, the farmer and the kind.
-- So 068 covers remapVehicle (vehicleId is a VEHICLE_DATA_KEYS field),
-- remapDates (the return day is the incident's nextStageDay), forgetFarm,
-- and Farmers:replacePersonReferences (data.farmerId) for a retirement.
-- Every machine reads what's lent off the open incidents (isLentOut).

TheContractorLendRequests = {}
TheContractorLendRequests_mt = Class(TheContractorLendRequests)

TheContractorLendRequests.EVENT_TYPE = "lendRequest"
TheContractorLendRequests.MESSAGE_KIND = "lendRequest"

-- About one request every three months while there's something to ask for.
TheContractorLendRequests.RATE_PER_PERIOD = 0.4
TheContractorLendRequests.COOLDOWN_PERIODS = 2
-- How long the request stands, and how long the farmer keeps the machine.
TheContractorLendRequests.ANSWER_PERIODS = { 0.15, 0.15 }
TheContractorLendRequests.LEND_PERIODS = { 0.15, 0.3 }
-- The share of a drivable's fuel the farmer uses.
TheContractorLendRequests.FUEL_USED = { 0.2, 0.5 }
-- What the farmer gives back for it (225's biggest lump; FAVOUR_GAIN is 10).
TheContractorLendRequests.LEND_GOODWILL = 15
TheContractorLendRequests.LEND_RELATIONSHIP = 3
TheContractorLendRequests.REASON = "lentMachine"

TheContractorLendRequests.STAGE = {
    ASKED = "asked",
    UNANSWERED = "unanswered",
    LENT = "lent",
    BACK = "back",
}
local STAGE = TheContractorLendRequests.STAGE

TheContractorLendRequests.ACTION = {
    LEND = "lend",
    DECLINE = "decline",
}

-- What a farmer may ask for, by month (1 is March): a store category, or a
-- specialization (with ones that rule it out, so a drill with a roller isn't
-- a roller). A kind with a fleet role is asked for only by a farmer without
-- one; tractors have none, so anyone asks. Nor has a sprayer: every farmer
-- has one (251), so nobody would, and it takes in spreaders and tankers.
local ROLE = TheContractorFarmerFleet.ROLE
TheContractorLendRequests.KINDS = {
    { key = "plough", spec = "spec_plow", role = ROLE.PLOUGH,
        periods = { [6] = true, [7] = true, [8] = true, [9] = true } },
    { key = "baler", spec = "spec_baler", role = ROLE.BALER,
        periods = { [3] = true, [4] = true, [5] = true, [6] = true } },
    { key = "mulcher", spec = "spec_mulcher", excludedSpecs = { "spec_cultivator", "spec_plow" },
        periods = { [6] = true, [7] = true, [8] = true, [9] = true } },
    { key = "roller", spec = "spec_roller", soilRoller = true, role = ROLE.ROLLER,
        excludedSpecs = { "spec_sowingMachine", "spec_cultivator", "spec_plow" },
        periods = { [1] = true, [2] = true, [3] = true } },
    { key = "sprayer", spec = "spec_sprayer", excludedSpecs = { "spec_sowingMachine", "spec_cultivator" },
        periods = { [1] = true, [2] = true, [3] = true, [4] = true } },
    { key = "telehandler", category = "TELELOADERVEHICLES", role = ROLE.TELEHANDLER,
        periods = { [4] = true, [5] = true, [6] = true, [7] = true } },
    -- Tractors: spring work and harvest; a large one for autumn's heavy
    -- tillage too.
    { key = "smallTractor", category = "TRACTORSS",
        periods = { [1] = true, [2] = true, [3] = true, [5] = true, [6] = true, [7] = true } },
    { key = "mediumTractor", category = "TRACTORSM",
        periods = { [1] = true, [2] = true, [3] = true, [5] = true, [6] = true, [7] = true } },
    { key = "largeTractor", category = "TRACTORSL",
        periods = { [1] = true, [2] = true, [6] = true, [7] = true, [8] = true, [9] = true } },
}

function TheContractorLendRequests.new()
    local self = {}
    setmetatable(self, TheContractorLendRequests_mt)

    -- tcEvent trigger lendRequest [farmer]: a trigger from the console (any
    -- month), and the farmer who asks (any band). Server-only, not saved.
    self.isConsoleTrigger = false
    self.forcedFarmerId = nil

    return self
end

-- Every machine, at load, before the save loads (068).
function TheContractorLendRequests:register(randomEvents, inbox)
    self.randomEvents = randomEvents
    self.inbox = inbox

    randomEvents:registerEventType(TheContractorLendRequests.EVENT_TYPE, {
        l10nKey = "tc_lendRequest_eventName",
        cooldownPeriods = TheContractorLendRequests.COOLDOWN_PERIODS,
        ratePerPeriod = function(farmId)
            return self:getRatePerPeriod(farmId)
        end,
        canTrigger = function(farmId)
            return self:pickRequest(farmId)
        end,
        stages = {
            { key = STAGE.ASKED, run = function(incident)
                return self:onAsked(incident)
            end },
            { key = STAGE.UNANSWERED, delayPeriods = TheContractorLendRequests.ANSWER_PERIODS,
                run = function(incident)
                    return self:onUnanswered(incident)
                end },
            { key = STAGE.LENT, run = function(incident)
                return self:onLent(incident)
            end },
            { key = STAGE.BACK, delayPeriods = TheContractorLendRequests.LEND_PERIODS, run = function(incident)
                return self:onBack(incident)
            end },
        },
        console = {
            details = "[farmer]",
            prepareTrigger = function(farmId, details)
                return self:prepareTrigger(details)
            end,
            clearTrigger = function()
                self.isConsoleTrigger = false
                self.forcedFarmerId = nil
            end,
        },
    })

    inbox:registerMessageKind(TheContractorLendRequests.MESSAGE_KIND, {
        category = "message",
        chipTone = "info",
        fromFarmer = true,
        onAction = function(farmId, message, actionKey)
            self:onMessageAnswered(message, actionKey)
        end,
        getArgs = function(message)
            return self:getMessageArgs(message)
        end,
    })
end

-- Reading (every machine) ---------------------------------------------------------

local function isLentStage(stage)
    return stage == STAGE.LENT or stage == STAGE.BACK
end

-- The open lend incident a vehicle is out on (but exceptId), or nil.
function TheContractorLendRequests:getLentIncident(vehicleId, exceptId)
    if vehicleId == nil or vehicleId == 0 or self.randomEvents == nil then
        return nil
    end
    for _, incident in pairs(self.randomEvents.incidents) do
        if incident.eventType == TheContractorLendRequests.EVENT_TYPE and isLentStage(incident.stage) and
                incident.data.vehicleId == vehicleId and incident.id ~= exceptId then
            return incident
        end
    end
    return nil
end

-- Lent to a farmer right now (hidden, locked, never in a list of the farm's
-- machines).
function TheContractorLendRequests:isLentOut(vehicleId)
    return self:getLentIncident(vehicleId) ~= nil
end

-- vehicleId -> true for every vehicle lent out right now.
function TheContractorLendRequests:getLentVehicleIds()
    local result = {}
    if self.randomEvents == nil then
        return result
    end
    for _, incident in pairs(self.randomEvents.incidents) do
        local vehicleId = incident.data.vehicleId
        if incident.eventType == TheContractorLendRequests.EVENT_TYPE and isLentStage(incident.stage) and
                vehicleId ~= nil and vehicleId ~= 0 then
            result[vehicleId] = true
        end
    end
    return result
end

-- Vehicles asked for in an open request or lent (so one isn't asked for
-- twice).
function TheContractorLendRequests:getRequestedVehicleIds()
    local result = {}
    if self.randomEvents == nil then
        return result
    end
    for _, incident in pairs(self.randomEvents.incidents) do
        if incident.eventType == TheContractorLendRequests.EVENT_TYPE and incident.data.vehicleId ~= nil then
            result[incident.data.vehicleId] = true
        end
    end
    return result
end

-- A message's args (client), worked out live: the farmer's name, the
-- machine's, and (once it's lent) the day it's back.
function TheContractorLendRequests:getMessageArgs(message)
    local payload = message.payload or {}
    local tc = g_currentMission.TheContractor
    local person = tc.Farmers ~= nil and tc.Farmers:getPerson(payload.farmerId) or nil
    local incident = self.randomEvents ~= nil and self.randomEvents:getIncident(payload.incidentId) or nil
    local returnDay = incident ~= nil and incident.stage == STAGE.BACK and incident.nextStageDay or 0
    return {
        person ~= nil and person.name or g_i18n:getText("tc_inbox_customerUnknown"),
        payload.name or "",
        returnDay > 0 and TCCalendar.formatDay(returnDay) or "",
    }
end

-- Eligibility (server) ------------------------------------------------------------

-- The kind a vehicle is (KINDS), or nil.
function TheContractorLendRequests.getKind(vehicle)
    local category = TCEquipmentClass.getCategory(vehicle)
    for _, kind in ipairs(TheContractorLendRequests.KINDS) do
        if kind.category ~= nil then
            if category == kind.category then
                return kind
            end
        elseif vehicle[kind.spec] ~= nil and vehicle.spec_drivable == nil then
            local excluded = kind.soilRoller and vehicle[kind.spec].isSoilRoller == false
            for _, spec in ipairs(kind.excludedSpecs or {}) do
                if vehicle[spec] ~= nil then
                    excluded = true
                end
            end
            if not excluded then
                return kind
            end
        end
    end
    return nil
end

function TheContractorLendRequests.getKindByKey(key)
    for _, kind in ipairs(TheContractorLendRequests.KINDS) do
        if kind.key == key then
            return kind
        end
    end
    return nil
end

-- The top of what a vehicle's hitched to (itself if nothing).
local function getRoot(vehicle)
    local root = vehicle
    for _ = 1, 10 do
        local attacher = root.getAttacherVehicle ~= nil and root:getAttacherVehicle() or nil
        if attacher == nil then
            return root
        end
        root = attacher
    end
    return root
end

-- Whether one of the farm's vehicles is free to lend. exceptId: the
-- request being lent now (it's at its lent stage already).
function TheContractorLendRequests:isLendable(farmId, vehicle, jobVehicleIds, exceptId)
    if vehicle == nil or vehicle.isDeleted or vehicle.getOwnerFarmId == nil or vehicle:getOwnerFarmId() ~= farmId or
            vehicle.propertyState ~= VehiclePropertyState.OWNED or vehicle.isPallet or
            TheContractorLendRequests.getKind(vehicle) == nil then
        return false
    end
    if TCBallast.isWeight(vehicle) or TheContractorRepairContracts.isContractVehicle(vehicle) or
            TheContractorCourtesyVehicle.isLentToFarm(vehicle) then
        return false
    end
    local vehicleId = NetworkUtil.getObjectId(vehicle)
    if vehicleId == nil or self:getLentIncident(vehicleId, exceptId) ~= nil then
        return false
    end
    local root = getRoot(vehicle)
    local tc = g_currentMission.TheContractor
    return not TheContractorTheft.isInUse(root) and not TheContractorTheft.isInUse(vehicle) and
        not tc.Theft:isChainBusy(TheContractorTheft.getChain(root), jobVehicleIds or TheContractorTheft.getJobVehicleIds())
end

-- The farm's vehicles a farmer could ask for this month ({ vehicle, kind }),
-- all of them when anyMonth. A vehicle already asked for is left out.
function TheContractorLendRequests:getEligibleVehicles(farmId, anyMonth)
    local result = {}
    local jobVehicleIds = TheContractorTheft.getJobVehicleIds()
    local requested = self:getRequestedVehicleIds()
    local period = g_currentMission.environment.currentPeriod
    for _, vehicle in ipairs(g_currentMission.vehicleSystem.vehicles) do
        local kind = not vehicle.isDeleted and TheContractorLendRequests.getKind(vehicle) or nil
        if kind ~= nil and (anyMonth or kind.periods[period]) and
                not requested[NetworkUtil.getObjectId(vehicle)] and self:isLendable(farmId, vehicle, jobVehicleIds) then
            table.insert(result, { vehicle = vehicle, kind = kind })
        end
    end
    return result
end

-- Whether a farmer has nothing of a kind's fleet role.
function TheContractorLendRequests.lacksKind(farmer, kind)
    return kind.role == nil or #TheContractorFarmerFleet.getMachinesByRole(farmer, kind.role) == 0
end

-- The farmers who'd ask: on good terms (the bands goodwill's earned in).
local function getAskingFarmers(farmId)
    local tc = g_currentMission.TheContractor
    local result = {}
    if tc.Farmers == nil or tc.Relationships == nil then
        return result
    end
    for _, farmer in ipairs(tc.Farmers:getFarmers()) do
        local band = TheContractorRelationships.getBand(tc.Relationships:getScore(farmId, farmer.id)).key
        if not farmer.isOfficial and TheContractorGoodwill.EARN_BANDS[band] then
            table.insert(result, farmer)
        end
    end
    return result
end

-- Every { farmer, vehicle, kind } a request could be: farmers (default:
-- those on good terms), this month's kinds unless anyMonth.
function TheContractorLendRequests:getCandidates(farmId, farmers, anyMonth)
    local result = {}
    local vehicles = self:getEligibleVehicles(farmId, anyMonth)
    if #vehicles == 0 then
        return result
    end
    for _, farmer in ipairs(farmers or getAskingFarmers(farmId)) do
        for _, entry in ipairs(vehicles) do
            if TheContractorLendRequests.lacksKind(farmer, entry.kind) then
                table.insert(result, { farmer = farmer, vehicle = entry.vehicle, kind = entry.kind })
            end
        end
    end
    return result
end

-- Expected requests a month (068): nothing with nothing to ask for.
function TheContractorLendRequests:getRatePerPeriod(farmId)
    if #self:getCandidates(farmId) == 0 then
        return 0
    end
    return TheContractorLendRequests.RATE_PER_PERIOD
end

-- canTrigger (068): the request's data, or nil. From the console, any
-- month, and a farmer named there asks whatever the band.
function TheContractorLendRequests:pickRequest(farmId, random)
    random = random or math.random
    local candidates
    if self.forcedFarmerId ~= nil then
        local farmer = g_currentMission.TheContractor.Farmers:getPerson(self.forcedFarmerId)
        candidates = farmer ~= nil and self:getCandidates(farmId, { farmer }, true) or {}
    else
        candidates = self:getCandidates(farmId, nil, self.isConsoleTrigger)
    end
    if #candidates == 0 then
        return nil
    end
    local picked = candidates[random(1, #candidates)]
    local vehicle = picked.vehicle
    return {
        vehicleId = NetworkUtil.getObjectId(vehicle),
        vehicleUniqueId = vehicle.getUniqueId ~= nil and vehicle:getUniqueId() or "",
        name = vehicle:getFullName(),
        farmerId = picked.farmer.id,
        kind = picked.kind.key,
    }
end

-- Console (server): tcEvent trigger lendRequest [farmer].
function TheContractorLendRequests:prepareTrigger(details)
    self.isConsoleTrigger = true
    if #details == 0 then
        return nil
    end
    local wanted = table.concat(details, " ")
    local farmers = g_currentMission.TheContractor.Farmers
    local id = tonumber(wanted)
    local person = nil
    if id ~= nil then
        person = farmers:getPerson(id)
    else
        for _, candidate in ipairs(farmers:getFarmers()) do
            if string.lower(candidate.name) == string.lower(wanted) then
                person = candidate
            end
        end
    end
    if person == nil or person.isOfficial then
        return string.format("Error: no farmer called %s (tcFarmer list lists them).", wanted)
    end
    self.forcedFarmerId = person.id
    return nil
end

-- Stages (server) ------------------------------------------------------------------

local function getLiveVehicle(vehicleId)
    local vehicle = vehicleId ~= nil and vehicleId ~= 0 and NetworkUtil.getObject(vehicleId) or nil
    if vehicle == nil or vehicle.isDeleted then
        return nil
    end
    return vehicle
end

function TheContractorLendRequests:postMessage(incident, titleKey, bodyKey, actions)
    local data = incident.data
    local person = g_currentMission.TheContractor.Farmers:getPerson(data.farmerId)
    return self.inbox:postMessage(incident.farmId, TheContractorLendRequests.MESSAGE_KIND, titleKey, bodyKey,
        { person ~= nil and person.name or "", data.name, "" }, actions,
        { incidentId = incident.id, farmerId = data.farmerId, name = data.name })
end

function TheContractorLendRequests:onAsked(incident)
    local data = incident.data
    if g_currentMission.TheContractor.Farmers:getPerson(data.farmerId) == nil then
        return TheContractorRandomEvents.DONE
    end
    data.messageId = self:postMessage(incident, "tc_lendRequest_askTitle", "tc_lendRequest_askBody", {
        { key = TheContractorLendRequests.ACTION.LEND, textKey = "tc_lendRequest_lendButton" },
        { key = TheContractorLendRequests.ACTION.DECLINE, textKey = "tc_inbox_declineButton" },
    })
    TCLog.info("TheContractor: farm %d incident %d: farmer #%d asks to borrow %s (%d, %s)", incident.farmId,
        incident.id, data.farmerId, data.name, data.vehicleId, data.kind)
    return nil
end

-- Nobody answered: it lapses, at no cost.
function TheContractorLendRequests:onUnanswered(incident)
    if incident.data.messageId ~= nil then
        self.inbox:removeMessage(incident.data.messageId)
        incident.data.messageId = nil
    end
    TCLog.info("TheContractor: farm %d incident %d: borrow request lapsed", incident.farmId, incident.id)
    return TheContractorRandomEvents.DONE
end

-- The request's answer. The inbox takes the message down after this.
function TheContractorLendRequests:onMessageAnswered(message, actionKey)
    local incident = self.randomEvents:getIncident(message.payload ~= nil and message.payload.incidentId or nil)
    if incident == nil or incident.eventType ~= TheContractorLendRequests.EVENT_TYPE or
            incident.stage ~= STAGE.UNANSWERED then
        return
    end
    incident.data.messageId = nil
    if actionKey == TheContractorLendRequests.ACTION.LEND then
        self.randomEvents:goToStage(incident, STAGE.LENT)
    else
        TCLog.info("TheContractor: farm %d incident %d: borrow request declined", incident.farmId, incident.id)
        self.randomEvents:closeIncident(incident)
    end
end

function TheContractorLendRequests:onLent(incident)
    local data = incident.data
    local vehicle = getLiveVehicle(data.vehicleId)
    local farmer = g_currentMission.TheContractor.Farmers:getPerson(data.farmerId)
    if farmer == nil then
        return TheContractorRandomEvents.DONE
    end
    if vehicle == nil or not self:isLendable(incident.farmId, vehicle, nil, incident.id) then
        self:postMessage(incident, "tc_lendRequest_notFreeTitle", "tc_lendRequest_notFreeBody", nil)
        TCLog.info("TheContractor: farm %d incident %d: %s isn't free to lend any more", incident.farmId,
            incident.id, data.name)
        return TheContractorRandomEvents.DONE
    end

    TCJobSiteSetup.unhitchVehicles({ data.vehicleId })
    TCEquipmentVisibility.setVisibleEverywhere({ data.vehicleId }, false)
    -- The incident's open at a lent stage on this machine, so the lock sees it.
    TCVehicleLock.refresh()
    -- Its return day is read live (getMessageArgs), once 068 has entered BACK.
    self:postMessage(incident, "tc_lendRequest_lentTitle", "tc_lendRequest_lentBody", nil)
    TCLog.info("TheContractor: farm %d incident %d: %s lent to farmer #%d", incident.farmId, incident.id, data.name,
        data.farmerId)
    return nil
end

-- Back: its fuel used, through the parking queue, and the farmer's thanks.
function TheContractorLendRequests:onBack(incident, random)
    random = random or math.random
    local data = incident.data
    local tc = g_currentMission.TheContractor
    local vehicle = getLiveVehicle(data.vehicleId)
    if vehicle == nil then
        TCVehicleLock.refresh()
        return TheContractorRandomEvents.DONE
    end

    local F = TheContractorLendRequests.FUEL_USED
    local used = TheContractorLendRequests.useFuel(vehicle, incident.farmId, F[1] + (F[2] - F[1]) * random())
    -- Still hidden, so it joins the parking queue like equipment back from a
    -- job (062).
    tc.Parking:returnHiddenVehicles(incident.farmId, { data.vehicleId })

    local farmer = tc.Farmers:getPerson(data.farmerId)
    if farmer ~= nil then
        tc.Goodwill:earn(incident.farmId, farmer, TheContractorLendRequests.LEND_GOODWILL,
            TheContractorLendRequests.REASON)
        tc.Relationships:adjust(incident.farmId, farmer.id, TheContractorLendRequests.LEND_RELATIONSHIP,
            TheContractorLendRequests.REASON)
        self:postMessage(incident, "tc_lendRequest_returnedTitle", "tc_lendRequest_returnedBody", nil)
    end
    TCLog.info("TheContractor: farm %d incident %d: %s back from farmer #%d, %.0f l of fuel used", incident.farmId,
        incident.id, data.name, data.farmerId, used)
    return TheContractorRandomEvents.DONE
end

-- Takes share (0-1) of a drivable's fuel (its own tank's fill type: FS25_RedDiesel's
-- too). Returns the litres taken; nothing for an implement.
function TheContractorLendRequests.useFuel(vehicle, farmId, share)
    local consumer = TCJobSupplies.getDieselConsumer(vehicle)
    if consumer == nil or vehicle.getFillUnitFillLevel == nil or vehicle.addFillUnitFillLevel == nil then
        return 0
    end
    local liters = vehicle:getFillUnitFillLevel(consumer.fillUnitIndex) * share
    if liters <= 0 then
        return 0
    end
    return -(vehicle:addFillUnitFillLevel(farmId, consumer.fillUnitIndex, -liters, consumer.fillType,
        ToolType.UNDEFINED, nil) or 0)
end

-- Saved vehicles (server) ------------------------------------------------------------

-- Once, after the save's vehicles exist: each request's vehicle's object id
-- from its uniqueId, and a lent one hidden again (vehicles load in view).
-- A vehicle that's gone is left at 0: a request then finds it not free, and
-- a loan just ends.
function TheContractorLendRequests:resolveSavedVehicles()
    if self.randomEvents == nil then
        return
    end
    local hidden = {}
    for _, incident in pairs(self.randomEvents.incidents) do
        if incident.eventType == TheContractorLendRequests.EVENT_TYPE then
            local uniqueId = incident.data.vehicleUniqueId
            local vehicleId = uniqueId ~= nil and uniqueId ~= "" and TCVehicleIds.getObjectId(uniqueId) or nil
            incident.data.vehicleId = vehicleId or 0
            if vehicleId ~= nil and isLentStage(incident.stage) then
                table.insert(hidden, vehicleId)
            end
        end
    end
    if #hidden > 0 then
        TCEquipmentVisibility.setVisibleEverywhere(hidden, false)
        TCVehicleLock.refresh()
    end
end
