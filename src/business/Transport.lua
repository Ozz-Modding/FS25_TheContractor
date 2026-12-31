-- Transport jobs (271-274): a farmer's things moved between the shop and
-- their yard. One sub-table, job.transport, whatever the kind.
--
-- A random event (068): a farmer who's replaced a worn machine (229) asks
-- the farm to move the machines. Three kinds, each its own job type:
--   machineDelivery (271): the new one, from the shop to their yard.
--   machineCollection (272): the old one, from their yard to the shop.
--   machineExchange (272): both, in either order.
-- The fleet record is changed at the month's end as ever; the job's only
-- about who moves the machines, so if it's declined, lapses or is missed,
-- the dealer has done it and nothing else happens. The old one has no record
-- any more: its model, hours and age are kept with the job.
--
-- When: only for a machine replaced as this month began (self.replaced, the
-- server's), OFFER_CHANCE of a call for each, at most MAX_RATE a month
-- between the companies, in TRIGGER_HOURS, one at a time per farm and one
-- job in a yard at a time. Each kind's as likely as the others; one that
-- there's no room for gives way to one there is. The farmer has a yard no
-- player owns. Never an attachment (a header, a bale spike): it goes with
-- its machine.
--
-- The new machine is held (FarmerFleet.isMachineOut) from the offer until
-- its half's over. It comes out on accepting, at the shop's own spawn
-- places, where purchases appear too: with no room there it waits, tried
-- again every SHOP_RETRY_MS. The old one comes out in the yard on accepting,
-- on 100's queue as a loan arrival. A job with a machine that never came out
-- by the deadline costs the farm nothing (neverOut, Jobs:missJob).
--
-- Delivered: standing by itself in its marked area, in the yard or beside
-- the shop (pickShopArea): stopped, nobody in it, unhitched, nothing hitched
-- to it, off any trailer or forks. How it got there is the player's business:
-- driven, towed or on a low loader. Each half is done for good then (update),
-- and its machine's taken once nobody's near (queueLoanCollection), or at
-- once if it's standing where purchases appear. The new one's hours go on
-- its farmer's record.
--
-- Pay: LOAD_FEE plus RATE_PER_METER for the way there (and back, for both),
-- at the job pay rate setting (base, scaled live as job prices are).
--
-- 273's building materials (materialDelivery) are a kind with no halves:
-- pallets, each kept track of by itself, with an event of their own. All
-- that's only theirs is TheContractorMaterials', which this hands over to
-- wherever the kind matters (isMaterials).
--
-- State: job.transport, with the job (saved and sent), and self.replaced
-- (the server's, saved).

TheContractorTransport = {}
TheContractorTransport_mt = Class(TheContractorTransport)

TheContractorTransport.KIND = {
    MACHINE_DELIVERY = "machineDelivery",
    MACHINE_COLLECTION = "machineCollection",
    MACHINE_EXCHANGE = "machineExchange",
    MATERIAL_DELIVERY = "materialDelivery",
}
local KIND = TheContractorTransport.KIND

-- The kinds a replaced machine can be offered as, each as likely.
TheContractorTransport.MACHINE_KINDS = { KIND.MACHINE_DELIVERY, KIND.MACHINE_COLLECTION, KIND.MACHINE_EXCHANGE }

-- tcEvent trigger's words for them.
TheContractorTransport.CONSOLE_KINDS = { new = KIND.MACHINE_DELIVERY, old = KIND.MACHINE_COLLECTION,
    both = KIND.MACHINE_EXCHANGE }

-- One event and inbox kind for the three; a job's type is its kind.
TheContractorTransport.EVENT_TYPE = "machineDelivery"
TheContractorTransport.MESSAGE_KIND = "machineDelivery"

-- The halves of a job: the new machine to the yard and the old one to the
-- shop, and the job.transport fields each keeps its state in.
TheContractorTransport.HALF = {
    NEW = { xmlFilename = "xmlFilename", vehicleId = "vehicleId", uniqueId = "uniqueId", wasOut = "wasOut",
        done = "newDone" },
    OLD = { xmlFilename = "oldXmlFilename", vehicleId = "oldVehicleId", uniqueId = "oldUniqueId",
        wasOut = "oldWasOut", done = "oldDone" },
}
local HALF = TheContractorTransport.HALF

-- Expected calls for each machine replaced as the month began, and the most
-- in a month, shared by the companies.
TheContractorTransport.OFFER_CHANCE = 0.5
TheContractorTransport.MAX_RATE = 0.5
TheContractorTransport.TRIGGER_HOURS = { 7, 14 }

-- Due this many days from today (a range).
TheContractorTransport.DUE_DAYS = { 2, 3 }

-- Pay (base): per load, plus per metre from the shop to the yard.
TheContractorTransport.LOAD_FEE = 750
TheContractorTransport.RATE_PER_METER = 0.35

-- The marked areas, in the yard and beside the shop (metres): 124's marking.
TheContractorTransport.AREA_SIZE = 12
-- The shop's: this far from the spawn places, the nearest that's clear, with
-- no more than this between its corners' heights.
TheContractorTransport.SHOP_AREA_GAPS = { 1, 6, 12, 20, 30 }
TheContractorTransport.SHOP_AREA_MAX_STEP = 0.5
-- Left round the new machine's place when the old one's put in the yard.
TheContractorTransport.YARD_GAP = 2
-- Between tries at another yard spot for the old one.
TheContractorTransport.SPOT_RETRY_MS = 5000
-- The map's circle on the machine or the shop.
TheContractorTransport.MACHINE_MARKER_RADIUS = 12

-- Slower than this (km/h) is stopped.
TheContractorTransport.STOPPED_SPEED = 1
-- How far below a machine's root node (from 1 m above it) a trailer's deck
-- is looked for.
TheContractorTransport.DECK_RAY_LENGTH = 4

-- What TCTransportEvent sends besides the ids and what's done.
TheContractorTransport.STATE_FLOATS = { "shopX", "shopZ", "oldX", "oldZ", "oldRotY" }

TheContractorTransport.CHECK_MS = 500
TheContractorTransport.SHOP_RETRY_MS = 5000
-- A model that won't load is given up after this many tries.
TheContractorTransport.MAX_LOAD_TRIES = 3

function TheContractorTransport.new()
    local self = {}
    setmetatable(self, TheContractorTransport_mt)

    -- Server: { farmerId, machineId, oldXmlFilename, oldHours, oldAge } for
    -- each machine replaced as this month began and not asked about yet.
    self.replaced = {}

    -- Server: tcEvent trigger machineDelivery [new|old|both] [role]
    -- [farmer], for one trigger.
    self.isForced = false
    self.forcedKind = nil
    self.forcedRole = nil
    self.forcedFarmerId = nil

    -- Server: jobId -> { isLoading, retryAt, tries } while its machine's
    -- waited for.
    self.spawns = {}
    self.checkMs = 0

    return self
end

function TheContractorTransport:clearForced()
    self.isForced = false
    self.forcedKind = nil
    self.forcedRole = nil
    self.forcedFarmerId = nil
end

-- Every machine, at load, before the save loads (068).
function TheContractorTransport:register(randomEvents, inbox)
    randomEvents:registerEventType(TheContractorTransport.EVENT_TYPE, {
        l10nKey = "tc_machineDelivery_eventName",
        jobTypes = TheContractorTransport.MACHINE_KINDS,
        cooldownPeriods = 0,
        triggerHours = TheContractorTransport.TRIGGER_HOURS,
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
            details = "[new|old|both] [role] [farmer]",
            prepareTrigger = function(farmId, details)
                return self:prepareTrigger(details)
            end,
            clearTrigger = function()
                self:clearForced()
            end,
        },
    })

    inbox:registerMessageKind(TheContractorTransport.MESSAGE_KIND, {
        endsWithJob = true,
        category = "job",
        chipTone = "info",
        getArgs = function(message)
            return TheContractorTransport.getOfferArgs(message)
        end,
    })
end

-- Reading (every machine) -------------------------------------------------------------

local function isTakenOn(job)
    return job.state == TheContractorJob.STATE.ACCEPTED or job.state == TheContractorJob.STATE.ALLOCATED or
        job.state == TheContractorJob.STATE.IN_PROGRESS
end

-- 273: whether it's a farmer's building materials (TheContractorMaterials).
function TheContractorTransport.isMaterials(transport)
    return transport ~= nil and transport.kind == KIND.MATERIAL_DELIVERY
end

function TheContractorTransport.hasHalf(transport, half)
    if TheContractorTransport.isMaterials(transport) then
        return false
    elseif half == HALF.NEW then
        return transport.kind ~= KIND.MACHINE_COLLECTION
    end
    return transport.kind ~= KIND.MACHINE_DELIVERY
end

-- The halves of a job, the new machine's first.
function TheContractorTransport.getHalves(transport)
    local halves = {}
    for _, half in ipairs({ HALF.NEW, HALF.OLD }) do
        if TheContractorTransport.hasHalf(transport, half) then
            table.insert(halves, half)
        end
    end
    return halves
end

-- Whether a half's still to do.
function TheContractorTransport.isHalfOpen(transport, half)
    return TheContractorTransport.hasHalf(transport, half) and not transport[half.done]
end

-- A half's machine's name, from this game's store.
function TheContractorTransport.getHalfTitle(transport, half)
    return TheContractorFarmerFleet.getModelName(transport[half.xmlFilename])
end

-- The job's machine's name for its title, or nil with both, or with
-- materials: neither alone says what the job is.
function TheContractorTransport.getTitle(transport)
    if transport.kind == KIND.MACHINE_EXCHANGE or TheContractorTransport.isMaterials(transport) then
        return nil
    end
    return TheContractorTransport.getHalfTitle(transport, TheContractorTransport.getHalves(transport)[1])
end

-- Whether a half of a job that's taken on is still waiting for its machine.
function TheContractorTransport.isHalfWaiting(job, half)
    return isTakenOn(job) and TheContractorTransport.isHalfOpen(job.transport, half) and
        (job.transport[half.vehicleId] or 0) == 0
end

-- Whether a job that's taken on is still waiting for its new machine, or any
-- of its materials, at the shop.
function TheContractorTransport.isWaiting(job)
    if TheContractorTransport.isMaterials(job.transport) then
        return isTakenOn(job) and TheContractorMaterials.isWaiting(job.transport)
    end
    return job.transport ~= nil and TheContractorTransport.isHalfWaiting(job, HALF.NEW)
end

-- Whether one of a job's two machines is done and the other isn't.
function TheContractorTransport.isHalfDone(job)
    local transport = job.transport
    return transport ~= nil and transport.kind == KIND.MACHINE_EXCHANGE and isTakenOn(job) and
        (transport.newDone == true) ~= (transport.oldDone == true)
end

-- What a half's machine is called on a row or in a list: the plain machine,
-- or the new or old one when there are both.
function TheContractorTransport.getLabelKey(transport, half)
    if transport.kind ~= KIND.MACHINE_EXCHANGE then
        return "tc_jobDetails_machine"
    end
    return half == HALF.NEW and "tc_machineDelivery_newLabel" or "tc_machineDelivery_oldLabel"
end

-- Where a half's got to, or nil when there's nothing to say but its name.
function TheContractorTransport.getStatusKey(job, half)
    if job.transport[half.done] then
        return "tc_machineDelivery_doneValue"
    elseif TheContractorTransport.isHalfWaiting(job, half) then
        return half == HALF.NEW and "tc_machineDelivery_waitingValue" or "tc_machineDelivery_oldWaitingValue"
    end
    return nil
end

-- The details' rows (the inbox, the Jobs tab and Job details), one for each
-- machine, the new one's first: { labelKey, value }, its name and how it's
-- got on. At most two (273: one for each material).
function TheContractorTransport.getRows(job)
    local T = TheContractorTransport
    if T.isMaterials(job.transport) then
        return TheContractorMaterials.getRows(job.transport)
    end
    local rows = {}
    for _, half in ipairs(T.getHalves(job.transport)) do
        local value, statusKey = T.getHalfTitle(job.transport, half), T.getStatusKey(job, half)
        if statusKey ~= nil then
            value = string.format("%s (%s)", value, g_i18n:getText(statusKey))
        end
        table.insert(rows, { labelKey = T.getLabelKey(job.transport, half), value = value })
    end
    return rows
end

-- A half's machine, if it's out (every machine that has it).
function TheContractorTransport.getVehicle(transport, half)
    local vehicleId = transport ~= nil and transport[half.vehicleId] or nil
    local vehicle = vehicleId ~= nil and vehicleId ~= 0 and NetworkUtil.getObject(vehicleId) or nil
    if vehicle == nil or vehicle.isDeleted then
        return nil
    end
    return vehicle
end

-- For the contract vehicles: the ids of the machines (or pallets) that are
-- out.
function TheContractorTransport.getVehicleIds(transport)
    if TheContractorTransport.isMaterials(transport) then
        return TheContractorMaterials.getVehicleIds(transport)
    end
    local ids = {}
    for _, half in pairs(HALF) do
        if transport ~= nil and (transport[half.vehicleId] or 0) ~= 0 then
            table.insert(ids, transport[half.vehicleId])
        end
    end
    return ids
end

-- Where a half's machine goes, as 124's areas are, while the job's taken on
-- and it isn't there yet: the marked area in the yard, or beside the shop
-- (isFloor: it may be on paving, over the ground).
function TheContractorTransport.getDropArea(job, half)
    local transport = job.transport
    if transport == nil or not isTakenOn(job) or not TheContractorTransport.isHalfOpen(transport, half) then
        return nil
    end
    local size = TheContractorTransport.AREA_SIZE
    if half == HALF.NEW then
        return { x = transport.x, z = transport.z, rotY = transport.rotY, width = size, length = size, noIcon = true }
    end
    return { x = transport.dropX, z = transport.dropZ, rotY = transport.dropRotY, width = size, length = size,
        noIcon = true, isFloor = true }
end

-- The markings on the ground (YardBales): key -> area.
function TheContractorTransport.getMarkedAreas(job)
    if TheContractorTransport.isMaterials(job.transport) then
        return { [job.id .. "_yard"] = isTakenOn(job) and TheContractorMaterials.getDropArea(job.transport) or nil }
    end
    return {
        [job.id .. "_yard"] = TheContractorTransport.getDropArea(job, HALF.NEW),
        [job.id .. "_shop"] = TheContractorTransport.getDropArea(job, HALF.OLD),
    }
end

-- The map's circles (TCJobHotspots) and Tag Place's (TCJobTag), while the
-- job's taken on: newMachine (the shop until it's out) and yard while the new
-- one's to do, oldMachine (its yard spot until it's out) and shop while the
-- old one is. 273: materials (where they are) and yard. Each { x, z, radius }
-- or nil.
function TheContractorTransport.getSpots(job)
    local T = TheContractorTransport
    local transport = job.transport
    local spots = {}
    if transport == nil or not isTakenOn(job) then
        return spots
    elseif T.isMaterials(transport) then
        return TheContractorMaterials.getSpots(transport)
    end
    local function add(half, x, z, machineKey, areaKey)
        local area = T.getDropArea(job, half)
        if area == nil then
            return
        end
        local vehicle = T.getVehicle(transport, half)
        if vehicle ~= nil and vehicle.rootNode ~= nil then
            local _
            x, _, z = getWorldTranslation(vehicle.rootNode)
        end
        spots[machineKey] = { x = x, z = z, radius = T.MACHINE_MARKER_RADIUS }
        -- The circle just covers the area (124's drop area, likewise).
        spots[areaKey] = { x = area.x, z = area.z, radius = T.AREA_SIZE * math.sqrt(2) }
    end
    add(HALF.NEW, transport.shopX, transport.shopZ, "newMachine", "yard")
    add(HALF.OLD, transport.oldX, transport.oldZ, "oldMachine", "shop")
    return spots
end

-- A model's weight in tonnes, from the store as the shop shows it, or nil.
function TheContractorTransport.getMass(xmlFilename)
    local storeItem = g_storeManager:getItemByXMLFilename(xmlFilename)
    if storeItem == nil or StoreItemUtil == nil or StoreItemUtil.loadSpecsFromXML == nil or Vehicle == nil or
            Vehicle.getSpecValueWeight == nil then
        return nil
    end
    StoreItemUtil.loadSpecsFromXML(storeItem)
    if storeItem.specs == nil then
        return nil
    end
    return (Vehicle.getSpecValueWeight(storeItem, nil, nil, nil, true))
end

-- "2.5 x 5.1 m, 8.4 t", without the weight if the store doesn't know it.
function TheContractorTransport.getSizeText(xmlFilename, width, length)
    local text = string.format("%s x %s m", tostring(width or "?"), tostring(length or "?"))
    local mass = TheContractorTransport.getMass(xmlFilename)
    return mass ~= nil and string.format("%s, %s", text, g_i18n:formatMass(mass)) or text
end

-- The offer's args: the machine (both, for an exchange), how it can be moved
-- and its size (a sentence), then the farmer's name (112). The message holds
-- { network filename, "drive" or "tow", width, length }, then its kind (none
-- before 272: a delivery) and an exchange's old machine's filename, width and
-- length, so each client words its own.
function TheContractorTransport.getOfferArgs(message)
    local T = TheContractorTransport
    local args = message.args
    local xmlFilename = NetworkUtil.convertFromNetworkFilename(args[1])
    local isDrive = args[2] == "drive"
    local size = T.getSizeText(xmlFilename, args[3], args[4])
    local customer = g_currentMission.TheContractor.Inbox:getMessageCustomer(message)
    local name = customer ~= nil and customer.name or g_i18n:getText("tc_inbox_customerUnknown")
    if args[5] == KIND.MACHINE_EXCHANGE then
        local oldXmlFilename = NetworkUtil.convertFromNetworkFilename(args[6])
        return {
            TheContractorFarmerFleet.getModelName(xmlFilename),
            TheContractorFarmerFleet.getModelName(oldXmlFilename),
            string.format(g_i18n:getText(isDrive and "tc_machineExchange_drive" or "tc_machineExchange_tow"), size,
                T.getSizeText(oldXmlFilename, args[7], args[8])),
            name,
        }
    end
    return {
        TheContractorFarmerFleet.getModelName(xmlFilename),
        string.format(g_i18n:getText(isDrive and "tc_machineDelivery_drive" or "tc_machineDelivery_tow"), size),
        name,
    }
end

-- What's been replaced (server) ------------------------------------------------------------

-- FarmerFleet.onMonthPassed: a new month, so last month's are delivered.
function TheContractorTransport:onMonthPassed()
    self.replaced = {}
end

-- FarmerFleet, a farmer's machine replaced (229): one that stands by itself
-- can be asked about this month. old: what it was, { xmlFilename, hours,
-- ageMonths }.
function TheContractorTransport:onMachineReplaced(farmer, machine, old)
    if machine.attachedTo == nil then
        table.insert(self.replaced, { farmerId = farmer.id, machineId = machine.id,
            oldXmlFilename = old ~= nil and old.xmlFilename or nil, oldHours = old ~= nil and old.hours or nil,
            oldAge = old ~= nil and old.ageMonths or nil })
    end
end

-- Expected calls a month of one farm (before the setting).
function TheContractorTransport:getRate()
    local T = TheContractorTransport
    local companies = 0
    for _ in pairs(g_currentMission.TheContractor.Company.companyNames) do
        companies = companies + 1
    end
    return math.min(T.MAX_RATE, #self.replaced * T.OFFER_CHANCE) / math.max(1, companies)
end

-- The machines that could be asked about, as self.replaced. From the
-- console, any that stands by itself, replaced or not: the old one's then
-- the same model, worn out.
function TheContractorTransport:getMachines()
    if not self.isForced then
        return self.replaced
    end
    local machines = {}
    for _, farmer in ipairs(g_currentMission.TheContractor.Farmers:getFarmers()) do
        for _, machine in ipairs(farmer.machines or {}) do
            if machine.attachedTo == nil and (self.forcedRole == nil or machine.role == self.forcedRole) and
                    (self.forcedFarmerId == nil or farmer.id == self.forcedFarmerId) then
                local F = TheContractorFarmerFleet
                local hours = F.getReplaceHours(machine.role)
                local acres = TheContractorFarmers.getAcres(farmer, TheContractorFarmers.getLand())
                table.insert(machines, { farmerId = farmer.id, machineId = machine.id,
                    oldXmlFilename = machine.xmlFilename, oldHours = hours,
                    oldAge = F.deriveAgeMonths(machine.role, hours, acres) })
            end
        end
    end
    return machines
end

-- The farms with one of these on, and the farmers with any job in their yard.
function TheContractorTransport.getOpenJobs()
    local farms = {}
    for farmId, farmJobs in pairs(g_currentMission.TheContractor.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if job.transport ~= nil and not job:isTerminal() then
                farms[farmId] = true
            end
        end
    end
    local _, farmers = TheContractorYardBales.getOpenJobs()
    return farms, farmers
end

-- The shop (server) -------------------------------------------------------------------------

-- Loading data for a model at the shop's spawn places, or nil with no room
-- there now. usedPlaces: vanilla's own, or {} just to look.
function TheContractorTransport.getShopLoadingData(xmlFilename, usedPlaces)
    local storeItem = g_storeManager:getItemByXMLFilename(xmlFilename)
    local places = g_currentMission.storeSpawnPlaces
    if storeItem == nil or places == nil or #places == 0 then
        return nil
    end
    local loadingData = VehicleLoadingData.new()
    loadingData:setStoreItem(storeItem)
    TCStoreConfigurations.apply(loadingData, storeItem)
    if not loadingData:setLoadingPlace(places, usedPlaces) then
        return nil
    end
    return loadingData
end

-- Where a model would come out at the shop now: x, z, or nil with no room.
function TheContractorTransport.findShopSpot(xmlFilename)
    local loadingData = TheContractorTransport.getShopLoadingData(xmlFilename, {})
    if loadingData == nil then
        return nil
    end
    return loadingData.position[1], loadingData.position[3]
end

-- The shop's spawn places as areas (TCYardBays'), where purchases appear.
function TheContractorTransport.getSpawnAreas()
    local areas = {}
    for _, place in ipairs(g_currentMission.storeSpawnPlaces or {}) do
        local rotY = MathUtil.getYRotationFromDirection(place.dirPerpX, place.dirPerpZ)
        table.insert(areas, TCYardBays.makeArea(place.startX + place.dirX * place.width * 0.5,
            place.startZ + place.dirZ * place.width * 0.5, rotY, place.width, place.length))
    end
    return areas
end

-- Whether a point's on one of them.
function TheContractorTransport.isOnSpawnPlace(x, z)
    return TCYardBays.overlapsAny(TheContractorTransport.getSpawnAreas(), TCYardBays.makeArea(x, z, 0, 0, 0))
end

-- Whether an area beside the shop will do: off the spawn places and any
-- field, dry, about level, and nothing solid on it. baseY: the height the
-- purchases appear at.
function TheContractorTransport.isShopAreaClear(x, z, rotY, baseY, spawnAreas, width, length)
    local T = TheContractorTransport
    if TCYardBays.overlapsAny(spawnAreas, TCYardBays.makeArea(x, z, rotY, width, length)) then
        return false
    end
    local y = TCZoneOutlines.getFloorY(x, z, baseY, true)
    local vX, vZ = math.sin(rotY), math.cos(rotY)
    local low, high = y, y
    for _, corner in ipairs({ { 0, 0 }, { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }) do
        local across, along = corner[1] * width * 0.5, corner[2] * length * 0.5
        local cx = x + vZ * across + vX * along
        local cz = z - vX * across + vZ * along
        local cy = TCZoneOutlines.getFloorY(cx, cz, baseY, true)
        low, high = math.min(low, cy), math.max(high, cy)
        if FSDensityMapUtil.getFieldDataAtWorldPosition(cx, cy, cz) or
                PlacementUtil.isInsideRestrictedZone(g_currentMission.restrictedZones or {}, cx, cy, cz, true) then
            return false
        end
    end
    return high - low <= T.SHOP_AREA_MAX_STEP and TCParking.isAreaClear(x, z, rotY, width, length, nil, y)
end

-- The clear area (AREA_SIZE square, or width x length) nearest the spawn
-- places that doesn't block them, off their ends first, then in front of and
-- behind them: x, z, rotY, and the height the purchases appear at there. nil
-- with none, or on a map with no shop.
function TheContractorTransport.findShopArea(width, length)
    local T = TheContractorTransport
    width, length = width or T.AREA_SIZE, length or T.AREA_SIZE
    local places = g_currentMission.storeSpawnPlaces or {}
    local spawnAreas = T.getSpawnAreas()
    for _, gap in ipairs(T.SHOP_AREA_GAPS) do
        for _, place in ipairs(places) do
            local rotY = MathUtil.getYRotationFromDirection(place.dirPerpX, place.dirPerpZ)
            local off, across = width * 0.5 + gap, (place.length + length) * 0.5 + gap
            for _, spot in ipairs({ { -off, 0 }, { place.width + off, 0 }, { place.width * 0.5, across },
                { place.width * 0.5, -across } }) do
                local x = place.startX + place.dirX * spot[1] + place.dirPerpX * spot[2]
                local z = place.startZ + place.dirZ * spot[1] + place.dirPerpZ * spot[2]
                if T.isShopAreaClear(x, z, rotY, place.startY, spawnAreas, width, length) then
                    return x, z, rotY, place.startY
                end
            end
        end
    end
    return nil
end

-- Where a machine's left at the shop: a clear area beside it, or with none,
-- the middle of the first spawn place (what's left there goes at once,
-- collectHalf). x, z, rotY, or nil on a map with no shop.
function TheContractorTransport.pickShopArea()
    local x, z, rotY = TheContractorTransport.findShopArea()
    if x ~= nil then
        return x, z, rotY
    end
    local place = (g_currentMission.storeSpawnPlaces or {})[1]
    if place == nil then
        return nil
    end
    TCLog.info("TheContractor: machineDelivery: nowhere clear beside the shop, using its spawn place")
    return place.startX + place.dirX * place.width * 0.5, place.startZ + place.dirZ * place.width * 0.5,
        MathUtil.getYRotationFromDirection(place.dirPerpX, place.dirPerpZ)
end

-- Who can ask (server) ---------------------------------------------------------------------

-- The ground in the yard kept for the new machine when the old one's place
-- is picked: { area } or {}.
function TheContractorTransport.getKeptAreas(transport)
    local T = TheContractorTransport
    local model = T.isHalfOpen(transport, HALF.NEW) and
        TheContractorFarmerFleet.getSizeModel(transport.xmlFilename) or nil
    if model == nil then
        return {}
    end
    return { TCYardBays.makeArea(transport.x, transport.z, transport.rotY, model.width + T.YARD_GAP,
        model.length + T.YARD_GAP) }
end

-- The job for a machine as one of the kinds: { farmer, transport (the job's
-- to be), isDrivable, model, oldModel }, or nil and why not. entry: one of
-- getMachines'.
function TheContractorTransport.getRequest(entry, kind)
    local T = TheContractorTransport
    local F = TheContractorFarmerFleet
    local farmer = g_currentMission.TheContractor.Farmers:getPerson(entry.farmerId)
    local machine = F.getMachine(farmer, entry.machineId)
    if machine == nil or farmer.isOfficial then
        return nil, "the farmer or the machine is gone"
    end
    local yardFarmlandId = TheContractorFieldBreakdowns.getUsableYard(farmer)
    if yardFarmlandId == nil then
        return nil, "no yard of their own"
    end
    local transport = { kind = kind, farmerId = farmer.id, yardFarmlandId = yardFarmlandId, machineId = 0 }
    local request = { farmer = farmer, transport = transport, isDrivable = F.isDrivable(machine) }
    if T.hasHalf(transport, HALF.NEW) then
        local model = F.getSizeModel(machine.xmlFilename)
        if model == nil then
            return nil, "its model is gone"
        elseif F.isAnyOut(farmer, machine) then
            return nil, "the machine is out already"
        end
        request.model = model
        transport.machineId, transport.xmlFilename = machine.id, machine.xmlFilename
        transport.shopX, transport.shopZ = T.findShopSpot(machine.xmlFilename)
        if transport.shopX == nil then
            return nil, "no room for it at the shop"
        end
        transport.x, transport.z, transport.rotY = TheContractorFieldBreakdowns.pickYardSpot(yardFarmlandId, model,
            math.random)
        if transport.x == nil then
            return nil, "no room for it in the yard"
        end
    end
    if T.hasHalf(transport, HALF.OLD) then
        local model = entry.oldXmlFilename ~= nil and F.getSizeModel(entry.oldXmlFilename) or nil
        if model == nil then
            return nil, "the old machine's model is gone"
        end
        request.oldModel = model
        transport.oldXmlFilename = entry.oldXmlFilename
        transport.oldHours, transport.oldAge = entry.oldHours or 0, entry.oldAge or 0
        transport.dropX, transport.dropZ, transport.dropRotY = T.pickShopArea()
        if transport.dropX == nil then
            return nil, "no shop on the map"
        end
        transport.oldX, transport.oldZ, transport.oldRotY = TheContractorFieldBreakdowns.pickYardSpot(yardFarmlandId,
            model, math.random, T.getKeptAreas(transport))
        if transport.oldX == nil then
            return nil, "no room for the old machine in the yard"
        end
    end
    return request
end

-- The kinds to try for a machine, in order: one of the three, then the other
-- of the single ones that there may be room for. The console's own, if it
-- named one. 282: only those the company wants (none wanted is only ever the
-- console, which gets them all).
function TheContractorTransport:getKindsToTry(random, farmId)
    if self.forcedKind ~= nil then
        return { self.forcedKind }
    end
    local all = TheContractorJobGeneration.getWantedTypes(farmId, TheContractorTransport.MACHINE_KINDS)
    if #all == 0 then
        all = TheContractorTransport.MACHINE_KINDS
    end
    local kinds = { all[math.min(#all, math.floor(random() * #all) + 1)] }
    for _, kind in ipairs(all) do
        if kind ~= kinds[1] and kind ~= KIND.MACHINE_EXCHANGE then
            table.insert(kinds, kind)
        end
    end
    return kinds
end

-- canTrigger (068): { farmerId, machineId, kind, oldXmlFilename, oldHours,
-- oldAge }, or nil. A machine that won't do gives way to another.
function TheContractorTransport:pickRequest(farmId)
    local tc = g_currentMission.TheContractor
    local openFarms, openFarmers = TheContractorTransport.getOpenJobs()
    if openFarms[farmId] then
        TCLog.info("TheContractor: machineDelivery: farm %d has a machine to deliver already", farmId)
        return nil
    end
    local candidates, byFarmer = {}, {}
    for _, entry in ipairs(self:getMachines()) do
        local farmer = tc.Farmers:getPerson(entry.farmerId)
        local weight = farmer ~= nil and tc.Relationships:getOfferWeight(farmId, farmer.id) or 0
        if weight > 0 and not openFarmers[entry.farmerId] then
            local candidate = byFarmer[entry.farmerId]
            if candidate == nil then
                candidate = { farmer = farmer, weight = weight, entries = {} }
                byFarmer[entry.farmerId] = candidate
                table.insert(candidates, candidate)
            end
            table.insert(candidate.entries, entry)
        end
    end
    while #candidates > 0 do
        local farmer = TheContractorYardBales.pickWeighted(candidates, math.random)
        local candidate = byFarmer[farmer.id]
        local entry = table.remove(candidate.entries, math.random(1, #candidate.entries))
        for _, kind in ipairs(self:getKindsToTry(math.random, farmId)) do
            local request, problem = TheContractorTransport.getRequest(entry, kind)
            if request ~= nil then
                return { farmerId = entry.farmerId, machineId = entry.machineId, kind = kind,
                    oldXmlFilename = entry.oldXmlFilename, oldHours = entry.oldHours, oldAge = entry.oldAge }
            end
            TCLog.info("TheContractor: machineDelivery: farmer #%d's machine %d won't do (%s): %s", farmer.id,
                entry.machineId, kind, problem)
        end
        if #candidate.entries == 0 then
            for i, other in ipairs(candidates) do
                if other == candidate then
                    table.remove(candidates, i)
                    break
                end
            end
        end
    end
    TCLog.info("TheContractor: machineDelivery: none of the farmers can ask")
    return nil
end

-- The console's details: [new|old|both] [role] [farmer id or full name], in
-- any order.
function TheContractorTransport:prepareTrigger(details)
    self:clearForced()
    local roles = {}
    for _, role in pairs(TheContractorFarmerFleet.ROLE) do
        roles[string.lower(role)] = role
    end
    local rest = {}
    for _, detail in ipairs(details) do
        local role = roles[string.lower(detail)]
        local kind = TheContractorTransport.CONSOLE_KINDS[string.lower(detail)]
        if kind ~= nil then
            self.forcedKind = kind
        elseif role ~= nil then
            self.forcedRole = role
        else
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
    local names = {}
    for _, role in pairs(roles) do
        table.insert(names, role)
    end
    table.sort(names)
    return "Usage: tcEvent trigger machineDelivery [new|old|both] [role] [farmer id or name] (tcFarmer list). Roles: " ..
        table.concat(names, ", ")
end

-- The offer (server) ---------------------------------------------------------------------

-- The fee (base): LOAD_FEE plus RATE_PER_METER over distance, at the job pay
-- rate.
function TheContractorTransport.getBasePrice(distance, payMultiplier)
    local T = TheContractorTransport
    return math.floor((T.LOAD_FEE + (distance or 0) * T.RATE_PER_METER) * (payMultiplier or 1) + 0.5)
end

-- How far the machines go, the shop's own spots to the yard's: one way for
-- each machine.
function TheContractorTransport.getDistance(transport)
    local distance = 0
    if TheContractorTransport.hasHalf(transport, HALF.NEW) then
        distance = distance + math.sqrt((transport.shopX - transport.x) ^ 2 + (transport.shopZ - transport.z) ^ 2)
    end
    if TheContractorTransport.hasHalf(transport, HALF.OLD) then
        distance = distance +
            math.sqrt((transport.dropX - transport.oldX) ^ 2 + (transport.dropZ - transport.oldZ) ^ 2)
    end
    return distance
end

function TheContractorTransport:onAsked(incident)
    local tc = g_currentMission.TheContractor
    local T = TheContractorTransport
    local data = incident.data
    local request, problem = T.getRequest(data, data.kind or KIND.MACHINE_DELIVERY)
    local transport = request ~= nil and request.transport or nil
    local field = request ~= nil and TheContractorYardBales.getNearestField(request.farmer, transport.x or
        transport.oldX, transport.z or transport.oldZ) or nil
    if field == nil then
        TCLog.info("TheContractor: farm %d incident %d: farmer #%s's machine %s can't be moved: %s",
            incident.farmId, incident.id, tostring(data.farmerId), tostring(data.machineId), problem or "no field")
        return TheContractorRandomEvents.DONE
    end

    local deadlineDay = g_currentMission.environment.currentMonotonicDay + math.random(T.DUE_DAYS[1], T.DUE_DAYS[2])
    local job = tc.Jobs:createJob(incident.farmId, transport.kind, field:getId(), 1,
        TCCalendar.getPeriodFromDay(deadlineDay), TCCalendar.getDayInPeriodFromDay(deadlineDay),
        T.getBasePrice(T.getDistance(transport), tc.Settings:getJobPayMultiplier()), true, nil, deadlineDay, false, nil, nil, nil, nil,
        nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, transport)
    if job == nil then
        return TheContractorRandomEvents.DONE
    end
    for i = #self.replaced, 1, -1 do
        local entry = self.replaced[i]
        if entry.farmerId == data.farmerId and entry.machineId == data.machineId then
            table.remove(self.replaced, i)
        end
    end

    -- The machine it's about (the new one, for both), and the old one with it.
    local model = request.model or request.oldModel
    local args = { NetworkUtil.convertToNetworkFilename(transport.xmlFilename or transport.oldXmlFilename),
        request.isDrivable and "drive" or "tow", string.format("%.1f", model.width),
        string.format("%.1f", model.length), transport.kind }
    if transport.kind == KIND.MACHINE_EXCHANGE then
        table.insert(args, NetworkUtil.convertToNetworkFilename(transport.oldXmlFilename))
        table.insert(args, string.format("%.1f", request.oldModel.width))
        table.insert(args, string.format("%.1f", request.oldModel.length))
    end
    tc.Inbox:postMessage(incident.farmId, T.MESSAGE_KIND, "tc_" .. transport.kind .. "_offerTitle",
        "tc_" .. transport.kind .. "_offerBody", args, nil, { incidentId = incident.id, jobId = job.id })
    TCLog.info("TheContractor: farm %d job %d: farmer #%d asks for a %s, new %s, old %s, yard %d, shop area %s, %s, for %.0f",
        incident.farmId, job.id, transport.farmerId, transport.kind, tostring(transport.xmlFilename),
        tostring(transport.oldXmlFilename), transport.yardFarmlandId, tostring(transport.dropX),
        tostring(transport.dropZ), job:getPrice())
    return TheContractorRandomEvents.DONE
end

-- The machine (server) ----------------------------------------------------------------------

-- A machine that's a new object (a load, a reset) is told whose it is again,
-- so the hours it runs still go home. It came out with its record's hours.
local function tagVehicle(transport)
    local vehicle = TheContractorTransport.getVehicle(transport, HALF.NEW)
    local farmer = g_currentMission.TheContractor.Farmers:getPerson(transport.farmerId)
    local machine = TheContractorFarmerFleet.getMachine(farmer, transport.machineId)
    if vehicle ~= nil and machine ~= nil then
        vehicle.tcFleetMachine = { farmerId = transport.farmerId, machineId = transport.machineId,
            startMs = (machine.hours or 0) * 3600000 }
    end
end

-- Jobs:onJobAccepted: the new one comes out at the shop, the old one in the
-- yard.
function TheContractorTransport:onJobAccepted(job)
    if TheContractorTransport.isMaterials(job.transport) then
        g_currentMission.TheContractor.Materials:trySpawn(job)
        return
    end
    self:trySpawn(job)
    self:queueOld(job)
end

-- The old machine, sent for on 100's queue. It isn't on its farmer's record,
-- so it goes by machine 0.
function TheContractorTransport:queueOld(job)
    local transport = job.transport
    if not TheContractorTransport.isHalfWaiting(job, HALF.OLD) then
        return
    end
    local tc = g_currentMission.TheContractor
    local farmer = tc.Farmers:getPerson(transport.farmerId)
    local model = TheContractorFarmerFleet.getSizeModel(transport.oldXmlFilename)
    if farmer == nil or model == nil then
        TCLog.info("TheContractor: farm %d job %d: farmer #%s's old machine is gone", job.farmId, job.id,
            tostring(transport.farmerId))
        return
    end
    tc.RepairContracts:queueLoanArrival(job.farmId, job.id, farmer, { id = 0 }, model,
        { x = transport.oldX, z = transport.oldZ, rotY = transport.oldRotY,
            yardFarmlandId = transport.yardFarmlandId }, nil, "Transport")
end

-- RepairContracts: whether a loan arrival is still wanted.
function TheContractorTransport:isLoanWanted(entry)
    local job = g_currentMission.TheContractor.Jobs:getJob(entry.farmId, entry.jobId)
    return job ~= nil and job.transport ~= nil and TheContractorTransport.isHalfWaiting(job, HALF.OLD)
end

-- RepairContracts: its yard spot isn't clear: every SPOT_RETRY_MS, another.
function TheContractorTransport:retryLoanSpot(entry, model)
    local now = g_time or 0
    if entry.spotRetryAt ~= nil and now < entry.spotRetryAt then
        return false
    end
    entry.spotRetryAt = now + TheContractorTransport.SPOT_RETRY_MS
    local job = g_currentMission.TheContractor.Jobs:getJob(entry.farmId, entry.jobId)
    if job == nil or job.transport == nil then
        return false
    end
    local transport = job.transport
    local x, z, rotY = TheContractorFieldBreakdowns.pickYardSpot(transport.yardFarmlandId, model, math.random,
        TheContractorTransport.getKeptAreas(transport))
    if x == nil then
        return false
    end
    entry.x, entry.z, entry.rotY = x, z, rotY
    transport.oldX, transport.oldZ, transport.oldRotY = x, z, rotY
    return true
end

-- RepairContracts: the old machine's in the yard, with the hours and age it
-- had.
function TheContractorTransport:onLoanArrived(entry, vehicle, attachment)
    TheContractorRepairContracts.deleteVehicle(attachment)
    if not self:isLoanWanted(entry) then
        TheContractorRepairContracts.deleteVehicle(vehicle)
        return
    end
    local job = g_currentMission.TheContractor.Jobs:getJob(entry.farmId, entry.jobId)
    local transport = job.transport
    if vehicle.setOperatingTime ~= nil then
        vehicle:setOperatingTime((transport.oldHours or 0) * 3600000, true)
    end
    vehicle.age = transport.oldAge or 0
    transport.oldX, transport.oldZ, transport.oldRotY = entry.x, entry.z, entry.rotY
    transport.oldVehicleId = NetworkUtil.getObjectId(vehicle)
    transport.oldUniqueId = vehicle.getUniqueId ~= nil and vehicle:getUniqueId() or nil
    transport.oldWasOut = true
    self:sendState(job)
    TCLog.info("TheContractor: farm %d job %d: farmer #%d's old %s is out in their yard", job.farmId, job.id,
        transport.farmerId, vehicle:getFullName())
end

function TheContractorTransport:sendState(job)
    TheContractorRepairContracts.clearCache()
    if g_server ~= nil then
        g_server:broadcastEvent(TCTransportEvent.new(job.farmId, job.id, job.transport))
    end
end

-- The machine out at the shop, if it's wanted, isn't on its way and there's
-- room; else it's tried again (checkJob).
function TheContractorTransport:trySpawn(job)
    local T = TheContractorTransport
    local spawn = self.spawns[job.id] or { tries = 0 }
    self.spawns[job.id] = spawn
    local now = g_time or 0
    if not T.isWaiting(job) or spawn.isLoading or spawn.tries >= T.MAX_LOAD_TRIES or
            (spawn.retryAt ~= nil and now < spawn.retryAt) then
        return
    end
    spawn.retryAt = now + T.SHOP_RETRY_MS
    local loadingData = T.getShopLoadingData(job.transport.xmlFilename, g_currentMission.usedStorePlaces)
    if loadingData == nil then
        if not spawn.isBlocked then
            TCLog.info("TheContractor: farm %d job %d: no room at the shop for %s, waiting", job.farmId, job.id,
                tostring(job.transport.xmlFilename))
        end
        spawn.isBlocked = true
        return
    end
    spawn.isBlocked = false
    spawn.isLoading = true
    loadingData:setPropertyState(VehiclePropertyState.MISSION)
    loadingData:setOwnerFarmId(job.farmId)
    loadingData:load(self.onVehicleLoaded, self, { farmId = job.farmId, jobId = job.id })
end

function TheContractorTransport:onVehicleLoaded(vehicles, loadingState, args)
    local T = TheContractorTransport
    local job = g_currentMission.TheContractor.Jobs:getJob(args.farmId, args.jobId)
    local spawn = self.spawns[args.jobId]
    if spawn ~= nil then
        spawn.isLoading = false
    end
    local vehicle = vehicles ~= nil and vehicles[1] or nil
    local isLoaded = vehicle ~= nil and loadingState == VehicleLoadingState.OK
    if not isLoaded or job == nil or not T.isWaiting(job) then
        for _, loaded in ipairs(vehicles or {}) do
            loaded:delete()
        end
        if not isLoaded and spawn ~= nil then
            spawn.tries = spawn.tries + 1
            TCLog.warning("TheContractor: farm %d job %d: the farmer's machine didn't load (try %d)", args.farmId,
                args.jobId, spawn.tries)
        end
        return
    end
    self.spawns[args.jobId] = nil
    local transport = job.transport
    TheContractorFarmerFleet.applyToVehicle(vehicle, transport.farmerId, transport.machineId, true)
    transport.vehicleId = NetworkUtil.getObjectId(vehicle)
    transport.uniqueId = vehicle.getUniqueId ~= nil and vehicle:getUniqueId() or nil
    transport.wasOut = true
    if vehicle.rootNode ~= nil then
        local x, _, z = getWorldTranslation(vehicle.rootNode)
        transport.shopX, transport.shopZ = x, z
    end
    self:sendState(job)
    -- The host's own: the broadcast doesn't loop back.
    T.showReadyNotification(job)
    TCLog.info("TheContractor: farm %d job %d: farmer #%d's %s is out at the shop", job.farmId, job.id,
        transport.farmerId, vehicle:getFullName())
end

-- Clients (TCTransportEvent): a machine's out, or a half's done.
function TheContractorTransport:applyState(farmId, jobId, state)
    local T = TheContractorTransport
    local job = g_currentMission.TheContractor.Jobs:getJob(farmId, jobId)
    if job == nil or job.transport == nil then
        return
    end
    local transport = job.transport
    if T.isMaterials(transport) then
        transport.shopX, transport.shopZ = state.shopX, state.shopZ
        TheContractorMaterials.applyPallets(job, state.pallets or {})
        TheContractorRepairContracts.clearCache()
        return
    end
    local wasOut, wasHalfDone = (transport.vehicleId or 0) ~= 0, T.isHalfDone(job)
    for _, name in ipairs(T.STATE_FLOATS) do
        transport[name] = state[name]
    end
    transport.vehicleId = state.vehicleId ~= 0 and state.vehicleId or nil
    transport.oldVehicleId = state.oldVehicleId ~= 0 and state.oldVehicleId or nil
    transport.newDone, transport.oldDone = state.newDone == true, state.oldDone == true
    TheContractorRepairContracts.clearCache()
    if transport.vehicleId ~= nil and not wasOut then
        T.showReadyNotification(job)
    end
    if not wasHalfDone then
        T.showHalfNotification(job)
    end
end

-- One of two machines done: what's left.
function TheContractorTransport.showHalfNotification(job)
    if job.farmId ~= g_currentMission:getFarmId() or not TheContractorTransport.isHalfDone(job) then
        return
    end
    local isNewDone = job.transport.newDone == true
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_OK,
        string.format(g_i18n:getText(isNewDone and "tc_machineExchange_newDoneNotification" or
            "tc_machineExchange_oldDoneNotification"),
            TheContractorTransport.getHalfTitle(job.transport, isNewDone and HALF.OLD or HALF.NEW)))
end

function TheContractorTransport.showReadyNotification(job)
    if job.farmId ~= g_currentMission:getFarmId() then
        return
    end
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_OK,
        string.format(g_i18n:getText("tc_machineDelivery_readyNotification"),
            TheContractorTransport.getHalfTitle(job.transport, HALF.NEW)))
end

-- Delivered (server) --------------------------------------------------------------------------

-- Whether a vehicle's on another one: strapped or gripped, or just standing
-- on a trailer's deck. fromHeight: how far above its root node the deck's
-- looked for from (1 m); 273's pallets are lower than that, and one stacked on
-- it isn't carrying it.
function TheContractorTransport.isCarried(vehicle, fromHeight)
    if vehicle.tensionMountObject ~= nil or vehicle.dynamicMountObject ~= nil then
        return true
    end
    local x, y, z = getWorldTranslation(vehicle.rootNode)
    local finder = { found = false }
    function finder:onHit(nodeId)
        local other = nodeId ~= nil and nodeId ~= 0 and g_currentMission:getNodeObject(nodeId) or nil
        if other ~= nil and other ~= vehicle and other.rootVehicle ~= nil and
                other.rootVehicle ~= vehicle.rootVehicle then
            self.found = true
            return false
        end
        return true
    end
    raycastAll(x, y + (fromHeight or 1), z, 0, -1, 0, TheContractorTransport.DECK_RAY_LENGTH, "onHit", finder, CollisionFlag.VEHICLE)
    return finder.found
end

-- Whether a vehicle's standing by itself: stopped, nobody in it, unhitched,
-- nothing hitched to it and not on another vehicle.
function TheContractorTransport.isStandingAlone(vehicle)
    if vehicle.getLastSpeed ~= nil and vehicle:getLastSpeed() >= TheContractorTransport.STOPPED_SPEED then
        return false
    end
    if (vehicle.getIsControlled ~= nil and vehicle:getIsControlled()) or
            (vehicle.getIsAIActive ~= nil and vehicle:getIsAIActive()) then
        return false
    end
    if vehicle.getAttacherVehicle ~= nil and vehicle:getAttacherVehicle() ~= nil then
        return false
    end
    if vehicle.getAttachedImplements ~= nil and #vehicle:getAttachedImplements() > 0 then
        return false
    end
    return not TheContractorTransport.isCarried(vehicle)
end

-- Whether a half's machine is in its area by itself.
function TheContractorTransport.isDelivered(job, half)
    local area = TheContractorTransport.getDropArea(job, half)
    local vehicle = area ~= nil and TheContractorTransport.getVehicle(job.transport, half) or nil
    if vehicle == nil or vehicle.rootNode == nil then
        return false
    end
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    return TheContractorYardBales.isInArea(area, x, z) and TheContractorTransport.isStandingAlone(vehicle)
end

-- TCJobProgress (server): the share of its halves that are done.
function TheContractorTransport.getCompletion(job)
    local T = TheContractorTransport
    if T.isMaterials(job.transport) then
        return TheContractorMaterials.getCompletion(job.transport)
    end
    local halves, done = T.getHalves(job.transport), 0
    for _, half in ipairs(halves) do
        if job.transport[half.done] or T.isDelivered(job, half) then
            done = done + 1
        end
    end
    return done / #halves
end

-- Jobs:missJob: whether one of a job's machines never came out at all, which
-- is nobody's fault.
function TheContractorTransport.neverOut(job)
    if TheContractorTransport.isMaterials(job.transport) then
        return TheContractorMaterials.neverOut(job.transport)
    end
    for _, half in ipairs(job.transport ~= nil and TheContractorTransport.getHalves(job.transport) or {}) do
        if not job.transport[half.wasOut] then
            return true
        end
    end
    return false
end

-- A half's machine's done with: taken once nobody's using it or can see it,
-- or as soon as nobody's in it if it's been left where purchases appear.
function TheContractorTransport:collectHalf(job, half)
    local transport = job.transport
    local vehicle = TheContractorTransport.getVehicle(transport, half)
    if vehicle == nil then
        return
    end
    local whenUnseen = true
    if half == HALF.OLD and (transport.oldDone or job.state == TheContractorJob.STATE.COMPLETED) and
            vehicle.rootNode ~= nil then
        local x, _, z = getWorldTranslation(vehicle.rootNode)
        whenUnseen = not TheContractorTransport.isOnSpawnPlace(x, z)
    end
    g_currentMission.TheContractor.RepairContracts:queueLoanCollection(job.farmId, transport.farmerId,
        transport[half.vehicleId], transport[half.uniqueId], half == HALF.NEW and transport.machineId or 0, whenUnseen)
end

-- A job taken on: each machine that's where it should be is done, for good.
function TheContractorTransport:checkHalves(job)
    local T = TheContractorTransport
    for _, half in ipairs(T.getHalves(job.transport)) do
        if T.isDelivered(job, half) then
            job.transport[half.done] = true
            self:collectHalf(job, half)
            self:sendState(job)
            T.showHalfNotification(job)
            TCLog.info("TheContractor: farm %d job %d: the %s machine's delivered", job.farmId, job.id,
                half == HALF.NEW and "new" or "old")
        end
    end
end

-- A job that's over: the farmer (or the dealer) takes what's still out.
function TheContractorTransport:collectVehicles(job)
    for _, half in ipairs(TheContractorTransport.getHalves(job.transport)) do
        self:collectHalf(job, half)
    end
    job.transport.collected = true
    self.spawns[job.id] = nil
end

-- Whether the yard's still its farmer's. Once it's been sold an offer is
-- taken back (update), but a job taken on carries on: its area stays where
-- it was.
function TheContractorTransport.hasYard(job)
    local farmer = g_currentMission.TheContractor.Farmers:getPerson(job.transport.farmerId)
    return TheContractorFieldBreakdowns.getUsableYard(farmer) == job.transport.yardFarmlandId
end

function TheContractorTransport:update(dt)
    if not g_currentMission:getIsServer() then
        return
    end
    self.checkMs = self.checkMs + dt
    if self.checkMs < TheContractorTransport.CHECK_MS then
        return
    end
    self.checkMs = 0
    local jobs = g_currentMission.TheContractor.Jobs
    local yardless = {}
    for _, farmJobs in pairs(jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if job.transport ~= nil then
                if job.state == TheContractorJob.STATE.OFFERED and not TheContractorTransport.hasYard(job) then
                    table.insert(yardless, job)
                end
                if TheContractorTransport.isMaterials(job.transport) then
                    g_currentMission.TheContractor.Materials:updateJob(job)
                elseif job:isTerminal() then
                    if not job.transport.collected then
                        self:collectVehicles(job)
                    end
                else
                    if TheContractorTransport.isWaiting(job) then
                        self:trySpawn(job)
                    end
                    self:checkHalves(job)
                end
            end
        end
    end
    for _, job in ipairs(yardless) do
        jobs:transitionJobState(job.farmId, job.id, TheContractorJob.STATE.DECLINED, nil,
            TheContractorRelationships.DECLINE_REASON.LAND_SOLD)
    end
end

-- Every machine (TCVehicleReplace): the machine reloaded as a new object.
function TheContractorTransport:remapVehicle(oldId, newId)
    for _, farmJobs in pairs(g_currentMission.TheContractor.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if TheContractorTransport.isMaterials(job.transport) then
                TheContractorMaterials.remapVehicle(job.transport, oldId, newId)
            end
            for _, half in pairs(HALF) do
                local transport = job.transport
                if transport ~= nil and transport[half.vehicleId] == oldId then
                    transport[half.vehicleId] = newId
                    if g_currentMission:getIsServer() then
                        local vehicle = TheContractorTransport.getVehicle(transport, half)
                        transport[half.uniqueId] = vehicle ~= nil and vehicle.getUniqueId ~= nil and
                            vehicle:getUniqueId() or transport[half.uniqueId]
                        if half == HALF.NEW and not transport.collected then
                            tagVehicle(transport)
                        end
                    end
                    TheContractorRepairContracts.clearCache()
                end
            end
        end
    end
end

-- 128: a retired farmer's successor (the jobs' own are
-- Farmers:replacePersonReferences').
function TheContractorTransport:replacePerson(oldId, newId)
    for _, entry in ipairs(self.replaced) do
        if entry.farmerId == oldId then
            entry.farmerId = newId
        end
    end
end

-- TheContractor:resolveSavedVehicles, after Jobs' and RepairContracts': the
-- machines get their object ids back. A job taken on without one sends for it
-- again (the new one in update).
function TheContractorTransport:resolveSavedVehicles()
    for _, farmJobs in pairs(g_currentMission.TheContractor.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            local transport = job.transport
            if TheContractorTransport.isMaterials(transport) then
                TheContractorMaterials.resolveSavedVehicles(transport)
            elseif transport ~= nil then
                for _, half in pairs(HALF) do
                    local uniqueId = transport[half.uniqueId]
                    transport[half.vehicleId] = uniqueId ~= nil and TCVehicleIds.getObjectId(uniqueId) or nil
                    if transport[half.vehicleId] == nil then
                        transport[half.uniqueId] = nil
                    end
                end
                tagVehicle(transport)
                self:queueOld(job)
            end
        end
    end
    TheContractorRepairContracts.clearCache()
end

-- Sync and saves -------------------------------------------------------------------------------

-- Half of them are nil when there's only one machine: 0 on the wire and in
-- the save, and never read then (hasHalf).
local FLOAT_FIELDS = { "x", "z", "rotY", "shopX", "shopZ", "oldX", "oldZ", "oldRotY", "dropX", "dropZ", "dropRotY",
    "oldHours" }
local INT_FIELDS = { "farmerId", "yardFarmlandId", "machineId", "oldAge" }
local FILE_FIELDS = { "xmlFilename", "oldXmlFilename" }
local VEHICLE_FIELDS = { "vehicleId", "oldVehicleId" }
local UNIQUE_ID_FIELDS = { uniqueId = "vehicleId", oldUniqueId = "oldVehicleId" }
local BOOL_FIELDS = { "newDone", "oldDone" }
-- The server's own: saved, never sent.
local SERVER_BOOL_FIELDS = { "wasOut", "oldWasOut", "collected" }

-- A model as a network filename (a mod's folder isn't the same on every
-- machine), "" for none.
local function toNetworkFilename(filename)
    return filename ~= nil and filename ~= "" and NetworkUtil.convertToNetworkFilename(filename) or ""
end

local function fromNetworkFilename(filename)
    return filename ~= nil and filename ~= "" and NetworkUtil.convertFromNetworkFilename(filename) or nil
end

function TheContractorTransport.writeStream(streamId, transport)
    if streamWriteBool(streamId, transport ~= nil) then
        streamWriteString(streamId, transport.kind or "")
        for _, name in ipairs(FILE_FIELDS) do
            streamWriteString(streamId, toNetworkFilename(transport[name]))
        end
        for _, name in ipairs(FLOAT_FIELDS) do
            streamWriteFloat32(streamId, transport[name] or 0)
        end
        for _, name in ipairs(INT_FIELDS) do
            streamWriteInt32(streamId, transport[name] or 0)
        end
        for _, name in ipairs(VEHICLE_FIELDS) do
            streamWriteInt32(streamId, transport[name] or 0)
        end
        for _, name in ipairs(BOOL_FIELDS) do
            streamWriteBool(streamId, transport[name] == true)
        end
        if TheContractorTransport.isMaterials(transport) then
            TheContractorMaterials.writeStream(streamId, transport)
        end
    end
end

function TheContractorTransport.readStream(streamId)
    if not streamReadBool(streamId) then
        return nil
    end
    local transport = {}
    transport.kind = streamReadString(streamId)
    for _, name in ipairs(FILE_FIELDS) do
        transport[name] = fromNetworkFilename(streamReadString(streamId))
    end
    for _, name in ipairs(FLOAT_FIELDS) do
        transport[name] = streamReadFloat32(streamId)
    end
    for _, name in ipairs(INT_FIELDS) do
        transport[name] = streamReadInt32(streamId)
    end
    for _, name in ipairs(VEHICLE_FIELDS) do
        local vehicleId = streamReadInt32(streamId)
        transport[name] = vehicleId ~= 0 and vehicleId or nil
    end
    for _, name in ipairs(BOOL_FIELDS) do
        transport[name] = streamReadBool(streamId)
    end
    if TheContractorTransport.isMaterials(transport) then
        TheContractorMaterials.readStream(streamId, transport)
    end
    return transport
end

function TheContractorTransport.saveToXML(xmlFile, key, transport)
    setXMLString(xmlFile, key .. "#kind", transport.kind or "")
    for _, name in ipairs(FILE_FIELDS) do
        if transport[name] ~= nil then
            setXMLString(xmlFile, key .. "#" .. name, toNetworkFilename(transport[name]))
        end
    end
    for _, name in ipairs(FLOAT_FIELDS) do
        setXMLFloat(xmlFile, key .. "#" .. name, transport[name] or 0)
    end
    for _, name in ipairs(INT_FIELDS) do
        setXMLInt(xmlFile, key .. "#" .. name, transport[name] or 0)
    end
    for _, names in ipairs({ BOOL_FIELDS, SERVER_BOOL_FIELDS }) do
        for _, name in ipairs(names) do
            if transport[name] then
                setXMLBool(xmlFile, key .. "#" .. name, true)
            end
        end
    end
    for name, vehicleField in pairs(UNIQUE_ID_FIELDS) do
        local uniqueId = transport[name] or TCVehicleIds.getUniqueId(transport[vehicleField])
        if uniqueId ~= nil then
            setXMLString(xmlFile, key .. "#" .. name, uniqueId)
        end
    end
    if TheContractorTransport.isMaterials(transport) then
        TheContractorMaterials.saveToXML(xmlFile, key, transport)
    end
end

function TheContractorTransport.loadFromXML(xmlFile, key)
    if not hasXMLProperty(xmlFile, key) then
        return nil
    end
    local transport = {}
    transport.kind = getXMLString(xmlFile, key .. "#kind") or KIND.MACHINE_DELIVERY
    for _, name in ipairs(FILE_FIELDS) do
        transport[name] = fromNetworkFilename(getXMLString(xmlFile, key .. "#" .. name))
    end
    for _, name in ipairs(FLOAT_FIELDS) do
        transport[name] = getXMLFloat(xmlFile, key .. "#" .. name) or 0
    end
    for _, name in ipairs(INT_FIELDS) do
        transport[name] = getXMLInt(xmlFile, key .. "#" .. name) or 0
    end
    for _, names in ipairs({ BOOL_FIELDS, SERVER_BOOL_FIELDS }) do
        for _, name in ipairs(names) do
            transport[name] = getXMLBool(xmlFile, key .. "#" .. name) == true
        end
    end
    for name in pairs(UNIQUE_ID_FIELDS) do
        transport[name] = getXMLString(xmlFile, key .. "#" .. name)
    end
    if TheContractorTransport.isMaterials(transport) then
        TheContractorMaterials.loadFromXML(xmlFile, key, transport)
    end
    return transport
end

-- The machines replaced this month that haven't been asked about.
function TheContractorTransport:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    for index, entry in ipairs(self.replaced) do
        local key = string.format("%s.transport.replaced(%d)", TheContractor.SaveKey, index - 1)
        setXMLInt(xmlFile, key .. "#farmerId", entry.farmerId)
        setXMLInt(xmlFile, key .. "#machineId", entry.machineId)
        if entry.oldXmlFilename ~= nil then
            setXMLString(xmlFile, key .. "#oldXmlFilename", toNetworkFilename(entry.oldXmlFilename))
            setXMLFloat(xmlFile, key .. "#oldHours", entry.oldHours or 0)
            setXMLInt(xmlFile, key .. "#oldAge", entry.oldAge or 0)
        end
    end
end

function TheContractorTransport:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    self.replaced = {}
    local i = 0
    while true do
        local key = string.format("%s.transport.replaced(%d)", TheContractor.SaveKey, i)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local farmerId, machineId = getXMLInt(xmlFile, key .. "#farmerId"), getXMLInt(xmlFile, key .. "#machineId")
        if farmerId ~= nil and machineId ~= nil then
            table.insert(self.replaced, { farmerId = farmerId, machineId = machineId,
                oldXmlFilename = fromNetworkFilename(getXMLString(xmlFile, key .. "#oldXmlFilename")),
                oldHours = getXMLFloat(xmlFile, key .. "#oldHours"), oldAge = getXMLInt(xmlFile, key .. "#oldAge") })
        end
        i = i + 1
    end
end

-- Nothing to send: its state travels with the jobs, and self.replaced is the
-- server's.
function TheContractorTransport:writeInitialClientState(streamId, connection)
end

function TheContractorTransport:readInitialClientState(streamId, connection)
end
