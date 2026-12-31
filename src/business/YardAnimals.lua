-- Selling a farmer's animals (254), a random event (068): a farmer with
-- animals in their yard (239's herds) has some to sell and nobody to drive
-- them (the reason, as 126's). Their own livestock trailer (253) waits
-- loaded; the player brings a tractor, takes it to the map's animal dealer
-- (TCAnimalDealers), where the animals unload by themselves once it's
-- stopped, and brings the trailer back to where they found it, which is
-- what finishes the job.
--
-- When: about once a year for each farmer who could ask (getRate), in
-- TRIGGER_HOURS, one at a time per farm, one job in a yard at a time, and
-- never the same farmer again within WAIT_PERIODS months (askedPeriods).
--
-- The animals: one of the yard's herds the trailer takes and a dealer buys,
-- the breed seen in the barn, as many as the trailer holds, at SELL_AGE. The
-- herd on show doesn't shrink. With RealisticLivestock they're made and
-- loaded through its API, and without the API there's no offer (RL replaces
-- vanilla's addAnimals with one of its own).
--
-- Where: in the yard if there's room, else at the edge of one of the
-- farmer's fields (animals.fieldId, job:isFieldDrop()), and the offer says
-- why. 225's pickSpot, on a field nothing else is on.
--
-- The trailer comes out through 100's queue as 126's does. It's kept out of
-- vanilla's animal menus (TCAnimalDealers), so the animals can't be sold for
-- the player or taken: there's no theft to judge. A reset from the map
-- empties a livestock trailer, so it's loaded again (needsStock).
--
-- Finishing: sold, then the trailer unhitched within RETURN_RADIUS of its
-- spot. A deadline missed with the animals sold is no miss (finishLate): the
-- job completes for LATE_PAY_SHARE of the fee, costing LATE_REPUTATION and
-- LATE_RELATIONSHIP in place of any reward. Unsold, it's an ordinary miss.
-- Either way the farmer collects the trailer once nobody's near.
--
-- Pay: a haulage fee, LOAD_FEE plus RATE_PER_METER both ways. The animals'
-- money is the farmer's.
--
-- State: job.yardAnimals, with the job (saved and sent), and askedPeriods
-- (the server's, saved).

TheContractorYardAnimals = {}
TheContractorYardAnimals_mt = Class(TheContractorYardAnimals)

TheContractorYardAnimals.EVENT_TYPE = "yardAnimals"
TheContractorYardAnimals.JOB_TYPE = "yardAnimals"
TheContractorYardAnimals.MESSAGE_KIND = "yardAnimals"
TheContractorYardAnimals.LATE_KIND = "yardAnimalsLate"

TheContractorYardAnimals.REASONS = { "injured", "sick", "left" }

-- A farmer asks about once in this many months, and never again sooner.
TheContractorYardAnimals.PERIODS_PER_ASK = 12
TheContractorYardAnimals.WAIT_PERIODS = 12
TheContractorYardAnimals.TRIGGER_HOURS = { 7, 14 }

-- Months old when sold, by animal type (239's GROWN_AGE for the rest).
TheContractorYardAnimals.SELL_AGE = { COW = 18, PIG = 6, SHEEP = 8, CHICKEN = 6 }

-- Due this many days from today (a range).
TheContractorYardAnimals.DUE_DAYS = { 2, 3 }

-- Pay (base): per load, plus per metre there and back.
TheContractorYardAnimals.LOAD_FEE = 750
TheContractorYardAnimals.RATE_PER_METER = 0.35

-- The progress (0-1) with the animals sold and the trailer still to go back.
TheContractorYardAnimals.SOLD_SHARE = 0.75

-- Sold, but the trailer not back by the deadline.
TheContractorYardAnimals.LATE_PAY_SHARE = 0.5
TheContractorYardAnimals.LATE_REPUTATION = 5
TheContractorYardAnimals.LATE_RELATIONSHIP = 15

-- Metres from its spot the trailer has to be left within (its circle on the
-- map too), and the circle on the trailer and the dealer.
TheContractorYardAnimals.RETURN_RADIUS = 25
TheContractorYardAnimals.TRAILER_MARKER_RADIUS = 12
TheContractorYardAnimals.DEALER_MARKER_RADIUS = 20

-- Slower than this (km/h) is stopped.
TheContractorYardAnimals.STOPPED_SPEED = 1

TheContractorYardAnimals.CHECK_MS = 500
TheContractorYardAnimals.SPOT_RETRY_MS = 5000
-- Checks a trailer that took no animals is tried again for (RL may not be
-- ready as a save loads).
TheContractorYardAnimals.MAX_STOCK_TRIES = 120

function TheContractorYardAnimals.new()
    local self = {}
    setmetatable(self, TheContractorYardAnimals_mt)

    -- Server: farmerId -> the month (TCCalendar.getPeriodIndex) they last
    -- asked any farm.
    self.askedPeriods = {}

    -- Server: tcEvent trigger yardAnimals [reason] [field] [farmer], for one
    -- trigger.
    self.isForced = false
    self.forcedReason = nil
    self.forcedField = false
    self.forcedFarmerId = nil

    self.checkMs = 0

    return self
end

function TheContractorYardAnimals:clearForced()
    self.isForced = false
    self.forcedReason = nil
    self.forcedField = false
    self.forcedFarmerId = nil
end

-- Every machine, at load, before the save loads (068).
function TheContractorYardAnimals:register(randomEvents, inbox)
    randomEvents:registerEventType(TheContractorYardAnimals.EVENT_TYPE, {
        l10nKey = "tc_yardAnimals_eventName",
        jobTypes = { TheContractorYardAnimals.JOB_TYPE },
        cooldownPeriods = 0,
        triggerHours = TheContractorYardAnimals.TRIGGER_HOURS,
        ratePerPeriod = function()
            return self:getRate()
        end,
        canTrigger = function(farmId)
            return self:pickRequest(farmId)
        end,
        stages = {
            { key = "asked", run = function(incident)
                return self:onAsked(incident)
            end },
        },
        console = {
            details = "[injured|sick|left] [field] [farmer]",
            prepareTrigger = function(farmId, details)
                return self:prepareTrigger(details)
            end,
            clearTrigger = function()
                self:clearForced()
            end,
        },
    })

    inbox:registerMessageKind(TheContractorYardAnimals.MESSAGE_KIND, {
        endsWithJob = true,
        category = "job",
        chipTone = "info",
        getArgs = function(message)
            return TheContractorYardAnimals.getOfferArgs(message)
        end,
    })
    -- Outlives the job, so the farmer's named from the payload.
    inbox:registerMessageKind(TheContractorYardAnimals.LATE_KIND, {
        category = "job",
        chipTone = "bad",
        fromFarmer = true,
        getArgs = function(message)
            return TheContractorYardAnimals.getLateArgs(message)
        end,
    })
end

-- Reading (every machine) -------------------------------------------------------------

local function isTakenOn(job)
    return job.state == TheContractorJob.STATE.ACCEPTED or job.state == TheContractorJob.STATE.ALLOCATED or
        job.state == TheContractorJob.STATE.IN_PROGRESS
end

local function isOnField(animals)
    return (animals.fieldId or 0) ~= 0
end

local function getSubType(subTypeName)
    local animalSystem = g_currentMission.animalSystem
    return animalSystem ~= nil and subTypeName ~= nil and animalSystem:getSubTypeByName(subTypeName) or nil
end

-- The animals' own name, in this machine's language.
function TheContractorYardAnimals.getTitle(subTypeName)
    local subType = getSubType(subTypeName)
    return subType ~= nil and g_fillTypeManager:getFillTypeTitleByIndex(subType.fillTypeIndex) or subTypeName or "?"
end

-- "13 x Landrace".
function TheContractorYardAnimals.getAnimalsText(count, subTypeName)
    return string.format(g_i18n:getText("tc_yardAnimals_animals"), tostring(count or 0),
        TheContractorYardAnimals.getTitle(subTypeName))
end

-- The menu's delivery row: what goes to the dealer, or what's left to do.
function TheContractorYardAnimals.getDeliveryText(job)
    local animals = job.yardAnimals
    if animals.sold then
        return g_i18n:getText("tc_yardAnimals_soldValue")
    end
    return string.format(g_i18n:getText("tc_yardAnimals_deliveryValue"),
        TheContractorYardAnimals.getAnimalsText(animals.count, animals.subTypeName))
end

-- The trailer, if it's out (every machine that has it).
function TheContractorYardAnimals.getTrailer(animals)
    local vehicleId = animals ~= nil and animals.trailerVehicleId or nil
    local vehicle = vehicleId ~= nil and vehicleId ~= 0 and NetworkUtil.getObject(vehicleId) or nil
    if vehicle == nil or vehicle.isDeleted then
        return nil
    end
    return vehicle
end

-- For the contract vehicles: { id } or {}.
function TheContractorYardAnimals.getTrailerIds(animals)
    if animals ~= nil and (animals.trailerVehicleId or 0) ~= 0 then
        return { animals.trailerVehicleId }
    end
    return {}
end

-- Whether a vehicle is the trailer of one of these jobs, over or not (it
-- waits to be collected).
function TheContractorYardAnimals.isJobTrailer(vehicle)
    local vehicleId = vehicle ~= nil and NetworkUtil.getObjectId(vehicle) or nil
    local job = vehicleId ~= nil and TheContractorRepairContracts.getContractVehicleIds()[vehicleId] or nil
    return job ~= nil and job.yardAnimals ~= nil
end

-- The map's circles (TCJobHotspots) and Tag Place's (TCJobTag), while the
-- job's taken on: the trailer (its spot until it's out) and the dealer until
-- the animals are sold, then where the trailer goes back. Each { x, z,
-- radius } or nil: trailer, dealer, back.
function TheContractorYardAnimals.getSpots(job)
    local animals = job.yardAnimals
    if animals == nil or not isTakenOn(job) then
        return nil, nil, nil
    end
    local Y = TheContractorYardAnimals
    if animals.sold then
        return nil, nil, { x = animals.x, z = animals.z, radius = Y.RETURN_RADIUS }
    end
    local trailerSpot = { x = animals.x, z = animals.z, radius = Y.TRAILER_MARKER_RADIUS }
    local trailer = Y.getTrailer(animals)
    if trailer ~= nil and trailer.rootNode ~= nil then
        local x, _, z = getWorldTranslation(trailer.rootNode)
        trailerSpot.x, trailerSpot.z = x, z
    end
    return trailerSpot, { x = animals.dealerX, z = animals.dealerZ, radius = Y.DEALER_MARKER_RADIUS }, nil
end

-- The offer's args: the animals and where they're waiting (a sentence, and
-- why when it's a field), then the farmer's name (112). The message holds {
-- count, subTypeName, "yard" or "field" }, so each client words its own.
function TheContractorYardAnimals.getOfferArgs(message)
    local count, subTypeName, place = message.args[1], message.args[2], message.args[3]
    local customer = g_currentMission.TheContractor.Inbox:getMessageCustomer(message)
    return {
        string.format(g_i18n:getText(place == "field" and "tc_yardAnimals_whereField" or "tc_yardAnimals_whereYard"),
            TheContractorYardAnimals.getAnimalsText(count, subTypeName)),
        customer ~= nil and customer.name or g_i18n:getText("tc_inbox_customerUnknown"),
    }
end

function TheContractorYardAnimals.getLateArgs(message)
    local args = {}
    for i, arg in ipairs(message.args or {}) do
        args[i] = arg
    end
    local farmers = g_currentMission.TheContractor.Farmers
    local farmer = farmers ~= nil and message.payload ~= nil and farmers:getPerson(message.payload.farmerId) or nil
    table.insert(args, farmer ~= nil and farmer.name or g_i18n:getText("tc_inbox_customerUnknown"))
    return args
end

-- Who can ask (server) ---------------------------------------------------------------------

-- The herds in a farmer's yard a trailer model takes, in the yard's order: {
-- { subTypeIndex, subTypeName, typeIndex, typeName, slots } }.
function TheContractorYardAnimals.getHerds(farmer, xmlFilename)
    local yardFarmlandId = TheContractorFieldBreakdowns.getUsableYard(farmer)
    local entry = yardFarmlandId ~= nil and TheContractorYardHerds.getYardEntry(yardFarmlandId) or nil
    local slots = TheContractorFarmerFleet.getAnimalSlots(xmlFilename)
    local animalSystem = g_currentMission.animalSystem
    local herds = {}
    for _, barn in ipairs(entry ~= nil and entry.barns or {}) do
        local subType = animalSystem:getSubTypeByIndex(barn.herd.subTypeIndex)
        local animalType = subType ~= nil and animalSystem:getTypeByIndex(subType.typeIndex) or nil
        local typeName = animalType ~= nil and animalType.name ~= nil and string.upper(animalType.name) or nil
        if typeName ~= nil and (slots[typeName] or 0) > 0 then
            table.insert(herds, { subTypeIndex = barn.herd.subTypeIndex, subTypeName = subType.name,
                typeIndex = subType.typeIndex, typeName = typeName, slots = slots[typeName] })
        end
    end
    return herds
end

-- Whether a farmer has animals and a trailer for them at all, whatever
-- they're doing now.
function TheContractorYardAnimals.couldAsk(farmer)
    local F = TheContractorFarmerFleet
    if farmer.isOfficial then
        return false
    end
    for _, machine in ipairs(F.getMachinesByRole(farmer, F.ROLE.LIVESTOCK_TRAILER)) do
        if #TheContractorYardAnimals.getHerds(farmer, machine.xmlFilename) > 0 then
            return true
        end
    end
    return false
end

-- Expected asks a month of one farm (before the setting): every farmer who
-- could, once in PERIODS_PER_ASK months, shared among the companies.
function TheContractorYardAnimals:getRate()
    local tc = g_currentMission.TheContractor
    local farmers = 0
    for _, farmer in ipairs(tc.Farmers:getFarmers()) do
        if TheContractorYardAnimals.couldAsk(farmer) then
            farmers = farmers + 1
        end
    end
    local companies = 0
    for _ in pairs(tc.Company ~= nil and tc.Company.companyNames or {}) do
        companies = companies + 1
    end
    return farmers / TheContractorYardAnimals.PERIODS_PER_ASK / math.max(1, companies)
end

-- Whether a farmer asked too lately to ask again.
function TheContractorYardAnimals:isWaiting(farmerId)
    local last = self.askedPeriods[farmerId]
    return last ~= nil and TCCalendar.getPeriodIndex() < last + TheContractorYardAnimals.WAIT_PERIODS
end

-- Whether animals can be put in a trailer now (see the header).
function TheContractorYardAnimals.canStock()
    return not TCRealisticLivestock.isLoaded() or TCRealisticLivestock.hasAPI()
end

-- A farmer's free livestock trailer with something to sell: { machine, model
-- (its size), herds (those a dealer takes) }, or nil and why not.
function TheContractorYardAnimals.getFreeTrailer(farmer)
    local F = TheContractorFarmerFleet
    -- 253 gives a trailer only to a farmer whose animals one can take.
    local types = {}
    for typeName in pairs(F.getHerdTypes(farmer)) do
        table.insert(types, typeName)
    end
    table.sort(types)
    local problem = #types == 0 and "no animals in their yard" or
        string.format("no livestock trailer a tractor can pull takes their animals (%s)", table.concat(types, ", "))
    for _, machine in ipairs(F.getMachinesByRole(farmer, F.ROLE.LIVESTOCK_TRAILER)) do
        local model = F.getSizeModel(machine.xmlFilename)
        local herds = {}
        for _, herd in ipairs(TheContractorYardAnimals.getHerds(farmer, machine.xmlFilename)) do
            if TCAnimalDealers.findNearest(herd.typeIndex, 0, 0) ~= nil then
                table.insert(herds, herd)
            end
        end
        if model == nil then
            problem = "trailer not in the store"
        elseif F.isAnyOut(farmer, machine) then
            problem = "trailer out already"
        elseif #herds == 0 then
            problem = "no animals the trailer takes and a dealer buys"
        else
            return { machine = machine, model = model, herds = herds }
        end
    end
    return nil, problem
end

-- Where the trailer waits: { x, z, rotY, yardFarmlandId or fieldId }, or nil.
-- A field only if nothing else is on it.
function TheContractorYardAnimals.pickSpot(farmer, model, random, fieldOnly)
    local jobs = g_currentMission.TheContractor.Jobs
    return TheContractorGoodwill.pickSpot(farmer, model, random, {
        fieldOnly = fieldOnly,
        isFieldFree = function(field)
            return not jobs:isFieldProtected(field:getId())
        end,
    })
end

-- The farms with one of these on, and the farmers with any job in their yard.
function TheContractorYardAnimals.getOpenJobs()
    local farms = {}
    for farmId, farmJobs in pairs(g_currentMission.TheContractor.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if job.yardAnimals ~= nil and not job:isTerminal() then
                farms[farmId] = true
            end
        end
    end
    local _, farmers = TheContractorYardBales.getOpenJobs()
    return farms, farmers
end

function TheContractorYardAnimals:getCandidateFarmers(farmId)
    local tc = g_currentMission.TheContractor
    local _, openFarmers = TheContractorYardAnimals.getOpenJobs()
    local candidates = {}
    for _, farmer in ipairs(tc.Farmers:getFarmers()) do
        local weight = tc.Relationships:getOfferWeight(farmId, farmer.id)
        local problem = nil
        if farmer.isOfficial or (self.forcedFarmerId ~= nil and self.forcedFarmerId ~= farmer.id) then
            -- Not asked, so not logged.
            problem = nil
        elseif weight <= 0 then
            problem = "fallen out with the farm"
        elseif openFarmers[farmer.id] then
            problem = "a job on in their yard already"
        elseif not self.isForced and self:isWaiting(farmer.id) then
            problem = "asked less than a year ago"
        elseif TheContractorFieldBreakdowns.getUsableYard(farmer) == nil then
            problem = "no yard of their own"
        else
            local trailer, trailerProblem = TheContractorYardAnimals.getFreeTrailer(farmer)
            if trailer ~= nil then
                table.insert(candidates, { farmer = farmer, weight = weight, trailer = trailer })
            end
            problem = trailerProblem
        end
        if problem ~= nil then
            TCLog.info("TheContractor: yardAnimals: farmer #%d (%s) can't ask: %s", farmer.id, tostring(farmer.name),
                problem)
        end
    end
    return candidates
end

-- How old a herd's animals are when sold: SELL_AGE if there's a model by
-- then, else 239's grown age (a herd always has one).
function TheContractorYardAnimals.getSellAge(herd)
    local age = TheContractorYardAnimals.SELL_AGE[herd.typeName]
    if age ~= nil and g_currentMission.animalSystem:getVisualByAge(herd.subTypeIndex, age) ~= nil then
        return age
    end
    return TheContractorYardHerds.GROWN_AGE
end

-- canTrigger (068): { farmerId, subTypeName, count, age, reason, fieldOnly },
-- or nil. A farmer with no room anywhere gives way to another.
function TheContractorYardAnimals:pickRequest(farmId)
    local Y = TheContractorYardAnimals
    if Y.getOpenJobs()[farmId] then
        TCLog.info("TheContractor: yardAnimals: farm %d has animals to sell on already", farmId)
        return nil
    end
    if not Y.canStock() then
        TCLog.info("TheContractor: yardAnimals: RealisticLivestock is in, without the API for other mods we need")
        return nil
    end
    local candidates = self:getCandidateFarmers(farmId)
    while #candidates > 0 do
        local farmer = TheContractorYardBales.pickWeighted(candidates, math.random)
        for i, candidate in ipairs(candidates) do
            if candidate.farmer == farmer then
                table.remove(candidates, i)
                local trailer = candidate.trailer
                if Y.pickSpot(farmer, trailer.model, math.random, self.forcedField) ~= nil then
                    local herd = trailer.herds[math.random(1, #trailer.herds)]
                    return {
                        farmerId = farmer.id,
                        subTypeName = herd.subTypeName,
                        count = herd.slots,
                        age = Y.getSellAge(herd),
                        reason = self.forcedReason or Y.REASONS[math.random(1, #Y.REASONS)],
                        fieldOnly = self.forcedField,
                    }
                end
                TCLog.info("TheContractor: yardAnimals: farmer #%d has no room for the %s in the yard or on a field",
                    farmer.id, tostring(trailer.machine.xmlFilename))
                break
            end
        end
    end
    TCLog.info("TheContractor: yardAnimals: none of the farmers can ask")
    return nil
end

-- The console's details: [injured|sick|left] [field] [farmer id or full
-- name], in any order.
function TheContractorYardAnimals:prepareTrigger(details)
    self:clearForced()
    local rest = {}
    for _, detail in ipairs(details) do
        local lower = string.lower(detail)
        local isReason = false
        for _, reason in ipairs(TheContractorYardAnimals.REASONS) do
            if lower == reason then
                self.forcedReason = reason
                isReason = true
            end
        end
        if lower == "field" then
            self.forcedField = true
        elseif not isReason then
            table.insert(rest, detail)
        end
    end
    self.isForced = true
    if #rest == 0 then
        return nil
    end
    local wanted = string.lower(table.concat(rest, " "))
    for _, farmer in ipairs(g_currentMission.TheContractor.Farmers:getFarmers()) do
        if tostring(farmer.id) == wanted or string.lower(farmer.name) == wanted then
            self.forcedFarmerId = farmer.id
            return nil
        end
    end
    self:clearForced()
    return "Usage: tcEvent trigger yardAnimals [injured|sick|left] [field] [farmer id or name] (tcFarmer list)"
end

-- The offer (server) ---------------------------------------------------------------------

-- The fee (base): LOAD_FEE plus RATE_PER_METER there and back, at the job
-- pay rate.
function TheContractorYardAnimals.getBasePrice(distance, payMultiplier)
    local Y = TheContractorYardAnimals
    return math.floor((Y.LOAD_FEE + 2 * (distance or 0) * Y.RATE_PER_METER) * (payMultiplier or 1) + 0.5)
end

function TheContractorYardAnimals:onAsked(incident)
    local tc = g_currentMission.TheContractor
    local Y = TheContractorYardAnimals
    local data = incident.data
    local farmer = tc.Farmers:getPerson(data.farmerId)
    local trailer = farmer ~= nil and not farmer.isOfficial and Y.getFreeTrailer(farmer) or nil
    local herd = nil
    for _, candidate in ipairs(trailer ~= nil and trailer.herds or {}) do
        if candidate.subTypeName == data.subTypeName then
            herd = candidate
        end
    end
    local spot = herd ~= nil and Y.pickSpot(farmer, trailer.model, math.random, data.fieldOnly) or nil
    if spot == nil then
        TCLog.info("TheContractor: farm %d incident %d: farmer #%s has no trailer free, no %s or no room",
            incident.farmId, incident.id, tostring(data.farmerId), tostring(data.subTypeName))
        return TheContractorRandomEvents.DONE
    end
    local dealerX, dealerZ = TCAnimalDealers.findNearest(herd.typeIndex, spot.x, spot.z)
    local fieldId = spot.fieldId
    if fieldId == nil then
        local field = TheContractorYardBales.getNearestField(farmer, spot.x, spot.z)
        fieldId = field ~= nil and field:getId() or nil
    end
    if fieldId == nil then
        TCLog.info("TheContractor: farm %d incident %d: farmer #%d has no field", incident.farmId, incident.id,
            farmer.id)
        return TheContractorRandomEvents.DONE
    end

    local animals = {
        farmerId = farmer.id,
        yardFarmlandId = TheContractorFieldBreakdowns.getUsableYard(farmer),
        machineId = trailer.machine.id,
        subTypeName = herd.subTypeName,
        count = data.count,
        age = data.age,
        reason = data.reason,
        x = spot.x,
        z = spot.z,
        rotY = spot.rotY,
        fieldId = spot.fieldId,
        dealerX = dealerX,
        dealerZ = dealerZ,
    }
    local deadlineDay = g_currentMission.environment.currentMonotonicDay + math.random(Y.DUE_DAYS[1], Y.DUE_DAYS[2])
    local distance = math.sqrt((dealerX - spot.x) ^ 2 + (dealerZ - spot.z) ^ 2)
    local job = tc.Jobs:createJob(incident.farmId, Y.JOB_TYPE, fieldId, 1, TCCalendar.getPeriodFromDay(deadlineDay),
        TCCalendar.getDayInPeriodFromDay(deadlineDay), Y.getBasePrice(distance, tc.Settings:getJobPayMultiplier()),
        true, nil, deadlineDay, false, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil,
        nil, nil, animals)
    if job == nil then
        return TheContractorRandomEvents.DONE
    end
    self.askedPeriods[farmer.id] = TCCalendar.getPeriodIndex()

    tc.Inbox:postMessage(incident.farmId, Y.MESSAGE_KIND, "tc_yardAnimals_offerTitle",
        "tc_yardAnimals_offerBody_" .. tostring(data.reason),
        { animals.count, animals.subTypeName, isOnField(animals) and "field" or "yard" }, nil,
        { incidentId = incident.id, jobId = job.id })
    TCLog.info("TheContractor: farm %d job %d: farmer #%d (%s) asks for %d %s (%d months) sold, trailer at %.0f, %.0f %s, dealer at %.0f, %.0f, for %.0f",
        incident.farmId, job.id, farmer.id, tostring(data.reason), animals.count, animals.subTypeName, animals.age,
        spot.x, spot.z, isOnField(animals) and ("on field " .. animals.fieldId) or
        ("in yard " .. tostring(animals.yardFarmlandId)), dealerX, dealerZ, job:getPrice())
    return TheContractorRandomEvents.DONE
end

-- The farmer's trailer (server) -------------------------------------------------------------

-- Jobs:onJobAccepted: the trailer comes out.
function TheContractorYardAnimals:onJobAccepted(job)
    self:queueTrailer(job)
end

function TheContractorYardAnimals:queueTrailer(job)
    local tc = g_currentMission.TheContractor
    local animals = job.yardAnimals
    local farmer = tc.Farmers:getPerson(animals.farmerId)
    local machine = TheContractorFarmerFleet.getMachine(farmer, animals.machineId)
    local model = machine ~= nil and TheContractorFarmerFleet.getSizeModel(machine.xmlFilename) or nil
    if model == nil then
        TCLog.info("TheContractor: farm %d job %d: farmer #%s's livestock trailer is gone", job.farmId, job.id,
            tostring(animals.farmerId))
        return
    end
    animals.stocked = false
    local onField = isOnField(animals)
    tc.RepairContracts:queueLoanArrival(job.farmId, job.id, farmer, machine, model,
        { x = animals.x, z = animals.z, rotY = animals.rotY, fieldId = onField and animals.fieldId or nil,
            yardFarmlandId = not onField and animals.yardFarmlandId or nil }, nil, "YardAnimals")
end

-- RepairContracts: whether a loan arrival is still wanted.
function TheContractorYardAnimals:isLoanWanted(entry)
    local job = g_currentMission.TheContractor.Jobs:getJob(entry.farmId, entry.jobId)
    return job ~= nil and job.yardAnimals ~= nil and isTakenOn(job) and not job.yardAnimals.sold and
        (job.yardAnimals.trailerVehicleId or 0) == 0
end

-- 180, RepairContracts: its yard spot isn't clear: every SPOT_RETRY_MS,
-- another in the yard. (On a field RepairContracts finds one itself.)
function TheContractorYardAnimals:retryLoanSpot(entry, model)
    local now = g_time or 0
    if entry.spotRetryAt ~= nil and now < entry.spotRetryAt then
        return false
    end
    entry.spotRetryAt = now + TheContractorYardAnimals.SPOT_RETRY_MS
    local job = g_currentMission.TheContractor.Jobs:getJob(entry.farmId, entry.jobId)
    if job == nil or job.yardAnimals == nil or entry.yardFarmlandId == nil then
        return false
    end
    local x, z, rotY = TheContractorFieldBreakdowns.pickYardSpot(entry.yardFarmlandId, model, math.random)
    if x == nil then
        return false
    end
    entry.x, entry.z, entry.rotY = x, z, rotY
    job.yardAnimals.x, job.yardAnimals.z, job.yardAnimals.rotY = x, z, rotY
    return true
end

-- RepairContracts: the trailer's in place, where it's to go back to.
function TheContractorYardAnimals:onLoanArrived(entry, vehicle, attachment)
    TheContractorRepairContracts.deleteVehicle(attachment)
    if not self:isLoanWanted(entry) then
        TheContractorRepairContracts.deleteVehicle(vehicle)
        return
    end
    local job = g_currentMission.TheContractor.Jobs:getJob(entry.farmId, entry.jobId)
    local animals = job.yardAnimals
    animals.x, animals.z, animals.rotY = entry.x, entry.z, entry.rotY
    animals.trailerUniqueId = vehicle.getUniqueId ~= nil and vehicle:getUniqueId() or nil
    animals.trailerVehicleId = NetworkUtil.getObjectId(vehicle)
    animals.stockTries = 0
    self:stockTrailer(job, vehicle)
    self:sendState(job)
    TCLog.info("TheContractor: farm %d job %d: farmer #%d's %s is out with %d %s", job.farmId, job.id,
        animals.farmerId, vehicle:getFullName(), animals.count, tostring(animals.subTypeName))
end

-- Server: the job's animals into its empty trailer, as many as it holds,
-- through RL's API with RL loaded. Returns how many went in; none, and it's
-- tried again (update).
function TheContractorYardAnimals:stockTrailer(job, vehicle)
    local animals = job.yardAnimals
    local subType = getSubType(animals.subTypeName)
    local animalSystem = g_currentMission.animalSystem
    local subTypeIndex = subType ~= nil and animalSystem:getSubTypeIndexByName(animals.subTypeName) or nil
    local count = subTypeIndex ~= nil and vehicle:getSupportsAnimalSubType(subTypeIndex) and
        math.min(animals.count, vehicle:getNumOfFreeAnimalSlots(subTypeIndex)) or 0
    local problem = count <= 0 and "it won't take them" or nil
    if problem == nil and TCRealisticLivestock.isLoaded() then
        local api = TCRealisticLivestock.getAPI()
        local made = {}
        problem = api == nil and "RealisticLivestock isn't ready" or nil
        for _ = 1, api ~= nil and count or 0 do
            local animal, reason = api.createAnimal({ subType = animals.subTypeName, age = animals.age,
                pregnant = false })
            if animal == nil then
                problem = reason
                break
            end
            table.insert(made, animal)
        end
        if problem == nil then
            local ok, reason = api.addAnimalsTo(vehicle, made, vehicle:getOwnerFarmId())
            problem = not ok and (reason or "refused") or nil
        end
    elseif problem == nil then
        vehicle:addAnimals(subTypeIndex, count, animals.age)
    end
    if problem ~= nil then
        animals.stockTries = (animals.stockTries or 0) + 1
        if animals.stockTries == 1 or animals.stockTries == TheContractorYardAnimals.MAX_STOCK_TRIES then
            TCLog.warning("TheContractor: farm %d job %d: %s couldn't be loaded on the farmer's trailer: %s", job.farmId,
                job.id, tostring(animals.subTypeName), tostring(problem))
        end
        return 0
    end
    animals.stocked = true
    animals.stockTries = 0
    animals.count = count
    return count
end

-- Server: whatever's in the trailer goes. No money: it's the farmer's.
function TheContractorYardAnimals.emptyTrailer(vehicle)
    local clusterSystem = vehicle:getClusterSystem()
    local clusters = {}
    for _, cluster in ipairs(clusterSystem:getClusters()) do
        table.insert(clusters, cluster)
    end
    for _, cluster in ipairs(clusters) do
        clusterSystem:addPendingRemoveCluster(cluster)
    end
    clusterSystem:updateNow()
end

function TheContractorYardAnimals:sendState(job)
    TheContractorRepairContracts.clearCache()
    if g_server ~= nil then
        g_server:broadcastEvent(TCYardAnimalsEvent.new(job.farmId, job.id, job.yardAnimals))
    end
end

-- Clients (TCYardAnimalsEvent): the trailer's out, or its animals sold.
function TheContractorYardAnimals:applyState(farmId, jobId, state)
    local job = g_currentMission.TheContractor.Jobs:getJob(farmId, jobId)
    local animals = job ~= nil and job.yardAnimals or nil
    if animals == nil then
        return
    end
    local wasSold = animals.sold
    animals.trailerVehicleId = state.trailerVehicleId ~= 0 and state.trailerVehicleId or nil
    animals.count = state.count
    animals.x, animals.z, animals.rotY = state.x, state.z, state.rotY
    animals.sold = state.sold
    TheContractorRepairContracts.clearCache()
    if animals.sold and not wasSold then
        TheContractorYardAnimals.showSoldNotification(job)
    end
end

function TheContractorYardAnimals.showSoldNotification(job)
    if job.farmId ~= g_currentMission:getFarmId() then
        return
    end
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_OK,
        string.format(g_i18n:getText("tc_yardAnimals_soldNotification"), job:getLocationText()))
end

-- Selling and bringing it back (server) -------------------------------------------------------

function TheContractorYardAnimals.isStopped(vehicle)
    return vehicle.getLastSpeed == nil or vehicle:getLastSpeed() < TheContractorYardAnimals.STOPPED_SPEED
end

-- The trailer stopped at a dealer that takes its animals: they're sold.
function TheContractorYardAnimals:checkSale(job, vehicle)
    local animals = job.yardAnimals
    local subType = getSubType(animals.subTypeName)
    if animals.sold or subType == nil or not TheContractorYardAnimals.isStopped(vehicle) or
            not TCAnimalDealers.isAtDealer(vehicle, subType.typeIndex) then
        return false
    end
    TheContractorYardAnimals.emptyTrailer(vehicle)
    animals.sold = true
    self:sendState(job)
    -- The host's own: the broadcast doesn't loop back.
    TheContractorYardAnimals.showSoldNotification(job)
    TCLog.info("TheContractor: farm %d job %d: %d %s sold for farmer #%d", job.farmId, job.id, animals.count,
        animals.subTypeName, animals.farmerId)
    return true
end

-- Whether the sold animals' trailer is back: unhitched near its spot. One
-- that was gone when the save loaded has nothing left to bring.
function TheContractorYardAnimals.isReturned(job)
    local animals = job.yardAnimals
    if animals == nil or not animals.sold then
        return false
    end
    if animals.trailerGone then
        return true
    end
    local vehicle = TheContractorYardAnimals.getTrailer(animals)
    if vehicle == nil or vehicle.rootNode == nil or
            (vehicle.getAttacherVehicle ~= nil and vehicle:getAttacherVehicle() ~= nil) then
        return false
    end
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    return (x - animals.x) ^ 2 + (z - animals.z) ^ 2 <= TheContractorYardAnimals.RETURN_RADIUS ^ 2
end

-- TCJobProgress (server).
function TheContractorYardAnimals.getCompletion(job)
    if job.yardAnimals == nil or not job.yardAnimals.sold then
        return 0
    end
    return TheContractorYardAnimals.isReturned(job) and 1 or TheContractorYardAnimals.SOLD_SHARE
end

-- Jobs:missJob: a deadline with the animals sold isn't a miss. The trailer
-- back after all, it's done; not, and it's done late (animals.late), for
-- less. Returns whether it saw to the job.
function TheContractorYardAnimals:finishLate(job)
    local animals = job.yardAnimals
    if animals == nil or not animals.sold then
        return false
    end
    local tc = g_currentMission.TheContractor
    animals.late = not TheContractorYardAnimals.isReturned(job)
    tc.Jobs:completeJob(job, true)
    if animals.late then
        tc.Inbox:postMessage(job.farmId, TheContractorYardAnimals.LATE_KIND, "tc_yardAnimals_lateTitle",
            "tc_yardAnimals_lateBody", { "$money_" .. math.floor((job.paymentAmount or 0) + 0.5) }, nil,
            { farmerId = animals.farmerId })
    end
    return true
end

-- Whether a job ended with the trailer still out: no rewards, less pay.
function TheContractorYardAnimals.isLate(job)
    return job.yardAnimals ~= nil and job.yardAnimals.late == true
end

-- Jobs:completeJob: the share of the price that's paid.
function TheContractorYardAnimals.getPayShare(job)
    return TheContractorYardAnimals.isLate(job) and TheContractorYardAnimals.LATE_PAY_SHARE or 1
end

-- A finished job's trailer goes home once nobody's towing it or can see it.
function TheContractorYardAnimals:collectTrailer(job)
    local animals = job.yardAnimals
    if (animals.trailerVehicleId or 0) ~= 0 then
        g_currentMission.TheContractor.RepairContracts:queueLoanCollection(job.farmId, animals.farmerId,
            animals.trailerVehicleId, animals.trailerUniqueId, animals.machineId, true)
    end
    animals.trailerCollected = true
end

function TheContractorYardAnimals:checkJob(job)
    local animals = job.yardAnimals
    if job:isTerminal() then
        if not animals.trailerCollected then
            self:collectTrailer(job)
        end
        return
    end
    local vehicle = isTakenOn(job) and not animals.sold and TheContractorYardAnimals.getTrailer(animals) or nil
    if vehicle == nil then
        return
    end
    if not animals.stocked and (animals.stockTries or 0) < TheContractorYardAnimals.MAX_STOCK_TRIES then
        if self:stockTrailer(job, vehicle) > 0 then
            self:sendState(job)
        end
        return
    end
    self:checkSale(job, vehicle)
end

function TheContractorYardAnimals:update(dt)
    if not g_currentMission:getIsServer() then
        return
    end
    self.checkMs = self.checkMs + dt
    if self.checkMs < TheContractorYardAnimals.CHECK_MS then
        return
    end
    self.checkMs = 0
    for _, farmJobs in pairs(g_currentMission.TheContractor.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if job.yardAnimals ~= nil then
                self:checkJob(job)
            end
        end
    end
end

-- Every machine (TCVehicleReplace): the trailer reloaded as a new object. A
-- reset from the map empties it, so it's loaded again if it's come back
-- with nothing in (server).
function TheContractorYardAnimals:remapVehicle(oldId, newId)
    for _, farmJobs in pairs(g_currentMission.TheContractor.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            local animals = job.yardAnimals
            if animals ~= nil and animals.trailerVehicleId == oldId then
                animals.trailerVehicleId = newId
                local vehicle = TheContractorYardAnimals.getTrailer(animals)
                if g_currentMission:getIsServer() and not animals.sold and vehicle ~= nil and
                        #vehicle:getClusters() == 0 then
                    animals.stocked = false
                    animals.stockTries = 0
                end
                TheContractorRepairContracts.clearCache()
            end
        end
    end
end

-- 128: a retired farmer's successor.
function TheContractorYardAnimals:replacePerson(oldId, newId)
    self.askedPeriods[newId] = self.askedPeriods[oldId]
    self.askedPeriods[oldId] = nil
end

-- TheContractor:resolveSavedVehicles, after Jobs' and RepairContracts': the
-- trailer gets its object id back. A job taken on without it sends for it
-- again, loaded, unless they're sold already.
function TheContractorYardAnimals:resolveSavedVehicles()
    for _, farmJobs in pairs(g_currentMission.TheContractor.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            local animals = job.yardAnimals
            if animals ~= nil then
                animals.trailerVehicleId = animals.trailerUniqueId ~= nil and
                    TCVehicleIds.getObjectId(animals.trailerUniqueId) or nil
                if isTakenOn(job) and animals.trailerVehicleId == nil then
                    animals.trailerUniqueId = nil
                    if animals.sold then
                        animals.trailerGone = true
                    else
                        self:queueTrailer(job)
                    end
                end
            end
        end
    end
    TheContractorRepairContracts.clearCache()
end

-- Sync and saves -------------------------------------------------------------------------------

local FLOAT_FIELDS = { "x", "z", "rotY", "dealerX", "dealerZ" }
local INT_FIELDS = { "farmerId", "yardFarmlandId", "machineId", "fieldId", "count", "age" }
local STRING_FIELDS = { "subTypeName", "reason" }
local BOOL_FIELDS = { "sold", "late" }
-- The server's own: saved, never sent.
local SERVER_BOOL_FIELDS = { "stocked", "trailerCollected" }

function TheContractorYardAnimals.writeStream(streamId, animals)
    if streamWriteBool(streamId, animals ~= nil) then
        for _, name in ipairs(STRING_FIELDS) do
            streamWriteString(streamId, animals[name] or "")
        end
        for _, name in ipairs(FLOAT_FIELDS) do
            streamWriteFloat32(streamId, animals[name] or 0)
        end
        for _, name in ipairs(INT_FIELDS) do
            streamWriteInt32(streamId, animals[name] or 0)
        end
        for _, name in ipairs(BOOL_FIELDS) do
            streamWriteBool(streamId, animals[name] == true)
        end
        streamWriteInt32(streamId, animals.trailerVehicleId or 0)
    end
end

function TheContractorYardAnimals.readStream(streamId)
    if not streamReadBool(streamId) then
        return nil
    end
    local animals = {}
    for _, name in ipairs(STRING_FIELDS) do
        animals[name] = streamReadString(streamId)
    end
    for _, name in ipairs(FLOAT_FIELDS) do
        animals[name] = streamReadFloat32(streamId)
    end
    for _, name in ipairs(INT_FIELDS) do
        animals[name] = streamReadInt32(streamId)
    end
    for _, name in ipairs(BOOL_FIELDS) do
        animals[name] = streamReadBool(streamId)
    end
    local trailerVehicleId = streamReadInt32(streamId)
    animals.trailerVehicleId = trailerVehicleId ~= 0 and trailerVehicleId or nil
    return animals
end

function TheContractorYardAnimals.saveToXML(xmlFile, key, animals)
    for _, name in ipairs(STRING_FIELDS) do
        setXMLString(xmlFile, key .. "#" .. name, animals[name] or "")
    end
    for _, name in ipairs(FLOAT_FIELDS) do
        setXMLFloat(xmlFile, key .. "#" .. name, animals[name] or 0)
    end
    for _, name in ipairs(INT_FIELDS) do
        setXMLInt(xmlFile, key .. "#" .. name, animals[name] or 0)
    end
    for _, fields in ipairs({ BOOL_FIELDS, SERVER_BOOL_FIELDS }) do
        for _, name in ipairs(fields) do
            if animals[name] then
                setXMLBool(xmlFile, key .. "#" .. name, true)
            end
        end
    end
    local trailerUniqueId = animals.trailerUniqueId or TCVehicleIds.getUniqueId(animals.trailerVehicleId)
    if trailerUniqueId ~= nil then
        setXMLString(xmlFile, key .. "#trailerUniqueId", trailerUniqueId)
    end
end

function TheContractorYardAnimals.loadFromXML(xmlFile, key)
    if not hasXMLProperty(xmlFile, key) then
        return nil
    end
    local animals = {}
    for _, name in ipairs(STRING_FIELDS) do
        animals[name] = getXMLString(xmlFile, key .. "#" .. name) or ""
    end
    for _, name in ipairs(FLOAT_FIELDS) do
        animals[name] = getXMLFloat(xmlFile, key .. "#" .. name) or 0
    end
    for _, name in ipairs(INT_FIELDS) do
        animals[name] = getXMLInt(xmlFile, key .. "#" .. name) or 0
    end
    for _, fields in ipairs({ BOOL_FIELDS, SERVER_BOOL_FIELDS }) do
        for _, name in ipairs(fields) do
            animals[name] = getXMLBool(xmlFile, key .. "#" .. name) == true
        end
    end
    animals.trailerUniqueId = getXMLString(xmlFile, key .. "#trailerUniqueId")
    return animals
end

-- When each farmer last asked. One who could ask again needs no keeping.
function TheContractorYardAnimals:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local ids = {}
    for farmerId in pairs(self.askedPeriods) do
        if self:isWaiting(farmerId) then
            table.insert(ids, farmerId)
        end
    end
    table.sort(ids)
    for index, farmerId in ipairs(ids) do
        local key = string.format("%s.yardAnimals.asked(%d)", TheContractor.SaveKey, index - 1)
        setXMLInt(xmlFile, key .. "#farmerId", farmerId)
        setXMLInt(xmlFile, key .. "#period", self.askedPeriods[farmerId])
    end
end

function TheContractorYardAnimals:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    self.askedPeriods = {}
    local i = 0
    while true do
        local key = string.format("%s.yardAnimals.asked(%d)", TheContractor.SaveKey, i)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local farmerId = getXMLInt(xmlFile, key .. "#farmerId")
        if farmerId ~= nil then
            self.askedPeriods[farmerId] = getXMLInt(xmlFile, key .. "#period")
        end
        i = i + 1
    end
end

-- Nothing to send: its state travels with the jobs, and askedPeriods is the
-- server's.
function TheContractorYardAnimals:writeInitialClientState(streamId, connection)
end

function TheContractorYardAnimals:readInitialClientState(streamId, connection)
end
