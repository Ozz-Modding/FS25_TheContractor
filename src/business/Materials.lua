-- Building materials for a farmer's yard (273), a random event (068) and a
-- kind of transport job (TheContractorTransport's materialDelivery). A farmer
-- with a yard (108) is putting up or mending a building, and the materials
-- are waiting at the shop: the player loads the pallets onto their own
-- flatbed and puts them down in a marked area of the yard.
--
-- When: RATE_PER_PERIOD a month (WINTER_FACTOR times that in winter), in
-- TRIGGER_HOURS, one transport job at a time per farm and one job in a yard at a time. The farmer isn't fallen out
-- with the farm (113), is picked by the relationship's offer weight, and has
-- room in the yard, or there's no offer.
--
-- The order (ORDERS): a pair of materials that go together, each with its
-- reason in the offer. Only one whose pallets this map has. How many: a
-- flatbed's load, half of it each (YardPallets.getLoadCount, by the pallets'
-- size and weight).
--
-- At the shop: the pallets come out on accepting, laid out (getLayout) on the
-- clear ground nearest the spawn places (Transport.findShopArea); with none,
-- as many as fit on the spawn places themselves, and the rest as room's made,
-- tried again every Transport.SHOP_RETRY_MS. Each is the job's farm's, and a
-- contract vehicle (not sold, not on our lists).
--
-- Delivered: in the marked area (124's, DROP_WIDTH x DROP_LENGTH), still since
-- the last check, off any forks and trailer (and any other pallet: a stack
-- goes from the bottom up), and full. It's taken there and then and stays
-- delivered whatever happens next.
--
-- Gone astray (judgeMiss, at a miss): a pallet that's out, not delivered and
-- gone (sold, put in a shed, used up on a building site) or short of what it
-- came with. The claim is what the shop asks for what's missing (a vanilla
-- price, so not scaled), uninsured, with 237's extra reputation and
-- relationship lost. Any pallet left goes back once nobody's near.
--
-- Pay: 237's (a load fee, a fee a pallet and a rate a metre).
--
-- State, all in job.transport: loads, { { fillTypeName, count } }, and
-- pallets, one for each to deliver: { load (its place in loads), wasOut,
-- done, vehicleId, and on the server uniqueId and liters (as it came out) }.

TheContractorMaterials = {}
TheContractorMaterials_mt = Class(TheContractorMaterials)

TheContractorMaterials.EVENT_TYPE = "materialDelivery"
TheContractorMaterials.MESSAGE_KIND = "materialDelivery"
TheContractorMaterials.CLAIM_KIND = "materialDeliveryClaim"

-- What's asked for together. key: tc_materialDelivery_reason_<key>, and
-- tcEvent trigger's word for it.
TheContractorMaterials.ORDERS = {
    { key = "barn", fillTypes = { "WOODBEAM", "PLANKS" } },
    { key = "roof", fillTypes = { "ROOFPLATES", "BOARDS" } },
    { key = "wall", fillTypes = { "CEMENTBRICKS", "CEMENT" } },
    { key = "shed", fillTypes = { "PREFABWALL", "CEMENT" } },
    { key = "cottages", fillTypes = { "BATHTUB", "FURNITURE" } },
}

-- About one every three months.
TheContractorMaterials.RATE_PER_PERIOD = 0.3
-- 277: times that in winter, when buildings are mended.
TheContractorMaterials.WINTER_FACTOR = 1.5
TheContractorMaterials.TRIGGER_HOURS = { 7, 14 }
-- Due this many days from today (a range).
TheContractorMaterials.DUE_DAYS = { 2, 3 }

-- The rows at the shop: at most this wide, the pallets GAP apart (room for
-- forks), with MARGIN of clear ground round the lot (metres).
TheContractorMaterials.LAYOUT_WIDTH = 6.5
TheContractorMaterials.GAP = 0.8
TheContractorMaterials.MARGIN = 1

-- Moved less than this (metres) since the last check is at rest.
TheContractorMaterials.REST_DISTANCE = 0.05
-- What a pallet's on is looked for from this far above its root node.
TheContractorMaterials.DECK_RAY_HEIGHT = 0.2
-- A pallet with less than this share of what it came with isn't delivered.
TheContractorMaterials.FULL_SHARE = 0.93

TheContractorMaterials.ICON_FILENAME = "$data/shared/assets/marker/markerIconPallet.i3d"

-- Expected asks a month (before the setting).
function TheContractorMaterials.getRate()
    return TheContractorMaterials.RATE_PER_PERIOD *
        (TCCalendar.isWinterToday() and TheContractorMaterials.WINTER_FACTOR or 1)
end

function TheContractorMaterials.new()
    local self = {}
    setmetatable(self, TheContractorMaterials_mt)

    -- Server: tcEvent trigger materialDelivery [order] [farmer], for one
    -- trigger.
    self.forcedOrder = nil
    self.forcedFarmerId = nil

    -- Server: jobId -> { pending, failed, retryAt, tries, isBlocked } while
    -- pallets are waited for.
    self.spawns = {}
    -- Server: vehicleId -> { x, y, z } at the last check.
    self.positions = {}

    return self
end

-- Every machine, at load, before the save loads (068).
function TheContractorMaterials:register(randomEvents, inbox)
    local M = TheContractorMaterials
    randomEvents:registerEventType(M.EVENT_TYPE, {
        l10nKey = "tc_materialDelivery_eventName",
        jobTypes = { TheContractorTransport.KIND.MATERIAL_DELIVERY },
        cooldownPeriods = 0,
        triggerHours = M.TRIGGER_HOURS,
        ratePerPeriod = function()
            return M.getRate()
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
            details = "[barn|roof|wall|shed|cottages] [farmer]",
            prepareTrigger = function(farmId, details)
                return self:prepareTrigger(details)
            end,
            clearTrigger = function()
                self.forcedOrder, self.forcedFarmerId = nil, nil
            end,
        },
    })

    inbox:registerMessageKind(M.MESSAGE_KIND, {
        endsWithJob = true,
        category = "job",
        chipTone = "info",
        getArgs = function(message)
            return M.getOfferArgs(message)
        end,
    })
    -- The claim outlives the job, so the farmer's named from the payload
    -- (126's way).
    inbox:registerMessageKind(M.CLAIM_KIND, {
        category = "claim",
        chipTone = "bad",
        getArgs = function(message)
            return TheContractorYardHaul.getClaimArgs(message)
        end,
    })
end

-- Reading (every machine) -------------------------------------------------------------

local function getFillTypeTitle(fillTypeName)
    local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(fillTypeName)
    return fillTypeIndex ~= nil and g_fillTypeManager:getFillTypeTitleByIndex(fillTypeIndex) or fillTypeName
end

local function getVehicle(pallet)
    local vehicle = (pallet.vehicleId or 0) ~= 0 and NetworkUtil.getObject(pallet.vehicleId) or nil
    return vehicle ~= nil and not vehicle.isDeleted and vehicle or nil
end

-- How many pallets are delivered, and how many there are. load: only that
-- one's.
function TheContractorMaterials.getCounts(transport, load)
    local done, total = 0, 0
    for _, pallet in ipairs(transport.pallets) do
        if load == nil or pallet.load == load then
            total = total + 1
            done = done + (pallet.done and 1 or 0)
        end
    end
    return done, total
end

function TheContractorMaterials.getCompletion(transport)
    local done, total = TheContractorMaterials.getCounts(transport)
    return total > 0 and done / total or 0
end

-- Whether some pallets haven't come out at the shop yet.
function TheContractorMaterials.isWaiting(transport)
    for _, pallet in ipairs(transport.pallets) do
        if not pallet.wasOut then
            return true
        end
    end
    return false
end

-- Jobs:missJob: whether there was never room for some of them, with all that
-- did come out delivered: nobody's fault.
function TheContractorMaterials.neverOut(transport)
    for _, pallet in ipairs(transport.pallets) do
        if pallet.wasOut and not pallet.done then
            return false
        end
    end
    return TheContractorMaterials.isWaiting(transport)
end

-- A row for each material: { labelKey, value }, how many of what, and how
-- many are delivered.
function TheContractorMaterials.getRows(transport)
    local rows = {}
    for i, load in ipairs(transport.loads) do
        local done = TheContractorMaterials.getCounts(transport, i)
        local title = getFillTypeTitle(load.fillTypeName)
        table.insert(rows, { labelKey = "tc_materialDelivery_label", value = done > 0 and
            string.format(g_i18n:getText("tc_materialDelivery_rowDelivered"), load.count, title, done) or
            string.format(g_i18n:getText("tc_materialDelivery_rowValue"), load.count, title) })
    end
    return rows
end

function TheContractorMaterials.getVehicleIds(transport)
    local ids = {}
    for _, pallet in ipairs(transport.pallets) do
        if (pallet.vehicleId or 0) ~= 0 then
            table.insert(ids, pallet.vehicleId)
        end
    end
    return ids
end

-- Where the pallets go, as 124's areas are.
function TheContractorMaterials.getDropArea(transport)
    return { x = transport.x, z = transport.z, rotY = transport.rotY, width = TheContractorYardBales.DROP_WIDTH,
        length = TheContractorYardBales.DROP_LENGTH, iconFilename = TheContractorMaterials.ICON_FILENAME }
end

-- The map's circles while the job's taken on: on the first pallet still to
-- deliver (the shop until it's out), and the yard's area.
function TheContractorMaterials.getSpots(transport)
    local T = TheContractorTransport
    local x, z = transport.shopX, transport.shopZ
    for _, pallet in ipairs(transport.pallets) do
        local vehicle = not pallet.done and getVehicle(pallet) or nil
        if vehicle ~= nil and vehicle.rootNode ~= nil then
            local vx, _, vz = getWorldTranslation(vehicle.rootNode)
            x, z = vx, vz
            break
        end
    end
    return {
        materials = { x = x, z = z, radius = T.MACHINE_MARKER_RADIUS },
        yard = { x = transport.x, z = transport.z, radius = TheContractorYardBales.DROP_WIDTH * math.sqrt(2) },
    }
end

-- The offer's args: the order's reason, the materials ("3 x Planks, ...") and
-- the farmer's name (112). The message holds { order key, fill type name,
-- count, fill type name, count }, so each client words its own.
function TheContractorMaterials.getOfferArgs(message)
    local args = message.args
    local materials = {}
    for i = 2, #args - 1, 2 do
        table.insert(materials, string.format(g_i18n:getText("tc_materialDelivery_rowValue"), tonumber(args[i + 1]) or 0,
            getFillTypeTitle(args[i])))
    end
    local customer = g_currentMission.TheContractor.Inbox:getMessageCustomer(message)
    return {
        g_i18n:getText("tc_materialDelivery_reason_" .. args[1]),
        table.concat(materials, ", "),
        customer ~= nil and customer.name or g_i18n:getText("tc_inbox_customerUnknown"),
    }
end

-- The order (server) ----------------------------------------------------------------------

function TheContractorMaterials.getOrder(key)
    for _, order in ipairs(TheContractorMaterials.ORDERS) do
        if order.key == key then
            return order
        end
    end
    return nil
end

-- What an order comes to on this map: { { fillTypeName, count, spec } }, a
-- flatbed's load shared between its materials, or nil and which it hasn't
-- got.
function TheContractorMaterials.getLoads(order)
    local loads = {}
    for _, name in ipairs(order.fillTypes) do
        local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(name)
        local spec, problem = nil, "not on this map"
        if fillTypeIndex ~= nil then
            spec, problem = TheContractorYardPallets.getPalletSpec(fillTypeIndex)
        end
        if spec == nil then
            return nil, string.format("%s: %s", name, problem)
        end
        table.insert(loads, { fillTypeName = name, spec = spec,
            count = TheContractorYardPallets.getLoadCount(spec, 1 / #order.fillTypes) })
    end
    return loads
end

-- The orders this map can have.
function TheContractorMaterials.getPossibleOrders()
    local orders = {}
    for _, order in ipairs(TheContractorMaterials.ORDERS) do
        local loads, problem = TheContractorMaterials.getLoads(order)
        if loads ~= nil then
            table.insert(orders, order)
        else
            TCLog.info("TheContractor: materialDelivery: no %s order, %s", order.key, problem)
        end
    end
    return orders
end

-- Rows of pallets, a material at a time: { width, length, spots }, a spot
-- { across, along } from the middle for each of sizes ({ width, length }), in
-- its order. A row's pallets are all one size.
function TheContractorMaterials.getLayout(sizes)
    local M = TheContractorMaterials
    local rows, row = {}, nil
    for i, size in ipairs(sizes) do
        if row == nil or row.size.width ~= size.width or row.size.length ~= size.length or
                row.width + M.GAP + size.width > M.LAYOUT_WIDTH then
            row = { size = size, width = -M.GAP, indices = {} }
            table.insert(rows, row)
        end
        row.width = row.width + M.GAP + size.width
        table.insert(row.indices, i)
    end
    local width, length = 0, -M.GAP
    for _, entry in ipairs(rows) do
        width = math.max(width, entry.width)
        length = length + M.GAP + entry.size.length
    end
    local spots, along = {}, -length * 0.5
    for _, entry in ipairs(rows) do
        for column, index in ipairs(entry.indices) do
            spots[index] = { across = -width * 0.5 + entry.size.width * 0.5 +
                (column - 1) * (entry.size.width + M.GAP), along = along + entry.size.length * 0.5 }
        end
        along = along + entry.size.length + M.GAP
    end
    return { width = math.max(0, width) + 2 * M.MARGIN, length = math.max(0, length) + 2 * M.MARGIN, spots = spots }
end

-- The roll (server) ----------------------------------------------------------------------

function TheContractorMaterials.pickArea(farmer)
    local yardFarmlandId = TheContractorFieldBreakdowns.getUsableYard(farmer)
    if yardFarmlandId == nil then
        return nil
    end
    return TheContractorYardBales.pickDropArea(yardFarmlandId, nil, math.random), yardFarmlandId
end

-- canTrigger (068): { farmerId, order }, or nil. A farmer with no room gives
-- way to another.
function TheContractorMaterials:pickRequest(farmId)
    local tc = g_currentMission.TheContractor
    local openFarms, openFarmers = TheContractorTransport.getOpenJobs()
    if openFarms[farmId] then
        TCLog.info("TheContractor: materialDelivery: farm %d has a transport job on already", farmId)
        return nil
    elseif #(g_currentMission.storeSpawnPlaces or {}) == 0 then
        TCLog.info("TheContractor: materialDelivery: no shop on the map")
        return nil
    end
    local orders = TheContractorMaterials.getPossibleOrders()
    local order = orders[math.random(1, math.max(1, #orders))]
    if self.forcedOrder ~= nil then
        local forced = TheContractorMaterials.getOrder(self.forcedOrder)
        order = TheContractorMaterials.getLoads(forced) ~= nil and forced or nil
    end
    if order == nil then
        TCLog.info("TheContractor: materialDelivery: this map hasn't got the materials")
        return nil
    end
    local candidates = {}
    for _, farmer in ipairs(tc.Farmers:getFarmers()) do
        local weight = tc.Relationships:getOfferWeight(farmId, farmer.id)
        if weight > 0 and not farmer.isOfficial and not openFarmers[farmer.id] and
                (self.forcedFarmerId == nil or self.forcedFarmerId == farmer.id) and
                TheContractorFieldBreakdowns.getUsableYard(farmer) ~= nil then
            table.insert(candidates, { farmer = farmer, weight = weight })
        end
    end
    while #candidates > 0 do
        local farmer = TheContractorYardBales.pickWeighted(candidates, math.random)
        if TheContractorMaterials.pickArea(farmer) ~= nil then
            return { farmerId = farmer.id, order = order.key }
        end
        TCLog.info("TheContractor: materialDelivery: farmer #%d's yard has no room", farmer.id)
        for i, candidate in ipairs(candidates) do
            if candidate.farmer == farmer then
                table.remove(candidates, i)
                break
            end
        end
    end
    TCLog.info("TheContractor: materialDelivery: none of the farmers can ask")
    return nil
end

-- The console's details: [order] [farmer id or full name], in any order.
function TheContractorMaterials:prepareTrigger(details)
    self.forcedOrder, self.forcedFarmerId = nil, nil
    local rest = {}
    for _, detail in ipairs(details) do
        local order = TheContractorMaterials.getOrder(string.lower(detail))
        if order ~= nil then
            self.forcedOrder = order.key
        else
            table.insert(rest, detail)
        end
    end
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
    self.forcedOrder = nil
    return "Usage: tcEvent trigger materialDelivery [barn|roof|wall|shed|cottages] [farmer id or name] (tcFarmer list)"
end

-- The offer (server) ---------------------------------------------------------------------

function TheContractorMaterials:onAsked(incident)
    local tc = g_currentMission.TheContractor
    local M = TheContractorMaterials
    local data = incident.data
    local farmer = tc.Farmers:getPerson(data.farmerId)
    local order = M.getOrder(data.order)
    local loads = order ~= nil and M.getLoads(order) or nil
    local area, yardFarmlandId = nil, nil
    if farmer ~= nil and not farmer.isOfficial and loads ~= nil then
        area, yardFarmlandId = M.pickArea(farmer)
    end
    local field = area ~= nil and TheContractorYardBales.getNearestField(farmer, area.x, area.z) or nil
    -- Only where the marker and the price go by until the pallets are out.
    local shopX, shopZ = TheContractorTransport.pickShopArea()
    if field == nil or shopX == nil then
        TCLog.info("TheContractor: farm %d incident %d: farmer #%s's %s order can't be brought now", incident.farmId,
            incident.id, tostring(data.farmerId), tostring(data.order))
        return TheContractorRandomEvents.DONE
    end

    local transport = { kind = TheContractorTransport.KIND.MATERIAL_DELIVERY, farmerId = farmer.id,
        yardFarmlandId = yardFarmlandId, machineId = 0, x = area.x, z = area.z, rotY = area.rotY, shopX = shopX,
        shopZ = shopZ, loads = {}, pallets = {} }
    local args = { order.key }
    for i, load in ipairs(loads) do
        table.insert(transport.loads, { fillTypeName = load.fillTypeName, count = load.count })
        for _ = 1, load.count do
            table.insert(transport.pallets, { load = i })
        end
        table.insert(args, load.fillTypeName)
        table.insert(args, tostring(load.count))
    end

    local distance = math.sqrt((shopX - area.x) ^ 2 + (shopZ - area.z) ^ 2)
    local deadlineDay = g_currentMission.environment.currentMonotonicDay + math.random(M.DUE_DAYS[1], M.DUE_DAYS[2])
    local job = tc.Jobs:createJob(incident.farmId, transport.kind, field:getId(), 1,
        TCCalendar.getPeriodFromDay(deadlineDay), TCCalendar.getDayInPeriodFromDay(deadlineDay),
        TheContractorYardPallets.getBasePrice(#transport.pallets, distance, tc.Settings:getJobPayMultiplier()), true, nil,
        deadlineDay, false, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil,
        transport)
    if job == nil then
        return TheContractorRandomEvents.DONE
    end
    tc.Inbox:postMessage(incident.farmId, M.MESSAGE_KIND, "tc_materialDelivery_offerTitle",
        "tc_materialDelivery_offerBody", args, nil, { incidentId = incident.id, jobId = job.id })
    TCLog.info("TheContractor: farm %d job %d: farmer #%d asks for materials (%s), yard %d, for %.0f", incident.farmId,
        job.id, farmer.id, table.concat(args, " "), yardFarmlandId, job:getPrice())
    return TheContractorRandomEvents.DONE
end

-- At the shop (server) ---------------------------------------------------------------------

local function isTakenOn(job)
    return job.state == TheContractorJob.STATE.ACCEPTED or job.state == TheContractorJob.STATE.ALLOCATED or
        job.state == TheContractorJob.STATE.IN_PROGRESS
end

-- Loading data for a pallet of spec, with no place yet.
local function newLoadingData(job, spec)
    local loadingData = VehicleLoadingData.new()
    loadingData:setStoreItem(spec.storeItem)
    TCStoreConfigurations.apply(loadingData, spec.storeItem)
    loadingData:setPropertyState(VehiclePropertyState.OWNED)
    loadingData:setOwnerFarmId(job.farmId)
    loadingData:setCustomParameter("spawnEmpty", true)
    return loadingData
end

-- Places for the pallets still to come out: { { index, spec, loadingData } }
-- and the middle of them (x, z). All of them on clear ground beside the shop,
-- or as many as there's room for on the spawn places.
function TheContractorMaterials.placePallets(job)
    local M = TheContractorMaterials
    local transport = job.transport
    local waiting, sizes = {}, {}
    for index, pallet in ipairs(transport.pallets) do
        local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(transport.loads[pallet.load].fillTypeName)
        local spec = fillTypeIndex ~= nil and TheContractorYardPallets.getPalletSpec(fillTypeIndex) or nil
        if not pallet.wasOut and spec ~= nil then
            table.insert(waiting, { index = index, spec = spec })
            table.insert(sizes, spec)
        end
    end
    if #waiting == 0 then
        return waiting
    end
    local layout = M.getLayout(sizes)
    local x, z, rotY, baseY = TheContractorTransport.findShopArea(layout.width, layout.length)
    if x ~= nil then
        local sinY, cosY = math.sin(rotY), math.cos(rotY)
        for i, entry in ipairs(waiting) do
            local spot = layout.spots[i]
            local px, pz = x + cosY * spot.across + sinY * spot.along, z - sinY * spot.across + cosY * spot.along
            entry.loadingData = newLoadingData(job, entry.spec)
            entry.loadingData:setPosition(px, TCZoneOutlines.getFloorY(px, pz, baseY, true) +
                TheContractorYardPallets.SPAWN_HEIGHT_OFFSET, pz)
            entry.loadingData:setRotation(0, rotY, 0)
        end
        return waiting, x, z
    end
    local placed = {}
    for _, entry in ipairs(waiting) do
        entry.loadingData = newLoadingData(job, entry.spec)
        if entry.loadingData:setLoadingPlace(g_currentMission.storeSpawnPlaces or {}, g_currentMission.usedStorePlaces,
                M.GAP, true) then
            table.insert(placed, entry)
        end
    end
    if placed[1] ~= nil then
        x, z = placed[1].loadingData.position[1], placed[1].loadingData.position[3]
    end
    return placed, x, z
end

-- The pallets that aren't out yet, as many as there's room for; the rest are
-- tried again (updateJob).
function TheContractorMaterials:trySpawn(job)
    local T = TheContractorTransport
    local spawn = self.spawns[job.id] or { pending = 0, tries = 0 }
    self.spawns[job.id] = spawn
    local now = g_time or 0
    if not T.isWaiting(job) or spawn.pending > 0 or spawn.tries >= T.MAX_LOAD_TRIES or
            (spawn.retryAt ~= nil and now < spawn.retryAt) then
        return
    end
    spawn.retryAt = now + T.SHOP_RETRY_MS
    local placed, x, z = TheContractorMaterials.placePallets(job)
    if #placed == 0 then
        if not spawn.isBlocked then
            TCLog.info("TheContractor: farm %d job %d: no room at the shop for the materials, waiting", job.farmId, job.id)
        end
        spawn.isBlocked = true
        return
    end
    spawn.isBlocked = false
    spawn.pending, spawn.failed, spawn.x, spawn.z = #placed, 0, x, z
    for _, entry in ipairs(placed) do
        entry.loadingData:load(self.onPalletLoaded, self, { farmId = job.farmId, jobId = job.id, index = entry.index,
            liters = entry.spec.capacity })
    end
end

function TheContractorMaterials:onPalletLoaded(vehicles, loadingState, args)
    local job = g_currentMission.TheContractor.Jobs:getJob(args.farmId, args.jobId)
    local spawn = self.spawns[args.jobId]
    local pallet = job ~= nil and job.transport ~= nil and isTakenOn(job) and job.transport.pallets[args.index] or nil
    local vehicle = vehicles ~= nil and vehicles[1] or nil
    local isLoaded = vehicle ~= nil and loadingState == VehicleLoadingState.OK
    if isLoaded and pallet ~= nil and not pallet.wasOut then
        local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(job.transport.loads[pallet.load].fillTypeName)
        pallet.liters = TheContractorYardPallets.fillPallet(vehicle, fillTypeIndex, args.liters)
        pallet.vehicleId = NetworkUtil.getObjectId(vehicle)
        pallet.uniqueId = vehicle.getUniqueId ~= nil and vehicle:getUniqueId() or nil
        pallet.wasOut = true
    else
        for _, loaded in ipairs(vehicles or {}) do
            loaded:delete()
        end
        if not isLoaded and spawn ~= nil then
            spawn.failed = (spawn.failed or 0) + 1
        end
    end
    if spawn == nil then
        return
    end
    spawn.pending = spawn.pending - 1
    if spawn.pending > 0 then
        return
    end
    if spawn.failed > 0 then
        spawn.tries = spawn.tries + 1
        TCLog.warning("TheContractor: farm %d job %d: %d pallet(s) of materials didn't load (try %d)", args.farmId,
            args.jobId, spawn.failed, spawn.tries)
    end
    if pallet == nil then
        return
    end
    local transport = job.transport
    transport.shopX, transport.shopZ = spawn.x or transport.shopX, spawn.z or transport.shopZ
    g_currentMission.TheContractor.Transport:sendState(job)
    -- The host's own: the broadcast doesn't loop back.
    TheContractorMaterials.showReadyNotification(job)
    TCLog.info("TheContractor: farm %d job %d: %d pallet(s) of farmer #%d's materials are out at the shop%s", job.farmId,
        job.id, #TheContractorMaterials.getVehicleIds(transport), transport.farmerId,
        TheContractorMaterials.isWaiting(transport) and ", more to come" or "")
end

function TheContractorMaterials.showReadyNotification(job)
    if job.farmId ~= g_currentMission:getFarmId() then
        return
    end
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_OK,
        g_i18n:getText("tc_materialDelivery_readyNotification"))
end

local function countOut(pallets)
    local count = 0
    for _, pallet in ipairs(pallets) do
        count = count + (pallet.wasOut and 1 or 0)
    end
    return count
end

-- Clients (Transport:applyState): the pallets as the server has them.
function TheContractorMaterials.applyPallets(job, pallets)
    local isMoreOut = countOut(pallets) > countOut(job.transport.pallets)
    job.transport.pallets = pallets
    if isMoreOut then
        TheContractorMaterials.showReadyNotification(job)
    end
end

-- Delivered (server) --------------------------------------------------------------------------

-- What a pallet's lost of what it came with, as a share (1 when it's gone).
function TheContractorMaterials.getMissingShare(transport, pallet)
    local vehicle = getVehicle(pallet)
    if vehicle == nil or (pallet.liters or 0) <= 0 then
        return vehicle == nil and 1 or 0
    end
    local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(transport.loads[pallet.load].fillTypeName)
    return math.max(0, 1 - TheContractorYardPallets.getVehicleLiters(vehicle, fillTypeIndex) / pallet.liters)
end

-- Whether a pallet hasn't moved since the last check, and where it is now for
-- the next.
function TheContractorMaterials:isAtRest(pallet, vehicle)
    local x, y, z = getWorldTranslation(vehicle.rootNode)
    local last = self.positions[pallet.vehicleId]
    self.positions[pallet.vehicleId] = { x = x, y = y, z = z }
    return last ~= nil and (x - last.x) ^ 2 + (y - last.y) ^ 2 + (z - last.z) ^ 2 <
        TheContractorMaterials.REST_DISTANCE ^ 2
end

-- A job taken on: each pallet that's been put down in the area is delivered,
-- and taken.
function TheContractorMaterials:checkPallets(job)
    local M = TheContractorMaterials
    local transport = job.transport
    local area = M.getDropArea(transport)
    local count = 0
    for _, pallet in ipairs(transport.pallets) do
        local vehicle = not pallet.done and getVehicle(pallet) or nil
        if vehicle ~= nil and vehicle.rootNode ~= nil then
            local x, _, z = getWorldTranslation(vehicle.rootNode)
            if self:isAtRest(pallet, vehicle) and TheContractorYardBales.isInArea(area, x, z) and
                    not TheContractorTransport.isCarried(vehicle, M.DECK_RAY_HEIGHT) and
                    M.getMissingShare(transport, pallet) <= 1 - M.FULL_SHARE then
                self.positions[pallet.vehicleId] = nil
                pallet.done = true
                pallet.vehicleId, pallet.uniqueId = nil, nil
                vehicle:delete()
                count = count + 1
            end
        end
    end
    if count > 0 then
        g_currentMission.TheContractor.Transport:sendState(job)
        local done, total = M.getCounts(transport)
        TCLog.info("TheContractor: farm %d job %d: %d pallet(s) of materials delivered (%d of %d)", job.farmId, job.id,
            count, done, total)
    end
end

-- Transport:update, every CHECK_MS.
function TheContractorMaterials:updateJob(job)
    if job:isTerminal() then
        if not job.transport.collected then
            self:collectPallets(job)
        end
    elseif isTakenOn(job) then
        self:trySpawn(job)
        self:checkPallets(job)
    end
end

-- A job that's over: any pallets left go back, each once nobody can see it.
function TheContractorMaterials:collectPallets(job)
    local left = 0
    for _, pallet in ipairs(job.transport.pallets) do
        local vehicle = getVehicle(pallet)
        if vehicle ~= nil and TheContractorYardPallets.isWatched(vehicle) then
            left = left + 1
        else
            self.positions[pallet.vehicleId or 0] = nil
            if vehicle ~= nil then
                vehicle:delete()
            end
        end
    end
    if left == 0 then
        job.transport.collected = true
        self.spawns[job.id] = nil
    end
end

-- A miss (server) -------------------------------------------------------------------------

-- What the shop asks for a pallet of the fill type (vanilla's getBuyPrice,
-- already EconomyScale's).
function TheContractorMaterials.getPalletPrice(fillTypeName)
    local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(fillTypeName)
    local spec = fillTypeIndex ~= nil and TheContractorYardPallets.getPalletSpec(fillTypeIndex) or nil
    if spec == nil then
        return 0
    end
    local economyManager = g_currentMission.economyManager
    return economyManager ~= nil and economyManager.getBuyPrice ~= nil and economyManager:getBuyPrice(spec.storeItem) or
        spec.storeItem.price or 0
end

-- From Jobs:missJob, before anything's released: the pallets that are gone or
-- short (transport.missingCount) and what they're worth (missingValue). Both
-- are only for the rest of the miss, never saved.
function TheContractorMaterials.judgeMiss(job)
    local M = TheContractorMaterials
    local transport = job.transport
    transport.missingCount, transport.missingValue = 0, 0
    for _, pallet in ipairs(transport.pallets) do
        if pallet.wasOut and not pallet.done then
            local missing = M.getMissingShare(transport, pallet)
            if missing > 1 - M.FULL_SHARE then
                transport.missingCount = transport.missingCount + 1
                transport.missingValue = transport.missingValue +
                    missing * M.getPalletPrice(transport.loads[pallet.load].fillTypeName)
            end
        end
    end
    local done, total = M.getCounts(transport)
    TCLog.info("TheContractor: farm %d job %d missed: %d of %d pallets of materials delivered, %d gone or short, worth %.0f",
        job.farmId, job.id, done, total, transport.missingCount, transport.missingValue)
end

-- Jobs:missJob's penalty: more if materials were taken.
function TheContractorMaterials.getTheftPenalty(job)
    return (job.transport.missingCount or 0) > 0 and TheContractorYardPallets.THEFT_REPUTATION or 0
end

-- From Jobs:missJob, after the logbook entry's written: the claim, on the
-- entry, and the farmer's opinion.
function TheContractorMaterials.onJobMissed(job)
    local transport = job.transport
    if (transport.missingCount or 0) <= 0 then
        return
    end
    local tc = g_currentMission.TheContractor
    local amount = math.floor(transport.missingValue + 0.5)
    local paid = tc.Claims:chargeClaim(job.farmId, amount, false)
    tc.Claims:addToJobLog(job.farmId, job.id, { cause = "materialsTaken", amount = amount, paid = paid, insured = false,
        reputationPenalty = TheContractorYardPallets.THEFT_REPUTATION })
    tc.Relationships:adjust(job.farmId, job.customerId, -TheContractorYardPallets.THEFT_RELATIONSHIP, "materialsTaken")
    tc.Inbox:postMessage(job.farmId, TheContractorMaterials.CLAIM_KIND, "tc_materialDelivery_claimTitle",
        "tc_materialDelivery_claimBody", { tostring(transport.missingCount), "$money_" .. paid }, nil,
        { farmerId = transport.farmerId })
end

-- After a load, saves and the wire (called by Transport) ------------------------------------

function TheContractorMaterials.remapVehicle(transport, oldId, newId)
    for _, pallet in ipairs(transport.pallets) do
        if pallet.vehicleId == oldId then
            pallet.vehicleId = newId
            pallet.uniqueId = TCVehicleIds.getUniqueId(newId) or pallet.uniqueId
            TheContractorRepairContracts.clearCache()
        end
    end
end

-- The pallets get their object ids back. One that was out and is gone stays
-- gone; one that never came out is sent for in updateJob.
function TheContractorMaterials.resolveSavedVehicles(transport)
    for _, pallet in ipairs(transport.pallets) do
        pallet.vehicleId = pallet.uniqueId ~= nil and TCVehicleIds.getObjectId(pallet.uniqueId) or nil
    end
end

function TheContractorMaterials.writePallets(streamId, pallets)
    streamWriteInt32(streamId, #pallets)
    for _, pallet in ipairs(pallets) do
        streamWriteInt32(streamId, pallet.load)
        streamWriteInt32(streamId, pallet.vehicleId or 0)
        streamWriteBool(streamId, pallet.wasOut == true)
        streamWriteBool(streamId, pallet.done == true)
    end
end

function TheContractorMaterials.readPallets(streamId)
    local pallets = {}
    for _ = 1, streamReadInt32(streamId) do
        local pallet = { load = streamReadInt32(streamId) }
        local vehicleId = streamReadInt32(streamId)
        pallet.vehicleId = vehicleId ~= 0 and vehicleId or nil
        pallet.wasOut = streamReadBool(streamId)
        pallet.done = streamReadBool(streamId)
        table.insert(pallets, pallet)
    end
    return pallets
end

function TheContractorMaterials.writeStream(streamId, transport)
    streamWriteInt32(streamId, #transport.loads)
    for _, load in ipairs(transport.loads) do
        streamWriteString(streamId, load.fillTypeName)
        streamWriteInt32(streamId, load.count)
    end
    TheContractorMaterials.writePallets(streamId, transport.pallets)
end

function TheContractorMaterials.readStream(streamId, transport)
    transport.loads = {}
    for _ = 1, streamReadInt32(streamId) do
        local fillTypeName = streamReadString(streamId)
        table.insert(transport.loads, { fillTypeName = fillTypeName, count = streamReadInt32(streamId) })
    end
    transport.pallets = TheContractorMaterials.readPallets(streamId)
end

function TheContractorMaterials.saveToXML(xmlFile, key, transport)
    for i, load in ipairs(transport.loads) do
        local loadKey = string.format("%s.load(%d)", key, i - 1)
        setXMLString(xmlFile, loadKey .. "#fillType", load.fillTypeName)
        setXMLInt(xmlFile, loadKey .. "#count", load.count)
    end
    for i, pallet in ipairs(transport.pallets) do
        local palletKey = string.format("%s.pallet(%d)", key, i - 1)
        setXMLInt(xmlFile, palletKey .. "#load", pallet.load)
        setXMLBool(xmlFile, palletKey .. "#wasOut", pallet.wasOut == true)
        setXMLBool(xmlFile, palletKey .. "#done", pallet.done == true)
        setXMLFloat(xmlFile, palletKey .. "#liters", pallet.liters or 0)
        local uniqueId = TCVehicleIds.getUniqueId(pallet.vehicleId) or pallet.uniqueId
        if uniqueId ~= nil then
            setXMLString(xmlFile, palletKey .. "#uniqueId", uniqueId)
        end
    end
end

function TheContractorMaterials.loadFromXML(xmlFile, key, transport)
    transport.loads, transport.pallets = {}, {}
    while true do
        local loadKey = string.format("%s.load(%d)", key, #transport.loads)
        local fillTypeName = getXMLString(xmlFile, loadKey .. "#fillType")
        if fillTypeName == nil then
            break
        end
        table.insert(transport.loads, { fillTypeName = fillTypeName,
            count = getXMLInt(xmlFile, loadKey .. "#count") or 0 })
    end
    while true do
        local palletKey = string.format("%s.pallet(%d)", key, #transport.pallets)
        local load = getXMLInt(xmlFile, palletKey .. "#load")
        if load == nil or transport.loads[load] == nil then
            break
        end
        table.insert(transport.pallets, {
            load = load,
            wasOut = getXMLBool(xmlFile, palletKey .. "#wasOut") == true,
            done = getXMLBool(xmlFile, palletKey .. "#done") == true,
            liters = getXMLFloat(xmlFile, palletKey .. "#liters") or 0,
            uniqueId = getXMLString(xmlFile, palletKey .. "#uniqueId"),
        })
    end
end
