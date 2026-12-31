-- Selling a farmer's pallets (237), a random event (068): 126 with pallets
-- instead of a trailer. A farmer with a yard (108) has a few pallets of what
-- their animals make (eggs, wool, goat milk) and nobody to drive them, as
-- their worker's been hurt, is off sick or has just walked out (the reason,
-- picked at the roll and kept with the job, says which). The pallets wait in
-- the yard; the player loads them onto their own flatbed and sells them at
-- the selling point the offer names.
--
-- When: RATE_PER_PERIOD a month (WINTER_FACTOR times that in winter), in
-- TRIGGER_HOURS, one at a time per farm,
-- and one job in a yard at a time (126's load, 124's bales and 230's silage
-- count too). The farmer has a yard no player owns, isn't fallen out with
-- the farm (113), is picked by the relationship's offer weight, makes
-- something as pallets that a selling point takes in a pallet trigger, and
-- has room in the yard for them, or there's no offer.
--
-- The product (getProductFillTypes): what the yard's herds make as pallets
-- (239, TheContractorYardHerds.getProducts: sheep wool, goats goat milk,
-- hens eggs), or with no herd (a barn with no navigation mesh) what its
-- barns could make as pallets (232's uses). The server picks one; it travels
-- with the job. The selling point is the best price with a pallet trigger
-- for it (TCHaulage.findPalletDeliveryStation).
--
-- Or (273) materials left over from a building job (SURPLUS), which any
-- farmer with a yard can have, where a selling point takes them. A farmer
-- with both asks about one or the other, as likely; the event comes up no
-- more often for it.
--
-- The job (JOB_TYPES' yardPallets): the farmer is its customer, its field
-- only the farmer's nearest one (offField), due in DUE_DAYS, allocated to
-- the farm's players as it's accepted (allocateOnAccept). It's 035's
-- haulage (includesHaulage, deliveryOnly): the tracker at the station takes
-- the pallets instead of selling them (a pallet trigger sells as the
-- pallet's owner), and it's done at DELIVERY_SUCCESS_FACTOR of the load,
-- which with PALLET_COUNT's few pallets is every one of them.
--
-- The pallets: spawned on the server as the job's accepted, the fill type's
-- own pallet (vanilla's palletFilename) in a grid on an area of the yard
-- picked at the offer (YardBales.pickDropArea), owned by the job's farm so
-- the station's sale is routed to the job, and filled as vanilla's pallet
-- spawner fills one. They're contract vehicles (not sold, not on our lists).
-- Once the job's over, any left go back to the farmer when nobody's near
-- (RepairContracts' UNSEEN_DISTANCE).
--
-- Pallets that go astray: as 126. At a miss (judgeMiss, from Jobs:missJob)
-- the load is set against what was delivered and what's still in the job's
-- pallets; more than THEFT_ALLOWANCE of it gone (a pallet sold elsewhere or
-- put in the farm's own shed) means it was taken: a claim at the station's
-- price (uninsured), and THEFT_REPUTATION and THEFT_RELATIONSHIP lost on
-- top of the ordinary miss.
--
-- Pay: a haulage fee only (the produce is the farmer's): LOAD_FEE,
-- PALLET_FEE a pallet and RATE_PER_METER from the yard to the station, at
-- the job pay rate setting (base, scaled live as job prices are).
--
-- State: job.yardPallets, with the job (saved and sent).

TheContractorYardPallets = {}
TheContractorYardPallets_mt = Class(TheContractorYardPallets)

TheContractorYardPallets.EVENT_TYPE = "yardPallets"
TheContractorYardPallets.JOB_TYPE = "yardPallets"
TheContractorYardPallets.MESSAGE_KIND = "yardPallets"
TheContractorYardPallets.CLAIM_KIND = "yardPalletsClaim"

-- Why nobody's driving them: each has its own offer text
-- (tc_yardPallets_offerBody_<reason>).
TheContractorYardPallets.REASONS = { "injured", "sick", "left" }
-- 112: every offer is signed by the farmer (getCustomerNamedArgs).
TheContractorYardPallets.NAMED_BODY_KEYS = {}
for _, reason in ipairs(TheContractorYardPallets.REASONS) do
    TheContractorYardPallets.NAMED_BODY_KEYS["tc_yardPallets_offerBody_" .. reason] = true
    TheContractorYardPallets.NAMED_BODY_KEYS["tc_yardPallets_surplusBody_" .. reason] = true
end

-- 273: what a farmer can have left over from a building job.
TheContractorYardPallets.SURPLUS = { "WOODBEAM", "PLANKS", "BOARDS", "CEMENTBRICKS", "FURNITURE" }

-- About one every two and a half months.
TheContractorYardPallets.RATE_PER_PERIOD = 0.4
-- 277: times that in winter, when there's less fieldwork about.
TheContractorYardPallets.WINTER_FACTOR = 1.5
TheContractorYardPallets.COOLDOWN_PERIODS = 0
TheContractorYardPallets.TRIGGER_HOURS = { 7, 14 }

-- How many pallets (a range): a flatbed's load.
TheContractorYardPallets.PALLET_COUNT = { 8, 12 }
-- 273: what a flatbed takes in one layer: square metres of pallets (a deck of
-- about 8 x 2.5 m) and tonnes.
TheContractorYardPallets.DECK_AREA = 20
TheContractorYardPallets.DECK_MASS = 5
-- Laid out this many across, GAP metres apart, with MARGIN of open ground
-- round the lot.
TheContractorYardPallets.COLUMNS = 2
TheContractorYardPallets.GAP = 0.8
TheContractorYardPallets.MARGIN = 1
-- Dropped from this high, as vanilla's pallet spawner does.
TheContractorYardPallets.SPAWN_HEIGHT_OFFSET = 0.2

-- Due this many days from today (a range).
TheContractorYardPallets.DUE_DAYS = { 2, 3 }

-- Pay (base): per load, per pallet, and per metre from the yard to the
-- station.
TheContractorYardPallets.LOAD_FEE = 750
TheContractorYardPallets.PALLET_FEE = 60
TheContractorYardPallets.RATE_PER_METER = 0.35

-- Taken: more than this share of the load neither delivered nor in the
-- pallets at the miss. Then this much more reputation and relationship
-- lost than an ordinary miss.
TheContractorYardPallets.THEFT_ALLOWANCE = 0.07
TheContractorYardPallets.THEFT_REPUTATION = 40
TheContractorYardPallets.THEFT_RELATIONSHIP = 60

-- The map circle on the pallets' area (metres across).
TheContractorYardPallets.MARKER_RADIUS = 12

-- How often the server looks for finished jobs' pallets to take back.
TheContractorYardPallets.COLLECT_CHECK_MS = 1000

-- Expected asks a month (before the setting).
function TheContractorYardPallets.getRate()
    return TheContractorYardPallets.RATE_PER_PERIOD *
        (TCCalendar.isWinterToday() and TheContractorYardPallets.WINTER_FACTOR or 1)
end

function TheContractorYardPallets.new()
    local self = {}
    setmetatable(self, TheContractorYardPallets_mt)

    -- Server: tcEvent trigger yardPallets [product] [reason] [farmer], for
    -- one trigger.
    self.forcedFillTypeName = nil
    self.forcedReason = nil
    self.forcedFarmerId = nil

    self.collectMs = 0

    return self
end

-- Every machine, at load, before the save loads (068).
function TheContractorYardPallets:register(randomEvents, inbox)
    randomEvents:registerEventType(TheContractorYardPallets.EVENT_TYPE, {
        l10nKey = "tc_yardPallets_eventName",
        jobTypes = { TheContractorYardPallets.JOB_TYPE },
        cooldownPeriods = TheContractorYardPallets.COOLDOWN_PERIODS,
        triggerHours = TheContractorYardPallets.TRIGGER_HOURS,
        ratePerPeriod = function(farmId)
            return TheContractorYardPallets.getRate()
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
            details = "[product] [injured|sick|left] [farmer]",
            prepareTrigger = function(farmId, details)
                return self:prepareTrigger(details)
            end,
            clearTrigger = function()
                self.forcedFillTypeName = nil
                self.forcedReason = nil
                self.forcedFarmerId = nil
            end,
        },
    })

    inbox:registerMessageKind(TheContractorYardPallets.MESSAGE_KIND, {
        endsWithJob = true,
        category = "job",
        chipTone = "info",
        getArgs = function(message)
            return TheContractorInbox.getCustomerNamedArgs(message, TheContractorYardPallets.NAMED_BODY_KEYS)
        end,
    })
    -- The claim outlives the job, so the farmer's named from the payload
    -- (126's way).
    inbox:registerMessageKind(TheContractorYardPallets.CLAIM_KIND, {
        category = "claim",
        chipTone = "bad",
        getArgs = function(message)
            return TheContractorYardHaul.getClaimArgs(message)
        end,
    })
end

-- Reading (every machine) -------------------------------------------------------------

local function isTakenOn(job)
    return job.state == TheContractorJob.STATE.ACCEPTED or job.state == TheContractorJob.STATE.ALLOCATED or
        job.state == TheContractorJob.STATE.IN_PROGRESS
end

local function isActive(job)
    return job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS
end

function TheContractorYardPallets.getFillTypeIndex(pallets)
    return g_fillTypeManager:getFillTypeIndexByName(pallets.fillTypeName)
end

-- The farms with open pallets to sell.
function TheContractorYardPallets.getOpenFarms()
    local farms = {}
    for farmId, farmJobs in pairs(g_currentMission.TheContractor.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if job.yardPallets ~= nil and not job:isTerminal() then
                farms[farmId] = true
            end
        end
    end
    return farms
end

-- TCJobProgress (server): the share delivered of what has to be.
function TheContractorYardPallets.getCompletion(job)
    if job.yardPallets == nil or job.requiredLiters <= 0 then
        return 0
    end
    return math.min(1, job.deliveredLiters / job.requiredLiters)
end

-- The menu's delivery row (every machine): "4 pallets of Wool to the
-- Spinnery", and how much is in while it's under way.
function TheContractorYardPallets.getDeliveryText(job)
    local pallets = job.yardPallets
    local fillTypeIndex = TheContractorYardPallets.getFillTypeIndex(pallets)
    local text = string.format(g_i18n:getText("tc_yardPallets_deliveryValue"), pallets.count or 0,
        fillTypeIndex ~= nil and g_fillTypeManager:getFillTypeTitleByIndex(fillTypeIndex) or pallets.fillTypeName,
        job.deliveryStationName or "?")
    if isActive(job) and job.requiredLiters > 0 then
        text = text .. string.format(g_i18n:getText("tc_yardBales_deliveredSuffix"),
            math.min(100, math.floor(100 * job.deliveredLiters / job.requiredLiters)))
    end
    return text
end

-- TCJobHotspots (every machine): on the pallets' area while it's taken on.
function TheContractorYardPallets.getSpot(job)
    local pallets = job.yardPallets
    if pallets == nil or not isTakenOn(job) then
        return nil
    end
    return { x = pallets.x, z = pallets.z, radius = TheContractorYardPallets.MARKER_RADIUS }
end

-- The pallets that are out, as vehicles (every machine that has them).
function TheContractorYardPallets.getPallets(pallets)
    local result = {}
    for _, vehicleId in ipairs(pallets ~= nil and pallets.vehicleIds or {}) do
        local vehicle = vehicleId ~= 0 and NetworkUtil.getObject(vehicleId) or nil
        if vehicle ~= nil and not vehicle.isDeleted then
            table.insert(result, vehicle)
        end
    end
    return result
end

-- The pallets' vehicle ids (for the contract vehicles).
function TheContractorYardPallets.getPalletIds(pallets)
    local ids = {}
    for _, vehicleId in ipairs(pallets ~= nil and pallets.vehicleIds or {}) do
        if vehicleId ~= 0 then
            table.insert(ids, vehicleId)
        end
    end
    return ids
end

-- The logbook's record of it (060, in 124's shape), or nil.
function TheContractorYardPallets.getLogbookDelivery(job)
    local pallets = job.yardPallets
    if pallets == nil then
        return nil
    end
    return {
        fillTypeName = pallets.fillTypeName,
        requiredLiters = pallets.liters or 0,
        deliveredLiters = job.deliveredLiters,
        excessLiters = 0,
        excessPay = 0,
        stationName = job.deliveryStationName,
    }
end

-- The pallet (server) ---------------------------------------------------------------------

-- A fill type's pallet: { filename, capacity (litres), width, length, mass
-- (tonnes, full), storeItem }, or nil and why not (none, not in the store, or empty). The fill type's own pallet
-- (palletFilename, as vanilla's pallet spawner reads it), its capacity from
-- its XML (FillUnit.getCapacityFromXml). Kept per fill type for the session.
local specCache = {}

function TheContractorYardPallets.getPalletSpec(fillTypeIndex)
    if specCache[fillTypeIndex] == nil then
        local fillType = g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
        local filename = fillType ~= nil and fillType.palletFilename or nil
        local spec = { problem = "no pallet" }
        if filename ~= nil then
            local storeItem = g_storeManager:getItemByXMLFilename(filename)
            local capacity = storeItem ~= nil and TheContractorYardPallets.readPalletCapacity(filename) or nil
            local size = storeItem ~= nil and StoreItemUtil.getSizeValues(filename, "vehicle", 0, {}) or {}
            if storeItem == nil then
                spec = { problem = "its pallet isn't in the store" }
            elseif capacity == nil or capacity <= 0 then
                spec = { problem = "its pallet holds nothing" }
            else
                spec = {
                    filename = filename,
                    capacity = capacity,
                    width = math.max(size.width or 0, 1),
                    length = math.max(size.length or 0, 1),
                    mass = TheContractorYardPallets.getFullMass(filename, (fillType.massPerLiter or 0) * capacity),
                    storeItem = storeItem,
                }
            end
        end
        specCache[fillTypeIndex] = spec
    end
    local cached = specCache[fillTypeIndex]
    if cached.problem ~= nil then
        return nil, cached.problem
    end
    return cached
end

-- A pallet XML's capacity in litres, or nil. Engine side, replaced in the
-- tests.
function TheContractorYardPallets.readPalletCapacity(filename)
    local xmlFile = XMLFile ~= nil and Vehicle ~= nil and
        XMLFile.load("tcYardPallet", filename, Vehicle.xmlSchema) or nil
    if xmlFile == nil then
        return nil
    end
    local capacity = FillUnit ~= nil and FillUnit.getCapacityFromXml ~= nil and FillUnit.getCapacityFromXml(xmlFile)
        or nil
    xmlFile:delete()
    return capacity
end

-- A full pallet's weight in tonnes: its own and its load's, up to the most
-- its XML lets it weigh (Vehicle's maxComponentMass).
function TheContractorYardPallets.getFullMass(filename, loadMass)
    local ownMass, maxMass = TheContractorYardPallets.readPalletMass(filename)
    return math.min(maxMass or math.huge, (ownMass or 0) + loadMass)
end

-- A pallet XML's own mass and the most it can weigh in tonnes, nil for what
-- it doesn't say. Engine side.
function TheContractorYardPallets.readPalletMass(filename)
    local xmlFile = XMLFile ~= nil and Vehicle ~= nil and
        XMLFile.load("tcYardPalletMass", filename, Vehicle.xmlSchema) or nil
    if xmlFile == nil then
        return nil, nil
    end
    local ownMass = xmlFile:getValue("vehicle.base.components.component(0)#mass")
    local maxMass = xmlFile:getValue("vehicle.base.components#maxMass")
    xmlFile:delete()
    return ownMass ~= nil and ownMass / 1000 or nil, maxMass ~= nil and maxMass / 1000 or nil
end

-- 273: how many pallets of spec go on share (0-1) of a flatbed, by their size
-- and weight. At least one.
function TheContractorYardPallets.getLoadCount(spec, share)
    local Y = TheContractorYardPallets
    local count = Y.DECK_AREA * share / (spec.width * spec.length)
    if (spec.mass or 0) > 0 then
        count = math.min(count, Y.DECK_MASS * share / spec.mass)
    end
    return math.max(1, math.floor(count))
end

-- At unload: pallets can change with the mods loaded.
function TheContractorYardPallets.clearSpecCache()
    specCache = {}
end

-- The area count pallets of spec take: { width, length } (MARGIN round).
function TheContractorYardPallets.getAreaSize(spec, count)
    local Y = TheContractorYardPallets
    local columns = math.max(1, math.min(Y.COLUMNS, count))
    local rows = math.max(1, math.ceil(count / columns))
    return {
        width = columns * spec.width + (columns - 1) * Y.GAP + 2 * Y.MARGIN,
        length = rows * spec.length + (rows - 1) * Y.GAP + 2 * Y.MARGIN,
    }
end

-- Where each pallet stands: { { x, z, rotY } }, a grid of COLUMNS across the
-- area, from its near end.
function TheContractorYardPallets.getPalletPositions(pallets)
    local Y = TheContractorYardPallets
    local count = pallets.count or 0
    local columns = math.max(1, math.min(Y.COLUMNS, count))
    local rows = math.max(1, math.ceil(count / columns))
    local width, length = pallets.palletWidth or 1, pallets.palletLength or 1
    local rotY = pallets.rotY or 0
    local sinY, cosY = math.sin(rotY), math.cos(rotY)
    local spanAcross = columns * width + (columns - 1) * Y.GAP
    local spanAlong = rows * length + (rows - 1) * Y.GAP
    local positions = {}
    for i = 0, count - 1 do
        local column, row = i % columns, math.floor(i / columns)
        local across = -spanAcross * 0.5 + width * 0.5 + column * (width + Y.GAP)
        local along = -spanAlong * 0.5 + length * 0.5 + row * (length + Y.GAP)
        table.insert(positions, { x = pallets.x + cosY * across + sinY * along,
            z = pallets.z - sinY * across + cosY * along, rotY = rotY })
    end
    return positions
end

-- What a pallet holds of a fill type now (server).
function TheContractorYardPallets.getVehicleLiters(vehicle, fillTypeIndex)
    local liters = 0
    for index in ipairs(vehicle.spec_fillUnit ~= nil and vehicle.spec_fillUnit.fillUnits or {}) do
        if vehicle:getFillUnitFillType(index) == fillTypeIndex then
            liters = liters + (vehicle:getFillUnitFillLevel(index) or 0)
        end
    end
    return liters
end

-- What's in the job's pallets of its fill type now (server).
function TheContractorYardPallets.getPalletLoad(pallets)
    local fillTypeIndex = TheContractorYardPallets.getFillTypeIndex(pallets)
    local liters = 0
    for _, vehicle in ipairs(TheContractorYardPallets.getPallets(pallets)) do
        liters = liters + TheContractorYardPallets.getVehicleLiters(vehicle, fillTypeIndex)
    end
    return liters
end

-- Server, once a pallet's loaded: filled with the fill type as its owner's.
-- Returns what went in. Engine side.
function TheContractorYardPallets.fillPallet(vehicle, fillTypeIndex, liters)
    local fillUnitIndex = vehicle.spec_pallet ~= nil and vehicle.spec_pallet.fillUnitIndex or 1
    if liters <= 0 or vehicle.addFillUnitFillLevel == nil then
        return 0
    end
    return vehicle:addFillUnitFillLevel(vehicle:getOwnerFarmId(), fillUnitIndex, liters, fillTypeIndex,
        ToolType.UNDEFINED, nil) or 0
end

-- What the farmer has to sell (server) ---------------------------------------------------

-- The pallet fill types the farmer's yard makes, sorted: its herds' (239),
-- else (no herd) what its barns could make as pallets (232). Also says which
-- it came from, for the log.
function TheContractorYardPallets.getProductFillTypes(farmer)
    local yardFarmlandId = TheContractorFieldBreakdowns.getUsableYard(farmer)
    if yardFarmlandId == nil then
        return {}, "no yard"
    end
    local fromHerds = TheContractorYardHerds ~= nil and TheContractorYardHerds.getProducts(yardFarmlandId) or nil
    if fromHerds ~= nil then
        return fromHerds, "herds"
    end
    local yards = g_currentMission.TheContractor.Yards
    local uses = yards ~= nil and yards.getYardUses ~= nil and yards:getYardUses(yardFarmlandId) or nil
    local result = {}
    for fillTypeIndex in pairs(uses ~= nil and uses.pallets or {}) do
        table.insert(result, fillTypeIndex)
    end
    table.sort(result)
    return result, "barns"
end

-- 273: the materials a farmer could have left over that farmId can sell as
-- pallets on this map.
function TheContractorYardPallets.getSurplusFillTypes(farmId)
    local result = {}
    for _, name in ipairs(TheContractorYardPallets.SURPLUS) do
        local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(name)
        if fillTypeIndex ~= nil and TheContractorYardPallets.getPalletSpec(fillTypeIndex) ~= nil and
                TCHaulage.findPalletDeliveryStation(fillTypeIndex, farmId) ~= nil then
            table.insert(result, fillTypeIndex)
        end
    end
    return result
end

-- 273: the farmer's product (pickProduct's), from what their yard makes or
-- from the surplus, as likely when there's either; and whether it's surplus.
function TheContractorYardPallets.pickFarmerProduct(products, surplus, forcedFillTypeIndex, random, farmId)
    local pick = TheContractorYardPallets.pickProduct
    local made = pick(products, forcedFillTypeIndex, random, farmId)
    local spare = pick(surplus, forcedFillTypeIndex, random, farmId)
    if made ~= nil and (spare == nil or random() < 0.5) then
        return made, false
    end
    return spare, spare ~= nil
end

-- What's sold: { fillTypeIndex, station, spec }, or nil. One of the fill
-- types with a pallet that a selling point takes in a pallet trigger.
-- forcedFillTypeIndex (the console) narrows it to that one. farmId: the farm
-- that would deliver it (162).
function TheContractorYardPallets.pickProduct(fillTypeIndices, forcedFillTypeIndex, random, farmId)
    local candidates = {}
    for _, fillTypeIndex in ipairs(fillTypeIndices) do
        if forcedFillTypeIndex == nil or forcedFillTypeIndex == fillTypeIndex then
            local spec = TheContractorYardPallets.getPalletSpec(fillTypeIndex)
            local station = spec ~= nil and TCHaulage.findPalletDeliveryStation(fillTypeIndex, farmId) or nil
            if station ~= nil then
                table.insert(candidates, { fillTypeIndex = fillTypeIndex, station = station, spec = spec })
            end
        end
    end
    if #candidates == 0 then
        return nil
    end
    return candidates[math.min(#candidates, math.floor(random() * #candidates) + 1)]
end

-- The roll (server) ----------------------------------------------------------------------

-- The farmers who could ask: a yard no player owns, no open job in it, not
-- fallen out with the farm. { { farmer, weight } }.
function TheContractorYardPallets:getCandidateFarmers(farmId)
    local tc = g_currentMission.TheContractor
    local _, openFarmers = TheContractorYardHaul.getOpenJobs()
    local _, baleFarmers = TheContractorYardBales.getOpenJobs()
    local hasSurplus = #TheContractorYardPallets.getSurplusFillTypes(farmId) > 0
    local candidates = {}
    for _, farmer in ipairs(tc.Farmers:getFarmers()) do
        local weight = tc.Relationships:getOfferWeight(farmId, farmer.id)
        local problem = nil
        local isConsidered = (self.forcedFarmerId == nil or self.forcedFarmerId == farmer.id) and
            not farmer.isOfficial
        if not isConsidered then
            problem = nil
        elseif weight <= 0 then
            problem = "fallen out with the farm"
        elseif openFarmers[farmer.id] or baleFarmers[farmer.id] then
            problem = "a job on in their yard already"
        elseif #(farmer.farmlandIds or {}) == 0 then
            problem = "no land"
        elseif farmer.yardFarmlandId == nil then
            problem = "no yard"
        elseif TheContractorFieldBreakdowns.getUsableYard(farmer) == nil then
            problem = string.format("yard %d is a player's", farmer.yardFarmlandId)
        elseif not hasSurplus and #TheContractorYardPallets.getProductFillTypes(farmer) == 0 then
            problem = "their yard makes nothing as pallets, and nowhere takes building materials"
        else
            table.insert(candidates, { farmer = farmer, weight = weight })
        end
        if problem ~= nil then
            TCLog.info("TheContractor: yardPallets: farmer #%d (%s) can't ask: %s", farmer.id, tostring(farmer.name),
                problem)
        end
    end
    return candidates
end

-- Where the pallets go in the farmer's yard: { x, z, rotY, width, length }
-- (open ground, facing the yard's middle), or nil with no room.
function TheContractorYardPallets.pickArea(farmer, spec, count, random)
    local yardFarmlandId = TheContractorFieldBreakdowns.getUsableYard(farmer)
    if yardFarmlandId == nil then
        return nil
    end
    return TheContractorYardBales.pickDropArea(yardFarmlandId, nil, random, nil,
        TheContractorYardPallets.getAreaSize(spec, count))
end

local function describeFillTypes(fillTypeIndices)
    local names = {}
    for _, fillTypeIndex in ipairs(fillTypeIndices) do
        table.insert(names, tostring(g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex)))
    end
    return #names > 0 and table.concat(names, " ") or "nothing"
end

-- canTrigger (068): { farmerId, fillTypeName, count, reason, isSurplus }, or
-- nil.
function TheContractorYardPallets:pickRequest(farmId)
    local Y = TheContractorYardPallets
    if Y.getOpenFarms()[farmId] then
        TCLog.info("TheContractor: yardPallets: farm %d has pallets to sell on already", farmId)
        return nil
    end
    local farmer = TheContractorYardBales.pickWeighted(self:getCandidateFarmers(farmId), math.random)
    if farmer == nil then
        TCLog.info("TheContractor: yardPallets: none of the %d farmers can ask",
            #g_currentMission.TheContractor.Farmers:getFarmers())
        return nil
    end
    local forced = self.forcedFillTypeName ~= nil and g_fillTypeManager:getFillTypeIndexByName(self.forcedFillTypeName)
        or nil
    local products, source = Y.getProductFillTypes(farmer)
    local product, isSurplus = Y.pickFarmerProduct(products, Y.getSurplusFillTypes(farmId), forced, math.random,
        farmId)
    if product == nil then
        TCLog.info("TheContractor: yardPallets: farmer #%d's yard makes %s (from its %s)%s; none has a pallet a selling point takes",
            farmer.id, describeFillTypes(products), source,
            forced ~= nil and (" (asked for " .. tostring(self.forcedFillTypeName) .. ")") or "")
        return nil
    end
    local count = math.random(Y.PALLET_COUNT[1], Y.PALLET_COUNT[2])
    if isSurplus then
        -- Beams and planks are twice an ordinary pallet's size.
        count = math.min(count, Y.getLoadCount(product.spec, 1))
    end
    if Y.pickArea(farmer, product.spec, count, math.random) == nil then
        TCLog.info("TheContractor: yardPallets: farmer #%d's yard %s has no room for %d pallets", farmer.id,
            tostring(farmer.yardFarmlandId), count)
        return nil
    end
    return {
        farmerId = farmer.id,
        fillTypeName = g_fillTypeManager:getFillTypeNameByIndex(product.fillTypeIndex),
        count = count,
        reason = self.forcedReason or Y.REASONS[math.random(1, #Y.REASONS)],
        isSurplus = isSurplus,
    }
end

-- The console's details: [product] [injured|sick|left] [farmer id or full
-- name], in any order.
function TheContractorYardPallets:prepareTrigger(details)
    local rest = {}
    for _, detail in ipairs(details) do
        local lower = string.lower(detail)
        local isReason = false
        for _, reason in ipairs(TheContractorYardPallets.REASONS) do
            if lower == reason then
                self.forcedReason = reason
                isReason = true
            end
        end
        if not isReason then
            if self.forcedFillTypeName == nil and g_fillTypeManager:getFillTypeIndexByName(string.upper(detail)) ~= nil then
                self.forcedFillTypeName = string.upper(detail)
            else
                table.insert(rest, detail)
            end
        end
    end
    if #rest == 0 then
        return nil
    end
    local wanted = table.concat(rest, " ")
    for _, farmer in ipairs(g_currentMission.TheContractor.Farmers:getFarmers()) do
        if tostring(farmer.id) == wanted or string.lower(farmer.name) == string.lower(wanted) then
            self.forcedFarmerId = farmer.id
            return nil
        end
    end
    self.forcedFillTypeName, self.forcedReason = nil, nil
    return "Usage: tcEvent trigger yardPallets [product] [injured|sick|left] [farmer id or name] (tcFarmer list)"
end

-- Pricing (server) ----------------------------------------------------------------------

-- The fee (base): LOAD_FEE, PALLET_FEE a pallet and RATE_PER_METER over
-- distance, at the job pay rate.
function TheContractorYardPallets.getBasePrice(count, distance, payMultiplier)
    local Y = TheContractorYardPallets
    return math.floor((Y.LOAD_FEE + (count or 0) * Y.PALLET_FEE + (distance or 0) * Y.RATE_PER_METER) *
        (payMultiplier or 1) + 0.5)
end

-- The offer (server) ---------------------------------------------------------------------

function TheContractorYardPallets:onAsked(incident)
    local tc = g_currentMission.TheContractor
    local Y = TheContractorYardPallets
    local data = incident.data
    local farmer = tc.Farmers:getPerson(data.farmerId)
    local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(data.fillTypeName or "")
    local spec = fillTypeIndex ~= nil and Y.getPalletSpec(fillTypeIndex) or nil
    local station = spec ~= nil and TCHaulage.findPalletDeliveryStation(fillTypeIndex, incident.farmId) or nil
    if farmer == nil or farmer.isOfficial or station == nil then
        TCLog.info("TheContractor: farm %d incident %d: farmer #%s is gone, or nowhere takes pallets of %s",
            incident.farmId, incident.id, tostring(data.farmerId), tostring(data.fillTypeName))
        return TheContractorRandomEvents.DONE
    end
    local count = data.count or Y.PALLET_COUNT[1]
    local area = Y.pickArea(farmer, spec, count, math.random)
    local field = area ~= nil and TheContractorYardBales.getNearestField(farmer, area.x, area.z) or nil
    if field == nil then
        TCLog.info("TheContractor: farm %d incident %d: no room for pallets in farmer #%d's yard", incident.farmId,
            incident.id, farmer.id)
        return TheContractorRandomEvents.DONE
    end

    local pallets = {
        farmerId = farmer.id,
        yardFarmlandId = TheContractorFieldBreakdowns.getUsableYard(farmer),
        fillTypeName = data.fillTypeName,
        reason = data.reason,
        count = count,
        palletLiters = spec.capacity,
        liters = count * spec.capacity,
        palletWidth = spec.width,
        palletLength = spec.length,
        x = area.x,
        z = area.z,
        rotY = area.rotY,
        width = area.width,
        length = area.length,
        pricePerLiter = TheContractorYardHaul.getStationPrice(station, fillTypeIndex),
        vehicleIds = {},
    }

    local environment = g_currentMission.environment
    local deadlineDay = environment.currentMonotonicDay + math.random(Y.DUE_DAYS[1], Y.DUE_DAYS[2])
    local price = Y.getBasePrice(count, TheContractorYardHaul.getDistance(area.x, area.z, station),
        tc.Settings:getJobPayMultiplier())
    local job = tc.Jobs:createJob(incident.farmId, Y.JOB_TYPE, field:getId(), 1,
        TCCalendar.getPeriodFromDay(deadlineDay), TCCalendar.getDayInPeriodFromDay(deadlineDay), price, true, nil,
        deadlineDay, true, station, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil,
        pallets)
    if job == nil then
        return TheContractorRandomEvents.DONE
    end

    tc.Inbox:postMessage(incident.farmId, Y.MESSAGE_KIND, "tc_yardPallets_offerTitle",
        (data.isSurplus and "tc_yardPallets_surplusBody_" or "tc_yardPallets_offerBody_") .. tostring(data.reason),
        { tostring(count), g_fillTypeManager:getFillTypeTitleByIndex(fillTypeIndex) or data.fillTypeName,
            job.deliveryStationName or "?" }, nil,
        { incidentId = incident.id, jobId = job.id })
    TCLog.info("TheContractor: farm %d job %d: farmer #%d (%s) asks for %d pallets of %s (%.0f l) sold at %s, at %.0f, %.0f in yard %d, for %.0f",
        incident.farmId, job.id, farmer.id, tostring(data.reason), count, tostring(data.fillTypeName),
        pallets.liters, tostring(job.deliveryStationName), area.x, area.z, pallets.yardFarmlandId or 0,
        job:getPrice())
    return TheContractorRandomEvents.DONE
end

-- The pallets (server) ----------------------------------------------------------------------

-- Jobs:onJobAccepted: the pallets come out.
function TheContractorYardPallets:onJobAccepted(job)
    self:spawnPallets(job)
end

-- Whether a job still wants its pallets (taken on, not out yet).
function TheContractorYardPallets.isSpawnWanted(job)
    return job ~= nil and job.yardPallets ~= nil and isTakenOn(job) and not job.yardPallets.spawned
end

function TheContractorYardPallets:spawnPallets(job)
    local pallets = job.yardPallets
    if pallets.loading ~= nil and pallets.loading > 0 then
        return
    end
    local fillTypeIndex = TheContractorYardPallets.getFillTypeIndex(pallets)
    local spec = fillTypeIndex ~= nil and TheContractorYardPallets.getPalletSpec(fillTypeIndex) or nil
    if spec == nil then
        TCLog.warning("TheContractor: farm %d job %d: no pallet for %s", job.farmId, job.id,
            tostring(pallets.fillTypeName))
        return
    end
    pallets.vehicleIds, pallets.uniqueIds = {}, {}
    pallets.filledLiters = 0
    local positions = TheContractorYardPallets.getPalletPositions(pallets)
    pallets.loading = #positions
    for _, position in ipairs(positions) do
        local loadingData = VehicleLoadingData.new()
        loadingData:setStoreItem(spec.storeItem)
        TCStoreConfigurations.apply(loadingData, spec.storeItem)
        loadingData:setPosition(position.x, nil, position.z, TheContractorYardPallets.SPAWN_HEIGHT_OFFSET)
        loadingData:setRotation(0, position.rotY, 0)
        loadingData:setPropertyState(VehiclePropertyState.OWNED)
        loadingData:setOwnerFarmId(job.farmId)
        loadingData:setCustomParameter("spawnEmpty", true)
        loadingData:load(self.onPalletLoaded, self, { farmId = job.farmId, jobId = job.id })
    end
end

function TheContractorYardPallets:onPalletLoaded(vehicles, loadingState, args)
    local tc = g_currentMission.TheContractor
    local job = tc.Jobs:getJob(args.farmId, args.jobId)
    local vehicle = vehicles ~= nil and vehicles[1] or nil
    if not TheContractorYardPallets.isSpawnWanted(job) or job.yardPallets.loading == nil then
        for _, loaded in ipairs(vehicles or {}) do
            loaded:delete()
        end
        return
    end
    local pallets = job.yardPallets
    pallets.loading = pallets.loading - 1
    if vehicle ~= nil and loadingState == VehicleLoadingState.OK then
        local filled = TheContractorYardPallets.fillPallet(vehicle, TheContractorYardPallets.getFillTypeIndex(pallets),
            pallets.palletLiters or 0)
        pallets.filledLiters = (pallets.filledLiters or 0) + filled
        table.insert(pallets.vehicleIds, NetworkUtil.getObjectId(vehicle))
        table.insert(pallets.uniqueIds, vehicle.getUniqueId ~= nil and vehicle:getUniqueId() or "")
    else
        TCLog.warning("TheContractor: farm %d job %d: a pallet of %s didn't load", job.farmId, job.id,
            tostring(pallets.fillTypeName))
    end
    if pallets.loading > 0 then
        return
    end
    self:onPalletsOut(job)
end

-- All of them are out: if they hold less than the load (one didn't load,
-- a pallet smaller than its XML said), the load is what they hold.
function TheContractorYardPallets:onPalletsOut(job)
    local tc = g_currentMission.TheContractor
    local pallets = job.yardPallets
    pallets.loading = nil
    pallets.spawned = true
    local filled = pallets.filledLiters or 0
    pallets.filledLiters = nil
    if filled < (pallets.liters or 0) then
        pallets.liters = filled
        pallets.count = #pallets.vehicleIds
        if job.requiredLiters > 0 then
            local required = TCHaulage.getRequiredLiters(job)
            tc.Jobs:applyJobDelivery(job.farmId, job.id, job.deliveredLiters, required)
            if g_server ~= nil then
                g_server:broadcastEvent(TCJobDeliveryEvent.new(job.farmId, job.id, job.deliveredLiters, required))
            end
        end
    end
    self:applyPallets(job.farmId, job.id, pallets.vehicleIds, pallets.liters, pallets.count)
    if g_server ~= nil then
        g_server:broadcastEvent(TCYardPalletsEvent.new(job.farmId, job.id, pallets.vehicleIds, pallets.liters,
            pallets.count))
    end
    TCLog.info("TheContractor: farm %d job %d: farmer #%d's %d pallets of %s (%.0f l) are out in the yard",
        job.farmId, job.id, pallets.farmerId, #pallets.vehicleIds, tostring(pallets.fillTypeName), pallets.liters)
end

-- Every machine (the server, and TCYardPalletsEvent): the job's pallets,
-- and the load they came with.
function TheContractorYardPallets:applyPallets(farmId, jobId, vehicleIds, liters, count)
    local job = g_currentMission.TheContractor.Jobs:getJob(farmId, jobId)
    if job == nil or job.yardPallets == nil then
        return
    end
    local ids = {}
    for _, vehicleId in ipairs(vehicleIds or {}) do
        table.insert(ids, vehicleId)
    end
    job.yardPallets.vehicleIds = ids
    if liters ~= nil then
        job.yardPallets.liters = liters
    end
    if count ~= nil then
        job.yardPallets.count = count
    end
    TheContractorRepairContracts.clearCache()
end

-- Server: whether a pallet left after the job has to wait to be taken
-- back: a player within UNSEEN_DISTANCE, or it's strapped to something.
function TheContractorYardPallets.isWatched(vehicle)
    if vehicle.dynamicMountObject ~= nil then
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

-- Server: a finished job's pallets go back to the farmer, each once nobody
-- can see it. Done once none's left.
function TheContractorYardPallets:collectPallets(job)
    local pallets = job.yardPallets
    local left = 0
    for _, vehicle in ipairs(TheContractorYardPallets.getPallets(pallets)) do
        if TheContractorYardPallets.isWatched(vehicle) then
            left = left + 1
        else
            TCLog.info("TheContractor: farm %d job %d: a pallet of %s goes back to farmer #%d", job.farmId, job.id,
                tostring(pallets.fillTypeName), pallets.farmerId or 0)
            vehicle:delete()
        end
    end
    if left == 0 then
        pallets.collected = true
    end
end

function TheContractorYardPallets:collectFinishedPallets()
    local tc = g_currentMission.TheContractor
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(tc.Jobs:getAllJobs(farm.farmId)) do
            if job.yardPallets ~= nil and job:isTerminal() and not job.yardPallets.collected then
                self:collectPallets(job)
            end
        end
    end
end

function TheContractorYardPallets:update(dt)
    if not g_currentMission:getIsServer() then
        return
    end
    self.collectMs = self.collectMs + dt
    if self.collectMs >= TheContractorYardPallets.COLLECT_CHECK_MS then
        self.collectMs = 0
        self:collectFinishedPallets()
    end
end

-- A miss (server) -------------------------------------------------------------------------

-- From Jobs:missJob, before anything's released: how much of the load
-- neither reached the station nor is still in the job's pallets
-- (pallets.missingLiters, 0 unless it's more than THEFT_ALLOWANCE of the
-- load). A pallet that's gone (sold elsewhere, put in a shed) is missing.
-- Nothing's judged for pallets never put out.
function TheContractorYardPallets:judgeMiss(job)
    local pallets = job.yardPallets
    pallets.missingLiters = 0
    if not pallets.spawned then
        return 0
    end
    local inPallets = TheContractorYardPallets.getPalletLoad(pallets)
    local missing = math.max(0, (pallets.liters or 0) - job.deliveredLiters - inPallets)
    if missing > (pallets.liters or 0) * TheContractorYardPallets.THEFT_ALLOWANCE then
        pallets.missingLiters = math.floor(missing)
    end
    TCLog.info("TheContractor: farm %d job %d missed: %.0f l of pallets, %.0f delivered, %.0f still in them, %.0f l taken",
        job.farmId, job.id, pallets.liters or 0, job.deliveredLiters, inPallets, pallets.missingLiters)
    return pallets.missingLiters
end

-- Jobs:missJob's penalty: THEFT_REPUTATION more if the pallets were taken.
function TheContractorYardPallets.getTheftPenalty(job)
    if job.yardPallets == nil or (job.yardPallets.missingLiters or 0) <= 0 then
        return 0
    end
    return TheContractorYardPallets.THEFT_REPUTATION
end

-- What the claim comes to: the missing litres at the station's price today
-- (or the day of the offer, if it's gone). A vanilla price, so not scaled.
function TheContractorYardPallets.getClaimAmount(job)
    local pallets = job.yardPallets
    local price = TheContractorYardHaul.getStationPrice(TCHaulage.resolveDeliveryStation(job),
        TheContractorYardPallets.getFillTypeIndex(pallets))
    if price <= 0 then
        price = pallets.pricePerLiter or 0
    end
    return math.floor((pallets.missingLiters or 0) * price + 0.5)
end

-- From Jobs:missJob, after the logbook entry's written: pallets that were
-- taken cost a claim (uninsured), on the entry, and the farmer's opinion
-- falls by THEFT_RELATIONSHIP more.
function TheContractorYardPallets:onJobMissed(job)
    local pallets = job.yardPallets
    if (pallets.missingLiters or 0) <= 0 then
        return
    end
    local tc = g_currentMission.TheContractor
    local farmId = job.farmId
    local amount = TheContractorYardPallets.getClaimAmount(job)
    local paid = tc.Claims:chargeClaim(farmId, amount, false)
    tc.Claims:addToJobLog(farmId, job.id, { cause = "palletsTaken", amount = amount, paid = paid, insured = false,
        reputationPenalty = TheContractorYardPallets.THEFT_REPUTATION })
    tc.Relationships:adjust(farmId, job.customerId, -TheContractorYardPallets.THEFT_RELATIONSHIP, "palletsTaken")

    local fillTypeIndex = TheContractorYardPallets.getFillTypeIndex(pallets)
    tc.Inbox:postMessage(farmId, TheContractorYardPallets.CLAIM_KIND, "tc_yardPallets_claimTitle",
        "tc_yardPallets_claimBody", { "$volume_" .. pallets.missingLiters,
            g_fillTypeManager:getFillTypeTitleByIndex(fillTypeIndex) or pallets.fillTypeName, "$money_" .. paid }, nil,
        { farmerId = pallets.farmerId })
    TCLog.info("TheContractor: farm %d job %d: %.0f l of %s pallets taken, claim of %.0f paid", farmId, job.id,
        pallets.missingLiters, tostring(pallets.fillTypeName), paid)
end

-- After a load (server) ------------------------------------------------------------------

-- Every machine (TCVehicleReplace): a pallet reloaded as a new object.
function TheContractorYardPallets:remapVehicle(oldId, newId)
    for _, farmJobs in pairs(g_currentMission.TheContractor.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            local ids = job.yardPallets ~= nil and job.yardPallets.vehicleIds or {}
            for i, vehicleId in ipairs(ids) do
                if vehicleId == oldId then
                    ids[i] = newId
                end
            end
        end
    end
end

-- TheContractor:resolveSavedVehicles: the pallets get their object ids back
-- (one gone stays gone), and a job taken on before they came out sends for
-- them again.
function TheContractorYardPallets:resolveSavedVehicles()
    local tc = g_currentMission.TheContractor
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(tc.Jobs:getAllJobs(farm.farmId)) do
            local pallets = job.yardPallets
            if pallets ~= nil then
                local ids, uniqueIds = {}, {}
                for _, uniqueId in ipairs(pallets.uniqueIds or {}) do
                    local vehicleId = TCVehicleIds.getObjectId(uniqueId)
                    if vehicleId ~= nil then
                        table.insert(ids, vehicleId)
                        table.insert(uniqueIds, uniqueId)
                    end
                end
                pallets.vehicleIds, pallets.uniqueIds = ids, uniqueIds
                if TheContractorYardPallets.isSpawnWanted(job) then
                    -- Some may have loaded before the save: they go, and the
                    -- lot comes out again.
                    for _, vehicle in ipairs(TheContractorYardPallets.getPallets(pallets)) do
                        vehicle:delete()
                    end
                    pallets.loading = nil
                    self:spawnPallets(job)
                end
            end
        end
    end
    TheContractorRepairContracts.clearCache()
end

-- Sync and saves (with the job) -------------------------------------------------------------

local STRING_FIELDS = { "fillTypeName", "reason" }
local FLOAT_FIELDS = { "palletLiters", "liters", "palletWidth", "palletLength", "x", "z", "rotY", "width", "length",
    "pricePerLiter" }
local INT_FIELDS = { "farmerId", "yardFarmlandId", "count" }

-- What clients hold: all but the pallets' uniqueIds and the server's
-- bookkeeping (spawned, missing, collected).
function TheContractorYardPallets.writeStream(streamId, pallets)
    if streamWriteBool(streamId, pallets ~= nil) then
        for _, name in ipairs(STRING_FIELDS) do
            streamWriteString(streamId, pallets[name] or "")
        end
        for _, name in ipairs(FLOAT_FIELDS) do
            streamWriteFloat32(streamId, pallets[name] or 0)
        end
        for _, name in ipairs(INT_FIELDS) do
            streamWriteInt32(streamId, pallets[name] or 0)
        end
        TheContractorYardPallets.writeVehicleIds(streamId, pallets.vehicleIds)
    end
end

function TheContractorYardPallets.readStream(streamId)
    if not streamReadBool(streamId) then
        return nil
    end
    local pallets = {}
    for _, name in ipairs(STRING_FIELDS) do
        pallets[name] = streamReadString(streamId)
    end
    for _, name in ipairs(FLOAT_FIELDS) do
        pallets[name] = streamReadFloat32(streamId)
    end
    for _, name in ipairs(INT_FIELDS) do
        pallets[name] = streamReadInt32(streamId)
    end
    pallets.vehicleIds = TheContractorYardPallets.readVehicleIds(streamId)
    return pallets
end

function TheContractorYardPallets.writeVehicleIds(streamId, vehicleIds)
    streamWriteInt32(streamId, #(vehicleIds or {}))
    for _, vehicleId in ipairs(vehicleIds or {}) do
        streamWriteInt32(streamId, vehicleId)
    end
end

function TheContractorYardPallets.readVehicleIds(streamId)
    local ids = {}
    for _ = 1, streamReadInt32(streamId) do
        table.insert(ids, streamReadInt32(streamId))
    end
    return ids
end

-- The pallets by uniqueId (TCVehicleIds), turned back into object ids by
-- resolveSavedVehicles. The job's litres are haulage's, saved by Jobs.
function TheContractorYardPallets.saveToXML(xmlFile, key, pallets)
    for _, name in ipairs(STRING_FIELDS) do
        setXMLString(xmlFile, key .. "#" .. name, pallets[name] or "")
    end
    for _, name in ipairs(FLOAT_FIELDS) do
        setXMLFloat(xmlFile, key .. "#" .. name, pallets[name] or 0)
    end
    for _, name in ipairs(INT_FIELDS) do
        setXMLInt(xmlFile, key .. "#" .. name, pallets[name] or 0)
    end
    local index = 0
    for i, vehicleId in ipairs(pallets.vehicleIds or {}) do
        local uniqueId = TCVehicleIds.getUniqueId(vehicleId) or (pallets.uniqueIds or {})[i]
        if uniqueId ~= nil and uniqueId ~= "" then
            setXMLString(xmlFile, string.format("%s.pallet(%d)#uniqueId", key, index), uniqueId)
            index = index + 1
        end
    end
    if pallets.spawned then
        setXMLBool(xmlFile, key .. "#spawned", true)
    end
    if pallets.collected then
        setXMLBool(xmlFile, key .. "#collected", true)
    end
    if (pallets.missingLiters or 0) > 0 then
        setXMLFloat(xmlFile, key .. "#missingLiters", pallets.missingLiters)
    end
end

function TheContractorYardPallets.loadFromXML(xmlFile, key)
    if not hasXMLProperty(xmlFile, key) then
        return nil
    end
    local pallets = { vehicleIds = {}, uniqueIds = {} }
    for _, name in ipairs(STRING_FIELDS) do
        pallets[name] = getXMLString(xmlFile, key .. "#" .. name) or ""
    end
    for _, name in ipairs(FLOAT_FIELDS) do
        pallets[name] = getXMLFloat(xmlFile, key .. "#" .. name) or 0
    end
    for _, name in ipairs(INT_FIELDS) do
        pallets[name] = getXMLInt(xmlFile, key .. "#" .. name) or 0
    end
    local index = 0
    while true do
        local uniqueId = getXMLString(xmlFile, string.format("%s.pallet(%d)#uniqueId", key, index))
        if uniqueId == nil then
            break
        end
        table.insert(pallets.uniqueIds, uniqueId)
        index = index + 1
    end
    pallets.spawned = getXMLBool(xmlFile, key .. "#spawned") == true
    pallets.collected = getXMLBool(xmlFile, key .. "#collected") == true
    pallets.missingLiters = getXMLFloat(xmlFile, key .. "#missingLiters") or 0
    return pallets
end

-- Nothing of its own to save or send: its state travels with the jobs.
function TheContractorYardPallets:writeInitialClientState(streamId, connection)
end

function TheContractorYardPallets:readInitialClientState(streamId, connection)
end
