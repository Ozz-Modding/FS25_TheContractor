-- 124: bales to a farmer's yard, end to end. The offer (the farmer's the
-- customer, the area and the order on the job), accepting it (allocated to
-- the farm's players, the telehandler and its fork out through 100's queue
-- with no ADS), the bales delivered (taken, the excess invoiced, the job
-- done), the kit collected, a miss, and a load (the kit's loan isn't saved:
-- the job sends for it again). The real Jobs, Job, JobGeneration,
-- Allocation, RepairContracts, Farmers, FarmerFleet, FieldBreakdowns,
-- Relationships and YardBales, with vehicle loading, the yard's ground and
-- the rest of the mod faked.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    world.texts.ui_on = "On"
    world.texts.ui_off = "Off"
    -- Vanilla's month names (236's reminder dates its delivery).
    for month = 1, 12 do
        world.texts["ui_month" .. month] = "Month " .. month
    end
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    FarmManager.SPECTATOR_FARM_ID = 0
    Environment = { PERIODS_IN_YEAR = 12 }
    VehiclePropertyState = { OWNED = 1, MISSION = 4 }
    VehicleLoadingState = { OK = 1 }
    MathUtil = { getYRotationFromDirection = function(x, z) return math.atan2(x, z) end }
    g_terrainNode = 1
    getTerrainHeightAtWorldPos = function() return 0 end
    getWorldTranslation = function(node)
        return node.x or 0, 0, node.z or 0
    end
    getLinearVelocity = function() return 0, 0, 0 end
    localDirectionToWorld = function() return 0, 0, 1 end
    g_currentMission.environment = {
        currentYear = 1, currentPeriod = 3, currentDayInPeriod = 4, daysPerPeriod = 10, plannedDaysPerPeriod = 10,
        currentMonotonicDay = 24, dayTime = 36000000,
        getPeriodFromDay = function() return 3 end,
        getDayInPeriodFromDay = function(_, day) return day - 20 end,
    }
    g_farmManager.getFarmById = function(_, farmId) return { farmId = farmId } end
    TCJobConsequences = {
        saveToXML = function() end,
        loadFromXML = function() end,
        writeReports = function() end,
        readReports = function() return {} end,
        applyOnCompletion = function() end,
    }
    math.clamp = math.clamp or function(value, low, high)
        return math.max(low, math.min(high, value))
    end
    table.hasElement = table.hasElement or function(list, value)
        for _, element in ipairs(list) do
            if element == value then
                return true
            end
        end
        return false
    end
    world.straw = world:addFillType("STRAW", "Straw")
    world:addFillType("DRYGRASS_WINDROW", "Hay")
    g_currentMission.economyManager.getPricePerLiter = function() return 0.25 end

    -- Bales.
    Bale = {}
    world.items = {}
    g_currentMission.itemSystem = {
        itemsToSave = world.items,
        getItemByUniqueId = function(_, uniqueId)
            local entry = world.items[uniqueId]
            return entry ~= nil and entry.item or nil
        end,
    }
    world.baleCount = 0
    function world:addBale(x, z)
        self.baleCount = self.baleCount + 1
        local bale = { fillType = world.straw, fillLevel = 4000, ownerFarmId = 1, nodeId = { x = x, z = z },
            uniqueId = "bale" .. self.baleCount }
        function bale:isa(class) return class == Bale end
        function bale:getOwnerFarmId() return self.ownerFarmId end
        function bale:setOwnerFarmId(farmId) self.ownerFarmId = farmId end
        function bale:setCanBeSold() end
        function bale:getUniqueId() return self.uniqueId end
        function bale:getIsMounted() return false end
        function bale:delete()
            self.isDeleted = true
            world.items[self.uniqueId] = nil
        end
        self.items[bale.uniqueId] = { item = bale }
        return bale
    end

    -- The store: a telehandler and a bale fork, neither of them ADS's.
    world.models = {
        { xml = "teli.xml", category = "TELELOADERVEHICLES", width = 2.5, length = 5 },
        { xml = "baleFork.xml", category = "TELELOADERTOOLS", width = 2, length = 1.5 },
    }
    g_storeManager = {
        getItems = function() return {} end,
        getItemByXMLFilename = function(_, xml)
            for _, model in ipairs(world.models) do
                if model.xml == xml then
                    return { xmlFilename = model.xml, categoryName = model.category, name = model.xml }
                end
            end
            return nil
        end,
    }
    g_vehicleTypeManager = { getObjectTypeFromXML = function() return { specializationsByName = {} } end }
    StoreItemUtil = {
        getSizeValues = function(xml)
            for _, model in ipairs(world.models) do
                if model.xml == xml then
                    return { width = model.width, length = model.length, height = 3, widthOffset = 0, lengthOffset = 0 }
                end
            end
            return {}
        end,
    }
    world.spawned, world.deleted, world.hitched = {}, {}, {}
    VehicleLoadingData = {
        new = function()
            local data = {}
            function data:setStoreItem(storeItem) self.storeItem = storeItem end
            function data:setIgnoreShopOffset() end
            function data:setPosition(x, y, z) self.x, self.z = x, z end
            function data:setRotation(_, ry) self.rotY = ry end
            function data:setPropertyState(state) self.propertyState = state end
            function data:setOwnerFarmId(farmId) self.farmId = farmId end
            function data:load(callback, target, args)
                self.callback, self.target, self.args = callback, target, args
                table.insert(world.spawned, self)
            end
            return data
        end,
    }
    function world:finishLoad()
        local data = self.spawned[#self.spawned]
        local vehicle = { name = data.storeItem.xmlFilename, propertyState = data.propertyState,
            farmId = data.farmId, rootNode = { x = data.x, z = data.z } }
        function vehicle:getFullName() return self.name end
        function vehicle:getUniqueId() return "vehicle" .. self.id end
        function vehicle:getOwnerFarmId() return self.farmId end
        function vehicle:delete()
            self.isDeleted = true
            table.insert(world.deleted, self.id)
        end
        self:register(vehicle)
        table.insert(g_currentMission.vehicleSystem.vehicles, vehicle)
        data.callback(data.target, { vehicle }, VehicleLoadingState.OK, data.args)
        return vehicle
    end
    TCJobSiteSetup = { hitchImplement = function(attacher, implement)
        table.insert(world.hitched, { attacher.id, implement.id })
        return true
    end }
    TCParking = { PLACE_HEIGHT_OFFSET = 0.3, DEFAULT_HEIGHT = 4, isAreaClear = function() return true end }
    TCParkingSlotFilter = { getCategoryTitle = function(name) return name end }

    -- Tom's yard on farmland 50: its middle at (0, 0), one spot 30 m north;
    -- the ground's all open. His field is farmland 4.
    TheContractorYards = { isOpenGround = function() return true end,
        -- 183: no machine bays.
        findBays = function() return {} end }
    g_farmlandManager = { getFarmlandOwner = function() return 0 end }
    local farmland = { getId = function() return 4 end }
    world.field = { id = 4 }
    function world.field:getId() return 4 end
    function world.field:getName() return "4" end
    function world.field:getFarmland() return farmland end
    function world.field:getCenterOfFieldWorldPosition() return 200, 0 end
    function world.field:getAreaHa() return 2 end
    function world.field:getOwner() return 0 end
    function world.field:getFieldState() return { fruitTypeIndex = 0 } end
    g_fieldManager = {
        getFields = function() return { world.field } end,
        getFieldById = function(_, fieldId) return fieldId == 4 and world.field or nil end,
    }

    world:load("src/util/TCVehicleIds.lua")
    world:load("src/util/TCJoyriderRuts.lua")
    world:load("src/util/TCSiteClearance.lua")
    world:load("src/placeables/PlaceableTCParkingSlot.lua")
    world:load("src/placeables/PlaceableTCRepairZone.lua")
    world:load("src/util/TCADSRepairContracts.lua")
    world:load("src/business/Job.lua")
    world:load("src/business/Jobs.lua")
    world:load("src/business/YardBales.lua")
    world:load("src/business/BaleSupply.lua")
    Event = Event or { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = InitEventClass or function() end
    world:load("src/events/TCBaleSupplyStateEvent.lua")
    world:load("src/business/YardHaul.lua")
    world:load("src/business/YardPallets.lua")
    world:load("src/business/YardAnimals.lua")
    world:load("src/business/Transport.lua")
    world:load("src/business/EmergencyRefuel.lua")
    world:load("src/util/TCLotInspections.lua")
    world:load("src/util/TCOwnJobPosting.lua")
    world:load("src/util/TCCropSilo.lua")
    world:load("src/util/TCVergeScan.lua")
    world:load("src/business/RoadsideVerges.lua")
    world:load("src/business/CropSpill.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/util/TCEquipmentClass.lua")
    world:load("src/business/Allocation.lua")
    world:load("src/business/Settings.lua")
    world:load("src/business/RandomEvents.lua")
    TCJobProgress = { POLL_INTERVAL_MS = 3000, clearJob = function() end }
    world:load("src/util/TCHaulage.lua")
    world:load("src/business/RepairContracts.lua")
    world:load("src/business/FieldBreakdowns.lua")
    world:load("src/util/TCYardBays.lua")
    world:load("src/business/Farmers.lua")
    world:load("src/business/FarmerFleet.lua")
    TCHaulage.emptyHarvestersAfterJob = function() end
    TCFieldPreparation = { recordSubsoiling = function() end, prepareFieldForJob = function() end, clearUpAfterJob = function() end, finishField = function() end }
    TCFieldAccess = { refresh = function() end }
    TCJobSupplies = { topUp = function() end }
    TCJobAllocatedEvent = { new = function(job) return { job = job } end }
    TCJobMissedEvent = { showNotification = function() end }
    TCJobCompletedEvent = { showNotification = function() end }
    AIMessageSuccessFinishedJob = { new = function() return {} end }
    AIMessageSuccessStoppedByUser = { new = function() return {} end }
    TheContractorFallenTree = { getPlayerPositions = function() return {} end }
    -- No ADS at all.
    TCADSRepairContracts.getEnv = function() return nil end
    TCADSRepairContracts.detect()

    local tc = g_currentMission.TheContractor
    tc.Settings = TheContractorSettings.new()
    tc.Jobs = TheContractorJobs.new()
    tc.Allocation = TheContractorAllocation.new()
    tc.RandomEvents = TheContractorRandomEvents.new()
    tc.RepairContracts = TheContractorRepairContracts.new()
    tc.Yards = { getSpots = function(_, farmlandId)
        return farmlandId == 50 and { x = 0, z = 0, spots = { { x = 0, z = 30 } } } or nil
    end }
    tc.Staff = { getWorker = function() return nil end, applyGrowthFromJob = function() end }
    tc.Dispatch = {
        isJobActive = function() return false end,
        stopJob = function() end,
        takeRanOutOfFill = function() end,
    }
    tc.Cooldown = { startCooldown = function() end }
    tc.Parking = { returnVehicles = function() end, returnHiddenVehicles = function() end,
        isPending = function() return false end, sendToShop = function() return {} end }
    world:addRelationships()
    -- 129: a miss can leave the customer poor, so they complain.
    TCCalendar.getPeriodIndex = function() return 1 end
    world.reputation = {}
    tc.Reputation = {
        addReputation = function(_, farmId, delta) table.insert(world.reputation, delta) end,
        getStanding = function() return 0.5 end,
    }
    world.invoiced = {}
    tc.Finances = { invoiceJob = function(_, job) table.insert(world.invoiced, job.paymentAmount) end }
    tc.Association = { getReputationBonus = function() return 0 end }
    tc.Claims = { rollForJob = function() end }
    tc.Logbook = { recordJobCompleted = function() end, recordJobMissed = function() end,
        onCrewChanged = function() end }
    world.messages = {}
    world.messageKinds = {}
    tc.Inbox = {
        registerMessageKind = function(_, kind, definition)
            world.messageKinds[kind] = definition
            if kind == TheContractorYardBales.MESSAGE_KIND then
                world.messageKind = definition
            end
        end,
        postMessage = function(_, farmId, kind, titleKey, bodyKey, args, actions, payload, expiresInDays)
            table.insert(world.messages, { farmId = farmId, kind = kind, titleKey = titleKey, bodyKey = bodyKey,
                args = args, actions = actions, payload = payload or {}, expiresInDays = expiresInDays })
        end,
        getMessages = function(_, farmId)
            local result = {}
            for _, message in ipairs(world.messages) do
                if message.farmId == farmId then
                    table.insert(result, message)
                end
            end
            return result
        end,
        removeMessagesForJob = function() end,
    }
    -- 225: what a kept supply delivery earns (the job's own goodwill aside).
    world.earned = {}
    tc.Goodwill = {
        onJobCompleted = function() end,
        getLoanForMachine = function() return nil end,
        earn = function(_, farmId, farmer, amount, reason)
            table.insert(world.earned, { farmId = farmId, farmerId = farmer.id, amount = amount, reason = reason })
        end,
    }

    TheContractorFarmerSplit = {
        getFieldFarmlands = function() return { { id = 4, x = 200, z = 0, acres = 30 } } end,
        getFreeYards = function() return {} end,
    }
    tc.Farmers = TheContractorFarmers.new()
    tc.Farmers.people[4] = { id = 4, name = "Tom Hargreaves", isOfficial = false, farmlandIds = { 4 },
        yardFarmlandId = 50, machines = {
            { id = 1, role = "telehandler", xmlFilename = "teli.xml", seed = 7, fitted = {} },
            { id = 2, role = "baleFork", attachedTo = 1, xmlFilename = "baleFork.xml", seed = 8, fitted = {} },
        } }

    tc.YardBales = TheContractorYardBales.new()
    local randomEvents = {}
    -- 124's own event (233 registers its advert replies beside it).
    function randomEvents:registerEventType(key, definition)
        if key == TheContractorYardBales.EVENT_TYPE then
            world.definition = definition
        elseif key == TheContractorYardBales.ADVERT_EVENT_TYPE then
            world.advertDefinition = definition
        end
    end
    tc.YardBales:register(randomEvents, tc.Inbox)
    -- 236: supply agreements, after a good delivery.
    tc.BaleSupply = TheContractorBaleSupply.new()
    tc.BaleSupply:register(tc.Inbox)
    -- What every machine's told (no g_server here).
    world.broadcasts = {}
    function tc.BaleSupply:broadcast(agreement)
        table.insert(world.broadcasts, { agreement = agreement })
    end
    function tc.BaleSupply:broadcastRemoved(agreement)
        table.insert(world.broadcasts, { agreement = agreement, removed = true })
    end

    -- Ten straw bales of the farm's, out of the way.
    world.bales = {}
    for i = 1, 10 do
        table.insert(world.bales, world:addBale(500 + i * 3, 500))
    end

    function world:offer()
        local data = self.definition.canTrigger(1)
        assertTrue(data ~= nil, "the farmer asks")
        self.definition.stages[1].run({ id = 1, farmId = 1, data = data })
        return tc.Jobs:getAllJobs(1)[1]
    end

    -- 234: Tom has no yard, the farm advertises its straw, and his field's
    -- drop area is planned 20 m in from its edge at (200, 20).
    function world:useFieldDrop()
        tc.Farmers.people[4].yardFarmlandId = nil
        -- Bare ground: nothing standing.
        FruitType = FruitType or { UNKNOWN = 0 }
        self.bought, self.painted = {}, {}
        local world = self
        tc.BaleAdverts = {
            getAdverts = function() return { { fillTypeName = "STRAW", baleCount = 30 } } end,
            isFarmerStocked = function() return false end,
            onReplyAccepted = function() end,
            onFarmerBought = function(_, farmerId) table.insert(world.bought, farmerId) end,
        }
        tc.Yards.getYardUses = function() return { takes = {}, makes = {}, husbandryCount = 0 } end
        TCJoyriderRuts.getFieldBoundary = function() return { {}, {}, {} } end
        TCJoyriderRuts.planDumpSite = function() return { x = 200, z = 20, heading = 0 } end
        TCSiteClearance.paintMachineSite = function(field, x, z, heading, width, length)
            table.insert(world.painted, { fieldId = field:getId(), x = x, z = z, width = width, length = length })
        end
    end

    function world:offerFieldDrop()
        local data = self.advertDefinition.canTrigger(1)
        assertTrue(data ~= nil and data.fieldDrop, "Tom answers, to his field")
        self.advertDefinition.stages[1].run({ id = 1, farmId = 1, data = data })
        return tc.Jobs:getAllJobs(1)[1]
    end

    -- Accepted, and the telehandler and its fork out.
    function world:acceptAndBringKit(job)
        tc.Jobs:transitionJobState(1, job.id, TheContractorJob.STATE.ACCEPTED)
        tc.RepairContracts:update(TheContractorRepairContracts.PLACE_CHECK_MS)
        local telehandler = self:finishLoad()
        local fork = self:finishLoad()
        return telehandler, fork
    end

    return world, tc
end

local function updateYardBales(tc)
    tc.YardBales:update(TheContractorYardBales.COUNT_INTERVAL_MS)
end

test("the offer: the farmer's the customer, and the order and drop area are on the job, the kit held", function()
    local world, tc = setup()
    local job = world:offer()
    assertEquals(job.jobType, TheContractorYardBales.JOB_TYPE)
    assertEquals(job.customerId, 4)
    assertEquals(job.fieldId, 4, "the farmer's field only says where it is")
    assertEquals(job.state, TheContractorJob.STATE.OFFERED)
    assertEquals(job.deadlineDay - g_currentMission.environment.currentMonotonicDay >= 2, true)
    local yard = job.yardDelivery
    assertEquals(yard.farmerId, 4)
    assertEquals(yard.yardFarmlandId, 50)
    assertEquals(yard.fillTypeName, "STRAW")
    assertEquals(yard.x, 0)
    assertEquals(yard.z, 30)
    assertEquals(job.requiredLiters, yard.baleCount * 4000)
    assertEquals(job.workTotal, yard.baleCount)
    assertTrue(yard.baleCount >= 6 and yard.baleCount <= 7)

    local message = world.messages[1]
    assertEquals(message.kind, TheContractorYardBales.MESSAGE_KIND)
    assertEquals(message.payload.jobId, job.id)
    assertTrue(world.messageKind.endsWithJob)

    -- Nothing's out yet, but the telehandler's spoken for.
    assertEquals(#world.spawned, 0)
    assertTrue(TheContractorFarmerFleet.isMachineOut(4, 1))
    assertEquals(world.definition.canTrigger(1), nil, "one order at a time")
end)

test("accepted: the player's at once, and the telehandler comes out by the area with its fork on, no ADS", function()
    local world, tc = setup()
    local job = world:offer()
    local telehandler, fork = world:acceptAndBringKit(job)
    assertEquals(job.state, TheContractorJob.STATE.ALLOCATED)
    assertEquals(world.spawned[1].storeItem.xmlFilename, "teli.xml")
    assertEquals(world.spawned[1].propertyState, VehiclePropertyState.MISSION)
    assertEquals(world.spawned[2].storeItem.xmlFilename, "baleFork.xml")
    assertEquals(world.hitched[1][1], telehandler.id)
    assertEquals(world.hitched[1][2], fork.id)
    assertTrue(not TheContractorYardBales.isInArea(job.yardDelivery, telehandler.rootNode.x, telehandler.rootNode.z),
        "beside the area, not in it")
    assertEquals(job.yardDelivery.kitVehicleId, telehandler.id)
    assertEquals(job.yardDelivery.kitAttachmentId, fork.id)
    assertEquals(#tc.RepairContracts.arrivals, 0)
    assertTrue(TheContractorRepairContracts.isContractVehicle(telehandler), "not the farm's to sell or list")
    assertTrue(TheContractorRepairContracts.isContractVehicle(fork))
    assertTrue(not TheContractorRepairContracts.isUndrivableVehicle(telehandler), "a worker may drive it")
    assertTrue(not TheContractorRepairContracts.isUndrivableVehicle(fork))
    assertTrue(not TheContractorRepairContracts.isWorkableVehicle(telehandler, 1), "nothing for a workshop")
end)

local function countDeleted(world, count)
    local deleted = 0
    for i = 1, count do
        if world.bales[i].isDeleted then
            deleted = deleted + 1
        end
    end
    return deleted
end

test("delivered: each bale goes as it's put down, the job's done at the order, and the kit goes home", function()
    local world, tc = setup()
    local job = world:offer()
    local telehandler, fork = world:acceptAndBringKit(job)
    local yard = job.yardDelivery

    -- All but one bale short of the order: delivered, gone, not done.
    for i = 1, yard.baleCount - 1 do
        world.bales[i].nodeId.x, world.bales[i].nodeId.z = yard.x + i - 3, yard.z
    end
    updateYardBales(tc)
    assertEquals(job.deliveredLiters, (yard.baleCount - 1) * 4000)
    assertEquals(countDeleted(world, yard.baleCount - 1), yard.baleCount - 1)
    assertEquals(job.state, TheContractorJob.STATE.ALLOCATED)

    -- One more, and a spare: just the order's taken, the spare stays.
    local last, spare = world.bales[yard.baleCount], world.bales[yard.baleCount + 1]
    last.nodeId.x, last.nodeId.z = yard.x, yard.z + 2
    spare.nodeId.x, spare.nodeId.z = yard.x, yard.z - 2
    updateYardBales(tc)
    assertEquals(job.state, TheContractorJob.STATE.COMPLETED)
    assertEquals(yard.takenBales, yard.baleCount)
    assertEquals(yard.excessLiters, 0)
    assertEquals(world.invoiced[1], job:getPrice())
    assertEquals(countDeleted(world, yard.baleCount + 1), yard.baleCount, "one bale over stays the farm's")

    -- The kit's collected on the next looks.
    updateYardBales(tc)
    assertEquals(#tc.RepairContracts.removals, 2)
    tc.RepairContracts:update(TheContractorRepairContracts.PLACE_CHECK_MS)
    assertTrue(telehandler.isDeleted and fork.isDeleted)
    assertTrue(not TheContractorFarmerFleet.isMachineOut(4, 1), "home again")
end)

test("going over by part of a bale takes the whole bale and pays the excess", function()
    local world, tc = setup()
    local job = world:offer()
    world:acceptAndBringKit(job)
    local yard = job.yardDelivery
    -- A smaller order than the bales come in: 1,000 l short of a whole bale.
    job.requiredLiters = yard.baleCount * 4000 - 1000
    for i = 1, yard.baleCount do
        world.bales[i].nodeId.x, world.bales[i].nodeId.z = yard.x + i - 3, yard.z
    end
    updateYardBales(tc)
    assertEquals(job.state, TheContractorJob.STATE.COMPLETED)
    assertEquals(yard.excessLiters, 1000)
    assertEquals(world.invoiced[1], job:getPrice() + TCEconomyScale.scale(1000 * yard.pricePerLiter))
end)

test("a part delivery survives a save: the order and what's in come back with the job", function()
    local world, tc = setup()
    local job = world:offer()
    world:acceptAndBringKit(job)
    local bale = world.bales[1]
    bale.nodeId.x, bale.nodeId.z = job.yardDelivery.x, job.yardDelivery.z
    updateYardBales(tc)
    local required = job.requiredLiters

    local xmlFile = {}
    tc.Jobs:saveToXmlFile(xmlFile)
    tc.Jobs = TheContractorJobs.new()
    tc.Jobs:loadFromXMLFile(xmlFile)
    local loaded = tc.Jobs:getJob(1, job.id)
    assertEquals(loaded.requiredLiters, required)
    assertEquals(loaded.deliveredLiters, 4000)
    assertEquals(loaded.yardDelivery.takenBales, 1)
end)

test("missed: what was delivered stays delivered, the kit goes home, and the farmer remembers", function()
    local world, tc = setup()
    local job = world:offer()
    local telehandler = world:acceptAndBringKit(job)
    local bale = world.bales[1]
    bale.nodeId.x, bale.nodeId.z = job.yardDelivery.x, job.yardDelivery.z
    updateYardBales(tc)
    assertTrue(bale.isDeleted)
    tc.Jobs:missJob(job)
    assertEquals(job.state, TheContractorJob.STATE.MISSED)
    assertTrue(tc.Relationships:getScore(1, 4) < 0)
    updateYardBales(tc)
    tc.RepairContracts:update(TheContractorRepairContracts.PLACE_CHECK_MS)
    assertTrue(telehandler.isDeleted)
end)

test("a load: the kit's loan isn't saved, and a job taken on without its kit sends for it again", function()
    local world, tc = setup()
    local job = world:offer()
    tc.Jobs:transitionJobState(1, job.id, TheContractorJob.STATE.ACCEPTED)
    assertEquals(#tc.RepairContracts.arrivals, 1)

    local xmlFile = {}
    tc.RepairContracts:saveToXmlFile(xmlFile)
    assertTrue(not hasXMLProperty(xmlFile, "TheContractor.repairContracts.arrival(0)"), "not saved")

    tc.RepairContracts.arrivals = {}
    tc.YardBales:resolveSavedVehicles()
    assertEquals(#tc.RepairContracts.arrivals, 1)
    assertEquals(tc.RepairContracts.arrivals[1].jobId, job.id)
    assertTrue(tc.RepairContracts.arrivals[1].loan)

    -- One that's out already keeps it, by uniqueId.
    tc.RepairContracts:update(TheContractorRepairContracts.PLACE_CHECK_MS)
    local telehandler = world:finishLoad()
    world:finishLoad()
    local saved = {}
    TheContractorYardBales.saveToXML(saved, "job", job.yardDelivery)
    job.yardDelivery = TheContractorYardBales.loadFromXML(saved, "job")
    tc.YardBales:resolveSavedVehicles()
    assertEquals(job.yardDelivery.kitVehicleId, telehandler.id)
    assertEquals(#tc.RepairContracts.arrivals, 0)
end)

test("a declined offer never brings the kit out, and frees it", function()
    local world, tc = setup()
    local job = world:offer()
    tc.Jobs:transitionJobState(1, job.id, TheContractorJob.STATE.DECLINED)
    updateYardBales(tc)
    assertEquals(#world.spawned, 0)
    assertEquals(#tc.RepairContracts.removals, 0)
    assertTrue(not TheContractorFarmerFleet.isMachineOut(4, 1))
end)

-- 234: a field drop -------------------------------------------------------------------------

test("a field drop: offered on the farmer's field with no kit, cleared as it's accepted, and done as the bales go down", function()
    local world, tc = setup()
    world:useFieldDrop()
    local job = world:offerFieldDrop()
    local yard = job.yardDelivery
    assertEquals(job.customerId, 4)
    assertEquals(job.fieldId, 4, "the drop's field is the job's")
    assertTrue(TheContractorYardBales.isFieldDrop(yard))
    assertEquals(yard.x, 200)
    assertEquals(yard.z, 20)
    assertEquals(yard.machineId, nil, "no telehandler held")
    assertTrue(not TheContractorFarmerFleet.isMachineOut(4, 1))
    assertEquals(job:getListFieldText(), "4")
    local message = world.messages[1]
    assertEquals(message.bodyKey, "tc_yardBales_fieldAdvertBody")
    assertEquals(message.args[4], "4", "the field")
    assertEquals(#world.painted, 0, "nothing cleared for an offer")

    tc.Jobs:transitionJobState(1, job.id, TheContractorJob.STATE.ACCEPTED)
    tc.RepairContracts:update(TheContractorRepairContracts.PLACE_CHECK_MS)
    assertEquals(job.state, TheContractorJob.STATE.ALLOCATED)
    assertEquals(#tc.RepairContracts.arrivals, 0, "no kit sent for")
    assertEquals(#world.spawned, 0)
    assertEquals(#world.painted, 1)
    assertEquals(world.painted[1].fieldId, 4)
    assertEquals(world.painted[1].x, 200)
    assertEquals(world.painted[1].width, TheContractorYardBales.DROP_WIDTH)

    for i = 1, yard.baleCount do
        world.bales[i].nodeId.x, world.bales[i].nodeId.z = yard.x + (i % 5) * 2 - 4, yard.z + (i % 2) * 2
    end
    updateYardBales(tc)
    assertEquals(job.state, TheContractorJob.STATE.COMPLETED)
    assertEquals(world.bought[1], 4, "Tom's stocked up")
    updateYardBales(tc)
    assertEquals(#tc.RepairContracts.removals, 0, "no kit to collect")
end)

test("a field drop through a save and the stream: still a field drop, and a load sends for no kit", function()
    local world, tc = setup()
    world:useFieldDrop()
    local job = world:offerFieldDrop()
    tc.Jobs:transitionJobState(1, job.id, TheContractorJob.STATE.ACCEPTED)

    local saved = {}
    TheContractorYardBales.saveToXML(saved, "job", job.yardDelivery)
    job.yardDelivery = TheContractorYardBales.loadFromXML(saved, "job")
    assertTrue(TheContractorYardBales.isFieldDrop(job.yardDelivery))
    tc.YardBales:resolveSavedVehicles()
    assertEquals(#tc.RepairContracts.arrivals, 0)

    local stream = world:newStream()
    TheContractorYardBales.writeStream(stream, job.yardDelivery)
    assertTrue(TheContractorYardBales.isFieldDrop(TheContractorYardBales.readStream(stream)))
    local plain = world:newStream()
    TheContractorYardBales.writeStream(plain, { fillTypeName = "STRAW" })
    assertTrue(not TheContractorYardBales.isFieldDrop(TheContractorYardBales.readStream(plain)))
end)

-- 236: supply agreements ---------------------------------------------------------------------

local function supplyMessages(world)
    local found = {}
    for _, message in ipairs(world.messages) do
        if message.kind == TheContractorBaleSupply.MESSAGE_KIND then
            table.insert(found, message)
        end
    end
    return found
end

-- Every bale of the order put down in the job's area, and counted.
local function deliverAll(world, tc, job)
    local yard = job.yardDelivery
    local placed = 0
    for _, bale in ipairs(world.bales) do
        if not bale.isDeleted and placed < yard.baleCount then
            bale.nodeId.x, bale.nodeId.z = yard.x + (placed % 6) * 2 - 5, yard.z + (math.floor(placed / 6) % 6) * 2 - 5
            placed = placed + 1
        end
    end
    updateYardBales(tc)
end

-- Tom on good terms, a delivery done, his offer agreed (forced past the
-- roll), and his kit home again. Returns the agreement.
local function agreeSupply(world, tc)
    tc.Relationships:applyScore(1, 4, 40)
    tc.BaleSupply.forceOffer = true
    local job = world:offer()
    world:acceptAndBringKit(job)
    deliverAll(world, tc, job)
    assertEquals(job.state, TheContractorJob.STATE.COMPLETED)
    local offer = supplyMessages(world)[1]
    assertTrue(offer ~= nil, "Tom asks for more")
    world.messageKinds[TheContractorBaleSupply.MESSAGE_KIND].onAction(1, offer, TheContractorBaleSupply.ACTION.AGREE)
    -- Answered, the inbox takes it down.
    for i, message in ipairs(world.messages) do
        if message == offer then
            table.remove(world.messages, i)
            break
        end
    end
    -- The kit goes home before the first window.
    updateYardBales(tc)
    tc.RepairContracts:update(TheContractorRepairContracts.PLACE_CHECK_MS)
    return tc.BaleSupply:getAgreements(1)[1]
end

-- Into an agreement's window: the calendar on its first month, and a day's tick.
local function openWindow(tc, agreement)
    local periodIndex = agreement.nextPeriodIndex
    TCCalendar.getPeriodIndex = function() return periodIndex end
    tc.BaleSupply:onDayChanged()
    return agreement.jobId ~= nil and tc.Jobs:getJob(1, agreement.jobId) or nil
end

test("a good delivery may bring a supply offer: from the farmer, on the order's bales, standing for a few days", function()
    local world, tc = setup()
    tc.Relationships:applyScore(1, 4, 40)
    tc.BaleSupply.forceOffer = true
    local job = world:offer()
    world:acceptAndBringKit(job)
    deliverAll(world, tc, job)
    local offers = supplyMessages(world)
    assertEquals(#offers, 1)
    local offer = offers[1]
    assertTrue(world.messageKinds[TheContractorBaleSupply.MESSAGE_KIND].fromFarmer)
    assertEquals(offer.payload.farmerId, 4)
    assertEquals(offer.payload.fillTypeName, "STRAW")
    assertEquals(offer.payload.baleSize, 4000)
    local schedule = TheContractorBaleSupply.SCHEDULES.STRAW
    assertTrue(offer.payload.baleCount >= schedule.baleCounts[1] and offer.payload.baleCount <= schedule.baleCounts[2])
    assertTrue(offer.payload.deliveries >= schedule.deliveries[1] and offer.payload.deliveries <= schedule.deliveries[2])
    assertNear(offer.payload.pricePerLiter, job.yardDelivery.pricePerLiter, 0.0001, "today's rate, fixed")
    assertEquals(offer.expiresInDays, TheContractorBaleSupply.OFFER_DAYS)
    assertEquals(offer.actions[1].key, TheContractorBaleSupply.ACTION.AGREE)
    assertEquals(offer.actions[2].key, TheContractorBaleSupply.ACTION.DECLINE)
end)

test("no supply offer from a farmer on poor terms, nor a second while one stands; neutral will do", function()
    local world, tc = setup()
    tc.BaleSupply.forceOffer = true
    -- Poor even after the delivery's own gain.
    tc.Relationships:applyScore(1, 4, -35)
    local job = world:offer()
    world:acceptAndBringKit(job)
    deliverAll(world, tc, job)
    assertEquals(#supplyMessages(world), 0, "poor")
    assertEquals(tc.BaleSupply.forceOffer, false, "the forced roll is used up")

    tc.Relationships:applyScore(1, 4, 0)
    local farmer = tc.Farmers:getPerson(4)
    assertEquals(tc.BaleSupply:getOfferProblem(1, farmer, "STRAW"), nil, "neutral")
    tc.BaleSupply:postOffer(1, farmer, TheContractorBaleSupply.pickTerms({ fillTypeName = "STRAW", baleSize = 4000 },
        function() return 0 end))
    assertTrue(tc.BaleSupply:getOfferProblem(1, farmer, "STRAW") ~= nil, "one offer at a time")
    assertTrue(tc.BaleSupply:getOfferProblem(1, farmer, "WHEAT") ~= nil, "no schedule")
end)

test("agreed: straw's first window is the next August, and a decline makes nothing", function()
    local world, tc = setup()
    local agreement = agreeSupply(world, tc)
    assertTrue(agreement ~= nil)
    assertEquals(agreement.farmerId, 4)
    assertEquals(agreement.fillTypeName, "STRAW")
    -- Agreed in month 1 (period 1): straw's window is periods 6-8.
    assertEquals(agreement.nextPeriodIndex, 6)
    assertEquals(agreement.windowPeriods, 3)
    assertEquals(agreement.cadencePeriods, 12)
    assertEquals(agreement.deliveriesLeft, agreement.deliveriesTotal)
    assertEquals(agreement.misses, 0)
    assertEquals(world.broadcasts[#world.broadcasts].agreement.id, agreement.id, "every machine told")

    local world2, tc2 = setup()
    tc2.Relationships:applyScore(1, 4, 40)
    local farmer = tc2.Farmers:getPerson(4)
    tc2.BaleSupply:postOffer(1, farmer, TheContractorBaleSupply.pickTerms({ fillTypeName = "STRAW", baleSize = 4000 },
        function() return 0 end))
    world2.messageKinds[TheContractorBaleSupply.MESSAGE_KIND].onAction(1, supplyMessages(world2)[1],
        TheContractorBaleSupply.ACTION.DECLINE)
    assertEquals(#tc2.BaleSupply:getAgreements(1), 0)
    assertEquals(tc2.Relationships:getScore(1, 4), 40, "declining costs nothing")
end)

test("a window opens a delivery already taken on, the kit out, due at the window's end, with a reminder", function()
    local world, tc = setup()
    local agreement = agreeSupply(world, tc)
    local spawnedBefore = #world.spawned
    local notesBefore = #world.notifications
    TCCalendar.getPeriodIndex = function() return 5 end
    tc.BaleSupply:onDayChanged()
    assertEquals(agreement.jobId, nil, "not yet")

    local job = openWindow(tc, agreement)
    assertTrue(job ~= nil)
    assertEquals(job.state, TheContractorJob.STATE.ALLOCATED, "taken on as it's made")
    assertEquals(job.yardDelivery.supplyId, agreement.id)
    assertEquals(job.yardDelivery.baleCount, agreement.baleCount)
    assertNear(job.yardDelivery.pricePerLiter, agreement.pricePerLiter, 0.0001, "the agreed rate")
    assertEquals(job.deadlineDay, TheContractorBaleSupply.getDeadlineDay(agreement))
    assertTrue(job.deadlineDay > g_currentMission.environment.currentMonotonicDay)
    assertEquals(#world.notifications, notesBefore + 1, "the farm's told it's due")
    assertEquals(world.notifications[#world.notifications].type, FSBaseMission.INGAME_NOTIFICATION_INFO)
    tc.RepairContracts:update(TheContractorRepairContracts.PLACE_CHECK_MS)
    assertEquals(#world.spawned, spawnedBefore + 1, "the telehandler comes out")
    assertTrue(TheContractorBaleSupply.isSupplyJob(job))
    assertTrue(tc.Jobs.getHeldJobIds()[job.id], "held in the save")
    -- Not 124's own call: the farm's next call can still come (from another farmer).
    local openFarms = TheContractorYardBales.getOpenJobs()
    assertTrue(not openFarms[1])
end)

test("kept: the delivery's paid as any, earns goodwill, and the agreement moves on a year", function()
    local world, tc = setup()
    local agreement = agreeSupply(world, tc)
    local total = agreement.deliveriesTotal
    for i = 1, 50 do
        table.insert(world.bales, world:addBale(600 + i * 3, 600))
    end
    local job = openWindow(tc, agreement)
    world:acceptAndBringKit(job)
    deliverAll(world, tc, job)
    assertEquals(job.state, TheContractorJob.STATE.COMPLETED)
    assertEquals(world.invoiced[#world.invoiced], job:getPrice())
    local earned = world.earned[#world.earned]
    assertEquals(earned.reason, "supplyKept")
    assertEquals(earned.amount, TheContractorBaleSupply.KEPT_GOODWILL)
    assertEquals(agreement.jobId, nil)
    assertEquals(agreement.deliveriesLeft, total - 1)
    assertEquals(agreement.nextPeriodIndex, 6 + 12)
    assertEquals(#supplyMessages(world), 0, "a delivery under it brings no new offer")
end)

test("two missed deliveries end it, with a message from the farmer", function()
    local world, tc = setup()
    local agreement = agreeSupply(world, tc)
    agreement.deliveriesLeft, agreement.deliveriesTotal = 3, 3

    local job = openWindow(tc, agreement)
    tc.Jobs:missJob(job)
    assertEquals(agreement.misses, 1)
    assertEquals(agreement.deliveriesLeft, 2)
    assertTrue(tc.BaleSupply:getAgreement(agreement.id) ~= nil, "one miss is forgiven")
    -- The kit goes home, then next year's window.
    updateYardBales(tc)
    tc.RepairContracts:update(TheContractorRepairContracts.PLACE_CHECK_MS)
    tc.Relationships:applyScore(1, 4, 40)
    job = openWindow(tc, agreement)
    assertTrue(job ~= nil)
    tc.Jobs:missJob(job)
    assertEquals(tc.BaleSupply:getAgreement(agreement.id), nil)
    local messages = supplyMessages(world)
    local last = messages[#messages]
    assertEquals(last.titleKey, "tc_baleSupply_endedTitle")
    assertEquals(last.payload.farmerId, 4)
    assertTrue(world.broadcasts[#world.broadcasts].removed, "every machine told it's gone")
end)

test("the last delivery kept finishes it, with the farmer's thanks when he doesn't renew", function()
    local world, tc = setup()
    local agreement = agreeSupply(world, tc)
    agreement.deliveriesLeft = 1
    tc.BaleSupply.forceRenewal = false
    for i = 1, 50 do
        table.insert(world.bales, world:addBale(600 + i * 3, 600))
    end
    local job = openWindow(tc, agreement)
    world:acceptAndBringKit(job)
    deliverAll(world, tc, job)
    assertEquals(tc.BaleSupply:getAgreement(agreement.id), nil)
    local messages = supplyMessages(world)
    assertEquals(messages[#messages].titleKey, "tc_baleSupply_finishedTitle")
end)

-- Tom's field takes a drop area at (200, 20); with nowhere, it takes none.
local function planFieldDrops(world, nowhere)
    FruitType = FruitType or { UNKNOWN = 0 }
    world.painted = {}
    TCJoyriderRuts.getFieldBoundary = function() return { {}, {}, {} } end
    TCJoyriderRuts.planDumpSite = function()
        return not nowhere and { x = 200, z = 20, heading = 0 } or nil
    end
    TCSiteClearance.paintMachineSite = function(field, x, z)
        table.insert(world.painted, { fieldId = field:getId(), x = x, z = z })
    end
end

test("his telehandler away (on a repair): the delivery's in his yard all the same, with no kit", function()
    local world, tc = setup()
    local agreement = agreeSupply(world, tc)
    -- 100's queue has it on its way to a workshop.
    table.insert(tc.RepairContracts.arrivals, { farmerId = 4, machineId = 1 })
    local spawnedBefore = #world.spawned
    local job = openWindow(tc, agreement)
    assertTrue(job ~= nil, "raised regardless")
    local yard = job.yardDelivery
    assertEquals(yard.yardFarmlandId, 50, "in his yard")
    assertTrue(not TheContractorYardBales.isFieldDrop(yard))
    assertTrue(not TheContractorYardBales.hasKit(yard))
    assertEquals(yard.machineId, nil, "nothing of his held")
    assertEquals(job.state, TheContractorJob.STATE.ALLOCATED)
    local function kitArrivals()
        local count = 0
        for _, entry in ipairs(tc.RepairContracts.arrivals) do
            if entry.jobId == job.id then
                count = count + 1
            end
        end
        return count
    end
    assertEquals(kitArrivals(), 0, "no kit sent for")
    tc.YardBales:resolveSavedVehicles()
    assertEquals(kitArrivals(), 0, "nor after a load")
    tc.RepairContracts.arrivals = {}
    tc.RepairContracts:update(TheContractorRepairContracts.PLACE_CHECK_MS)
    assertEquals(#world.spawned, spawnedBefore, "nothing comes out")

    local saved = {}
    TheContractorYardBales.saveToXML(saved, "job", yard)
    assertTrue(not TheContractorYardBales.hasKit(TheContractorYardBales.loadFromXML(saved, "job")))
    local stream = world:newStream()
    TheContractorYardBales.writeStream(stream, yard)
    assertTrue(not TheContractorYardBales.hasKit(TheContractorYardBales.readStream(stream)))
end)

test("with another of his jobs in his yard, the delivery goes to his field's edge", function()
    local world, tc = setup()
    local agreement = agreeSupply(world, tc)
    for i = 1, 10 do
        table.insert(world.bales, world:addBale(600 + i * 3, 600))
    end
    world:offer()
    local call = tc.Jobs:getJobsByState(1, TheContractorJob.STATE.OFFERED)[1]
    assertTrue(call ~= nil and call.yardDelivery.supplyId == nil, "Tom's call, in his yard")
    planFieldDrops(world)
    local job = openWindow(tc, agreement)
    assertTrue(job ~= nil, "raised regardless")
    assertTrue(TheContractorYardBales.isFieldDrop(job.yardDelivery))
    assertEquals(job.fieldId, 4)
    assertEquals(job.yardDelivery.x, 200)
    assertEquals(job.state, TheContractorJob.STATE.ALLOCATED)
    assertEquals(#world.painted, 1, "its ground cleared as it's taken on")
end)

test("with no yard he can use (land sold to a player), the delivery goes to his field's edge", function()
    local world, tc = setup()
    local agreement = agreeSupply(world, tc)
    g_farmlandManager.getFarmlandOwner = function(_, farmlandId) return farmlandId == 50 and 1 or 0 end
    planFieldDrops(world)
    local job = openWindow(tc, agreement)
    assertTrue(job ~= nil)
    assertTrue(TheContractorYardBales.isFieldDrop(job.yardDelivery))
end)

test("only with no yard and no field it can go on is it tried the next day; a window closing so just passes", function()
    local world, tc = setup()
    local agreement = agreeSupply(world, tc)
    g_farmlandManager.getFarmlandOwner = function(_, farmlandId) return farmlandId == 50 and 1 or 0 end
    planFieldDrops(world, true)
    local left = agreement.deliveriesLeft
    openWindow(tc, agreement)
    assertEquals(agreement.jobId, nil, "nowhere today")
    planFieldDrops(world)
    tc.BaleSupply:onDayChanged()
    assertTrue(agreement.jobId ~= nil, "the next day, once a field will take it")

    local world2, tc2 = setup()
    local other = agreeSupply(world2, tc2)
    local otherLeft = other.deliveriesLeft
    g_farmlandManager.getFarmlandOwner = function(_, farmlandId) return farmlandId == 50 and 1 or 0 end
    planFieldDrops(world2, true)
    TCCalendar.getPeriodIndex = function() return other.nextPeriodIndex + other.windowPeriods end
    tc2.BaleSupply:onDayChanged()
    assertEquals(other.misses, 0)
    assertEquals(other.deliveriesLeft, otherLeft - 1)
    assertEquals(other.nextPeriodIndex, 6 + 12)
    assertTrue(left > 0)
end)

test("cancelled: it ends at a knock to the relationship, and a delivery out stays the farm's", function()
    local world, tc = setup()
    local agreement = agreeSupply(world, tc)
    local job = openWindow(tc, agreement)
    local score = tc.Relationships:getScore(1, 4)
    assertTrue(not tc.BaleSupply:cancel(2, agreement.id), "not another farm's to cancel")
    assertTrue(tc.BaleSupply:cancel(1, agreement.id))
    assertEquals(tc.BaleSupply:getAgreement(agreement.id), nil)
    assertEquals(tc.Relationships:getScore(1, 4), score - TheContractorBaleSupply.CANCEL_LOSS)
    assertEquals(job.state, TheContractorJob.STATE.ALLOCATED, "the delivery's still on")
    tc.Jobs:missJob(job)
    assertEquals(#tc.BaleSupply:getAgreements(1), 0, "nothing more counted")
end)

test("a supply delivery keeps its agreement through a save and the stream", function()
    local world, tc = setup()
    local agreement = agreeSupply(world, tc)
    local job = openWindow(tc, agreement)
    local saved = {}
    TheContractorYardBales.saveToXML(saved, "job", job.yardDelivery)
    assertEquals(TheContractorYardBales.loadFromXML(saved, "job").supplyId, agreement.id)
    local stream = world:newStream()
    TheContractorYardBales.writeStream(stream, job.yardDelivery)
    assertEquals(TheContractorYardBales.readStream(stream).supplyId, agreement.id)
    local plain = world:newStream()
    TheContractorYardBales.writeStream(plain, { fillTypeName = "STRAW" })
    assertEquals(TheContractorYardBales.readStream(plain).supplyId, nil)
end)

test("the last delivery kept, he offers to carry on: the same bales, a new deal agreed as any", function()
    local world, tc = setup()
    local agreement = agreeSupply(world, tc)
    agreement.deliveriesLeft = 1
    tc.BaleSupply.forceRenewal = true
    for i = 1, 50 do
        table.insert(world.bales, world:addBale(600 + i * 3, 600))
    end
    local job = openWindow(tc, agreement)
    world:acceptAndBringKit(job)
    deliverAll(world, tc, job)
    assertEquals(tc.BaleSupply:getAgreement(agreement.id), nil, "the old one's done")
    local messages = supplyMessages(world)
    local renewal = messages[#messages]
    assertEquals(renewal.titleKey, "tc_baleSupply_renewTitle")
    assertTrue(renewal.payload.offer and renewal.payload.renewal)
    assertEquals(renewal.payload.baleCount, agreement.baleCount)
    for _, message in ipairs(messages) do
        assertTrue(message.titleKey ~= "tc_baleSupply_finishedTitle", "no thanks as well")
    end
    world.messageKinds[TheContractorBaleSupply.MESSAGE_KIND].onAction(1, renewal, TheContractorBaleSupply.ACTION.AGREE)
    local renewed = tc.BaleSupply:getAgreements(1)[1]
    assertTrue(renewed ~= nil and renewed.id ~= agreement.id, "a new agreement")
    assertEquals(renewed.misses, 0)
end)
