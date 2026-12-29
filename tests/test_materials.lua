-- 273: building materials from the shop to a farmer's yard. Which orders a
-- map can have, how many pallets by their size and weight, the layout, the
-- offer, coming out beside the shop or a few at a time on its spawn places,
-- what counts as delivered, a miss (ordinary, taken, part used, never out),
-- what's left taken back, the save, the stream and the event. The real
-- Materials, Transport, YardPallets, YardBales, TCYardBays, Jobs, Job,
-- JobGeneration and Relationships, with the farmers, the shop and vehicles
-- faked.

local SIZES = {
    WOODBEAM = { 2.8, 0.95, 0.4, 2912 }, PLANKS = { 2.6, 0.9, 0.4, 1940 }, ROOFPLATES = { 1.3, 0.9, 0.4, 1580 },
    BOARDS = { 1.3, 0.9, 0.4, 1300 }, PREFABWALL = { 2.55, 1.8, 0.7, 4950 }, CEMENT = { 1.3, 0.9, 0.4, 1050 },
}

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    TheContractorRandomEvents = { DONE = "done" }
    FarmManager.SPECTATOR_FARM_ID = 0
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 1, register = function(name) return { name = name } end }
    Environment = { PERIODS_IN_YEAR = 12 }
    g_currentMission.environment = { currentYear = 1, currentPeriod = 3, currentDayInPeriod = 4, daysPerPeriod = 10,
        plannedDaysPerPeriod = 10, currentMonotonicDay = 24, dayTime = 36000000 }
    g_farmManager.getFarmById = function(_, farmId) return { farmId = farmId } end
    math.clamp = math.clamp or function(value, low, high) return math.max(low, math.min(high, value)) end
    TCCalendar = {
        getPeriodIndex = function() return 20 end,
        getPeriodFromDay = function() return 1 end,
        getDayInPeriodFromDay = function() return 1 end,
        formatDay = tostring,
    }
    TheContractorTraining = { CERTIFICATIONS = {} }
    getWorldTranslation = function(node) return node.x or 0, node.y or 0, node.z or 0 end
    g_time = 0
    CollisionFlag = { VEHICLE = 1 }
    raycastAll = function(x, y, z, _, _, _, _, callback, target)
        for _, other in ipairs(world.solids or {}) do
            local node = other.rootNode
            if math.abs(node.x - x) < 0.5 and math.abs(node.z - z) < 0.5 and (node.y or 0) <= y then
                target[callback](target, other)
            end
        end
    end
    g_currentMission.getNodeObject = function(_, nodeId) return nodeId end
    MathUtil = MathUtil or {}
    MathUtil.getYRotationFromDirection = function(x, z) return math.atan2(x, z) end
    PlacementUtil = { isInsideRestrictedZone = function() return false end }
    FSDensityMapUtil = { getFieldDataAtWorldPosition = function() return false end }
    TCZoneOutlines = { getFloorY = function() return 0.5 end }
    TCParking = { isAreaClear = function() return not world.isShopBlocked end }

    InitEventClass = function() end
    Event = { new = function(mt) return setmetatable({}, mt) end }

    world:load("src/util/TCYardBays.lua")
    world:load("src/util/TCVehicleIds.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/business/Job.lua")
    world:load("src/business/YardBales.lua")
    world:load("src/business/YardHaul.lua")
    world:load("src/business/YardPallets.lua")
    world:load("src/business/YardAnimals.lua")
    world:load("src/business/Transport.lua")
    world:load("src/business/Materials.lua")
    world:load("src/events/TCTransportEvent.lua")
    world:load("src/business/Jobs.lua")

    -- The map has everything but bathtubs, furniture and cement bricks.
    TheContractorYardPallets.clearSpecCache()
    for name in pairs(SIZES) do
        g_fillTypeManager:getFillTypeByIndex(world:addFillType(name, name)).palletFilename = name
    end
    TheContractorYardPallets.readPalletCapacity = function() return 1000 end
    TheContractorYardPallets.readPalletMass = function(name) return 0.05, SIZES[name][3] end
    for name in pairs(SIZES) do
        g_fillTypeManager:getFillTypeByIndex(g_fillTypeManager:getFillTypeIndexByName(name)).massPerLiter = 0.001
    end
    StoreItemUtil = { getSizeValues = function(name) return { width = SIZES[name][1], length = SIZES[name][2] } end }
    g_storeManager = { getItemByXMLFilename = function(_, name)
        return { xmlFilename = name, name = name, price = SIZES[name][4] }
    end }
    g_currentMission.economyManager = { getBuyPrice = function(_, storeItem) return storeItem.price end }

    -- The shop at (1000, 0); world.places: how many pallets its spawn places
    -- have room for at a time.
    VehiclePropertyState = { OWNED = 1, MISSION = 3 }
    VehicleLoadingState = { OK = 1 }
    TCStoreConfigurations = { apply = function() end }
    g_currentMission.storeSpawnPlaces, g_currentMission.usedStorePlaces = {
        { startX = 985, startY = 0, startZ = 0, dirX = 1, dirZ = 0, dirPerpX = 0, dirPerpZ = 1, width = 30, length = 20 },
    }, {}
    world.loads, world.places = {}, 0
    VehicleLoadingData = { new = function()
        local data = { position = { 0, 0, 0 } }
        function data:setStoreItem(item) self.item = item end
        function data:setPosition(x, y, z) self.position = { x, y, z } end
        function data:setRotation() end
        function data:setPropertyState(state) self.state = state end
        function data:setOwnerFarmId(farmId) self.farmId = farmId end
        function data:setCustomParameter() end
        function data:setLoadingPlace()
            world.places = world.places - 1
            self.position = { 990 + world.places * 3, 0, 0 }
            return world.places >= 0
        end
        function data:load(callback, target, args)
            self.finish = function(vehicles, state) callback(target, vehicles, state, args) end
            table.insert(world.loads, self)
        end
        return data
    end }
    TheContractorFarmerFleet = { getMachine = function() return nil end }
    TheContractorFieldBreakdowns = { getUsableYard = function(farmer)
        return farmer ~= nil and farmer.yardFarmlandId or nil
    end }
    TheContractorYards = { isOpenGround = function(farmlandId) return world.fullYard ~= farmlandId end }
    local field = {
        getId = function() return 4 end, getName = function() return "4" end, getAreaHa = function() return 2 end,
        getFarmland = function() return { getId = function() return 4 end } end,
        getCenterOfFieldWorldPosition = function() return 40, 500 end,
    }
    g_fieldManager = { getFieldById = function() return field end, getFields = function() return { field } end }

    local tc = g_currentMission.TheContractor
    world:addRelationships()
    tc.Relationships.spreadWord = function() end
    tc.Yards = { getSpots = function() return { x = 100, z = 0, spots = {} } end }
    tc.Farmers = {
        people = {
            [1] = { id = 1, name = "Tom Hargreaves", farmlandIds = { 4 }, yardFarmlandId = 40 },
            [2] = { id = 2, name = "Ann Ridley", farmlandIds = { 4 }, yardFarmlandId = 50 },
        },
        getFarmers = function(self) return { self.people[1], self.people[2] } end,
        getPerson = function(self, id) return self.people[id] end,
        getCustomerIdForJob = function(_, job) return job.transport ~= nil and job.transport.farmerId or nil end,
    }
    tc.Settings = { getJobPayMultiplier = function() return 1 end }
    world.messages = {}
    tc.Inbox = {
        postMessage = function(_, _, kind, _, _, args, _, payload)
            table.insert(world.messages, { kind = kind, args = args, payload = payload })
        end,
        getMessageCustomer = function() return tc.Farmers.people[1] end,
        removeMessagesForJob = function() end,
    }
    TheContractorRepairContracts = { clearCache = function() end, getContractVehicleIds = function() return {} end,
        UNSEEN_DISTANCE = 150, isFavourJob = function() return false end }
    world.players = {}
    TheContractorFallenTree = { getPlayerPositions = function() return world.players end }
    tc.Jobs = TheContractorJobs.new()
    tc.Transport = TheContractorTransport.new()
    tc.Materials = TheContractorMaterials.new()

    -- What missJob needs.
    world.reputation, world.claims = 0, {}
    tc.Reputation = { addReputation = function(_, _, amount) world.reputation = world.reputation + amount end }
    tc.Claims = {
        chargeClaim = function(_, _, amount, insured)
            table.insert(world.claims, { amount = amount, insured = insured })
            return amount
        end,
        addToJobLog = function(_, _, _, claim) world.claims[#world.claims].cause = claim.cause end,
    }
    tc.Cooldown = { startCooldown = function() end }
    tc.Logbook = { recordJobMissed = function() end }
    tc.Dispatch = { stopJob = function() end, isJobActive = function() return false end,
        takeRanOutOfFill = function() end }
    tc.Parking = { returnVehicles = function() end, returnHiddenVehicles = function() end }
    tc.Staff = { setWorkerStatus = function() end }
    TCJobProgress = { clearJob = function() end }
    TCHaulage = { stopDelivery = function() end, emptyHarvestersAfterJob = function() end }
    TCFieldPreparation = { clearUpAfterJob = function() end, finishField = function() end }
    TCJobMissedEvent = { new = function() return {} end, showNotification = function() end }
    TCJobStateChangedEvent = { new = function() return {} end }
    AIMessageSuccessStoppedByUser = { new = function() end }

    function world:makeOffer(order)
        tc.Materials.forcedOrder, tc.Materials.forcedFarmerId = order or "barn", 1
        local data = tc.Materials:pickRequest(1)
        assertTrue(data ~= nil, "a farmer asks")
        tc.Materials:onAsked({ id = 1, farmId = 1, data = data })
        for _, job in pairs(tc.Jobs.jobsByFarm[1]) do return job end
    end
    function world:tick(ms)
        g_time = g_time + (ms or 0)
        tc.Transport:update(TheContractorTransport.CHECK_MS)
    end
    -- Every pallet on its way is there, full.
    function world:finishLoads()
        local vehicles = {}
        local loads = self.loads
        self.loads = {}
        for _, data in ipairs(loads) do
            local vehicle = self:addVehicle({ name = data.item.name, farmId = data.farmId, fillUnits = {
                { capacity = 1000, supported = { g_fillTypeManager:getFillTypeIndexByName(data.item.name) } } } })
            vehicle.rootNode = { x = data.position[1], y = data.position[2], z = data.position[3] }
            vehicle.rootVehicle = vehicle
            function vehicle:getUniqueId() return "pallet" .. self.id end
            function vehicle:delete() self.isDeleted = true end
            data.finish({ vehicle }, VehicleLoadingState.OK)
            table.insert(vehicles, vehicle)
        end
        return vehicles
    end
    function world:takeOn(job)
        job.state = TheContractorJob.STATE.ALLOCATED
        tc.Transport:onJobAccepted(job)
        return self:finishLoads()
    end
    -- Put down in the yard's area and left there.
    function world:putDown(job, vehicle)
        vehicle.rootNode.x, vehicle.rootNode.z = job.transport.x, job.transport.z
        self:tick()
        self:tick()
    end
    return world, tc
end

test("the orders: only those whose pallets the map has, a flatbed's load by size and weight", function()
    setup()
    local M = TheContractorMaterials
    local keys = {}
    for _, order in ipairs(M.getPossibleOrders()) do keys[order.key] = true end
    assertTrue(keys.barn and keys.roof and keys.shed)
    assertTrue(not keys.wall and not keys.cottages)
    for _, key in ipairs({ "barn", "roof", "shed" }) do
        local area, mass = 0, 0
        for _, load in ipairs(M.getLoads(M.getOrder(key))) do
            assertTrue(load.count >= 1)
            area = area + load.count * load.spec.width * load.spec.length
            mass = mass + load.count * load.spec.mass
        end
        assertTrue(area <= TheContractorYardPallets.DECK_AREA and mass <= TheContractorYardPallets.DECK_MASS + 1e-6, key)
    end
    local big = M.getLoads(M.getOrder("shed"))[1]
    assertTrue(big.count < M.getLoads(M.getOrder("roof"))[1].count, "fewer of the big ones")
    assertNear(big.spec.mass, 0.7, 1e-9, "no more than its XML lets it weigh")
    assertEquals(TheContractorYardPallets.getLoadCount({ width = 20, length = 20, mass = 50 }, 1), 1)
end)

test("the layout: every pallet inside, none on another", function()
    setup()
    local sizes = {}
    for _ = 1, 3 do table.insert(sizes, { width = 2.8, length = 0.95 }) end
    for _ = 1, 7 do table.insert(sizes, { width = 1.3, length = 0.9 }) end
    local layout = TheContractorMaterials.getLayout(sizes)
    assertEquals(#layout.spots, #sizes)
    for i, a in ipairs(layout.spots) do
        assertTrue(math.abs(a.across) + sizes[i].width / 2 <= layout.width / 2 + 1e-6)
        assertTrue(math.abs(a.along) + sizes[i].length / 2 <= layout.length / 2 + 1e-6)
        for j = i + 1, #sizes do
            local b = layout.spots[j]
            assertTrue(math.abs(a.across - b.across) >= (sizes[i].width + sizes[j].width) / 2 or
                math.abs(a.along - b.along) >= (sizes[i].length + sizes[j].length) / 2, i .. " on " .. j)
        end
    end
end)

test("the offer: priced by the pallet and the way, its area held, one transport job at a time", function()
    local world, tc = setup()
    local job = world:makeOffer()
    local transport = job.transport
    assertEquals(job.jobType, "materialDelivery")
    assertTrue(job:isYardJob())
    assertEquals(job.customerId, 1)
    assertEquals(#transport.pallets, transport.loads[1].count + transport.loads[2].count)
    assertEquals(job:getPrice(), TheContractorYardPallets.getBasePrice(#transport.pallets,
        math.sqrt((transport.shopX - transport.x) ^ 2 + (transport.shopZ - transport.z) ^ 2), 1))
    local args = world.messages[1].args
    assertEquals(args[1], "barn")
    assertEquals(args[2], "WOODBEAM")
    assertEquals(args[5], tostring(transport.loads[2].count))
    assertEquals(#TheContractorMaterials.getOfferArgs(world.messages[1]), 3)
    assertEquals(#world.loads, 0, "nothing out before it's taken on")
    assertEquals(#TCYardBays.getClaims(), 1)
    assertEquals(tc.Materials:pickRequest(1), nil, "one at a time")
    tc.Materials.forcedFarmerId = nil
    assertEquals(tc.Materials:pickRequest(2).farmerId, 2, "and one in a yard")
    assertEquals(#TheContractorTransport.getRows(job), 2)
    assertEquals(next(TheContractorTransport.getSpots(job)), nil)
end)

test("nobody asks: no room in the yard (another farmer does), no shop, not the map's materials", function()
    local world, tc = setup()
    world.fullYard = 40
    for _ = 1, 5 do assertEquals(tc.Materials:pickRequest(1).farmerId, 2) end
    tc.Materials.forcedFarmerId = 1
    assertEquals(tc.Materials:pickRequest(1), nil)
    world.fullYard = nil
    assertTrue(tc.Materials:pickRequest(1) ~= nil)
    tc.Materials.forcedOrder = "cottages"
    assertEquals(tc.Materials:pickRequest(1), nil)
    tc.Materials.forcedOrder = nil
    g_currentMission.storeSpawnPlaces = {}
    assertEquals(tc.Materials:pickRequest(1), nil)
end)

test("taken on: every pallet out beside the shop, off the spawn places, the farm's and full", function()
    local world = setup()
    local job = world:makeOffer()
    local vehicles = world:takeOn(job)
    assertEquals(#vehicles, #job.transport.pallets)
    assertTrue(not TheContractorTransport.isWaiting(job))
    for i, vehicle in ipairs(vehicles) do
        assertTrue(not TheContractorTransport.isOnSpawnPlace(vehicle.rootNode.x, vehicle.rootNode.z))
        assertTrue(vehicle.rootNode.y > 0.5, "on the paving")
        assertEquals(vehicle.farmId, 1)
        assertEquals(vehicle.fillUnits[1].level, 1000)
        assertEquals(job.transport.pallets[i].vehicleId, vehicle.id)
    end
    assertEquals(#TheContractorTransport.getVehicleIds(job.transport), #vehicles)
    world:tick(TheContractorTransport.SHOP_RETRY_MS)
    assertEquals(#world.loads, 0)
end)

test("no clear ground: a few at a time on the spawn places, as there's room", function()
    local world, tc = setup()
    world.isShopBlocked = true
    local job = world:makeOffer()
    local total = #job.transport.pallets
    job.state = TheContractorJob.STATE.ALLOCATED
    tc.Transport:onJobAccepted(job)
    assertEquals(#world.loads, 0, "full")
    assertTrue(TheContractorTransport.neverOut(job))
    world.places = 3
    world:tick(TheContractorTransport.SHOP_RETRY_MS)
    assertEquals(#world.loads, 3)
    world.places = 3
    world:tick(TheContractorTransport.SHOP_RETRY_MS)
    assertEquals(#world.loads, 3, "not while they're loading")
    world:finishLoads()
    assertTrue(TheContractorTransport.isWaiting(job))
    assertTrue(not TheContractorTransport.neverOut(job), "some are out and not delivered")
    world.places = 100
    world:tick(TheContractorTransport.SHOP_RETRY_MS)
    assertEquals(#world.loads, total - 3)
    world:finishLoads()
    assertTrue(not TheContractorTransport.isWaiting(job))
end)

test("pallets that won't load are given up; ones that land after the job's over are deleted", function()
    local world, tc = setup()
    local job = world:makeOffer()
    job.state = TheContractorJob.STATE.ALLOCATED
    tc.Transport:onJobAccepted(job)
    for _ = 1, TheContractorTransport.MAX_LOAD_TRIES do
        assertTrue(#world.loads > 0)
        local loads = world.loads
        world.loads = {}
        for _, data in ipairs(loads) do data.finish({}, 2) end
        world:tick(TheContractorTransport.SHOP_RETRY_MS)
    end
    assertEquals(#world.loads, 0)

    world, tc = setup()
    job = world:makeOffer()
    job.state = TheContractorJob.STATE.ALLOCATED
    tc.Transport:onJobAccepted(job)
    job.state = TheContractorJob.STATE.MISSED
    for _, vehicle in ipairs(world:finishLoads()) do assertTrue(vehicle.isDeleted) end
end)

test("delivered: put down in the area, at rest, off forks and trailer, and full; then it's taken", function()
    local world = setup()
    local job = world:makeOffer()
    local vehicles = world:takeOn(job)
    local pallet = vehicles[1]
    local function isTaken() return pallet.isDeleted == true end
    pallet.dynamicMountObject = {}
    world:putDown(job, pallet)
    assertTrue(not isTaken(), "on the forks")
    pallet.dynamicMountObject = nil
    local trailer = world:addVehicle({ name = "Flatbed" })
    trailer.rootNode, trailer.rootVehicle = { x = pallet.rootNode.x, y = 0, z = pallet.rootNode.z }, trailer
    world.solids = { pallet, trailer }
    world:putDown(job, pallet)
    assertTrue(not isTaken(), "on the trailer")
    world.solids = { pallet }
    pallet.fillUnits[1].level = 500
    world:putDown(job, pallet)
    assertTrue(not isTaken(), "half used")
    pallet.fillUnits[1].level = 1000
    for i = 1, 3 do
        pallet.rootNode.x = job.transport.x + i * 0.5
        world:tick()
        assertTrue(not isTaken(), "moving")
    end
    world:tick()
    assertTrue(isTaken())
    assertEquals(TheContractorMaterials.getCounts(job.transport), 1)
    local other = world:addVehicle({ name = "WOODBEAM" })
    other.rootNode, other.rootVehicle = { x = job.transport.x, z = job.transport.z }, other
    world:tick()
    world:tick()
    assertEquals(TheContractorMaterials.getCounts(job.transport), 1, "someone else's pallet")
    assertTrue(not other.isDeleted)
    for i = 2, #vehicles do world:putDown(job, vehicles[i]) end
    assertEquals(TheContractorTransport.getCompletion(job), 1)
end)

test("a stack goes from the bottom up", function()
    local world = setup()
    local job = world:makeOffer()
    local vehicles = world:takeOn(job)
    local bottom, top = vehicles[1], vehicles[2]
    world.solids = { bottom, top }
    top.rootNode.y, bottom.rootNode.y = 0.95, 0
    top.rootNode.x, top.rootNode.z = job.transport.x, job.transport.z
    world:putDown(job, bottom)
    assertTrue(bottom.isDeleted, "the one on top isn't carrying it")
end)

test("a miss with the pallets still there is ordinary; they go back once nobody's near", function()
    local world, tc = setup()
    local job = world:makeOffer()
    local vehicles = world:takeOn(job)
    world:putDown(job, vehicles[1])
    tc.Jobs:missJob(job)
    assertEquals(#world.claims, 0, "neither what's delivered nor what's still there")
    assertTrue(world.reputation < 0)
    world.players = { { x = vehicles[2].rootNode.x, z = vehicles[2].rootNode.z } }
    world:tick()
    assertTrue(not vehicles[2].isDeleted)
    world.players = {}
    world:tick()
    for _, vehicle in ipairs(vehicles) do assertTrue(vehicle.isDeleted) end
    assertTrue(job.transport.collected)
end)

test("a miss with pallets gone or part used: their shop price claimed, uninsured, and more lost", function()
    local world, tc = setup()
    local job = world:makeOffer()
    local vehicles = world:takeOn(job)
    world:putDown(job, vehicles[1])
    vehicles[2]:delete()
    vehicles[#vehicles].fillUnits[1].level = 250
    tc.Jobs:missJob(job)
    assertEquals(#world.claims, 1)
    assertEquals(world.claims[1].amount, 2912 + 1940 * 0.75)
    assertEquals(world.claims[1].insured, false)
    assertEquals(world.claims[1].cause, "materialsTaken")
    local claim = world.messages[#world.messages]
    assertEquals(claim.kind, TheContractorMaterials.CLAIM_KIND)
    assertEquals(claim.args[1], "2")
    assertEquals(claim.payload.farmerId, 1)

    local other, otherTc = setup()
    local ordinary = other:makeOffer()
    other:putDown(ordinary, other:takeOn(ordinary)[1])
    otherTc.Jobs:missJob(ordinary)
    assertEquals(world.reputation, other.reputation - TheContractorYardPallets.THEFT_REPUTATION)
    assertEquals(tc.Relationships:getScore(1, 1),
        otherTc.Relationships:getScore(1, 1) - TheContractorYardPallets.THEFT_RELATIONSHIP)
end)

test("a miss with pallets there was never room for costs nothing, if the rest are delivered", function()
    local world, tc = setup()
    world.isShopBlocked = true
    local job = world:makeOffer()
    world.places = 1
    local vehicles = world:takeOn(job)
    assertEquals(#vehicles, 1)
    world:putDown(job, vehicles[1])
    tc.Jobs:missJob(job)
    assertEquals(world.reputation, 0)
    assertEquals(#world.claims, 0)
end)

test("a load part way: delivered, out, gone and still to come each stay as they were", function()
    local world, tc = setup()
    world.isShopBlocked = true
    local job = world:makeOffer()
    world.places = 3
    local vehicles = world:takeOn(job)
    world:putDown(job, vehicles[1])
    vehicles[2]:delete()
    local xmlFile = {}
    TheContractorTransport.saveToXML(xmlFile, "job", job.transport)
    job.transport = TheContractorTransport.loadFromXML(xmlFile, "job")
    TCVehicleIds.getObjectId = function(uniqueId)
        return uniqueId == vehicles[3]:getUniqueId() and vehicles[3].id or nil
    end
    tc.Transport:resolveSavedVehicles()
    local pallets = job.transport.pallets
    assertTrue(pallets[1].done)
    assertTrue(pallets[2].wasOut and pallets[2].vehicleId == nil)
    assertEquals(pallets[3].vehicleId, vehicles[3].id)
    assertEquals(pallets[3].liters, 1000)
    tc.Materials.spawns = {}
    world.places = 100
    world:tick()
    assertEquals(#world.loads, #pallets - 3, "only the ones that never came out")
    tc.Transport:remapVehicle(vehicles[3].id, 999)
    assertEquals(pallets[3].vehicleId, 999)
end)

test("the stream and the event: what's out and what's delivered, on a client", function()
    local world, tc = setup()
    local job = world:makeOffer()
    local vehicles = world:takeOn(job)
    world:putDown(job, vehicles[1])
    local stream = world:newStream()
    TheContractorTransport.writeStream(stream, job.transport)
    local copy = TheContractorTransport.readStream(stream)
    assertEquals(copy.loads[2].fillTypeName, "PLANKS")
    assertEquals(copy.loads[2].count, job.transport.loads[2].count)
    assertTrue(copy.pallets[1].done)
    assertEquals(copy.pallets[2].vehicleId, vehicles[2].id)
    assertEquals(copy.pallets[2].liters, nil, "the server's own")

    stream = world:newStream()
    TCTransportEvent.new(1, job.id, job.transport):writeStream(stream)
    for _, pallet in ipairs(copy.pallets) do pallet.done, pallet.wasOut, pallet.vehicleId = false, false, nil end
    job.transport = copy
    TCTransportEvent.emptyNew():readStream(stream)
    assertTrue(job.transport.pallets[1].done)
    assertEquals(job.transport.pallets[2].vehicleId, vehicles[2].id)
    assertTrue(not TheContractorTransport.isWaiting(job))
end)

test("the map: on a pallet still to deliver (the shop until it's out), and the yard", function()
    local world, tc = setup()
    world.isShopBlocked = true
    local job = world:makeOffer()
    job.state = TheContractorJob.STATE.ALLOCATED
    assertEquals(TheContractorTransport.getSpots(job).materials.x, job.transport.shopX)
    world.isShopBlocked = false
    local vehicles = world:takeOn(job)
    vehicles[1].rootNode.x = 700
    assertEquals(TheContractorTransport.getSpots(job).materials.x, 700)
    assertEquals(TheContractorTransport.getSpots(job).yard.x, job.transport.x)
    assertTrue(TheContractorTransport.getMarkedAreas(job)[job.id .. "_yard"] ~= nil)
    job.state = TheContractorJob.STATE.COMPLETED
    assertEquals(next(TheContractorTransport.getSpots(job)), nil)
    assertEquals(next(TheContractorTransport.getMarkedAreas(job)), nil)
end)

test("the console: an order and a farmer, in any order", function()
    local _, tc = setup()
    assertEquals(tc.Materials:prepareTrigger({ "Ann", "Roof", "Ridley" }), nil)
    local data = tc.Materials:pickRequest(1)
    assertEquals(data.order, "roof")
    assertEquals(data.farmerId, 2)
    assertTrue(tc.Materials:prepareTrigger({ "nobody" }) ~= nil)
end)
