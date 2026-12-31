-- ADS repair contracts (100): customers' machines turn up in the farm's
-- repair zones (PlaceableTCRepairZone) for a repair or a service, each with
-- a job offer. FS25_AdvancedDamageSystem does the vehicle side through
-- TCADSRepairContracts: it ages and breaks the machine, prices the work,
-- says what tools it takes and whether the farm has them, and reports when
-- it's done or tampered with. See dev/tickets/100.
--
-- Arrivals (server): each hour of ARRIVAL_HOURS a farm's zones may get
-- customers (ARRIVAL_CHANCE, a day's chance split over those hours, for each
-- standard space a zone's big enough for, less the machines it has), each
-- queued with its model, kind, severity and seed, and a space of its own size
-- in the zone (258, PlaceableTCRepairZone.findSpace) that nothing else gets
-- until it's been collected.
-- A queued arrival is spawned on the next look at the queue
-- (PLACE_CHECK_MS), seen or not. Then ADS prepares it and the offer goes
-- up. Nothing runs while the queue is empty. Of the arrivals, KIND_WEIGHTS'
-- share are a parts service: ADS's service kind with 116's targets (the
-- battery and/or the air filter, entry.stockParts), otherwise an ordinary
-- service job, inspected, quoted for and charged for its labour.
--
-- 102: inspect, then accept or quote (214). ADS keeps the machine in its
-- inspection stage (inspections only) until we authorize it. Once it's
-- been inspected (TCADSRepairContracts.isInspected) the player can take it
-- at the going rate, the cheapest fix's cost (ADS's parts plus its labour
-- hours at LABOUR_RATE, getBaseCost) plus the benchmark margin setting on
-- the labour alone and a flat delivery charge per part (248),
-- never under MIN_PRICE, or quote a share over or under that like any job
-- (TheContractorQuotes; every share that comes to MIN_PRICE is one "minimum
-- charge" option, which the customer always accepts and which never costs
-- reputation or counts as overcharging). Once it's agreed ADS authorizes
-- the work; a refused quote and they take the machine away.
-- Finishing one agreed over the top of Steep marks the farm as
-- overcharging for OVERCHARGE_MONTHS, which slows its workshop arrivals.
-- Missing tools never block anything: the dealer can always do the work,
-- at a price.
--
-- The job (Jobs, job.workshop): fieldId 0 (a breakdown's field is
-- workshop.fieldId), no crew, offered -> accepted (once inspected) ->
-- completed or missed. It completes when ADS says done (its listener, plus a
-- pass after load and every day, since ADS's listener never fires for a
-- status reached before the save). An accepted job that can't be worked
-- after a load (machine gone, no ADS, no contract) ends then with no
-- penalty (endUnworkableJobs). When it ends the customer takes the
-- machine back: it's deleted on the next look at the queue (a finished
-- job's an hour later; never while someone's driving it), and its contract
-- is released only then.
--
-- Tampering is judged at the deadline (Jobs:missJob): a machine
-- that's still worse than it arrived means no pay, TAMPER_REPUTATION_MULTIPLIER
-- times a miss's reputation loss, and over TAMPER_CLAIM_THRESHOLD of damage a
-- compensation claim a few days later, never insured (public liability
-- doesn't cover deliberate acts), cut by legal cover (053). A machine
-- stripped after its job's over (finished and paid, or an honest miss) is
-- judged the same way as the customer collects it (judgeCollected); the
-- pay stands, but a customer who'd paid remembers.
--
-- 186: a finished job's machine is also judged by what was fitted to it
-- (judgeParts): used or aftermarket components, or cheaper consumables than
-- it came in with, may be found out by its customer a few days later
-- (pendingDiscoveries): reputation, a farmer's opinion and a message.
--
-- Field breakdowns (101, TheContractorFieldBreakdowns) use the same queue
-- with a spot on a field instead of a space (entry.fieldId), ADS's breakdown
-- kind, and an offer due the same day. What they need is the kit that can
-- work in a field (getBreakdownProblem, a warning), not the workshop's tools.
--
-- 121: a breakdown on a farmer's field is one of that farmer's own machines
-- (TheContractorFarmerFleet) when they have one ADS can take: its model,
-- seed and age, the farmer as the customer (entry/workshop farmerId and
-- machineId, as a favour's). 123: now and then it's in their yard instead
-- (entry/workshop yardFarmlandId, no fieldId), so a breakdown is told by its
-- kind, never by having a field.
--
-- 121: a farmer's machine that has an attachment (a combine's header, a
-- telehandler's bale fork) brings it: the spot is found for both
-- (TheContractorFarmerFleet.getFootprint), and once ADS has prepared the
-- machine the attachment's loaded in front of it and hitched on
-- (TCJobSiteSetup.hitchImplement) before the offer goes up. One that won't
-- load or hitch is left out. It's the customer's too (workshop.attachmentId,
-- a contract vehicle, but not one a workshop works on), and the customer
-- takes it away with the machine, wherever it's been left.
--
-- Farmer favours (116, TheContractorFarmerFavours) use it too: a farmer's
-- own machine at a spot in their yard or on their field (entry.favour), with
-- one stock part worn (a service of only that, prepareVehicle's targets),
-- picked here once it's loaded (prepareFavour). The job (adsFavour,
-- isFavourJob) has the farmer as its customer, is accepted or declined with
-- no quote, and pays the part back (createFavourOffer). The part's fitted by
-- hand, so it needs no kit.
--
-- 124: a farmer's machine lent to a job (TheContractorYardBales' telehandler
-- and bale fork) comes out the same way (entry.loan): no ADS and no offer of
-- its own, handed to its job once it's hitched up, and collected as a
-- customer's machine is once the job's over. It's never saved: the job sends
-- for it again after a load. 126's trailer (TheContractorYardHaul) is a
-- loan too: entry.loanOwner names the subsystem it's handed to, and it's
-- collected only once it's unhitched and no player's near (whenUnseen).
-- 127's machine run dry (TheContractorEmergencyRefuel) is a loan to a spot
-- on a field (entry.fieldId): a spot that's taken gives way to another on
-- the same field, and it's collected whenUnseen with its attachment (whose
-- hitch to it doesn't count as being towed).
--
-- State (server, saved in TheContractor.xml): the arrivals queue, the
-- machines waiting to be collected, pending tamper claims and which farms
-- are known for overcharging. Clients only ever see the jobs (and the
-- overcharging notice).

TheContractorRepairContracts = {}
TheContractorRepairContracts_mt = Class(TheContractorRepairContracts)

-- ADS kind -> our job type (JobGeneration.JOB_TYPES).
TheContractorRepairContracts.JOB_TYPES = {
    repair = "adsRepair",
    maintenance = "adsMaintenance",
    breakdown = "adsBreakdown",
}

-- The chance a zone gets a customer over a day for each empty standard
-- space it's big enough for (PlaceableTCRepairZone.getStandardSpaces),
-- rolled hourly in ARRIVAL_HOURS (from startHour to the start of endHour,
-- game time), and what they want.
TheContractorRepairContracts.ARRIVAL_CHANCE = 0.25
TheContractorRepairContracts.ARRIVAL_HOURS = { 8, 15 }
-- "parts" is a service of only ADS's stock parts (the battery and/or the
-- air filter, as 116's favours are), but an ordinary service job otherwise:
-- inspected to find which, quoted for, labour charged. Without ADS's
-- targets or stock parts its share goes to the other two.
TheContractorRepairContracts.PARTS_KIND = "parts"
TheContractorRepairContracts.KIND_WEIGHTS = { repair = 50, maintenance = 30, parts = 20 }
-- How likely each severity (1-3) is, whatever the farm's reputation.
TheContractorRepairContracts.SEVERITY_WEIGHTS = { 20, 30, 50 }

-- Days after today the work is due by (the end of): MIN_DUE_DAYS at 1-2
-- days per period, rising to MAX_DUE_DAYS at FULL_DUE_DAYS_PER_PERIOD or
-- more. The offer stays open until the day before.
TheContractorRepairContracts.MIN_DUE_DAYS = 2
TheContractorRepairContracts.MAX_DUE_DAYS = 4
TheContractorRepairContracts.FULL_DUE_DAYS_PER_PERIOD = 5

-- 102: the price. The cost is the cheapest fix's, the one ADS's quote
-- prices (a repair wherever one's allowed): its parts and materials, plus
-- its labour hours at LABOUR_RATE (1x UK, scaleCost), since a repair in ADS
-- is labour only. The going rate (214) is that plus the adsWorkshopMargin
-- setting, or adsFieldMargin for a field breakdown (the benchmark), on the
-- labour only (248: parts are passed on at cost), plus PART_DELIVERY for
-- each part. A quote is a share over or under the going rate without its
-- parts (TheContractorQuotes). The quote itself (the dealer's whole bill) is never shown.
TheContractorRepairContracts.LABOUR_RATE = 60
-- 248: the delivery charged for each part. A flat amount whatever the
-- settings: neither the job pay rate nor FS25_EconomyScale scales it.
TheContractorRepairContracts.PART_DELIVERY = 100
-- The least a job pays (base, before FS25_EconomyScale's factor): an
-- inspection alone takes a couple of hours, however few the parts.
TheContractorRepairContracts.MIN_PRICE = 750
-- Overcharging: a job finished at a price over the top of Steep
-- (TheContractorQuotes.isOvercharge) marks the farm for OVERCHARGE_MONTHS
-- (restarted by each one), and while it lasts the farm's workshop arrivals
-- (repair zones and 101's breakdowns) come OVERCHARGE_ARRIVAL_FACTOR as
-- often.
TheContractorRepairContracts.OVERCHARGE_MONTHS = 3
TheContractorRepairContracts.OVERCHARGE_ARRIVAL_FACTOR = 0.5

-- Base reputation for a finished job, by kind and severity (1-3), before
-- quality and speed: a service is routine, a repair more, and a field
-- breakdown (101) most, a customer stuck mid-job. A missed job's penalty
-- is worked out from this too (never with the speed factor).
TheContractorRepairContracts.REPUTATION_BY_KIND = {
    maintenance = { 1, 2, 3 },
    repair = { 3, 5, 7 },
    breakdown = { 5, 8, 12 },
}
-- Speed: a repair or breakdown finished within SPEED_FAST_SHARE of the time
-- it had (from acceptance to the end of its due day) earns its kind's
-- SPEED_MAX_FACTOR times the reputation, one using SPEED_SLOW_SHARE or more
-- earns the plain amount, and in between is on a straight line. A share of
-- the time, not hours, so it follows the due days (and so days per period).
-- A service has no entry: nobody's waiting on it.
TheContractorRepairContracts.SPEED_MAX_FACTOR = { repair = 1.5, breakdown = 1.5 }
TheContractorRepairContracts.SPEED_FAST_SHARE = 0.25
TheContractorRepairContracts.SPEED_SLOW_SHARE = 0.75

-- Placing and collecting: how often the queue is looked at.
TheContractorRepairContracts.PLACE_CHECK_MS = 2000
-- An arrival whose space has no room for this many days is dropped.
TheContractorRepairContracts.ARRIVAL_GIVE_UP_DAYS = 3
-- A model ADS turns down is swapped for another this many times.
TheContractorRepairContracts.PREPARE_RETRIES = 3
-- Gap (metres) left round a machine: in its space, as far as the zone has
-- room for one, and where a spot's picked for it in a yard. Never part of
-- whether it fits, as in TCParking.
TheContractorRepairContracts.CLEARANCE = 0.5
-- How many models are tried for one there's room for.
TheContractorRepairContracts.SPACE_PICKS = 5
-- 126: a whenUnseen collection waits until no player is this close (metres).
TheContractorRepairContracts.UNSEEN_DISTANCE = 150
-- A finished job's machine is collected this many game hours after it's
-- done, not at once.
TheContractorRepairContracts.COLLECT_DELAY_HOURS = 1
-- 124, 126: who a loan arrival is handed to (a TheContractor field), when
-- it doesn't say.
TheContractorRepairContracts.DEFAULT_LOAN_OWNER = "YardBales"

-- Tampering.
TheContractorRepairContracts.TAMPER_REPUTATION_MULTIPLIER = 2.0
-- 1x UK, scaleCost.
TheContractorRepairContracts.TAMPER_CLAIM_THRESHOLD = 500
TheContractorRepairContracts.TAMPER_LEGAL_COVER_FACTOR = 0.5
TheContractorRepairContracts.TAMPER_CLAIM_DELAY = { 2, 5 }
-- What a missing battery or filter, or one whose value ADS can't give,
-- counts for (1x UK, scaleCost).
TheContractorRepairContracts.TAMPER_PART_VALUE = 300
TheContractorRepairContracts.CLAIM_CAUSE = "tampering"

TheContractorRepairContracts.MESSAGE_KIND = "repairContract"
TheContractorRepairContracts.NOTICE_MONTHS = 1

-- 186: substandard parts. A finished job's machine is judged by what ADS
-- says was fitted to it (getFittedParts), each substandard part rolled for
-- whether its customer finds out, SUBSTANDARD_DELAY days later. A grade's
-- share is of a miss's reputation penalty (Jobs.getFullMissPenalty) and of
-- 113's MISSED_LOSS, summed over the parts found, capped at
-- SUBSTANDARD_MAX_SHARE. Aftermarket is the middle grade: found out less,
-- and costs less (the user's call). No money and no change to the quality
-- score: the job was done, and only found out later.
TheContractorRepairContracts.SUBSTANDARD_GRADE = { USED = "used", AFTERMARKET = "aftermarket" }
TheContractorRepairContracts.SUBSTANDARD = {
    used = { chance = 0.75, share = 0.5 },
    aftermarket = { chance = 0.45, share = 0.25 },
}
TheContractorRepairContracts.SUBSTANDARD_MAX_SHARE = 1
TheContractorRepairContracts.SUBSTANDARD_DELAY = { 3, 10 }
TheContractorRepairContracts.SUBSTANDARD_KIND = "substandardParts"
-- ADS's part tier keys, as getFittedParts gives them.
TheContractorRepairContracts.ADS_PART_TYPE_AFTERMARKET = "AFTERMARKET"

-- Store categories a tractor zone takes models from.
TheContractorRepairContracts.TRACTOR_CATEGORIES = { TRACTORSS = true, TRACTORSM = true, TRACTORSL = true }

function TheContractorRepairContracts.new()
    local self = {}
    setmetatable(self, TheContractorRepairContracts_mt)

    -- Server, saved: { farmId, zoneUniqueId, space, xmlFilename, kind,
    -- severity, seed, queuedDay, attempts, blockedDays, isLoading }.
    self.arrivals = {}
    -- Server, saved: machines waiting to be collected: { farmId, vehicleId,
    -- uniqueId, zoneUniqueId, space }. A space is the machine's in its zone
    -- (PlaceableTCRepairZone); bayIndex is one from before 258, until
    -- portBays.
    self.removals = {}
    -- Server, saved: { farmId, jobId, vehicleName, amount, notifyDay }.
    self.pendingClaims = {}
    -- 186, server, saved: substandard parts a customer will find out about:
    -- { farmId, jobId, vehicleName, partKeys (ADS name keys, comma
    -- separated), penalty, share, notifyDay }.
    self.pendingDiscoveries = {}
    -- 102, server, saved: farmId -> { untilDay, noticeId } while the farm's
    -- known for overcharging.
    self.overcharged = {}

    -- zoneType -> { model, ... }, built on first use per session.
    self.modelCache = {}
    self.checkMs = 0
    self.isListening = false

    return self
end

-- Every machine, at load.
function TheContractorRepairContracts:register(inbox)
    inbox:registerMessageKind(TheContractorRepairContracts.MESSAGE_KIND, {
        category = "workshop",
        chipTone = "warn",
    })
    -- 186: the parts are named in ADS's words, on each client.
    inbox:registerMessageKind(TheContractorRepairContracts.SUBSTANDARD_KIND, {
        category = "workshop",
        chipTone = "warn",
        getArgs = TheContractorRepairContracts.getSubstandardArgs,
    })
end

-- Reading (every machine) --------------------------------------------------------------

function TheContractorRepairContracts.isWorkshopJob(job)
    return job ~= nil and job.workshop ~= nil
end

-- 116: a farmer's own machine, to fit a part to as a favour (JOB_TYPES'
-- favour flag).
function TheContractorRepairContracts.isFavourJob(job)
    local jobDef = job ~= nil and job.workshop ~= nil and TheContractorJobGeneration.JOB_TYPES[job.jobType] or nil
    return jobDef ~= nil and jobDef.favour == true
end

-- 101: a customer's machine broken down on a field.
function TheContractorRepairContracts.isBreakdownJob(job)
    return job ~= nil and job.workshop ~= nil and job.workshop.kind == TCADSRepairContracts.KIND.BREAKDOWN
end

-- 116: what the Inbox and the Workshop tab call a job's work: "favour", or
-- ADS's kind ("repair", "maintenance", "breakdown"), for the l10n keys
-- tc_repair_work_<key> and tc_repair_kindChip_<key>.
function TheContractorRepairContracts.getWorkKey(job)
    if TheContractorRepairContracts.isFavourJob(job) then
        return "favour"
    end
    return job.workshop ~= nil and job.workshop.kind or "repair"
end

-- 101: the farm's places that can fix a breakdown on the spot: the tool box
-- or the farm's own mobile workshop for a "player" one, only the van for a
-- "mobile" one (ADS's field service level).
function TheContractorRepairContracts.getBreakdownPlaces(fieldService)
    local place = TCADSRepairContracts.PLACE
    if fieldService == TCADSRepairContracts.FIELD_SERVICE.MOBILE then
        return { place.OWN_MOBILE }
    end
    return { place.PLAYER, place.OWN_MOBILE }
end

function TheContractorRepairContracts.hasBreakdownKit(farmId, fieldService)
    local places = TCADSRepairContracts.getFarmPlaces(farmId)
    for _, placeId in ipairs(TheContractorRepairContracts.getBreakdownPlaces(fieldService)) do
        if places[placeId] then
            return true
        end
    end
    return false
end

-- 102: the farm's plan for a job's machine (TCADSRepairContracts.getFarmPlan),
-- or nil. A breakdown's judged at its field places only: the machine's fixed
-- where it stands, so the own workshop's kit doesn't count.
function TheContractorRepairContracts.getFarmPlan(job, vehicle)
    vehicle = vehicle or TheContractorRepairContracts.getVehicle(job)
    if vehicle == nil then
        return nil
    end
    local placeIds = nil
    if TheContractorRepairContracts.isBreakdownJob(job) then
        placeIds = TheContractorRepairContracts.getBreakdownPlaces(job.workshop.serviceLevel)
    end
    return TCADSRepairContracts.getFarmPlan(vehicle, job.farmId, placeIds)
end

-- The l10n suffix for what a breakdown needs: "toolBox" (a tool box or a
-- van) or "mobile" (a van).
function TheContractorRepairContracts.getBreakdownKitKey(fieldService)
    return fieldService == TCADSRepairContracts.FIELD_SERVICE.MOBILE and "mobile" or "toolBox"
end

-- "Without an ADS tool box or a mobile workshop of your own, ...", or nil.
-- 102: a warning, not a block: a hired mobile workshop can always go out.
function TheContractorRepairContracts.getBreakdownProblem(job)
    local fieldService = job.workshop.serviceLevel
    if TheContractorRepairContracts.hasBreakdownKit(job.farmId, fieldService) then
        return nil
    end
    return string.format(g_i18n:getText("tc_breakdown_noKitWarning"),
        g_i18n:getText("tc_breakdown_kit_" .. TheContractorRepairContracts.getBreakdownKitKey(fieldService)))
end

-- vehicleId -> job for every workshop job's machine. A finished job keeps
-- its machine's id until the customer's taken it away; by then the object's
-- gone, so the id matches nothing.
-- Asked once per vehicle by lists of the farm's machines (allocation, the
-- Supplies tab), so the scan is kept for CACHE_MS.
TheContractorRepairContracts.CACHE_MS = 500
local contractVehicleCache = nil
local contractVehicleCacheTime = nil

function TheContractorRepairContracts.getContractVehicleIds()
    if contractVehicleCache ~= nil and g_time ~= nil and contractVehicleCacheTime ~= nil and
            g_time - contractVehicleCacheTime < TheContractorRepairContracts.CACHE_MS and
            g_time >= contractVehicleCacheTime then
        return contractVehicleCache
    end
    local result = {}
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    if tc == nil or tc.Jobs == nil then
        return result
    end
    for _, farmJobs in pairs(tc.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            local workshop = job.workshop
            if workshop ~= nil and workshop.vehicleId ~= nil and workshop.vehicleId ~= 0 then
                result[workshop.vehicleId] = job
            end
            -- 121: the machine's attachment is the customer's too.
            if workshop ~= nil and workshop.attachmentId ~= nil and workshop.attachmentId ~= 0 then
                result[workshop.attachmentId] = job
            end
            -- 124: a farmer's telehandler and fork lent to a yard bale job.
            if job.yardDelivery ~= nil and TheContractorYardBales ~= nil then
                for _, vehicleId in ipairs(TheContractorYardBales.getKitIds(job.yardDelivery)) do
                    result[vehicleId] = job
                end
            end
            -- 126: and their trailer with a load to sell.
            if job.yardHaul ~= nil and TheContractorYardHaul ~= nil then
                for _, vehicleId in ipairs(TheContractorYardHaul.getTrailerIds(job.yardHaul)) do
                    result[vehicleId] = job
                end
            end
            -- 237: and their pallets to sell.
            if job.yardPallets ~= nil and TheContractorYardPallets ~= nil then
                for _, vehicleId in ipairs(TheContractorYardPallets.getPalletIds(job.yardPallets)) do
                    result[vehicleId] = job
                end
            end
            -- 254: and their livestock trailer with animals to sell.
            if job.yardAnimals ~= nil and TheContractorYardAnimals ~= nil then
                for _, vehicleId in ipairs(TheContractorYardAnimals.getTrailerIds(job.yardAnimals)) do
                    result[vehicleId] = job
                end
            end
            -- 271: and their new machine to fetch from the shop.
            if job.transport ~= nil and TheContractorTransport ~= nil then
                for _, vehicleId in ipairs(TheContractorTransport.getVehicleIds(job.transport)) do
                    result[vehicleId] = job
                end
            end
            -- 127: and their machine run dry, with its attachment.
            if job.refuel ~= nil and TheContractorEmergencyRefuel ~= nil then
                for _, vehicleId in ipairs(TheContractorEmergencyRefuel.getMachineIds(job.refuel)) do
                    result[vehicleId] = job
                end
            end
        end
    end
    contractVehicleCache = result
    contractVehicleCacheTime = g_time
    return result
end

-- Every load, and whenever a workshop job's machine changes.
function TheContractorRepairContracts.clearCache()
    contractVehicleCache = nil
    contractVehicleCacheTime = nil
end

-- A customer's machine (100): ours to work on, not to use.
function TheContractorRepairContracts.isContractVehicle(vehicle)
    if vehicle == nil then
        return false
    end
    local vehicleId = NetworkUtil.getObjectId(vehicle)
    return vehicleId ~= nil and TheContractorRepairContracts.getContractVehicleIds()[vehicleId] ~= nil
end

-- A customer's machine no AI helper, AutoDrive, Courseplay or Follow Me may
-- drive: one in for repair (100, with 121's attachment) or run dry (127).
-- A farmer's kit lent to a job (124's telehandler, 126's trailer) is a
-- contract vehicle too, but there to be used, so a worker may drive it.
function TheContractorRepairContracts.isUndrivableVehicle(vehicle)
    if vehicle == nil then
        return false
    end
    local vehicleId = NetworkUtil.getObjectId(vehicle)
    local job = vehicleId ~= nil and TheContractorRepairContracts.getContractVehicleIds()[vehicleId] or nil
    if job == nil then
        return false
    end
    local workshop = job.workshop
    if workshop ~= nil and (workshop.vehicleId == vehicleId or workshop.attachmentId == vehicleId) then
        return true
    end
    if job.refuel ~= nil and TheContractorEmergencyRefuel ~= nil then
        for _, machineId in ipairs(TheContractorEmergencyRefuel.getMachineIds(job.refuel)) do
            if machineId == vehicleId then
                return true
            end
        end
    end
    return false
end

-- Whether a machine is a customer's the farm can work on now: its job still
-- open, and the machine with that farm. Workshops (vanilla's and service
-- vehicle mods') only list vehicles that show in the vehicles overview, and
-- that's OWNED or LEASED, never MISSION, so each is told about these.
function TheContractorRepairContracts.isWorkableVehicle(vehicle, farmId)
    if vehicle == nil or farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID then
        return false
    end
    local vehicleId = NetworkUtil.getObjectId(vehicle)
    local job = TheContractorRepairContracts.getContractVehicleIds()[vehicleId]
    -- 121: never its attachment, which ADS has nothing to do with. 124: nor
    -- a farmer's kit lent to a job.
    return job ~= nil and job.workshop ~= nil and not job:isTerminal() and job.workshop.vehicleId == vehicleId and
        vehicle:getOwnerFarmId() == farmId
end

-- Adds the workable customer's machines among a workshop trigger's shapes
-- (shapeId -> true) to its list, sorted by root node as vanilla does.
-- Returns whether any were added.
function TheContractorRepairContracts.addWorkableVehiclesInRange(vehicles, shapesInRange, farmId)
    if shapesInRange == nil or farmId == FarmManager.SPECTATOR_FARM_ID or
            next(TheContractorRepairContracts.getContractVehicleIds()) == nil then
        return false
    end
    local added = false
    for shapeId, inRange in pairs(shapesInRange) do
        local object = inRange and entityExists(shapeId) and g_currentMission.nodeToObject[shapeId] or nil
        if object ~= nil and object.rootVehicle ~= nil then
            for _, vehicle in ipairs(object.rootVehicle:getChildVehicles()) do
                if TheContractorRepairContracts.isWorkableVehicle(vehicle, farmId) and
                        not table.hasElement(vehicles, vehicle) then
                    table.insert(vehicles, vehicle)
                    added = true
                end
            end
        end
    end
    if added then
        table.sort(vehicles, function(a, b)
            return a.rootNode < b.rootNode
        end)
    end
    return added
end

-- Vanilla's workshop (VehicleSellingPoint:determineCurrentVehicles, which
-- ADS's workshop window reads too): a customer's machine standing in it is
-- added back. Service vehicle mods' workshops are TCServiceVehicleMods'.
function TheContractorRepairContracts.determineCurrentVehicles(sellingPoint, superFunc)
    local vehicles = superFunc(sellingPoint)
    TheContractorRepairContracts.addWorkableVehiclesInRange(vehicles, sellingPoint.vehicleShapesInRange,
        g_currentMission:getFarmId())
    return vehicles
end

if VehicleSellingPoint ~= nil and not VehicleSellingPoint.tcRepairContractsHookInstalled and
        VehicleSellingPoint.determineCurrentVehicles ~= nil then
    VehicleSellingPoint.determineCurrentVehicles = Utils.overwrittenFunction(
        VehicleSellingPoint.determineCurrentVehicles, TheContractorRepairContracts.determineCurrentVehicles)
    VehicleSellingPoint.tcRepairContractsHookInstalled = true
end

function TheContractorRepairContracts.getVehicle(job)
    local vehicleId = job.workshop ~= nil and job.workshop.vehicleId or nil
    local vehicle = vehicleId ~= nil and vehicleId ~= 0 and NetworkUtil.getObject(vehicleId) or nil
    if vehicle == nil or vehicle.isDeleted then
        return nil
    end
    return vehicle
end

-- Why the job can't be taken on at all, as text, or nil: the machine's
-- gone, or ADS is. 102: missing tools are only a warning
-- (getToolsWarning), since the dealer can always do the work. Read live on
-- every machine.
function TheContractorRepairContracts.getAcceptProblem(job)
    if not TheContractorRepairContracts.isWorkshopJob(job) then
        return nil
    end
    local vehicle = TheContractorRepairContracts.getVehicle(job)
    if vehicle == nil then
        return g_i18n:getText("tc_repair_problemGone")
    end
    if TCADSRepairContracts.getStatus(vehicle) == nil then
        return g_i18n:getText("tc_repair_problemNoADS")
    end
    return nil
end

-- 102: what the farm hasn't the kit for, as text, or nil: a breakdown's
-- field kit (101); for a workshop job, once it's been inspected (before
-- then it would give the hidden faults away), the upgrades without which
-- some of it can't be done at all, or else those without which some of it
-- can only be replaced, not repaired. Upgrades by name (ADS's own workshop
-- equipment). Read live on every machine.
function TheContractorRepairContracts.getToolsWarning(job)
    -- 116: a favour's part is fitted by hand.
    if TheContractorRepairContracts.isFavourJob(job) then
        return nil
    end
    if TheContractorRepairContracts.isBreakdownJob(job) then
        return TheContractorRepairContracts.getBreakdownProblem(job)
    end
    local vehicle = TheContractorRepairContracts.getVehicle(job)
    local plan = TheContractorRepairContracts.getFarmPlan(job, vehicle)
    if plan == nil or plan.plan == nil then
        return nil
    end
    if not plan.plan.canDo then
        return string.format(g_i18n:getText("tc_repair_subcontractWarning"),
            TCADSRepairContracts.getUpgradeNames(plan.missing))
    end
    if #(plan.repairNeeds or {}) > 0 then
        return string.format(g_i18n:getText("tc_repair_replaceOnlyWarning"),
            TCADSRepairContracts.getUpgradeNames(plan.repairNeeds))
    end
    return nil
end

-- 102: getToolsWarning's facts for the quote dialog's Missing kit row, or
-- nil when nothing's missing: { names (one per upgrade, a chip each),
-- noteKey (what going without means) }.
function TheContractorRepairContracts.getMissingKit(job)
    if TheContractorRepairContracts.isBreakdownJob(job) then
        local fieldService = job.workshop.serviceLevel
        if TheContractorRepairContracts.hasBreakdownKit(job.farmId, fieldService) then
            return nil
        end
        local key = TheContractorRepairContracts.getBreakdownKitKey(fieldService)
        local names = { g_i18n:getText("tc_breakdown_kit_mobile") }
        if key == "toolBox" then
            table.insert(names, 1, g_i18n:getText("tc_breakdown_kitName_toolBox"))
        end
        return { names = names, noteKey = "tc_repairQuote_kitNote_breakdown_" .. key }
    end
    local vehicle = TheContractorRepairContracts.getVehicle(job)
    local plan = TheContractorRepairContracts.getFarmPlan(job, vehicle)
    if plan == nil or plan.plan == nil then
        return nil
    end
    if not plan.plan.canDo then
        return { names = TCADSRepairContracts.getUpgradeNameList(plan.missing),
            noteKey = "tc_repairQuote_kitNote_subcontract" }
    end
    if #(plan.repairNeeds or {}) > 0 then
        return { names = TCADSRepairContracts.getUpgradeNameList(plan.repairNeeds),
            noteKey = "tc_repairQuote_kitNote_replaceOnly" }
    end
    return nil
end

-- 102: whether the job's ready to be priced: an offer whose machine's been
-- inspected. Any machine.
function TheContractorRepairContracts.isReadyToQuote(job)
    if not TheContractorRepairContracts.isWorkshopJob(job) or job.state ~= TheContractorJob.STATE.OFFERED then
        return false
    end
    local vehicle = TheContractorRepairContracts.getVehicle(job)
    return vehicle ~= nil and TCADSRepairContracts.isInspected(vehicle)
end

-- Zones ---------------------------------------------------------------------------------

function TheContractorRepairContracts.getZones(farmId)
    local zones = {}
    local placeableSystem = g_currentMission.placeableSystem
    if placeableSystem == nil then
        return zones
    end
    for _, placeable in ipairs(placeableSystem.placeables) do
        if PlaceableTCRepairZone.isZone(placeable) and not placeable.isDeleted and not placeable.markedForDeletion and
                placeable:getOwnerFarmId() == farmId then
            table.insert(zones, placeable)
        end
    end
    return zones
end

function TheContractorRepairContracts.getZoneUniqueId(zone)
    return zone.getUniqueId ~= nil and zone:getUniqueId() or nil
end

-- Server: a zone by the uniqueId its arrivals and jobs keep.
function TheContractorRepairContracts.getZoneByUniqueId(uniqueId)
    local placeableSystem = g_currentMission.placeableSystem
    if uniqueId == nil or placeableSystem == nil then
        return nil
    end
    for _, placeable in ipairs(placeableSystem.placeables) do
        if PlaceableTCRepairZone.isZone(placeable) and not placeable.isDeleted and not placeable.markedForDeletion and
                TheContractorRepairContracts.getZoneUniqueId(placeable) == uniqueId then
            return placeable
        end
    end
    return nil
end

-- Server: calls fn on everything that holds a space in a repair zone: what's
-- on the way, what's to be collected and every open job's workshop.
function TheContractorRepairContracts:forEachSpaceHolder(fn)
    for _, entry in ipairs(self.arrivals) do
        fn(entry)
    end
    for _, entry in ipairs(self.removals) do
        fn(entry)
    end
    for _, farmJobs in pairs(g_currentMission.TheContractor.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if job.workshop ~= nil and not job:isTerminal() then
                fn(job.workshop)
            end
        end
    end
end

-- Server: the spaces taken in a zone.
function TheContractorRepairContracts:getTakenSpaces(zoneUniqueId)
    local spaces = {}
    if zoneUniqueId ~= nil then
        self:forEachSpaceHolder(function(holder)
            if holder.zoneUniqueId == zoneUniqueId and holder.space ~= nil then
                table.insert(spaces, holder.space)
            end
        end)
    end
    return spaces
end

-- Server: whether a zone has a customer's machine in it, on the way or
-- still to be collected. With bounds, whether one wouldn't be inside them.
function TheContractorRepairContracts.isZoneInUse(zone, bounds)
    if not PlaceableTCRepairZone.isZone(zone) then
        return false
    end
    local repairContracts = g_currentMission.TheContractor.RepairContracts
    for _, space in ipairs(repairContracts:getTakenSpaces(TheContractorRepairContracts.getZoneUniqueId(zone))) do
        if bounds == nil or not PlaceableTCRepairZone.isSpaceInside(space, bounds) then
            return true
        end
    end
    return false
end

-- Server, after a load: machines in a zone from before 258 were kept by
-- their bay's number, and TCZonePort's zones are the size those were, so
-- the bay was that standard space.
function TheContractorRepairContracts:portBays()
    self:forEachSpaceHolder(function(holder)
        if holder.space == nil and holder.bayIndex ~= nil and holder.zoneUniqueId ~= nil then
            local zone = TheContractorRepairContracts.getZoneByUniqueId(holder.zoneUniqueId)
            if zone ~= nil then
                holder.space = PlaceableTCRepairZone.getStandardSpaces(zone)[holder.bayIndex]
            end
        end
        holder.bayIndex = nil
    end)
end

-- Models -----------------------------------------------------------------------------------
-- A model a zone can get: a store vehicle whose vehicle type has ADS's
-- specialization (the only thing behind prepareVehicle's invalidVehicle, so
-- known before spawning), drivable, a tractor for a vehicle zone or a
-- self-propelled harvester for a harvester zone. Its size comes from its
-- xml (StoreItemUtil.getSizeValues), so one too big for a zone is never
-- spawned. Built once per session per zone type; it loads each candidate's
-- xml twice.

function TheContractorRepairContracts.isCandidateStoreItem(storeItem, zoneType)
    if storeItem.bundleInfo ~= nil or storeItem.showInStore == false or storeItem.xmlFilename == nil then
        return false
    end
    if StoreSpecies ~= nil and storeItem.species ~= nil and storeItem.species ~= StoreSpecies.VEHICLE then
        return false
    end
    if g_storeManager.getIsItemUnlocked ~= nil and not g_storeManager:getIsItemUnlocked(storeItem) then
        return false
    end
    local category = storeItem.categoryName or ""
    if zoneType == PlaceableTCRepairZone.ZONE_TYPE.HARVESTER then
        return string.find(string.upper(category), "HARVEST", 1, true) ~= nil
    end
    return TheContractorRepairContracts.TRACTOR_CATEGORIES[category] == true
end

-- Whether a vehicle type's specializations make it a model for this zone
-- type.
function TheContractorRepairContracts.isTypeForZone(specializationsByName, zoneType)
    if specializationsByName == nil or specializationsByName.AdvancedDamageSystem == nil or
            specializationsByName.drivable == nil then
        return false
    end
    local isHarvester = specializationsByName.combine ~= nil
    return isHarvester == (zoneType == PlaceableTCRepairZone.ZONE_TYPE.HARVESTER)
end

function TheContractorRepairContracts:getEligibleModels(zoneType)
    if self.modelCache[zoneType] ~= nil then
        return self.modelCache[zoneType]
    end

    local models = {}
    for _, storeItem in ipairs(g_storeManager:getItems()) do
        if TheContractorRepairContracts.isCandidateStoreItem(storeItem, zoneType) then
            local vehicleType = g_vehicleTypeManager:getObjectTypeFromXML(storeItem.xmlFilename)
            if vehicleType ~= nil and TheContractorRepairContracts.isTypeForZone(vehicleType.specializationsByName,
                    zoneType) then
                local size = StoreItemUtil.getSizeValues(storeItem.xmlFilename, "vehicle", storeItem.rotation or 0, {})
                table.insert(models, {
                    xmlFilename = storeItem.xmlFilename,
                    categoryName = storeItem.categoryName,
                    name = storeItem.name or storeItem.xmlFilename,
                    width = size.width or 3,
                    length = size.length or 5,
                    height = size.height or TCParking.DEFAULT_HEIGHT,
                    widthOffset = size.widthOffset or 0,
                    lengthOffset = size.lengthOffset or 0,
                })
            end
        end
    end
    table.sort(models, function(a, b)
        return a.xmlFilename < b.xmlFilename
    end)
    TCLog.info("TheContractor: %d models for %s repair zones", #models, zoneType)
    self.modelCache[zoneType] = models
    return models
end

-- 101: a model of either zone type, by its xml (a field arrival's). 121: or
-- any other store vehicle ADS can take that drives (a farmer's telehandler,
-- which no zone gets), or nil.
function TheContractorRepairContracts:findModelByXml(xmlFilename)
    for _, zoneType in pairs(PlaceableTCRepairZone.ZONE_TYPE) do
        for _, model in ipairs(self:getEligibleModels(zoneType)) do
            if model.xmlFilename == xmlFilename then
                return model
            end
        end
    end
    self.modelCache.byXml = self.modelCache.byXml or {}
    local cached = self.modelCache.byXml[xmlFilename]
    if cached == nil then
        cached = TheContractorRepairContracts.makeModel(xmlFilename) or false
        self.modelCache.byXml[xmlFilename] = cached
    end
    return cached or nil
end

-- 121: a model for any store vehicle ADS can take that drives, or nil.
function TheContractorRepairContracts.makeModel(xmlFilename)
    local storeItem = xmlFilename ~= nil and g_storeManager:getItemByXMLFilename(xmlFilename) or nil
    local vehicleType = storeItem ~= nil and g_vehicleTypeManager:getObjectTypeFromXML(xmlFilename) or nil
    local specs = vehicleType ~= nil and vehicleType.specializationsByName or nil
    if specs == nil or specs.AdvancedDamageSystem == nil or specs.drivable == nil then
        return nil
    end
    local size = StoreItemUtil.getSizeValues(xmlFilename, "vehicle", storeItem.rotation or 0, {})
    return {
        xmlFilename = xmlFilename,
        categoryName = storeItem.categoryName,
        name = storeItem.name or xmlFilename,
        width = size.width or 3,
        length = size.length or 5,
        height = size.height or TCParking.DEFAULT_HEIGHT,
        widthOffset = size.widthOffset or 0,
        lengthOffset = size.lengthOffset or 0,
    }
end

-- The width and length of a model's space in a zone it fits in: with the
-- clearance, or as much of it as there's room for.
function TheContractorRepairContracts.getSpaceSize(model, area)
    local clearance = TheContractorRepairContracts.CLEARANCE
    return math.min(model.width + clearance, area.width), math.min(model.length + clearance, area.length)
end

-- On its listed size alone. The hair is for a turned zone's rounding.
function TheContractorRepairContracts.fitsArea(model, area)
    return area ~= nil and model.width <= area.width + 0.001 and model.length <= area.length + 0.001
end

-- The models this zone can get now: its type, its filter, its size.
function TheContractorRepairContracts:getModelsForZone(zone)
    local area = PlaceableTCRepairZone.getArea(zone)
    local result = {}
    for _, model in ipairs(self:getEligibleModels(PlaceableTCRepairZone.getZoneType(zone))) do
        if TheContractorRepairContracts.fitsArea(model, area) and
                PlaceableTCRepairZone.takesCategory(zone, model.categoryName) then
            table.insert(result, model)
        end
    end
    return result
end

-- The categories the filter of a zone of this type and size can pick from:
-- those of the models that fit it, plus whatever the filter already has.
-- Sorted by title.
function TheContractorRepairContracts:getCategoryChoices(zoneType, area, filter)
    local seen, names = {}, {}
    local function add(name)
        if name ~= nil and not seen[name] then
            seen[name] = true
            table.insert(names, name)
        end
    end
    for _, model in ipairs(self:getEligibleModels(zoneType)) do
        if TheContractorRepairContracts.fitsArea(model, area) then
            add(model.categoryName)
        end
    end
    for _, name in ipairs(filter ~= nil and filter.categories or {}) do
        add(name)
    end
    table.sort(names, function(a, b)
        return TCParkingSlotFilter.getCategoryTitle(a) < TCParkingSlotFilter.getCategoryTitle(b)
    end)
    return names
end

-- The daily and hourly ticks (server) -----------------------------------------------------

function TheContractorRepairContracts:startDailyTick()
    if not g_currentMission:getIsServer() then
        return
    end
    g_messageCenter:subscribe(MessageType.DAY_CHANGED, self.onDayChanged, self)
    g_messageCenter:subscribe(MessageType.HOUR_CHANGED, self.onHourChanged, self)
end

function TheContractorRepairContracts:stopDailyTick()
    g_messageCenter:unsubscribe(MessageType.DAY_CHANGED, self)
    g_messageCenter:unsubscribe(MessageType.HOUR_CHANGED, self)
end

-- Server, after the save's loaded: ADS calls us on every status change.
function TheContractorRepairContracts:startListening()
    if not g_currentMission:getIsServer() or self.isListening or not TCADSRepairContracts.isActive() then
        return
    end
    self.isListening = TCADSRepairContracts.registerListener(function(vehicle, status)
        self:onStatusChanged(vehicle, status)
    end) == true
end

function TheContractorRepairContracts:stopListening()
    if self.isListening then
        TCADSRepairContracts.unregisterListener()
        self.isListening = false
    end
end

-- 282: whether the farm's company wants jobs of this KIND.
function TheContractorRepairContracts.isKindWanted(farmId, kind)
    return TheContractorJobGeneration.isTypeWanted(farmId, TheContractorRepairContracts.JOB_TYPES[kind])
end

-- "repair", "maintenance" or PARTS_KIND (only with hasParts), by
-- KIND_WEIGHTS. 282: a farm's company can want only one of the two job types
-- (PARTS_KIND is a service).
function TheContractorRepairContracts.pickKind(random, hasParts, farmId)
    local weights = TheContractorRepairContracts.KIND_WEIGHTS
    local KIND = TCADSRepairContracts.KIND
    local wantsRepair = TheContractorRepairContracts.isKindWanted(farmId, KIND.REPAIR)
    local wantsService = TheContractorRepairContracts.isKindWanted(farmId, KIND.MAINTENANCE)
    if wantsRepair and not wantsService then
        return KIND.REPAIR
    end
    local repair = (wantsRepair or not wantsService) and weights.repair or 0
    local parts = hasParts and weights.parts or 0
    local roll = random() * (repair + weights.maintenance + parts)
    if roll < repair then
        return TCADSRepairContracts.KIND.REPAIR
    elseif roll < repair + weights.maintenance then
        return TCADSRepairContracts.KIND.MAINTENANCE
    end
    return TheContractorRepairContracts.PARTS_KIND
end

-- Whether ADS can prepare a service of only the stock parts.
function TheContractorRepairContracts.canServiceParts()
    return TCADSRepairContracts.hasTargets() and #TCADSRepairContracts.getStockParts() > 0
end

-- The targets to try for a parts service, in order: a random one or more of
-- the stock parts ({ id, nameKey }), then each stock part on its own (ADS
-- refuses the lot if the machine lacks one). Each a list of ADS targets.
function TheContractorRepairContracts.getPartTargetSets(parts, random)
    local shuffled = {}
    for i, part in ipairs(parts) do
        shuffled[i] = part
    end
    for i = #shuffled, 2, -1 do
        local j = math.min(math.floor(random() * i) + 1, i)
        shuffled[i], shuffled[j] = shuffled[j], shuffled[i]
    end
    if #shuffled == 0 then
        return {}
    end
    local count = math.min(math.floor(random() * #shuffled) + 1, #shuffled)
    local first = {}
    for i = 1, count do
        table.insert(first, { consumable = shuffled[i].id })
    end
    local sets = { first }
    for i = 1, #shuffled do
        if count > 1 or i > 1 then
            table.insert(sets, { { consumable = shuffled[i].id } })
        end
    end
    return sets
end

-- 1-3, weighted by SEVERITY_WEIGHTS.
function TheContractorRepairContracts.pickSeverity(random)
    local weights = TheContractorRepairContracts.SEVERITY_WEIGHTS
    local total = 0
    for _, weight in ipairs(weights) do
        total = total + weight
    end
    local roll = random() * total
    for severity, weight in ipairs(weights) do
        if roll < weight then
            return severity
        end
        roll = roll - weight
    end
    return #weights
end

function TheContractorRepairContracts.rollSeed(random)
    return math.floor(random() * 2147483645) + 1
end

-- A model a zone can get and the space for it beside what's there, or nil
-- with no room for any of a few picks.
function TheContractorRepairContracts:pickModelAndSpace(zone)
    local models = self:getModelsForZone(zone)
    if #models == 0 then
        return nil
    end
    local area = PlaceableTCRepairZone.getArea(zone)
    local taken = self:getTakenSpaces(TheContractorRepairContracts.getZoneUniqueId(zone))
    for _ = 1, TheContractorRepairContracts.SPACE_PICKS do
        -- 249: a tractor's size goes by the farming scale.
        local model = TheContractorFarmerFleet.pickArrivalTractor(models, math.random)
        local width, length = TheContractorRepairContracts.getSpaceSize(model, area)
        local space = PlaceableTCRepairZone.findSpace(zone, width, length, taken)
        if space ~= nil then
            return model, space
        end
    end
    return nil
end

-- Sends a customer to a zone. nil with nothing that suits it or no room.
function TheContractorRepairContracts:queueArrival(farmId, zone, kind, severity)
    local model, space = self:pickModelAndSpace(zone)
    if model == nil then
        return nil
    end
    kind = kind or TheContractorRepairContracts.pickKind(math.random, TheContractorRepairContracts.canServiceParts(),
        farmId)
    local isParts = kind == TheContractorRepairContracts.PARTS_KIND
    local entry = {
        farmId = farmId,
        zoneUniqueId = TheContractorRepairContracts.getZoneUniqueId(zone),
        space = space,
        xmlFilename = model.xmlFilename,
        kind = isParts and TCADSRepairContracts.KIND.MAINTENANCE or kind,
        -- A service of only the stock parts (PARTS_KIND).
        stockParts = isParts or nil,
        severity = severity or TheContractorRepairContracts.pickSeverity(math.random),
        seed = TheContractorRepairContracts.rollSeed(math.random),
        queuedDay = g_currentMission.environment.currentMonotonicDay,
        attempts = 0,
        blockedDays = 0,
        isLoading = false,
    }
    table.insert(self.arrivals, entry)
    TCLog.info("TheContractor: farm %d repair zone: %s (%s, severity %d) on its way", farmId, model.name,
        isParts and "parts service" or entry.kind, entry.severity)
    return entry
end

-- 101: a customer's machine to break down on a field, at a spot
-- TheContractorFieldBreakdowns picked for its model ({ x, z, rotY, fieldId
-- or, 123, yardFarmlandId }): placed like any arrival, prepared as ADS's
-- breakdown kind, offered due today. 121: owned is { farmer, machine,
-- attachment } when it's a farmer's own machine (its seed and age, and its
-- attachment's getAttachmentArrival), else nil.
function TheContractorRepairContracts:queueBreakdownArrival(farmId, spot, model, fieldService, severity, owned)
    local entry = {
        farmId = farmId,
        fieldId = spot.fieldId,
        yardFarmlandId = spot.yardFarmlandId,
        x = spot.x,
        z = spot.z,
        rotY = spot.rotY,
        xmlFilename = model.xmlFilename,
        kind = TCADSRepairContracts.KIND.BREAKDOWN,
        fieldService = fieldService,
        severity = severity,
        seed = TheContractorRepairContracts.rollSeed(math.random),
        queuedDay = g_currentMission.environment.currentMonotonicDay,
        attempts = 0,
        blockedDays = 0,
        isLoading = false,
    }
    if owned ~= nil then
        entry.farmerId = owned.farmer.id
        entry.machineId = owned.machine.id
        entry.seed = owned.machine.seed
        entry.operatingHours = TheContractorFarmerFleet.getHours(owned.machine)
        entry.attachment = owned.attachment
    end
    table.insert(self.arrivals, entry)
    TCLog.info("TheContractor: farm %d %s: %s (breakdown, %s, severity %d%s) on its way", farmId,
        TheContractorRepairContracts.describeSpot(entry), model.name, tostring(fieldService), severity,
        owned ~= nil and string.format(", farmer #%d's", owned.farmer.id) or "")
    return entry
end

-- 116: a farmer's own machine to a spot in their yard or on their field
-- (TheContractorFarmerFavours.pickSpot's), for a favour: the machine's own
-- model, seed and age. What's wrong with it is picked once it's loaded.
-- 121: attachment is its getAttachmentArrival, or nil.
function TheContractorRepairContracts:queueFavourArrival(farmId, farmer, machine, model, spot, attachment)
    local environment = g_currentMission.environment
    local entry = {
        farmId = farmId,
        favour = true,
        farmerId = farmer.id,
        machineId = machine.id,
        yardFarmlandId = spot.yardFarmlandId,
        fieldId = spot.fieldId,
        x = spot.x,
        z = spot.z,
        rotY = spot.rotY,
        xmlFilename = model.xmlFilename,
        severity = TheContractorFarmerFavours.SEVERITY,
        seed = machine.seed,
        operatingHours = TheContractorFarmerFleet.getHours(machine),
        attachment = attachment,
        queuedDay = environment.currentMonotonicDay,
        attempts = 0,
        blockedDays = 0,
        isLoading = false,
    }
    table.insert(self.arrivals, entry)
    TCLog.info("TheContractor: farm %d favour for farmer #%d: %s to %s on its way", farmId, farmer.id, model.name,
        TheContractorRepairContracts.describeSpot(entry))
    return entry
end

-- 124: a farmer's machine lent to a job (TheContractorYardBales' telehandler
-- and bale fork) to a spot in their yard: a loan. No ADS, no offer of its
-- own: once it's loaded (and its attachment hitched) it's handed to the job
-- (onLoanArrived), and it waits for its spot as long as the job wants it
-- (isLoanWanted). Not saved: after a load the job sends for it again.
-- owner (126): the TheContractor field it's handed to, YardBales if nil.
-- spot: { x, z, rotY, yardFarmlandId or (127) fieldId }.
function TheContractorRepairContracts:queueLoanArrival(farmId, jobId, farmer, machine, model, spot, attachment, owner)
    local entry = {
        farmId = farmId,
        loan = true,
        loanOwner = owner or TheContractorRepairContracts.DEFAULT_LOAN_OWNER,
        jobId = jobId,
        farmerId = farmer.id,
        machineId = machine.id,
        yardFarmlandId = spot.yardFarmlandId,
        fieldId = spot.fieldId,
        x = spot.x,
        z = spot.z,
        rotY = spot.rotY,
        xmlFilename = model.xmlFilename,
        attachment = attachment,
        queuedDay = g_currentMission.environment.currentMonotonicDay,
        attempts = 0,
        blockedDays = 0,
        isLoading = false,
    }
    table.insert(self.arrivals, entry)
    TCLog.info("TheContractor: farm %d job %s: farmer #%d's %s to %s on its way", farmId, tostring(jobId), farmer.id,
        tostring(model.name), TheContractorRepairContracts.describeSpot(entry))
    return entry
end

-- 124, 126: the subsystem a loan arrival is for (its isLoanWanted and
-- onLoanArrived), or nil.
function TheContractorRepairContracts.getLoanOwner(entry)
    return g_currentMission.TheContractor[entry.loanOwner or TheContractorRepairContracts.DEFAULT_LOAN_OWNER]
end

-- 124: whether a loan arrival's job still wants it.
function TheContractorRepairContracts.isLoanWanted(entry)
    local owner = TheContractorRepairContracts.getLoanOwner(entry)
    return owner ~= nil and owner:isLoanWanted(entry)
end

-- 101, 116: an arrival with a spot of its own (a breakdown or a favour, or
-- 124's loan) rather than a space in a repair zone.
function TheContractorRepairContracts.isSpotArrival(entry)
    return entry.kind == TCADSRepairContracts.KIND.BREAKDOWN or entry.favour == true or entry.loan == true
end

-- For the log: "yard 5" or "field 3".
function TheContractorRepairContracts.describeSpot(entry)
    if entry.yardFarmlandId ~= nil then
        return "yard " .. entry.yardFarmlandId
    end
    return "field " .. TCFieldIds.getName(entry.fieldId)
end

-- An empty standard space's chance of a customer in one hour of
-- ARRIVAL_HOURS, so that over them all it's dailyChance.
function TheContractorRepairContracts.getHourlyChance(dailyChance)
    local hours = math.max(1, TheContractorRepairContracts.ARRIVAL_HOURS[2] -
        TheContractorRepairContracts.ARRIVAL_HOURS[1] + 1)
    return 1 - (1 - math.min(math.max(dailyChance, 0), 1)) ^ (1 / hours)
end

-- Whether customers come in at this hour (ARRIVAL_HOURS, both ends in).
function TheContractorRepairContracts.isArrivalHour(hour)
    return hour ~= nil and hour >= TheContractorRepairContracts.ARRIVAL_HOURS[1] and
        hour <= TheContractorRepairContracts.ARRIVAL_HOURS[2]
end

function TheContractorRepairContracts:rollArrivals(farmId)
    if not TheContractorRepairContracts.isKindWanted(farmId, TCADSRepairContracts.KIND.REPAIR) and
            not TheContractorRepairContracts.isKindWanted(farmId, TCADSRepairContracts.KIND.MAINTENANCE) then
        return
    end
    local chance = TheContractorRepairContracts.getHourlyChance(TheContractorRepairContracts.ARRIVAL_CHANCE *
        self:getArrivalFactor(farmId))
    for _, zone in ipairs(TheContractorRepairContracts.getZones(farmId)) do
        local zoneUniqueId = TheContractorRepairContracts.getZoneUniqueId(zone)
        if zoneUniqueId ~= nil then
            local free = #PlaceableTCRepairZone.getStandardSpaces(zone) - #self:getTakenSpaces(zoneUniqueId)
            for _ = 1, free do
                if math.random() < chance then
                    self:queueArrival(farmId, zone)
                end
            end
        end
    end
end

function TheContractorRepairContracts:onDayChanged()
    local today = g_currentMission.environment.currentMonotonicDay

    -- Arrivals that can't be placed for days are given up.
    local kept = {}
    for _, entry in ipairs(self.arrivals) do
        if entry.blockedDays ~= nil and entry.blockedDays > 0 then
            entry.blockedDays = entry.blockedDays + 1
        end
        -- 124: a loan waits for as long as its job wants it.
        if TheContractorRepairContracts.isSpotArrival(entry) and not entry.loan and not entry.isLoading and
                entry.queuedDay < today then
            -- 101: a breakdown not placed by midnight would be due yesterday.
            -- 116: and a favour has found someone else.
            TCLog.info("TheContractor: farm %d %s never placed, dropped", entry.farmId,
                entry.favour and "favour" or ("breakdown on " .. TheContractorRepairContracts.describeSpot(entry)))
        elseif entry.isLoading or (entry.blockedDays or 0) <= TheContractorRepairContracts.ARRIVAL_GIVE_UP_DAYS then
            table.insert(kept, entry)
        else
            TCLog.info("TheContractor: farm %d repair zone had no room for days, arrival dropped",
                entry.farmId)
        end
    end
    self.arrivals = kept

    self:expireOvercharging(today)

    if TCADSRepairContracts.isActive() then
        self:checkAllStatuses()
    end

    local remaining = {}
    for _, claim in ipairs(self.pendingClaims) do
        if claim.notifyDay <= today then
            self:deliverClaim(claim)
        else
            table.insert(remaining, claim)
        end
    end
    self.pendingClaims = remaining

    self:deliverDiscoveries(today)
end

-- 186: every substandard part found out by today.
function TheContractorRepairContracts:deliverDiscoveries(today)
    local remaining = {}
    for _, discovery in ipairs(self.pendingDiscoveries) do
        if discovery.notifyDay <= today then
            self:deliverDiscovery(discovery)
        else
            table.insert(remaining, discovery)
        end
    end
    self.pendingDiscoveries = remaining
end

-- Customers come in through the day, never at midnight.
function TheContractorRepairContracts:onHourChanged()
    if not TCADSRepairContracts.isActive() or
            not TheContractorRepairContracts.isArrivalHour(g_currentMission.environment.currentHour) then
        return
    end
    local tc = g_currentMission.TheContractor
    for _, farm in ipairs(g_farmManager:getFarms()) do
        if tc.Company:hasCompany(farm.farmId) then
            self:rollArrivals(farm.farmId)
        end
    end
end

-- Placing and collecting (server) ---------------------------------------------------------

function TheContractorRepairContracts:update(dt)
    if not g_currentMission:getIsServer() or (#self.arrivals == 0 and #self.removals == 0) then
        return
    end
    self.checkMs = self.checkMs + dt
    if self.checkMs < TheContractorRepairContracts.PLACE_CHECK_MS then
        return
    end
    self.checkMs = 0

    for _, entry in ipairs(self:copyList(self.arrivals)) do
        if not entry.isLoading then
            self:tryPlaceArrival(entry)
        end
    end
    for _, entry in ipairs(self:copyList(self.removals)) do
        self:tryCollect(entry)
    end
end

function TheContractorRepairContracts:copyList(list)
    local copy = {}
    for i, value in ipairs(list) do
        copy[i] = value
    end
    return copy
end

local function removeFrom(list, entry)
    for i, value in ipairs(list) do
        if value == entry then
            table.remove(list, i)
            return true
        end
    end
    return false
end

function TheContractorRepairContracts:findModel(entry, zone)
    for _, model in ipairs(self:getEligibleModels(PlaceableTCRepairZone.getZoneType(zone))) do
        if model.xmlFilename == entry.xmlFilename then
            return model
        end
    end
    return nil
end

-- The spawn pose for a model in an area: its origin x, z (the footprint
-- centred in it, offsets as in TCParking.findSpot), the area's centre,
-- and the facing.
function TheContractorRepairContracts.getSpawnPose(model, area)
    local centreX, centreZ = PlaceableTCRepairZone.getAreaCentre(area)
    local rotY = MathUtil.getYRotationFromDirection(area.vX, area.vZ)
    local originX = centreX - area.uX * model.widthOffset - area.vX * model.lengthOffset
    local originZ = centreZ - area.uZ * model.widthOffset - area.vZ * model.lengthOffset
    return originX, originZ, centreX, centreZ, rotY
end

-- 101: the rectangle a model takes at a field arrival's spot (its centre
-- and heading), in an area's shape, clearance included.
function TheContractorRepairContracts.getSpotArea(entry, model)
    local clearance = TheContractorRepairContracts.CLEARANCE
    local width, length = model.width + clearance, model.length + clearance
    local vX, vZ = math.sin(entry.rotY or 0), math.cos(entry.rotY or 0)
    local uX, uZ = vZ, -vX
    return {
        x = entry.x - (uX * width + vX * length) * 0.5,
        z = entry.z - (uZ * width + vZ * length) * 0.5,
        uX = uX,
        uZ = uZ,
        vX = vX,
        vZ = vZ,
        width = width,
        length = length,
    }
end

-- An arrival's machine on its own: one ADS can take, or (124) for a loan
-- any model, by its size.
function TheContractorRepairContracts:getArrivalMachineModel(entry)
    if entry.loan then
        return TheContractorFarmerFleet.getSizeModel(entry.xmlFilename)
    end
    return self:findModelByXml(entry.xmlFilename)
end

-- 101, 116: a spot arrival's model, and with an attachment (121) the
-- ground they take together; nil if the model's gone.
function TheContractorRepairContracts:getArrivalModel(entry)
    local model = self:getArrivalMachineModel(entry)
    return model ~= nil and TheContractorFarmerFleet.getFootprint(model, entry.attachment) or nil
end

-- Where a queued arrival goes and what it is: area, model (nil if its
-- zone's been sold, or the model's gone).
function TheContractorRepairContracts:getArrivalPlace(entry)
    if TheContractorRepairContracts.isSpotArrival(entry) then
        local model = self:getArrivalModel(entry)
        if model == nil or entry.x == nil or entry.z == nil then
            return nil, nil
        end
        return TheContractorRepairContracts.getSpotArea(entry, model), model
    end
    local zone = TheContractorRepairContracts.getZoneByUniqueId(entry.zoneUniqueId)
    local area = zone ~= nil and PlaceableTCRepairZone.getSpaceArea(zone, entry.space) or nil
    local model = zone ~= nil and self:findModel(entry, zone) or nil
    return area, model
end

function TheContractorRepairContracts:tryPlaceArrival(entry)
    local area, model = self:getArrivalPlace(entry)
    local storeItem = model ~= nil and g_storeManager:getItemByXMLFilename(model.xmlFilename) or nil
    -- 124: a loan needs no ADS, only its job.
    local isWanted = TCADSRepairContracts.isActive()
    if entry.loan then
        isWanted = TheContractorRepairContracts.isLoanWanted(entry)
    end
    if area == nil or storeItem == nil or not isWanted then
        -- The zone's been sold, or the model's gone.
        removeFrom(self.arrivals, entry)
        return
    end

    local originX, originZ, centreX, centreZ, rotY = TheContractorRepairContracts.getSpawnPose(model, area)
    -- Its own size: whatever gap it gets was left when its place was picked.
    if not TCParking.isAreaClear(centreX, centreZ, rotY, model.width, model.length, model.height) then
        if entry.loan and entry.fieldId ~= nil then
            -- 127: somewhere else on the field's headland, else it waits.
            self:retryLoanFieldSpot(entry, model)
            return
        elseif entry.loan then
            -- 124: its spot is beside the job's area; it waits for it to
            -- clear. 180: unless its owner has somewhere else for it (126's
            -- trailer: another spot in the yard).
            local owner = TheContractorRepairContracts.getLoanOwner(entry)
            if owner ~= nil and owner.retryLoanSpot ~= nil then
                owner:retryLoanSpot(entry, model)
            end
            return
        elseif entry.favour then
            -- 116: somewhere else on their yard or fields.
            self:retryFavourSpot(entry, model)
            return
        elseif entry.kind == TCADSRepairContracts.KIND.BREAKDOWN then
            -- 101: something's on that spot: another spot on the field
            -- (123: or in the yard).
            self:retryBreakdownSpot(entry, model)
            return
        end
        -- Something's in its space: try again tomorrow, then give up.
        entry.blockedDays = math.max(1, entry.blockedDays or 0)
        return
    end
    entry.blockedDays = 0

    local loadingData = VehicleLoadingData.new()
    loadingData:setStoreItem(storeItem)
    -- 126: a loan can name its configurations (a trailer's grain body).
    TCStoreConfigurations.applyChosen(loadingData, storeItem, entry.configurations)
    loadingData:setIgnoreShopOffset(true)
    loadingData:setPosition(originX, nil, originZ, TCParking.PLACE_HEIGHT_OFFSET)
    loadingData:setRotation(0, rotY, 0)
    loadingData:setPropertyState(VehiclePropertyState.MISSION)
    loadingData:setOwnerFarmId(entry.farmId)
    entry.isLoading = true
    loadingData:load(self.onArrivalLoaded, self, { entry = entry })
end

-- 101: a breakdown's spot was taken: another spot for the same model on
-- the same field (123: or in the same yard), up to PREPARE_RETRIES.
function TheContractorRepairContracts:retryBreakdownSpot(entry, model)
    entry.attempts = (entry.attempts or 0) + 1
    local x, z, rotY = nil, nil, nil
    if entry.attempts <= TheContractorRepairContracts.PREPARE_RETRIES then
        if entry.yardFarmlandId ~= nil then
            x, z, rotY = TheContractorFieldBreakdowns.pickYardSpot(entry.yardFarmlandId, model, math.random)
        else
            x, z, rotY = TheContractorFieldBreakdowns.pickSpot(entry.fieldId, model, math.random)
        end
    end
    if x == nil then
        TCLog.info("TheContractor: farm %d breakdown on %s: no room, dropped", entry.farmId,
            TheContractorRepairContracts.describeSpot(entry))
        removeFrom(self.arrivals, entry)
        return
    end
    entry.x, entry.z, entry.rotY = x, z, rotY
end

-- 127: a loan's spot on a field was taken: another on the same field's
-- headland. With none it keeps its spot and waits, as long as its job wants
-- it.
function TheContractorRepairContracts:retryLoanFieldSpot(entry, model)
    local x, z, rotY = TheContractorFieldBreakdowns.pickSpot(entry.fieldId, model, math.random)
    if x ~= nil then
        entry.x, entry.z, entry.rotY = x, z, rotY
    end
end

-- 116: a favour's spot was taken: another of the farmer's, up to
-- PREPARE_RETRIES. The machine stays the same.
function TheContractorRepairContracts:retryFavourSpot(entry, model)
    entry.attempts = (entry.attempts or 0) + 1
    local farmer = g_currentMission.TheContractor.Farmers:getPerson(entry.farmerId)
    local spot = nil
    if farmer ~= nil and entry.attempts <= TheContractorRepairContracts.PREPARE_RETRIES then
        spot = TheContractorFarmerFavours.pickSpot(farmer, model, math.random)
    end
    if spot == nil then
        TCLog.info("TheContractor: farm %d favour for farmer #%s: no room, dropped", entry.farmId,
            tostring(entry.farmerId))
        removeFrom(self.arrivals, entry)
        return
    end
    entry.x, entry.z, entry.rotY = spot.x, spot.z, spot.rotY
    entry.yardFarmlandId, entry.fieldId = spot.yardFarmlandId, spot.fieldId
end

-- A model ADS turned down: another one, another seed, up to PREPARE_RETRIES.
function TheContractorRepairContracts:retryArrival(entry, zone, reason)
    entry.attempts = (entry.attempts or 0) + 1
    if entry.loan then
        -- 124: the farmer's own machine or nothing.
        if entry.attempts > TheContractorRepairContracts.PREPARE_RETRIES then
            -- 225: a borrowed machine's has no job.
            TCLog.info("TheContractor: farm %d job %s: farmer #%s's machine wouldn't load, dropped (%s)",
                entry.farmId, tostring(entry.jobId), tostring(entry.farmerId), tostring(reason))
            removeFrom(self.arrivals, entry)
        end
        return
    end
    if entry.favour then
        -- 116: the farmer's own machine or nothing: it's loaded again.
        if entry.attempts > TheContractorRepairContracts.PREPARE_RETRIES then
            TCLog.info("TheContractor: farm %d favour for farmer #%s: arrival dropped (%s)", entry.farmId,
                tostring(entry.farmerId), tostring(reason))
            removeFrom(self.arrivals, entry)
        end
        return
    end
    local isBreakdown = entry.kind == TCADSRepairContracts.KIND.BREAKDOWN
    if isBreakdown and entry.machineId ~= nil then
        -- 121: a farmer's own machine or nothing, as a favour's.
        if entry.attempts > TheContractorRepairContracts.PREPARE_RETRIES then
            TCLog.info("TheContractor: farm %d breakdown on %s: farmer #%s's machine dropped (%s)",
                entry.farmId, TheContractorRepairContracts.describeSpot(entry), tostring(entry.farmerId),
                tostring(reason))
            removeFrom(self.arrivals, entry)
        end
        return
    end
    if isBreakdown then
        -- 101: another model for the field, somewhere on it that it fits
        -- (only a farmer's own machine is ever in a yard, 123).
        local model = entry.attempts <= TheContractorRepairContracts.PREPARE_RETRIES and
            TheContractorFieldBreakdowns.pickModel(self, math.random) or nil
        local x, z, rotY = nil, nil, nil
        if model ~= nil then
            x, z, rotY = TheContractorFieldBreakdowns.pickSpot(entry.fieldId, model, math.random)
        end
        if x == nil then
            TCLog.info("TheContractor: farm %d breakdown on field %d: arrival dropped (%s)", entry.farmId,
                entry.fieldId, tostring(reason))
            removeFrom(self.arrivals, entry)
            return
        end
        entry.xmlFilename = model.xmlFilename
        entry.x, entry.z, entry.rotY = x, z, rotY
        entry.seed = TheContractorRepairContracts.rollSeed(math.random)
        return
    end
    if entry.attempts > TheContractorRepairContracts.PREPARE_RETRIES or zone == nil then
        TCLog.info("TheContractor: farm %d repair zone: arrival dropped (%s)", entry.farmId, tostring(reason))
        removeFrom(self.arrivals, entry)
        return
    end
    -- Its own space is up for the next one.
    entry.space = nil
    local model, space = self:pickModelAndSpace(zone)
    if model == nil then
        removeFrom(self.arrivals, entry)
        return
    end
    entry.xmlFilename, entry.space = model.xmlFilename, space
    entry.seed = TheContractorRepairContracts.rollSeed(math.random)
end

-- VehicleLoadingData's callback.
function TheContractorRepairContracts:onArrivalLoaded(vehicles, loadingState, args)
    local entry = args.entry
    entry.isLoading = false
    local vehicle = vehicles ~= nil and vehicles[1] or nil

    local isQueued = false
    for _, queued in ipairs(self.arrivals) do
        isQueued = isQueued or queued == entry
    end
    local zone = TheContractorRepairContracts.getZoneByUniqueId(entry.zoneUniqueId)
    if not isQueued or (zone == nil and not TheContractorRepairContracts.isSpotArrival(entry)) then
        if vehicle ~= nil then
            vehicle:delete()
        end
        removeFrom(self.arrivals, entry)
        return
    end
    if vehicle == nil or loadingState ~= VehicleLoadingState.OK then
        self:retryArrival(entry, zone, "loadFailed")
        return
    end
    -- 229: a farmer's machine comes with its hours and age.
    TheContractorFarmerFleet.applyToVehicle(vehicle, entry.farmerId, entry.machineId, entry.loan == true)
    if entry.loan then
        -- 124: hitched up and handed to its job, nothing for ADS to do.
        self:loadAttachment(entry, vehicle, function(attachment)
            removeFrom(self.arrivals, entry)
            if entry.fieldId ~= nil then
                -- 127: on a field, its ruts in and the crop round it cleared.
                TheContractorFieldBreakdowns.clearSpot(entry, self:getArrivalModel(entry))
            end
            local owner = TheContractorRepairContracts.getLoanOwner(entry)
            if owner ~= nil then
                owner:onLoanArrived(entry, vehicle, attachment)
            else
                TheContractorRepairContracts.deleteVehicle(vehicle)
                TheContractorRepairContracts.deleteVehicle(attachment)
            end
        end)
        return
    end
    if entry.favour then
        self:prepareFavour(entry, vehicle)
        return
    end

    -- A parts service tries its target sets, then falls back to an ordinary
    -- service (false: no targets) if the machine takes none of them.
    local targetSets = {}
    if entry.stockParts then
        targetSets = TheContractorRepairContracts.getPartTargetSets(TCADSRepairContracts.getStockParts(), math.random)
    end
    table.insert(targetSets, false)

    local ok, result, quote = false, nil, nil
    for _, targets in ipairs(targetSets) do
        ok, result = TCADSRepairContracts.prepareVehicle(vehicle, {
            kind = entry.kind,
            severity = entry.severity,
            -- 101: a breakdown's field service level (nil for the rest).
            fieldService = entry.fieldService,
            seed = entry.seed,
            -- 121: a farmer's own machine's age (nil the first time out).
            operatingHours = entry.operatingHours,
            ref = string.format("TheContractor:%d:%d", entry.farmId, entry.seed),
            targets = targets or nil,
        })
        quote = ok and TCADSRepairContracts.getQuote(vehicle) or nil
        if ok and quote ~= nil and (tonumber(quote.price) or 0) > 0 then
            if entry.stockParts then
                local ids = {}
                for _, target in ipairs(targets or {}) do
                    table.insert(ids, target.consumable)
                end
                TCLog.info("TheContractor: farm %d parts service on %s: %s", entry.farmId, vehicle:getFullName(),
                    #ids > 0 and table.concat(ids, ", ") or "none fit, an ordinary service")
            end
            break
        end
        if ok then
            TCADSRepairContracts.release(vehicle)
            ok, result = false, "noQuote"
        end
        quote = nil
    end
    if not ok then
        vehicle:delete()
        self:retryArrival(entry, zone, result)
        return
    end

    self:loadAttachment(entry, vehicle, function(attachment)
        removeFrom(self.arrivals, entry)
        if entry.fieldId ~= nil then
            -- 101: only now the spot's final, so a retry leaves no ruts behind.
            TheContractorFieldBreakdowns.clearSpot(entry, self:getArrivalModel(entry))
        end
        self:createOffer(entry, vehicle, quote, attachment)
    end)
end

-- 121: a farmer's machine's attachment, loaded in front of it and hitched
-- on; then done(attachment), or done(nil) without one, or when it won't
-- load or hitch. The arrival stays queued (and loading) meanwhile.
function TheContractorRepairContracts:loadAttachment(entry, vehicle, done)
    local attachment = entry.attachment
    local storeItem = attachment ~= nil and g_storeManager:getItemByXMLFilename(attachment.xmlFilename) or nil
    local model = storeItem ~= nil and self:getArrivalMachineModel(entry) or nil
    if model == nil or vehicle.rootNode == nil then
        done(nil)
        return
    end
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    local dirX, _, dirZ = localDirectionToWorld(vehicle.rootNode, 0, 0, 1)
    local ahead = (model.lengthOffset or 0) + model.length * 0.5 + attachment.length * 0.5 +
        TheContractorRepairContracts.CLEARANCE
    local loadingData = VehicleLoadingData.new()
    loadingData:setStoreItem(storeItem)
    TCStoreConfigurations.apply(loadingData, storeItem)
    loadingData:setIgnoreShopOffset(true)
    loadingData:setPosition(x + dirX * ahead, nil, z + dirZ * ahead, TCParking.PLACE_HEIGHT_OFFSET)
    loadingData:setRotation(0, MathUtil.getYRotationFromDirection(dirX, dirZ), 0)
    loadingData:setPropertyState(VehiclePropertyState.MISSION)
    loadingData:setOwnerFarmId(entry.farmId)
    entry.isLoading = true
    loadingData:load(self.onAttachmentLoaded, self, { entry = entry, vehicle = vehicle, done = done })
end

-- VehicleLoadingData's callback for loadAttachment.
function TheContractorRepairContracts:onAttachmentLoaded(vehicles, loadingState, args)
    local entry = args.entry
    entry.isLoading = false
    local attachment = vehicles ~= nil and vehicles[1] or nil
    if attachment ~= nil and (loadingState ~= VehicleLoadingState.OK or args.vehicle.isDeleted or
            not TCJobSiteSetup.hitchImplement(args.vehicle, attachment, entry.farmId)) then
        TCLog.info("TheContractor: farm %d: %s couldn't be hitched to %s, left out", entry.farmId,
            attachment:getFullName(), args.vehicle:getFullName())
        attachment:delete()
        attachment = nil
    end
    if attachment ~= nil and entry.attachment ~= nil then
        TheContractorFarmerFleet.applyToVehicle(attachment, entry.farmerId, entry.attachment.machineId,
            entry.loan == true)
    end
    args.done(attachment)
end

-- 116: a favour's machine is loaded: one of the stock parts
-- (TheContractorFarmerFavours.getTargets), in random order, and ADS prepares
-- the machine as a service of only that. One it hasn't got, or with no
-- price (nothing to pay back), gives way to the next. If none takes, the
-- machine goes and so does the favour.
function TheContractorRepairContracts:prepareFavour(entry, vehicle)
    local tc = g_currentMission.TheContractor
    local environment = g_currentMission.environment
    local farmer = tc.Farmers:getPerson(entry.farmerId)
    local machine = TheContractorFarmerFleet.getMachine(farmer, entry.machineId)
    local targets = TheContractorFarmerFavours.getTargets(TCADSRepairContracts.getStockParts(),
        machine ~= nil and machine.fitted or nil, environment.currentMonotonicDay, environment.daysPerPeriod)
    for i = #targets, 2, -1 do
        local j = math.random(1, i)
        targets[i], targets[j] = targets[j], targets[i]
    end

    local reason = "noTargets"
    for _, target in ipairs(targets) do
        local ok, result = TCADSRepairContracts.prepareVehicle(vehicle, {
            kind = TCADSRepairContracts.KIND.MAINTENANCE,
            severity = entry.severity,
            seed = entry.seed,
            operatingHours = entry.operatingHours,
            ref = string.format("TheContractor:%d:favour:%d", entry.farmId, entry.farmerId),
            targets = { target.request },
        })
        local quote = ok and TCADSRepairContracts.getQuote(vehicle) or nil
        if quote ~= nil and (tonumber(quote.partsCost) or 0) > 0 then
            self:loadAttachment(entry, vehicle, function(attachment)
                removeFrom(self.arrivals, entry)
                if entry.fieldId ~= nil then
                    TheContractorFieldBreakdowns.clearSpot(entry, self:getArrivalModel(entry))
                end
                self:createFavourOffer(entry, vehicle, quote, target, attachment)
            end)
            return
        end
        if ok then
            TCADSRepairContracts.release(vehicle)
        end
        reason = ok and "noPrice" or result
    end

    TCLog.info("TheContractor: farm %d favour for farmer #%s: nothing to fit on %s (%s), dropped", entry.farmId,
        tostring(entry.farmerId), vehicle:getFullName(), tostring(reason))
    vehicle:delete()
    removeFrom(self.arrivals, entry)
end

-- 116: a favour's offer: due today, as a field breakdown is, its price the part at
-- ADS's list price (the quote's parts, without EconomyScale's factor), with
-- the farmer as the customer. Accepted or declined as it stands.
function TheContractorRepairContracts:createFavourOffer(entry, vehicle, quote, target, attachment)
    local environment = g_currentMission.environment
    local today = environment.currentMonotonicDay
    local partsCost = math.max(tonumber(quote.partsCost) or 0, 0)
    local baseParts = partsCost / TCEconomyScale.getADSFactor()
    local deadlineDay = today
    local workshop = {
        vehicleId = NetworkUtil.getObjectId(vehicle),
        vehicleUniqueId = vehicle.getUniqueId ~= nil and vehicle:getUniqueId() or nil,
        vehicleName = vehicle:getFullName(),
        kind = TCADSRepairContracts.KIND.MAINTENANCE,
        severity = entry.severity,
        offerExpiresDay = today,
        quotePrice = quote.price,
        partsCost = partsCost,
        requiredTools = quote.minTools or {},
        operatingHours = quote.operatingHours,
        fieldId = entry.fieldId,
        yardFarmlandId = entry.yardFarmlandId,
        baseParts = baseParts,
        baseLabour = 0,
        laborHours = tonumber(quote.laborHours) or 0,
        farmerId = entry.farmerId,
        machineId = entry.machineId,
        targetId = target.id,
        targetNameKey = target.nameKey,
        -- The size this machine takes, so the player brings the right one.
        partGrade = TCADSRepairContracts.getPartGrade(vehicle, target.id),
    }
    TheContractorRepairContracts.setAttachment(workshop, entry, attachment)
    local job = g_currentMission.TheContractor.Jobs:createJob(entry.farmId, TheContractorFarmerFavours.JOB_TYPE, 0, 1,
        TCCalendar.getPeriodFromDay(deadlineDay), TCCalendar.getDayInPeriodFromDay(deadlineDay),
        math.floor(baseParts + 0.5), true, nil, deadlineDay, false, nil, nil, workshop)
    if job == nil then
        TCADSRepairContracts.release(vehicle)
        vehicle:delete()
        TheContractorRepairContracts.deleteVehicle(attachment)
        return
    end
    TheContractorFarmerFleet.onOffered(job, quote)
    TCLog.info("TheContractor: farm %d job %d: farmer #%d's %s needs a new %s, %.0f to pay back", entry.farmId,
        job.id, entry.farmerId, workshop.vehicleName, tostring(target.id), job:getPrice())
end

-- 121: the attachment on the job's record (its machine id on the farmer's
-- too).
function TheContractorRepairContracts.setAttachment(workshop, entry, attachment)
    if attachment == nil then
        return
    end
    workshop.attachmentId = NetworkUtil.getObjectId(attachment)
    workshop.attachmentUniqueId = attachment.getUniqueId ~= nil and attachment:getUniqueId() or nil
    workshop.attachmentMachineId = entry.attachment ~= nil and entry.attachment.machineId or nil
end

function TheContractorRepairContracts.deleteVehicle(vehicle)
    if vehicle ~= nil and not vehicle.isDeleted then
        -- 229: a lent machine's hours home onto its farmer's record.
        TheContractorFarmerFleet.onVehicleGone(vehicle)
        vehicle:delete()
    end
end

-- Pricing (102) ---------------------------------------------------------------------

-- The cheapest fix's cost as base amounts (without FS25_EconomyScale's
-- factor, as every job stores its price): ADS's parts cost carries the
-- factor of the day it was quoted only if EconomyScale scales ADS
-- (TCEconomyScale.getADSFactor), so that's what's divided back out; the
-- labour is its hours at LABOUR_RATE (scaleCost, which always applies the
-- factor, so getFactor is divided out of that). Returns parts, labour.
function TheContractorRepairContracts.getBaseCost(partsCost, laborHours)
    local factor = TCEconomyScale.getFactor()
    local rate = g_currentMission.TheContractor.Settings:scaleCost(TheContractorRepairContracts.LABOUR_RATE)
    return math.max(tonumber(partsCost) or 0, 0) / TCEconomyScale.getADSFactor(),
        math.max(tonumber(laborHours) or 0, 0) * rate / factor
end

-- 248: the delivery for a number of parts, as a base amount: EconomyScale's
-- factor is divided out, so it comes to PART_DELIVERY each once the job's
-- price has it applied.
function TheContractorRepairContracts.getBaseDelivery(partCount)
    return partCount * TheContractorRepairContracts.PART_DELIVERY / TCEconomyScale.getFactor()
end

-- A job's cost (base): its parts, their delivery and labour. One offered
-- before 102 kept only the parts, at the price level of its day.
function TheContractorRepairContracts.getJobBaseCost(job)
    local workshop = job.workshop or {}
    return (workshop.baseParts or workshop.partsCost or 0) + (workshop.baseDelivery or 0) +
        (workshop.baseLabour or 0)
end

-- The job's going rate (base): the parts and their delivery at cost, and
-- the labour plus the benchmark margin (248), never under MIN_PRICE.
function TheContractorRepairContracts.getBasePrice(baseParts, baseDelivery, baseLabour, margin)
    return math.max(baseParts + baseDelivery + baseLabour * (1 + margin), TheContractorRepairContracts.MIN_PRICE)
end

-- The benchmark margin for a new offer: the repair zone setting, or a field
-- breakdown's (101).
function TheContractorRepairContracts.getBenchmarkMargin(isFieldBreakdown)
    return g_currentMission.TheContractor.Settings:getADSMargin(isFieldBreakdown)
end

function TheContractorRepairContracts.getJobBenchmark(job)
    local benchmark = job.workshop ~= nil and job.workshop.benchmarkMargin or nil
    if benchmark == nil then
        benchmark = TheContractorRepairContracts.getBenchmarkMargin(TheContractorRepairContracts.isBreakdownJob(job))
    end
    return benchmark
end

-- MIN_DUE_DAYS at 1 day per period, rising evenly to MAX_DUE_DAYS at
-- FULL_DUE_DAYS_PER_PERIOD or more.
function TheContractorRepairContracts.getDueDays(daysPerPeriod)
    local minDays = TheContractorRepairContracts.MIN_DUE_DAYS
    local maxDays = TheContractorRepairContracts.MAX_DUE_DAYS
    local full = TheContractorRepairContracts.FULL_DUE_DAYS_PER_PERIOD
    local days = minDays + math.floor(((daysPerPeriod or 1) - 1) * (maxDays - minDays) / (full - 1))
    return math.max(minDays, math.min(maxDays, days))
end

function TheContractorRepairContracts:createOffer(entry, vehicle, quote, attachment)
    local today = g_currentMission.environment.currentMonotonicDay
    local partsCost = math.max(tonumber(quote.partsCost) or 0, 0)
    -- 102: the price isn't agreed yet. The job holds the going rate (214)
    -- until it's taken or a quote's agreed; it's never shown before the
    -- machine's inspected.
    local baseParts, baseLabour = TheContractorRepairContracts.getBaseCost(partsCost, quote.laborHours)
    local partCount = TCADSRepairContracts.countParts(quote)
    local baseDelivery = TheContractorRepairContracts.getBaseDelivery(partCount)
    local isBreakdown = entry.kind == TCADSRepairContracts.KIND.BREAKDOWN
    local benchmark = TheContractorRepairContracts.getBenchmarkMargin(isBreakdown)
    local price = math.floor(TheContractorRepairContracts.getBasePrice(baseParts, baseDelivery, baseLabour, benchmark))
    local dueDays = TheContractorRepairContracts.getDueDays(g_currentMission.environment.daysPerPeriod)
    local deadlineDay = today + dueDays
    local offerExpiresDay = deadlineDay - 1
    -- 101: a breakdown is today's or nobody's, and its level is ADS's field
    -- service (who can fix it on the spot), not the workshop's.
    local serviceLevel = quote.serviceLevel
    if isBreakdown then
        deadlineDay, offerExpiresDay = today, today
        serviceLevel = quote.fieldService or entry.fieldService
    end
    local workshop = {
        vehicleId = NetworkUtil.getObjectId(vehicle),
        vehicleUniqueId = vehicle.getUniqueId ~= nil and vehicle:getUniqueId() or nil,
        vehicleName = vehicle:getFullName(),
        zoneUniqueId = entry.zoneUniqueId,
        space = entry.space,
        kind = entry.kind,
        severity = entry.severity,
        offerExpiresDay = offerExpiresDay,
        quotePrice = quote.price,
        partsCost = partsCost,
        requiredTools = quote.minTools or {},
        serviceLevel = serviceLevel,
        operatingHours = quote.operatingHours,
        fieldId = entry.fieldId,
        -- 123: a breakdown in the farmer's yard.
        yardFarmlandId = entry.yardFarmlandId,
        -- 102: the cheapest fix's cost (base) and the benchmark margin.
        baseParts = baseParts,
        baseLabour = baseLabour,
        -- 248: its parts' delivery (base). Only a job with this has its
        -- parts left out of the quote's share.
        baseDelivery = baseDelivery,
        laborHours = tonumber(quote.laborHours) or 0,
        benchmarkMargin = benchmark,
        -- 121: a farmer's own machine (the farmer's the customer).
        farmerId = entry.farmerId,
        machineId = entry.machineId,
    }
    TheContractorRepairContracts.setAttachment(workshop, entry, attachment)

    local job = g_currentMission.TheContractor.Jobs:createJob(entry.farmId, TheContractorRepairContracts.JOB_TYPES[entry.kind],
        0, 1, TCCalendar.getPeriodFromDay(deadlineDay), TCCalendar.getDayInPeriodFromDay(deadlineDay), price, true,
        nil, deadlineDay, false, nil, nil, workshop)
    if job == nil then
        TCADSRepairContracts.release(vehicle)
        vehicle:delete()
        TheContractorRepairContracts.deleteVehicle(attachment)
        return
    end
    TheContractorFarmerFleet.onOffered(job, quote)
    TCLog.info("TheContractor: farm %d job %d: %s in for %s, quoted %.0f (parts %.0f, %d delivered, %.1f h), %.0f at the %.0f%% benchmark",
        entry.farmId, job.id, workshop.vehicleName, entry.kind, quote.price, partsCost, partCount, workshop.laborHours,
        job:getPrice(), benchmark * 100)
end

-- Overcharging (102, server) -------------------------------------------------------------

function TheContractorRepairContracts:isOvercharging(farmId)
    return self.overcharged[farmId] ~= nil
end

-- How often the farm's workshop customers come, against normal.
function TheContractorRepairContracts:getArrivalFactor(farmId)
    if self:isOvercharging(farmId) then
        return TheContractorRepairContracts.OVERCHARGE_ARRIVAL_FACTOR
    end
    return 1
end

-- Jobs:completeWorkshopJob: a job finished at an overcharge (214's price
-- over the top of Steep) marks the farm (again) for OVERCHARGE_MONTHS,
-- with an Overview notice until then.
function TheContractorRepairContracts:onJobCompleted(job)
    -- 116: a favour has no margin, only a grateful farmer.
    if TheContractorRepairContracts.isFavourJob(job) then
        TheContractorFarmerFavours.onCompleted(job)
        return
    end
    if not TheContractorQuotes.isOvercharge(job) then
        return
    end
    local untilDay = TCCalendar.addMonths(g_currentMission.environment.currentMonotonicDay,
        TheContractorRepairContracts.OVERCHARGE_MONTHS)
    local notices = g_currentMission.TheContractor.Notices
    local previous = self.overcharged[job.farmId]
    if previous ~= nil and previous.noticeId ~= nil then
        notices:remove(previous.noticeId)
    end
    local noticeId = notices:publish(job.farmId, string.format(g_i18n:getText("tc_repair_overchargingNotice"),
        TheContractorRepairContracts.OVERCHARGE_MONTHS))
    self.overcharged[job.farmId] = { untilDay = untilDay, noticeId = noticeId }
    TCLog.info("TheContractor: farm %d job %d finished at %+.1f%% on the going rate: known for overcharging until day %d",
        job.farmId, job.id, job.quote.agreed * 100, untilDay)
end

-- 161, server (TCCalendarChange): overcharging's end moved to the same
-- date, the end of its share of the month.
function TheContractorRepairContracts:remapDates(fromModel, toModel)
    for _, entry in pairs(self.overcharged) do
        entry.untilDay = TCCalendar.remapDay(entry.untilDay, fromModel, toModel, true)
    end
end

-- Daily: overcharging that's run its course ends, and its notice goes.
function TheContractorRepairContracts:expireOvercharging(today)
    local ended = {}
    for farmId, entry in pairs(self.overcharged) do
        if today >= entry.untilDay then
            table.insert(ended, farmId)
        end
    end
    for _, farmId in ipairs(ended) do
        local entry = self.overcharged[farmId]
        if entry.noticeId ~= nil then
            g_currentMission.TheContractor.Notices:remove(entry.noticeId)
        end
        self.overcharged[farmId] = nil
        TCLog.info("TheContractor: farm %d no longer known for overcharging", farmId)
    end
end

-- Server: the customer comes for their machine (an offer turned down or
-- lapsed, or a job finished or missed). The machine goes on the next look
-- at the queue, or (delayHours) once that many game hours have passed. Its
-- ADS contract stays on until then (tryCollect takes it off), so a machine
-- stripped after its job's over is still found out as it's collected
-- (judgeTamper: a finished job, or a miss that wasn't judged tampered at
-- the deadline; an offer never let anyone near the parts).
function TheContractorRepairContracts:queueCollection(job, delayHours)
    local workshop = job.workshop
    if workshop == nil then
        return
    end
    local judgeTamper = job.state == TheContractorJob.STATE.COMPLETED
    if job.state == TheContractorJob.STATE.MISSED then
        local vehicle = TheContractorRepairContracts.getVehicle(job)
        local status = vehicle ~= nil and TCADSRepairContracts.getStatus(vehicle) or nil
        judgeTamper = status == nil or status.state ~= TCADSRepairContracts.STATE.TAMPERED
    end
    for _, entry in ipairs(self.removals) do
        if entry.vehicleId == workshop.vehicleId then
            return
        end
    end
    local collectAfter = nil
    if delayHours ~= nil and delayHours > 0 then
        collectAfter = TheContractorJobs.getGameMinutes() + delayHours * 60
    end
    table.insert(self.removals, {
        farmId = job.farmId,
        vehicleId = workshop.vehicleId,
        uniqueId = workshop.vehicleUniqueId,
        zoneUniqueId = workshop.zoneUniqueId,
        space = workshop.space,
        -- 121: a farmer's machine is theirs again once it's gone.
        farmerId = workshop.farmerId,
        machineId = workshop.machineId,
        collectAfter = collectAfter,
        -- Its job (Jobs:getHeldJobIds keeps it), whose contract comes off as
        -- it's collected.
        jobId = job.id,
        judgeTamper = judgeTamper or nil,
    })
    -- 121: and its attachment, wherever it's been left.
    if workshop.attachmentId ~= nil and workshop.attachmentId ~= 0 then
        table.insert(self.removals, {
            farmId = job.farmId,
            vehicleId = workshop.attachmentId,
            uniqueId = workshop.attachmentUniqueId,
            farmerId = workshop.farmerId,
            machineId = workshop.attachmentMachineId,
            collectAfter = collectAfter,
        })
    end
end

-- 124: a farmer's machine lent to a job goes home once the job's over,
-- wherever it's been left (tryCollect, as a customer's machine). 126:
-- whenUnseen, only once it's unhitched and no player's near.
function TheContractorRepairContracts:queueLoanCollection(farmId, farmerId, vehicleId, uniqueId, machineId,
                                                          whenUnseen)
    for _, entry in ipairs(self.removals) do
        if entry.vehicleId == vehicleId then
            return
        end
    end
    table.insert(self.removals, {
        farmId = farmId,
        vehicleId = vehicleId,
        uniqueId = uniqueId,
        farmerId = farmerId,
        machineId = machineId,
        whenUnseen = whenUnseen == true or nil,
    })
end

-- 126: whether a whenUnseen collection has to wait: the machine's hitched
-- to something, or a player is within UNSEEN_DISTANCE of it. 127: hitched
-- to a machine that's being collected too (a combine's header) doesn't
-- count: they go together.
function TheContractorRepairContracts:isWatched(vehicle)
    local attacher = vehicle.getAttacherVehicle ~= nil and vehicle:getAttacherVehicle() or nil
    if attacher ~= nil and not attacher.isDeleted and not self:isCollecting(attacher) then
        return true
    end
    if vehicle.rootNode == nil or TheContractorFallenTree == nil then
        return false
    end
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    local distance = TheContractorRepairContracts.UNSEEN_DISTANCE
    for _, position in ipairs(TheContractorFallenTree.getPlayerPositions()) do
        if (position.x - x) ^ 2 + (position.z - z) ^ 2 < distance * distance then
            return true
        end
    end
    return false
end

-- 127: whether a vehicle's waiting to be collected.
function TheContractorRepairContracts:isCollecting(vehicle)
    local vehicleId = NetworkUtil.getObjectId(vehicle)
    for _, entry in ipairs(self.removals) do
        if vehicleId ~= nil and entry.vehicleId == vehicleId then
            return true
        end
    end
    return false
end

function TheContractorRepairContracts:tryCollect(entry)
    local vehicle = entry.vehicleId ~= nil and entry.vehicleId ~= 0 and NetworkUtil.getObject(entry.vehicleId) or nil
    if vehicle == nil or vehicle.isDeleted then
        removeFrom(self.removals, entry)
        return
    end
    -- Not before its time (a finished job's machine waits a while).
    if entry.collectAfter ~= nil and TheContractorJobs.getGameMinutes() < entry.collectAfter then
        return
    end
    -- Not from under someone driving it (121: or the machine it's hitched to).
    local rootVehicle = vehicle.rootVehicle or vehicle
    if rootVehicle.getIsControlled ~= nil and rootVehicle:getIsControlled() then
        return
    end
    if entry.whenUnseen and self:isWatched(vehicle) then
        return
    end
    removeFrom(self.removals, entry)
    if entry.judgeTamper then
        self:judgeCollected(entry, vehicle)
    end
    if entry.jobId ~= nil then
        TCADSRepairContracts.release(vehicle)
    end
    TCLog.info("TheContractor: farm %d: the customer collected %s", entry.farmId, vehicle:getFullName())
    -- 229: a loan's hours go home with it.
    TheContractorRepairContracts.deleteVehicle(vehicle)
end

-- Completion (server) ------------------------------------------------------------------

function TheContractorRepairContracts:getJobForVehicle(vehicle)
    local vehicleId = NetworkUtil.getObjectId(vehicle)
    local job = vehicleId ~= nil and TheContractorRepairContracts.getContractVehicleIds()[vehicleId] or nil
    -- 124: a farmer's kit lent to a job is a contract vehicle, not a
    -- workshop job's machine.
    if job == nil or job.workshop == nil or job:isTerminal() then
        return nil
    end
    return job
end

-- ADS's listener: an accepted job whose machine is done is completed. An
-- excluded machine (invalid) ends the job with no penalty.
function TheContractorRepairContracts:onStatusChanged(vehicle, status)
    local job = self:getJobForVehicle(vehicle)
    if job == nil or job.state ~= TheContractorJob.STATE.ACCEPTED or status == nil then
        return
    end
    local jobs = g_currentMission.TheContractor.Jobs
    if status.state == TCADSRepairContracts.STATE.DONE then
        jobs:completeJob(job, true)
    elseif status.state == TCADSRepairContracts.STATE.INVALID then
        jobs:missJob(job, true)
    end
end

-- One job against ADS's status now (Jobs:onJobAccepted: work done before
-- the offer was taken counts at once).
function TheContractorRepairContracts:checkJob(job)
    local vehicle = TheContractorRepairContracts.getVehicle(job)
    if vehicle ~= nil then
        self:onStatusChanged(vehicle, TCADSRepairContracts.getStatus(vehicle))
    end
end

-- Every accepted workshop job against ADS's status now: after a load (the
-- listener never fires for a status reached before the save) and daily.
function TheContractorRepairContracts:checkAllStatuses()
    if not TCADSRepairContracts.isActive() then
        return
    end
    local jobs = g_currentMission.TheContractor.Jobs
    for _, farmJobs in pairs(jobs.jobsByFarm) do
        local open = {}
        for _, job in pairs(farmJobs) do
            if job.workshop ~= nil and job.state == TheContractorJob.STATE.ACCEPTED then
                table.insert(open, job)
            end
        end
        for _, job in ipairs(open) do
            local vehicle = TheContractorRepairContracts.getVehicle(job)
            if vehicle ~= nil then
                self:onStatusChanged(vehicle, TCADSRepairContracts.getStatus(vehicle))
            end
        end
    end
end

-- The base reputation reward for a finished workshop job, before quality
-- and speed.
function TheContractorRepairContracts.getBaseReputation(job)
    -- 116: word of a favour gets round, a little.
    if TheContractorRepairContracts.isFavourJob(job) then
        return TheContractorFarmerFavours.REPUTATION
    end
    local workshop = job.workshop or {}
    local bySeverity = TheContractorRepairContracts.REPUTATION_BY_KIND[workshop.kind]
        or TheContractorRepairContracts.REPUTATION_BY_KIND.repair
    local severity = workshop.severity or 1
    return bySeverity[math.max(1, math.min(#bySeverity, severity))]
end

-- Game minutes from acceptance to completion, or nil (not finished, or
-- accepted before acceptedAt was kept).
function TheContractorRepairContracts.getTurnaroundMinutes(job)
    local acceptedAt = job.workshop ~= nil and job.workshop.acceptedAt or nil
    if acceptedAt == nil or job.completedAt == nil then
        return nil
    end
    return math.max(job.completedAt - acceptedAt, 0)
end

-- The reputation multiplier for how quickly a finished job was done (see
-- SPEED_MAX_FACTOR): 1 for a service, or without a turnaround or deadline.
function TheContractorRepairContracts.getSpeedFactor(job)
    -- 116: a favour's done when it's done.
    local maxFactor = job.workshop ~= nil and not TheContractorRepairContracts.isFavourJob(job) and
        TheContractorRepairContracts.SPEED_MAX_FACTOR[job.workshop.kind] or nil
    local turnaround = TheContractorRepairContracts.getTurnaroundMinutes(job)
    if maxFactor == nil or turnaround == nil or job.deadlineDay == nil then
        return 1
    end
    local available = (job.deadlineDay + 1) * 24 * 60 - job.workshop.acceptedAt
    if available <= 0 then
        return 1
    end
    local fast = TheContractorRepairContracts.SPEED_FAST_SHARE
    local slow = TheContractorRepairContracts.SPEED_SLOW_SHARE
    local t = math.max(0, math.min(1, (turnaround / available - fast) / (slow - fast)))
    return maxFactor + (1 - maxFactor) * t
end

-- Tampering (server) ------------------------------------------------------------------

-- What a tampered machine lost: each worse component's lost resource at
-- ADS's OEM part price, and TAMPER_PART_VALUE for a weakened battery, a
-- removed part, or a component ADS can't price. ADS's list price is vanilla
-- whatever EconomyScale does (it scales ADS's quotes and parts shop, never
-- this one), so it's put on today's price level here, like the threshold.
function TheContractorRepairContracts.getTamperValue(vehicle, findings)
    local settings = g_currentMission.TheContractor.Settings
    local partValue = settings:scaleCost(TheContractorRepairContracts.TAMPER_PART_VALUE)
    local total = 0
    for _, finding in ipairs(findings or {}) do
        if finding.kind == "component" then
            local price = TCADSRepairContracts.getPartPrice(vehicle, finding.id)
            if price ~= nil then
                price = price * TCEconomyScale.getFactor()
            end
            local lost = math.max(0, (tonumber(finding.accepted) or 0) - (tonumber(finding.current) or 0))
            total = total + (price ~= nil and price * lost or partValue)
        else
            total = total + partValue
        end
    end
    return total
end

-- From Jobs:missJob, before the penalty's taken: a machine still worse
-- than it arrived means a bigger penalty and maybe a claim. Returns the
-- penalty to take, and whether it was tampered with. paid: the job was
-- finished and paid for before it was found (judgeCollected), so the
-- message doesn't say they won't pay.
function TheContractorRepairContracts:judgeTampering(job, penalty, paid)
    local vehicle = TheContractorRepairContracts.getVehicle(job)
    local status = vehicle ~= nil and TCADSRepairContracts.getStatus(vehicle) or nil
    if status == nil or status.state ~= TCADSRepairContracts.STATE.TAMPERED then
        return penalty, false
    end

    local _, findings = TCADSRepairContracts.checkTampering(vehicle)
    local value = TheContractorRepairContracts.getTamperValue(vehicle, findings)
    local tc = g_currentMission.TheContractor
    local threshold = tc.Settings:scaleCost(TheContractorRepairContracts.TAMPER_CLAIM_THRESHOLD)
    local claimAmount = 0
    if value >= threshold then
        claimAmount = value
        if tc.Association:hasLegalCover(job.farmId) then
            claimAmount = claimAmount * TheContractorRepairContracts.TAMPER_LEGAL_COVER_FACTOR
        end
        claimAmount = math.floor(claimAmount)
        local delay = TheContractorRepairContracts.TAMPER_CLAIM_DELAY
        table.insert(self.pendingClaims, {
            farmId = job.farmId,
            jobId = job.id,
            vehicleName = job.workshop.vehicleName,
            amount = claimAmount,
            notifyDay = g_currentMission.environment.currentMonotonicDay + math.random(delay[1], delay[2]),
        })
    end

    local tamperPenalty = math.floor(penalty * TheContractorRepairContracts.TAMPER_REPUTATION_MULTIPLIER)
    local bodyKey
    if paid then
        bodyKey = claimAmount > 0 and "tc_repair_tamperedPaidBodyClaim" or "tc_repair_tamperedPaidBody"
    else
        bodyKey = claimAmount > 0 and "tc_repair_tamperedBodyClaim" or "tc_repair_tamperedBody"
    end
    tc.Inbox:postMessage(job.farmId, TheContractorRepairContracts.MESSAGE_KIND, "tc_repair_tamperedTitle",
        bodyKey, { job.workshop.vehicleName, tamperPenalty }, nil, { jobId = job.id })
    TCLog.info("TheContractor: farm %d job %d: %s went back tampered with (%d finding(s), %.0f lost), -%d reputation%s",
        job.farmId, job.id, job.workshop.vehicleName, #(findings or {}), value, tamperPenalty,
        claimAmount > 0 and string.format(", claim of %.0f to come", claimAmount) or "")
    return tamperPenalty, true
end

-- tryCollect: a machine its customer finds stripped as they collect it,
-- after a finished job (paid, and the pay stands) or a miss that wasn't
-- tampered at the deadline. The same double loss and claim as a tampered
-- miss (judgeTampering), and the customer who'd paid remembers (113).
function TheContractorRepairContracts:judgeCollected(entry, vehicle)
    local tc = g_currentMission.TheContractor
    local job = tc.Jobs:getJob(entry.farmId, entry.jobId)
    if job == nil or job.workshop == nil or TheContractorRepairContracts.getVehicle(job) ~= vehicle then
        return
    end
    local paid = job.state == TheContractorJob.STATE.COMPLETED
    local penalty, tampered = self:judgeTampering(job, TheContractorJobs.getFullMissPenalty(job), paid)
    if not tampered then
        return
    end
    tc.Reputation:addReputation(job.farmId, -penalty)
    if paid then
        tc.Relationships:adjust(job.farmId, job.customerId, -TheContractorRelationships.MISSED_LOSS, "tampered")
    end
end

-- Substandard parts (186, server) -----------------------------------------------------

-- How substandard a part ADS says was fitted is (a getFittedParts entry):
-- SUBSTANDARD_GRADE.USED for a used component or a consumable two tiers
-- cheaper than it came in with, AFTERMARKET for an aftermarket component or
-- one tier cheaper, nil for new OEM or better.
function TheContractorRepairContracts.getSubstandardGrade(part)
    local GRADE = TheContractorRepairContracts.SUBSTANDARD_GRADE
    if type(part) ~= "table" then
        return nil
    end
    if part.kind == "component" then
        if part.used == true then
            return GRADE.USED
        end
        if part.partType == TheContractorRepairContracts.ADS_PART_TYPE_AFTERMARKET then
            return GRADE.AFTERMARKET
        end
        return nil
    end
    if part.kind == "consumable" then
        local fitted = TCADSRepairContracts.getTierRank(part.tier)
        local accepted = TCADSRepairContracts.getTierRank(part.acceptedTier)
        if fitted == nil or accepted == nil then
            return nil
        end
        local drop = accepted - fitted
        if drop >= 2 then
            return GRADE.USED
        elseif drop == 1 then
            return GRADE.AFTERMARKET
        end
    end
    return nil
end

-- From Jobs:completeWorkshopJob, while the contract's still on (it comes
-- off as the machine's collected): each substandard part fitted is rolled
-- for whether its customer finds out, and any that are go on
-- pendingDiscoveries. Nothing without ADS's getFittedParts. A tampered
-- machine never completes, so it's never judged both ways. random: a
-- function returning [0, 1), math.random by default.
function TheContractorRepairContracts:judgeParts(job, random)
    random = random or math.random
    local vehicle = TheContractorRepairContracts.getVehicle(job)
    local parts = vehicle ~= nil and TCADSRepairContracts.getFittedParts(vehicle) or nil
    if parts == nil then
        return
    end
    local keys, share = {}, 0
    for _, part in ipairs(parts) do
        local grade = TheContractorRepairContracts.getSubstandardGrade(part)
        local def = grade ~= nil and TheContractorRepairContracts.SUBSTANDARD[grade] or nil
        if def ~= nil and random() < def.chance then
            table.insert(keys, tostring(part.nameKey or part.id))
            share = share + def.share
        end
    end
    if #keys == 0 then
        return
    end
    share = math.min(share, TheContractorRepairContracts.SUBSTANDARD_MAX_SHARE)
    local delay = TheContractorRepairContracts.SUBSTANDARD_DELAY
    local discovery = {
        farmId = job.farmId,
        jobId = job.id,
        vehicleName = job.workshop.vehicleName,
        partKeys = table.concat(keys, ","),
        penalty = math.max(1, math.floor(TheContractorJobs.getFullMissPenalty(job) * share)),
        share = share,
        notifyDay = g_currentMission.environment.currentMonotonicDay + math.random(delay[1], delay[2]),
    }
    table.insert(self.pendingDiscoveries, discovery)
    TCLog.info("TheContractor: farm %d job %d: %s went back with %s, found out on day %d (-%d reputation)",
        job.farmId, job.id, tostring(job.workshop.vehicleName), discovery.partKeys, discovery.notifyDay,
        discovery.penalty)
end

-- The day a customer finds out: reputation, their opinion if they're a
-- farmer (the job's customer, read now, so 128's retirements are Jobs'),
-- and a message naming the parts.
function TheContractorRepairContracts:deliverDiscovery(discovery)
    local tc = g_currentMission.TheContractor
    if g_farmManager:getFarmById(discovery.farmId) == nil then
        return
    end
    tc.Reputation:addReputation(discovery.farmId, -discovery.penalty)
    local job = tc.Jobs:getJob(discovery.farmId, discovery.jobId)
    if job ~= nil then
        tc.Relationships:adjust(discovery.farmId, job.customerId,
            -TheContractorRelationships.MISSED_LOSS * discovery.share, "substandard")
    end
    tc.Inbox:postMessage(discovery.farmId, TheContractorRepairContracts.SUBSTANDARD_KIND,
        "tc_repair_substandardTitle", "tc_repair_substandardBody",
        { discovery.vehicleName, discovery.partKeys, discovery.penalty }, nil, { jobId = discovery.jobId })
    TCLog.info("TheContractor: farm %d job %d: the customer found %s on the %s, -%d reputation", discovery.farmId,
        discovery.jobId, discovery.partKeys, tostring(discovery.vehicleName), discovery.penalty)
end

-- Every machine (the inbox kind's getArgs): the message's ADS name keys as
-- the parts' names in ADS's words.
function TheContractorRepairContracts.getSubstandardArgs(message)
    local args = message.args or {}
    local names = {}
    for key in string.gmatch(tostring(args[2] or ""), "[^,]+") do
        table.insert(names, TCADSRepairContracts.getText(key))
    end
    return { args[1], table.concat(names, ", "), args[3] }
end

function TheContractorRepairContracts:deliverClaim(claim)
    local tc = g_currentMission.TheContractor
    if g_farmManager:getFarmById(claim.farmId) == nil then
        return
    end
    local paid = tc.Claims:chargeClaim(claim.farmId, claim.amount, false)
    tc.Claims:addToJobLog(claim.farmId, claim.jobId, { cause = TheContractorRepairContracts.CLAIM_CAUSE,
        amount = claim.amount, paid = paid, insured = false, reputationPenalty = 0 })
    tc.Inbox:postMessage(claim.farmId, TheContractorRepairContracts.MESSAGE_KIND, "tc_repair_claimTitle",
        tc.Association:hasLegalCover(claim.farmId) and "tc_repair_claimBodyLegal" or "tc_repair_claimBody",
        { claim.vehicleName, "$money_" .. paid }, nil, { jobId = claim.jobId })
    tc.Notices:publish(claim.farmId, string.format(g_i18n:getText("tc_repair_claimNotice"), claim.vehicleName,
        g_i18n:formatMoney(paid, 0, true, true)), TheContractorRepairContracts.NOTICE_MONTHS)
    TCLog.info("TheContractor: farm %d tamper claim for job %d: %.0f paid", claim.farmId, claim.jobId, paid)
end

-- Persistence (server) -------------------------------------------------------------------

-- A farm deleted in multiplayer (TCFarmDeletion), on every machine.
-- Its customers' machines still to come, and claims and substandard parts
-- (186) still to land, go. Ones
-- waiting to be collected stay: a machine that's still out there (not the
-- farm's, so vanilla left it) is still taken home, but judged against
-- nobody (the next farm gets the id).
-- Every machine (TCVehicleReplace): a customer's machine reloaded as a new
-- object is still collected. Its job's ids are Jobs'.
function TheContractorRepairContracts:remapVehicle(oldId, newId)
    for _, entry in ipairs(self.removals) do
        TCVehicleIds.replaceField(entry, "vehicleId", oldId, newId)
    end
    TheContractorRepairContracts.clearCache()
end

function TheContractorRepairContracts:forgetFarm(farmId)
    local function others(list)
        local kept = {}
        for _, entry in ipairs(list) do
            if entry.farmId ~= farmId then
                table.insert(kept, entry)
            end
        end
        return kept
    end
    self.arrivals = others(self.arrivals)
    self.pendingClaims = others(self.pendingClaims)
    self.pendingDiscoveries = others(self.pendingDiscoveries)
    self.overcharged[farmId] = nil
    for _, entry in ipairs(self.removals) do
        if entry.farmId == farmId then
            entry.judgeTamper = nil
        end
    end
end

function TheContractorRepairContracts:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    self.arrivals, self.removals, self.pendingClaims, self.overcharged = {}, {}, {}, {}
    self.pendingDiscoveries = {}
    local rootKey = TheContractor.SaveKey .. ".repairContracts"

    local index = 0
    while true do
        local key = string.format("%s.arrival(%d)", rootKey, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        table.insert(self.arrivals, {
            farmId = getXMLInt(xmlFile, key .. "#farmId"),
            zoneUniqueId = getXMLString(xmlFile, key .. "#zoneUniqueId"),
            space = PlaceableTCRepairZone.loadSpace(xmlFile, key),
            -- From before 258, until portBays.
            bayIndex = getXMLInt(xmlFile, key .. "#bayIndex"),
            xmlFilename = getXMLString(xmlFile, key .. "#xmlFilename"),
            kind = getXMLString(xmlFile, key .. "#kind"),
            stockParts = getXMLBool(xmlFile, key .. "#stockParts") == true or nil,
            severity = Utils.getNoNil(getXMLInt(xmlFile, key .. "#severity"), 1),
            seed = getXMLInt(xmlFile, key .. "#seed"),
            queuedDay = Utils.getNoNil(getXMLInt(xmlFile, key .. "#queuedDay"), 0),
            attempts = Utils.getNoNil(getXMLInt(xmlFile, key .. "#attempts"), 0),
            blockedDays = Utils.getNoNil(getXMLInt(xmlFile, key .. "#blockedDays"), 0),
            -- 101: a field arrival's spot.
            fieldId = getXMLInt(xmlFile, key .. "#fieldId"),
            x = getXMLFloat(xmlFile, key .. "#x"),
            z = getXMLFloat(xmlFile, key .. "#z"),
            rotY = getXMLFloat(xmlFile, key .. "#rotY"),
            fieldService = getXMLString(xmlFile, key .. "#fieldService"),
            -- 116: a favour's farmer, machine and yard.
            favour = getXMLBool(xmlFile, key .. "#favour") == true or nil,
            farmerId = getXMLInt(xmlFile, key .. "#farmerId"),
            machineId = getXMLInt(xmlFile, key .. "#machineId"),
            yardFarmlandId = getXMLInt(xmlFile, key .. "#yard"),
            operatingHours = getXMLFloat(xmlFile, key .. "#operatingHours"),
            -- 121.
            attachment = TheContractorRepairContracts.loadArrivalAttachment(xmlFile, key),
            isLoading = false,
        })
        index = index + 1
    end

    index = 0
    while true do
        local key = string.format("%s.collection(%d)", rootKey, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        table.insert(self.removals, {
            farmId = getXMLInt(xmlFile, key .. "#farmId"),
            uniqueId = getXMLString(xmlFile, key .. "#uniqueId"),
            zoneUniqueId = getXMLString(xmlFile, key .. "#zoneUniqueId"),
            space = PlaceableTCRepairZone.loadSpace(xmlFile, key),
            -- From before 258, until portBays.
            bayIndex = getXMLInt(xmlFile, key .. "#bayIndex"),
            -- 121.
            farmerId = getXMLInt(xmlFile, key .. "#farmerId"),
            machineId = getXMLInt(xmlFile, key .. "#machineId"),
            -- 126.
            whenUnseen = getXMLBool(xmlFile, key .. "#whenUnseen") == true or nil,
            collectAfter = getXMLFloat(xmlFile, key .. "#collectAfter"),
            jobId = getXMLInt(xmlFile, key .. "#jobId"),
            judgeTamper = getXMLBool(xmlFile, key .. "#judgeTamper") == true or nil,
        })
        index = index + 1
    end

    index = 0
    while true do
        local key = string.format("%s.claim(%d)", rootKey, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        table.insert(self.pendingClaims, {
            farmId = getXMLInt(xmlFile, key .. "#farmId"),
            jobId = getXMLInt(xmlFile, key .. "#jobId"),
            vehicleName = Utils.getNoNil(getXMLString(xmlFile, key .. "#vehicleName"), ""),
            amount = Utils.getNoNil(getXMLFloat(xmlFile, key .. "#amount"), 0),
            notifyDay = Utils.getNoNil(getXMLInt(xmlFile, key .. "#notifyDay"), 0),
        })
        index = index + 1
    end

    -- 186.
    index = 0
    while true do
        local key = string.format("%s.discovery(%d)", rootKey, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local farmId = getXMLInt(xmlFile, key .. "#farmId")
        local jobId = getXMLInt(xmlFile, key .. "#jobId")
        local partKeys = getXMLString(xmlFile, key .. "#partKeys")
        if farmId ~= nil and jobId ~= nil and partKeys ~= nil then
            table.insert(self.pendingDiscoveries, {
                farmId = farmId,
                jobId = jobId,
                vehicleName = Utils.getNoNil(getXMLString(xmlFile, key .. "#vehicleName"), ""),
                partKeys = partKeys,
                penalty = Utils.getNoNil(getXMLInt(xmlFile, key .. "#penalty"), 0),
                share = Utils.getNoNil(getXMLFloat(xmlFile, key .. "#share"), 0),
                notifyDay = Utils.getNoNil(getXMLInt(xmlFile, key .. "#notifyDay"), 0),
            })
        end
        index = index + 1
    end

    -- 102.
    index = 0
    while true do
        local key = string.format("%s.overcharging(%d)", rootKey, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local farmId = getXMLInt(xmlFile, key .. "#farmId")
        local untilDay = getXMLInt(xmlFile, key .. "#untilDay")
        if farmId ~= nil and untilDay ~= nil then
            self.overcharged[farmId] = { untilDay = untilDay, noticeId = getXMLInt(xmlFile, key .. "#noticeId") }
        end
        index = index + 1
    end
end

function TheContractorRepairContracts:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local rootKey = TheContractor.SaveKey .. ".repairContracts"

    local index = 0
    for _, entry in ipairs(self.arrivals) do
        -- 124: a loan isn't saved; its job sends for it again after a load.
        if (entry.zoneUniqueId ~= nil or TheContractorRepairContracts.isSpotArrival(entry)) and not entry.loan and
                entry.xmlFilename ~= nil then
            local key = string.format("%s.arrival(%d)", rootKey, index)
            setXMLInt(xmlFile, key .. "#farmId", entry.farmId)
            if entry.favour then
                -- 116: its spot (a field's, or a yard's), farmer and machine.
                setXMLBool(xmlFile, key .. "#favour", true)
                setXMLInt(xmlFile, key .. "#farmerId", entry.farmerId)
                setXMLInt(xmlFile, key .. "#machineId", entry.machineId)
                if entry.fieldId ~= nil then
                    setXMLInt(xmlFile, key .. "#fieldId", entry.fieldId)
                end
                if entry.yardFarmlandId ~= nil then
                    setXMLInt(xmlFile, key .. "#yard", entry.yardFarmlandId)
                end
                if entry.operatingHours ~= nil then
                    setXMLFloat(xmlFile, key .. "#operatingHours", entry.operatingHours)
                end
                setXMLFloat(xmlFile, key .. "#x", entry.x)
                setXMLFloat(xmlFile, key .. "#z", entry.z)
                setXMLFloat(xmlFile, key .. "#rotY", entry.rotY or 0)
            elseif entry.kind == TCADSRepairContracts.KIND.BREAKDOWN then
                -- 101: its spot, on a field or (123) in a yard.
                if entry.fieldId ~= nil then
                    setXMLInt(xmlFile, key .. "#fieldId", entry.fieldId)
                end
                if entry.yardFarmlandId ~= nil then
                    setXMLInt(xmlFile, key .. "#yard", entry.yardFarmlandId)
                end
                setXMLFloat(xmlFile, key .. "#x", entry.x)
                setXMLFloat(xmlFile, key .. "#z", entry.z)
                setXMLFloat(xmlFile, key .. "#rotY", entry.rotY or 0)
                if entry.fieldService ~= nil then
                    setXMLString(xmlFile, key .. "#fieldService", entry.fieldService)
                end
                -- 121: a farmer's own machine.
                if entry.machineId ~= nil then
                    setXMLInt(xmlFile, key .. "#farmerId", entry.farmerId)
                    setXMLInt(xmlFile, key .. "#machineId", entry.machineId)
                    if entry.operatingHours ~= nil then
                        setXMLFloat(xmlFile, key .. "#operatingHours", entry.operatingHours)
                    end
                end
            else
                setXMLString(xmlFile, key .. "#zoneUniqueId", entry.zoneUniqueId)
                PlaceableTCRepairZone.saveSpace(xmlFile, key, entry.space)
            end
            setXMLString(xmlFile, key .. "#xmlFilename", entry.xmlFilename)
            -- A favour's kind is only picked once it's loaded.
            if entry.kind ~= nil then
                setXMLString(xmlFile, key .. "#kind", entry.kind)
            end
            if entry.stockParts then
                setXMLBool(xmlFile, key .. "#stockParts", true)
            end
            setXMLInt(xmlFile, key .. "#severity", entry.severity)
            setXMLInt(xmlFile, key .. "#seed", entry.seed)
            setXMLInt(xmlFile, key .. "#queuedDay", entry.queuedDay)
            setXMLInt(xmlFile, key .. "#attempts", entry.attempts or 0)
            setXMLInt(xmlFile, key .. "#blockedDays", entry.blockedDays or 0)
            TheContractorRepairContracts.saveArrivalAttachment(xmlFile, key, entry.attachment)
            index = index + 1
        end
    end

    index = 0
    for _, entry in ipairs(self.removals) do
        local uniqueId = entry.uniqueId
        if uniqueId == nil and entry.vehicleId ~= nil then
            uniqueId = TCVehicleIds.getUniqueId(entry.vehicleId)
        end
        if uniqueId ~= nil then
            local key = string.format("%s.collection(%d)", rootKey, index)
            setXMLInt(xmlFile, key .. "#farmId", entry.farmId)
            setXMLString(xmlFile, key .. "#uniqueId", uniqueId)
            if entry.zoneUniqueId ~= nil then
                setXMLString(xmlFile, key .. "#zoneUniqueId", entry.zoneUniqueId)
            end
            PlaceableTCRepairZone.saveSpace(xmlFile, key, entry.space)
            if entry.machineId ~= nil then
                setXMLInt(xmlFile, key .. "#farmerId", entry.farmerId)
                setXMLInt(xmlFile, key .. "#machineId", entry.machineId)
            end
            if entry.whenUnseen then
                setXMLBool(xmlFile, key .. "#whenUnseen", true)
            end
            if entry.collectAfter ~= nil then
                setXMLFloat(xmlFile, key .. "#collectAfter", entry.collectAfter)
            end
            if entry.jobId ~= nil then
                setXMLInt(xmlFile, key .. "#jobId", entry.jobId)
            end
            if entry.judgeTamper then
                setXMLBool(xmlFile, key .. "#judgeTamper", true)
            end
            index = index + 1
        end
    end

    for i, claim in ipairs(self.pendingClaims) do
        local key = string.format("%s.claim(%d)", rootKey, i - 1)
        setXMLInt(xmlFile, key .. "#farmId", claim.farmId)
        setXMLInt(xmlFile, key .. "#jobId", claim.jobId)
        setXMLString(xmlFile, key .. "#vehicleName", claim.vehicleName)
        setXMLFloat(xmlFile, key .. "#amount", claim.amount)
        setXMLInt(xmlFile, key .. "#notifyDay", claim.notifyDay)
    end

    -- 186.
    for i, discovery in ipairs(self.pendingDiscoveries) do
        local key = string.format("%s.discovery(%d)", rootKey, i - 1)
        setXMLInt(xmlFile, key .. "#farmId", discovery.farmId)
        setXMLInt(xmlFile, key .. "#jobId", discovery.jobId)
        setXMLString(xmlFile, key .. "#vehicleName", discovery.vehicleName or "")
        setXMLString(xmlFile, key .. "#partKeys", discovery.partKeys)
        setXMLInt(xmlFile, key .. "#penalty", discovery.penalty)
        setXMLFloat(xmlFile, key .. "#share", discovery.share)
        setXMLInt(xmlFile, key .. "#notifyDay", discovery.notifyDay)
    end

    -- 102: in farm order, so the save doesn't shuffle.
    local farmIds = {}
    for farmId in pairs(self.overcharged) do
        table.insert(farmIds, farmId)
    end
    table.sort(farmIds)
    for i, farmId in ipairs(farmIds) do
        local entry = self.overcharged[farmId]
        local key = string.format("%s.overcharging(%d)", rootKey, i - 1)
        setXMLInt(xmlFile, key .. "#farmId", farmId)
        setXMLInt(xmlFile, key .. "#untilDay", entry.untilDay)
        if entry.noticeId ~= nil then
            setXMLInt(xmlFile, key .. "#noticeId", entry.noticeId)
        end
    end
end

-- 121: an arrival's attachment ({ machineId, xmlFilename, width, length,
-- height }), or nil.
function TheContractorRepairContracts.loadArrivalAttachment(xmlFile, key)
    local machineId = getXMLInt(xmlFile, key .. ".attachment#machineId")
    local xmlFilename = getXMLString(xmlFile, key .. ".attachment#xmlFilename")
    if machineId == nil or xmlFilename == nil then
        return nil
    end
    return {
        machineId = machineId,
        xmlFilename = xmlFilename,
        width = getXMLFloat(xmlFile, key .. ".attachment#width") or 3,
        length = getXMLFloat(xmlFile, key .. ".attachment#length") or 3,
        height = getXMLFloat(xmlFile, key .. ".attachment#height") or 3,
    }
end

function TheContractorRepairContracts.saveArrivalAttachment(xmlFile, key, attachment)
    if attachment == nil then
        return
    end
    setXMLInt(xmlFile, key .. ".attachment#machineId", attachment.machineId)
    setXMLString(xmlFile, key .. ".attachment#xmlFilename", attachment.xmlFilename)
    setXMLFloat(xmlFile, key .. ".attachment#width", attachment.width)
    setXMLFloat(xmlFile, key .. ".attachment#length", attachment.length)
    setXMLFloat(xmlFile, key .. ".attachment#height", attachment.height or 3)
end

-- Server, once vehicles exist (TheContractor:resolveSavedVehicles, after
-- Jobs'): machines waiting to be collected get their object ids back, and
-- every open job is checked against ADS (its listener never fires for a
-- status reached before the save).
function TheContractorRepairContracts:resolveSavedVehicles()
    self:portBays()
    for _, entry in ipairs(self.removals) do
        if entry.vehicleId == nil and entry.uniqueId ~= nil then
            entry.vehicleId = TCVehicleIds.getObjectId(entry.uniqueId)
        end
    end
    self:startListening()
    self:checkAllStatuses()
    self:endUnworkableJobs()
end

-- Server, after a load: an accepted job that can never complete (its machine
-- didn't load, ADS is gone or its contract is) ends now with nothing lost,
-- as an excluded machine's does, rather than costing reputation at its
-- deadline for something the player couldn't help. Offers lapse anyway.
function TheContractorRepairContracts:endUnworkableJobs()
    local jobs = g_currentMission.TheContractor.Jobs
    local unworkable = {}
    for _, farmJobs in pairs(jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if job.workshop ~= nil and job.state == TheContractorJob.STATE.ACCEPTED then
                local vehicle = TheContractorRepairContracts.getVehicle(job)
                local status = vehicle ~= nil and TCADSRepairContracts.getStatus(vehicle) or nil
                if status == nil then
                    table.insert(unworkable, job)
                end
            end
        end
    end
    for _, job in ipairs(unworkable) do
        TCLog.info("TheContractor: farm %d job %d: %s can't be worked after loading (%s), ended without penalty",
            job.farmId, job.id, job.workshop.vehicleName or "?",
            not TCADSRepairContracts.isActive() and "no ADS" or
            TheContractorRepairContracts.getVehicle(job) == nil and "machine gone" or "no contract")
        jobs:missJob(job, true)
    end
end

-- Console (tcJob) ------------------------------------------------------------------------

-- The repair zone kinds `tcJob offer` takes (JobGeneration's command hands them to
-- consoleOffer): field breakdowns come from `tcEvent trigger` instead.
TheContractorRepairContracts.CONSOLE_OFFER_KINDS = { "repair", "maintenance", "parts" }

function TheContractorRepairContracts.findConsoleOfferKind(name)
    if name == nil then
        return nil
    end
    for _, kind in ipairs(TheContractorRepairContracts.CONSOLE_OFFER_KINDS) do
        if kind == string.lower(name) then
            return kind
        end
    end
    return nil
end

-- `tcJob offer repair|maintenance|parts [severity]`: a customer's machine
-- sent to the farm's first repair zone with room, queued like a normal
-- arrival.
function TheContractorRepairContracts.consoleOffer(farmId, kind, severityArg)
    local severity = tonumber(severityArg)
    if severityArg ~= nil and (severity == nil or severity < 1 or severity > 3) then
        return string.format("Usage: tcJob offer %s [severity 1-3]", kind)
    end
    if not TCADSRepairContracts.isActive() then
        return TCADSRepairContracts.describe()
    end
    if kind == TheContractorRepairContracts.PARTS_KIND and not TheContractorRepairContracts.canServiceParts() then
        return "This version of ADS can't do a service of only the stock parts (no targets or stock parts)."
    end
    local repairContracts = g_currentMission.TheContractor.RepairContracts
    local zones = TheContractorRepairContracts.getZones(farmId)
    if #zones == 0 then
        return string.format("Farm %d has no repair zone.", farmId)
    end
    for _, zone in ipairs(zones) do
        local entry = repairContracts:queueArrival(farmId, zone, kind, severity and math.floor(severity))
        if entry ~= nil then
            return string.format("Queued %s (%s, severity %d).", entry.xmlFilename,
                entry.stockParts and "parts service" or entry.kind, entry.severity)
        end
    end
    return "None of your repair zones has room for a machine it takes (check their size and filter)."
end

function TheContractorRepairContracts.registerConsoleCommands()
    TCConsole.register("debug", "repairStatus", {
        args = "",
        description = "Your repair zones, the machines in them, and any on the way or waiting to be collected",
        run = function(farmId, args)
            local repairContracts = g_currentMission.TheContractor.RepairContracts
            local lines = { TCADSRepairContracts.describe() }
            for i, zone in ipairs(TheContractorRepairContracts.getZones(farmId)) do
                local filter = PlaceableTCRepairZone.getFilter(zone)
                local area = PlaceableTCRepairZone.getArea(zone)
                local taken = repairContracts:getTakenSpaces(TheContractorRepairContracts.getZoneUniqueId(zone))
                table.insert(lines, string.format("Zone %d (%s, %.1f x %.1f m, %s, %d model(s)): %d machine(s), " ..
                    "room for about %d", i, PlaceableTCRepairZone.getZoneType(zone), area ~= nil and area.width or 0,
                    area ~= nil and area.length or 0,
                    #filter.categories > 0 and table.concat(filter.categories, "/") or "any category",
                    #repairContracts:getModelsForZone(zone), #taken, #PlaceableTCRepairZone.getStandardSpaces(zone)))
            end
            table.insert(lines, string.format("%d on the way, %d waiting to be collected, %d claim(s) and %d " ..
                "substandard part finding(s) to come", #repairContracts.arrivals, #repairContracts.removals,
                #repairContracts.pendingClaims, #repairContracts.pendingDiscoveries))
            -- 102: each open job's ADS stage and whether it's been inspected.
            for _, job in ipairs(g_currentMission.TheContractor.Jobs:getAllJobs(farmId)) do
                if job.workshop ~= nil and not job:isTerminal() then
                    local vehicle = TheContractorRepairContracts.getVehicle(job)
                    table.insert(lines, string.format("Job %d (%s, %s): %s, %s, %s", job.id,
                        job.workshop.vehicleName or "?", job.state,
                        vehicle ~= nil and tostring(TCADSRepairContracts.getStage(vehicle)) or "no machine",
                        vehicle ~= nil and TCADSRepairContracts.isInspected(vehicle) and "inspected" or "not inspected",
                        job.quote ~= nil and job.quote.agreed ~= nil and string.format("agreed at %+.1f%% on the " ..
                            "going rate", job.quote.agreed * 100) or "no price agreed"))
                end
            end
            local overcharged = repairContracts.overcharged[farmId]
            if overcharged ~= nil then
                table.insert(lines, string.format("Known for overcharging until day %d", overcharged.untilDay))
            end
            if g_currentMission.TheContractor.Jobs.forcedQuoteOutcome ~= nil then
                table.insert(lines, "The next quote will be " .. g_currentMission.TheContractor.Jobs.forcedQuoteOutcome)
            end
            return table.concat(lines, "\n")
        end,
    })

    -- 186.
    TCConsole.register("debug", "partsCheck", {
        args = "<jobId>",
        description = "What's been fitted to a workshop job's machine, how substandard each part is, and any " ..
            "finding to come",
        run = function(farmId, args)
            local tc = g_currentMission.TheContractor
            local job = tonumber(args[1]) ~= nil and tc.Jobs:getJob(farmId, tonumber(args[1])) or nil
            if job == nil or job.workshop == nil then
                return false
            end
            local lines = { string.format("Job %d (%s, %s):", job.id, tostring(job.workshop.vehicleName), job.state) }
            local vehicle = TheContractorRepairContracts.getVehicle(job)
            local parts = vehicle ~= nil and TCADSRepairContracts.getFittedParts(vehicle) or nil
            if parts == nil then
                table.insert(lines, "  ADS can't say (no machine, no contract, or an ADS without getFittedParts)")
            elseif #parts == 0 then
                table.insert(lines, "  nothing fitted")
            end
            for _, part in ipairs(parts or {}) do
                local detail = part.kind == "component" and string.format("%s%s", tostring(part.partType),
                    part.used and ", used" or "") or string.format("%s, came with %s", tostring(part.tier),
                    tostring(part.acceptedTier))
                table.insert(lines, string.format("  %s %s (%s): %s", part.kind, tostring(part.id), detail,
                    TheContractorRepairContracts.getSubstandardGrade(part) or "fine"))
            end
            for _, discovery in ipairs(tc.RepairContracts.pendingDiscoveries) do
                if discovery.farmId == farmId and discovery.jobId == job.id then
                    table.insert(lines, string.format("  To be found on day %d: %s (-%d reputation)",
                        discovery.notifyDay, discovery.partKeys, discovery.penalty))
                end
            end
            return table.concat(lines, "\n")
        end,
    })

    TCConsole.register("debug", "partsDiscover", {
        args = "",
        description = "Your customers find every substandard part still to be found, now",
        run = function(farmId, args)
            local repairContracts = g_currentMission.TheContractor.RepairContracts
            local today = g_currentMission.environment.currentMonotonicDay
            local count = 0
            for _, discovery in ipairs(repairContracts.pendingDiscoveries) do
                if discovery.farmId == farmId then
                    discovery.notifyDay = today
                    count = count + 1
                end
            end
            repairContracts:deliverDiscoveries(today)
            return string.format("%d substandard part finding(s) delivered.", count)
        end,
    })
end
