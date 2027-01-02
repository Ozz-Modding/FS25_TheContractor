-- Farmers and the local official (110): the people jobs come from.
--
-- The first time the mod runs on a save, the server shares the map's field
-- land out with 109's split (a random seed, saved) and turns each share
-- into a farmer: a name in the nameStyle setting's style, a look (041's
-- appearance data), their farmland ids, their target size and an optional
-- yard (108). The local official is made at the same time: one person of
-- the same shape with no land, the customer for any job that belongs to no
-- farmer. People are server-wide, not farm-scoped (every farm deals with
-- the same farmers; relationships with them are per farm, 113), and their
-- ids come from their own counter, never the staff's.
--
-- Land follows its owner. The server tidies every farmer's holding
-- whenever a farmland changes hands (FARMLAND_OWNER_CHANGED) and once at
-- load (reconcileLand): land a player owns, or that's gone from the map,
-- leaves its farmer (who may end up with none, and stays on the list), and
-- field land nobody has goes to a farmer near it: among those whose land is
-- within NEAR_MARGIN of the nearest, the one with the fewest acres for
-- their target. It never makes a new farmer. A yard follows the same way,
-- with 109's rule for yards. A yard the player declared (117) isn't field
-- land: it leaves whoever farmed it and goes to the nearest farmer without
-- a yard, however far. Each farmer whose holding changed goes to the
-- clients in a TCFarmerLandEvent.
--
-- Jobs get their customer as they're created (getCustomerIdForJob): the
-- farmer holding the job's field, the official for an offField job or land
-- no farmer holds, the original job's customer for a spilt crop (106), the
-- farmer whose machine it is for a favour (116), the farmer whose yard it
-- is for bales taken there (124) or a load sold from it (126), the farmer
-- whose machine ran dry (127), and nobody for any other ADS repair
-- contract (100-102). A loaded job without one gets one the same
-- way (linkJobs).
--
-- 116, 121: a farmer's machines (machines, their fleet, made by
-- TheContractorFarmerFleet when they're set up and whenever land or a yard
-- changes hands) are kept on their record: { id, role, attachedTo,
-- xmlFilename, seed, hours, ageMonths, edited, fitted = { [part] =
-- day } }. Saved here; 122 streams each machine's id, role, xmlFilename and
-- attachedTo (TheContractorFarmerFleet.writeStream), and 229 its hours and
-- age; the rest stays on the server.
--
-- 113: each farmer also has a pay habit (PAY_HABITS), rolled as they're
-- made and never shown or streamed: it only changes how their invoices
-- (049) are paid, on the server. The official is always AVERAGE_PAY_HABIT.
-- 214: and a frugality (TheContractorQuotes.FRUGALITY), likewise hidden
-- and server only: how far their idea of a fair price sits from
-- everyone's. The official has none (rolled per offer).
-- Relationships with them are TheContractorRelationships'.
--
-- 128: the community moves on by itself, through
-- TheContractorFarmerLandChanges' two random events. A field sold moves one
-- farmland between farmers (transferFarmland, the same TCFarmerLandEvent as
-- 110's land path); open jobs there keep their customer, since linkJobs
-- only re-links a job whose customer is gone. A retirement (retireFarmer)
-- hands a farmer's land, yard, target and fleet to a successor, a new
-- person with a new id, and everything else holding the old id goes over
-- to them on every machine (applyRetirement, TCFarmerRetiredEvent).
--
-- 111: the People tab's Others view lists them (getPeopleRows), with what
-- the player's farm has done for each from its logbook, whose job entries
-- now keep the customer (older ones are linked from their fields,
-- linkLogbook). Any farm with a company may rename someone or change their
-- look (editPerson, through TCEditPersonEvent), for everyone.

TheContractorFarmers = {}
TheContractorFarmers_mt = Class(TheContractorFarmers)

-- Metres: land nobody has goes to the farmer with the fewest acres for
-- their target among those whose land (or yard) is within this of the
-- nearest farmer's.
TheContractorFarmers.NEAR_MARGIN = 500
-- Tries at a name nobody else here has before settling for a repeat.
TheContractorFarmers.NAME_TRIES = 10

-- 113: how a farmer pays their invoices, hidden from the player: the
-- weight a new farmer gets each, and what it multiplies 049's late-payer
-- and bad-debt chances by.
TheContractorFarmers.PAY_HABITS = {
    -- chaseBonus (270): added to the chance they pay up when asked in person.
    { key = "prompt", weight = 25, latePayerMultiplier = 0.3, badDebtMultiplier = 0.5, chaseBonus = 0.1 },
    { key = "average", weight = 50, latePayerMultiplier = 1, badDebtMultiplier = 1, chaseBonus = 0 },
    { key = "slow", weight = 25, latePayerMultiplier = 3, badDebtMultiplier = 1.5, chaseBonus = -0.15 },
}
TheContractorFarmers.AVERAGE_PAY_HABIT = "average"

function TheContractorFarmers.new()
    local self = {}
    setmetatable(self, TheContractorFarmers_mt)

    -- id -> person: { id, name, gender, appearance (TCWorkerAppearance
    -- data, or nil), isOfficial, farmlandIds (sorted list), yardFarmlandId
    -- (or nil), targetAcres }. The official has no land and no target.
    self.people = {}
    self.officialId = nil
    self.nextId = 1
    -- The split the farmers came from (console only).
    self.seed = nil
    self.targetAcres = nil

    -- Server: generated or tidied up for this load (setUp).
    self.isSetUp = false

    return self
end

-- Queries ---------------------------------------------------------------------

function TheContractorFarmers:hasGenerated()
    return self.officialId ~= nil
end

function TheContractorFarmers:getPerson(id)
    if id == nil then
        return nil
    end
    return self.people[id]
end

function TheContractorFarmers:getOfficial()
    return self:getPerson(self.officialId)
end

-- Every farmer (not the official), by id.
function TheContractorFarmers:getFarmers()
    local farmers = {}
    for _, person in pairs(self.people) do
        if not person.isOfficial then
            table.insert(farmers, person)
        end
    end
    table.sort(farmers, function(a, b)
        return a.id < b.id
    end)
    return farmers
end

-- The farmer holding a farmland, or nil.
--
-- PUBLIC API: another mod calls this, through
-- g_currentMission.TheContractor.Farmers:getHolder(farmlandId). Any edit must
-- stay backwards compatible: keep the name, the access path, the argument (a
-- vanilla farmland id), the nil when no farmer holds it, and the returned
-- person's `id` (what it passes to Relationships:getScore). Add, never change.
function TheContractorFarmers:getHolder(farmlandId)
    for _, person in pairs(self.people) do
        for _, id in ipairs(person.farmlandIds) do
            if id == farmlandId then
                return person
            end
        end
    end
    return nil
end

-- The customer for work on a field: the farmer holding its farmland, or the
-- official when no farmer does (the player's own land). nil before the
-- people are generated.
function TheContractorFarmers:getCustomerIdForField(fieldId)
    local field = fieldId ~= nil and g_fieldManager ~= nil and g_fieldManager:getFieldById(fieldId) or nil
    local farmland = field ~= nil and field.getFarmland ~= nil and field:getFarmland() or nil
    -- 266: an extra field that's gone still says whose land it was on.
    local farmlandId = farmland ~= nil and farmland:getId() or
        (TCFieldIds.isExtra(fieldId) and TCFieldIds.getFarmlandId(fieldId) or nil)
    if farmlandId ~= nil then
        local holder = self:getHolder(farmlandId)
        if holder ~= nil then
            return holder.id
        end
    end
    return self.officialId
end

-- 113: a PAY_HABITS entry by key, or nil.
function TheContractorFarmers.findPayHabit(key)
    for _, habit in ipairs(TheContractorFarmers.PAY_HABITS) do
        if habit.key == key then
            return habit
        end
    end
    return nil
end

-- 113: a habit key at random, by PAY_HABITS' weights.
function TheContractorFarmers.rollPayHabit()
    local total = 0
    for _, habit in ipairs(TheContractorFarmers.PAY_HABITS) do
        total = total + habit.weight
    end
    local roll = math.random() * total
    for _, habit in ipairs(TheContractorFarmers.PAY_HABITS) do
        roll = roll - habit.weight
        if roll < 0 then
            return habit.key
        end
    end
    return TheContractorFarmers.PAY_HABITS[#TheContractorFarmers.PAY_HABITS].key
end

-- 113 (server): how a customer pays, as a PAY_HABITS entry. The official,
-- nobody and a farmer without one pay as average.
function TheContractorFarmers:getPayHabit(customerId)
    local person = self:getPerson(customerId)
    local key = person ~= nil and not person.isOfficial and person.payHabit or nil
    return TheContractorFarmers.findPayHabit(key) or
        TheContractorFarmers.findPayHabit(TheContractorFarmers.AVERAGE_PAY_HABIT)
end

-- 113 (server): farmers from before pay habits, or with one no longer in
-- PAY_HABITS, get one. Returns how many did.
function TheContractorFarmers:ensurePayHabits()
    local count = 0
    for _, farmer in ipairs(self:getFarmers()) do
        if TheContractorFarmers.findPayHabit(farmer.payHabit) == nil then
            farmer.payHabit = TheContractorFarmers.rollPayHabit()
            count = count + 1
        end
    end
    return count
end

-- 214 (server): a farmer's frugality key, or nil for the official, nobody
-- or a farmer without one.
function TheContractorFarmers:getFrugality(customerId)
    local person = self:getPerson(customerId)
    if person == nil or person.isOfficial or TheContractorQuotes.findFrugality(person.frugality) == nil then
        return nil
    end
    return person.frugality
end

-- 214 (server): farmers from before frugality, or with one no longer in
-- FRUGALITY, get one. Returns how many did.
function TheContractorFarmers:ensureFrugality()
    local count = 0
    for _, farmer in ipairs(self:getFarmers()) do
        if TheContractorQuotes.findFrugality(farmer.frugality) == nil then
            farmer.frugality = TheContractorQuotes.rollFrugality()
            count = count + 1
        end
    end
    return count
end

-- A job's customer id (see the file header), or nil for none.
function TheContractorFarmers:getCustomerIdForJob(job)
    -- 203: the farm's own field is nobody's job. 204: a posted job's is a
    -- player farm's.
    if job.ownField or job.postedJob ~= nil or job.customerFarmId ~= nil or job.customerFarmGone then
        return nil
    end
    if job.workshop ~= nil then
        -- 116: a favour is for the farmer whose machine it is.
        local farmerId = job.workshop.farmerId
        return farmerId ~= nil and self.people[farmerId] ~= nil and farmerId or nil
    end
    -- 124: bales to a farmer's yard are for that farmer. 126: and their
    -- load sold from it. 127: and their machine run dry. 152: and the lot
    -- they want inspected. 254: and their animals to sell. 271: and their new
    -- machine to fetch.
    local yard = job.yardDelivery or job.yardHaul or job.yardPallets or job.yardAnimals or job.transport or
        job.refuel or job.lotInspection
    if yard ~= nil then
        local farmerId = yard.farmerId
        return farmerId ~= nil and self.people[farmerId] ~= nil and farmerId or nil
    end
    if job.spill ~= nil and job.spill.sourceJobId ~= nil then
        local jobs = g_currentMission.TheContractor.Jobs
        local source = jobs ~= nil and jobs:getJob(job.farmId, job.spill.sourceJobId) or nil
        if source ~= nil and source.customerId ~= nil then
            return source.customerId
        end
    end
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    if jobDef ~= nil and jobDef.offField then
        return self.officialId
    end
    return self:getCustomerIdForField(job.fieldId)
end

-- The live map: farmlandId -> { id, x, z, acres, ownerFarmId } for every
-- farmland with a field, and the list of them by id.
function TheContractorFarmers.getLand()
    local list = TheContractorFarmerSplit.getFieldFarmlands()
    local byId = {}
    for _, farmland in ipairs(list) do
        byId[farmland.id] = farmland
    end
    return byId, list
end

-- The live map: farmlandId -> { farmlandId, x, z } for 108's yards on land
-- no player owns.
function TheContractorFarmers.getFreeYards()
    local byId = {}
    for _, yard in ipairs(TheContractorFarmerSplit.getFreeYards()) do
        byId[yard.farmlandId] = yard
    end
    return byId
end

function TheContractorFarmers.getAcres(person, land)
    local acres = 0
    for _, farmlandId in ipairs(person.farmlandIds) do
        local farmland = land[farmlandId]
        if farmland ~= nil then
            acres = acres + farmland.acres
        end
    end
    return acres
end

-- The People tab (111) ------------------------------------------------------------

-- Everyone, as the Others view lists them: the official first, then the
-- farmers by name (then id). Each row is { person, acres, farmlandCount,
-- fieldCount, hasYard }; the official's land is always none. land: as getLand's map.
function TheContractorFarmers:getPeopleRows(land)
    local farmers = self:getFarmers()
    table.sort(farmers, function(a, b)
        if a.name ~= b.name then
            return a.name < b.name
        end
        return a.id < b.id
    end)
    local official = self:getOfficial()
    if official ~= nil then
        table.insert(farmers, 1, official)
    end

    local rows = {}
    for _, person in ipairs(farmers) do
        -- 266: a farmland's field can be split into several.
        local fieldCount = #person.farmlandIds
        for _, farmlandId in ipairs(person.farmlandIds) do
            fieldCount = fieldCount + TCFieldIds.countExtras(farmlandId)
        end
        table.insert(rows, {
            person = person,
            acres = TheContractorFarmers.getAcres(person, land),
            farmlandCount = #person.farmlandIds,
            fieldCount = fieldCount,
            hasYard = person.yardFarmlandId ~= nil,
        })
    end
    return rows
end

-- What a farm has done for a customer, from its logbook entries (060,
-- newest first) and their invoices (049): { completed, missed, paid, owed,
-- last (the newest entry) }. A completed job with no invoice was paid on
-- the spot (the lateInvoices setting off), so its price counts as paid.
-- getInvoice(entry) returns the entry's invoice or nil.
-- 284: and how those invoices were paid, each counted once: paidOnTime,
-- paidLate (asked about in person or not), paidLegal (paid once pursued,
-- 053), unpaid (written off) and overdue (being pursued included). One not
-- due yet is in none of them, nor is a job paid on the spot. Only from what
-- the player's been shown: never the pay habit.
function TheContractorFarmers.getCustomerHistory(entries, customerId, getInvoice)
    local history = { completed = 0, missed = 0, paid = 0, owed = 0, last = nil,
        paidOnTime = 0, paidLate = 0, paidLegal = 0, unpaid = 0, overdue = 0 }
    local STATUS = TheContractorFinances.STATUS
    for _, entry in ipairs(entries) do
        if entry.customerId == customerId then
            history.last = history.last or entry
            if entry.outcome == TheContractorLogbook.OUTCOME.MISSED then
                history.missed = history.missed + 1
            else
                history.completed = history.completed + 1
                local invoice = getInvoice(entry)
                if invoice == nil then
                    history.paid = history.paid + (entry.price or 0)
                elseif invoice.status == STATUS.PAID then
                    history.paid = history.paid + invoice.amount
                elseif invoice.status ~= STATUS.WRITTEN_OFF then
                    history.owed = history.owed + invoice.amount
                end
                local outcome = invoice ~= nil and TheContractorFarmers.getPaymentOutcome(invoice) or nil
                if outcome ~= nil then
                    history[outcome] = history[outcome] + 1
                end
            end
        end
    end
    return history
end

-- 284: which of getCustomerHistory's payment counts an invoice goes in, or
-- nil while it isn't due.
function TheContractorFarmers.getPaymentOutcome(invoice)
    local STATUS = TheContractorFinances.STATUS
    if invoice.status == STATUS.PAID then
        if invoice.pursuitStartDay ~= nil then
            return "paidLegal"
        end
        local isLate = invoice.settledDay ~= nil and invoice.dueDay ~= nil and invoice.settledDay > invoice.dueDay
        return isLate and "paidLate" or "paidOnTime"
    elseif invoice.status == STATUS.WRITTEN_OFF then
        return "unpaid"
    elseif invoice.status == STATUS.OVERDUE or invoice.status == STATUS.PURSUING then
        return "overdue"
    end
    return nil
end

-- 284: the share of a customer's invoices paid on time, as a whole percent
-- (rounded down, so 100 is every one), or nil with none to judge by.
function TheContractorFarmers.getPaidOnTimePercent(history)
    local total = history.paidOnTime + history.paidLate + history.paidLegal + history.unpaid + history.overdue
    if total == 0 then
        return nil
    end
    return math.floor(history.paidOnTime * 100 / total)
end

-- Editing (111) -----------------------------------------------------------------

-- Server: a farm's edit of a farmer or the official (name, gender, look),
-- checked as 066 checks a worker's. Any farm with a company may edit, and
-- the people are shared, so it changes them for everyone. Returns nil once
-- applied, or why it wasn't.
function TheContractorFarmers:editPerson(farmId, personId, name, gender, appearance)
    local person = self.people[personId]
    if person == nil then
        return string.format("there's no person %d", personId)
    end
    local company = g_currentMission.TheContractor.Company
    if company == nil or not company:hasCompany(farmId) then
        TCLog.warning("TheContractor: edit of person %d (%s) refused: farm %d has no company", personId, person.name,
            farmId)
        return "only a farm with a company can edit people"
    end
    local problem = TheContractorStaff.getEditProblem(name, gender, appearance)
    if problem ~= nil then
        TCLog.warning("TheContractor: edit of person %d (%s) refused: %s", personId, person.name, problem)
        return problem
    end

    name = TheContractorStaff.cleanName(name)
    TCLog.info("TheContractor: farm %d edited person %d: %s -> %s, %s -> %s", farmId, personId, person.name, name,
        person.gender, gender)
    self:applyPersonEdited(personId, name, gender, appearance)

    if g_server ~= nil then
        g_server:broadcastEvent(TCEditPersonEvent.new(farmId, personId, name, gender, appearance))
    end
    return nil
end

-- Every machine: the edit lands. The cached look goes, and the menu
-- reloads the portrait (066).
function TheContractorFarmers:applyPersonEdited(personId, name, gender, appearance)
    local person = self.people[personId]
    if person == nil then
        return
    end
    person.name = name
    person.gender = gender
    person.appearance = appearance
    person.playerStyle = nil
    -- 114: a farmer standing in their yard.
    TCYardFarmers.reloadLook(person)

    local menu = g_currentMission.TheContractor.MenuContractor
    if menu ~= nil then
        menu:onPersonEdited(personId)
    end
end

-- Any machine: the people or their land changed, so an open People tab
-- shows it.
local function notifyMenu()
    local menu = g_currentMission.TheContractor.MenuContractor
    if menu ~= nil and menu.onPeopleChanged ~= nil then
        menu:onPeopleChanged()
    end
end

-- Choosing who gets land, and who's near whom (pure) --------------------------------

local function distance(a, b)
    local dx, dz = a.x - b.x, a.z - b.z
    return math.sqrt(dx * dx + dz * dz)
end

-- How far a farmer's land is from a point (0 on it), or math.huge with no
-- land on the map.
local function distanceToLand(farmer, land, point)
    local nearest = math.huge
    for _, farmlandId in ipairs(farmer.farmlandIds) do
        local farmland = land[farmlandId]
        if farmland ~= nil then
            nearest = math.min(nearest, farmlandId == point.id and 0 or distance(farmland, point))
        end
    end
    return nearest
end

-- 225: whether a farmer is a farm's neighbour: land of theirs within
-- NEAR_MARGIN of a farmland the farm owns (getLand's map, which has each
-- farmland's owner). Never the official.
function TheContractorFarmers.isFarmNeighbour(farmer, land, farmId)
    if farmer == nil or farmer.isOfficial or farmId == nil then
        return false
    end
    -- 259: a farm's landlord is, wherever the rest of their land is.
    local leases = g_currentMission.TheContractor.LandLeases
    if leases ~= nil and leases:isLandlord(farmer.id, farmId) then
        return true
    end
    -- 261: land the farm's let to a farmer is still the farm's.
    local lettings = g_currentMission.TheContractor.LandLettings
    for _, farmland in pairs(land or {}) do
        local letting = lettings ~= nil and lettings:getLetting(farmland.id) or nil
        if (farmland.ownerFarmId == farmId or letting ~= nil and letting.farmId == farmId) and
                distanceToLand(farmer, land, farmland) <= TheContractorFarmers.NEAR_MARGIN then
            return true
        end
    end
    return false
end

-- The farmers near `farmland` ({ id, x, z }): those whose land or yard is
-- within NEAR_MARGIN of the nearest, the one with the fewest acres for their
-- target first (then the nearer, then the lower id). Farmers with nothing on
-- the map are only considered when nobody has.
-- land: farmlandId -> { x, z, acres }; yards: farmlandId -> { x, z }.
function TheContractorFarmers.getNearestFarmers(farmers, farmland, land, yards)
    local candidates, nearest = {}, math.huge
    for _, farmer in ipairs(farmers) do
        local d = distanceToLand(farmer, land, farmland)
        local yard = farmer.yardFarmlandId ~= nil and yards[farmer.yardFarmlandId] or nil
        if yard ~= nil then
            d = math.min(d, distance(yard, farmland))
        end
        local share = TheContractorFarmers.getAcres(farmer, land) / math.max(farmer.targetAcres or 0, 1)
        table.insert(candidates, { farmer = farmer, distance = d, share = share })
        nearest = math.min(nearest, d)
    end

    local near = {}
    for _, candidate in ipairs(candidates) do
        if candidate.distance <= nearest + TheContractorFarmers.NEAR_MARGIN then
            table.insert(near, candidate)
        end
    end
    table.sort(near, function(a, b)
        if a.share ~= b.share then
            return a.share < b.share
        elseif a.distance ~= b.distance then
            return a.distance < b.distance
        end
        return a.farmer.id < b.farmer.id
    end)
    local result = {}
    for i, candidate in ipairs(near) do
        result[i] = candidate.farmer
    end
    return result
end

-- The farmer to take a farmland: the first of those near it, or nil with no
-- farmers.
function TheContractorFarmers.chooseHolder(farmers, farmland, land, yards)
    return TheContractorFarmers.getNearestFarmers(farmers, farmland, land, yards)[1]
end

-- A farmer's places on the map: their farmlands' and their yard's points.
local function getPlaces(farmer, land, yards)
    local places = {}
    for _, farmlandId in ipairs(farmer.farmlandIds or {}) do
        if land[farmlandId] ~= nil then
            table.insert(places, land[farmlandId])
        end
    end
    local yard = farmer.yardFarmlandId ~= nil and yards[farmer.yardFarmlandId] or nil
    if yard ~= nil then
        table.insert(places, yard)
    end
    return places
end

-- 129: the farmers (never the official, never the farmer themselves) with
-- land or a yard within NEAR_MARGIN of the farmer's land or yard, by id.
-- farmers: getFarmers'; land: getLand's map; yards: getFreeYards'.
function TheContractorFarmers.getNeighbours(farmers, farmer, land, yards)
    local neighbours = {}
    local own = getPlaces(farmer, land, yards)
    for _, other in ipairs(farmers) do
        if other.id ~= farmer.id and not other.isOfficial then
            local isNear = false
            for _, place in ipairs(getPlaces(other, land, yards)) do
                for _, ownPlace in ipairs(own) do
                    if distance(place, ownPlace) <= TheContractorFarmers.NEAR_MARGIN then
                        isNear = true
                    end
                end
            end
            if isNear then
                table.insert(neighbours, other)
            end
        end
    end
    table.sort(neighbours, function(a, b)
        return a.id < b.id
    end)
    return neighbours
end

-- The farmer to take a free yard ({ farmlandId, x, z, declared }), by
-- 109's rule: the farmer whose land is nearest, if they have no yard and
-- it's within MAX_YARD_DISTANCE. A declared yard (117): the nearest farmer
-- without a yard, however far (the lowest id among those with no land on
-- the map). nil otherwise.
function TheContractorFarmers.chooseYardHolder(farmers, yard, land)
    local nearest, nearestDistance = nil, math.huge
    local point = { id = yard.farmlandId, x = yard.x, z = yard.z }
    for _, farmer in ipairs(farmers) do
        if not yard.declared or farmer.yardFarmlandId == nil then
            local d = distanceToLand(farmer, land, point)
            if nearest == nil or d < nearestDistance or (d == nearestDistance and farmer.id < nearest.id) then
                nearest, nearestDistance = farmer, d
            end
        end
    end
    if nearest ~= nil and nearest.yardFarmlandId == nil and
            (yard.declared or nearestDistance <= TheContractorFarmerSplit.MAX_YARD_DISTANCE) then
        return nearest
    end
    return nil
end

-- Generation (server) -------------------------------------------------------------

function TheContractorFarmers:takeId()
    local id = self.nextId
    self.nextId = self.nextId + 1
    return id
end

function TheContractorFarmers:isNameTaken(name)
    for _, person in pairs(self.people) do
        if person.name == name then
            return true
        end
    end
    return false
end

-- A new person with a name and a look, not yet added.
function TheContractorFarmers:makePerson()
    local gender = TCWorkerAppearance.rollGender()
    local name = TheContractorStaff.generateName(gender)
    for _ = 2, TheContractorFarmers.NAME_TRIES do
        if not self:isNameTaken(name) then
            break
        end
        name = TheContractorStaff.generateName(gender)
    end
    return {
        id = self:takeId(),
        name = name,
        gender = gender,
        appearance = TCWorkerAppearance.roll(gender),
        isOfficial = false,
        farmlandIds = {},
        yardFarmlandId = nil,
        targetAcres = 0,
    }
end

-- Throws any farmers away and makes them again from a fresh split of the
-- land no player owns. The official is kept (and made if there's none).
function TheContractorFarmers:generate(targetAcres, seed)
    local result = TheContractorFarmerSplit.splitLiveMap(targetAcres, seed)

    local official = self:getOfficial()
    self.people = {}
    if official == nil then
        official = self:makePerson()
        official.isOfficial = true
    end
    self.people[official.id] = official
    self.officialId = official.id

    for _, share in ipairs(result.farmers) do
        local farmer = self:makePerson()
        for _, farmlandId in ipairs(share.farmlandIds) do
            table.insert(farmer.farmlandIds, farmlandId)
        end
        farmer.yardFarmlandId = share.yardFarmlandId
        farmer.targetAcres = share.target
        farmer.payHabit = TheContractorFarmers.rollPayHabit()
        farmer.frugality = TheContractorQuotes.rollFrugality()
        self.people[farmer.id] = farmer
    end
    self.seed = seed
    self.targetAcres = targetAcres

    TCLog.info("TheContractor: generated %d farmer(s) from %.0f acres (target %s, seed %d), official #%d",
        #result.farmers, result.totalAcres, tostring(targetAcres), seed, official.id)
end

-- Server, once a load's map is in place (TheContractor:resolveSavedVehicles):
-- the first time on a save, generates the people; otherwise tidies their
-- land. Then gives any job without a customer one.
function TheContractorFarmers:setUp()
    if self.isSetUp or not g_currentMission:getIsServer() then
        return
    end
    self.isSetUp = true

    if not self:hasGenerated() then
        self:generate(TheContractorFarmerSplit.getTargetAcres(), math.random(1, 99999))
    else
        self:reconcileLand()
        self:ensurePayHabits()
        self:ensureFrugality()
    end
    -- 121: everyone's fleet, made or filled in.
    TheContractorFarmerFleet.ensureAll()
    self:linkJobs(false)
    self:linkLogbook()
    notifyMenu()
end

-- Server, at setUp (before any client joins, so nobody needs telling): a
-- logbook entry from before 111 has no customer, so it gets one the way a
-- job would from its field (or the official for an offField job). A
-- workshop entry (100) has none, nor (203) one for the farm's own field,
-- nor (204) one for another farm's posted job.
function TheContractorFarmers:linkLogbook()
    local logbook = g_currentMission.TheContractor.Logbook
    if logbook == nil then
        return 0
    end
    local count = 0
    for _, farmEntries in pairs(logbook.jobEntriesByFarm) do
        for _, entry in pairs(farmEntries) do
            if entry.customerId == nil and entry.location == nil and not entry.ownField and
                    entry.customerFarmName == nil then
                local jobDef = TheContractorJobGeneration.JOB_TYPES[entry.jobType]
                if jobDef ~= nil and jobDef.offField then
                    entry.customerId = self.officialId
                else
                    entry.customerId = self:getCustomerIdForField(entry.fieldId)
                end
                count = count + 1
            end
        end
    end
    if count > 0 then
        TCLog.info("TheContractor: %d older logbook job(s) given a customer from their fields", count)
    end
    return count
end

-- Server: gives jobs their customer, every job's again (all) or only those
-- without one (or whose customer is gone). Spilt crops follow their
-- original job, so jobs go in id order. Returns the changes, { farmId,
-- jobId, customerId (0 for none) }.
function TheContractorFarmers:linkJobs(all)
    local links = {}
    local jobs = g_currentMission.TheContractor.Jobs
    if jobs == nil then
        return links
    end
    local list = {}
    for _, farmJobs in pairs(jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            table.insert(list, job)
        end
    end
    table.sort(list, function(a, b)
        return a.id < b.id
    end)
    for _, job in ipairs(list) do
        if all or job.customerId == nil or self.people[job.customerId] == nil then
            local customerId = self:getCustomerIdForJob(job)
            if customerId ~= job.customerId then
                job.customerId = customerId
                table.insert(links, { farmId = job.farmId, jobId = job.id, customerId = customerId or 0 })
            end
        end
    end
    return links
end

-- The farmer whose machine or yard a job's about, or nil: it's only theirs,
-- so it can't be linked to someone else from its field.
local function getTiedFarmerId(job)
    local tied = job:getYardData() or job.refuel or job.workshop or job.lotInspection
    return tied ~= nil and tied.farmerId or nil
end

-- 268, every machine: why the farmers can't be made again now
-- (REGENERATE_PROBLEM), or nil. A job taken on in a farmer's yard, or with
-- their machine, needs that farmer to the end (the machine's sent for again
-- after a load), and a day out that's set out has farmers at it.
TheContractorFarmers.REGENERATE_PROBLEM = { JOB = "job", EVENT = "event" }
function TheContractorFarmers.getRegenerateProblem()
    local tc = g_currentMission.TheContractor
    if tc.PublicEvents ~= nil then
        for _, kind in ipairs(tc.PublicEvents:getKinds()) do
            local event = kind:getEvent()
            if event ~= nil and TheContractorEventDay.isOnTheField(event.state) then
                return TheContractorFarmers.REGENERATE_PROBLEM.EVENT
            end
        end
    end
    for _, farmJobs in pairs(tc.Jobs ~= nil and tc.Jobs.jobsByFarm or {}) do
        for _, job in pairs(farmJobs) do
            if (job:isYardJob() or job.refuel ~= nil) and not job:isTerminal() and
                    job.state ~= TheContractorJob.STATE.OFFERED then
                return TheContractorFarmers.REGENERATE_PROBLEM.JOB
            end
        end
    end
    return nil
end

-- Server: offers about a farmer's own machine or yard go with the farmer,
-- nobody to blame.
function TheContractorFarmers:withdrawTiedOffers()
    local jobs = g_currentMission.TheContractor.Jobs
    local offers = {}
    for _, farmJobs in pairs(jobs ~= nil and jobs.jobsByFarm or {}) do
        for _, job in pairs(farmJobs) do
            if job.state == TheContractorJob.STATE.OFFERED and getTiedFarmerId(job) ~= nil then
                table.insert(offers, job)
            end
        end
    end
    for _, job in ipairs(offers) do
        jobs:transitionJobState(job.farmId, job.id, TheContractorJob.STATE.DECLINED, nil,
            TheContractorRelationships.DECLINE_REASON.MOVED_ON)
    end
end

-- Every machine, once the farmers have been made again: a day out that's
-- announced is hosted by whoever has its field now, or it would be
-- cancelled as having changed hands (EventDay:checkField).
function TheContractorFarmers:rehostEvents()
    local events = g_currentMission.TheContractor.PublicEvents
    if events == nil then
        return
    end
    for _, kind in ipairs(events:getKinds()) do
        local event = kind:getEvent()
        if event ~= nil and self.people[event.hostFarmerId] == nil then
            events:replaceHost(event.hostFarmerId, self:getCustomerIdForField(event.fieldId))
        end
    end
end

-- Server: tcFarmer regenerate and the settings page's button (268,
-- TCFarmerReroll). A new split and new farmers; every job is linked again
-- from its field, and everyone's told. Ask getRegenerateProblem first.
function TheContractorFarmers:regenerate(targetAcres)
    self:withdrawTiedOffers()
    self:generate(targetAcres, math.random(1, 99999))
    TheContractorFarmerFleet.ensureAll()
    -- 113: the old farmers' relationships go with them.
    g_currentMission.TheContractor.Relationships:forgetMissing(self.people)
    if g_currentMission.TheContractor.Goodwill ~= nil then
        g_currentMission.TheContractor.Goodwill:forgetMissing(self.people)
    end
    local links = self:linkJobs(true)
    if g_server ~= nil then
        g_server:broadcastEvent(TCFarmersEvent.new(self, links))
    end
    self:rehostEvents()
    -- 279: and the bales the old ones had for sale.
    if g_currentMission.TheContractor.BaleSales ~= nil then
        g_currentMission.TheContractor.BaleSales:onFarmersRegenerated()
    end
    -- 259: leased land's landlords went with the old farmers.
    if g_currentMission.TheContractor.LandLeases ~= nil then
        g_currentMission.TheContractor.LandLeases:repickLandlords()
    end
    -- 261: and the farms' own let land has new tenants.
    if g_currentMission.TheContractor.LandLettings ~= nil then
        g_currentMission.TheContractor.LandLettings:onNewSplit()
    end
    -- 260: and the land they were offering.
    if g_currentMission.TheContractor.LandOffers ~= nil then
        g_currentMission.TheContractor.LandOffers:check()
    end
    notifyMenu()
    TCFarmerReroll.onDone()
    return links
end

-- Land changing hands (server) ----------------------------------------------------

function TheContractorFarmers:startListening()
    if g_currentMission:getIsServer() then
        g_messageCenter:subscribe(MessageType.FARMLAND_OWNER_CHANGED, self.onFarmlandOwnerChanged, self)
        -- 229: the machines age.
        g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, self.onPeriodChanged, self)
    end
end

function TheContractorFarmers:stopListening()
    g_messageCenter:unsubscribe(MessageType.FARMLAND_OWNER_CHANGED, self)
    g_messageCenter:unsubscribe(MessageType.PERIOD_CHANGED, self)
end

-- Server: a month's gone by (229).
function TheContractorFarmers:onPeriodChanged()
    if self.isSetUp then
        TheContractorFarmerFleet.onMonthPassed()
    end
end

function TheContractorFarmers:onFarmlandOwnerChanged(farmlandId, farmId, loadFromSavegame)
    -- 239: a yard bought by a player loses the farmer's stock.
    if not loadFromSavegame and TheContractorYardHerds ~= nil then
        TheContractorYardHerds.onFarmlandOwnerChanged(farmlandId, farmId)
    end
    -- A savegame's own land is tidied up by setUp.
    if loadFromSavegame or not self.isSetUp then
        return
    end
    -- 259: first, so leased land goes back to its landlord, not a neighbour.
    if g_currentMission.TheContractor.LandLeases ~= nil then
        g_currentMission.TheContractor.LandLeases:onFarmlandOwnerChanged(farmlandId, farmId)
    end
    self:reconcileLand()
    -- 260: last, once the land's holders are right again.
    if g_currentMission.TheContractor.LandOffers ~= nil then
        g_currentMission.TheContractor.LandOffers:check()
    end
end

local function isFree(farmland)
    return farmland ~= nil and farmland.ownerFarmId == FarmlandManager.NO_OWNER_FARM_ID
end

-- Brings every farmer's land in line with the map (see the file header),
-- given its field land and free yards (by farmland id). Returns the ids of
-- the farmers whose holding changed, as a set.
function TheContractorFarmers:reconcileWith(land, landList, yards)
    local changed = {}
    local farmers = self:getFarmers()

    -- 117: a declared yard isn't field land.
    local function isFieldLand(farmlandId)
        local yard = yards[farmlandId]
        return isFree(land[farmlandId]) and not (yard ~= nil and yard.declared)
    end

    -- What a farmer can no longer have.
    local held = {}
    for _, farmer in ipairs(farmers) do
        local kept = {}
        for _, farmlandId in ipairs(farmer.farmlandIds) do
            if isFieldLand(farmlandId) and not held[farmlandId] then
                held[farmlandId] = true
                table.insert(kept, farmlandId)
            end
        end
        if #kept ~= #farmer.farmlandIds then
            farmer.farmlandIds = kept
            changed[farmer.id] = true
        end
        if farmer.yardFarmlandId ~= nil and yards[farmer.yardFarmlandId] == nil then
            farmer.yardFarmlandId = nil
            changed[farmer.id] = true
        end
    end

    -- Field land nobody has.
    for _, farmland in ipairs(landList) do
        if isFieldLand(farmland.id) and not held[farmland.id] then
            local holder = TheContractorFarmers.chooseHolder(farmers, farmland, land, yards)
            if holder ~= nil then
                held[farmland.id] = true
                table.insert(holder.farmlandIds, farmland.id)
                table.sort(holder.farmlandIds)
                changed[holder.id] = true
            end
        end
    end

    -- Yards nobody has.
    local yardTaken = {}
    for _, farmer in ipairs(farmers) do
        if farmer.yardFarmlandId ~= nil then
            yardTaken[farmer.yardFarmlandId] = true
        end
    end
    local freeYards = {}
    for farmlandId, yard in pairs(yards) do
        if not yardTaken[farmlandId] then
            table.insert(freeYards, yard)
        end
    end
    -- Declared ones (117) first, so a farmer without a yard goes to them,
    -- then the most yard-like, so a big farm isn't left empty for a house
    -- and a shed.
    table.sort(freeYards, function(a, b)
        local better = TheContractorFarmerSplit.isMoreYardLike(a, b)
        if better ~= nil then
            return better
        end
        return a.farmlandId < b.farmlandId
    end)
    for _, yard in ipairs(freeYards) do
        local holder = TheContractorFarmers.chooseYardHolder(farmers, yard, land)
        if holder ~= nil then
            holder.yardFarmlandId = yard.farmlandId
            changed[holder.id] = true
        end
    end

    return changed
end

-- Server: reconcileWith on the live map, telling the clients what changed.
function TheContractorFarmers:reconcileLand()
    local land, landList = TheContractorFarmers.getLand()
    local changed = self:reconcileWith(land, landList, TheContractorFarmers.getFreeYards())
    local ids = {}
    for id in pairs(changed) do
        table.insert(ids, id)
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local farmer = self.people[id]
        TCLog.info("TheContractor: farmer #%d now holds %d farmland(s) (%s), yard %s", id, #farmer.farmlandIds,
            table.concat(farmer.farmlandIds, ", "), tostring(farmer.yardFarmlandId))
        if g_server ~= nil then
            g_server:broadcastEvent(TCFarmerLandEvent.new(farmer))
        end
    end
    if #ids > 0 then
        -- 121: a new yard or more land can bring machines (never takes any).
        if self.isSetUp then
            TheContractorFarmerFleet.ensureAll()
        end
        notifyMenu()
    end
    return ids
end

-- Clients: TCFarmerLandEvent.
function TheContractorFarmers:applyLand(personId, farmlandIds, yardFarmlandId)
    local person = self.people[personId]
    if person == nil then
        return
    end
    person.farmlandIds = farmlandIds
    person.yardFarmlandId = yardFarmlandId
    notifyMenu()
end

-- Any machine (122): a farmer's machines changed, so an open People tab
-- shows them.
function TheContractorFarmers:onFleetChanged(personId)
    notifyMenu()
end

-- Clients: TCFarmerFleetEvent (122), the streamed part of a farmer's fleet.
function TheContractorFarmers:applyFleet(personId, machines)
    local person = self.people[personId]
    if person == nil then
        return
    end
    person.machines = machines
    self:onFleetChanged(personId)
end

-- Clients: TCFarmersEvent (new farmers, and the jobs linked to them).
function TheContractorFarmers:applyState(state, links)
    self:setState(state)
    g_currentMission.TheContractor.Relationships:forgetMissing(self.people)
    if g_currentMission.TheContractor.Goodwill ~= nil then
        g_currentMission.TheContractor.Goodwill:forgetMissing(self.people)
    end
    local jobs = g_currentMission.TheContractor.Jobs
    for _, link in ipairs(links or {}) do
        local job = jobs ~= nil and jobs:getJob(link.farmId, link.jobId) or nil
        if job ~= nil then
            job.customerId = link.customerId ~= 0 and link.customerId or nil
        end
    end
    self:rehostEvents()
    notifyMenu()
    TCFarmerReroll.onDone()
end

-- Server: a farmland no farmer holds goes to this one, before its owner's
-- changed to nobody (259's leases handed back, 261's land let): once it is
-- nobody's, land without a farmer goes to a neighbour. False if it can't.
function TheContractorFarmers:takeOnFarmland(farmerId, farmlandId)
    local farmer = self:getPerson(farmerId)
    if farmer == nil or farmer.isOfficial or self:getHolder(farmlandId) ~= nil then
        return false
    end
    local farmlandIds = { farmlandId }
    for _, id in ipairs(farmer.farmlandIds) do
        table.insert(farmlandIds, id)
    end
    table.sort(farmlandIds)
    self:applyLand(farmer.id, farmlandIds, farmer.yardFarmlandId)
    if g_server ~= nil then
        g_server:broadcastEvent(TCFarmerLandEvent.new(farmer))
    end
    return true
end

-- Land changing hands between farmers (128, server) --------------------------------

-- Server: a farmland one farmer holds goes to another (a field sold). Both
-- holdings go to the clients, and the buyer's fleet may grow, as on 110's
-- land path. Returns true once done.
function TheContractorFarmers:transferFarmland(farmlandId, buyerId)
    local seller = self:getHolder(farmlandId)
    local buyer = self.people[buyerId]
    if seller == nil or buyer == nil or buyer.isOfficial or seller == buyer then
        return false
    end
    local kept = {}
    for _, id in ipairs(seller.farmlandIds) do
        if id ~= farmlandId then
            table.insert(kept, id)
        end
    end
    seller.farmlandIds = kept
    table.insert(buyer.farmlandIds, farmlandId)
    table.sort(buyer.farmlandIds)
    TCLog.info("TheContractor: farmland %d passed from farmer #%d to farmer #%d", farmlandId, seller.id, buyer.id)

    if g_server ~= nil then
        g_server:broadcastEvent(TCFarmerLandEvent.new(seller))
        g_server:broadcastEvent(TCFarmerLandEvent.new(buyer))
    end
    TheContractorFarmerFleet.ensureAll()
    notifyMenu()
    return true
end

-- Server: a farmer retires and a successor takes over (see the file
-- header): their farmlands, yard, target and fleet (the same records, so
-- 122's edits stay), with a pay habit of their own. Returns the successor,
-- or nil.
function TheContractorFarmers:retireFarmer(farmerId)
    local farmer = self.people[farmerId]
    if farmer == nil or farmer.isOfficial then
        return nil
    end
    local successor = self:makePerson()
    successor.farmlandIds = farmer.farmlandIds
    successor.yardFarmlandId = farmer.yardFarmlandId
    successor.targetAcres = farmer.targetAcres
    successor.machines = farmer.machines
    successor.mediumRoll = farmer.mediumRoll
    successor.weederRoll, successor.rollerRoll = farmer.weederRoll, farmer.rollerRoll
    successor.payHabit = TheContractorFarmers.rollPayHabit()
    successor.frugality = TheContractorQuotes.rollFrugality()
    TCLog.info("TheContractor: farmer #%d (%s) retired, farmer #%d (%s) takes over", farmer.id, farmer.name,
        successor.id, successor.name)

    self:applyRetirement(farmer.id, successor, self.nextId)
    if g_server ~= nil then
        g_server:broadcastEvent(TCFarmerRetiredEvent.new(farmer.id, successor, self.nextId))
    end
    return successor
end

-- Every machine: the retirement lands. The successor replaces the old
-- farmer, takes on half their relationships, and everything holding the
-- old id holds theirs (replacePersonReferences). Every machine holds the
-- same jobs, incidents and messages, so each works the changes out itself.
function TheContractorFarmers:applyRetirement(oldId, successor, nextId)
    local tc = g_currentMission.TheContractor
    if tc.Relationships ~= nil then
        tc.Relationships:inheritScores(oldId, successor.id)
    end
    -- 225: half the goodwill too.
    if tc.Goodwill ~= nil then
        tc.Goodwill:inheritBalances(oldId, successor.id)
    end
    self:replacePersonReferences(oldId, successor.id)
    self.people[oldId] = nil
    self.people[successor.id] = successor
    self.nextId = math.max(self.nextId, nextId or 0, successor.id + 1)
    notifyMenu()
end

-- Every machine: every job, incident, inbox message and arrival holding a
-- person's id holds newId instead. Returns how many jobs' customer changed.
function TheContractorFarmers:replacePersonReferences(oldId, newId)
    local tc = g_currentMission.TheContractor
    local function replace(holder)
        if holder ~= nil and holder.farmerId == oldId then
            holder.farmerId = newId
        end
    end
    local count = 0
    if tc.Jobs ~= nil then
        for _, farmJobs in pairs(tc.Jobs.jobsByFarm) do
            for _, job in pairs(farmJobs) do
                if job.customerId == oldId then
                    job.customerId = newId
                    count = count + 1
                end
                -- 116, 123: a favour's or breakdown's machine; 124, 126,
                -- 127: a yard job's or refuel's; 152: a lot inspection's.
                replace(job.workshop)
                replace(job.yardDelivery)
                replace(job.yardHaul)
                replace(job.yardPallets)
                replace(job.yardAnimals)
                replace(job.transport)
                replace(job.refuel)
                replace(job.lotInspection)
            end
        end
    end
    if tc.RandomEvents ~= nil then
        for _, incident in pairs(tc.RandomEvents.incidents) do
            replace(incident.data)
            -- 260: a sale waiting on its tenant.
            if incident.data.sellerId == oldId then
                incident.data.sellerId = newId
            end
            if incident.data.buyerId == oldId then
                incident.data.buyerId = newId
            end
        end
    end
    if tc.Inbox ~= nil then
        for _, message in pairs(tc.Inbox.messagesById) do
            replace(message.payload)
        end
    end
    -- 137: an auction's host (163: any day out's).
    if tc.PublicEvents ~= nil then
        tc.PublicEvents:replaceHost(oldId, newId)
    end
    -- 130: today's chats (the server's only).
    if tc.YardTalk ~= nil then
        tc.YardTalk:replacePerson(oldId, newId)
    end
    -- 254: when they last had animals to sell (the server's only).
    if tc.YardAnimals ~= nil then
        tc.YardAnimals:replacePerson(oldId, newId)
    end
    -- 271: their machines replaced this month (the server's only).
    if tc.Transport ~= nil then
        tc.Transport:replacePerson(oldId, newId)
    end
    -- 225: a farm's loans of their machines.
    if tc.Goodwill ~= nil then
        tc.Goodwill:replacePerson(oldId, newId)
    end
    -- 233: who's bought from a bale advert lately (the server's only).
    if tc.BaleAdverts ~= nil then
        tc.BaleAdverts:replacePerson(oldId, newId)
    end
    -- 236: their bale supply agreements.
    if tc.BaleSupply ~= nil then
        tc.BaleSupply:replacePerson(oldId, newId)
    end
    -- 279: bales they've for sale, or sold and not yet fetched.
    if tc.BaleSales ~= nil then
        tc.BaleSales:replacePerson(oldId, newId)
    end
    -- 259: the land they've leased out.
    if tc.LandLeases ~= nil then
        tc.LandLeases:replacePerson(oldId, newId)
    end
    -- 261: about to reply to an advert.
    if tc.LandLettings ~= nil then
        tc.LandLettings:replacePerson(oldId, newId)
    end
    -- 250: out working their field.
    if tc.FarmersAtWork ~= nil then
        tc.FarmersAtWork:replacePerson(oldId, newId)
    end
    -- 100's queue (the server's only).
    if tc.RepairContracts ~= nil then
        for _, entry in ipairs(tc.RepairContracts.arrivals or {}) do
            replace(entry)
        end
        for _, entry in ipairs(tc.RepairContracts.removals or {}) do
            replace(entry)
        end
    end
    return count
end

-- Persistence ---------------------------------------------------------------------

local function encodeIds(ids)
    local parts = {}
    for _, id in ipairs(ids) do
        table.insert(parts, tostring(id))
    end
    return table.concat(parts, " ")
end

local function decodeIds(text)
    local ids = {}
    for token in string.gmatch(text or "", "%d+") do
        table.insert(ids, tonumber(token))
    end
    table.sort(ids)
    return ids
end

-- 116, 121: a farmer's machines, under their person key; nil with none.
function TheContractorFarmers.loadMachines(xmlFile, personKey)
    local machines = {}
    local index = 0
    while true do
        local key = string.format("%s.machine(%d)", personKey, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local machine = {
            id = getXMLInt(xmlFile, key .. "#id"),
            -- 121 (nil on 116's machines: TheContractorFarmerFleet gives one).
            role = getXMLString(xmlFile, key .. "#role"),
            attachedTo = getXMLInt(xmlFile, key .. "#attachedTo"),
            xmlFilename = getXMLString(xmlFile, key .. "#xmlFilename"),
            seed = getXMLInt(xmlFile, key .. "#seed"),
            hours = getXMLFloat(xmlFile, key .. "#hours"),
            -- 229 (nil before it: TheContractorFarmerFleet.ensureAge gives
            -- one). 116's hoursDay and hoursPerMonth are no longer read.
            ageMonths = getXMLInt(xmlFile, key .. "#ageMonths"),
            edited = getXMLBool(xmlFile, key .. "#edited") == true or nil,
            fitted = {},
        }
        local fittedIndex = 0
        while true do
            local fittedKey = string.format("%s.fitted(%d)", key, fittedIndex)
            if not hasXMLProperty(xmlFile, fittedKey) then
                break
            end
            local part = getXMLString(xmlFile, fittedKey .. "#part")
            local day = getXMLInt(xmlFile, fittedKey .. "#day")
            if part ~= nil and day ~= nil then
                machine.fitted[part] = day
            end
            fittedIndex = fittedIndex + 1
        end
        if machine.id ~= nil and machine.xmlFilename ~= nil and machine.seed ~= nil then
            table.insert(machines, machine)
        else
            TCLog.warning("TheContractor: skipping %s in the save, no id, model or seed", key)
        end
        index = index + 1
    end
    return #machines > 0 and machines or nil
end

function TheContractorFarmers.saveMachines(xmlFile, personKey, machines)
    for index, machine in ipairs(machines or {}) do
        local key = string.format("%s.machine(%d)", personKey, index - 1)
        setXMLInt(xmlFile, key .. "#id", machine.id)
        if machine.role ~= nil then
            setXMLString(xmlFile, key .. "#role", machine.role)
        end
        if machine.attachedTo ~= nil then
            setXMLInt(xmlFile, key .. "#attachedTo", machine.attachedTo)
        end
        setXMLString(xmlFile, key .. "#xmlFilename", machine.xmlFilename)
        setXMLInt(xmlFile, key .. "#seed", machine.seed)
        if machine.hours ~= nil then
            setXMLFloat(xmlFile, key .. "#hours", machine.hours)
        end
        if machine.ageMonths ~= nil then
            setXMLInt(xmlFile, key .. "#ageMonths", machine.ageMonths)
        end
        if machine.edited then
            setXMLBool(xmlFile, key .. "#edited", true)
        end
        -- By part, so the save doesn't shuffle.
        local parts = {}
        for part in pairs(machine.fitted or {}) do
            table.insert(parts, part)
        end
        table.sort(parts)
        for fittedIndex, part in ipairs(parts) do
            local fittedKey = string.format("%s.fitted(%d)", key, fittedIndex - 1)
            setXMLString(xmlFile, fittedKey .. "#part", part)
            setXMLInt(xmlFile, fittedKey .. "#day", machine.fitted[part])
        end
    end
end

function TheContractorFarmers:loadFromXMLFile(xmlFile)
    local rootKey = string.format("%s.farmers", TheContractor.SaveKey)
    if not hasXMLProperty(xmlFile, rootKey) then
        return
    end
    self.nextId = getXMLInt(xmlFile, rootKey .. "#nextId") or 1
    self.seed = getXMLInt(xmlFile, rootKey .. "#seed")
    self.targetAcres = getXMLFloat(xmlFile, rootKey .. "#targetAcres")
    self.people = {}
    self.officialId = nil

    local index = 0
    while true do
        local key = string.format("%s.person(%d)", rootKey, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local id = getXMLInt(xmlFile, key .. "#id")
        local name = getXMLString(xmlFile, key .. "#name")
        if id ~= nil and name ~= nil then
            local person = {
                id = id,
                name = name,
                gender = getXMLString(xmlFile, key .. "#gender") or TheContractorStaff.guessGender(name),
                appearance = TCWorkerAppearance.readXML(xmlFile, key .. ".appearance"),
                isOfficial = getXMLBool(xmlFile, key .. "#official") == true,
                farmlandIds = decodeIds(getXMLString(xmlFile, key .. "#farmlands")),
                yardFarmlandId = getXMLInt(xmlFile, key .. "#yard"),
                targetAcres = getXMLFloat(xmlFile, key .. "#targetAcres") or 0,
                payHabit = getXMLString(xmlFile, key .. "#payHabit"),
                frugality = getXMLString(xmlFile, key .. "#frugality"),
                -- 249 (server): the roll for a second medium tractor.
                mediumRoll = getXMLFloat(xmlFile, key .. "#mediumRoll"),
                weederRoll = getXMLFloat(xmlFile, key .. "#weederRoll"),
                rollerRoll = getXMLFloat(xmlFile, key .. "#rollerRoll"),
                machines = TheContractorFarmers.loadMachines(xmlFile, key),
            }
            self.people[id] = person
            if person.isOfficial then
                self.officialId = id
            end
            self.nextId = math.max(self.nextId, id + 1)
        else
            TCLog.warning("TheContractor: skipping %s in the save, no id or name", key)
        end
        index = index + 1
    end
end

function TheContractorFarmers:saveToXmlFile(xmlFile)
    if not self:hasGenerated() then
        return
    end
    local rootKey = string.format("%s.farmers", TheContractor.SaveKey)
    setXMLInt(xmlFile, rootKey .. "#nextId", self.nextId)
    if self.seed ~= nil then
        setXMLInt(xmlFile, rootKey .. "#seed", self.seed)
    end
    if self.targetAcres ~= nil then
        setXMLFloat(xmlFile, rootKey .. "#targetAcres", self.targetAcres)
    end

    local people = self:getFarmers()
    table.insert(people, 1, self:getOfficial())
    for index, person in ipairs(people) do
        local key = string.format("%s.person(%d)", rootKey, index - 1)
        setXMLInt(xmlFile, key .. "#id", person.id)
        setXMLString(xmlFile, key .. "#name", person.name)
        setXMLString(xmlFile, key .. "#gender", person.gender)
        if person.isOfficial then
            setXMLBool(xmlFile, key .. "#official", true)
        else
            setXMLString(xmlFile, key .. "#farmlands", encodeIds(person.farmlandIds))
            setXMLFloat(xmlFile, key .. "#targetAcres", person.targetAcres)
            if person.payHabit ~= nil then
                setXMLString(xmlFile, key .. "#payHabit", person.payHabit)
            end
            if person.frugality ~= nil then
                setXMLString(xmlFile, key .. "#frugality", person.frugality)
            end
            if person.weederRoll ~= nil then
                setXMLFloat(xmlFile, key .. "#weederRoll", person.weederRoll)
            end
            if person.rollerRoll ~= nil then
                setXMLFloat(xmlFile, key .. "#rollerRoll", person.rollerRoll)
            end
            if person.mediumRoll ~= nil then
                setXMLFloat(xmlFile, key .. "#mediumRoll", person.mediumRoll)
            end
            if person.yardFarmlandId ~= nil then
                setXMLInt(xmlFile, key .. "#yard", person.yardFarmlandId)
            end
            TheContractorFarmers.saveMachines(xmlFile, key, person.machines)
        end
        TCWorkerAppearance.writeXML(xmlFile, key .. ".appearance", person.appearance)
    end
end

-- Wire ----------------------------------------------------------------------------

function TheContractorFarmers.writeIds(streamId, ids)
    streamWriteInt32(streamId, #ids)
    for _, id in ipairs(ids) do
        streamWriteInt32(streamId, id)
    end
end

function TheContractorFarmers.readIds(streamId)
    local ids = {}
    for _ = 1, streamReadInt32(streamId) do
        table.insert(ids, streamReadInt32(streamId))
    end
    return ids
end

-- The whole state, for initial client state and TCFarmersEvent.
function TheContractorFarmers:writeState(streamId)
    streamWriteInt32(streamId, self.nextId)
    streamWriteInt32(streamId, self.seed or -1)
    streamWriteFloat32(streamId, self.targetAcres or -1)
    local people = {}
    for _, person in pairs(self.people) do
        table.insert(people, person)
    end
    streamWriteInt32(streamId, #people)
    for _, person in ipairs(people) do
        TheContractorFarmers.writePerson(streamId, person)
    end
end

-- One person as clients hold them: never their pay habit (113) or their
-- machines' server-only fields (122). 128's TCFarmerRetiredEvent too.
function TheContractorFarmers.writePerson(streamId, person)
    streamWriteInt32(streamId, person.id)
    streamWriteString(streamId, person.name)
    streamWriteString(streamId, person.gender)
    streamWriteBool(streamId, person.isOfficial)
    TCWorkerAppearance.writeStream(streamId, person.appearance)
    TheContractorFarmers.writeIds(streamId, person.farmlandIds)
    streamWriteInt32(streamId, person.yardFarmlandId or 0)
    streamWriteFloat32(streamId, person.targetAcres)
    -- 122
    TheContractorFarmerFleet.writeStream(streamId, person.machines)
end

function TheContractorFarmers.readPerson(streamId)
    local person = {
        id = streamReadInt32(streamId),
        name = streamReadString(streamId),
        gender = streamReadString(streamId),
        isOfficial = streamReadBool(streamId),
        appearance = TCWorkerAppearance.readStream(streamId),
        farmlandIds = TheContractorFarmers.readIds(streamId),
    }
    local yardFarmlandId = streamReadInt32(streamId)
    person.yardFarmlandId = yardFarmlandId ~= 0 and yardFarmlandId or nil
    person.targetAcres = streamReadFloat32(streamId)
    person.machines = TheContractorFarmerFleet.readStream(streamId)
    return person
end

function TheContractorFarmers.readState(streamId)
    local state = { nextId = streamReadInt32(streamId), people = {} }
    local seed = streamReadInt32(streamId)
    state.seed = seed >= 0 and seed or nil
    local targetAcres = streamReadFloat32(streamId)
    state.targetAcres = targetAcres >= 0 and targetAcres or nil
    for _ = 1, streamReadInt32(streamId) do
        table.insert(state.people, TheContractorFarmers.readPerson(streamId))
    end
    return state
end

function TheContractorFarmers:setState(state)
    self.nextId = state.nextId
    self.seed = state.seed
    self.targetAcres = state.targetAcres
    self.people = {}
    self.officialId = nil
    for _, person in ipairs(state.people) do
        self.people[person.id] = person
        if person.isOfficial then
            self.officialId = person.id
        end
    end
end

function TheContractorFarmers:writeInitialClientState(streamId, connection)
    self:writeState(streamId)
end

function TheContractorFarmers:readInitialClientState(streamId, connection)
    self:setState(TheContractorFarmers.readState(streamId))
end

-- Console -------------------------------------------------------------------------

function TheContractorFarmers:getListText()
    if not self:hasGenerated() then
        return "No farmers yet: they're made on the server once the map has loaded."
    end
    local land = TheContractorFarmers.getLand()
    local farmers = self:getFarmers()
    local lines = { string.format("Farmers (%d), from a split at %s acres a farmer, seed %s:", #farmers,
        self.targetAcres ~= nil and string.format("%.0f", self.targetAcres) or "?", tostring(self.seed)) }
    for _, farmer in ipairs(farmers) do
        local holding = "no land"
        if #farmer.farmlandIds > 0 then
            holding = string.format("%.0f acres (target %.0f), %d farmland(s): %s",
                TheContractorFarmers.getAcres(farmer, land), farmer.targetAcres, #farmer.farmlandIds,
                table.concat(farmer.farmlandIds, ", "))
        end
        local yard = farmer.yardFarmlandId ~= nil and ("yard " .. farmer.yardFarmlandId) or "yard off the map"
        table.insert(lines, string.format("  #%d %s (%s): %s, %s", farmer.id, farmer.name, farmer.gender,
            holding, yard))
    end
    local official = self:getOfficial()
    table.insert(lines, string.format("Local official: #%d %s (%s)", official.id, official.name, official.gender))
    return table.concat(lines, "\n")
end

-- The farmers' yards on the map (tcDebug farmerYards) ---------------------------

-- A test aid, on this machine's map only: a pulsing circle on every
-- farmer's yard, labelled with the farmer, and one in another colour,
-- labelled "free", on each yard nobody holds.
TheContractorFarmers.HELD_YARD_COLOR = { 0.90, 0.20, 0.20, 1 }
TheContractorFarmers.FREE_YARD_COLOR = { 0.20, 0.55, 0.95, 1 }
-- nil when off, else the markers shown.
TheContractorFarmers.yardHotspots = nil

-- Pure: what to mark, from the farmers and the live map's yards (108's
-- getYards): { farmlandId, x, z, buildings (its yard buildings), farmer
-- (nil for a free yard) }, the held
-- ones first, each list by farmland. A farmer whose yard isn't a yard any
-- more (or has no position) isn't marked.
function TheContractorFarmers.getYardMarks(farmers, yards)
    local byId = {}
    for _, yard in ipairs(yards) do
        if yard.x ~= nil then
            byId[yard.farmlandId] = yard
        end
    end
    local held, free, holders = {}, {}, {}
    local function getBuildings(yard)
        return yard.group ~= nil and yard.group.yardBuildingCount or 0
    end
    for _, farmer in ipairs(farmers) do
        local yard = farmer.yardFarmlandId ~= nil and byId[farmer.yardFarmlandId] or nil
        if yard ~= nil then
            holders[yard.farmlandId] = true
            table.insert(held, { farmlandId = yard.farmlandId, x = yard.x, z = yard.z, buildings = getBuildings(yard),
                farmer = farmer })
        end
    end
    for _, yard in ipairs(yards) do
        if yard.x ~= nil and not holders[yard.farmlandId] then
            table.insert(free, { farmlandId = yard.farmlandId, x = yard.x, z = yard.z, buildings = getBuildings(yard) })
        end
    end
    local function byFarmland(a, b)
        return a.farmlandId < b.farmlandId
    end
    table.sort(held, byFarmland)
    table.sort(free, byFarmland)
    for _, mark in ipairs(free) do
        table.insert(held, mark)
    end
    return held
end

function TheContractorFarmers.hideYardMarkers()
    local hotspots = TheContractorFarmers.yardHotspots
    if hotspots == nil then
        return
    end
    for _, hotspot in ipairs(hotspots) do
        if g_currentMission ~= nil and g_currentMission.removeMapHotspot ~= nil and g_currentMission.hud ~= nil then
            g_currentMission:removeMapHotspot(hotspot)
        end
        hotspot:delete()
    end
    TheContractorFarmers.yardHotspots = nil
end

-- Marks every yard (see above). Returns how many held and free yards.
function TheContractorFarmers:showYardMarkers()
    TheContractorFarmers.hideYardMarkers()
    local tc = g_currentMission.TheContractor
    if AbstractFieldMissionHotspot == nil or FarmlandHotspot == nil or g_currentMission.addMapHotspot == nil or
            tc.Yards == nil then
        return 0, 0
    end
    local hotspots = {}
    TheContractorFarmers.yardHotspots = hotspots
    local heldCount, freeCount = 0, 0
    for _, mark in ipairs(TheContractorFarmers.getYardMarks(self:getFarmers(), (tc.Yards:getYards()))) do
        local color, label
        if mark.farmer ~= nil then
            color, label = TheContractorFarmers.HELD_YARD_COLOR, string.format("#%d %s (%d)", mark.farmer.id,
                mark.farmer.name, mark.buildings)
            heldCount = heldCount + 1
        else
            color, label = TheContractorFarmers.FREE_YARD_COLOR, string.format("free #%d (%d)", mark.farmlandId,
                mark.buildings)
            freeCount = freeCount + 1
        end
        local circle = TheContractorYards.addMarker(hotspots, mark.x, mark.z, TheContractorYards.YARD_MARKER_RADIUS)
        if circle.circle ~= nil then
            circle.circle:setColor(color[1], color[2], color[3], color[4])
        end
        TheContractorFarmerSplit.addLabel(hotspots, mark.x, mark.z, label, color)
    end
    return heldCount, freeCount
end

function TheContractorFarmers.registerConsoleCommands()
    TCConsole.registerHint("farmer", "a farmer's id or full name (tcFarmer list)")
    TCConsole.registerHint("targetAcres", "acres a farmer, the Average land per farmer setting by default")
    TCConsole.registerHint("seed", "any whole number; the same seed gives the same split (left out, a random one, printed)")

    TCConsole.register("farmer", "list", {
        description = "The farmers and the local official: ids, names, acres, farmlands and yards",
        serverOnly = false,
        run = function()
            return g_currentMission.TheContractor.Farmers:getListText()
        end,
    })

    -- 109's split, changing nothing; show marks it on this machine's map.
    for _, mode in ipairs({ "preview", "show" }) do
        TCConsole.register("farmer", mode, {
            args = "[targetAcres] [seed]",
            description = mode == "preview" and "How the land would be split between farmers now, changing nothing" or
                "The same, and label each farmland with its farmer on this machine's map",
            serverOnly = false,
            run = function(_, args)
                return TheContractorFarmerSplit.runPreview(mode, { mode, args[1], args[2] })
            end,
        })
    end

    TCConsole.register("farmer", "hide", {
        description = "Clear tcFarmer show's labels",
        serverOnly = false,
        run = function()
            return TheContractorFarmerSplit.runPreview("hide", { "hide" })
        end,
    })

    -- 121: the machines are the server's.
    TCConsole.register("farmer", "fleet", {
        args = "[farmer]",
        description = "Each farmer's machines, or one farmer's",
        run = function(_, args)
            return TheContractorFarmerFleet.getListText(args[1] ~= nil and table.concat(args, " ") or nil)
        end,
    })

    -- 229: ageing a fleet, for testing.
    local function findFarmer(args, first, last)
        local text = table.concat(args, " ", first, last)
        local farmers = g_currentMission.TheContractor.Farmers
        local id = tonumber(text)
        for _, person in pairs(farmers.people) do
            if not person.isOfficial and (person.id == id or string.lower(person.name) == string.lower(text)) then
                return person, text
            end
        end
        return nil, text
    end
    local function describeReplaced(entry)
        return string.format("  machine %d (%s): %s -> %s, %s, %.1f h, %d month(s) old", entry.machine.id,
            tostring(entry.machine.role), TheContractorFarmerFleet.getModelName(entry.oldXmlFilename),
            TheContractorFarmerFleet.getModelName(entry.machine.xmlFilename), entry.isNew and "new" or "used",
            entry.machine.hours or 0, entry.machine.ageMonths or 0)
    end
    TCConsole.register("debug", "fleetAge", {
        args = "<farmer> [months]",
        description = "Age a farmer's machines by months (1 by default), replacing any that wear out",
        hints = { farmer = "a farmer's id or full name (tcFarmer list)" },
        run = function(_, args)
            if #args == 0 then
                return false
            end
            local months = #args > 1 and tonumber(args[#args]) or nil
            local last = months ~= nil and #args - 1 or #args
            months = months or 1
            if months < 1 or months ~= math.floor(months) then
                return false
            end
            local farmer, name = findFarmer(args, 1, last)
            if farmer == nil then
                return string.format("No farmer called %s (tcFarmer list lists them).", name)
            end
            local replaced = TheContractorFarmerFleet.ageByMonths(farmer, months)
            local lines = { string.format("%s's machines aged %d month(s); %d replaced%s", farmer.name, months,
                #replaced, #replaced > 0 and ":" or ".") }
            for _, entry in ipairs(replaced) do
                table.insert(lines, describeReplaced(entry))
            end
            table.insert(lines, "tcFarmer fleet shows their hours and ages.")
            return table.concat(lines, "\n")
        end,
    })
    TCConsole.register("debug", "fleetReplace", {
        args = "<farmer> <machine>",
        description = "Make a farmer replace one of their machines now, as if it had worn out",
        hints = { farmer = "a farmer's id or full name (tcFarmer list)",
            machine = "a machine's id (tcFarmer fleet)" },
        run = function(_, args)
            local machineId = tonumber(args[#args])
            if #args < 2 or machineId == nil then
                return false
            end
            local farmer, name = findFarmer(args, 1, #args - 1)
            if farmer == nil then
                return string.format("No farmer called %s (tcFarmer list lists them).", name)
            end
            local entry, problem = TheContractorFarmerFleet.forceReplace(farmer, machineId)
            if entry == nil then
                return problem == "out" and string.format("%s's machine %d is out; try again once it's home.",
                    farmer.name, machineId) or
                    string.format("%s has no machine %d (tcFarmer fleet lists them).", farmer.name, machineId)
            end
            return string.format("%s replaced:\n%s", farmer.name, describeReplaced(entry))
        end,
    })

    TCConsole.register("farmer", "regenerate", {
        args = "[targetAcres]",
        description = "Throw the farmers away and make new ones from a fresh split (jobs and relationships lose them)",
        run = function(_, args)
            local tc = g_currentMission.TheContractor
            local targetAcres = args[1] ~= nil and tonumber(args[1]) or TheContractorFarmerSplit.getTargetAcres()
            if targetAcres == nil or targetAcres <= 0 then
                return false
            end
            local problem = TheContractorFarmers.getRegenerateProblem()
            if problem ~= nil then
                return g_i18n:getText("tc_farmerReroll_problem_" .. problem)
            end
            local links = tc.Farmers:regenerate(targetAcres)
            return string.format("%s\nWarning: every job lost its link to the old farmers, and every farm its " ..
                "relationships with them; %d job(s) were linked again from their fields.", tc.Farmers:getListText(),
                #links)
        end,
    })

    TCConsole.register("debug", "farmerStanding", {
        description = "Where each farmer stands in their yard now, and why anyone isn't",
        serverOnly = false,
        run = function()
            return TCYardFarmers.describe()
        end,
    })

    TCConsole.register("debug", "farmerYards", {
        description = "Mark every farmer's yard (red) and every free yard (blue) on this machine's map, or clear them",
        serverOnly = false,
        run = function()
            if TheContractorFarmers.yardHotspots ~= nil then
                TheContractorFarmers.hideYardMarkers()
                return "Farmers' yard markers cleared."
            end
            local held, free = g_currentMission.TheContractor.Farmers:showYardMarkers()
            return string.format("Marked %d farmer's yard(s) (red, with the farmer) and %d free yard(s) (blue). " ..
                "tcDebug farmerYards again to clear.", held, free)
        end,
    })
end
