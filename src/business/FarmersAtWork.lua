-- 250: the map's farmers (110) out working their own fields, with their own
-- machines (121's fleet), driven by vanilla's AI. One at a time (MAX_AT_WORK),
-- with the farmersWorkFields setting on.
--
-- Work is picked on the hour, with nobody out, from FIRST_HOUR to
-- LAST_START_HOUR: first the offers players let go (self.rejected, oldest
-- first), then at random from whatever's doable today and isn't on offer,
-- leaving alone a kind of work with fewer than MIN_FIELDS_LEFT fields that
-- need it, so there's always some left to offer. Vanilla's own monthly field
-- work is left as it is. At END_HOUR (or midnight, if time jumps) whatever's
-- left of the field is painted done, so a month's growth never finds it
-- half worked.
--
-- An outing (self.outing, nil with nobody out), the same on every machine:
--   { farmerId, fieldId, work (a WORK key, a JOB_TYPES one), stage (STAGE),
--     vehicleIds (object ids: the one that drives first, then what's
--     hitched to it), machineIds (the fleet's, in the same order; 251: 0
--     for one that's leased) }
-- The server also keeps fruitTypeIndex, hasStarted (its AI's been driving:
-- the field's painted done when it ends), startState (251: the spray or weed
-- level it started from, as a job's), leased (251: index -> the machine,
-- TCLeasedKit's), reason (why it ended), startedAt
-- (g_time), emptiedLiters, isManual (sent by the console), needsLoad (from a
-- save, its machines still to come out) and the live aiJob on it.
--
-- 262: what's mown lies on the field till the machines have gone, then goes
-- with them, as if carted off (CARTED, clearCutCrop). The field's protected
-- until then, so nobody's offered work on grass that's about to go.
--
-- The machines are nobody's (farm 0, MISSION state, as 187's kit) and are
-- never saved: the outing is, and they come out again after a load. They
-- come and go with no player within VIEW_DISTANCE. The engine's half
-- (loading, hitching, driving, vanilla's hooks) is TCFarmerFieldAI. What
-- reads the outing: TCFieldAccess (its machines may work its field),
-- Jobs:isFieldProtected, TCJobFieldMask, TCVehicleLock, TCYardFarmers,
-- TCPrecisionFarming, TCSoilFertilizer and
-- TheContractorFarmerFleet.isMachineOut.

TheContractorFarmersAtWork = {}
TheContractorFarmersAtWork_mt = Class(TheContractorFarmersAtWork)

TheContractorFarmersAtWork.MAX_AT_WORK = 1

TheContractorFarmersAtWork.STAGE = {
    LOADING = "loading",
    SETTLING = "settling",
    WORKING = "working",
    -- Over, the machines waiting for nobody to be near.
    LEAVING = "leaving",
}
local STAGE = TheContractorFarmersAtWork.STAGE

-- They set off on the hour from the first to the last, and are done by the end.
TheContractorFarmersAtWork.FIRST_HOUR = 8
TheContractorFarmersAtWork.LAST_START_HOUR = 18
TheContractorFarmersAtWork.END_HOUR = 23
-- A kind of work with fewer fields left than this that need it is the
-- player's (offers they've let go aside).
TheContractorFarmersAtWork.MIN_FIELDS_LEFT = 3
-- How near (m) a player can be for the machines to come or go.
TheContractorFarmersAtWork.VIEW_DISTANCE = 300
-- How many choices are tried in an hour (each looks for a spot).
TheContractorFarmersAtWork.MAX_TRIES = 5
-- How many month changes an offer that's been let go is remembered for.
TheContractorFarmersAtWork.REJECTED_MONTHS = 2
-- How often (ms) machines waiting to leave look round for players.
TheContractorFarmersAtWork.LEAVE_CHECK_MS = 1000
TheContractorFarmersAtWork.SAVE_KEY = "TheContractor.farmersAtWork"

-- What a farmer can do, by job type: the fleet roles that do it, the first
-- they have free. A combine drives itself, its header the attachment; the
-- rest go on the farmer's strongest medium tractor (what 226 holds their
-- implements to).
TheContractorFarmersAtWork.WORK = {
    harvest = { "combine" },
    -- 262.
    mow = { "mower" },
    cultivate = { "cultivator" },
    plow = { "plough" },
    sow = { "seedDrill" },
    -- 251.
    fertilize = { "spreader", "sprayer" },
    lime = { "spreader" },
    herbicide = { "sprayer" },
    weed = { "weeder" },
    hoe = { "weeder" },
    roll = { "roller" },
}
TheContractorFarmersAtWork.WORK_ORDER = { "harvest", "mow", "cultivate", "plow", "sow", "fertilize", "lime",
    "herbicide", "weed", "hoe", "roll" }
-- 251: what goes in the tank, the first the machine takes (fill type names).
TheContractorFarmersAtWork.PRODUCTS = {
    fertilize = { "FERTILIZER", "LIQUIDFERTILIZER" },
    lime = { "LIME" },
    herbicide = { "HERBICIDE" },
}
-- 251: work whose field's laid out first, as a job's is at its allocation
-- (TCFieldPreparation.prepareFieldForJob: even weeds, a roller level).
TheContractorFarmersAtWork.PREPARED = { fertilize = true, lime = true, herbicide = true, weed = true, hoe = true,
    roll = true }
-- Work that isn't started in the wet.
TheContractorFarmersAtWork.DRY_WORK = { harvest = true, mow = true, herbicide = true, fertilize = true,
    lime = true }
-- 262: work whose cut crop goes with the farmer.
TheContractorFarmersAtWork.CARTED = { mow = true }

function TheContractorFarmersAtWork.new()
    local self = setmetatable({}, TheContractorFarmersAtWork_mt)
    self.outing = nil
    -- Server: offers players let go, oldest first, one a field and work:
    -- { fieldId, work, fruitTypeIndex (a harvest's), months }.
    self.rejected = {}
    -- Server, not saved: the day a farmer was last on a field, so they
    -- don't go over the same one all day; what's failed today
    -- ("field|work" -> day); and the models found not to do a crop.
    self.workedDays = {}
    self.failedDays = {}
    self.unsuited = {}
    -- 251: work whose machines never got going today, "field|work" -> {
    -- day, count, ids (the farmer's own machines, but tractors), keys
    -- (getUnsuitedKey's) }: another try takes others.
    self.falseStarts = {}
    -- 262, server: a saved field's cut crop still to go, { fieldId, work,
    -- fruitTypeIndex }, till the first update after a load.
    self.owedCrop = nil
    self.sinceLeaveCheckMs = 0
    -- Server: the engine's half (the tests swap it).
    self.engine = TCFarmerFieldAI
    return self
end

function TheContractorFarmersAtWork.getInstance()
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    return tc ~= nil and tc.FarmersAtWork or nil
end

function TheContractorFarmersAtWork:startTicks()
    if not g_currentMission:getIsServer() then
        return
    end
    g_messageCenter:subscribe(MessageType.HOUR_CHANGED, self.onHourChanged, self)
    g_messageCenter:subscribe(MessageType.DAY_CHANGED, self.onDayChanged, self)
    g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, self.onPeriodChanged, self)
    g_messageCenter:subscribe(MessageType.FARMLAND_OWNER_CHANGED, self.onFarmlandOwnerChanged, self)
end

function TheContractorFarmersAtWork:stopTicks()
    g_messageCenter:unsubscribeAll(self)
end

local function getToday()
    return g_currentMission.environment.currentMonotonicDay
end

-- Reading the outing (every machine) ---------------------------------------------------

function TheContractorFarmersAtWork:isFieldInUse(fieldId)
    return self.outing ~= nil and fieldId ~= nil and self.outing.fieldId == fieldId
end

-- The field being worked, or nil: not once the work's over, though the
-- machines may still be standing there (TCJobFieldMask: it grows again).
function TheContractorFarmersAtWork:getWorkedFieldId()
    if self.outing == nil or self.outing.stage == STAGE.LEAVING then
        return nil
    end
    return self.outing.fieldId
end

-- Whether a farmer's out at work, so not in their yard.
function TheContractorFarmersAtWork:isFarmerOut(farmerId)
    return self:getWorkedFieldId() ~= nil and self.outing.farmerId == farmerId
end

function TheContractorFarmersAtWork:getVehicleIds()
    return self.outing ~= nil and self.outing.vehicleIds or {}
end

function TheContractorFarmersAtWork:isVehicleOurs(vehicleId)
    for _, id in ipairs(self:getVehicleIds()) do
        if id == vehicleId then
            return true
        end
    end
    return false
end

function TheContractorFarmersAtWork:isMachineOut(farmerId, machineId)
    local outing = self.outing
    if outing == nil or outing.farmerId ~= farmerId then
        return false
    end
    for _, id in ipairs(outing.machineIds) do
        if id == machineId then
            return true
        end
    end
    return false
end

-- The farmer who's out, or nil.
function TheContractorFarmersAtWork:getFarmer()
    if self.outing == nil then
        return nil
    end
    return g_currentMission.TheContractor.Farmers:getPerson(self.outing.farmerId)
end

-- Planning (server) -------------------------------------------------------------------------

-- The farmer's machines for this work, the one that drives first, or nil
-- if they haven't got them (or one's out already). isOut(farmerId,
-- machineId), getPower(xmlFilename).
function TheContractorFarmersAtWork.pickMachines(farmer, work, isOut, getPower)
    local F = TheContractorFarmerFleet
    local roles = TheContractorFarmersAtWork.WORK[work]
    if farmer == nil or roles == nil then
        return nil
    end
    local tool, role = nil, nil
    for _, candidate in ipairs(roles) do
        for _, machine in ipairs(F.getMachinesByRole(farmer, candidate)) do
            if tool == nil and not isOut(farmer.id, machine.id) and
                    TheContractorFarmersAtWork.isRightTool(machine, work) then
                tool, role = machine, candidate
            end
        end
    end
    if tool == nil then
        return nil
    end
    if role == F.ROLE.COMBINE then
        local header = F.getAttachment(farmer, tool)
        if header == nil or isOut(farmer.id, header.id) then
            return nil
        end
        return { tool, header }
    end
    local tractor = TheContractorFarmersAtWork.getTractors(farmer, isOut, getPower)[1]
    return tractor ~= nil and { tractor, tool } or nil
end

-- 251: a tine weeder weeds and a hoe hoes; anything else is what its role is.
function TheContractorFarmersAtWork.isRightTool(machine, work)
    if work ~= "weed" and work ~= "hoe" then
        return true
    end
    local info = TheContractorFarmerFleet.getModelFileInfo(machine.xmlFilename)
    return info ~= nil and info.isHoe == (work == "hoe")
end

-- The farmer's medium tractors that are free, strongest first.
function TheContractorFarmersAtWork.getTractors(farmer, isOut, getPower)
    local tractors = {}
    for _, machine in ipairs(TheContractorFarmerFleet.getMachinesByRole(farmer,
            TheContractorFarmerFleet.ROLE.MEDIUM_TRACTOR)) do
        if not isOut(farmer.id, machine.id) then
            table.insert(tractors, machine)
        end
    end
    table.sort(tractors, function(a, b)
        local powerA, powerB = getPower(a.xmlFilename) or 0, getPower(b.xmlFilename) or 0
        if powerA ~= powerB then
            return powerA > powerB
        end
        return a.id < b.id
    end)
    return tractors
end

-- 251: whether the farmer has a machine of their own, out or not, that may
-- do this crop: then they wait for it rather than lease.
function TheContractorFarmersAtWork:hasOwnFor(farmer, work, fruitTypeIndex, falseStart)
    local machines = TheContractorFarmersAtWork.pickMachines(farmer, work, function() return false end,
        TheContractorFarmerFleet.getModelPower)
    return machines ~= nil and self:maySuit(machines, work, fruitTypeIndex, falseStart)
end

-- Whether nothing says these machines can't do the crop: what they were
-- found to be, or their file. falseStart: today's on this field, optional.
function TheContractorFarmersAtWork:maySuit(machines, work, fruitTypeIndex, falseStart)
    local key = TheContractorFarmersAtWork.getUnsuitedKey(machines, work, fruitTypeIndex)
    if self.unsuited[key] or (falseStart ~= nil and falseStart.keys[key]) then
        return false
    end
    return (work ~= "harvest" and work ~= "sow") or
        TCLeasedKit.canDo(work, machines[2].xmlFilename, fruitTypeIndex) ~= false
end

-- The machines for work on a field: the farmer's own, or (251) leased for a
-- crop theirs can't do. nil, and why (plain text), with none.
function TheContractorFarmersAtWork:chooseMachines(farmer, work, fruitTypeIndex, field)
    local getPower = TheContractorFarmerFleet.getModelPower
    local falseStart = self:getFalseStart(field:getId(), work)
    local function isOut(farmerId, machineId)
        return (falseStart ~= nil and falseStart.ids[machineId]) or
            TheContractorFarmerFleet.isMachineOut(farmerId, machineId)
    end
    local machines = TheContractorFarmersAtWork.pickMachines(farmer, work, isOut, getPower)
    if machines ~= nil and self:maySuit(machines, work, fruitTypeIndex, falseStart) then
        return machines
    end
    if work ~= "harvest" and work ~= "sow" then
        return nil, machines == nil and "the farmer hasn't the machines free" or "their machines can't do it"
    end
    if self:hasOwnFor(farmer, work, fruitTypeIndex, falseStart) then
        return nil, "the farmer's own machines are out"
    end
    machines = TCLeasedKit.pick(farmer, work, fruitTypeIndex, field:getAreaHa(), isOut, getPower, function(choice)
        local key = TheContractorFarmersAtWork.getUnsuitedKey(choice, work, fruitTypeIndex)
        return self.unsuited[key] == true or (falseStart ~= nil and falseStart.keys[key] == true)
    end, math.random)
    if machines == nil then
        return nil, "their machines can't do this crop and there are none to lease for it"
    end
    return machines
end

-- Why this work can't be done on a field now (plain text, for the log and
-- the console), or nil and its crop (harvest, mow and sow only). isRead: its state's
-- just been read (refreshFieldStates).
function TheContractorFarmersAtWork.getFieldProblem(field, work, isRead)
    local G = TheContractorJobGeneration
    local jobDef = G.JOB_TYPES[work]
    if not isRead then
        TCPrecisionFarming.updateFieldState(field)
        if work == "sow" then
            G.planCrop(field)
        end
    end
    if G.getTypeRejection(nil, jobDef) ~= nil or not G.isFieldEligible(field, jobDef) then
        return "the field doesn't need it"
    end
    if work == "harvest" then
        local fieldState = field:getFieldState()
        local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
        if not TCCropPrediction.isHarvestReadyState(fruitType, fieldState.growthState) then
            return "its crop isn't ready"
        end
        return nil, fieldState.fruitTypeIndex
    elseif work == "mow" then
        return nil, field:getFieldState().fruitTypeIndex
    elseif work == "sow" then
        local planned = field:getPlannedFruitTypeIndex()
        if planned == nil or planned == FruitType.UNKNOWN then
            return "there's nothing to sow this month"
        end
        return nil, planned
    end
    return nil, nil
end

-- What a model's been found not to do: its tool (the header, the drill; a
-- harvester that needs none itself), the work and the crop.
function TheContractorFarmersAtWork.getUnsuitedKey(machines, work, fruitTypeIndex)
    return string.format("%s|%s|%d", (machines[2] or machines[1]).xmlFilename, work, fruitTypeIndex or 0)
end

-- Server: a field's farmer sent out to do `work` on it. isManual: by the
-- console, so in anyone's view, and whatever the farmer's up to. Returns
-- nil, or why not (plain text). forcedFruitTypeIndex: the console's crop to
-- sow, whatever the field's state or plan (its ground's made ready).
function TheContractorFarmersAtWork:trySend(fieldId, work, isManual, isRead, forcedFruitTypeIndex)
    if self.outing ~= nil then
        return string.format("a farmer's already out, on field %s", TCFieldIds.getName(self.outing.fieldId))
    end
    local tc = g_currentMission.TheContractor
    local field = g_fieldManager:getFieldById(fieldId)
    if field == nil then
        return "there's no such field"
    end
    if field:getHasOwner() then
        return "it belongs to a player's farm"
    end
    if tc.Jobs:isFieldProtected(fieldId) then
        return "it has a job, an offer or a day out on it"
    end
    local farmer = tc.Farmers:getPerson(tc.Farmers:getCustomerIdForField(fieldId))
    if farmer == nil or farmer.isOfficial then
        return "it isn't a farmer's"
    end
    if not isManual and TheContractorFarmersAtWork.isFarmerBusy(farmer) then
        return "its farmer's busy"
    end
    local problem, fruitTypeIndex = nil, forcedFruitTypeIndex
    if forcedFruitTypeIndex == nil then
        problem, fruitTypeIndex = TheContractorFarmersAtWork.getFieldProblem(field, work, isRead)
    end
    if problem ~= nil then
        return problem
    end
    local machines
    machines, problem = self:chooseMachines(farmer, work, fruitTypeIndex, field)
    if machines == nil then
        return problem
    end
    local outing = { farmerId = farmer.id, fieldId = fieldId, work = work, stage = STAGE.LOADING, vehicleIds = {},
        machineIds = {}, fruitTypeIndex = fruitTypeIndex, emptiedLiters = 0, isManual = isManual, leased = {},
        isForced = forcedFruitTypeIndex ~= nil,
        startState = TheContractorJobGeneration.getFieldStartState(field, TheContractorJobGeneration.JOB_TYPES[work]) }
    for i, machine in ipairs(machines) do
        outing.machineIds[i] = machine.id or 0
        if machine.id == nil then
            outing.leased[i] = machine
        end
    end
    outing.toolKey = TheContractorFarmersAtWork.getUnsuitedKey(machines, work, fruitTypeIndex)
    self.outing = outing
    problem = self.engine.load(self, outing, machines, not isManual)
    if problem ~= nil then
        self.outing = nil
        return problem
    end
    TCLog.info("TheContractor: farmer #%d off to field %d (%s)", farmer.id, fieldId, work)
    self:sync()
    return nil
end

-- Server: the console's: `work` on a field, or (nil) the first it needs
-- that its farmer can do. fruitTypeIndex: trySend's forced crop, optional.
-- Returns nil, or why not (plain text).
function TheContractorFarmersAtWork:sendOut(fieldId, work, fruitTypeIndex)
    local problems = {}
    for _, candidate in ipairs(work ~= nil and { work } or TheContractorFarmersAtWork.WORK_ORDER) do
        local problem = self:trySend(fieldId, candidate, true, false, fruitTypeIndex)
        if problem == nil then
            return nil
        end
        table.insert(problems, string.format("%s: %s", candidate, problem))
    end
    return string.format("Nobody can go to field %s. %s.", TCFieldIds.getName(fieldId), table.concat(problems, "; "))
end

-- Whether a farmer has something else on: waiting by a machine of theirs
-- (114's getMachineJob).
function TheContractorFarmersAtWork.isFarmerBusy(farmer)
    return TCYardFarmers.getMachineJob(farmer, g_currentMission.TheContractor.Jobs) ~= nil
end

-- Whether a public day out's on today (163): the farmers are at it.
function TheContractorFarmersAtWork.isDayOut()
    local publicEvents = g_currentMission.TheContractor.PublicEvents
    local _, event = nil, nil
    if publicEvents ~= nil then
        _, event = publicEvents:getActive()
    end
    return event ~= nil and event.day == getToday()
end

-- Choosing work (server) -------------------------------------------------------------------

function TheContractorFarmersAtWork.isEnabled()
    local settings = g_currentMission.TheContractor.Settings
    return settings ~= nil and settings:get("farmersWorkFields") == true
end

-- An offer's been turned down, has run out or was lost on its quote
-- (Jobs:onJobDeclined): its farmer may do the work themselves.
function TheContractorFarmersAtWork:onJobDeclined(job, reason)
    if TheContractorFarmersAtWork.WORK[job.jobType] == nil or TheContractorRelationships.isBlameless(reason) or
            job:isOwnField() or job.customerFarmId ~= nil or not TheContractorFarmersAtWork.isEnabled() then
        return
    end
    for _, entry in ipairs(self.rejected) do
        if entry.fieldId == job.fieldId and entry.work == job.jobType then
            entry.months = 0
            return
        end
    end
    table.insert(self.rejected, { fieldId = job.fieldId, work = job.jobType, months = 0,
        fruitTypeIndex = job.jobType == "harvest" and job:getFruitTypeIndex() or nil })
end

-- Whether an offer that was let go is no use any more: the field's sold, or
-- no longer needs the work (a harvest: its crop's gone).
function TheContractorFarmersAtWork.isRejectedOver(entry, field)
    if field == nil or field:getHasOwner() then
        return true
    end
    if not TheContractorJobGeneration.isFieldEligible(field, TheContractorJobGeneration.JOB_TYPES[entry.work]) then
        return true
    end
    return entry.fruitTypeIndex ~= nil and field:getFieldState().fruitTypeIndex ~= entry.fruitTypeIndex
end

function TheContractorFarmersAtWork:hasFailedToday(fieldId, work)
    return self.failedDays[fieldId .. "|" .. work] == getToday()
end

-- What a farmer could do now, best first: { fieldId, work }. The offers
-- that were let go (one that's over is forgotten), then everything else
-- shuffled (random(1, n)).
function TheContractorFarmersAtWork:getChoices(random)
    local tc = g_currentMission.TheContractor
    local G = TheContractorJobGeneration
    G.refreshFieldStates()
    local isWet = TCShelter.isWet
    local choices, isRejected = {}, {}

    for i = #self.rejected, 1, -1 do
        local entry = self.rejected[i]
        -- A protected field's state isn't fresh: another farm may have it.
        if not tc.Jobs:isFieldProtected(entry.fieldId) and
                TheContractorFarmersAtWork.isRejectedOver(entry, g_fieldManager:getFieldById(entry.fieldId)) then
            table.remove(self.rejected, i)
        end
    end
    for _, entry in ipairs(self.rejected) do
        isRejected[entry.fieldId .. "|" .. entry.work] = true
        -- 277: tillage let go in the autumn isn't done on frozen ground.
        if not (isWet and TheContractorFarmersAtWork.DRY_WORK[entry.work]) and
                not G.isFrozenOut(G.JOB_TYPES[entry.work], getToday()) and
                not self:hasFailedToday(entry.fieldId, entry.work) then
            table.insert(choices, { fieldId = entry.fieldId, work = entry.work })
        end
    end

    local others = {}
    for _, work in ipairs(TheContractorFarmersAtWork.WORK_ORDER) do
        local needing = {}
        for _, field in ipairs(isWet and TheContractorFarmersAtWork.DRY_WORK[work] and {} or g_fieldManager:getFields()) do
            local fieldId = field:getId()
            if not field:getHasOwner() and not tc.Jobs:isFieldProtected(fieldId) and
                    TheContractorFarmersAtWork.getFieldProblem(field, work, true) == nil and
                    tc.JobGeneration:isDoableOnDay(field, G.JOB_TYPES[work], getToday()) then
                table.insert(needing, fieldId)
            end
        end
        if #needing >= TheContractorFarmersAtWork.MIN_FIELDS_LEFT then
            for _, fieldId in ipairs(needing) do
                if not isRejected[fieldId .. "|" .. work] and self.workedDays[fieldId] ~= getToday() and
                        not self:hasFailedToday(fieldId, work) then
                    table.insert(others, { fieldId = fieldId, work = work })
                end
            end
        end
    end
    while #others > 0 do
        table.insert(choices, table.remove(others, random(1, #others)))
    end
    return choices
end

-- Server: somebody sent out, if there's anything to do and anyone to do it.
function TheContractorFarmersAtWork:sendSomeone()
    local hour = g_currentMission.environment.currentHour
    if self.outing ~= nil or not TheContractorFarmersAtWork.isEnabled() or
            hour < TheContractorFarmersAtWork.FIRST_HOUR or hour > TheContractorFarmersAtWork.LAST_START_HOUR or
            TheContractorFarmersAtWork.isDayOut() then
        return false
    end
    local tries = 0
    for _, choice in ipairs(self:getChoices(math.random)) do
        local problem = self:trySend(choice.fieldId, choice.work, false, true)
        if problem == nil then
            return true
        end
        -- Having no machines for it costs nothing: only a look for a spot
        -- counts (the engine's reasons).
        if self.engine.isSpotProblem(problem) then
            tries = tries + 1
            if tries >= TheContractorFarmersAtWork.MAX_TRIES then
                break
            end
        end
    end
    return false
end

function TheContractorFarmersAtWork:onHourChanged(hour)
    hour = hour or g_currentMission.environment.currentHour
    if hour >= TheContractorFarmersAtWork.END_HOUR then
        self:finish("the day's over")
    else
        self:sendSomeone()
    end
end

-- Midnight, before any month's growth (vanilla's HOUR_CHANGED, DAY_CHANGED,
-- then PERIOD_CHANGED): nobody's out past it, seen or not.
function TheContractorFarmersAtWork:onDayChanged()
    self:finish("the day's over")
    self:endOuting()
end

function TheContractorFarmersAtWork:onPeriodChanged()
    for i = #self.rejected, 1, -1 do
        local entry = self.rejected[i]
        entry.months = entry.months + 1
        if entry.months >= TheContractorFarmersAtWork.REJECTED_MONTHS then
            table.remove(self.rejected, i)
        end
    end
end

-- The field's sold to a player: the farmer packs up and leaves it as it is.
-- 262: but for what they've mown, which goes now, not once the machines have:
-- by then the new owner's own could be lying there.
function TheContractorFarmersAtWork:onFarmlandOwnerChanged(farmlandId, farmId, loadFromSavegame)
    if loadFromSavegame or self:getWorkedFieldId() == nil then
        return
    end
    local field = g_fieldManager:getFieldById(self.outing.fieldId)
    if field ~= nil and field:getHasOwner() then
        local outing, hadStarted = self.outing, self.outing.hasStarted
        outing.hasStarted = false
        self:finish("the field's been sold")
        if hadStarted then
            TheContractorFarmersAtWork.clearCutCrop(outing)
        end
    end
end

-- The settings may have changed (TCSettingsEvent).
function TheContractorFarmersAtWork:onSettingsChanged()
    if not TheContractorFarmersAtWork.isEnabled() then
        self.rejected = {}
        if self.outing ~= nil and not self.outing.isManual then
            self:finish("switched off")
        end
    end
end

-- How it goes (server) ---------------------------------------------------------------------

-- Server, from the engine: how the outing's getting on.
function TheContractorFarmersAtWork:setStage(stage, reason)
    if self.outing == nil then
        return
    end
    self.outing.stage = stage
    self.outing.reason = reason
    TCLog.info("TheContractor: farmer #%d on field %d (%s): %s%s", self.outing.farmerId, self.outing.fieldId,
        self.outing.work, stage, reason ~= nil and " (" .. reason .. ")" or "")
    self:sync()
end

-- 251: today's false start of this work on this field, or nil.
function TheContractorFarmersAtWork:getFalseStart(fieldId, work)
    local falseStart = self.falseStarts[fieldId .. "|" .. work]
    return falseStart ~= nil and falseStart.day == getToday() and falseStart or nil
end

-- Server, from the engine: the machines have stopped, or never set off.
-- Once they've got going (outing.isGoing) the work's over, as ever. 251:
-- before that the field's left as it was, and the first time in a day the
-- farmer comes back with other machines once these have gone (retry).
function TheContractorFarmersAtWork:onStopped(reason)
    local outing = self.outing
    if outing == nil or outing.stage == STAGE.LEAVING then
        return
    end
    if not outing.isGoing then
        local falseStart = self:getFalseStart(outing.fieldId, outing.work)
        if falseStart == nil then
            falseStart = { day = getToday(), count = 0, ids = {}, keys = {} }
            self.falseStarts[outing.fieldId .. "|" .. outing.work] = falseStart
        end
        falseStart.count = falseStart.count + 1
        if outing.toolKey ~= nil then
            falseStart.keys[outing.toolKey] = true
        end
        for _, machineId in ipairs(outing.machineIds) do
            local machine = TheContractorFarmerFleet.getMachine(self:getFarmer(), machineId)
            if machine ~= nil and machine.role ~= TheContractorFarmerFleet.ROLE.MEDIUM_TRACTOR then
                falseStart.ids[machineId] = true
            end
        end
        outing.hasStarted = false
        outing.willRetry = falseStart.count == 1
        reason = reason .. ", before it got going"
    end
    self:finish(reason)
end

-- Server: the machines that never got going have gone: other ones, or the
-- work's left for the day. By the hourly rules, but for the console's.
function TheContractorFarmersAtWork:retry(outing)
    if not outing.isManual and (not TheContractorFarmersAtWork.isEnabled() or
            g_currentMission.environment.currentHour > TheContractorFarmersAtWork.LAST_START_HOUR) then
        return
    end
    local problem = self:trySend(outing.fieldId, outing.work, outing.isManual, false,
        outing.isForced and outing.fruitTypeIndex or nil)
    if problem ~= nil then
        self.failedDays[outing.fieldId .. "|" .. outing.work] = getToday()
        self.lastText = string.format("Field %s (%s) not tried again: %s", TCFieldIds.getName(outing.fieldId), outing.work, problem)
        TCLog.info("TheContractor: field %d (%s) not tried again: %s", outing.fieldId, outing.work, problem)
    end
end

-- The outing as TCFieldPreparation takes a job.
function TheContractorFarmersAtWork.toJob(outing)
    return { id = 0, jobType = outing.work, fieldId = outing.fieldId, startState = outing.startState,
        spawnedBaleIds = {}, getFruitTypeIndex = function()
            return outing.fruitTypeIndex
        end }
end

-- 262, server: what's been mown on the outing's field cleared off it.
function TheContractorFarmersAtWork.clearCutCrop(outing)
    if TheContractorFarmersAtWork.CARTED[outing.work] then
        TCFieldPreparation.clearWindrows(TheContractorFarmersAtWork.toJob(outing))
    end
end

-- Server: the work's over: done, given up on or out of time. The AI stops,
-- what's left of a field that was started is painted done
-- (TCFieldPreparation.finishField, as a job's), and the machines leave once
-- nobody's near.
function TheContractorFarmersAtWork:finish(reason)
    local outing = self.outing
    if outing == nil or outing.stage == STAGE.LEAVING then
        return
    end
    self.engine.stop(outing)
    if outing.hasStarted then
        TCFieldPreparation.finishField(TheContractorFarmersAtWork.toJob(outing),
            TheContractorFarmersAtWork.CARTED[outing.work])
        self.workedDays[outing.fieldId] = getToday()
        for i = #self.rejected, 1, -1 do
            local entry = self.rejected[i]
            if entry.fieldId == outing.fieldId and entry.work == outing.work then
                table.remove(self.rejected, i)
            end
        end
    elseif not outing.willRetry then
        self.failedDays[outing.fieldId .. "|" .. outing.work] = getToday()
    end
    self:setStage(STAGE.LEAVING, reason)
    -- Off the mission map now, not at its next look: a month's growth may be
    -- about to start.
    TCJobFieldMask.refresh()
end

-- Server, from the engine, before anything's moved: the machines turn out
-- not to do this crop. They go, and the next choice is tried.
function TheContractorFarmersAtWork:onUnsuited(machines)
    local outing = self.outing
    self.unsuited[TheContractorFarmersAtWork.getUnsuitedKey(machines, outing.work, outing.fruitTypeIndex)] = true
    outing.reason = "their machines can't do this crop"
    self.lastText = string.format("Field %s (%s): %s can't do it.", TCFieldIds.getName(outing.fieldId), outing.work,
        (machines[2] or machines[1]).xmlFilename)
    TCLog.info("TheContractor: field %d (%s): %s can't do it", outing.fieldId, outing.work,
        (machines[2] or machines[1]).xmlFilename)
    self:endOuting()
    if not outing.isManual then
        self:sendSomeone()
    end
end

-- 262: whether a player's on a field or near a corner of it.
function TheContractorFarmersAtWork.isPlayerNearField(fieldId)
    local field = g_fieldManager:getFieldById(fieldId)
    local boundary = field ~= nil and TCJoyriderRuts.getFieldBoundary(field) or {}
    for _, position in ipairs(TheContractorFallenTree.getPlayerPositions()) do
        if TCJoyriderRuts.isPointInside(position.x, position.z, boundary) then
            return true
        end
    end
    for _, point in ipairs(boundary) do
        if TheContractorFarmersAtWork.isPlayerNear(point[1], point[2]) then
            return true
        end
    end
    return false
end

-- Whether a player's near enough to see any of the outing's machines go, or
-- (262) its cut crop, which lies over the whole field.
function TheContractorFarmersAtWork:isWatched()
    if self.outing.hasStarted and TheContractorFarmersAtWork.CARTED[self.outing.work] and
            TheContractorFarmersAtWork.isPlayerNearField(self.outing.fieldId) then
        return true
    end
    for _, vehicleId in ipairs(self:getVehicleIds()) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        if vehicle ~= nil and vehicle.rootNode ~= nil then
            local x, _, z = getWorldTranslation(vehicle.rootNode)
            if TheContractorFarmersAtWork.isPlayerNear(x, z) then
                return true
            end
        end
    end
    return false
end

function TheContractorFarmersAtWork.isPlayerNear(x, z)
    local distance = TheContractorFarmersAtWork.VIEW_DISTANCE
    for _, position in ipairs(TheContractorFallenTree.getPlayerPositions()) do
        local dx, dz = position.x - x, position.z - z
        if dx * dx + dz * dz < distance * distance then
            return true
        end
    end
    return false
end

-- Server: the AI stopped and the machines gone, at once, the field left as
-- it is, but for what's been mown (262). Returns whether anyone was out.
function TheContractorFarmersAtWork:endOuting()
    local outing = self.outing
    if outing == nil then
        return false
    end
    self.engine.remove(outing)
    self.outing = nil
    if outing.hasStarted then
        TheContractorFarmersAtWork.clearCutCrop(outing)
    end
    self.lastText = string.format("Last out: farmer #%d on field %s, %s (%s)", outing.farmerId, TCFieldIds.getName(outing.fieldId),
        outing.work, outing.reason or "stopped")
    TCLog.info("TheContractor: farmer #%d home from field %d", outing.farmerId, outing.fieldId)
    self:sync()
    return true
end

-- Server: a saved outing's machines out again, to carry on. The map's only
-- just loaded, so nobody's seen the field without them.
function TheContractorFarmersAtWork:resume()
    local outing = self.outing
    outing.needsLoad = nil
    local farmer = self:getFarmer()
    local machines = {}
    for i, machineId in ipairs(outing.machineIds) do
        table.insert(machines, outing.leased[i] or TheContractorFarmerFleet.getMachine(farmer, machineId))
    end
    local problem = nil
    if #machines == 0 or #machines ~= #outing.machineIds then
        problem = "their machines have changed"
    else
        problem = self.engine.load(self, outing, machines, false)
    end
    if problem ~= nil then
        self:finish(problem)
    end
end

function TheContractorFarmersAtWork:update(dt)
    local outing = self.outing
    if self.owedCrop ~= nil and g_currentMission:getIsServer() then
        TheContractorFarmersAtWork.clearCutCrop(self.owedCrop)
        self.owedCrop = nil
    end
    if outing == nil or not g_currentMission:getIsServer() then
        return
    end
    if self:getFarmer() == nil then
        -- The farmers were made again (110's regenerate).
        self:endOuting()
    elseif outing.needsLoad then
        self:resume()
    elseif outing.stage == STAGE.LEAVING then
        self.sinceLeaveCheckMs = self.sinceLeaveCheckMs + dt
        if self.sinceLeaveCheckMs >= TheContractorFarmersAtWork.LEAVE_CHECK_MS then
            self.sinceLeaveCheckMs = 0
            if (outing.willRetry and outing.isManual) or not self:isWatched() then
                self:endOuting()
                if outing.willRetry then
                    self:retry(outing)
                end
            end
        end
    else
        self.engine.update(self, outing, dt)
    end
end

function TheContractorFarmersAtWork:delete()
    self:stopTicks()
    if self.outing ~= nil and g_currentMission:getIsServer() then
        self.engine.remove(self.outing)
    end
    self.outing = nil
end

-- A farmer's retired (128), every machine: their successor carries on.
function TheContractorFarmersAtWork:replacePerson(oldId, newId)
    if self.outing ~= nil and self.outing.farmerId == oldId then
        self.outing.farmerId = newId
        for _, vehicleId in ipairs(self.outing.vehicleIds) do
            local vehicle = NetworkUtil.getObject(vehicleId)
            if vehicle ~= nil and vehicle.tcFleetMachine ~= nil then
                vehicle.tcFleetMachine.farmerId = newId
            end
        end
    end
end

-- TCVehicleReplace, every machine.
function TheContractorFarmersAtWork:remapVehicle(oldId, newId)
    for i, vehicleId in ipairs(self:getVehicleIds()) do
        if vehicleId == oldId then
            self.outing.vehicleIds[i] = newId
        end
    end
end

-- Saving (server) ----------------------------------------------------------------------------

local function setFruit(xmlFile, key, fruitTypeIndex)
    if fruitTypeIndex ~= nil then
        setXMLString(xmlFile, key .. "#fruitType", g_fruitTypeManager:getFruitTypeNameByIndex(fruitTypeIndex))
    end
end

local function getFruit(xmlFile, key)
    local name = getXMLString(xmlFile, key .. "#fruitType")
    return name ~= nil and g_fruitTypeManager:getFruitTypeIndexByName(name) or nil
end

function TheContractorFarmersAtWork:saveToXmlFile(xmlFile)
    local key = TheContractorFarmersAtWork.SAVE_KEY
    for i, entry in ipairs(self.rejected) do
        local entryKey = string.format("%s.rejected(%d)", key, i - 1)
        setXMLInt(xmlFile, entryKey .. "#fieldId", entry.fieldId)
        setXMLString(xmlFile, entryKey .. "#work", entry.work)
        setXMLInt(xmlFile, entryKey .. "#months", entry.months)
        setFruit(xmlFile, entryKey, entry.fruitTypeIndex)
    end
    -- One whose work's over has nothing to come back for, but (262) for a cut
    -- crop that hasn't gone yet.
    local outing, outingKey = self.outing, key .. ".outing"
    if self:getWorkedFieldId() == nil then
        if outing ~= nil and outing.hasStarted and TheContractorFarmersAtWork.CARTED[outing.work] then
            setXMLInt(xmlFile, key .. ".owedCrop#fieldId", outing.fieldId)
            setXMLString(xmlFile, key .. ".owedCrop#work", outing.work)
            setFruit(xmlFile, key .. ".owedCrop", outing.fruitTypeIndex)
        end
        return
    end
    setXMLInt(xmlFile, outingKey .. "#farmerId", outing.farmerId)
    setXMLInt(xmlFile, outingKey .. "#fieldId", outing.fieldId)
    setXMLString(xmlFile, outingKey .. "#work", outing.work)
    setXMLBool(xmlFile, outingKey .. "#hasStarted", outing.hasStarted == true)
    setXMLBool(xmlFile, outingKey .. "#isManual", outing.isManual == true)
    setFruit(xmlFile, outingKey, outing.fruitTypeIndex)
    for i, machineId in ipairs(outing.machineIds) do
        local machineKey = string.format("%s.machine(%d)", outingKey, i - 1)
        setXMLInt(xmlFile, machineKey .. "#id", machineId)
        local leased = outing.leased[i]
        if leased ~= nil then
            setXMLString(xmlFile, machineKey .. "#xmlFilename", leased.xmlFilename)
            if leased.place ~= nil then
                setXMLString(xmlFile, machineKey .. "#place", leased.place)
            end
        end
    end
    if outing.startState ~= nil then
        setXMLInt(xmlFile, outingKey .. "#startState", outing.startState)
    end
end

function TheContractorFarmersAtWork:loadFromXMLFile(xmlFile)
    local key = TheContractorFarmersAtWork.SAVE_KEY
    local i = 0
    while hasXMLProperty(xmlFile, string.format("%s.rejected(%d)", key, i)) do
        local entryKey = string.format("%s.rejected(%d)", key, i)
        local entry = { fieldId = getXMLInt(xmlFile, entryKey .. "#fieldId"),
            work = getXMLString(xmlFile, entryKey .. "#work"),
            months = getXMLInt(xmlFile, entryKey .. "#months") or 0, fruitTypeIndex = getFruit(xmlFile, entryKey) }
        if entry.fieldId ~= nil and TheContractorFarmersAtWork.WORK[entry.work or ""] ~= nil then
            table.insert(self.rejected, entry)
        end
        i = i + 1
    end
    local owedCrop = { fieldId = getXMLInt(xmlFile, key .. ".owedCrop#fieldId"),
        work = getXMLString(xmlFile, key .. ".owedCrop#work"), fruitTypeIndex = getFruit(xmlFile, key .. ".owedCrop") }
    -- Without its crop (a map's own, gone with its mod) there's nothing to go.
    if owedCrop.fieldId ~= nil and owedCrop.work ~= nil and owedCrop.fruitTypeIndex ~= nil then
        self.owedCrop = owedCrop
    end
    local outingKey = key .. ".outing"
    local farmerId, fieldId = getXMLInt(xmlFile, outingKey .. "#farmerId"), getXMLInt(xmlFile, outingKey .. "#fieldId")
    local work = getXMLString(xmlFile, outingKey .. "#work")
    if farmerId == nil or fieldId == nil or TheContractorFarmersAtWork.WORK[work or ""] == nil then
        return
    end
    local outing = { farmerId = farmerId, fieldId = fieldId, work = work, stage = STAGE.LOADING, vehicleIds = {},
        machineIds = {}, fruitTypeIndex = getFruit(xmlFile, outingKey), emptiedLiters = 0,
        hasStarted = getXMLBool(xmlFile, outingKey .. "#hasStarted") == true,
        isManual = getXMLBool(xmlFile, outingKey .. "#isManual") == true, needsLoad = true, leased = {},
        startState = getXMLInt(xmlFile, outingKey .. "#startState") }
    outing.isGoing = outing.hasStarted
    i = 0
    while hasXMLProperty(xmlFile, string.format("%s.machine(%d)", outingKey, i)) do
        local machineKey = string.format("%s.machine(%d)", outingKey, i)
        table.insert(outing.machineIds, getXMLInt(xmlFile, machineKey .. "#id") or 0)
        local xmlFilename = getXMLString(xmlFile, machineKey .. "#xmlFilename")
        if xmlFilename ~= nil then
            outing.leased[i + 1] = { xmlFilename = xmlFilename, place = getXMLString(xmlFile, machineKey .. "#place"),
                configurations = TCLeasedKit.findConfigurations(work, xmlFilename) }
        end
        i = i + 1
    end
    self.outing = outing
end

-- Sync ------------------------------------------------------------------------------------------

function TheContractorFarmersAtWork:sync()
    TCVehicleLock.refresh()
    if g_server ~= nil then
        g_server:broadcastEvent(TCFarmersAtWorkEvent.new(self.outing))
    end
end

function TheContractorFarmersAtWork:applyOuting(outing)
    self.outing = outing
    TCVehicleLock.refresh()
end

function TheContractorFarmersAtWork.writeOuting(streamId, outing)
    if not streamWriteBool(streamId, outing ~= nil) then
        return
    end
    streamWriteInt32(streamId, outing.farmerId)
    streamWriteInt32(streamId, outing.fieldId)
    streamWriteString(streamId, outing.work)
    streamWriteString(streamId, outing.stage)
    for _, ids in ipairs({ outing.vehicleIds, outing.machineIds }) do
        streamWriteUInt8(streamId, #ids)
        for _, id in ipairs(ids) do
            streamWriteInt32(streamId, id)
        end
    end
end

function TheContractorFarmersAtWork.readOuting(streamId)
    if not streamReadBool(streamId) then
        return nil
    end
    local outing = { farmerId = streamReadInt32(streamId), fieldId = streamReadInt32(streamId),
        work = streamReadString(streamId), stage = streamReadString(streamId), vehicleIds = {}, machineIds = {} }
    for _, ids in ipairs({ outing.vehicleIds, outing.machineIds }) do
        for _ = 1, streamReadUInt8(streamId) do
            table.insert(ids, streamReadInt32(streamId))
        end
    end
    return outing
end

function TheContractorFarmersAtWork:writeInitialClientState(streamId, connection)
    TheContractorFarmersAtWork.writeOuting(streamId, self.outing)
end

function TheContractorFarmersAtWork:readInitialClientState(streamId, connection)
    self:applyOuting(TheContractorFarmersAtWork.readOuting(streamId))
end

-- Console -----------------------------------------------------------------------------------------

-- Server: who's out, for the console.
function TheContractorFarmersAtWork:describe()
    local outing = self.outing
    if outing == nil then
        return "No farmer's out." .. (self.lastText ~= nil and "\n" .. self.lastText or "") .. self:describeRejected()
    end
    local farmer = self:getFarmer()
    local lines = { string.format("%s (#%d) on field %s, %s: %s%s", farmer ~= nil and farmer.name or "?",
        outing.farmerId, TCFieldIds.getName(outing.fieldId), outing.work, outing.stage,
        outing.reason ~= nil and " (" .. outing.reason .. ")" or "") }
    for i, vehicleId in ipairs(outing.vehicleIds) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        if vehicle ~= nil then
            local x, _, z = getWorldTranslation(vehicle.rootNode)
            table.insert(lines, string.format("  %s%s at %.0f %.0f", vehicle:getFullName(),
                outing.machineIds[i] == 0 and " (leased)" or "", x, z))
        end
    end
    if outing.startedAt ~= nil then
        table.insert(lines, string.format("  %.1f real minutes at work", (g_time - outing.startedAt) / 60000))
    end
    if (outing.emptiedLiters or 0) > 0 then
        table.insert(lines, string.format("  %.0f l emptied from the tank", outing.emptiedLiters))
    end
    return table.concat(lines, "\n") .. self:describeRejected()
end

-- The offers let go that a farmer may do, for the console.
function TheContractorFarmersAtWork:describeRejected()
    local parts = {}
    for _, entry in ipairs(self.rejected) do
        table.insert(parts, string.format("field %s (%s)", TCFieldIds.getName(entry.fieldId), entry.work))
    end
    return #parts > 0 and "\nOffers let go, for farmers to do: " .. table.concat(parts, ", ") or ""
end

-- The crop the console names, or nil and the names it could be.
function TheContractorFarmersAtWork.findSowableCrop(name)
    local names = {}
    for _, fruitType in ipairs(g_fruitTypeManager:getFruitTypes()) do
        if fruitType.allowsSeeding and not TCLeasedKit.isExcluded(fruitType.index) then
            if string.lower(fruitType.name) == string.lower(name) then
                return fruitType.index
            end
            table.insert(names, string.lower(fruitType.name))
        end
    end
    table.sort(names)
    return nil, names
end

function TheContractorFarmersAtWork.registerConsoleCommands()
    TCConsole.register("debug", "farmerWork", {
        args = "<fieldId|next|stop|list> [work] [crop]",
        description = "Send a field's farmer out to work it now with their own machines, send whoever's next (as the hour does), take them away again, or say how they're getting on",
        hints = {
            fieldId = "a farmer's field's number, as the map shows it",
            work = "harvest, mow, cultivate, plow, sow, fertilize, lime, herbicide, weed, hoe or roll (left out, the first the field needs that the farmer can do)",
            crop = "for sow only: a crop's name (maize), to sow it whatever the field's state; a wrong one lists them",
        },
        run = function(_, args)
            local farmersAtWork = g_currentMission.TheContractor.FarmersAtWork
            local action = args[1] ~= nil and string.lower(args[1]) or nil
            if (action == "list" or action == "stop" or action == "next") and args[2] == nil then
                if action == "list" then
                    return farmersAtWork:describe()
                elseif action == "next" then
                    return farmersAtWork:sendSomeone() and farmersAtWork:describe() or
                        "Nobody went: someone's out, it's the wrong time of day, the setting's off, or there's nothing they can do."
                end
                return farmersAtWork:endOuting() and "The farmer's gone home." or "No farmer's out."
            end
            local fieldId = TCFieldIds.parse(action)
            local work = args[2] ~= nil and string.lower(args[2]) or nil
            if fieldId == nil or args[4] ~= nil or (args[3] ~= nil and work ~= "sow") or
                    (work ~= nil and TheContractorFarmersAtWork.WORK[work] == nil) then
                return false
            end
            local fruitTypeIndex, names = nil, nil
            if args[3] ~= nil then
                fruitTypeIndex, names = TheContractorFarmersAtWork.findSowableCrop(args[3])
                if fruitTypeIndex == nil then
                    return string.format("No crop called %s to sow. There's: %s.", args[3], table.concat(names, ", "))
                end
            end
            return farmersAtWork:sendOut(fieldId, work, fruitTypeIndex) or farmersAtWork:describe()
        end,
    })
end
