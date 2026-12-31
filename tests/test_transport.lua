-- 271, 272: moving a farmer's new and old machines. Which replacements can be asked
-- about, the hold and its release, the shop full and then free, what counts
-- as delivered, the end of the job, a sold yard, a retirement, the save and
-- the stream; the old one's collection, the shop's area for it, and a round
-- trip in either order. The real Transport, TCYardBays, YardBales, Jobs, Job, JobGeneration and
-- Relationships, with the farmers, their fleet, the shop and vehicles faked.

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
    getWorldTranslation = function(node) return node.x or 0, 0, node.z or 0 end
    g_time = 0
    CollisionFlag = { VEHICLE = 1 }
    raycastAll = function(_, _, _, _, _, _, _, callback, target)
        for _, nodeId in ipairs(world.below or {}) do target[callback](target, nodeId) end
    end
    g_currentMission.getNodeObject = function(_, nodeId) return nodeId end

    MathUtil = MathUtil or {}
    MathUtil.getYRotationFromDirection = function(x, z) return math.atan2(x, z) end
    PlacementUtil = { isInsideRestrictedZone = function() return false end }
    FSDensityMapUtil = { getFieldDataAtWorldPosition = function(x, _, z)
        return world.isField ~= nil and world.isField(x, z) or false
    end }
    TCZoneOutlines = { getFloorY = function(x, z) return world.floorY ~= nil and world.floorY(x, z) or 0 end }
    TCParking = { isAreaClear = function(x, z) return world.isBlocked == nil or not world.isBlocked(x, z) end }

    world:load("src/util/TCYardBays.lua")
    world:load("src/util/TCVehicleIds.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/business/Job.lua")
    world:load("src/business/YardBales.lua")
    world:load("src/business/YardHaul.lua")
    world:load("src/business/YardPallets.lua")
    world:load("src/business/YardAnimals.lua")
    world:load("src/business/Transport.lua")
    world:load("src/business/Jobs.lua")

    -- The shop at (1000, 0), with room unless world.shopFull.
    VehiclePropertyState = { MISSION = 3 }
    VehicleLoadingState = { OK = 1 }
    TCStoreConfigurations = { apply = function() end }
    g_currentMission.storeSpawnPlaces, g_currentMission.usedStorePlaces = {
        -- 30 m along x from (985, 0), 20 m deep, facing +z.
        { startX = 985, startY = 0, startZ = 0, dirX = 1, dirZ = 0, dirPerpX = 0, dirPerpZ = 1, width = 30, length = 20 },
    }, {}
    g_storeManager = { getItemByXMLFilename = function(_, xml) return { name = xml, xmlFilename = xml } end }
    VehicleLoadingData = { new = function()
        return {
            position = { 0, 0, 0 },
            setStoreItem = function(self, item) self.item = item end,
            setLoadingPlace = function(self)
                self.position = { 1000, 0, 0 }
                return not world.shopFull
            end,
            setPropertyState = function(self, state) self.state = state end,
            setOwnerFarmId = function(self, farmId) self.farmId = farmId end,
            load = function(self, callback, target, args)
                table.insert(world.loads, { data = self,
                    finish = function(vehicles, state) callback(target, vehicles, state, args) end })
            end,
        }
    end }
    world.loads = {}
    NetworkUtil.convertToNetworkFilename = function(name) return "$net/" .. name end
    NetworkUtil.convertFromNetworkFilename = function(name) return (name:gsub("^%$net/", "")) end

    local tractor = { id = 7, role = "mediumTractor", xmlFilename = "tractor.xml", hours = 5 }
    local header = { id = 9, role = "header", xmlFilename = "header.xml", attachedTo = 8 }
    world.outMachines = {}
    TheContractorFarmerFleet = {
        ROLE = { MEDIUM_TRACTOR = "mediumTractor", PLOUGH = "plough" },
        getMachine = function(farmer, id)
            for _, machine in ipairs(farmer ~= nil and farmer.machines or {}) do
                if machine.id == id then return machine end
            end
        end,
        getMachinesByRole = function() return {} end,
        getSizeModel = function(xml) return { xmlFilename = xml, name = xml, width = 2.5, length = 5, height = 3 } end,
        getModelName = function(xml) return xml end,
        getReplaceHours = function() return 40 end,
        deriveAgeMonths = function() return 60 end,
        isDrivable = function(machine) return machine.role == "mediumTractor" end,
        isAnyOut = function(_, machine) return world.outMachines[machine.id] == true end,
        applyToVehicle = function(vehicle, farmerId, machineId, isLoan)
            vehicle.applied = { farmerId = farmerId, machineId = machineId, isLoan = isLoan }
        end,
    }
    world.yardRoom = true
    TheContractorFieldBreakdowns = {
        getUsableYard = function(farmer) return farmer ~= nil and farmer.yardFarmlandId or nil end,
        pickYardSpot = function(_, _, _, kept)
            world.kept = kept
            if world.yardRoom == false or (kept ~= nil and #kept > 0 and world.oneSpot) then return nil end
            if kept ~= nil then return 150, 0, 0 end
            return 100, 0, 0
        end,
    }
    TheContractorFarmers = { getAcres = function() return 50 end, getLand = function() return {} end }
    local field = {
        getId = function() return 4 end, getName = function() return "4" end, getAreaHa = function() return 2 end,
        getFarmland = function() return { getId = function() return 4 end } end,
        getCenterOfFieldWorldPosition = function() return 40, 500 end,
    }
    g_fieldManager = { getFieldById = function() return field end, getFields = function() return { field } end }

    local tc = g_currentMission.TheContractor
    world:addRelationships()
    tc.Farmers = {
        people = {
            [1] = { id = 1, name = "Tom Hargreaves", farmlandIds = { 4 }, yardFarmlandId = 40,
                machines = { tractor, header } },
            [2] = { id = 2, name = "Ann Ridley", farmlandIds = { 4 }, yardFarmlandId = 50,
                machines = { { id = 3, role = "plough", xmlFilename = "plough.xml" } } },
        },
        getFarmers = function(self) return { self.people[1], self.people[2] } end,
        getPerson = function(self, id) return self.people[id] end,
        getCustomerIdForJob = function(_, job) return job.transport ~= nil and job.transport.farmerId or nil end,
    }
    tc.Company = { companyNames = { [1] = "Smith Contracting" } }
    tc.Settings = { getJobPayMultiplier = function() return 1 end }
    world.messages, world.collected = {}, {}
    tc.Inbox = {
        postMessage = function(_, _, kind, _, _, args, _, payload)
            table.insert(world.messages, { kind = kind, args = args, payload = payload })
        end,
        removeMessagesForJob = function() end,
    }
    TheContractorRepairContracts = { clearCache = function() end, getContractVehicleIds = function() return {} end }
    TheContractorRepairContracts.deleteVehicle = function(vehicle) if vehicle ~= nil then vehicle:delete() end end
    world.queued = {}
    tc.RepairContracts = { queueLoanArrival = function(_, farmId, jobId, farmer, machine, model, spot, _, owner)
        table.insert(world.queued, { farmId = farmId, jobId = jobId, farmerId = farmer.id, machineId = machine.id,
            xmlFilename = model.xmlFilename, x = spot.x, z = spot.z, rotY = spot.rotY, loanOwner = owner })
    end, queueLoanCollection = function(_, _, farmerId, vehicleId, _, machineId, whenUnseen)
        table.insert(world.collected, { farmerId = farmerId, vehicleId = vehicleId, machineId = machineId,
            whenUnseen = whenUnseen })
    end }
    TCTransportEvent = { new = function() return {} end }
    tc.Jobs = TheContractorJobs.new()
    tc.Transport = TheContractorTransport.new()

    function world:replace(farmerId, machine, old)
        tc.Transport:onMachineReplaced(tc.Farmers.people[farmerId], machine, old)
    end
    -- kind: with what the tractor was, else only a delivery's possible.
    function world:makeOffer(kind)
        self:replace(1, tractor, kind ~= nil and { xmlFilename = "old.xml", hours = 42, ageMonths = 70 } or nil)
        tc.Transport.forcedKind = kind or "machineDelivery"
        local data = tc.Transport:pickRequest(1)
        assertTrue(data ~= nil, "a farmer asks")
        tc.Transport:onAsked({ id = 1, farmId = 1, data = data })
        for _, job in pairs(tc.Jobs.jobsByFarm[1]) do return job end
    end
    function world:tick(ms)
        g_time = g_time + (ms or 0)
        tc.Transport:update(TheContractorTransport.CHECK_MS)
    end
    function world:addMachine()
        local vehicle = self:addVehicle({ name = "Tractor" })
        vehicle.rootNode, vehicle.speed, vehicle.implements = { x = 1000, z = 0 }, 0, {}
        vehicle.rootVehicle = vehicle
        function vehicle:getUniqueId() return "machine" .. self.id end
        function vehicle:getLastSpeed() return self.speed end
        function vehicle:getIsControlled() return self.controlled == true end
        function vehicle:getAttacherVehicle() return self.attacher end
        function vehicle:getAttachedImplements() return self.implements end
        function vehicle:delete() self.isDeleted = true end
        return vehicle
    end
    -- The old one's out in the yard.
    function world:arrive()
        local vehicle = self:addMachine()
        local entry = self.queued[#self.queued]
        vehicle.rootNode.x, vehicle.rootNode.z = entry.x, entry.z
        function vehicle:setOperatingTime(ms) self.operatingMs = ms end
        tc.Transport:onLoanArrived(entry, vehicle)
        return vehicle
    end
    function world:takeOn(job)
        job.state = TheContractorJob.STATE.ALLOCATED
        tc.Transport:onJobAccepted(job)
        local vehicle = self:addMachine()
        self.loads[#self.loads].finish({ vehicle }, VehicleLoadingState.OK)
        return vehicle
    end
    return world, tc, tractor, header
end

test("what can be asked about: this month's replacements that stand by themselves", function()
    local world, tc, tractor, header = setup()
    assertEquals(tc.Transport:getRate(), 0)
    assertEquals(tc.Transport:pickRequest(1), nil)
    world:replace(1, header)
    assertEquals(tc.Transport:getRate(), 0, "a header goes with its combine")
    world:replace(1, tractor)
    assertNear(tc.Transport:getRate(), TheContractorTransport.OFFER_CHANCE, 1e-9)
    tc.Company.companyNames[2] = "Other"
    assertNear(tc.Transport:getRate(), TheContractorTransport.OFFER_CHANCE / 2, 1e-9, "shared")
    local data = tc.Transport:pickRequest(1)
    assertEquals(data.farmerId, 1)
    assertEquals(data.machineId, 7)
    tc.Transport:onMonthPassed()
    assertEquals(tc.Transport:pickRequest(1), nil, "delivered long since")
end)

test("nobody asks: machine out, no yard, no room there or at the shop, fallen out, one on already", function()
    local world, tc, tractor = setup()
    world:replace(1, tractor)
    world.outMachines[7] = true
    assertEquals(tc.Transport:pickRequest(1), nil, "out")
    world.outMachines = {}
    world.yardRoom = false
    assertEquals(tc.Transport:pickRequest(1), nil, "no room in the yard")
    world.yardRoom = true
    world.shopFull = true
    assertEquals(tc.Transport:pickRequest(1), nil, "no room at the shop")
    world.shopFull = false
    tc.Farmers.people[1].yardFarmlandId = nil
    assertEquals(tc.Transport:pickRequest(1), nil, "no yard")
    tc.Farmers.people[1].yardFarmlandId = 40
    local getOfferWeight = tc.Relationships.getOfferWeight
    tc.Relationships.getOfferWeight = function() return 0 end
    assertEquals(tc.Transport:pickRequest(1), nil, "fallen out")
    tc.Relationships.getOfferWeight = getOfferWeight
    world:makeOffer()
    world:replace(2, tc.Farmers.people[2].machines[1])
    assertEquals(tc.Transport:pickRequest(1), nil, "one at a time")
    assertTrue(tc.Transport:pickRequest(2) ~= nil, "another farm, another farmer")
end)

test("the offer: priced from the shop to the yard, and asked about once", function()
    local world, tc = setup()
    local job = world:makeOffer()
    assertEquals(job.jobType, "machineDelivery")
    assertTrue(job:isYardJob())
    assertEquals(job.customerId, 1)
    assertEquals(job:getPrice(), TheContractorTransport.getBasePrice(900, 1))
    assertEquals(#tc.Transport.replaced, 0)
    assertEquals(world.messages[1].payload.jobId, job.id)
    assertEquals(world.messages[1].args[1], "$net/tractor.xml")
    assertEquals(world.messages[1].args[2], "drive")
    assertEquals(#world.loads, 0, "nothing at the shop before it's taken on")
    local _, farmers = TheContractorYardBales.getOpenJobs()
    assertTrue(farmers[1], "one job in a yard at a time")
end)

test("the console: any machine that stands by itself, by role and farmer", function()
    local _, tc = setup()
    assertEquals(tc.Transport:prepareTrigger({ "plough" }), nil)
    assertEquals(tc.Transport:pickRequest(1).machineId, 3)
    assertEquals(tc.Transport:prepareTrigger({ "tom", "hargreaves" }), nil)
    assertEquals(tc.Transport:pickRequest(1).machineId, 7)
    assertTrue(tc.Transport:prepareTrigger({ "nobody" }) ~= nil)
    tc.Transport:clearForced()
    assertEquals(tc.Transport:pickRequest(1), nil)
end)

test("the shop's full, then free: the job waits, tried every so often, and one machine comes out", function()
    local world, tc = setup()
    local job = world:makeOffer()
    world.shopFull = true
    job.state = TheContractorJob.STATE.ALLOCATED
    tc.Transport:onJobAccepted(job)
    assertEquals(#world.loads, 0)
    assertTrue(TheContractorTransport.isWaiting(job))
    assertTrue(TheContractorTransport.neverOut(job))
    world.shopFull = false
    world:tick()
    assertEquals(#world.loads, 0, "not yet")
    world:tick(TheContractorTransport.SHOP_RETRY_MS)
    assertEquals(#world.loads, 1)
    world:tick(TheContractorTransport.SHOP_RETRY_MS)
    assertEquals(#world.loads, 1, "on its way already")
    local vehicle = world:addMachine()
    world.loads[1].finish({ vehicle }, VehicleLoadingState.OK)
    assertEquals(world.loads[1].data.state, VehiclePropertyState.MISSION)
    assertEquals(world.loads[1].data.farmId, 1)
    assertEquals(job.transport.vehicleId, vehicle.id)
    assertEquals(vehicle.applied.machineId, 7)
    assertTrue(vehicle.applied.isLoan)
    assertTrue(not TheContractorTransport.isWaiting(job) and not TheContractorTransport.neverOut(job))
    world:tick(TheContractorTransport.SHOP_RETRY_MS)
    assertEquals(#world.loads, 1)
end)

test("a model that won't load is given up; one that lands after the job's over is deleted", function()
    local world, tc = setup()
    local job = world:makeOffer()
    job.state = TheContractorJob.STATE.ALLOCATED
    tc.Transport:onJobAccepted(job)
    for i = 1, TheContractorTransport.MAX_LOAD_TRIES + 2 do
        if world.loads[i] ~= nil then world.loads[i].finish({}, 2) end
        world:tick(TheContractorTransport.SHOP_RETRY_MS)
    end
    assertEquals(#world.loads, TheContractorTransport.MAX_LOAD_TRIES)

    world, tc = setup()
    job = world:makeOffer()
    job.state = TheContractorJob.STATE.ALLOCATED
    tc.Transport:onJobAccepted(job)
    job.state = TheContractorJob.STATE.MISSED
    local vehicle = world:addMachine()
    world.loads[1].finish({ vehicle }, VehicleLoadingState.OK)
    assertTrue(vehicle.isDeleted)
    assertEquals(job.transport.vehicleId, nil)
end)

test("delivered: standing by itself in the area", function()
    local world = setup()
    local job = world:makeOffer()
    local vehicle = world:takeOn(job)
    local function done() return TheContractorTransport.getCompletion(job) == 1 end
    assertTrue(not done(), "still at the shop")
    vehicle.rootNode.x = 100 + TheContractorTransport.AREA_SIZE * 0.5 - 0.5
    assertTrue(done())
    vehicle.rootNode.x = 100 + TheContractorTransport.AREA_SIZE * 0.5 + 0.5
    assertTrue(not done(), "outside")
    vehicle.rootNode.x = 100
    vehicle.speed = 5
    assertTrue(not done(), "moving")
    vehicle.speed = 0
    vehicle.controlled = true
    assertTrue(not done(), "someone in it")
    vehicle.controlled = false
    vehicle.attacher = {}
    assertTrue(not done(), "hitched")
    vehicle.attacher = nil
    vehicle.implements = { {} }
    assertTrue(not done(), "pulling something")
    vehicle.implements = {}
    vehicle.tensionMountObject = {}
    assertTrue(not done(), "strapped down")
    vehicle.tensionMountObject = nil
    local trailer = world:addMachine()
    world.below = { vehicle, trailer }
    assertTrue(not done(), "on a trailer")
    world.below = { vehicle }
    assertTrue(done(), "itself doesn't count")
end)

test("over: the machine's taken once, and the map shows the machine and the yard only meanwhile", function()
    local world = setup()
    local job = world:makeOffer()
    assertEquals(next(TheContractorTransport.getSpots(job)), nil)
    local vehicle = world:takeOn(job)
    vehicle.rootNode.x = 700
    local spots = TheContractorTransport.getSpots(job)
    assertEquals(spots.newMachine.x, 700)
    assertEquals(spots.yard.x, 100)
    assertTrue(spots.oldMachine == nil and spots.shop == nil)
    job.state = TheContractorJob.STATE.COMPLETED
    world:tick()
    world:tick()
    assertEquals(#world.collected, 1)
    assertEquals(world.collected[1].vehicleId, vehicle.id)
    assertEquals(world.collected[1].machineId, 7)
    assertTrue(world.collected[1].whenUnseen)
    assertEquals(next(TheContractorTransport.getSpots(job)), nil)
end)

test("the yard's sold: an offer's taken back, a job taken on carries on", function()
    local world, tc = setup()
    local ended = {}
    tc.Jobs.transitionJobState = function(_, _, jobId, state) ended[jobId] = state end
    local job = world:makeOffer()
    world:tick()
    assertEquals(ended[job.id], nil)
    tc.Farmers.people[1].yardFarmlandId = nil
    world:tick()
    assertEquals(ended[job.id], TheContractorJob.STATE.DECLINED)
    ended = {}
    local vehicle = world:takeOn(job)
    world:tick()
    assertEquals(ended[job.id], nil)
    vehicle.rootNode.x = 100
    assertEquals(TheContractorTransport.getCompletion(job), 1)
end)

test("a miss: ordinary with the machine out, free if it never came out", function()
    for _, wasOut in ipairs({ true, false }) do
        local world, tc = setup()
        local job = world:makeOffer()
        world.reputation = 0
        tc.Reputation = { addReputation = function(_, _, amount) world.reputation = world.reputation + amount end }
        tc.Cooldown = { startCooldown = function() end }
        tc.Logbook = { recordJobMissed = function() end }
        tc.Dispatch = { stopJob = function() end, isJobActive = function() return false end,
            takeRanOutOfFill = function() end }
        tc.Parking = { returnVehicles = function() end, returnHiddenVehicles = function() end }
        tc.Staff = { setWorkerStatus = function() end }
        TheContractorRepairContracts.isFavourJob = function() return false end
        TCJobProgress = { clearJob = function() end }
        TCHaulage = { stopDelivery = function() end, emptyHarvestersAfterJob = function() end }
        TCFieldPreparation = { clearUpAfterJob = function() end, finishField = function() end }
        TCJobMissedEvent = { new = function() return {} end, showNotification = function() end }
        TCJobStateChangedEvent = { new = function() return {} end }
        AIMessageSuccessStoppedByUser = { new = function() end }
        if wasOut then
            world:takeOn(job)
        else
            world.shopFull = true
            job.state = TheContractorJob.STATE.ALLOCATED
            tc.Transport:onJobAccepted(job)
        end
        tc.Jobs:missJob(job)
        assertEquals(job.state, TheContractorJob.STATE.MISSED)
        assertEquals(world.reputation < 0, wasOut)
    end
end)

test("a reset, and a retirement", function()
    local world, tc, tractor = setup()
    local job = world:makeOffer()
    local vehicle = world:takeOn(job)
    local copy = world:addMachine()
    tc.Transport:remapVehicle(vehicle.id, copy.id)
    assertEquals(job.transport.vehicleId, copy.id)
    assertEquals(job.transport.uniqueId, copy:getUniqueId())
    assertEquals(copy.tcFleetMachine.machineId, 7)
    assertNear(copy.tcFleetMachine.startMs, 5 * 3600000, 1)
    world:replace(1, tractor)
    tc.Transport:replacePerson(1, 5)
    assertEquals(tc.Transport.replaced[1].farmerId, 5)
end)

test("the save and the stream; a machine that isn't in the save is sent for again", function()
    local world, tc = setup()
    local job = world:makeOffer()
    local vehicle = world:takeOn(job)
    local xmlFile = {}
    TheContractorTransport.saveToXML(xmlFile, "job", job.transport)
    local loaded = TheContractorTransport.loadFromXML(xmlFile, "job")
    for _, name in ipairs({ "kind", "farmerId", "yardFarmlandId", "machineId", "xmlFilename", "x", "z", "rotY",
        "shopX", "shopZ", "wasOut", "uniqueId" }) do
        assertEquals(loaded[name], job.transport[name], name)
    end
    assertTrue(not loaded.collected)
    assertEquals(TheContractorTransport.loadFromXML({}, "job"), nil)

    local stream = world:newStream()
    TheContractorTransport.writeStream(stream, job.transport)
    TheContractorTransport.writeStream(stream, nil)
    local copy = TheContractorTransport.readStream(stream)
    assertEquals(copy.vehicleId, vehicle.id)
    assertEquals(copy.xmlFilename, "tractor.xml")
    assertEquals(copy.wasOut, nil, "the server's own")
    assertEquals(TheContractorTransport.readStream(stream), nil)

    world:replace(2, tc.Farmers.people[2].machines[1])
    xmlFile = {}
    tc.Transport:saveToXmlFile(xmlFile)
    tc.Transport = TheContractorTransport.new()
    tc.Transport:loadFromXMLFile(xmlFile)
    assertEquals(tc.Transport.replaced[1].machineId, 3)

    TCVehicleIds.getObjectId = function() return nil end
    tc.Transport:resolveSavedVehicles()
    assertTrue(TheContractorTransport.isWaiting(job))
    world:tick(TheContractorTransport.SHOP_RETRY_MS)
    assertEquals(#world.loads, 2)
end)

test("a client: the machine's out at the shop", function()
    local world, tc = setup()
    local job = world:makeOffer()
    job.state = TheContractorJob.STATE.ALLOCATED
    tc.Transport:applyState(1, job.id, { vehicleId = 77, shopX = 3, shopZ = 4 })
    assertEquals(job.transport.vehicleId, 77)
    assertEquals(job.transport.shopX, 3)
    tc.Transport:applyState(1, 999, { vehicleId = 77 })
end)

test("collecting the old one: as it was before it was replaced, from the yard to the shop's area", function()
    local world, tc = setup()
    local job = world:makeOffer("machineCollection")
    local transport = job.transport
    assertEquals(job.jobType, "machineCollection")
    assertEquals(transport.oldXmlFilename, "old.xml")
    assertEquals(transport.machineId, 0, "the new one's nothing to do with it")
    assertEquals(transport.xmlFilename, nil)
    assertEquals(world.messages[1].args[1], "$net/old.xml")
    assertEquals(job:getPrice(), TheContractorTransport.getBasePrice(math.sqrt((transport.dropX - transport.oldX) ^ 2 +
        (transport.dropZ - transport.oldZ) ^ 2), 1))
    job.state = TheContractorJob.STATE.ALLOCATED
    tc.Transport:onJobAccepted(job)
    assertEquals(#world.loads, 0, "nothing from the shop")
    assertEquals(world.queued[1].machineId, 0)
    assertEquals(world.queued[1].loanOwner, "Transport")
    assertTrue(TheContractorTransport.neverOut(job))
    local vehicle = world:arrive()
    assertTrue(not TheContractorTransport.neverOut(job))
    assertEquals(vehicle.operatingMs, 42 * 3600000)
    assertEquals(vehicle.age, 70)
    assertEquals(TheContractorTransport.getCompletion(job), 0)
    local spots = TheContractorTransport.getSpots(job)
    assertTrue(spots.newMachine == nil and spots.yard == nil)
    vehicle.rootNode.x, vehicle.rootNode.z = spots.shop.x, spots.shop.z
    assertEquals(TheContractorTransport.getCompletion(job), 1)
    world:tick()
    assertEquals(world.collected[1].vehicleId, vehicle.id)
    assertTrue(world.collected[1].whenUnseen)
end)

test("the shop's area: beside the spawn places, clear, level and off fields; else on them, and taken at once", function()
    local world, tc = setup()
    local T = TheContractorTransport
    local x, z = T.pickShopArea()
    assertTrue(not T.isOnSpawnPlace(x, z))
    assertEquals(x, 985 - T.AREA_SIZE * 0.5 - T.SHOP_AREA_GAPS[1])
    world.isBlocked = function(bx) return bx < 985 end
    x = T.pickShopArea()
    assertTrue(x > 1015, "the other end")
    world.isField = function(fx) return fx > 1015 end
    x, z = T.pickShopArea()
    assertTrue(z > 10, "in front")
    world.floorY = function(_, fz) return fz > 10 and fz or 0 end
    x, z = T.pickShopArea()
    assertTrue(z < -10, "too steep in front")
    world.isBlocked = function() return true end
    x, z = T.pickShopArea()
    assertTrue(T.isOnSpawnPlace(x, z))
    local job = world:makeOffer("machineCollection")
    job.state = TheContractorJob.STATE.ALLOCATED
    tc.Transport:onJobAccepted(job)
    local vehicle = world:arrive()
    vehicle.rootNode.x, vehicle.rootNode.z = x, z
    world:tick()
    assertEquals(world.collected[1].whenUnseen, false)
    g_currentMission.storeSpawnPlaces = {}
    assertEquals(T.pickShopArea(), nil)
end)

test("which kind: the console's own; without room for both, one of them; an old save's replacement, a delivery", function()
    local world, tc, tractor = setup()
    world:replace(1, tractor, { xmlFilename = "old.xml", hours = 42, ageMonths = 70 })
    world.oneSpot = true
    tc.Transport.getKindsToTry = function() return { "machineExchange", "machineDelivery", "machineCollection" } end
    assertEquals(tc.Transport:pickRequest(1).kind, "machineDelivery")
    world.shopFull = true
    assertEquals(tc.Transport:pickRequest(1).kind, "machineCollection", "the old one needs no spawn place")
    tc.Transport.getKindsToTry = nil
    world.shopFull, world.oneSpot = false, false
    local seen = {}
    for i = 0, 2 do seen[tc.Transport:getKindsToTry(function() return i / 3 end)[1]] = true end
    assertTrue(seen.machineDelivery and seen.machineCollection and seen.machineExchange)
    -- 282: only what the company takes.
    tc.Company.refusedJobTypes = { [1] = { machineDelivery = true, machineExchange = true } }
    for i = 0, 2 do
        local kinds = tc.Transport:getKindsToTry(function() return i / 3 end, 1)
        assertEquals(#kinds, 1)
        assertEquals(kinds[1], "machineCollection")
    end
    tc.Company.refusedJobTypes = nil
    assertEquals(tc.Transport:prepareTrigger({ "both", "mediumTractor" }), nil)
    local data = tc.Transport:pickRequest(1)
    assertEquals(data.kind, "machineExchange")
    assertEquals(data.oldXmlFilename, "tractor.xml", "a worn one of the same")
    assertEquals(data.oldHours, 40)
    tc.Transport:clearForced()
    tc.Transport.replaced = { { farmerId = 1, machineId = 7 } }
    for _ = 1, 10 do assertEquals(tc.Transport:pickRequest(1).kind, "machineDelivery") end
end)

test("a round trip, either way round: each machine's done for good, and the job's done with both", function()
    for _, isNewFirst in ipairs({ true, false }) do
        local world, tc = setup()
        local T = TheContractorTransport
        local job = world:makeOffer("machineExchange")
        local transport = job.transport
        assertEquals(#world.kept, 1, "the new one's place is kept clear of the old one")
        assertTrue(transport.oldX ~= transport.x)
        assertEquals(job:getPrice(), T.getBasePrice(T.getDistance(transport), 1), "one load fee")
        assertTrue(T.getDistance(transport) > 1500)
        local new = world:takeOn(job)
        local old = world:arrive()
        local first = isNewFirst and new or old
        local second = isNewFirst and old or new
        new.goalX, new.goalZ = transport.x, transport.z
        old.goalX, old.goalZ = transport.dropX, transport.dropZ
        first.rootNode.x, first.rootNode.z = first.goalX, first.goalZ
        world:tick()
        assertEquals(#world.collected, 1)
        assertEquals(world.collected[1].vehicleId, first.id)
        assertTrue(T.isHalfDone(job))
        assertEquals(transport.newDone == true, isNewFirst)
        assertNear(T.getCompletion(job), 0.5, 1e-9)
        first.rootNode.x = 5000
        assertNear(T.getCompletion(job), 0.5, 1e-9, "it stays delivered")
        local spots = T.getSpots(job)
        assertEquals(spots.newMachine == nil, isNewFirst)
        assertEquals(spots.oldMachine == nil, not isNewFirst)

        -- A save between the two, the first machine long gone.
        local xmlFile = {}
        T.saveToXML(xmlFile, "job", transport)
        job.transport = T.loadFromXML(xmlFile, "job")
        local loads, queued = #world.loads, #world.queued
        TCVehicleIds.getObjectId = function(uniqueId)
            return uniqueId == second:getUniqueId() and second.id or nil
        end
        tc.Transport:resolveSavedVehicles()
        world:tick(T.SHOP_RETRY_MS)
        assertEquals(#world.loads, loads, "not sent for again")
        assertEquals(#world.queued, queued)

        second.rootNode.x, second.rootNode.z = second.goalX, second.goalZ
        assertEquals(T.getCompletion(job), 1)
        world:tick()
        assertEquals(world.collected[2].vehicleId, second.id)
        job.state = TheContractorJob.STATE.COMPLETED
        world:tick()
        assertTrue(job.transport.collected)
    end
end)

test("the old one after a load without it is sent for again, and it finds another spot if its own's taken", function()
    local world, tc = setup()
    local job = world:makeOffer("machineExchange")
    world:takeOn(job)
    assertEquals(#world.queued, 1)
    TCVehicleIds.getObjectId = function() return nil end
    tc.Transport:resolveSavedVehicles()
    assertEquals(#world.queued, 2)
    local entry = world.queued[2]
    job.transport.oldX = 1
    assertTrue(tc.Transport:retryLoanSpot(entry, { width = 2, length = 4 }))
    assertEquals(job.transport.oldX, 150)
    assertTrue(not tc.Transport:retryLoanSpot(entry, { width = 2, length = 4 }), "not straight away again")
    job.state = TheContractorJob.STATE.MISSED
    assertTrue(not tc.Transport:isLoanWanted(entry))
end)

test("the stream: both machines and what's done, and the event's changes on a client", function()
    local world, tc = setup()
    local job = world:makeOffer("machineExchange")
    world:takeOn(job)
    local old = world:arrive()
    job.transport.newDone = true
    local stream = world:newStream()
    TheContractorTransport.writeStream(stream, job.transport)
    local copy = TheContractorTransport.readStream(stream)
    assertEquals(copy.oldVehicleId, old.id)
    assertEquals(copy.oldXmlFilename, "old.xml")
    assertEquals(copy.kind, "machineExchange")
    assertTrue(copy.newDone and not copy.oldDone)

    job.transport.newDone, job.transport.oldVehicleId = false, nil
    tc.Transport:applyState(1, job.id, { vehicleId = 5, oldVehicleId = 6, newDone = true, oldDone = false, oldX = 9 })
    assertEquals(job.transport.oldVehicleId, 6)
    assertEquals(job.transport.oldX, 9)
    assertTrue(TheContractorTransport.isHalfDone(job))
end)

test("the details: a swap names both machines, new then old, each with how it's got on; its title names neither", function()
    local world, tc = setup()
    local T = TheContractorTransport
    local job = world:makeOffer("machineExchange")
    assertEquals(T.getTitle(job.transport), nil)
    local rows = T.getRows(job)
    assertEquals(#rows, 2)
    assertEquals(rows[1].labelKey, "tc_machineDelivery_newLabel")
    assertEquals(rows[1].value, "tractor.xml")
    assertEquals(rows[2].labelKey, "tc_machineDelivery_oldLabel")
    assertEquals(rows[2].value, "old.xml")
    world.shopFull = true
    job.state = TheContractorJob.STATE.ALLOCATED
    tc.Transport:onJobAccepted(job)
    assertEquals(T.getStatusKey(job, T.HALF.NEW), "tc_machineDelivery_waitingValue")
    assertEquals(T.getStatusKey(job, T.HALF.OLD), "tc_machineDelivery_oldWaitingValue")
    world:arrive()
    assertEquals(T.getStatusKey(job, T.HALF.OLD), nil)
    job.transport.oldDone = true
    assertEquals(T.getStatusKey(job, T.HALF.OLD), "tc_machineDelivery_doneValue")

    world = setup()
    job = world:makeOffer("machineCollection")
    assertEquals(T.getTitle(job.transport), "old.xml")
    assertEquals(#T.getRows(job), 1)
end)
