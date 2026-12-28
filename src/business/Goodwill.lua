-- Goodwill and borrowing farmers' machines (225).
--
-- Goodwill: a balance per farm and farmer (never the official, 110), 0 to
-- MAX_GOODWILL, nothing stored at 0. Kept apart from the relationship score
-- (113), which decides whether a farmer lends at all; goodwill is what a
-- loan's paid with. Server-authoritative, synced to every machine
-- (TCGoodwillEvent), saved.
--   earned  each month in the good band or above (MONTHLY_GAIN by band); a
--           completed job for them (JOB_GAIN times the quality factor, 080)
--           or a favour (116, FAVOUR_GAIN), checked after the job's own
--           relationship change; only ever in the good band or above.
--           Never own-field, posted or no-consequence jobs (Jobs only calls
--           onJobCompleted where Relationships' is). A neighbour (land within
--           Farmers.NEAR_MARGIN of the farm's own) earns NEIGHBOUR_GAIN times.
--   spent   on a loan, from the neutral band up (SPEND_BANDS): a
--           relationship that's drifted to neutral can still use what was
--           banked.
--   older saves  a save without goodwill in it is seeded once at load
--           (SEED_GOODWILL by band), so an excellent relationship doesn't
--           start from nothing.
--
-- A loan: a machine from the farmer's fleet (121, with its attachment, free)
-- for 1 to MAX_LOAN_DAYS days at COST_PER_DAY by its role, NEIGHBOUR_DISCOUNT
-- off for a neighbour. Asked for in the fleet dialog (228); the server checks
-- it (getBorrowProblem), takes the goodwill, picks a spot in the farmer's
-- yard (FieldBreakdowns.pickYardSpot, 183's bays first) or else on one of
-- their fields' headland, and sends for the machine through 100's queue (a
-- loan arrival, owner "Goodwill", not saved: a load sends for it again).
-- Out, it's the farm's with the MISSION property state, as 071's courtesy
-- vehicle (that file's hooks cover it too: never sold, works the farm's
-- fields); vanilla doesn't wear it.
--   states  COMING (queued) -> WAITING (at its spot) -> OUT (driven off
--           PICKUP_RADIUS) -> back (deleted); or FETCHING once it's too late.
--   return  parked back within RETURN_RADIUS of its spot with nobody in it,
--           nothing towing it and no job using it: missing fuel charged at
--           the price of what its tank takes (FS25_RedDiesel's too), nothing
--           else judged (no damage or wear, never ADS's, 099); the farmer's
--           record gains the hours it ran. Never collected by the end of its
--           return day, it's taken back unused.
--   late    each day after the return day costs LATE_GOODWILL and
--           LATE_RELATIONSHIP, with a message saying when they'll come for
--           it; RECALL_DAYS late they come: all the goodwill with them,
--           FETCH_RELATIONSHIP (it may set off 129's word getting round), and
--           FETCH_FEE (Settings:scaleCost). It's taken as soon as it's free
--           (no one in it, not on a job), wherever it is.
--   reminders  a message the day before and on the return day.
--
-- Loans are synced (id, farm, farmer, machines, days, return day, state,
-- vehicle ids, the spot's x and z); the spot's direction, uniqueIds, start
-- fuel and hours and late days are the server's. The messages sent while a
-- loan's on have Show on map (a client action): a marker on the spot, made
-- on this machine the first time it's asked for and kept till the loan
-- ends.

TheContractorGoodwill = {}
TheContractorGoodwill_mt = Class(TheContractorGoodwill)

TheContractorGoodwill.MAX_GOODWILL = 100
TheContractorGoodwill.MONTHLY_GAIN = { good = 3, excellent = 6 }
TheContractorGoodwill.JOB_GAIN = 2
TheContractorGoodwill.FAVOUR_GAIN = 10
TheContractorGoodwill.SEED_GOODWILL = { good = 15, excellent = 40 }
-- The bands goodwill is earned in, and the ones it can be spent in.
TheContractorGoodwill.EARN_BANDS = { good = true, excellent = true }
TheContractorGoodwill.SPEND_BANDS = { neutral = true, good = true, excellent = true }
TheContractorGoodwill.NEIGHBOUR_GAIN = 1.5
TheContractorGoodwill.NEIGHBOUR_DISCOUNT = 0.25

-- Goodwill a day by role; a role not here can't be borrowed on its own (a
-- header or bale fork comes with its machine).
TheContractorGoodwill.COST_PER_DAY = {
    trailer = 2,
    livestockTrailer = 2,
    smallTractor = 4,
    cultivator = 4,
    seedDrill = 4,
    plough = 4,
    mower = 4,
    tedder = 4,
    rake = 4,
    sprayer = 4,
    spreader = 4,
    weeder = 4,
    roller = 4,
    mediumTractor = 6,
    telehandler = 6,
    baler = 6,
    largeTractor = 10,
    combine = 16,
}
TheContractorGoodwill.MAX_LOAN_DAYS = 7

TheContractorGoodwill.LATE_GOODWILL = 5
TheContractorGoodwill.LATE_RELATIONSHIP = 3
TheContractorGoodwill.RECALL_DAYS = 3
TheContractorGoodwill.FETCH_RELATIONSHIP = 20
TheContractorGoodwill.FETCH_FEE = 500

-- Metres from its spot: driven further than PICKUP_RADIUS it's collected;
-- back within RETURN_RADIUS it's returned.
TheContractorGoodwill.PICKUP_RADIUS = 20
TheContractorGoodwill.RETURN_RADIUS = 12
TheContractorGoodwill.CHECK_MS = 1000
TheContractorGoodwill.SPOT_RETRY_MS = 5000

TheContractorGoodwill.LOAN_OWNER = "Goodwill"
TheContractorGoodwill.SHOW_ON_MAP_ACTION = { key = "showOnMap", textKey = "tc_auction_showOnMap" }
TheContractorGoodwill.MESSAGE_KIND = "goodwillLoan"
TheContractorGoodwill.REASON = { LATE = "loanLate", FETCHED = "loanFetched" }

TheContractorGoodwill.STATE = {
    COMING = 1,
    WAITING = 2,
    OUT = 3,
    FETCHING = 4,
}
local STATE = TheContractorGoodwill.STATE

-- Why a loan's refused (the end of its tc_goodwill_refused_ key).
TheContractorGoodwill.PROBLEM = {
    NO_COMPANY = "noCompany",
    NOT_FARMER = "notFarmer",
    NO_MACHINE = "noMachine",
    NOT_BORROWABLE = "notBorrowable",
    OUT = "machineOut",
    RELATIONSHIP = "relationship",
    DAYS = "days",
    GOODWILL = "goodwill",
    NO_SPOT = "noSpot",
}
local PROBLEM = TheContractorGoodwill.PROBLEM

-- The messages a loan sends (tc_goodwill_<key>_title/_body).
TheContractorGoodwill.MESSAGE = {
    READY = "ready",
    DUE_TOMORROW = "dueTomorrow",
    DUE_TODAY = "dueToday",
    LATE = "late",
    RETURNED = "returned",
    UNUSED = "unused",
    FETCHED = "fetched",
    CANCELLED = "cancelled",
}
local MESSAGE = TheContractorGoodwill.MESSAGE

-- The messages sent while the loan's on, which can show its spot.
TheContractorGoodwill.SPOT_MESSAGES = {
    [MESSAGE.READY] = true,
    [MESSAGE.DUE_TOMORROW] = true,
    [MESSAGE.DUE_TODAY] = true,
    [MESSAGE.LATE] = true,
}

-- Client: loanId -> its spot's map marker.
local loanMarkers = {}

table.insert(FinanceStats.statNames, "tcBorrowing")
FinanceStats.statNameToIndex["tcBorrowing"] = #FinanceStats.statNames

function TheContractorGoodwill.new()
    local self = {}
    setmetatable(self, TheContractorGoodwill_mt)

    -- farmId -> farmerId -> balance (never 0).
    self.balances = {}
    -- loanId -> loan.
    self.loans = {}
    self.nextLoanId = 1
    -- Server, at load: the save had no goodwill (seed it).
    self.needsSeed = false
    self.checkMs = 0
    -- Client: this machine's borrow request awaiting its answer
    -- ({ farmerId, machineId }), and the answer once it's in.
    self.pendingBorrow = nil
    self.borrowResult = nil

    MoneyType.TC_BORROWING = MoneyType.register("tcBorrowing", "tc_moneyType_borrowing")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1

    return self
end

-- Every machine, at load.
function TheContractorGoodwill:registerMessageKinds(inbox)
    inbox:registerMessageKind(TheContractorGoodwill.MESSAGE_KIND, {
        category = "message",
        chipTone = "info",
        fromFarmer = true,
        getArgs = function(message)
            return TheContractorGoodwill.getMessageArgs(message)
        end,
        onClientAction = function(message, actionKey)
            if actionKey ~= TheContractorGoodwill.SHOW_ON_MAP_ACTION.key then
                return false
            end
            self:showLoanOnMap(message.payload ~= nil and message.payload.loanId or nil)
            return true
        end,
    })
end

-- Client: the in-game map, on a loan's spot (its message's Show on map).
-- Nothing once the loan's over.
function TheContractorGoodwill:showLoanOnMap(loanId)
    local loan = self.loans[loanId]
    local menu = g_inGameMenu
    if loan == nil or loan.x == nil or menu == nil or menu.openMapOverview == nil then
        return
    end
    local hotspot = loanMarkers[loan.id]
    if hotspot == nil then
        if g_currentMission.hud == nil or PlaceableHotspot == nil or g_currentMission.addMapHotspot == nil then
            return
        end
        hotspot = PlaceableHotspot.new()
        hotspot:setName(g_i18n:getText("tc_goodwill_mapName"))
        hotspot:createIcon()
        hotspot:setPlaceableType(PlaceableHotspot.TYPE.EXCLAMATION_MARK)
        hotspot:setWorldPosition(loan.x, loan.z)
        g_currentMission:addMapHotspot(hotspot)
        loanMarkers[loan.id] = hotspot
    end
    menu:openMapOverview()
    local page = menu.pageMapOverview
    if page ~= nil and page.showMapHotspot ~= nil then
        page:showMapHotspot(hotspot)
    end
end

local function removeLoanMarker(loanId)
    local hotspot = loanMarkers[loanId]
    if hotspot == nil then
        return
    end
    if g_currentMission.removeMapHotspot ~= nil and g_currentMission.hud ~= nil then
        g_currentMission:removeMapHotspot(hotspot)
    end
    hotspot:delete()
    loanMarkers[loanId] = nil
end

function TheContractorGoodwill.hasLoanMarker(loanId)
    return loanMarkers[loanId] ~= nil
end

-- A loan message's args (client), worked out live, in its text's order:
-- the farmer's name and the machine first, then (by message) the place,
-- the return date, the days late and left, or what was charged.
function TheContractorGoodwill.getMessageArgs(message)
    local payload = message.payload or {}
    local farmers = g_currentMission.TheContractor.Farmers
    local person = farmers ~= nil and farmers:getPerson(payload.farmerId) or nil
    local args = {
        person ~= nil and person.name or g_i18n:getText("tc_inbox_customerUnknown"),
        TheContractorFarmerFleet.getModelName(payload.xmlFilename or ""),
    }
    local M = TheContractorGoodwill.MESSAGE
    local key = payload.messageKey
    local place = TheContractorGoodwill.getPlaceText(payload)
    if key == M.READY then
        table.insert(args, place)
        table.insert(args, payload.returnDay ~= nil and TCCalendar.formatDay(payload.returnDay) or "")
    elseif key == M.DUE_TOMORROW or key == M.DUE_TODAY then
        table.insert(args, place)
    elseif key == M.LATE then
        table.insert(args, tostring(payload.lateDays or 0))
        table.insert(args, tostring(payload.daysLeft or 0))
        table.insert(args, place)
    elseif key == M.RETURNED or key == M.FETCHED then
        table.insert(args, g_i18n:formatMoney(payload.charge or 0, 0, true, true))
    end
    return args
end

-- "in their yard" / "on field 12".
function TheContractorGoodwill.getPlaceText(spot)
    if spot.fieldId ~= nil then
        return string.format(g_i18n:getText("tc_goodwill_placeField"), TCFieldIds.getName(spot.fieldId))
    end
    return g_i18n:getText("tc_goodwill_placeYard")
end

-- Reading (every machine) ----------------------------------------------------------------

-- A farm's goodwill with a farmer, 0 if none.
function TheContractorGoodwill:getBalance(farmId, farmerId)
    local farmBalances = self.balances[farmId]
    return farmBalances ~= nil and farmerId ~= nil and farmBalances[farmerId] or 0
end

function TheContractorGoodwill:getLoan(loanId)
    return self.loans[loanId]
end

-- The farm's loans, by id.
function TheContractorGoodwill:getLoans(farmId)
    local result = {}
    for _, loan in pairs(self.loans) do
        if farmId == nil or loan.farmId == farmId then
            table.insert(result, loan)
        end
    end
    table.sort(result, function(a, b)
        return a.id < b.id
    end)
    return result
end

-- The loan a farmer's machine (or its attachment) is out on, or nil.
function TheContractorGoodwill:getLoanForMachine(farmerId, machineId)
    for _, loan in pairs(self.loans) do
        if loan.farmerId == farmerId and (loan.machineId == machineId or loan.attachmentMachineId == machineId) then
            return loan
        end
    end
    return nil
end

-- The loan a vehicle (or its attachment) is, or nil.
function TheContractorGoodwill:getLoanForVehicle(vehicleId)
    if vehicleId == nil then
        return nil
    end
    for _, loan in pairs(self.loans) do
        if loan.vehicleId == vehicleId or loan.attachmentVehicleId == vehicleId then
            return loan
        end
    end
    return nil
end

function TheContractorGoodwill:isBorrowedVehicle(vehicleId)
    return self:getLoanForVehicle(vehicleId) ~= nil
end

-- Whether the farm's relationship with the farmer is in one of these bands.
local function isInBands(farmId, farmerId, bands)
    local relationships = g_currentMission.TheContractor.Relationships
    local score = relationships ~= nil and relationships:getScore(farmId, farmerId) or 0
    return bands[TheContractorRelationships.getBand(score).key] == true
end

function TheContractorGoodwill.canSpend(farmId, farmerId)
    return isInBands(farmId, farmerId, TheContractorGoodwill.SPEND_BANDS)
end

-- Whether a farmer is the farm's neighbour (Farmers.isFarmNeighbour).
function TheContractorGoodwill.isNeighbour(farmId, farmer)
    return farmer ~= nil and TheContractorFarmers.isFarmNeighbour(farmer, TheContractorFarmers.getLand(), farmId)
end

-- Whether a machine can be borrowed on its own (an attachment comes with
-- its machine).
function TheContractorGoodwill.isBorrowable(machine)
    return machine ~= nil and machine.attachedTo == nil and machine.role ~= nil and
        TheContractorGoodwill.COST_PER_DAY[machine.role] ~= nil
end

-- What a loan costs: its role's goodwill a day, for the days, less the
-- neighbour's discount, rounded up. nil for a role that can't be borrowed.
function TheContractorGoodwill.getCost(role, days, isNeighbour)
    local perDay = TheContractorGoodwill.COST_PER_DAY[role]
    if perDay == nil then
        return nil
    end
    local factor = isNeighbour and (1 - TheContractorGoodwill.NEIGHBOUR_DISCOUNT) or 1
    return math.ceil(perDay * days * factor - 0.0001)
end

-- The most days the farm can borrow a machine for with what it has (0 for
-- none), up to MAX_LOAN_DAYS.
function TheContractorGoodwill:getAffordableDays(farmId, farmer, machine)
    local isNeighbour = TheContractorGoodwill.isNeighbour(farmId, farmer)
    local balance = self:getBalance(farmId, farmer.id)
    local days = 0
    for d = 1, TheContractorGoodwill.MAX_LOAN_DAYS do
        local cost = TheContractorGoodwill.getCost(machine.role, d, isNeighbour)
        if cost ~= nil and cost <= balance then
            days = d
        end
    end
    return days
end

-- Why a farm can't borrow this machine for these days (PROBLEM), or nil.
-- isOut: whether the machine's out (the server's isAnyOut; a client asks
-- the fleet dialog's answer). Every machine can ask; the server's is final.
function TheContractorGoodwill:getBorrowProblem(farmId, person, machineId, days, isOut)
    local tc = g_currentMission.TheContractor
    if tc.Company == nil or not tc.Company:hasCompany(farmId) then
        return PROBLEM.NO_COMPANY
    end
    if person == nil or person.isOfficial then
        return PROBLEM.NOT_FARMER
    end
    local machine = TheContractorFarmerFleet.getMachine(person, machineId)
    if machine == nil then
        return PROBLEM.NO_MACHINE
    end
    if not TheContractorGoodwill.isBorrowable(machine) then
        return PROBLEM.NOT_BORROWABLE
    end
    if isOut or self:getLoanForMachine(person.id, machine.id) ~= nil then
        return PROBLEM.OUT
    end
    if not TheContractorGoodwill.canSpend(farmId, person.id) then
        return PROBLEM.RELATIONSHIP
    end
    if days == nil or days < 1 or days > TheContractorGoodwill.MAX_LOAN_DAYS or days ~= math.floor(days) then
        return PROBLEM.DAYS
    end
    local cost = TheContractorGoodwill.getCost(machine.role, days, TheContractorGoodwill.isNeighbour(farmId, person))
    if cost > self:getBalance(farmId, person.id) then
        return PROBLEM.GOODWILL
    end
    return nil
end

-- Balances (server) -------------------------------------------------------------------------

-- Server: moves a farm's goodwill with a farmer by delta (rounded, clamped)
-- and tells the clients. Returns the new balance.
function TheContractorGoodwill:adjust(farmId, farmerId, delta, reason)
    local balance = self:getBalance(farmId, farmerId)
    if not g_currentMission:getIsServer() or farmerId == nil then
        return balance
    end
    local farmers = g_currentMission.TheContractor.Farmers
    local person = farmers ~= nil and farmers:getPerson(farmerId) or nil
    if person == nil or person.isOfficial then
        return balance
    end
    local rounded = delta >= 0 and math.floor(delta + 0.5) or -math.floor(-delta + 0.5)
    local newBalance = math.max(0, math.min(TheContractorGoodwill.MAX_GOODWILL, balance + rounded))
    if newBalance == balance then
        return balance
    end
    TCLog.info("TheContractor: farm %d goodwill with farmer #%d %d -> %d (%s)", farmId, farmerId, balance,
        newBalance, reason or "?")
    self:applyBalance(farmId, farmerId, newBalance)
    if g_server ~= nil then
        g_server:broadcastEvent(TCGoodwillEvent.newBalance(farmId, farmerId, newBalance))
    end
    return newBalance
end

-- Every machine: a balance lands.
function TheContractorGoodwill:applyBalance(farmId, farmerId, balance)
    if balance == 0 then
        if self.balances[farmId] ~= nil then
            self.balances[farmId][farmerId] = nil
        end
    else
        self.balances[farmId] = self.balances[farmId] or {}
        self.balances[farmId][farmerId] = balance
    end
    TheContractorGoodwill.notifyMenu(farmId)
end

function TheContractorGoodwill.notifyMenu(farmId)
    local menu = g_currentMission.TheContractor.MenuContractor
    if menu ~= nil and menu.onPeopleChanged ~= nil and farmId == g_currentMission:getFarmId() then
        menu:onPeopleChanged()
    end
end

-- A gain, earned only in the good band or above, a neighbour's
-- NEIGHBOUR_GAIN times.
function TheContractorGoodwill:earn(farmId, farmer, amount, reason)
    if farmer == nil or farmer.isOfficial or not isInBands(farmId, farmer.id, TheContractorGoodwill.EARN_BANDS) then
        return
    end
    if TheContractorGoodwill.isNeighbour(farmId, farmer) then
        amount = amount * TheContractorGoodwill.NEIGHBOUR_GAIN
    end
    self:adjust(farmId, farmer.id, amount, reason)
end

-- Server, each month: every farm with a company, each farmer it's on good
-- terms with.
function TheContractorGoodwill:onPeriodChanged()
    local tc = g_currentMission.TheContractor
    if tc.Farmers == nil or tc.Relationships == nil then
        return
    end
    for farmId in pairs(tc.Company ~= nil and tc.Company.companyNames or {}) do
        for _, farmer in ipairs(tc.Farmers:getFarmers()) do
            local score = tc.Relationships:getScore(farmId, farmer.id)
            local gain = TheContractorGoodwill.MONTHLY_GAIN[TheContractorRelationships.getBand(score).key]
            if gain ~= nil then
                self:earn(farmId, farmer, gain, "monthly")
            end
        end
    end
end

-- Server, from Jobs:completeJob after the relationship's change (only where
-- Relationships:onJobCompleted is called: never own-field or posted jobs).
function TheContractorGoodwill:onJobCompleted(job)
    local farmers = g_currentMission.TheContractor.Farmers
    local farmer = farmers ~= nil and job.customerId ~= nil and farmers:getPerson(job.customerId) or nil
    if farmer == nil or farmer.isOfficial or TheContractorJobs.hasNoConsequences(job) then
        return
    end
    if TheContractorRepairContracts.isFavourJob(job) then
        self:earn(job.farmId, farmer, TheContractorGoodwill.FAVOUR_GAIN, "favour")
        return
    end
    -- 254: nothing for a trailer that never came back.
    if job.yardAnimals ~= nil and TheContractorYardAnimals.isLate(job) then
        return
    end
    local factor = TheContractorJobs.getQualityReputationFactor(job.qualityScore or 100)
    self:earn(job.farmId, farmer, TheContractorGoodwill.JOB_GAIN * factor, "completed")
end

-- The seed for an older save (pure): farmId -> farmerId -> goodwill, from
-- relationships' scores (farmId -> personId -> score), farmers only.
function TheContractorGoodwill.getSeedBalances(scores, isFarmer)
    local result = {}
    for farmId, farmScores in pairs(scores or {}) do
        for personId, score in pairs(farmScores) do
            local seed = TheContractorGoodwill.SEED_GOODWILL[TheContractorRelationships.getBand(score).key]
            if seed ~= nil and isFarmer(personId) then
                result[farmId] = result[farmId] or {}
                result[farmId][personId] = seed
            end
        end
    end
    return result
end

-- Server, after the save's loaded (Relationships first): an older save's
-- goodwill from its relationships, once.
function TheContractorGoodwill:seedFromRelationships()
    if not self.needsSeed then
        return
    end
    self.needsSeed = false
    local tc = g_currentMission.TheContractor
    local farmers = tc.Farmers
    self.balances = TheContractorGoodwill.getSeedBalances(tc.Relationships.scores, function(personId)
        local person = farmers ~= nil and farmers:getPerson(personId) or nil
        return person ~= nil and not person.isOfficial
    end)
    for farmId, farmBalances in pairs(self.balances) do
        for farmerId, balance in pairs(farmBalances) do
            TCLog.info("TheContractor: farm %d goodwill with farmer #%d seeded at %d from an older save", farmId,
                farmerId, balance)
        end
    end
end

-- Borrowing (server) -----------------------------------------------------------------------

-- Fields on a farmer's land, by id.
local function getFarmerFields(farmer)
    local farmlands = {}
    for _, farmlandId in ipairs(farmer.farmlandIds or {}) do
        farmlands[farmlandId] = true
    end
    local fields = {}
    for _, field in ipairs(g_fieldManager ~= nil and g_fieldManager:getFields() or {}) do
        local farmland = field.getFarmland ~= nil and field:getFarmland() or nil
        if farmland ~= nil and farmlands[farmland:getId()] then
            table.insert(fields, field)
        end
    end
    table.sort(fields, function(a, b)
        return a:getId() < b:getId()
    end)
    return fields
end

-- Where a loan waits: { x, z, rotY, yardFarmlandId or fieldId }: the
-- farmer's yard (183's bays first), else a headland of one of their fields
-- that can take it (156), or nil. options (254): fieldOnly skips the yard,
-- isFieldFree(field) leaves out a field.
function TheContractorGoodwill.pickSpot(farmer, footprint, random, options)
    local B = TheContractorFieldBreakdowns
    options = options or {}
    local yardFarmlandId = not options.fieldOnly and B.getUsableYard(farmer) or nil
    if yardFarmlandId ~= nil then
        local x, z, rotY = B.pickYardSpot(yardFarmlandId, footprint, random)
        if x ~= nil then
            return { x = x, z = z, rotY = rotY, yardFarmlandId = yardFarmlandId }
        end
    end
    for _, field in ipairs(getFarmerFields(farmer)) do
        if TCSiteClearance.isUsableField(field) and
                (options.isFieldFree == nil or options.isFieldFree(field)) then
            local x, z, rotY = B.pickSpot(field:getId(), footprint, random)
            if x ~= nil then
                return { x = x, z = z, rotY = rotY, fieldId = field:getId() }
            end
        end
    end
    return nil
end

-- Server: a farm's request to borrow a farmer's machine for some days.
-- Returns nil once it's agreed (and sent for), or the PROBLEM.
function TheContractorGoodwill:requestBorrow(farmId, farmerId, machineId, days)
    local tc = g_currentMission.TheContractor
    local F = TheContractorFarmerFleet
    local person = tc.Farmers ~= nil and tc.Farmers:getPerson(farmerId) or nil
    local machine = F.getMachine(person, machineId)
    local isOut = person ~= nil and machine ~= nil and F.isAnyOut(person, machine)
    local problem = self:getBorrowProblem(farmId, person, machineId, days, isOut)
    local model = machine ~= nil and F.getSizeModel(machine.xmlFilename) or nil
    local attachment = machine ~= nil and F.getAttachmentArrival(person, machine) or nil
    local spot = nil
    if problem == nil then
        spot = model ~= nil and TheContractorGoodwill.pickSpot(person, F.getFootprint(model, attachment),
            math.random) or nil
        if spot == nil then
            problem = PROBLEM.NO_SPOT
        end
    end
    if problem ~= nil then
        TCLog.info("TheContractor: farm %d can't borrow farmer #%s's machine %s for %s day(s): %s", farmId,
            tostring(farmerId), tostring(machineId), tostring(days), problem)
        return problem
    end

    local cost = TheContractorGoodwill.getCost(machine.role, days, TheContractorGoodwill.isNeighbour(farmId, person))
    local today = g_currentMission.environment.currentMonotonicDay
    local loan = {
        id = self.nextLoanId,
        farmId = farmId,
        farmerId = person.id,
        machineId = machine.id,
        attachmentMachineId = attachment ~= nil and attachment.machineId or nil,
        xmlFilename = machine.xmlFilename,
        days = days,
        cost = cost,
        returnDay = today + days,
        state = STATE.COMING,
        x = spot.x,
        z = spot.z,
        rotY = spot.rotY,
        yardFarmlandId = spot.yardFarmlandId,
        fieldId = spot.fieldId,
        lateDays = 0,
    }
    self.nextLoanId = self.nextLoanId + 1
    self:adjust(farmId, person.id, -cost, "loan")
    self:applyLoan(loan)
    self:broadcastLoan(loan)
    self:queueArrival(loan)
    TCLog.info("TheContractor: farm %d borrows farmer #%d's %s (machine %d) for %d day(s) for %d goodwill, back by day %d at %s",
        farmId, person.id, model.name, machine.id, days, cost, loan.returnDay, TheContractorRepairContracts.describeSpot(spot))
    return nil
end

-- Server: the machine's sent for (again, after a load).
function TheContractorGoodwill:queueArrival(loan)
    local tc = g_currentMission.TheContractor
    local F = TheContractorFarmerFleet
    local person = tc.Farmers:getPerson(loan.farmerId)
    local machine = F.getMachine(person, loan.machineId)
    local model = machine ~= nil and F.getSizeModel(machine.xmlFilename) or nil
    if model == nil then
        self:cancel(loan)
        return
    end
    local attachment = F.getAttachmentArrival(person, machine)
    local entry = tc.RepairContracts:queueLoanArrival(loan.farmId, nil, person, machine, model,
        { x = loan.x, z = loan.z, rotY = loan.rotY, yardFarmlandId = loan.yardFarmlandId, fieldId = loan.fieldId },
        attachment, TheContractorGoodwill.LOAN_OWNER)
    if entry ~= nil then
        entry.loanId = loan.id
    end
end

-- RepairContracts: whether a loan arrival is still wanted.
function TheContractorGoodwill:isLoanWanted(entry)
    local loan = self.loans[entry.loanId]
    return loan ~= nil and loan.state == STATE.COMING
end

-- RepairContracts: its spot's taken; every SPOT_RETRY_MS another (the same
-- yard, or the same field).
function TheContractorGoodwill:retryLoanSpot(entry, model)
    local now = g_time or 0
    if entry.spotRetryAt ~= nil and now < entry.spotRetryAt then
        return false
    end
    entry.spotRetryAt = now + TheContractorGoodwill.SPOT_RETRY_MS
    local loan = self.loans[entry.loanId]
    if loan == nil then
        return false
    end
    local x, z, rotY
    if loan.yardFarmlandId ~= nil then
        x, z, rotY = TheContractorFieldBreakdowns.pickYardSpot(loan.yardFarmlandId, model, math.random)
    elseif loan.fieldId ~= nil then
        x, z, rotY = TheContractorFieldBreakdowns.pickSpot(loan.fieldId, model, math.random)
    end
    if x == nil then
        return false
    end
    entry.x, entry.z, entry.rotY = x, z, rotY
    loan.x, loan.z, loan.rotY = x, z, rotY
    return true
end

local function getFuel(vehicle)
    local consumer = vehicle ~= nil and TCJobSupplies.getDieselConsumer(vehicle) or nil
    if consumer == nil or vehicle.getFillUnitFillLevel == nil then
        return nil, nil
    end
    return vehicle:getFillUnitFillLevel(consumer.fillUnitIndex), consumer.fillType
end

local function getOperatingMs(vehicle)
    return vehicle ~= nil and vehicle.getOperatingTime ~= nil and vehicle:getOperatingTime() or 0
end

-- RepairContracts: it's at its spot (with its attachment, or nil).
function TheContractorGoodwill:onLoanArrived(entry, vehicle, attachment)
    local loan = self.loans[entry.loanId]
    if loan == nil or loan.state ~= STATE.COMING then
        TheContractorRepairContracts.deleteVehicle(vehicle)
        TheContractorRepairContracts.deleteVehicle(attachment)
        return
    end
    loan.x, loan.z, loan.rotY = entry.x, entry.z, entry.rotY
    loan.vehicleId = NetworkUtil.getObjectId(vehicle)
    loan.uniqueId = vehicle.getUniqueId ~= nil and vehicle:getUniqueId() or nil
    loan.attachmentVehicleId = attachment ~= nil and NetworkUtil.getObjectId(attachment) or nil
    loan.attachmentUniqueId = attachment ~= nil and attachment.getUniqueId ~= nil and attachment:getUniqueId() or nil
    loan.startFuel = getFuel(vehicle)
    loan.startOperatingMs = getOperatingMs(vehicle)
    loan.state = STATE.WAITING
    self:broadcastLoan(loan)
    self:postLoanMessage(loan, MESSAGE.READY)
    TheContractorGoodwill.notifyReady(loan)
    TCLog.info("TheContractor: farm %d loan %d: farmer #%d's %s is waiting at %s", loan.farmId, loan.id,
        loan.farmerId, vehicle:getFullName(), TheContractorRepairContracts.describeSpot(loan))
end

function TheContractorGoodwill:postLoanMessage(loan, key, extra)
    local payload = { messageKey = key, farmerId = loan.farmerId, loanId = loan.id, xmlFilename = loan.xmlFilename,
        returnDay = loan.returnDay, yardFarmlandId = loan.yardFarmlandId, fieldId = loan.fieldId }
    for name, value in pairs(extra or {}) do
        payload[name] = value
    end
    local actions = TheContractorGoodwill.SPOT_MESSAGES[key] and
        { TheContractorGoodwill.SHOW_ON_MAP_ACTION, TheContractorInbox.DISMISS_ACTION } or nil
    g_currentMission.TheContractor.Inbox:postMessage(loan.farmId, TheContractorGoodwill.MESSAGE_KIND,
        "tc_goodwill_" .. key .. "_title", "tc_goodwill_" .. key .. "_body", {}, actions, payload)
end

-- Server: whether a loan's machine is near its spot (metres).
local function getDistanceToSpot(loan, vehicle)
    if vehicle == nil or vehicle.rootNode == nil or loan.x == nil then
        return math.huge
    end
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    return math.sqrt((x - loan.x) ^ 2 + (z - loan.z) ^ 2)
end

local function getLiveVehicle(vehicleId)
    local vehicle = vehicleId ~= nil and vehicleId ~= 0 and NetworkUtil.getObject(vehicleId) or nil
    if vehicle == nil or vehicle.isDeleted then
        return nil
    end
    return vehicle
end

-- Whether it's been left: nobody in it, no AI or job on it, and nothing
-- but its own attachment hitched to it or it to anything.
function TheContractorGoodwill.isLeft(loan, vehicle)
    if TheContractorCourtesyVehicle.isBusy(vehicle) then
        return false
    end
    local attacher = vehicle.getAttacherVehicle ~= nil and vehicle:getAttacherVehicle() or nil
    if attacher ~= nil and not attacher.isDeleted then
        return false
    end
    for _, implement in ipairs(vehicle.getAttachedImplements ~= nil and vehicle:getAttachedImplements() or {}) do
        local object = implement.object
        if object ~= nil and NetworkUtil.getObjectId(object) ~= loan.attachmentVehicleId then
            return false
        end
    end
    return true
end

-- Server, every CHECK_MS: collected, returned, or taken back.
function TheContractorGoodwill:update(dt)
    if not g_currentMission:getIsServer() then
        return
    end
    self.checkMs = self.checkMs + dt
    if self.checkMs < TheContractorGoodwill.CHECK_MS then
        return
    end
    self.checkMs = 0
    for _, loan in ipairs(self:getLoans()) do
        local vehicle = getLiveVehicle(loan.vehicleId)
        if loan.state ~= STATE.COMING and vehicle == nil then
            TCLog.info("TheContractor: farm %d loan %d: the machine's gone, the loan ends", loan.farmId, loan.id)
            self:removeLoan(loan)
        elseif loan.state == STATE.WAITING and getDistanceToSpot(loan, vehicle) > TheContractorGoodwill.PICKUP_RADIUS then
            loan.state = STATE.OUT
            self:broadcastLoan(loan)
        elseif loan.state == STATE.OUT and getDistanceToSpot(loan, vehicle) <= TheContractorGoodwill.RETURN_RADIUS and
                TheContractorGoodwill.isLeft(loan, vehicle) then
            self:finish(loan, vehicle, MESSAGE.RETURNED)
        elseif loan.state == STATE.FETCHING and not TheContractorCourtesyVehicle.isBusy(vehicle) then
            self:finish(loan, vehicle, MESSAGE.FETCHED, loan.fetchFee)
        end
    end
end

-- The fuel charge (pure): missing litres at the price a litre; none for a
-- tank as full as it was, or fuller.
function TheContractorGoodwill.getFuelCharge(startLiters, endLiters, pricePerLiter)
    if startLiters == nil or endLiters == nil or pricePerLiter == nil then
        return 0
    end
    return math.max(0, startLiters - endLiters) * pricePerLiter
end

-- Server: the machine goes home: missing fuel charged, the hours it ran
-- onto the farmer's record, deleted with its attachment, and the farm told.
function TheContractorGoodwill:finish(loan, vehicle, messageKey, extraCharge)
    local tc = g_currentMission.TheContractor
    local liters, fillType = getFuel(vehicle)
    local price = fillType ~= nil and TCSupplyPrices.getFuelPricePerLiter(fillType, loan.farmId) or nil
    local charge = math.floor(TheContractorGoodwill.getFuelCharge(loan.startFuel, liters, price) + 0.5)
    if charge > 0 then
        g_currentMission:addMoney(-charge, loan.farmId, MoneyType.TC_BORROWING, true, true)
    end
    local person = tc.Farmers ~= nil and tc.Farmers:getPerson(loan.farmerId) or nil
    local machine = TheContractorFarmerFleet.getMachine(person, loan.machineId)
    -- From the loan's own start (saved, so it holds across a load), not
    -- 229's tag, which goes with it.
    local hours = math.max(0, getOperatingMs(vehicle) - (loan.startOperatingMs or 0)) / 3600000
    if vehicle ~= nil then
        vehicle.tcFleetMachine = nil
    end
    if machine ~= nil and hours > 0 then
        machine.hours = (machine.hours or 0) + hours
    end
    local vehicleIds = { loan.vehicleId, loan.attachmentVehicleId }
    tc.Parking:removeVehicles(vehicleIds)
    TCJobSiteSetup.unhitchVehicles({ loan.vehicleId })
    TheContractorRepairContracts.deleteVehicle(getLiveVehicle(loan.attachmentVehicleId))
    TheContractorRepairContracts.deleteVehicle(vehicle)
    TCLog.info("TheContractor: farm %d loan %d: farmer #%d's machine %d is home (%s), fuel %.0f, %.1f h", loan.farmId,
        loan.id, loan.farmerId, loan.machineId, messageKey, charge, hours)
    self:postLoanMessage(loan, messageKey, { charge = charge + (extraCharge or 0) })
    self:removeLoan(loan)
end

-- Server: a loan that never got going ends and its goodwill comes back.
function TheContractorGoodwill:cancel(loan)
    TCLog.info("TheContractor: farm %d loan %d: never came out, %d goodwill back", loan.farmId, loan.id, loan.cost)
    self:adjust(loan.farmId, loan.farmerId, loan.cost, "loanCancelled")
    self:postLoanMessage(loan, MESSAGE.CANCELLED)
    self:removeLoan(loan)
end

-- Server, each day: reminders, late days, fetching; unused ones taken back.
function TheContractorGoodwill:onDayChanged()
    local today = g_currentMission.environment.currentMonotonicDay
    local G = TheContractorGoodwill
    local tc = g_currentMission.TheContractor
    for _, loan in ipairs(self:getLoans()) do
        if loan.state == STATE.COMING and today > loan.returnDay then
            self:cancel(loan)
        elseif loan.state == STATE.WAITING and today > loan.returnDay then
            local vehicle = getLiveVehicle(loan.vehicleId)
            if vehicle ~= nil and not TheContractorCourtesyVehicle.isBusy(vehicle) then
                self:finish(loan, vehicle, MESSAGE.UNUSED)
            end
        elseif loan.state == STATE.WAITING or loan.state == STATE.OUT then
            if today == loan.returnDay - 1 then
                self:postLoanMessage(loan, MESSAGE.DUE_TOMORROW)
            elseif today == loan.returnDay then
                self:postLoanMessage(loan, MESSAGE.DUE_TODAY)
            elseif today > loan.returnDay then
                loan.lateDays = today - loan.returnDay
                self:adjust(loan.farmId, loan.farmerId, -G.LATE_GOODWILL, G.REASON.LATE)
                tc.Relationships:adjust(loan.farmId, loan.farmerId, -G.LATE_RELATIONSHIP, G.REASON.LATE)
                if loan.lateDays >= G.RECALL_DAYS then
                    self:startFetch(loan)
                else
                    self:postLoanMessage(loan, MESSAGE.LATE,
                        { lateDays = loan.lateDays, daysLeft = G.RECALL_DAYS - loan.lateDays })
                end
            end
        end
    end
end

-- Server: they've had enough: all the goodwill, a big knock, a fee; the
-- machine's taken as soon as it's free.
function TheContractorGoodwill:startFetch(loan)
    local G = TheContractorGoodwill
    local tc = g_currentMission.TheContractor
    self:adjust(loan.farmId, loan.farmerId, -self:getBalance(loan.farmId, loan.farmerId), G.REASON.FETCHED)
    tc.Relationships:adjust(loan.farmId, loan.farmerId, -G.FETCH_RELATIONSHIP, G.REASON.FETCHED)
    local fee = tc.Settings:scaleCost(G.FETCH_FEE)
    if fee > 0 then
        g_currentMission:addMoney(-fee, loan.farmId, MoneyType.TC_BORROWING, true, true)
    end
    loan.fetchFee = fee
    loan.state = STATE.FETCHING
    self:broadcastLoan(loan)
    TCLog.info("TheContractor: farm %d loan %d: %d days late, farmer #%d comes for it (fee %d)", loan.farmId, loan.id,
        loan.lateDays, loan.farmerId, fee)
    local vehicle = getLiveVehicle(loan.vehicleId)
    if vehicle ~= nil and not TheContractorCourtesyVehicle.isBusy(vehicle) then
        self:finish(loan, vehicle, MESSAGE.FETCHED, fee)
    end
end

-- Loans on every machine -------------------------------------------------------------------

-- Every machine: an in-game notification beside the Ready to collect
-- message, for the borrowing farm's players only.
function TheContractorGoodwill.notifyReady(loan)
    local mission = g_currentMission
    if mission.addIngameNotification == nil or mission:getFarmId() ~= loan.farmId then
        return
    end
    local farmers = mission.TheContractor.Farmers
    local person = farmers ~= nil and farmers:getPerson(loan.farmerId) or nil
    mission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_INFO,
        string.format(g_i18n:getText("tc_goodwill_ready_notification"),
            person ~= nil and person.name or g_i18n:getText("tc_inbox_customerUnknown"),
            TheContractorFarmerFleet.getModelName(loan.xmlFilename or ""),
            TheContractorGoodwill.getPlaceText(loan)))
end

-- Every machine (the server sets its own loans; this is a client's copy).
function TheContractorGoodwill:applyLoan(loan)
    local existing = self.loans[loan.id]
    -- Its machine's just out: the ready notification (the server's own in
    -- onLoanArrived). A loan already waiting when this machine joined isn't.
    if existing ~= nil and existing.state == STATE.COMING and loan.state == STATE.WAITING then
        TheContractorGoodwill.notifyReady(loan)
    end
    if existing ~= nil then
        for key, value in pairs(loan) do
            existing[key] = value
        end
    else
        self.loans[loan.id] = loan
    end
    local hotspot = loanMarkers[loan.id]
    if hotspot ~= nil and loan.x ~= nil then
        hotspot:setWorldPosition(loan.x, loan.z)
    end
    self.nextLoanId = math.max(self.nextLoanId, loan.id + 1)
    TheContractorRepairContracts.clearCache()
    TheContractorGoodwill.notifyMenu(loan.farmId)
end

function TheContractorGoodwill:applyLoanRemoved(loanId)
    local loan = self.loans[loanId]
    self.loans[loanId] = nil
    removeLoanMarker(loanId)
    if loan ~= nil then
        TheContractorGoodwill.notifyMenu(loan.farmId)
    end
end

function TheContractorGoodwill:broadcastLoan(loan)
    if g_server ~= nil then
        g_server:broadcastEvent(TCGoodwillEvent.newLoan(loan))
    end
end

-- Server.
function TheContractorGoodwill:removeLoan(loan)
    self:applyLoanRemoved(loan.id)
    if g_server ~= nil then
        g_server:broadcastEvent(TCGoodwillEvent.newLoanRemoved(loan.id))
    end
end

-- What clients hold of a loan.
function TheContractorGoodwill.writeLoan(streamId, loan)
    streamWriteInt32(streamId, loan.id)
    streamWriteInt32(streamId, loan.farmId)
    streamWriteInt32(streamId, loan.farmerId)
    streamWriteInt32(streamId, loan.machineId)
    streamWriteInt32(streamId, loan.attachmentMachineId or 0)
    streamWriteString(streamId, loan.xmlFilename or "")
    streamWriteInt32(streamId, loan.days)
    streamWriteInt32(streamId, loan.cost)
    streamWriteInt32(streamId, loan.returnDay)
    streamWriteUInt8(streamId, loan.state)
    streamWriteInt32(streamId, loan.vehicleId or 0)
    streamWriteInt32(streamId, loan.attachmentVehicleId or 0)
    streamWriteInt32(streamId, loan.fieldId or 0)
    -- Its spot, for Show on map (none till it's picked).
    if streamWriteBool(streamId, loan.x ~= nil) then
        streamWriteFloat32(streamId, loan.x)
        streamWriteFloat32(streamId, loan.z)
    end
end

function TheContractorGoodwill.readLoan(streamId)
    local loan = {
        id = streamReadInt32(streamId),
        farmId = streamReadInt32(streamId),
        farmerId = streamReadInt32(streamId),
        machineId = streamReadInt32(streamId),
    }
    local attachmentMachineId = streamReadInt32(streamId)
    loan.attachmentMachineId = attachmentMachineId ~= 0 and attachmentMachineId or nil
    loan.xmlFilename = streamReadString(streamId)
    loan.days = streamReadInt32(streamId)
    loan.cost = streamReadInt32(streamId)
    loan.returnDay = streamReadInt32(streamId)
    loan.state = streamReadUInt8(streamId)
    local vehicleId = streamReadInt32(streamId)
    loan.vehicleId = vehicleId ~= 0 and vehicleId or nil
    local attachmentVehicleId = streamReadInt32(streamId)
    loan.attachmentVehicleId = attachmentVehicleId ~= 0 and attachmentVehicleId or nil
    local fieldId = streamReadInt32(streamId)
    loan.fieldId = fieldId ~= 0 and fieldId or nil
    if streamReadBool(streamId) then
        loan.x = streamReadFloat32(streamId)
        loan.z = streamReadFloat32(streamId)
    end
    return loan
end

-- The registries ----------------------------------------------------------------------------

-- A farm deleted in multiplayer (TCFarmDeletion), every machine: its
-- goodwill and loans go (the server sends the machines home).
function TheContractorGoodwill:forgetFarm(farmId)
    self.balances[farmId] = nil
    for _, loan in ipairs(self:getLoans(farmId)) do
        if g_currentMission:getIsServer() then
            TheContractorRepairContracts.deleteVehicle(getLiveVehicle(loan.attachmentVehicleId))
            TheContractorRepairContracts.deleteVehicle(getLiveVehicle(loan.vehicleId))
        end
        self.loans[loan.id] = nil
        removeLoanMarker(loan.id)
    end
end

-- Every machine, from Company:applyCompanyCreation: a new company has none.
function TheContractorGoodwill:reset(farmId)
    self.balances[farmId] = nil
end

-- TCVehicleReplace, every machine.
function TheContractorGoodwill:remapVehicle(oldId, newId)
    for _, loan in pairs(self.loans) do
        TCVehicleIds.replaceField(loan, "vehicleId", oldId, newId)
        TCVehicleIds.replaceField(loan, "attachmentVehicleId", oldId, newId)
    end
end

-- TCCalendarChange, every machine: a return day stays the same date.
function TheContractorGoodwill:remapDates(fromModel, toModel)
    for _, loan in pairs(self.loans) do
        loan.returnDay = TCCalendar.remapDay(loan.returnDay, fromModel, toModel, true) or loan.returnDay
    end
end

-- 128, every machine (Farmers:applyRetirement, beside Relationships'
-- inheritScores): a successor takes on half the old farmer's goodwill.
function TheContractorGoodwill:inheritBalances(oldId, newId)
    for _, farmBalances in pairs(self.balances) do
        local balance = farmBalances[oldId]
        if balance ~= nil then
            farmBalances[oldId] = nil
            local inherited = math.floor(balance / 2)
            farmBalances[newId] = inherited > 0 and inherited or nil
        end
    end
end

-- 128, every machine (Farmers:replacePersonReferences): and their loans.
function TheContractorGoodwill:replacePerson(oldId, newId)
    for _, loan in pairs(self.loans) do
        if loan.farmerId == oldId then
            loan.farmerId = newId
        end
    end
end

-- Every machine, when the farmers are made again (110's regenerate): the
-- old farmers' goodwill goes, and their loans (the server sends the
-- machines home). people: id -> person.
function TheContractorGoodwill:forgetMissing(people)
    for _, farmBalances in pairs(self.balances) do
        for farmerId in pairs(farmBalances) do
            if people[farmerId] == nil then
                farmBalances[farmerId] = nil
            end
        end
    end
    for _, loan in ipairs(self:getLoans()) do
        if people[loan.farmerId] == nil then
            if g_currentMission:getIsServer() then
                TheContractorRepairContracts.deleteVehicle(getLiveVehicle(loan.attachmentVehicleId))
                TheContractorRepairContracts.deleteVehicle(getLiveVehicle(loan.vehicleId))
            end
            self.loans[loan.id] = nil
        end
    end
end

-- Server, once vehicles exist: each loan's machines by uniqueId; a loan
-- whose machine never came out is sent for again, and one whose machine is
-- gone ends.
function TheContractorGoodwill:resolveSavedVehicles()
    for _, loan in ipairs(self:getLoans()) do
        loan.vehicleId = loan.uniqueId ~= nil and TCVehicleIds.getObjectId(loan.uniqueId) or nil
        loan.attachmentVehicleId = loan.attachmentUniqueId ~= nil and
            TCVehicleIds.getObjectId(loan.attachmentUniqueId) or nil
        if loan.state == STATE.COMING then
            self:queueArrival(loan)
        elseif loan.vehicleId == nil then
            TCLog.info("TheContractor: farm %d loan %d: its machine wasn't in the save, the loan ends", loan.farmId,
                loan.id)
            self.loans[loan.id] = nil
        end
    end
end

-- Ticks (server) ---------------------------------------------------------------------------

function TheContractorGoodwill:startListening()
    if g_currentMission:getIsServer() then
        g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, self.onPeriodChanged, self)
        g_messageCenter:subscribe(MessageType.DAY_CHANGED, self.onDayChanged, self)
    end
end

function TheContractorGoodwill:stopListening()
    g_messageCenter:unsubscribeAll(self)
    for loanId in pairs(loanMarkers) do
        removeLoanMarker(loanId)
    end
end

-- Save and sync ------------------------------------------------------------------------------

local LOAN_INT_FIELDS = { "id", "farmId", "farmerId", "machineId", "attachmentMachineId", "days", "cost",
    "returnDay", "state", "yardFarmlandId", "fieldId", "lateDays", "fetchFee" }
local LOAN_FLOAT_FIELDS = { "x", "z", "rotY", "startFuel", "startOperatingMs" }

function TheContractorGoodwill:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local baseKey = TheContractor.SaveKey .. ".goodwill"
    self.balances = {}
    self.loans = {}
    if not hasXMLProperty(xmlFile, baseKey) then
        -- 225: a save from before goodwill: seeded once the relationships are in.
        self.needsSeed = true
        return
    end
    self.nextLoanId = getXMLInt(xmlFile, baseKey .. "#nextLoanId") or 1
    local i = 0
    while true do
        local key = string.format("%s.balance(%d)", baseKey, i)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local farmId = getXMLInt(xmlFile, key .. "#farmId")
        local farmerId = getXMLInt(xmlFile, key .. "#farmerId")
        local balance = getXMLInt(xmlFile, key .. "#balance")
        if farmId ~= nil and farmerId ~= nil and balance ~= nil and balance > 0 then
            self.balances[farmId] = self.balances[farmId] or {}
            self.balances[farmId][farmerId] = math.min(balance, TheContractorGoodwill.MAX_GOODWILL)
        end
        i = i + 1
    end
    i = 0
    while true do
        local key = string.format("%s.loan(%d)", baseKey, i)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local loan = {}
        for _, name in ipairs(LOAN_INT_FIELDS) do
            loan[name] = getXMLInt(xmlFile, key .. "#" .. name)
        end
        for _, name in ipairs(LOAN_FLOAT_FIELDS) do
            loan[name] = getXMLFloat(xmlFile, key .. "#" .. name)
        end
        loan.xmlFilename = getXMLString(xmlFile, key .. "#xmlFilename")
        loan.uniqueId = getXMLString(xmlFile, key .. "#uniqueId")
        loan.attachmentUniqueId = getXMLString(xmlFile, key .. "#attachmentUniqueId")
        loan.lateDays = loan.lateDays or 0
        if loan.id ~= nil and loan.farmId ~= nil and loan.farmerId ~= nil and loan.machineId ~= nil and
                loan.returnDay ~= nil and loan.state ~= nil then
            self.loans[loan.id] = loan
            self.nextLoanId = math.max(self.nextLoanId, loan.id + 1)
        else
            TCLog.warning("TheContractor: skipping %s in the save, not a whole loan", key)
        end
        i = i + 1
    end
end

function TheContractorGoodwill:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local baseKey = TheContractor.SaveKey .. ".goodwill"
    -- Always written, so the save's known to have goodwill (seeded never again).
    setXMLInt(xmlFile, baseKey .. "#nextLoanId", self.nextLoanId)
    local entries = {}
    for farmId, farmBalances in pairs(self.balances) do
        for farmerId, balance in pairs(farmBalances) do
            table.insert(entries, { farmId = farmId, farmerId = farmerId, balance = balance })
        end
    end
    table.sort(entries, function(a, b)
        if a.farmId ~= b.farmId then
            return a.farmId < b.farmId
        end
        return a.farmerId < b.farmerId
    end)
    for i, entry in ipairs(entries) do
        local key = string.format("%s.balance(%d)", baseKey, i - 1)
        setXMLInt(xmlFile, key .. "#farmId", entry.farmId)
        setXMLInt(xmlFile, key .. "#farmerId", entry.farmerId)
        setXMLInt(xmlFile, key .. "#balance", entry.balance)
    end
    for i, loan in ipairs(self:getLoans()) do
        local key = string.format("%s.loan(%d)", baseKey, i - 1)
        for _, name in ipairs(LOAN_INT_FIELDS) do
            if loan[name] ~= nil then
                setXMLInt(xmlFile, key .. "#" .. name, loan[name])
            end
        end
        for _, name in ipairs(LOAN_FLOAT_FIELDS) do
            if loan[name] ~= nil then
                setXMLFloat(xmlFile, key .. "#" .. name, loan[name])
            end
        end
        setXMLString(xmlFile, key .. "#xmlFilename", loan.xmlFilename or "")
        local uniqueId = loan.uniqueId or TCVehicleIds.getUniqueId(loan.vehicleId)
        if uniqueId ~= nil then
            setXMLString(xmlFile, key .. "#uniqueId", uniqueId)
        end
        local attachmentUniqueId = loan.attachmentUniqueId or TCVehicleIds.getUniqueId(loan.attachmentVehicleId)
        if attachmentUniqueId ~= nil then
            setXMLString(xmlFile, key .. "#attachmentUniqueId", attachmentUniqueId)
        end
    end
end

function TheContractorGoodwill:writeInitialClientState(streamId, connection)
    local entries = {}
    for farmId, farmBalances in pairs(self.balances) do
        for farmerId, balance in pairs(farmBalances) do
            table.insert(entries, { farmId = farmId, farmerId = farmerId, balance = balance })
        end
    end
    streamWriteInt32(streamId, #entries)
    for _, entry in ipairs(entries) do
        streamWriteInt32(streamId, entry.farmId)
        streamWriteInt32(streamId, entry.farmerId)
        streamWriteInt32(streamId, entry.balance)
    end
    local loans = self:getLoans()
    streamWriteInt32(streamId, #loans)
    for _, loan in ipairs(loans) do
        TheContractorGoodwill.writeLoan(streamId, loan)
    end
end

function TheContractorGoodwill:readInitialClientState(streamId, connection)
    self.balances = {}
    for _ = 1, streamReadInt32(streamId) do
        local farmId = streamReadInt32(streamId)
        local farmerId = streamReadInt32(streamId)
        local balance = streamReadInt32(streamId)
        self.balances[farmId] = self.balances[farmId] or {}
        self.balances[farmId][farmerId] = balance
    end
    self.loans = {}
    for _ = 1, streamReadInt32(streamId) do
        local loan = TheContractorGoodwill.readLoan(streamId)
        self.loans[loan.id] = loan
        self.nextLoanId = math.max(self.nextLoanId, loan.id + 1)
    end
end

-- Asking (client) --------------------------------------------------------------------------

-- Sends a borrow request; the answer comes back in onBorrowResult.
function TheContractorGoodwill:sendBorrow(farmerId, machineId, days)
    self.pendingBorrow = { farmerId = farmerId, machineId = machineId }
    self.borrowResult = nil
    g_client:getServerConnection():sendEvent(TCGoodwillEvent.newRequest(g_currentMission:getFarmId(), farmerId,
        machineId, days))
end

-- The asking machine: the server's answer (problem nil: agreed). Kept for
-- the fleet dialog to show (takeBorrowResult).
function TheContractorGoodwill:onBorrowResult(farmerId, machineId, problem)
    local pending = self.pendingBorrow
    if pending == nil or pending.farmerId ~= farmerId or pending.machineId ~= machineId then
        return
    end
    self.pendingBorrow = nil
    self.borrowResult = { farmerId = farmerId, machineId = machineId, problem = problem }
end

function TheContractorGoodwill:takeBorrowResult()
    local result = self.borrowResult
    self.borrowResult = nil
    return result
end

-- Console ----------------------------------------------------------------------------------

local STATE_NAMES = { [STATE.COMING] = "coming", [STATE.WAITING] = "waiting", [STATE.OUT] = "out",
    [STATE.FETCHING] = "being fetched" }

function TheContractorGoodwill:getListText(farmId, wanted)
    local tc = g_currentMission.TheContractor
    if tc.Farmers == nil or not tc.Farmers:hasGenerated() then
        return "No farmers yet: they're made on the server once the map has loaded."
    end
    local lines = { string.format("Farm %d's goodwill (0 to %d; spent from neutral up, earned from good up):", farmId,
        TheContractorGoodwill.MAX_GOODWILL) }
    for _, farmer in ipairs(tc.Farmers:getFarmers()) do
        if wanted == nil or tostring(farmer.id) == wanted or string.lower(farmer.name) == string.lower(wanted) then
            table.insert(lines, string.format("  #%d %s: %d%s", farmer.id, farmer.name,
                self:getBalance(farmId, farmer.id),
                TheContractorGoodwill.isNeighbour(farmId, farmer) and " (neighbour)" or ""))
        end
    end
    local loans = self:getLoans(farmId)
    if #loans > 0 then
        table.insert(lines, "Loans:")
        for _, loan in ipairs(loans) do
            local person = tc.Farmers:getPerson(loan.farmerId)
            table.insert(lines, string.format("  %d: %s's %s, %s, back by %s", loan.id,
                person ~= nil and person.name or tostring(loan.farmerId),
                TheContractorFarmerFleet.getModelName(loan.xmlFilename or ""), STATE_NAMES[loan.state] or "?",
                TCCalendar.formatDay(loan.returnDay)))
        end
    end
    return table.concat(lines, "\n")
end

local function findFarmer(text)
    local farmers = g_currentMission.TheContractor.Farmers
    local id = tonumber(text)
    local person = nil
    if id ~= nil then
        person = farmers:getPerson(id)
    else
        local wanted = string.lower(text)
        for _, candidate in pairs(farmers.people) do
            if string.lower(candidate.name) == wanted then
                person = candidate
            end
        end
    end
    if person == nil or person.isOfficial then
        return nil
    end
    return person
end

function TheContractorGoodwill.registerConsoleCommands()
    TCConsole.register("farmer", "goodwill", {
        args = "[farmer]",
        description = "Your farm's goodwill with each farmer (or one), and your loans",
        hints = { farmer = "a farmer's id or full name (tcFarmer list)" },
        serverOnly = false,
        run = function(farmId, args)
            local wanted = #args > 0 and table.concat(args, " ") or nil
            return g_currentMission.TheContractor.Goodwill:getListText(farmId, wanted)
        end,
    })
    TCConsole.register("debug", "goodwill", {
        args = "<farmer> <amount>",
        description = "Change your farm's goodwill with a farmer by an amount (can be negative)",
        hints = { farmer = "a farmer's id or full name (tcFarmer list)" },
        run = function(farmId, args)
            local amount = tonumber(args[#args])
            if #args < 2 or amount == nil then
                return false
            end
            local name = table.concat(args, " ", 1, #args - 1)
            local person = findFarmer(name)
            if person == nil then
                return string.format("No farmer called %s (tcFarmer list lists them).", name)
            end
            local goodwill = g_currentMission.TheContractor.Goodwill
            local balance = goodwill:adjust(farmId, person.id, amount, "console")
            return string.format("Farm %d's goodwill with %s is now %d.", farmId, person.name, balance)
        end,
    })
    TCConsole.register("debug", "loanDue", {
        args = "<loan>",
        description = "Make one of your loans due back today (the next day change makes it late)",
        hints = { loan = "a loan's id (tcFarmer goodwill)" },
        run = function(farmId, args)
            local goodwill = g_currentMission.TheContractor.Goodwill
            local loan = goodwill:getLoan(tonumber(args[1] or ""))
            if loan == nil or loan.farmId ~= farmId then
                return string.format("No loan %s of yours (tcFarmer goodwill lists them).", tostring(args[1]))
            end
            loan.returnDay = g_currentMission.environment.currentMonotonicDay
            goodwill:broadcastLoan(loan)
            return string.format("Loan %d is due back today.", loan.id)
        end,
    })
end
