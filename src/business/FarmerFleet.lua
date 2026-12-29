-- Farmer fleets (121): the machines each of the map's farmers (110) owns,
-- kept as records on the farmer, never as vehicles left on the map. A
-- machine is only in the world while a job needs it (a field breakdown,
-- 101, a favour, 116, 124's telehandler lent to a yard bale job, 126's
-- trailer with a load to sell, or 127's machine run dry on their field),
-- and then it's that farmer's machine, every time: the same model and seed,
-- only older.
--
-- The recipe is flat, not a scale by acres (farmers' holdings are all much
-- the same size, 109's target, +-30%); it's there for interesting equipment
-- scenarios:
--   every farmer: a small tractor, a medium tractor, a combine with a
--     header that fits it, and a trailer;
--   249: more tractors by the farmingScale setting (SCALE_TRACTORS): a
--     second small one, rolled when their first is made; a second medium
--     one, by one roll kept on the farmer (mediumRoll);
--   a farmer with a yard (108): a telehandler with a bale fork;
--   249: a large tractor as well for the scale's top largeShare of farmers
--     by acres (rounded up) who are over its largeMinAcres, never one we'd
--     pick over its maxLargePower. A tractor too big for the scale is
--     changed (fitScale), at load and when the setting changes, but not
--     one whose model a player chose;
--   226: every farmer a cultivator and a seed drill; about PLOUGH_SHARE of
--     them a plough, rolled once, when their first tillage kit is made;
--     and a farmer with grass on a field of theirs (getGrassFarmerIds,
--     181's isGrass) a mower, tedder, rake and baler. None of it needs more
--     power than their medium tractor has (the manifest's PULLABLE), and a
--     drill is one that works alone (STANDALONE);
--   251: every farmer a sprayer and a spreader (told apart by what they
--     take, SPRAYER_PRODUCT and SPREADER_PRODUCTS), and about half a weeder
--     and half a roller, each by one roll kept on the farmer (weederRoll,
--     rollerRoll). None are among an auction's lots;
--   253: a farmer whose yard has animals (239's herds, getHerdTypes) a
--     livestock trailer a tractor can tow that takes some of them. Nobody
--     has one when the store has none for their animals.
-- The rank compares farmers, so fleets are made for everyone at once
-- (ensureAll): when the farmers are set up, and whenever land or a yard
-- changes hands (Farmers:reconcileLand). Nothing is ever taken away, and a
-- new machine takes the next id (ids are never reused: favours, saved
-- arrivals and jobs hold them). A farmer who loses their yard or their rank
-- keeps their kit.
--
-- A machine: { id, role, attachedTo (an attachment's machine id), xmlFilename,
-- seed, hours, ageMonths, edited, fitted = { [part] = day } }. 116's
-- machines had no role: they get one from their store category (small,
-- medium or large tractor) and keep everything else.
--
-- 229: machines age. hours (operating hours, as the HUD shows them) and
-- ageMonths are ours: rolled at setup (ensureAge), and at each month's end
-- (onMonthPassed) a month older, with hours added in the months the role
-- works (WORK_PERIODS; tractors by acres; HOURS_VARIATION). They're
-- written onto the vehicle whenever it comes out (applyToVehicle), and a
-- loan's hours come home with it (onVehicleGone). At its REPLACE_HOURS
-- the farmer replaces it, new or used (replaceMachine): like for like when
-- a player chose the model (edited, 122), and never while it's out.
--
-- Models come from the store by role (buildCatalog), with no need for ADS,
-- so fleets are made without it. An attachment must fit its machine: it
-- comes from the machine's own store combinations (what the shop offers
-- with it), a header for a combine (a grain header, CUTTERS, when there's
-- one) and a bale fork for a telehandler. A combine or telehandler
-- is picked among those with something that fits, and an attachment with
-- nothing to fit is left out. Whether ADS can take a machine is checked
-- where ADS is used (RepairContracts:findModelByXml).
--
-- 125: the manifest (MANIFEST) holds each role to what it must be (a bale
-- fork is a spike, not a grab). Only models that meet it are picked or
-- offered in an edit, and a machine that fails it is changed at setup
-- (enforceManifest), under the same id.
--
-- Saved on the farmer's record (TheContractorFarmers). 122: each machine's
-- id, role, model and attachedTo go to clients (writeStream: in the
-- farmers' state, and TCFarmerFleetEvent as a fleet grows or is edited),
-- and 229's hours and age (sent again for every fleet at each month's
-- end); seed and fitted parts stay on the server.
--
-- 122: any farm with a company may change a machine's model, role by role
-- (editMachine, through TCEditFarmerMachineEvent), for everyone. A changed
-- machine is a new one: a new seed, a fresh start age (229) and nothing
-- fitted, under the same id. A combine whose header no longer fits gets one
-- that does.

TheContractorFarmerFleet = {}

TheContractorFarmerFleet.ROLE = {
    SMALL_TRACTOR = "smallTractor",
    MEDIUM_TRACTOR = "mediumTractor",
    LARGE_TRACTOR = "largeTractor",
    TELEHANDLER = "telehandler",
    BALE_FORK = "baleFork",
    COMBINE = "combine",
    HEADER = "header",
    TRAILER = "trailer",
    -- 135: implements only an auction's lots are (no farmer's recipe has
    -- them), by their specializations (IMPLEMENT_ROLES).
    MOWER = "mower",
    TEDDER = "tedder",
    RAKE = "rake",
    BALER = "baler",
    PLOUGH = "plough",
    CULTIVATOR = "cultivator",
    SEED_DRILL = "seedDrill",
    -- 251.
    SPRAYER = "sprayer",
    SPREADER = "spreader",
    WEEDER = "weeder",
    ROLLER = "roller",
    -- 253.
    LIVESTOCK_TRAILER = "livestockTrailer",
}
local ROLE = TheContractorFarmerFleet.ROLE

-- The order a fleet is listed and made in.
TheContractorFarmerFleet.ROLE_ORDER = {
    ROLE.SMALL_TRACTOR, ROLE.MEDIUM_TRACTOR, ROLE.LARGE_TRACTOR, ROLE.COMBINE, ROLE.HEADER, ROLE.TRAILER,
    ROLE.TELEHANDLER, ROLE.BALE_FORK, ROLE.MOWER, ROLE.TEDDER, ROLE.RAKE, ROLE.BALER, ROLE.PLOUGH,
    ROLE.CULTIVATOR, ROLE.SEED_DRILL, ROLE.SPRAYER, ROLE.SPREADER, ROLE.WEEDER, ROLE.ROLLER,
    ROLE.LIVESTOCK_TRAILER,
}

-- Machines that drive, so a breakdown or favour can be about them.
TheContractorFarmerFleet.DRIVABLE_ROLES = {
    [ROLE.SMALL_TRACTOR] = true,
    [ROLE.MEDIUM_TRACTOR] = true,
    [ROLE.LARGE_TRACTOR] = true,
    [ROLE.TELEHANDLER] = true,
    [ROLE.COMBINE] = true,
}

-- What goes on each machine that has something.
TheContractorFarmerFleet.ATTACHMENT_ROLE = {
    [ROLE.COMBINE] = ROLE.HEADER,
    [ROLE.TELEHANDLER] = ROLE.BALE_FORK,
}

-- Store categories of the machines that stand alone.
TheContractorFarmerFleet.TRACTOR_ROLES = {
    TRACTORSS = ROLE.SMALL_TRACTOR,
    TRACTORSM = ROLE.MEDIUM_TRACTOR,
    TRACTORSL = ROLE.LARGE_TRACTOR,
}
TheContractorFarmerFleet.TELEHANDLER_CATEGORY = "TELELOADERVEHICLES"
TheContractorFarmerFleet.COMBINE_CATEGORY = "HARVESTERS"
TheContractorFarmerFleet.TRAILER_CATEGORY = "TRAILERS"
-- A grain header's category: preferred over corn and special headers.
TheContractorFarmerFleet.GRAIN_HEADER_CATEGORY = "CUTTERS"

-- 135: implements that stand alone (not drivable), by the specialization
-- that makes them one, the first that matches: a seed drill before a
-- cultivator (a drill with a cultivator on the front is a drill) and a
-- baler before the rest. 251: a rule with `is` also asks the model's file
-- (getModelFileInfo), and the last of them come after what they're often
-- built into (a drill that spreads fertilizer, a cultivator with a roller).
TheContractorFarmerFleet.IMPLEMENT_ROLES = {
    { spec = "baler", role = ROLE.BALER },
    { spec = "sowingMachine", role = ROLE.SEED_DRILL },
    { spec = "plow", role = ROLE.PLOUGH },
    { spec = "cultivator", role = ROLE.CULTIVATOR },
    { spec = "mower", role = ROLE.MOWER },
    { spec = "tedder", role = ROLE.TEDDER },
    { spec = "windrower", role = ROLE.RAKE },
    { spec = "sprayer", role = ROLE.SPRAYER, is = function(info)
        return TheContractorFarmerFleet.holds(info, TheContractorFarmerFleet.SPRAYER_PRODUCT)
    end },
    { spec = "sprayer", role = ROLE.SPREADER, is = function(info)
        for _, product in ipairs(TheContractorFarmerFleet.SPREADER_PRODUCTS) do
            if not TheContractorFarmerFleet.holds(info, product) then
                return false
            end
        end
        return true
    end },
    { spec = "weeder", role = ROLE.WEEDER, is = function(info)
        return info ~= nil and not info.isGrasslandWeeder
    end },
    { spec = "roller", role = ROLE.ROLLER, is = function(info)
        return info ~= nil and info.isSoilRoller
    end },
    -- 253: whatever its category (the game's is animalTransport).
    { spec = "livestockTrailer", role = ROLE.LIVESTOCK_TRAILER },
}
-- 251: a sprayer takes herbicide, a spreader both solid fertilizer and lime
-- (so neither's a slurry tank or a manure spreader). By name, lower case.
TheContractorFarmerFleet.SPRAYER_PRODUCT = "herbicide"
TheContractorFarmerFleet.SPREADER_PRODUCTS = { "fertilizer", "lime" }
-- 251: the share of farmers with each.
TheContractorFarmerFleet.WEEDER_SHARE = 0.5
TheContractorFarmerFleet.ROLLER_SHARE = 0.5
-- A sowing machine whose store category has one of these in its name
-- plants (potatoes, beet, cane) rather than drills.
TheContractorFarmerFleet.NOT_SEED_DRILL_WORDS = { "PLANTER", "POTATO", "BEET", "CANE" }

-- 226: the share of farmers with a plough.
TheContractorFarmerFleet.PLOUGH_SHARE = 0.5
-- 226: the tillage kit (every farmer's but the plough's share), and the
-- grass kit a farmer with grass has.
TheContractorFarmerFleet.TILLAGE_ROLES = { ROLE.CULTIVATOR, ROLE.SEED_DRILL, ROLE.PLOUGH }
TheContractorFarmerFleet.GRASS_ROLES = { ROLE.MOWER, ROLE.TEDDER, ROLE.RAKE, ROLE.BALER }
-- 249: the tractors by the farmingScale setting's key ("mixed" is shown as
-- Standard). secondSmallShare, secondMediumShare: the share of farmers with
-- two. largeShare, largeMinAcres: who has a large one (none at 0).
-- maxLargePower: the most powerful large tractor we'd pick (hp, as it's
-- bought), nil for any; it's never a limit on a player's own pick.
-- arrivals: how often a repair arrival that's no farmer's own machine is
-- each size (pickArrivalTractor).
TheContractorFarmerFleet.SCALE_TRACTORS = {
    small = {
        secondSmallShare = 0.75, secondMediumShare = 0,
        largeShare = 0, largeMinAcres = 0, maxLargePower = 400,
        arrivals = { smallTractor = 60, mediumTractor = 40, largeTractor = 0 },
    },
    mixed = {
        secondSmallShare = 0.5, secondMediumShare = 0.25,
        largeShare = 0.1, largeMinAcres = 50, maxLargePower = 400,
        arrivals = { smallTractor = 40, mediumTractor = 45, largeTractor = 15 },
    },
    large = {
        secondSmallShare = 0, secondMediumShare = 0.5,
        largeShare = 0.4, largeMinAcres = 0, maxLargePower = nil,
        arrivals = { smallTractor = 15, mediumTractor = 40, largeTractor = 45 },
    },
}
-- 249: how long (ms) the setting's left alone before the fleets follow it:
-- stepping through its options passes over ones nobody wants, and the
-- tractors they'd bring are never taken away.
TheContractorFarmerFleet.SCALE_DELAY = 10000

-- 229: ageing. Every machine has operating hours (as its HUD shows them)
-- and an age in months, both ours, the server's, sent to clients. A record
-- from before 229 (no ageMonths) gets START_HOURS when it has no hours, 0
-- or more than its replacement point, and an age from them (ensureAge).
TheContractorFarmerFleet.START_HOURS = { 4, 12 }
-- The months (periods, 1 = March) each role works; a role not listed works
-- every month. Harvest is 127's HARVEST_PERIODS.
local HARVEST = { [5] = true, [6] = true, [7] = true, [8] = true }
local TILLAGE = { [1] = true, [2] = true, [7] = true, [8] = true }
local GRASS = { [3] = true, [4] = true, [5] = true, [6] = true }
local CROP_CARE = { [1] = true, [2] = true, [3] = true, [4] = true }
TheContractorFarmerFleet.WORK_PERIODS = {
    [ROLE.COMBINE] = HARVEST,
    [ROLE.HEADER] = HARVEST,
    [ROLE.TRAILER] = HARVEST,
    [ROLE.CULTIVATOR] = TILLAGE,
    [ROLE.SEED_DRILL] = TILLAGE,
    [ROLE.PLOUGH] = TILLAGE,
    [ROLE.MOWER] = GRASS,
    [ROLE.TEDDER] = GRASS,
    [ROLE.RAKE] = GRASS,
    [ROLE.BALER] = GRASS,
    [ROLE.SPRAYER] = CROP_CARE,
    [ROLE.WEEDER] = CROP_CARE,
    [ROLE.SPREADER] = TILLAGE,
    [ROLE.ROLLER] = TILLAGE,
}
-- Hours a working month; a role not listed: DEFAULT_HOURS_PER_MONTH.
TheContractorFarmerFleet.HOURS_PER_MONTH = {
    [ROLE.SMALL_TRACTOR] = 1,
    [ROLE.MEDIUM_TRACTOR] = 1,
    [ROLE.LARGE_TRACTOR] = 1.5,
    [ROLE.TELEHANDLER] = 1.5,
    [ROLE.BALE_FORK] = 1.5,
    [ROLE.COMBINE] = 2,
    [ROLE.HEADER] = 2,
}
TheContractorFarmerFleet.DEFAULT_HOURS_PER_MONTH = 1
-- Tractors' hours scale with the farmer's acres against 109's target, held
-- to this range.
TheContractorFarmerFleet.ACRE_FACTOR = { 0.5, 1.5 }
-- Each month's hours times a factor in this range, so they don't grow in a
-- straight line.
TheContractorFarmerFleet.HOURS_VARIATION = { 0.5, 1.5 }
-- Hours at which a farmer replaces a machine; a role not listed:
-- DEFAULT_REPLACE_HOURS (implements, the trailer).
TheContractorFarmerFleet.REPLACE_HOURS = {
    [ROLE.SMALL_TRACTOR] = 40,
    [ROLE.MEDIUM_TRACTOR] = 40,
    [ROLE.LARGE_TRACTOR] = 40,
    [ROLE.TELEHANDLER] = 40,
    [ROLE.BALE_FORK] = 40,
    [ROLE.COMBINE] = 25,
    [ROLE.HEADER] = 25,
}
TheContractorFarmerFleet.DEFAULT_REPLACE_HOURS = 30
-- A replacement is new (0 h, age 0) this share of the time, else used with
-- USED_SHARE of the replacement point's hours.
TheContractorFarmerFleet.NEW_SHARE = 0.4
TheContractorFarmerFleet.USED_SHARE = { 0.2, 0.5 }

-- Reading -------------------------------------------------------------------------------

function TheContractorFarmerFleet.getMachine(farmer, machineId)
    for _, machine in ipairs(farmer ~= nil and farmer.machines or {}) do
        if machine.id == machineId then
            return machine
        end
    end
    return nil
end

function TheContractorFarmerFleet.getMachinesByRole(farmer, role)
    local machines = {}
    for _, machine in ipairs(farmer ~= nil and farmer.machines or {}) do
        if machine.role == role then
            table.insert(machines, machine)
        end
    end
    return machines
end

-- The machine hitched to this one (a combine's header), or nil.
function TheContractorFarmerFleet.getAttachment(farmer, machine)
    for _, other in ipairs(farmer ~= nil and farmer.machines or {}) do
        if machine ~= nil and other.attachedTo == machine.id then
            return other
        end
    end
    return nil
end

function TheContractorFarmerFleet.isDrivable(machine)
    return machine ~= nil and TheContractorFarmerFleet.DRIVABLE_ROLES[machine.role] == true
end

-- A machine's operating hours (229: kept up month by month), or nil before
-- it has any.
function TheContractorFarmerFleet.getHours(machine)
    return machine ~= nil and machine.hours or nil
end

-- Ageing (229) ---------------------------------------------------------------------------

local function isTractorRole(role)
    return role == ROLE.SMALL_TRACTOR or role == ROLE.MEDIUM_TRACTOR or role == ROLE.LARGE_TRACTOR
end

local function rollBetween(range, random)
    return range[1] + random() * (range[2] - range[1])
end

function TheContractorFarmerFleet.getReplaceHours(role)
    return TheContractorFarmerFleet.REPLACE_HOURS[role] or TheContractorFarmerFleet.DEFAULT_REPLACE_HOURS
end

function TheContractorFarmerFleet.worksIn(role, period)
    local periods = TheContractorFarmerFleet.WORK_PERIODS[role]
    return periods == nil or periods[period] == true
end

-- How many months a year a role works.
function TheContractorFarmerFleet.getWorkMonthCount(role)
    local periods = TheContractorFarmerFleet.WORK_PERIODS[role]
    if periods == nil then
        return 12
    end
    local count = 0
    for _ in pairs(periods) do
        count = count + 1
    end
    return count
end

-- A role's hours in a working month on a farmer's acres (tractors scale with
-- them, ACRE_FACTOR, against 109's target), before the month's variation.
function TheContractorFarmerFleet.getMonthlyHours(role, acres)
    local F = TheContractorFarmerFleet
    local hours = F.HOURS_PER_MONTH[role] or F.DEFAULT_HOURS_PER_MONTH
    if isTractorRole(role) and acres ~= nil then
        local target = TheContractorFarmerSplit ~= nil and TheContractorFarmerSplit.TARGET_ACRES or 50
        hours = hours * math.max(F.ACRE_FACTOR[1], math.min(acres / target, F.ACRE_FACTOR[2]))
    end
    return hours
end

-- A role's age in months for these hours: hours over what it does in an
-- average month (its working months spread over the year).
function TheContractorFarmerFleet.deriveAgeMonths(role, hours, acres)
    local F = TheContractorFarmerFleet
    local perMonth = F.getMonthlyHours(role, acres) * F.getWorkMonthCount(role) / 12
    if perMonth <= 0 or hours == nil or hours <= 0 then
        return 0
    end
    return math.floor(hours / perMonth + 0.5)
end

-- A machine's hours and age when it has none of ours (ageMonths nil: from
-- before 229, or made new by renew): kept hours (ADS's first quote) under
-- its replacement point stay, anything else is START_HOURS; the age comes
-- from the hours. Returns whether it changed.
function TheContractorFarmerFleet.ensureAge(machine, acres, random)
    local F = TheContractorFarmerFleet
    if machine.ageMonths ~= nil then
        return false
    end
    if machine.hours == nil or machine.hours <= 0 or machine.hours > F.getReplaceHours(machine.role) then
        machine.hours = rollBetween(F.START_HOURS, random)
    end
    machine.ageMonths = F.deriveAgeMonths(machine.role, machine.hours, acres)
    return true
end

-- A replaced machine's hours and age: new (0 h, 0 months) NEW_SHARE of the
-- time, else used. Returns whether it's new.
function TheContractorFarmerFleet.rollReplacement(machine, acres, random)
    local F = TheContractorFarmerFleet
    if random() < F.NEW_SHARE then
        machine.hours = 0
        machine.ageMonths = 0
        return true
    end
    machine.hours = F.getReplaceHours(machine.role) * rollBetween(F.USED_SHARE, random)
    machine.ageMonths = F.deriveAgeMonths(machine.role, machine.hours, acres)
    return false
end

-- Server: whether a farmer's machine is in the world or on its way (an
-- arrival, an open workshop job, yard bale job, load to sell or refuel, or
-- waiting to be collected), so it can't turn up somewhere else as well.
function TheContractorFarmerFleet.isMachineOut(farmerId, machineId)
    local tc = g_currentMission.TheContractor
    local repairContracts = tc.RepairContracts
    local function matches(entry)
        return entry ~= nil and entry.farmerId == farmerId and entry.machineId == machineId
    end
    if repairContracts ~= nil then
        for _, entry in ipairs(repairContracts.arrivals) do
            if matches(entry) then
                return true
            end
        end
        for _, entry in ipairs(repairContracts.removals) do
            if matches(entry) then
                return true
            end
        end
    end
    if tc.Jobs ~= nil then
        for _, farmJobs in pairs(tc.Jobs.jobsByFarm) do
            for _, job in pairs(farmJobs) do
                if matches(job.workshop) and not job:isTerminal() then
                    return true
                end
                -- 124: a yard bale job holds the farmer's telehandler and
                -- fork from its offer until it's over.
                local yard = job.yardDelivery
                if yard ~= nil and not job:isTerminal() and yard.farmerId == farmerId and
                        (yard.machineId == machineId or yard.attachmentMachineId == machineId) then
                    return true
                end
                -- 126: and a load to sell holds their trailer.
                local haul = job.yardHaul
                if haul ~= nil and not job:isTerminal() and haul.farmerId == farmerId and
                        haul.machineId == machineId then
                    return true
                end
                -- 254: and animals to sell their livestock trailer.
                local animals = job.yardAnimals
                if animals ~= nil and not job:isTerminal() and animals.farmerId == farmerId and
                        animals.machineId == machineId then
                    return true
                end
                -- 271: and a new machine to fetch is held for its job, 272:
                -- until it's delivered.
                if matches(job.transport) and not job:isTerminal() and not job.transport.newDone then
                    return true
                end
                -- 127: and a refuel its machine (and attachment).
                local refuel = job.refuel
                if refuel ~= nil and not job:isTerminal() and refuel.farmerId == farmerId and
                        (refuel.machineId == machineId or refuel.attachmentMachineId == machineId) then
                    return true
                end
            end
        end
    end
    -- 225: lent to a farm.
    if tc.Goodwill ~= nil and tc.Goodwill:getLoanForMachine(farmerId, machineId) ~= nil then
        return true
    end
    -- 250: out on the farmer's own field.
    if tc.FarmersAtWork ~= nil and tc.FarmersAtWork:isMachineOut(farmerId, machineId) then
        return true
    end
    return false
end

-- Server: a farmer's machines ADS can take that aren't already out, with
-- their models (RepairContracts:findModelByXml), optionally only those
-- `filter` accepts. { { machine, model }, ... }.
function TheContractorFarmerFleet.getRepairableMachines(farmer, repairContracts, filter)
    local result = {}
    for _, machine in ipairs(farmer ~= nil and farmer.machines or {}) do
        if TheContractorFarmerFleet.isDrivable(machine) and (filter == nil or filter(machine)) and
                not TheContractorFarmerFleet.isMachineOut(farmer.id, machine.id) then
            local model = repairContracts:findModelByXml(machine.xmlFilename)
            if model ~= nil then
                table.insert(result, { machine = machine, model = model })
            end
        end
    end
    return result
end

-- The store ------------------------------------------------------------------------------

-- The role a store vehicle stands alone in (by its primary category and its
-- type's specializations), or nil. A header has a cutter and no other
-- role's specialization, so it never stands alone. xmlFilename: for the
-- roles its file decides (251); without it, none of those.
function TheContractorFarmerFleet.getRoleForItem(categoryName, specs, xmlFilename)
    if specs == nil then
        return nil
    end
    local F = TheContractorFarmerFleet
    if specs.drivable ~= nil then
        if F.TRACTOR_ROLES[categoryName] ~= nil then
            return F.TRACTOR_ROLES[categoryName]
        elseif categoryName == F.TELEHANDLER_CATEGORY then
            return ROLE.TELEHANDLER
        elseif categoryName == F.COMBINE_CATEGORY and specs.combine ~= nil then
            return ROLE.COMBINE
        end
    elseif categoryName == F.TRAILER_CATEGORY and specs.trailer ~= nil then
        return ROLE.TRAILER
    else
        for _, rule in ipairs(F.IMPLEMENT_ROLES) do
            if specs[rule.spec] ~= nil and
                    (rule.is == nil or rule.is(TheContractorFarmerFleet.getModelFileInfo(xmlFilename))) then
                if rule.role == ROLE.SEED_DRILL and not F.isSeedDrillCategory(categoryName) then
                    return nil
                end
                return rule.role
            end
        end
    end
    return nil
end

-- 135: whether a sowing machine's category is a drill's, not a planter's.
function TheContractorFarmerFleet.isSeedDrillCategory(categoryName)
    local name = string.upper(categoryName or "")
    for _, word in ipairs(TheContractorFarmerFleet.NOT_SEED_DRILL_WORDS) do
        if string.find(name, word, 1, true) ~= nil then
            return false
        end
    end
    return true
end

-- The attachment role a store vehicle can take, or nil: a header (cuts, but
-- no harvester of its own), or a bale fork (a bale grab, or a fork that
-- carries what it's given whose file says it's for bales: vanilla's pallet
-- fork is the same type, so the name's all that tells them apart). Whether
-- it's one a farmer may have is the manifest's say (meetsManifest).
function TheContractorFarmerFleet.getAttachmentRoleForItem(xmlFilename, specs)
    if specs == nil or specs.drivable ~= nil then
        return nil
    end
    if specs.cutter ~= nil and specs.combine == nil then
        return ROLE.HEADER
    end
    if specs.baleGrab ~= nil then
        return ROLE.BALE_FORK
    end
    if specs.dynamicMountAttacher ~= nil and specs.shovel == nil and specs.logGrab == nil and
            string.find(string.lower(xmlFilename or ""), "bale", 1, true) ~= nil then
        return ROLE.BALE_FORK
    end
    return nil
end

-- The manifest (125): what each role's model must be, beyond being that
-- role. Every requirement is hard: a model that fails one is never picked,
-- never offered in an edit, and a machine that is one is changed at setup
-- (enforceManifest), the player's own pick too. A role with no entry takes
-- any of its models, so a player's tractor always stays.
TheContractorFarmerFleet.REQUIREMENT = {
    -- A spike takes any bale (124's yard job needs one). A bale grab, the
    -- other kind, often takes only round bales.
    SPIKE = "spike",
    -- A tractor can tow it: a hooklift container or a semitrailer is a
    -- trailer too, but needs a truck the player may not have.
    TOWABLE = "towable",
    -- 226: it works alone: it hitches to a tractor and has a seed tank of
    -- its own, so it needs no front hopper and no power harrow to go on.
    STANDALONE = "standalone",
    -- 226: the farmer's medium tractor has the power it needs
    -- (FARMER_REQUIREMENT_CHECKS: it depends on the farmer, so the
    -- catalog holds every model and getRoleModels narrows it).
    PULLABLE = "pullable",
    -- 251: a tractor can take it, by its linkage or its hitch.
    HITCHES = "hitches",
    -- 253: it takes one of the kinds of animal in the farmer's yard
    -- (FARMER_REQUIREMENT_CHECKS). Any will do for a farmer with none.
    TAKES_HERD = "takesHerd",
}
local REQUIREMENT = TheContractorFarmerFleet.REQUIREMENT

TheContractorFarmerFleet.MANIFEST = {
    [ROLE.BALE_FORK] = { REQUIREMENT.SPIKE },
    [ROLE.TRAILER] = { REQUIREMENT.TOWABLE },
    [ROLE.CULTIVATOR] = { REQUIREMENT.PULLABLE },
    [ROLE.SEED_DRILL] = { REQUIREMENT.STANDALONE, REQUIREMENT.PULLABLE },
    [ROLE.PLOUGH] = { REQUIREMENT.PULLABLE },
    [ROLE.MOWER] = { REQUIREMENT.PULLABLE },
    [ROLE.TEDDER] = { REQUIREMENT.PULLABLE },
    [ROLE.RAKE] = { REQUIREMENT.PULLABLE },
    [ROLE.BALER] = { REQUIREMENT.PULLABLE },
    [ROLE.SPRAYER] = { REQUIREMENT.HITCHES, REQUIREMENT.PULLABLE },
    [ROLE.SPREADER] = { REQUIREMENT.HITCHES, REQUIREMENT.PULLABLE },
    [ROLE.WEEDER] = { REQUIREMENT.HITCHES, REQUIREMENT.PULLABLE },
    [ROLE.ROLLER] = { REQUIREMENT.HITCHES, REQUIREMENT.PULLABLE },
    [ROLE.LIVESTOCK_TRAILER] = { REQUIREMENT.TOWABLE, REQUIREMENT.TAKES_HERD },
}

-- The joint types a tractor's hitch takes (vanilla's AttacherJoints names).
TheContractorFarmerFleet.TOW_JOINT_TYPES = { trailer = true, trailerLow = true }
-- 226: and every joint type a tractor takes an implement by (its three-point
-- linkage as well as its hitch).
TheContractorFarmerFleet.TRACTOR_JOINT_TYPES = { implement = true, trailer = true, trailerLow = true }

-- 226: a fill unit holds seed when it takes this fill type (by name).
TheContractorFarmerFleet.SEED_FILL_TYPE = "seeds"

local modelFileCache = {}

local function hasSeeds(fillTypes)
    for name in string.gmatch(string.lower(fillTypes or ""), "%S+") do
        if name == TheContractorFarmerFleet.SEED_FILL_TYPE then
            return true
        end
    end
    return false
end

-- What a model's file says that the store doesn't: { jointTypes (a set of
-- names: its own input attacher joints and its first input attacher
-- configuration's), seedCapacity (226: what its fill units that take seed
-- hold, its first fill unit configuration's or its plain fill units), and
-- 251: capacities (lower case fill type name -> what the units that take it
-- hold), isHoe, isGrasslandWeeder, isSoilRoller, 253: animalSlots (upper
-- case animal type name -> how many a livestock trailer holds), and the crops it cuts or
-- sows as its file lists them (names or categories: cutFruitTypes,
-- cutFruitCategories, sowFruitTypes, sowFruitCategories) }.
-- Read once per session; nil if it can't be read. Through vanilla's XMLFile,
-- which fills in what a file takes from its parentFile (a rebadged model's
-- own file holds little but its name): its handle is a plain one.
function TheContractorFarmerFleet.getModelFileInfo(xmlFilename)
    if xmlFilename == nil then
        return nil
    end
    if modelFileCache[xmlFilename] ~= nil then
        return modelFileCache[xmlFilename] or nil
    end
    local xmlObject, xmlFile = nil, nil
    if XMLFile ~= nil and Vehicle ~= nil and Vehicle.xmlSchema ~= nil then
        xmlObject = XMLFile.load("tcFleetModel", xmlFilename, Vehicle.xmlSchema)
        xmlFile = xmlObject ~= nil and xmlObject.handle or nil
    elseif loadXMLFile ~= nil then
        xmlFile = loadXMLFile("tcFleetModel", xmlFilename)
    end
    if xmlFile == nil or xmlFile == 0 then
        modelFileCache[xmlFilename] = false
        return nil
    end
    local jointTypes = {}
    local function readJoints(baseKey)
        local i = 0
        while true do
            local key = string.format("%s.inputAttacherJoint(%d)", baseKey, i)
            if not hasXMLProperty(xmlFile, key) then
                break
            end
            local jointType = getXMLString(xmlFile, key .. "#jointType")
            if jointType ~= nil then
                jointTypes[jointType] = true
            end
            i = i + 1
        end
    end
    readJoints("vehicle.attachable.inputAttacherJoints")
    readJoints("vehicle.attachable.inputAttacherJointConfigurations.inputAttacherJointConfiguration(0)")
    local seedCapacity = 0
    local capacities = {}
    -- 251: a fill unit's types, by name or by category, as FillUnit reads
    -- them (its names win).
    local function getFillTypeNames(key)
        local names = {}
        local fillTypes = getXMLString(xmlFile, key .. "#fillTypes")
        local categories = getXMLString(xmlFile, key .. "#fillTypeCategories")
        if fillTypes ~= nil then
            for name in string.gmatch(string.lower(fillTypes), "%S+") do
                names[name] = true
            end
        elseif categories ~= nil and g_fillTypeManager ~= nil and
                g_fillTypeManager.getFillTypesByCategoryNames ~= nil then
            for _, index in pairs(g_fillTypeManager:getFillTypesByCategoryNames(categories) or {}) do
                local name = g_fillTypeManager:getFillTypeNameByIndex(index)
                if name ~= nil then
                    names[string.lower(name)] = true
                end
            end
        end
        return names
    end
    local function readFillUnits(baseKey)
        local i = 0
        while true do
            local key = string.format("%s.fillUnit(%d)", baseKey, i)
            if not hasXMLProperty(xmlFile, key) then
                break
            end
            if hasSeeds(getXMLString(xmlFile, key .. "#fillTypes")) then
                seedCapacity = seedCapacity + (getXMLFloat(xmlFile, key .. "#capacity") or 0)
            end
            for name in pairs(getFillTypeNames(key)) do
                capacities[name] = (capacities[name] or 0) + (getXMLFloat(xmlFile, key .. "#capacity") or 0)
            end
            i = i + 1
        end
    end
    readFillUnits("vehicle.fillUnit.fillUnitConfigurations.fillUnitConfiguration(0).fillUnits")
    readFillUnits("vehicle.fillUnit.fillUnits")
    -- As Roller:onLoad: a roller that says neither is a soil roller.
    local rollerKey = "vehicle.roller.rollerConfigurations.rollerConfiguration(0).roller"
    if not hasXMLProperty(xmlFile, rollerKey) then
        rollerKey = "vehicle.roller"
    end
    local isSoilRoller = getXMLBool(xmlFile, rollerKey .. "#isSoilRoller")
    if isSoilRoller == nil then
        isSoilRoller = getXMLBool(xmlFile, rollerKey .. "#isGrassRoller") ~= true
    end
    -- 253: as LivestockTrailer:onLoad reads them.
    local animalSlots = {}
    local place = 0
    while true do
        local key = string.format("vehicle.livestockTrailer.animal(%d)", place)
        local typeName = getXMLString(xmlFile, key .. "#type")
        if typeName == nil then
            break
        end
        animalSlots[string.upper(typeName)] = math.abs(getXMLInt(xmlFile, key .. "#numSlots") or 0)
        place = place + 1
    end
    local info = { jointTypes = jointTypes, seedCapacity = seedCapacity, capacities = capacities,
        animalSlots = animalSlots,
        isHoe = getXMLBool(xmlFile, "vehicle.weeder#isHoe") == true,
        isGrasslandWeeder = getXMLBool(xmlFile, "vehicle.weeder#isGrasslandWeeder") == true,
        isSoilRoller = isSoilRoller,
        cutFruitTypes = getXMLString(xmlFile, "vehicle.cutter#fruitTypes"),
        cutFruitCategories = getXMLString(xmlFile, "vehicle.cutter#fruitTypeCategories"),
        sowFruitTypes = getXMLString(xmlFile, "vehicle.sowingMachine.seedFruitTypes"),
        sowFruitCategories = getXMLString(xmlFile, "vehicle.sowingMachine.seedFruitTypeCategories") }
    if xmlObject ~= nil then
        xmlObject:delete()
    else
        delete(xmlFile)
    end
    modelFileCache[xmlFilename] = info
    return info
end

-- 251: whether a model (its file's info) has a tank for a product.
function TheContractorFarmerFleet.holds(info, product)
    return info ~= nil and (info.capacities[product] or 0) > 0
end

-- The joint types (a set of names) a model attaches by as it's bought, or
-- nil if its file can't be read.
function TheContractorFarmerFleet.getInputJointTypes(xmlFilename)
    local info = TheContractorFarmerFleet.getModelFileInfo(xmlFilename)
    return info ~= nil and info.jointTypes or nil
end

-- 226: the seed a model's own tanks hold, 0 for none or nil if its file
-- can't be read.
function TheContractorFarmerFleet.getSeedCapacity(xmlFilename)
    local info = TheContractorFarmerFleet.getModelFileInfo(xmlFilename)
    return info ~= nil and info.seedCapacity or nil
end

-- 253: how many of each kind of animal a livestock trailer model holds
-- (upper case animal type name -> count), empty for anything else.
function TheContractorFarmerFleet.getAnimalSlots(xmlFilename)
    local info = TheContractorFarmerFleet.getModelFileInfo(xmlFilename)
    return info ~= nil and info.animalSlots or {}
end

-- 253: the kinds of animal in a farmer's yard (239's herds, the same on
-- every machine): a set of upper case animal type names, empty with none.
function TheContractorFarmerFleet.getHerdTypes(farmer)
    if farmer == nil or farmer.yardFarmlandId == nil or TheContractorYardHerds == nil then
        return {}
    end
    return TheContractorYardHerds.getAnimalTypes(farmer.yardFarmlandId)
end

-- 226: the power (hp) a store model needs, or nil if the store doesn't say.
function TheContractorFarmerFleet.getNeededPower(xmlFilename)
    local storeItem = g_storeManager ~= nil and xmlFilename ~= nil and g_storeManager:getItemByXMLFilename(xmlFilename) or
        nil
    if storeItem == nil then
        return nil
    end
    if StoreItemUtil ~= nil and StoreItemUtil.loadSpecsFromXML ~= nil then
        StoreItemUtil.loadSpecsFromXML(storeItem)
    end
    local neededPower = storeItem.specs ~= nil and storeItem.specs.neededPower or nil
    if type(neededPower) == "table" then
        return neededPower.base
    end
    return type(neededPower) == "number" and neededPower or nil
end

-- 226: the power (hp) a farmer's implements may need: their strongest
-- medium tractor's (249: they can have two), or nil without one whose power
-- the store gives (no limit).
function TheContractorFarmerFleet.getPowerLimit(farmer)
    local limit = nil
    for _, machine in ipairs(farmer ~= nil and farmer.machines or {}) do
        if machine.role == ROLE.MEDIUM_TRACTOR then
            local power = TheContractorFarmerFleet.getModelPower(machine.xmlFilename)
            if power ~= nil and (limit == nil or power > limit) then
                limit = power
            end
        end
    end
    return limit
end

-- A store model's power (hp) as it's bought, or nil if the store doesn't
-- say (or hasn't got it).
function TheContractorFarmerFleet.getModelPower(xmlFilename)
    local storeItem = xmlFilename ~= nil and g_storeManager ~= nil and g_storeManager:getItemByXMLFilename(xmlFilename) or
        nil
    if storeItem == nil then
        return nil
    end
    local courtesy = TheContractorCourtesyVehicle
    if courtesy ~= nil and courtesy.getConfiguredPower ~= nil and courtesy.getDefaultConfigurations ~= nil then
        return courtesy.getConfiguredPower(storeItem, courtesy.getDefaultConfigurations(storeItem))
    end
    if StoreItemUtil ~= nil and StoreItemUtil.loadSpecsFromXML ~= nil then
        StoreItemUtil.loadSpecsFromXML(storeItem)
    end
    return storeItem.specs ~= nil and storeItem.specs.power or nil
end

local function hitchesToTractor(xmlFilename)
    for jointType in pairs(TheContractorFarmerFleet.getInputJointTypes(xmlFilename) or {}) do
        if TheContractorFarmerFleet.TRACTOR_JOINT_TYPES[jointType] then
            return true
        end
    end
    return false
end

-- Whether a model meets one requirement: (xmlFilename, specs).
TheContractorFarmerFleet.REQUIREMENT_CHECKS = {
    [REQUIREMENT.SPIKE] = function(xmlFilename, specs)
        return specs.dynamicMountAttacher ~= nil and specs.baleGrab == nil and specs.shovel == nil and
            specs.logGrab == nil and string.find(string.lower(xmlFilename or ""), "bale", 1, true) ~= nil
    end,
    [REQUIREMENT.TOWABLE] = function(xmlFilename, specs)
        for jointType in pairs(TheContractorFarmerFleet.getInputJointTypes(xmlFilename) or {}) do
            if TheContractorFarmerFleet.TOW_JOINT_TYPES[jointType] then
                return true
            end
        end
        return false
    end,
    [REQUIREMENT.HITCHES] = function(xmlFilename)
        return hitchesToTractor(xmlFilename)
    end,
    [REQUIREMENT.STANDALONE] = function(xmlFilename, specs)
        return hitchesToTractor(xmlFilename) and (TheContractorFarmerFleet.getSeedCapacity(xmlFilename) or 0) > 0
    end,
}

-- 226: requirements that depend on the farmer: (xmlFilename, farmer,
-- powerLimit). A model with no needed power in the store is pullable.
TheContractorFarmerFleet.FARMER_REQUIREMENT_CHECKS = {
    [REQUIREMENT.PULLABLE] = function(xmlFilename, farmer, powerLimit)
        local needed = TheContractorFarmerFleet.getNeededPower(xmlFilename)
        return powerLimit == nil or needed == nil or needed <= powerLimit
    end,
    [REQUIREMENT.TAKES_HERD] = function(xmlFilename, farmer)
        local herdTypes = TheContractorFarmerFleet.getHerdTypes(farmer)
        if next(herdTypes) == nil then
            return true
        end
        local slots = TheContractorFarmerFleet.getAnimalSlots(xmlFilename)
        for typeName in pairs(herdTypes) do
            if (slots[typeName] or 0) > 0 then
                return true
            end
        end
        return false
    end,
}

-- Whether a model (its file and its type's specializations) meets every
-- requirement of the role's manifest that doesn't depend on a farmer.
function TheContractorFarmerFleet.meetsManifest(role, xmlFilename, specs)
    for _, requirement in ipairs(TheContractorFarmerFleet.MANIFEST[role] or {}) do
        local check = TheContractorFarmerFleet.REQUIREMENT_CHECKS[requirement]
        if check ~= nil and (specs == nil or not check(xmlFilename, specs)) then
            return false
        end
    end
    return true
end

-- 226: whether a model meets the role's requirements for this farmer
-- (FARMER_REQUIREMENT_CHECKS). powerLimit: getPowerLimit(farmer)'s, if the
-- caller has it already.
function TheContractorFarmerFleet.meetsFarmerManifest(role, xmlFilename, farmer, powerLimit)
    if farmer == nil then
        return true
    end
    if powerLimit == nil then
        powerLimit = TheContractorFarmerFleet.getPowerLimit(farmer)
    end
    for _, requirement in ipairs(TheContractorFarmerFleet.MANIFEST[role] or {}) do
        local check = TheContractorFarmerFleet.FARMER_REQUIREMENT_CHECKS[requirement]
        if check ~= nil and not check(xmlFilename, farmer, powerLimit) then
            return false
        end
    end
    return true
end

local function isCandidateItem(storeItem)
    if storeItem.bundleInfo ~= nil or storeItem.showInStore == false or storeItem.xmlFilename == nil then
        return false
    end
    if StoreSpecies ~= nil and storeItem.species ~= nil and storeItem.species ~= StoreSpecies.VEHICLE then
        return false
    end
    if g_storeManager.getIsItemUnlocked ~= nil and not g_storeManager:getIsItemUnlocked(storeItem) then
        return false
    end
    return true
end

local function getSpecs(xmlFilename)
    if g_vehicleTypeManager == nil then
        return nil
    end
    local vehicleType = g_vehicleTypeManager:getObjectTypeFromXML(xmlFilename)
    return vehicleType ~= nil and vehicleType.specializationsByName or nil
end

-- 251: a model's type's specializations by name, or nil.
function TheContractorFarmerFleet.getModelSpecs(xmlFilename)
    return getSpecs(xmlFilename)
end

local function getBrandName(storeItem)
    if storeItem == nil or g_brandManager == nil or storeItem.brandIndex == nil then
        return ""
    end
    local brand = g_brandManager:getBrandByIndex(storeItem.brandIndex)
    return brand ~= nil and brand.title or ""
end

local function toModel(storeItem)
    -- price: the store's base price (no configurations), for the auction's
    -- price bands (TCAuctionLayout.getModelWeights). nil if the store has none.
    return { xmlFilename = storeItem.xmlFilename, categoryName = storeItem.categoryName,
        name = storeItem.name or storeItem.xmlFilename, brand = getBrandName(storeItem),
        price = type(storeItem.price) == "number" and storeItem.price or nil }
end

-- The store items the shop offers with this one (its combinations).
local function getCombinationItems(storeItem)
    if StoreItemUtil ~= nil and StoreItemUtil.loadSpecsFromXML ~= nil then
        StoreItemUtil.loadSpecsFromXML(storeItem)
    end
    local combinations = storeItem.specs ~= nil and storeItem.specs.combinations or nil
    local items = {}
    if combinations == nil or g_storeManager.getItemsByCombinationData == nil then
        return items
    end
    local seen = {}
    for _, combination in ipairs(combinations) do
        for _, found in ipairs(g_storeManager:getItemsByCombinationData(combination) or {}) do
            local item = found.storeItem
            if item ~= nil and not seen[item] then
                seen[item] = true
                table.insert(items, item)
            end
        end
    end
    return items
end

-- What may go on a parent: the attachment role's items among its
-- combinations, a header's narrowed to grain headers when there are any.
local function getAttachmentModels(parentItem, role)
    local models, preferred = {}, {}
    for _, item in ipairs(getCombinationItems(parentItem)) do
        local specs = isCandidateItem(item) and getSpecs(item.xmlFilename) or nil
        if specs ~= nil and TheContractorFarmerFleet.getAttachmentRoleForItem(item.xmlFilename, specs) == role and
                TheContractorFarmerFleet.meetsManifest(role, item.xmlFilename, specs) then
            table.insert(models, toModel(item))
            if role == ROLE.HEADER and item.categoryName == TheContractorFarmerFleet.GRAIN_HEADER_CATEGORY then
                table.insert(preferred, toModel(item))
            end
        end
    end
    return #preferred > 0 and preferred or models
end

-- 251: every header the shop offers with a combine, whatever it cuts (a
-- fleet's own are grain headers): their xml files.
function TheContractorFarmerFleet.getHeaderChoices(combineXml)
    local storeItem = g_storeManager ~= nil and g_storeManager:getItemByXMLFilename(combineXml) or nil
    local result = {}
    for _, item in ipairs(storeItem ~= nil and getCombinationItems(storeItem) or {}) do
        local specs = isCandidateItem(item) and getSpecs(item.xmlFilename) or nil
        if specs ~= nil and
                TheContractorFarmerFleet.getAttachmentRoleForItem(item.xmlFilename, specs) == ROLE.HEADER then
            table.insert(result, item.xmlFilename)
        end
    end
    return result
end

-- 251: every seeder in the store a farmer's own tractor could take, planters
-- and the rest that no fleet's drill is: their xml files.
function TheContractorFarmerFleet.getSeederChoices()
    local result = {}
    for _, item in ipairs(g_storeManager ~= nil and g_storeManager:getItems() or {}) do
        local specs = isCandidateItem(item) and getSpecs(item.xmlFilename) or nil
        if specs ~= nil and specs.sowingMachine ~= nil and specs.drivable == nil and
                TheContractorFarmerFleet.meetsManifest(ROLE.SEED_DRILL, item.xmlFilename, specs) then
            table.insert(result, item.xmlFilename)
        end
    end
    return result
end

local catalogCache = nil

-- The store's models by role, and what fits each machine with an attachment:
-- { byRole = { [role] = { model, ... } }, attachments = { [parentXml] =
-- { model, ... } } }, only those that meet their role's manifest. Built once
-- per session.
function TheContractorFarmerFleet.buildCatalog()
    if catalogCache ~= nil then
        return catalogCache
    end
    local catalog = { byRole = {}, attachments = {} }
    for _, role in ipairs(TheContractorFarmerFleet.ROLE_ORDER) do
        catalog.byRole[role] = {}
    end
    if g_storeManager == nil then
        return catalog
    end
    for _, storeItem in ipairs(g_storeManager:getItems()) do
        if isCandidateItem(storeItem) then
            local specs = getSpecs(storeItem.xmlFilename)
            local role = TheContractorFarmerFleet.getRoleForItem(storeItem.categoryName, specs,
                storeItem.xmlFilename)
            if role ~= nil and TheContractorFarmerFleet.meetsManifest(role, storeItem.xmlFilename, specs) then
                table.insert(catalog.byRole[role], toModel(storeItem))
                local attachmentRole = TheContractorFarmerFleet.ATTACHMENT_ROLE[role]
                if attachmentRole ~= nil then
                    catalog.attachments[storeItem.xmlFilename] = getAttachmentModels(storeItem, attachmentRole)
                end
            end
        end
    end
    for _, models in pairs(catalog.byRole) do
        table.sort(models, function(a, b)
            return a.xmlFilename < b.xmlFilename
        end)
    end
    local counts = {}
    for _, role in ipairs(TheContractorFarmerFleet.ROLE_ORDER) do
        if role ~= ROLE.HEADER and role ~= ROLE.BALE_FORK then
            table.insert(counts, string.format("%s %d", role, #catalog.byRole[role]))
        end
    end
    TCLog.info("TheContractor: farmer fleet models: %s", table.concat(counts, ", "))
    catalogCache = catalog
    return catalog
end

-- Every load (the store can change between sessions).
function TheContractorFarmerFleet.clearCatalog()
    catalogCache = nil
    modelFileCache = {}
    TheContractorFarmerFleet.scaleTimer = nil
end

local function pickFrom(list, random)
    if #list == 0 then
        return nil
    end
    return list[math.floor(random() * #list) + 1] or list[#list]
end

-- The models a role standing alone can be. A machine that takes an
-- attachment is one with something that fits, when there are any. 226:
-- with a farmer, only those that meet the role's manifest for them
-- (meetsFarmerManifest); an auction's lots (135) have none.
function TheContractorFarmerFleet.getRoleModels(catalog, role, farmer)
    local models = catalog.byRole[role] or {}
    if farmer ~= nil then
        local powerLimit = TheContractorFarmerFleet.getPowerLimit(farmer)
        local allowed = {}
        for _, model in ipairs(models) do
            if TheContractorFarmerFleet.meetsFarmerManifest(role, model.xmlFilename, farmer, powerLimit) then
                table.insert(allowed, model)
            end
        end
        models = allowed
    end
    if TheContractorFarmerFleet.ATTACHMENT_ROLE[role] ~= nil then
        local fitted = {}
        for _, model in ipairs(models) do
            if #(catalog.attachments[model.xmlFilename] or {}) > 0 then
                table.insert(fitted, model)
            end
        end
        if #fitted > 0 then
            models = fitted
        end
    end
    return models
end

-- A model for a role standing alone (for a farmer: one that meets the
-- manifest for them and, 249, a large tractor that suits the scale), or nil.
function TheContractorFarmerFleet.pickModel(catalog, role, random, farmer)
    local models = TheContractorFarmerFleet.getRoleModels(catalog, role, farmer)
    if farmer ~= nil and role == ROLE.LARGE_TRACTOR then
        models = TheContractorFarmerFleet.limitPower(models, TheContractorFarmerFleet.getScaleTractors().maxLargePower)
    end
    return pickFrom(models, random)
end

-- The farming scale (249) ------------------------------------------------------------------

function TheContractorFarmerFleet.getScale()
    if TheContractorStaff ~= nil and TheContractorStaff.getFarmingScale ~= nil then
        return TheContractorStaff.getFarmingScale()
    end
    return "mixed"
end

-- The setting's SCALE_TRACTORS entry.
function TheContractorFarmerFleet.getScaleTractors()
    local all = TheContractorFarmerFleet.SCALE_TRACTORS
    return all[TheContractorFarmerFleet.getScale()] or all.mixed
end

-- The models of at most maxPower (nil: all of them). One whose power the
-- store doesn't give is allowed. With none, the least powerful there is.
function TheContractorFarmerFleet.limitPower(models, maxPower)
    if maxPower == nil then
        return models
    end
    local allowed, least, leastPower = {}, nil, nil
    for _, model in ipairs(models) do
        local power = TheContractorFarmerFleet.getModelPower(model.xmlFilename)
        if power == nil or power <= maxPower then
            table.insert(allowed, model)
        elseif leastPower == nil or power < leastPower then
            least, leastPower = model, power
        end
    end
    if #allowed == 0 and least ~= nil then
        return { least }
    end
    return allowed
end

-- A tractor for a repair arrival that's no farmer's own (a repair zone's,
-- 100, or a field breakdown's, 101), from the models it could be: a size by
-- the scale's weights, among those the models have, then one of that size
-- the scale allows. A size that never comes is still picked when there's no
-- other (a zone's filter wins). Models that aren't tractors (a harvester
-- zone's) are picked evenly. nil with no models.
function TheContractorFarmerFleet.pickArrivalTractor(models, random)
    local F = TheContractorFarmerFleet
    local bySize = {}
    for _, model in ipairs(models) do
        local role = F.TRACTOR_ROLES[model.categoryName]
        if role == nil then
            return pickFrom(models, random)
        end
        bySize[role] = bySize[role] or {}
        table.insert(bySize[role], model)
    end
    local scale = F.getScaleTractors()
    local sizes, total = {}, 0
    for _, role in ipairs({ ROLE.SMALL_TRACTOR, ROLE.MEDIUM_TRACTOR, ROLE.LARGE_TRACTOR }) do
        if bySize[role] ~= nil then
            table.insert(sizes, role)
            total = total + scale.arrivals[role]
        end
    end
    local picked = sizes[#sizes]
    if total > 0 then
        local roll = random() * total
        for _, role in ipairs(sizes) do
            local weight = scale.arrivals[role]
            if weight > 0 then
                picked = role
                if roll < weight then
                    break
                end
                roll = roll - weight
            end
        end
    end
    local candidates = bySize[picked] or {}
    if picked == ROLE.LARGE_TRACTOR then
        candidates = F.limitPower(candidates, scale.maxLargePower)
    end
    return pickFrom(candidates, random)
end

-- Server: the settings may have changed (TCSettingsEvent). The fleets
-- follow a new scale once it's been left alone for SCALE_DELAY (update).
function TheContractorFarmerFleet.onSettingsChanged()
    local farmers = g_currentMission.TheContractor.Farmers
    if farmers == nil or farmers.fleetScale == nil then
        -- No fleets yet: setUp makes them to the scale it finds.
        return
    end
    TheContractorFarmerFleet.scaleTimer = farmers.fleetScale ~= TheContractorFarmerFleet.getScale() and
        TheContractorFarmerFleet.SCALE_DELAY or nil
end

function TheContractorFarmerFleet.update(dt)
    local F = TheContractorFarmerFleet
    if F.scaleTimer == nil then
        return
    end
    F.scaleTimer = F.scaleTimer - dt
    if F.scaleTimer > 0 then
        return
    end
    F.scaleTimer = nil
    local count = F.ensureAll()
    TCLog.info("TheContractor: farmers' tractors now follow %s farming: %d machine(s) added or changed", F.getScale(),
        count)
    g_currentMission.TheContractor.Farmers:onFleetChanged()
end

function TheContractorFarmerFleet.pickAttachmentModel(catalog, parentXml, random)
    return pickFrom(catalog.attachments[parentXml] or {}, random)
end

-- The recipe ------------------------------------------------------------------------------

-- The ids of the farmers who get a large tractor: the scale's top
-- largeShare by acres (rounded up, ties by id) who are over its
-- largeMinAcres. A set.
function TheContractorFarmerFleet.getLargeTractorFarmerIds(farmers, land)
    local scale = TheContractorFarmerFleet.getScaleTractors()
    local ranked = {}
    for _, farmer in ipairs(farmers) do
        table.insert(ranked, { id = farmer.id, acres = TheContractorFarmers.getAcres(farmer, land) })
    end
    table.sort(ranked, function(a, b)
        if a.acres ~= b.acres then
            return a.acres > b.acres
        end
        return a.id < b.id
    end)
    local ids = {}
    local count = math.ceil(#ranked * scale.largeShare)
    for i = 1, math.min(count, #ranked) do
        if ranked[i].acres > scale.largeMinAcres then
            ids[ranked[i].id] = true
        end
    end
    return ids
end

-- How many of each role standing alone a farmer should have: role -> count.
-- A second small tractor is rolled only when there's no small one yet, so
-- it's rolled once. 226: likewise the plough, rolled only while the farmer
-- has no tillage kit at all. 249: a second medium tractor goes by one roll
-- kept on the farmer, so moving up a scale brings it to those the new share
-- takes in and nothing's rolled twice. hasGrass: a field of theirs has grass.
function TheContractorFarmerFleet.getWantedCounts(farmer, isLarge, random, hasGrass)
    local F = TheContractorFarmerFleet
    local scale = F.getScaleTractors()
    local smallCount = #F.getMachinesByRole(farmer, ROLE.SMALL_TRACTOR)
    if smallCount == 0 then
        smallCount = random() < scale.secondSmallShare and 2 or 1
    end
    farmer.mediumRoll = farmer.mediumRoll or random()
    -- 251: likewise a weeder and a roller.
    farmer.weederRoll = farmer.weederRoll or random()
    farmer.rollerRoll = farmer.rollerRoll or random()
    local ploughCount = #F.getMachinesByRole(farmer, ROLE.PLOUGH)
    if ploughCount == 0 and #F.getMachinesByRole(farmer, ROLE.CULTIVATOR) == 0 and
            #F.getMachinesByRole(farmer, ROLE.SEED_DRILL) == 0 then
        ploughCount = random() < F.PLOUGH_SHARE and 1 or 0
    end
    local wanted = {
        [ROLE.SMALL_TRACTOR] = smallCount,
        [ROLE.MEDIUM_TRACTOR] = farmer.mediumRoll < scale.secondMediumShare and 2 or 1,
        [ROLE.LARGE_TRACTOR] = isLarge and 1 or 0,
        [ROLE.COMBINE] = 1,
        [ROLE.TRAILER] = 1,
        [ROLE.TELEHANDLER] = farmer.yardFarmlandId ~= nil and 1 or 0,
        [ROLE.CULTIVATOR] = 1,
        [ROLE.SEED_DRILL] = 1,
        [ROLE.PLOUGH] = ploughCount,
        [ROLE.SPRAYER] = 1,
        [ROLE.SPREADER] = 1,
        [ROLE.WEEDER] = farmer.weederRoll < F.WEEDER_SHARE and 1 or 0,
        [ROLE.ROLLER] = farmer.rollerRoll < F.ROLLER_SHARE and 1 or 0,
        [ROLE.LIVESTOCK_TRAILER] = next(F.getHerdTypes(farmer)) ~= nil and 1 or 0,
    }
    for _, role in ipairs(F.GRASS_ROLES) do
        wanted[role] = hasGrass and 1 or 0
    end
    return wanted
end

-- 226, server: the ids of the farmers with grass (181's isGrass, a map's
-- alfalfa and clover too) on a field of theirs, a set. Each field read
-- afresh (TCPrecisionFarming.updateFieldState).
function TheContractorFarmerFleet.getGrassFarmerIds(farmers)
    local byFarmland = {}
    for _, farmer in ipairs(farmers) do
        for _, farmlandId in ipairs(farmer.farmlandIds or {}) do
            byFarmland[farmlandId] = farmer.id
        end
    end
    local ids = {}
    local isGrass = TheContractorJobGeneration ~= nil and TheContractorJobGeneration.isGrass or nil
    if isGrass == nil or g_fieldManager == nil then
        return ids
    end
    for _, field in ipairs(g_fieldManager:getFields() or {}) do
        local farmland = field.getFarmland ~= nil and field:getFarmland() or nil
        local farmerId = farmland ~= nil and byFarmland[farmland:getId()] or nil
        if farmerId ~= nil and not ids[farmerId] then
            if TCPrecisionFarming ~= nil and TCPrecisionFarming.updateFieldState ~= nil then
                TCPrecisionFarming.updateFieldState(field)
            end
            local fieldState = field.getFieldState ~= nil and field:getFieldState() or nil
            if fieldState ~= nil and fieldState.fruitTypeIndex ~= nil and isGrass(fieldState.fruitTypeIndex) then
                ids[farmerId] = true
            end
        end
    end
    return ids
end

-- 116's machines had no role: one from their store category (a tractor
-- whose model's gone counts as medium). Returns how many got one.
function TheContractorFarmerFleet.assignOldRoles(farmer)
    local count = 0
    for _, machine in ipairs(farmer.machines or {}) do
        if machine.role == nil then
            local storeItem = g_storeManager ~= nil and g_storeManager:getItemByXMLFilename(machine.xmlFilename) or nil
            local category = storeItem ~= nil and storeItem.categoryName or nil
            machine.role = TheContractorFarmerFleet.TRACTOR_ROLES[category] or ROLE.MEDIUM_TRACTOR
            count = count + 1
        end
    end
    return count
end

local function nextMachineId(farmer)
    local id = 0
    for _, machine in ipairs(farmer.machines) do
        id = math.max(id, machine.id or 0)
    end
    return id + 1
end

-- 229: its hours and age come from ensureFleet's ensureAge.
local function addMachine(farmer, role, model, random, attachedTo)
    local machine = {
        id = nextMachineId(farmer),
        role = role,
        attachedTo = attachedTo,
        xmlFilename = model.xmlFilename,
        seed = TheContractorRepairContracts.rollSeed(random),
        fitted = {},
    }
    table.insert(farmer.machines, machine)
    return machine
end

-- 125: each machine whose model fails its role's manifest becomes one that
-- meets it, under the same id, as 122's edit makes it (a new seed, no age,
-- nothing fitted; a machine whose attachment no longer fits gets one that
-- does). Left as it is: a machine that's out (isOut(farmer, machine), until
-- next time), one whose model the store hasn't got (a mod that may come
-- back; it can't come out meanwhile), and one with nothing to become.
-- Returns how many were changed.
function TheContractorFarmerFleet.enforceManifest(farmer, catalog, random, isOut)
    local F = TheContractorFarmerFleet
    local changed = 0
    for _, machine in ipairs(farmer.machines or {}) do
        local storeItem = g_storeManager:getItemByXMLFilename(machine.xmlFilename)
        local specs = storeItem ~= nil and getSpecs(machine.xmlFilename) or nil
        local meets = specs ~= nil and F.meetsManifest(machine.role, machine.xmlFilename, specs) and
            F.meetsFarmerManifest(machine.role, machine.xmlFilename, farmer)
        if specs ~= nil and not meets and (isOut == nil or not isOut(farmer, machine)) then
            local model
            if machine.attachedTo ~= nil then
                local parent = F.getMachine(farmer, machine.attachedTo)
                model = parent ~= nil and F.pickAttachmentModel(catalog, parent.xmlFilename, random) or nil
            else
                model = F.pickModel(catalog, machine.role, random, farmer)
            end
            if model ~= nil then
                TCLog.info("TheContractor: farmer #%d's %s (machine %d) doesn't meet the manifest: %s -> %s",
                    farmer.id, tostring(machine.role), machine.id, machine.xmlFilename, model.xmlFilename)
                if machine.attachedTo ~= nil then
                    F.renew(machine, model.xmlFilename, random)
                else
                    F.applyEdit(farmer, machine, model.xmlFilename, catalog, random)
                end
                -- 229: no longer the model a player chose.
                machine.edited = nil
                changed = changed + 1
            end
        end
    end
    return changed
end

-- 249: each large tractor too big for the scale becomes one that suits it,
-- under the same id, as 122's edit makes it: a model within the power
-- limit, or a medium tractor where nobody has a large one. Left as it is: a
-- model a player chose, a machine that's out (until next time) and a model
-- the store hasn't got. Its hours are the caller's to give (ensureAge).
-- Returns how many were changed.
function TheContractorFarmerFleet.fitScale(farmer, catalog, random, isOut)
    local F = TheContractorFarmerFleet
    local scale = F.getScaleTractors()
    local changed = 0
    for _, machine in ipairs(F.getMachinesByRole(farmer, ROLE.LARGE_TRACTOR)) do
        if not machine.edited and g_storeManager:getItemByXMLFilename(machine.xmlFilename) ~= nil and
                (isOut == nil or not isOut(farmer, machine)) then
            local role, model = machine.role, nil
            if scale.largeShare <= 0 then
                role = ROLE.MEDIUM_TRACTOR
                model = F.pickModel(catalog, role, random, farmer)
            else
                local power = F.getModelPower(machine.xmlFilename)
                if scale.maxLargePower ~= nil and power ~= nil and power > scale.maxLargePower then
                    model = F.pickModel(catalog, role, random, farmer)
                end
            end
            if model ~= nil and model.xmlFilename ~= machine.xmlFilename then
                TCLog.info("TheContractor: farmer #%d's %s (machine %d) is too big for %s farming: %s -> %s (%s)",
                    farmer.id, tostring(machine.role), machine.id, F.getScale(), machine.xmlFilename, model.xmlFilename,
                    role)
                machine.role = role
                F.applyEdit(farmer, machine, model.xmlFilename, catalog, random)
                changed = changed + 1
            end
        end
    end
    return changed
end

-- Brings one farmer's fleet up to the recipe and the manifest, adding only
-- what's missing, and gives every machine hours and an age (229's
-- ensureAge). hasGrass (226): a field of theirs has grass. Returns how many
-- machines were added or changed.
function TheContractorFarmerFleet.ensureFleet(farmer, catalog, isLarge, acres, random, isOut, hasGrass)
    farmer.machines = farmer.machines or {}
    TheContractorFarmerFleet.assignOldRoles(farmer)
    -- 249: first, as an implement's held to the medium tractors' power.
    local changed = TheContractorFarmerFleet.fitScale(farmer, catalog, random, isOut)
    changed = changed + TheContractorFarmerFleet.enforceManifest(farmer, catalog, random, isOut)
    local added = 0
    local wanted = TheContractorFarmerFleet.getWantedCounts(farmer, isLarge, random, hasGrass)
    -- ROLE_ORDER has the tractors first, so the medium tractor an
    -- implement's held to (226) is there before it.
    for _, role in ipairs(TheContractorFarmerFleet.ROLE_ORDER) do
        local count = wanted[role]
        if count ~= nil then
            for _ = #TheContractorFarmerFleet.getMachinesByRole(farmer, role) + 1, count do
                local model = TheContractorFarmerFleet.pickModel(catalog, role, random, farmer)
                if model == nil then
                    break
                end
                addMachine(farmer, role, model, random)
                added = added + 1
            end
        end
    end
    -- Each machine that takes one without one: an attachment that fits it.
    for _, machine in ipairs(TheContractorFarmerFleet.copy(farmer.machines)) do
        local attachmentRole = TheContractorFarmerFleet.ATTACHMENT_ROLE[machine.role]
        if attachmentRole ~= nil and TheContractorFarmerFleet.getAttachment(farmer, machine) == nil then
            local model = TheContractorFarmerFleet.pickAttachmentModel(catalog, machine.xmlFilename, random)
            if model ~= nil then
                addMachine(farmer, attachmentRole, model, random, machine.id)
                added = added + 1
            end
        end
    end
    -- 229: hours and an age for the new ones, the renewed and the old (not
    -- counted: an old one's are rolled at setup, before anyone's joined).
    local aged = 0
    for _, machine in ipairs(farmer.machines) do
        if TheContractorFarmerFleet.ensureAge(machine, acres, random) then
            aged = aged + 1
        end
    end
    if aged > 0 then
        TCLog.info("TheContractor: farmer #%d: %d machine(s) given hours and an age", farmer.id, aged)
    end
    return added + changed
end

function TheContractorFarmerFleet.copy(list)
    local result = {}
    for i, value in ipairs(list) do
        result[i] = value
    end
    return result
end

-- Every farmer's fleet up to the recipe and the manifest, given the land
-- (getLand's map); isOut as enforceManifest's, optional; grassIds (226):
-- getGrassFarmerIds' set, optional. Returns how many machines were added or
-- changed, and the farmers whose fleet changed.
function TheContractorFarmerFleet.ensureFleets(farmers, land, catalog, random, isOut, grassIds)
    local largeIds = TheContractorFarmerFleet.getLargeTractorFarmerIds(farmers, land)
    local added, changed = 0, {}
    for _, farmer in ipairs(farmers) do
        local count = TheContractorFarmerFleet.ensureFleet(farmer, catalog, largeIds[farmer.id] == true,
            TheContractorFarmers.getAcres(farmer, land), random, isOut, grassIds ~= nil and grassIds[farmer.id] == true)
        if count > 0 then
            TCLog.info("TheContractor: farmer #%d (%s) has %d new or changed machine(s), %d in all", farmer.id,
                farmer.name, count, #farmer.machines)
            table.insert(changed, farmer)
        end
        added = added + count
    end
    return added, changed
end

-- Server: everyone's fleet on the live map. 122: clients are told of each
-- fleet that grew or changed (125's manifest).
function TheContractorFarmerFleet.ensureAll()
    local tc = g_currentMission.TheContractor
    if tc.Farmers == nil or not tc.Farmers:hasGenerated() or not g_currentMission:getIsServer() then
        return 0
    end
    local farmers = tc.Farmers:getFarmers()
    tc.Farmers.fleetScale = TheContractorFarmerFleet.getScale()
    -- 253: the herds as the yards are held now.
    if TheContractorYardHerds ~= nil then
        TheContractorYardHerds.plan = nil
    end
    local added, changed = TheContractorFarmerFleet.ensureFleets(farmers,
        TheContractorFarmers.getLand(), TheContractorFarmerFleet.buildCatalog(), math.random,
        TheContractorFarmerFleet.isAnyOut, TheContractorFarmerFleet.getGrassFarmerIds(farmers))
    if g_server ~= nil then
        for _, farmer in ipairs(changed) do
            g_server:broadcastEvent(TCFarmerFleetEvent.new(farmer))
        end
    end
    return added
end

-- Server: a farmer's machine is out (RepairContracts:createOffer and
-- createFavourOffer). 229: every machine has hours of ours from setup, so
-- ADS's are kept only by one that somehow has none.
function TheContractorFarmerFleet.onOffered(job, quote)
    local workshop = job.workshop
    if workshop == nil or workshop.machineId == nil then
        return
    end
    local farmer = g_currentMission.TheContractor.Farmers:getPerson(workshop.farmerId)
    local machine = TheContractorFarmerFleet.getMachine(farmer, workshop.machineId)
    if machine ~= nil and machine.hours == nil and quote.operatingHours ~= nil then
        machine.hours = quote.operatingHours
    end
end

-- Spawning with an attachment (server) ----------------------------------------------------

local function getSize(xmlFilename)
    local storeItem = g_storeManager:getItemByXMLFilename(xmlFilename)
    local size = StoreItemUtil.getSizeValues(xmlFilename, "vehicle", storeItem ~= nil and storeItem.rotation or 0, {})
    return {
        width = size.width or 3,
        length = size.length or 3,
        height = size.height or TCParking.DEFAULT_HEIGHT,
        widthOffset = size.widthOffset or 0,
        lengthOffset = size.lengthOffset or 0,
    }
end

-- 124: a model as 100's queue places it ({ xmlFilename, name, width,
-- length, height, widthOffset, lengthOffset }), for any store vehicle,
-- ADS or not; nil if the store hasn't got it.
function TheContractorFarmerFleet.getSizeModel(xmlFilename)
    local storeItem = xmlFilename ~= nil and g_storeManager:getItemByXMLFilename(xmlFilename) or nil
    if storeItem == nil then
        return nil
    end
    local model = getSize(xmlFilename)
    model.xmlFilename = xmlFilename
    model.name = storeItem.name or xmlFilename
    model.categoryName = storeItem.categoryName
    return model
end

-- What an arrival needs to bring a machine's attachment along:
-- { machineId, xmlFilename, width, length, height }, or nil.
function TheContractorFarmerFleet.getAttachmentArrival(farmer, machine)
    local attachment = TheContractorFarmerFleet.getAttachment(farmer, machine)
    if attachment == nil or g_storeManager:getItemByXMLFilename(attachment.xmlFilename) == nil then
        return nil
    end
    local size = getSize(attachment.xmlFilename)
    return { machineId = attachment.id, xmlFilename = attachment.xmlFilename, width = size.width,
        length = size.length, height = size.height }
end

-- The ground a machine and its attachment (in front, where a header or a
-- fork goes) take together, as a model: the machine's model with its
-- size grown and its centre moved forward. Just the model without one.
function TheContractorFarmerFleet.getFootprint(model, attachment)
    if attachment == nil then
        return model
    end
    local footprint = {}
    for key, value in pairs(model) do
        footprint[key] = value
    end
    footprint.width = math.max(model.width, attachment.width)
    footprint.length = model.length + attachment.length
    footprint.height = math.max(model.height or 0, attachment.height or 0)
    footprint.lengthOffset = (model.lengthOffset or 0) + attachment.length * 0.5
    footprint.machineModel = model
    return footprint
end

-- Editing (122) -------------------------------------------------------------------------------

-- Why an edit is refused (the end of its tc_fleet_refused_ key).
TheContractorFarmerFleet.EDIT_PROBLEM = {
    NO_COMPANY = "noCompany",
    NOT_FARMER = "notFarmer",
    NO_MACHINE = "noMachine",
    BAD_MODEL = "badModel",
    OUT = "machineOut",
}
local EDIT_PROBLEM = TheContractorFarmerFleet.EDIT_PROBLEM

-- The models a machine may become, by brand then name: its role's
-- (getRoleModels), or for an attachment what fits the machine it goes on.
function TheContractorFarmerFleet.getModelChoices(catalog, farmer, machine)
    local models
    if machine.attachedTo ~= nil then
        local parent = TheContractorFarmerFleet.getMachine(farmer, machine.attachedTo)
        models = parent ~= nil and catalog.attachments[parent.xmlFilename] or {}
    else
        models = TheContractorFarmerFleet.getRoleModels(catalog, machine.role, farmer)
    end
    local sorted = TheContractorFarmerFleet.copy(models)
    table.sort(sorted, function(a, b)
        if (a.brand or "") ~= (b.brand or "") then
            return (a.brand or "") < (b.brand or "")
        end
        if a.name ~= b.name then
            return a.name < b.name
        end
        return a.xmlFilename < b.xmlFilename
    end)
    return sorted
end

local function hasModel(models, xmlFilename)
    for _, model in ipairs(models or {}) do
        if model.xmlFilename == xmlFilename then
            return true
        end
    end
    return false
end

-- Server: whether a machine, the one it goes on or its attachment is out
-- (isMachineOut): they travel together.
function TheContractorFarmerFleet.isAnyOut(farmer, machine)
    local F = TheContractorFarmerFleet
    if F.isMachineOut(farmer.id, machine.id) then
        return true
    end
    if machine.attachedTo ~= nil and F.isMachineOut(farmer.id, machine.attachedTo) then
        return true
    end
    local attachment = F.getAttachment(farmer, machine)
    return attachment ~= nil and F.isMachineOut(farmer.id, attachment.id)
end

-- 228, server: the ids of a farmer's machines that are out (isAnyOut, so a
-- machine and its attachment go together), sorted, for the fleet dialog's
-- chips (TCFarmerFleetStatusEvent).
function TheContractorFarmerFleet.getOutMachineIds(farmer)
    local ids = {}
    for _, machine in ipairs(farmer ~= nil and farmer.machines or {}) do
        if TheContractorFarmerFleet.isAnyOut(farmer, machine) then
            table.insert(ids, machine.id)
        end
    end
    table.sort(ids)
    return ids
end

-- Server: why a farm can't make a person's machine this model
-- (EDIT_PROBLEM), or nil.
function TheContractorFarmerFleet.getEditProblem(farmId, person, machineId, xmlFilename, catalog)
    local company = g_currentMission.TheContractor.Company
    if company == nil or not company:hasCompany(farmId) then
        return EDIT_PROBLEM.NO_COMPANY
    end
    if person == nil or person.isOfficial then
        return EDIT_PROBLEM.NOT_FARMER
    end
    local machine = TheContractorFarmerFleet.getMachine(person, machineId)
    if machine == nil then
        return EDIT_PROBLEM.NO_MACHINE
    end
    if not hasModel(TheContractorFarmerFleet.getModelChoices(catalog, person, machine), xmlFilename) then
        return EDIT_PROBLEM.BAD_MODEL
    end
    if TheContractorFarmerFleet.isAnyOut(person, machine) then
        return EDIT_PROBLEM.OUT
    end
    return nil
end

-- A machine made new as this model: a new seed, no hours or age (229: the
-- caller gives it some, ensureAge or rollReplacement) and nothing fitted.
-- Its id stays.
function TheContractorFarmerFleet.renew(machine, xmlFilename, random)
    machine.xmlFilename = xmlFilename
    machine.seed = TheContractorRepairContracts.rollSeed(random)
    machine.hours = nil
    machine.ageMonths = nil
    machine.fitted = {}
end

-- The edit itself, checked already. A machine whose attachment no longer
-- fits gets one that does (121's pick), made new too. Returns that
-- attachment, or nil when it was kept.
function TheContractorFarmerFleet.applyEdit(farmer, machine, xmlFilename, catalog, random)
    local F = TheContractorFarmerFleet
    F.renew(machine, xmlFilename, random)
    local attachment = F.getAttachment(farmer, machine)
    if attachment == nil or hasModel(catalog.attachments[xmlFilename], attachment.xmlFilename) then
        return nil
    end
    local model = F.pickAttachmentModel(catalog, xmlFilename, random)
    if model == nil then
        TCLog.warning("TheContractor: nothing fits farmer #%d's %s (%s), so machine %d stays %s", farmer.id,
            tostring(machine.role), xmlFilename, attachment.id, attachment.xmlFilename)
        return nil
    end
    F.renew(attachment, model.xmlFilename, random)
    return attachment
end

-- Months passing (229) -------------------------------------------------------------------

-- A farmer replacing a machine: its own model again if a player chose it
-- (122's edit), else a new pick (the manifest's), the same model when
-- there's none. Same id and role, a new seed, nothing fitted, new or used
-- (rollReplacement); an attachment that no longer fits is refitted
-- (applyEdit) and comes new or used too, and a weaker medium tractor's
-- implements are changed (226). Returns whether it's new.
function TheContractorFarmerFleet.replaceMachine(farmer, machine, catalog, acres, random, isOut)
    local F = TheContractorFarmerFleet
    local xmlFilename = machine.xmlFilename
    if not machine.edited then
        local model
        if machine.attachedTo ~= nil then
            local parent = F.getMachine(farmer, machine.attachedTo)
            model = parent ~= nil and F.pickAttachmentModel(catalog, parent.xmlFilename, random) or nil
        else
            model = F.pickModel(catalog, machine.role, random, farmer)
        end
        xmlFilename = model ~= nil and model.xmlFilename or xmlFilename
    end
    local refitted = nil
    if machine.attachedTo ~= nil then
        F.renew(machine, xmlFilename, random)
    else
        refitted = F.applyEdit(farmer, machine, xmlFilename, catalog, random)
    end
    local isNew = F.rollReplacement(machine, acres, random)
    if refitted ~= nil then
        refitted.edited = nil
        F.rollReplacement(refitted, acres, random)
    end
    if machine.role == ROLE.MEDIUM_TRACTOR then
        F.enforceManifest(farmer, catalog, random, isOut)
    end
    for _, other in ipairs(farmer.machines) do
        F.ensureAge(other, acres, random)
    end
    return isNew
end

-- 272: a machine as it is, before it's replaced: { xmlFilename, hours,
-- ageMonths }.
function TheContractorFarmerFleet.getSnapshot(machine)
    return { xmlFilename = machine.xmlFilename, hours = machine.hours, ageMonths = machine.ageMonths }
end

-- A month gone by for one farmer's fleet (period: the month that's ended).
-- Every machine is a month older; one that works that month (worksIn) and
-- isn't out gains its hours (getMonthlyHours, times HOURS_VARIATION), as
-- one that's out gains the hours its vehicle runs (onVehicleGone). Then
-- each machine at its replacement point that isn't out (isOut, as
-- isAnyOut: a machine travels with its attachment) is replaced; one that's
-- out waits for a month it's home. Returns the replaced machines'
-- { machine, oldXmlFilename, old, isNew } (272: old is what it was,
-- getSnapshot's).
function TheContractorFarmerFleet.ageFleet(farmer, period, acres, catalog, random, isOut)
    local F = TheContractorFarmerFleet
    for _, machine in ipairs(farmer.machines or {}) do
        machine.ageMonths = (machine.ageMonths or 0) + 1
        if F.worksIn(machine.role, period) and (isOut == nil or not isOut(farmer, machine)) then
            machine.hours = (machine.hours or 0) +
                F.getMonthlyHours(machine.role, acres) * rollBetween(F.HOURS_VARIATION, random)
        end
    end
    local replaced = {}
    for _, machine in ipairs(F.copy(farmer.machines or {})) do
        if (machine.hours or 0) >= F.getReplaceHours(machine.role) and (isOut == nil or not isOut(farmer, machine)) then
            local oldXmlFilename, old = machine.xmlFilename, F.getSnapshot(machine)
            local isNew = F.replaceMachine(farmer, machine, catalog, acres, random, isOut)
            table.insert(replaced, { machine = machine, oldXmlFilename = oldXmlFilename, old = old,
                isNew = isNew })
        end
    end
    return replaced
end

-- The month that's just ended, given the one that's begun.
function TheContractorFarmerFleet.getEndedPeriod(period)
    return ((period or 1) - 2) % 12 + 1
end

-- 271: a farm may be asked to fetch a replaced machine from the shop, 272:
-- or to take the old one there.
local function noteReplaced(farmer, machine, old)
    local transport = g_currentMission.TheContractor.Transport
    if transport ~= nil then
        transport:onMachineReplaced(farmer, machine, old)
    end
end

-- Server: a month's gone by (TheContractorFarmers' PERIOD_CHANGED): every
-- fleet ages (ageFleet), and clients are sent every fleet (their hours).
function TheContractorFarmerFleet.onMonthPassed()
    local F = TheContractorFarmerFleet
    local tc = g_currentMission.TheContractor
    if tc.Farmers == nil or not tc.Farmers:hasGenerated() or not g_currentMission:getIsServer() then
        return
    end
    local period = F.getEndedPeriod(g_currentMission.environment.currentPeriod)
    local land = TheContractorFarmers.getLand()
    local catalog = F.buildCatalog()
    if tc.Transport ~= nil then
        tc.Transport:onMonthPassed()
    end
    for _, farmer in ipairs(tc.Farmers:getFarmers()) do
        local acres = TheContractorFarmers.getAcres(farmer, land)
        -- 249: one too big for the scale that was out when the rest changed.
        if F.fitScale(farmer, catalog, math.random, F.isAnyOut) > 0 then
            for _, machine in ipairs(farmer.machines) do
                F.ensureAge(machine, acres, math.random)
            end
        end
        local replaced = F.ageFleet(farmer, period, acres, catalog, math.random, F.isAnyOut)
        for _, entry in ipairs(replaced) do
            TCLog.info("TheContractor: farmer #%d replaced their %s (machine %d): %s -> %s, %s (%.1f h)", farmer.id,
                tostring(entry.machine.role), entry.machine.id, entry.oldXmlFilename, entry.machine.xmlFilename,
                entry.isNew and "new" or "used", entry.machine.hours)
            noteReplaced(farmer, entry.machine, entry.old)
        end
        tc.Farmers:onFleetChanged(farmer.id)
        if g_server ~= nil then
            g_server:broadcastEvent(TCFarmerFleetEvent.new(farmer))
        end
    end
end

-- Server: tcDebug fleetAge. A farmer's fleet aged by months, from this
-- month on, as each month's end does (replacing what reaches its point),
-- and clients told. Returns the replaced machines (ageFleet's).
function TheContractorFarmerFleet.ageByMonths(farmer, months)
    local F = TheContractorFarmerFleet
    local tc = g_currentMission.TheContractor
    local acres = TheContractorFarmers.getAcres(farmer, TheContractorFarmers.getLand())
    local catalog = F.buildCatalog()
    local current = g_currentMission.environment.currentPeriod or 1
    local replaced = {}
    for month = 1, months do
        local period = (current - 1 + month - 1) % 12 + 1
        for _, entry in ipairs(F.ageFleet(farmer, period, acres, catalog, math.random, F.isAnyOut)) do
            table.insert(replaced, entry)
            noteReplaced(farmer, entry.machine, entry.old)
        end
    end
    tc.Farmers:onFleetChanged(farmer.id)
    if g_server ~= nil then
        g_server:broadcastEvent(TCFarmerFleetEvent.new(farmer))
    end
    return replaced
end

-- Server: tcDebug fleetReplace. One machine replaced now, as at its
-- point; nil and why when it can't be.
function TheContractorFarmerFleet.forceReplace(farmer, machineId)
    local F = TheContractorFarmerFleet
    local machine = F.getMachine(farmer, machineId)
    if machine == nil then
        return nil, "noMachine"
    end
    if F.isAnyOut(farmer, machine) then
        return nil, "out"
    end
    local oldXmlFilename, old = machine.xmlFilename, F.getSnapshot(machine)
    local acres = TheContractorFarmers.getAcres(farmer, TheContractorFarmers.getLand())
    local isNew = F.replaceMachine(farmer, machine, F.buildCatalog(), acres, math.random, F.isAnyOut)
    noteReplaced(farmer, machine, old)
    g_currentMission.TheContractor.Farmers:onFleetChanged(farmer.id)
    if g_server ~= nil then
        g_server:broadcastEvent(TCFarmerFleetEvent.new(farmer))
    end
    return { machine = machine, oldXmlFilename = oldXmlFilename, isNew = isNew }
end

-- On the vehicle (229, server) -------------------------------------------------------------

-- A fleet machine's hours and age written onto its vehicle as it arrives
-- (RepairContracts' arrivals: a breakdown, a favour or a loan, and their
-- attachments). The hours are written as loading, which ADS lets through
-- (as 135's lots, TCADSUsedLots). A loan's vehicle is tagged, so the hours
-- it runs come home onto the record when it's deleted (onVehicleGone).
function TheContractorFarmerFleet.applyToVehicle(vehicle, farmerId, machineId, isLoan)
    local tc = g_currentMission.TheContractor
    local farmer = farmerId ~= nil and tc.Farmers ~= nil and tc.Farmers:getPerson(farmerId) or nil
    local machine = TheContractorFarmerFleet.getMachine(farmer, machineId)
    if vehicle == nil or machine == nil then
        return
    end
    if machine.hours ~= nil and vehicle.setOperatingTime ~= nil then
        vehicle:setOperatingTime(machine.hours * 3600000, true)
    end
    if machine.ageMonths ~= nil then
        vehicle.age = machine.ageMonths
    end
    if isLoan then
        vehicle.tcFleetMachine = { farmerId = farmerId, machineId = machineId,
            startMs = vehicle.getOperatingTime ~= nil and vehicle:getOperatingTime() or 0 }
    end
end

-- A tagged vehicle's hours since it arrived, onto its record, and the tag
-- gone. Returns the hours added.
function TheContractorFarmerFleet.onVehicleGone(vehicle)
    local tag = vehicle ~= nil and vehicle.tcFleetMachine or nil
    if tag == nil then
        return 0
    end
    vehicle.tcFleetMachine = nil
    local tc = g_currentMission.TheContractor
    local farmer = tc.Farmers ~= nil and tc.Farmers:getPerson(tag.farmerId) or nil
    local machine = TheContractorFarmerFleet.getMachine(farmer, tag.machineId)
    local nowMs = vehicle.getOperatingTime ~= nil and vehicle:getOperatingTime() or 0
    local hours = math.max(0, nowMs - tag.startMs) / 3600000
    if machine ~= nil and hours > 0 then
        machine.hours = (machine.hours or 0) + hours
    end
    return hours
end

-- Server: a farm's edit of a farmer's machine, applied and sent to every
-- client. The farm's told how it went (onEditResult, here and through
-- TCEditFarmerMachineEvent). Returns nil once applied (or when it's that
-- model already), or the EDIT_PROBLEM.
function TheContractorFarmerFleet.editMachine(farmId, personId, machineId, xmlFilename)
    local F = TheContractorFarmerFleet
    local farmers = g_currentMission.TheContractor.Farmers
    local person = farmers:getPerson(personId)
    local catalog = F.buildCatalog()
    local problem = F.getEditProblem(farmId, person, machineId, xmlFilename, catalog)
    local repickedId = nil
    if problem ~= nil then
        TCLog.warning("TheContractor: farm %d's change of person %d's machine %d to %s refused: %s", farmId,
            personId, machineId, tostring(xmlFilename), problem)
    else
        local machine = F.getMachine(person, machineId)
        if machine.xmlFilename == xmlFilename then
            return nil
        end
        TCLog.info("TheContractor: farm %d changed farmer #%d's %s (machine %d): %s -> %s", farmId, personId,
            tostring(machine.role), machineId, machine.xmlFilename, xmlFilename)
        local repicked = F.applyEdit(person, machine, xmlFilename, catalog, math.random)
        repickedId = repicked ~= nil and repicked.id or nil
        -- 229: the player's choice, kept when the farmer replaces it.
        machine.edited = true
        -- 226: a weaker medium tractor: the implements it can't pull become
        -- ones it can (those not out; the rest at the next setup).
        if machine.role == ROLE.MEDIUM_TRACTOR then
            local changed = F.enforceManifest(person, catalog, math.random, F.isAnyOut)
            if changed > 0 then
                TCLog.info("TheContractor: farmer #%d's new medium tractor changed %d implement(s)", personId, changed)
            end
        end
        -- 229: the changed machines' hours and age.
        local acres = TheContractorFarmers.getAcres(person, TheContractorFarmers.getLand())
        for _, other in ipairs(person.machines) do
            F.ensureAge(other, acres, math.random)
        end
        farmers:onFleetChanged(personId)
        if g_server ~= nil then
            g_server:broadcastEvent(TCFarmerFleetEvent.new(person))
        end
    end
    F.onEditResult(farmId, personId, machineId, problem, repickedId)
    if g_server ~= nil then
        g_server:broadcastEvent(TCEditFarmerMachineEvent.newResult(farmId, personId, machineId, problem, repickedId))
    end
    return problem
end

-- Every machine: how a farm's edit went, for its menu (which tells the
-- player who asked).
function TheContractorFarmerFleet.onEditResult(farmId, personId, machineId, problem, repickedId)
    local menu = g_currentMission.TheContractor.MenuContractor
    if farmId == g_currentMission:getFarmId() and menu ~= nil and menu.onFarmerMachineEdited ~= nil then
        menu:onFarmerMachineEdited(personId, machineId, problem, repickedId)
    end
end

-- Wire (122): what clients hold of a fleet. nil goes as none.
function TheContractorFarmerFleet.writeStream(streamId, machines)
    streamWriteInt32(streamId, machines ~= nil and #machines or 0)
    for _, machine in ipairs(machines or {}) do
        streamWriteInt32(streamId, machine.id)
        streamWriteString(streamId, machine.role or "")
        streamWriteString(streamId, machine.xmlFilename)
        streamWriteInt32(streamId, machine.attachedTo or 0)
        -- 229: its hours and age, -1 for none.
        streamWriteFloat32(streamId, machine.hours or -1)
        streamWriteInt32(streamId, machine.ageMonths or -1)
    end
end

-- The machines, or nil with none (as a farmer's record has).
function TheContractorFarmerFleet.readStream(streamId)
    local count = streamReadInt32(streamId)
    if count == 0 then
        return nil
    end
    local machines = {}
    for _ = 1, count do
        local machine = { id = streamReadInt32(streamId) }
        local role = streamReadString(streamId)
        machine.role = role ~= "" and role or nil
        machine.xmlFilename = streamReadString(streamId)
        local attachedTo = streamReadInt32(streamId)
        machine.attachedTo = attachedTo ~= 0 and attachedTo or nil
        local hours = streamReadFloat32(streamId)
        machine.hours = hours >= 0 and hours or nil
        local ageMonths = streamReadInt32(streamId)
        machine.ageMonths = ageMonths >= 0 and ageMonths or nil
        table.insert(machines, machine)
    end
    return machines
end

-- Showing them -------------------------------------------------------------------------------

-- A model's brand and name, or its file when the store hasn't got it.
function TheContractorFarmerFleet.getModelName(xmlFilename)
    local storeItem = g_storeManager ~= nil and g_storeManager:getItemByXMLFilename(xmlFilename) or nil
    if storeItem == nil then
        return xmlFilename
    end
    local brand = getBrandName(storeItem)
    local name = storeItem.name or xmlFilename
    return brand ~= "" and (brand .. " " .. name) or name
end

function TheContractorFarmerFleet.getRoleText(role)
    return g_i18n:getText("tc_fleet_role_" .. tostring(role))
end

-- A fleet in list order (ROLE_ORDER, then id).
function TheContractorFarmerFleet.getSorted(machines)
    local rank = {}
    for index, role in ipairs(TheContractorFarmerFleet.ROLE_ORDER) do
        rank[role] = index
    end
    local sorted = TheContractorFarmerFleet.copy(machines or {})
    table.sort(sorted, function(a, b)
        local rankA, rankB = rank[a.role] or math.huge, rank[b.role] or math.huge
        if rankA ~= rankB then
            return rankA < rankB
        end
        return a.id < b.id
    end)
    return sorted
end

-- 228: the fleet dialog's cards: each machine in list order (getSorted),
-- its attachments straight after it. { { machine, isAttachment } }. An
-- attachment whose machine's gone goes at the end, as one.
function TheContractorFarmerFleet.getCardOrder(machines)
    local sorted = TheContractorFarmerFleet.getSorted(machines)
    local ids, attachments = {}, {}
    for _, machine in ipairs(sorted) do
        ids[machine.id] = true
    end
    for _, machine in ipairs(sorted) do
        if machine.attachedTo ~= nil and ids[machine.attachedTo] then
            attachments[machine.attachedTo] = attachments[machine.attachedTo] or {}
            table.insert(attachments[machine.attachedTo], machine)
        end
    end
    local cards, orphans = {}, {}
    for _, machine in ipairs(sorted) do
        if machine.attachedTo == nil then
            table.insert(cards, { machine = machine, isAttachment = false })
            for _, attachment in ipairs(attachments[machine.id] or {}) do
                table.insert(cards, { machine = attachment, isAttachment = true })
            end
        elseif not ids[machine.attachedTo] then
            table.insert(orphans, { machine = machine, isAttachment = true })
        end
    end
    for _, card in ipairs(orphans) do
        table.insert(cards, card)
    end
    return cards
end

-- Console ------------------------------------------------------------------------------------

local getModelName = TheContractorFarmerFleet.getModelName

-- tcFarmer fleet [farmer]: each farmer's machines.
function TheContractorFarmerFleet.getListText(wanted)
    local tc = g_currentMission.TheContractor
    local land = TheContractorFarmers.getLand()
    local lines = {}
    for _, farmer in ipairs(tc.Farmers:getFarmers()) do
        if wanted == nil or tostring(farmer.id) == wanted or string.lower(farmer.name) == string.lower(wanted) then
            table.insert(lines, string.format("#%d %s (%.0f acres, %s): %d machine(s)", farmer.id, farmer.name,
                TheContractorFarmers.getAcres(farmer, land),
                farmer.yardFarmlandId ~= nil and ("yard " .. farmer.yardFarmlandId) or "no yard",
                #(farmer.machines or {})))
            for _, machine in ipairs(farmer.machines or {}) do
                local hours = TheContractorFarmerFleet.getHours(machine)
                table.insert(lines, string.format("  %d %s: %s%s%s%s%s%s", machine.id, tostring(machine.role),
                    getModelName(machine.xmlFilename),
                    machine.attachedTo ~= nil and (", on " .. machine.attachedTo) or "",
                    hours ~= nil and string.format(", %.1f h", hours) or "",
                    machine.ageMonths ~= nil and string.format(", %d month(s) old", machine.ageMonths) or "",
                    machine.edited and ", chosen model" or "",
                    TheContractorFarmerFleet.isMachineOut(farmer.id, machine.id) and ", out now" or ""))
            end
        end
    end
    if #lines == 0 then
        return wanted ~= nil and string.format("No farmer %s (tcFarmer list).", wanted) or
            "No farmers yet."
    end
    return table.concat(lines, "\n")
end
