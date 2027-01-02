-- 237: selling a farmer's pallets, end to end. What the yard makes (its
-- herds', else its barns'), the offer (the farmer's the customer, a haulage
-- job to a station with a pallet trigger, the area in the yard held), the
-- pallets out as the farm's on accepting, sold through 035's tracker (only
-- the fee paid), a miss with pallets taken (a claim) and an ordinary one
-- (taken back once nobody's near), the stream, the save and a load. The real
-- Jobs, Job, JobGeneration, Allocation, RepairContracts, Farmers,
-- FarmerFleet, FieldBreakdowns, Relationships, TCHaulage, TCYardBays,
-- YardBales, YardHaul and YardPallets, with vehicle loading, the stations,
-- the yard's ground and herds and the rest of the mod faked.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    world.texts.ui_on = "On"
    world.texts.ui_off = "Off"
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
    world.barley = world:addFillType("BARLEY", "Barley")
    -- Wool, with its own pallet (palletFilename, as the game's fill types
    -- have), 1,000 l a pallet.
    world.wool = world:addFillType("WOOL", "Wool")
    g_fillTypeManager:getFillTypeByIndex(world.wool).palletFilename = "woolPallet.xml"
    world.eggs = world:addFillType("EGG", "Eggs")
    g_fillTypeManager:getFillTypeByIndex(world.eggs).palletFilename = "eggPallet.xml"
    world.palletCapacity = 1000

    -- Wheat on Tom's field.
    FruitType = { UNKNOWN = 0, WHEAT = 2 }
    g_fruitTypeManager = {
        getFruitTypeByIndex = function(_, index)
            return index == FruitType.WHEAT and { index = index, name = "WHEAT" } or nil
        end,
        getFillTypeIndexByFruitTypeIndex = function(_, index)
            return index == FruitType.WHEAT and FillType.WHEAT or nil
        end,
    }

    -- The Grain Mill buys wheat and barley. A load tipped there goes to the
    -- matching tracker with the highest completion above 0, as
    -- SellingStation:addFillLevelFromTool does, else it's sold (world.sold).
    world.station = { missions = {}, rootNode = { x = 2000, z = 0 }, getName = function() return "Grain Mill" end }
    function world.station:getEffectiveFillTypePrice(fillTypeIndex)
        return 0.5
    end
    world.station.owningPlaceable = { getUniqueId = function() return "mill" end }
    -- 237: the Spinnery takes wool pallets in a pallet trigger.
    PalletUnloadTrigger = {}
    world.palletTrigger = { triggerNode = { x = 1900, z = 0 } }
    function world.palletTrigger:isa(class) return class == PalletUnloadTrigger end
    function world.palletTrigger:getIsFillTypeSupported(fillTypeIndex) return fillTypeIndex == world.wool end
    world.spinnery = { missions = {}, rootNode = { x = 2000, z = 0 }, isSellingPoint = true, allowMissions = true,
        acceptedFillTypes = { [world.wool] = true }, unloadTriggers = { world.palletTrigger },
        getName = function() return "Spinnery" end }
    function world.spinnery:getEffectiveFillTypePrice() return 2 end
    world.spinnery.owningPlaceable = { getUniqueId = function() return "spinnery" end }
    g_currentMission.storageSystem.getUnloadingStations = function() return { world.spinnery } end
    g_currentMission.placeableSystem = {
        placeables = {},
        getPlaceableByUniqueId = function(_, uniqueId)
            if uniqueId == "spinnery" then
                return world.spinnery.owningPlaceable
            end
            return uniqueId == "mill" and world.station.owningPlaceable or nil
        end,
    }
    g_currentMission.storageSystem.getPlaceableUnloadingStation = function(_, placeable)
        return placeable == world.spinnery.owningPlaceable and world.spinnery or world.station
    end
    g_currentMission.storageSystem.getPlaceableUnloadingStationIndex = function() return 1 end
    HarvestMission = { getSellingStationWithHighestPrice = function() return world.station end }
    world.sold = {}
    function world:sell(fillTypeIndex, farmId, liters)
        local best, bestCompletion = nil, 0
        for _, mission in pairs(self.spinnery.missions) do
            if mission.fillTypeIndex == fillTypeIndex and mission.farmId == farmId and
                    mission:getCompletion() > bestCompletion then
                best, bestCompletion = mission, mission:getCompletion()
            end
        end
        if best ~= nil then
            best:fillSold(liters)
        else
            table.insert(self.sold, liters)
        end
    end

    -- The store: a trailer that carries wheat and barley, 20,000 l.
    world.models = {
        { xml = "trailer.xml", category = "TRAILERS", width = 2.5, length = 8 },
        { xml = "woolPallet.xml", category = "PALLETS", width = 1.2, length = 1.2 },
        { xml = "eggPallet.xml", category = "PALLETS", width = 1.2, length = 1.2 },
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
    world.spawned, world.deleted = {}, {}
    world.trailerCapacity = 20000
    VehicleLoadingData = {
        new = function()
            local data = {}
            function data:setStoreItem(storeItem) self.storeItem = storeItem end
            function data:setConfigurations(configurations) self.configurations = configurations end
            function data:setIgnoreShopOffset() end
            function data:setPosition(x, y, z) self.x, self.z = x, z end
            function data:setRotation(_, ry) self.rotY = ry end
            function data:setPropertyState(state) self.propertyState = state end
            function data:setOwnerFarmId(farmId) self.farmId = farmId end
            function data:setCustomParameter(name, value) self[name] = value end
            function data:load(callback, target, args)
                self.callback, self.target, self.args = callback, target, args
                table.insert(world.spawned, self)
            end
            return data
        end,
    }
    function world:finishLoad()
        local data = self.spawned[#self.spawned]
        local vehicle = self:addVehicle({ name = data.storeItem.xmlFilename, farmId = data.farmId,
            fillUnits = { { capacity = self.trailerCapacity, supported = { FillType.WHEAT, world.barley } } } })
        vehicle.propertyState = data.propertyState
        vehicle.rootNode = { x = data.x, z = data.z }
        function vehicle:getFullName() return self.name end
        function vehicle:getUniqueId() return "vehicle" .. self.id end
        function vehicle:getAttacherVehicle() return self.attacher end
        function vehicle:delete()
            self.isDeleted = true
            table.insert(world.deleted, self.id)
        end
        data.callback(data.target, { vehicle }, VehicleLoadingState.OK, data.args)
        return vehicle
    end
    -- Every pallet loading: a pallet each, as the game makes one.
    function world:finishPallets(capacity)
        local pallets = {}
        local pending = self.spawned
        self.spawned = {}
        for _, data in ipairs(pending) do
            local vehicle = self:addVehicle({ name = data.storeItem.xmlFilename, farmId = data.farmId, isPallet = true,
                fillUnits = { { capacity = capacity or self.palletCapacity, supported = { world.wool, world.eggs } } } })
            vehicle.propertyState = data.propertyState
            vehicle.spawnEmpty = data.spawnEmpty
            vehicle.rootNode = { x = data.x, z = data.z }
            function vehicle:getUniqueId() return "vehicle" .. self.id end
            function vehicle:delete()
                self.isDeleted = true
                table.insert(world.deleted, self.id)
            end
            data.callback(data.target, { vehicle }, VehicleLoadingState.OK, data.args)
            table.insert(pallets, vehicle)
        end
        return pallets
    end
    TCJobSiteSetup = { hitchImplement = function() return true end }
    TCParking = { PLACE_HEIGHT_OFFSET = 0.3, DEFAULT_HEIGHT = 4, isAreaClear = function() return true end }
    TCParkingSlotFilter = { getCategoryTitle = function(name) return name end }

    -- Tom's yard on farmland 50: its middle at (0, 0), one spot 30 m north;
    -- the ground's all open. His field (wheat) is farmland 4.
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
    function world.field:getFieldState() return { fruitTypeIndex = FruitType.WHEAT } end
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
    world.players = {}
    TheContractorFallenTree = { getPlayerPositions = function() return world.players end }
    TheContractorJobGeneration.isGrass = function() return false end
    TheContractorYardPallets.readPalletCapacity = function() return world.palletCapacity end
    TCStoreConfigurations = TCStoreConfigurations or {}
    TCStoreConfigurations.apply = function(data, storeItem) data.configured = storeItem end
    -- 239: Tom's yard's herd is sheep (wool).
    world.herdProducts = { [50] = { world.wool } }
    TheContractorYardHerds = { getProducts = function(farmlandId)
        local products = world.herdProducts[farmlandId]
        if products == nil then
            return nil, nil
        end
        return products, {}
    end }
    -- The trailer as the store describes it: a grain body that isn't its
    -- default.
    TheContractorYardHaul.getTrailerSpec = function(xml)
        return xml == "trailer.xml" and
            { capacity = 20000, fillTypes = { [FillType.WHEAT] = true, [world.barley] = true },
                configurations = { fillUnit = 2 } } or nil
    end
    -- No ADS at all.
    TCADSRepairContracts.getEnv = function() return nil end
    TCADSRepairContracts.detect()

    local tc = g_currentMission.TheContractor
    tc.Settings = TheContractorSettings.new()
    tc.Jobs = TheContractorJobs.new()
    tc.Allocation = TheContractorAllocation.new()
    tc.RandomEvents = TheContractorRandomEvents.new()
    tc.RepairContracts = TheContractorRepairContracts.new()
    world.barnPallets = {}
    tc.Yards = {
        getSpots = function(_, farmlandId)
            return farmlandId == 50 and { x = 0, z = 0, spots = { { x = 0, z = 30 } } } or nil
        end,
        getYardUses = function() return { takes = {}, makes = {}, pallets = world.barnPallets, husbandryCount = 1 } end,
    }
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
    world.claims, world.claimLogs = {}, {}
    tc.Claims = {
        rollForJob = function() end,
        chargeClaim = function(_, farmId, amount, insured)
            table.insert(world.claims, { farmId = farmId, amount = amount, insured = insured })
            return amount
        end,
        addToJobLog = function(_, farmId, jobId, claim)
            table.insert(world.claimLogs, { jobId = jobId, claim = claim })
        end,
    }
    tc.Logbook = { recordJobCompleted = function() end, recordJobMissed = function() end,
        onCrewChanged = function() end, onWorkStarted = function() end }
    world.messages, world.messageKinds = {}, {}
    tc.Inbox = {
        registerMessageKind = function(_, kind, definition) world.messageKinds[kind] = definition end,
        postMessage = function(_, farmId, kind, titleKey, bodyKey, args, actions, payload)
            table.insert(world.messages, { kind = kind, bodyKey = bodyKey, args = args, payload = payload })
        end,
        removeMessagesForJob = function() end,
    }

    TheContractorFarmerSplit = {
        getFieldFarmlands = function() return { { id = 4, x = 200, z = 0, acres = 30 } } end,
        getFreeYards = function() return {} end,
    }
    tc.Farmers = TheContractorFarmers.new()
    tc.Farmers.people[4] = { id = 4, name = "Tom Hargreaves", isOfficial = false, farmlandIds = { 4 },
        yardFarmlandId = 50, machines = {
            { id = 3, role = "trailer", xmlFilename = "trailer.xml", seed = 9, fitted = {} },
        } }

    tc.YardBales = TheContractorYardBales.new()
    tc.YardHaul = TheContractorYardHaul.new()
    tc.YardPallets = TheContractorYardPallets.new()
    world.definitions = {}
    local randomEvents = {}
    function randomEvents:registerEventType(key, definition) world.definitions[key] = definition end
    tc.YardBales:register(randomEvents, tc.Inbox)
    tc.YardHaul:register(randomEvents, tc.Inbox)
    tc.YardPallets:register(randomEvents, tc.Inbox)
    world.definition = world.definitions.yardPallets

    function world:offer()
        local data = self.definition.canTrigger(1)
        assertTrue(data ~= nil, "the farmer asks")
        self.definition.stages[1].run({ id = 1, farmId = 1, data = data })
        return tc.Jobs:getAllJobs(1)[1]
    end

    -- Accepted, and the pallets out.
    function world:acceptAndBringPallets(job, capacity)
        tc.Jobs:transitionJobState(1, job.id, TheContractorJob.STATE.ACCEPTED)
        return self:finishPallets(capacity)
    end

    function world:measure(job)
        job.completionPercentage = 100 * TheContractorYardPallets.getCompletion(job)
        tc.Jobs:checkForCompletions()
    end

    return world, tc
end


-- A pallet sold at the Spinnery: through the tracker (as a pallet trigger
-- sells it, as its owner's), and the pallet's gone.
local function sellPallet(world, pallet)
    local liters = pallet.fillUnits[1].level
    pallet.fillUnits[1].level = 0
    world:sell(pallet.fillUnits[1].fillType, pallet.farmId, liters)
    pallet:delete()
end

test("what the yard makes: its herds', else what its barns could make, and only what a pallet trigger takes", function()
    local world, tc = setup()
    local tom = tc.Farmers:getPerson(4)
    assertEquals(TheContractorYardPallets.getProductFillTypes(tom)[1], world.wool, "the sheep's wool")
    world.herdProducts[50] = nil
    world.barnPallets = { [world.eggs] = true }
    local products, source = TheContractorYardPallets.getProductFillTypes(tom)
    assertEquals(products[1], world.eggs)
    assertEquals(source, "barns", "no herd: the barns'")
    assertEquals(TheContractorYardPallets.pickProduct(products, nil, function() return 0 end, 1), nil,
        "nowhere takes egg pallets")
    local wool = TheContractorYardPallets.pickProduct({ world.eggs, world.wool }, nil, function() return 0 end, 1)
    assertEquals(wool.fillTypeIndex, world.wool)
    assertEquals(wool.station, world.spinnery)
    assertEquals(wool.spec.capacity, 1000)
end)

test("273: materials left over, where they can be sold: any farmer with a yard, or as likely as what their yard makes", function()
    local world, tc = setup()
    local Y = TheContractorYardPallets
    local planks = world:addFillType("PLANKS", "Planks")
    g_fillTypeManager:getFillTypeByIndex(planks).palletFilename = "planksPallet.xml"
    table.insert(world.models, { xml = "planksPallet.xml", category = "PALLETS", width = 2.6, length = 0.9 })
    assertEquals(#Y.getSurplusFillTypes(1), 0, "nowhere takes them")
    world.herdProducts[50] = {}
    assertEquals(world.definition.canTrigger(1), nil)

    world.spinnery.acceptedFillTypes[planks] = true
    function world.palletTrigger:getIsFillTypeSupported(index) return index == world.wool or index == planks end
    local data = world.definition.canTrigger(1)
    assertEquals(data.fillTypeName, "PLANKS")
    assertTrue(data.isSurplus)
    assertTrue(data.count <= Y.getLoadCount(Y.getPalletSpec(planks), 1), "a flatbed's load")

    local function pick(roll)
        local product, isSurplus = Y.pickFarmerProduct({ world.wool }, { planks }, nil, function() return roll end, 1)
        return product.fillTypeIndex, isSurplus
    end
    assertEquals(pick(0.1), world.wool)
    assertEquals(pick(0.9), planks)
    assertEquals(select(2, pick(0.1)), false)
    world.herdProducts[50] = { world.wool }
    world.definition.console.prepareTrigger(1, { "planks" })
    for _ = 1, 5 do assertEquals(world.definition.canTrigger(1).fillTypeName, "PLANKS") end

    local job = world:offer()
    assertEquals(job.yardPallets.fillTypeName, "PLANKS")
    local bodyKey = world.messages[1].bodyKey
    assertEquals(bodyKey, "tc_yardPallets_surplusBody_" .. job.yardPallets.reason)
    assertTrue(Y.NAMED_BODY_KEYS[bodyKey])
end)

test("the offer: the farmer's the customer, pallets to the Spinnery, the area held, one job in the yard", function()
    local world, tc = setup()
    local job = world:offer()
    assertEquals(job.jobType, TheContractorYardPallets.JOB_TYPE)
    assertEquals(job.customerId, 4)
    assertEquals(job.state, TheContractorJob.STATE.OFFERED)
    assertTrue(job.includesHaulage)
    assertEquals(job.deliveryStationUniqueId, "spinnery")
    assertTrue(job:isYardJob())
    local pallets = job.yardPallets
    assertEquals(pallets.fillTypeName, "WOOL")
    assertTrue(pallets.count >= TheContractorYardPallets.PALLET_COUNT[1] and
        pallets.count <= TheContractorYardPallets.PALLET_COUNT[2])
    assertEquals(pallets.liters, pallets.count * 1000)
    assertEquals(pallets.yardFarmlandId, 50)
    assertEquals(job:getPrice(), TheContractorYardPallets.getBasePrice(pallets.count,
        TheContractorYardHaul.getDistance(pallets.x, pallets.z, world.spinnery), tc.Settings:getJobPayMultiplier()))

    local message = world.messages[1]
    assertEquals(message.kind, TheContractorYardPallets.MESSAGE_KIND)
    assertEquals(message.bodyKey, "tc_yardPallets_offerBody_" .. pallets.reason)
    assertEquals(message.args[1], tostring(pallets.count))
    assertEquals(message.args[3], "Spinnery")
    assertTrue(world.messageKinds.yardPallets.endsWithJob)

    assertEquals(#world.spawned, 0, "nothing's out until it's accepted")
    assertEquals(#TCYardBays.getClaims(), 1, "its area's held")
    assertEquals(world.definition.canTrigger(1), nil, "one at a time")
    assertEquals(world.definitions.yardHaul.canTrigger(2), nil, "and one job in the farmer's yard")
end)

test("no offer: no product, nowhere takes it, or no room in the yard", function()
    local world, tc = setup()
    world.herdProducts[50] = {}
    assertEquals(world.definition.canTrigger(1), nil, "a herd that makes nothing as pallets")
    world.herdProducts[50] = { world.eggs }
    assertEquals(world.definition.canTrigger(1), nil, "nowhere takes eggs")
    world.herdProducts[50] = { world.wool }
    TheContractorYards.isOpenGround = function() return false end
    assertEquals(world.definition.canTrigger(1), nil, "no open ground")
end)

test("accepted: the pallets come out full, the farm's own, on the area, and the station's counting", function()
    local world, tc = setup()
    local job = world:offer()
    local pallets = world:acceptAndBringPallets(job)
    local state = job.yardPallets
    assertEquals(job.state, TheContractorJob.STATE.ALLOCATED)
    assertEquals(#pallets, state.count)
    assertTrue(state.spawned)
    for i, pallet in ipairs(pallets) do
        assertEquals(pallet.farmId, 1, "the player's farm, so the sale's routed to the job")
        assertEquals(pallet.propertyState, VehiclePropertyState.OWNED)
        assertTrue(pallet.spawnEmpty)
        assertEquals(pallet.fillUnits[1].level, 1000)
        assertEquals(pallet.fillUnits[1].fillType, world.wool)
        assertEquals(state.vehicleIds[i], pallet.id)
        assertTrue(TheContractorRepairContracts.isContractVehicle(pallet), "not the farm's to sell or list")
        local dx, dz = pallet.rootNode.x - state.x, pallet.rootNode.z - state.z
        assertTrue(math.sqrt(dx * dx + dz * dz) < math.max(state.width, state.length), "on its area")
    end
    assertEquals(job.requiredLiters, state.liters * TCHaulage.DELIVERY_SUCCESS_FACTOR)
    assertTrue(next(world.spinnery.missions) ~= nil, "the tracker's at the Spinnery")
    assertEquals(#TCYardBays.getClaims(), 0, "the area's free once they're out")
end)

test("smaller pallets than the XML says: the load is what they hold", function()
    local world, tc = setup()
    local job = world:offer()
    world:acceptAndBringPallets(job, 800)
    assertEquals(job.yardPallets.liters, job.yardPallets.count * 800)
    assertEquals(job.requiredLiters, job.yardPallets.liters * TCHaulage.DELIVERY_SUCCESS_FACTOR)
end)

test("every pallet sold at the Spinnery: done, and only the fee's paid", function()
    local world, tc = setup()
    local job = world:offer()
    local pallets = world:acceptAndBringPallets(job)
    for i = 1, #pallets - 1 do
        sellPallet(world, pallets[i])
    end
    world:measure(job)
    assertEquals(job.state, TheContractorJob.STATE.ALLOCATED, "one short isn't enough")
    sellPallet(world, pallets[#pallets])
    world:measure(job)
    assertEquals(job.state, TheContractorJob.STATE.COMPLETED)
    assertEquals(world.invoiced[1], job:getPrice(), "the haulage fee")
    assertEquals(#world.sold, 0)
    assertTrue(world.reputation[1] > 0)
end)

test("pallets sold elsewhere: a claim at the miss, uninsured, and far more lost than an ordinary miss", function()
    local world, tc = setup()
    local job = world:offer()
    local pallets = world:acceptAndBringPallets(job)
    sellPallet(world, pallets[1])
    -- The rest sold somewhere else for the farm.
    for i = 2, #pallets do
        pallets[i]:delete()
    end
    tc.Jobs:missJob(job)
    local state = job.yardPallets
    assertEquals(job.state, TheContractorJob.STATE.MISSED)
    assertEquals(state.missingLiters, (state.count - 1) * 1000)
    assertEquals(#world.claims, 1)
    assertEquals(world.claims[1].amount, state.missingLiters * 2, "at the Spinnery's price")
    assertEquals(world.claims[1].insured, false)
    assertEquals(world.claimLogs[1].claim.cause, "palletsTaken")
    local claimMessage = world.messages[#world.messages]
    assertEquals(claimMessage.kind, TheContractorYardPallets.CLAIM_KIND)
    assertEquals(claimMessage.payload.farmerId, 4)

    local other, otherTc = setup()
    local otherJob = other:offer()
    local otherPallets = other:acceptAndBringPallets(otherJob)
    sellPallet(other, otherPallets[1])
    otherTc.Jobs:missJob(otherJob)
    assertEquals(otherJob.yardPallets.missingLiters, 0)
    assertEquals(#other.claims, 0, "the rest still in the yard: an ordinary miss")
    assertEquals(world.reputation[1], other.reputation[1] - TheContractorYardPallets.THEFT_REPUTATION)
    assertEquals(tc.Relationships:getScore(1, 4),
        otherTc.Relationships:getScore(1, 4) - TheContractorYardPallets.THEFT_RELATIONSHIP)
end)

test("after a miss the pallets left go back to the farmer, once nobody's near", function()
    local world, tc = setup()
    local job = world:offer()
    local pallets = world:acceptAndBringPallets(job)
    tc.Jobs:missJob(job)
    world.players = { { x = pallets[1].rootNode.x, z = pallets[1].rootNode.z } }
    tc.YardPallets:update(TheContractorYardPallets.COLLECT_CHECK_MS)
    assertTrue(not pallets[1].isDeleted, "a player's there")
    assertTrue(not job.yardPallets.collected)
    world.players = {}
    tc.YardPallets:update(TheContractorYardPallets.COLLECT_CHECK_MS)
    for _, pallet in ipairs(pallets) do
        assertTrue(pallet.isDeleted)
    end
    assertTrue(job.yardPallets.collected)
end)

test("a declined offer never brings the pallets out", function()
    local world, tc = setup()
    local job = world:offer()
    tc.Jobs:transitionJobState(1, job.id, TheContractorJob.STATE.DECLINED)
    tc.YardPallets:update(TheContractorYardPallets.COLLECT_CHECK_MS)
    assertEquals(#world.spawned, 0)
end)

test("a client gets the job, its pallets and its load", function()
    local world, tc = setup()
    local job = world:offer()
    local pallets = world:acceptAndBringPallets(job)
    local stream = world:newStream()
    TheContractorJobs.writeJob(stream, job)
    local copy = TheContractorJobs.readJob(stream)
    assertEquals(copy.yardPallets.reason, job.yardPallets.reason)
    assertEquals(copy.yardPallets.count, job.yardPallets.count)
    assertEquals(copy.yardPallets.liters, job.yardPallets.liters)
    assertEquals(#copy.yardPallets.vehicleIds, #pallets)
    assertEquals(copy.yardPallets.vehicleIds[1], pallets[1].id)
    assertEquals(copy:getLocationText(), job:getLocationText())

    -- TCYardPalletsEvent's apply on a client.
    copy.yardPallets.vehicleIds = {}
    tc.YardPallets:applyPallets(1, job.id, { 7, 8 }, 1600, 2)
    assertEquals(job.yardPallets.vehicleIds[2], 8)
    assertEquals(job.yardPallets.count, 2)
end)

test("a load: the pallets are kept by uniqueId, and a job taken on before they came out sends for them again", function()
    local world, tc = setup()
    local job = world:offer()
    tc.Jobs:transitionJobState(1, job.id, TheContractorJob.STATE.ACCEPTED)
    local count = #world.spawned
    assertEquals(count, job.yardPallets.count)
    -- Saved before any loaded.
    local saved = {}
    tc.Jobs:saveToXmlFile(saved)
    world.spawned = {}
    tc.Jobs = TheContractorJobs.new()
    tc.Jobs:loadFromXMLFile(saved)
    local loaded = tc.Jobs:getJob(1, job.id)
    assertTrue(not loaded.yardPallets.spawned)
    tc.YardPallets:resolveSavedVehicles()
    assertEquals(#world.spawned, count, "sent for again")
    local pallets = world:finishPallets()

    saved = {}
    tc.Jobs:saveToXmlFile(saved)
    tc.Jobs = TheContractorJobs.new()
    tc.Jobs:loadFromXMLFile(saved)
    loaded = tc.Jobs:getJob(1, job.id)
    assertTrue(loaded.yardPallets.spawned)
    tc.YardPallets:resolveSavedVehicles()
    assertEquals(#world.spawned, 0, "out already")
    assertEquals(#loaded.yardPallets.vehicleIds, #pallets)
    assertEquals(loaded.yardPallets.vehicleIds[1], pallets[1].id)

    tc.YardPallets:remapVehicle(pallets[1].id, 999)
    assertEquals(loaded.yardPallets.vehicleIds[1], 999)
end)

test("the grid: every pallet inside its area, none on another", function()
    local spec = { width = 1.2, length = 1.0 }
    local size = TheContractorYardPallets.getAreaSize(spec, 5)
    local pallets = { count = 5, palletWidth = 1.2, palletLength = 1.0, x = 10, z = 20, rotY = 0 }
    local positions = TheContractorYardPallets.getPalletPositions(pallets)
    assertEquals(#positions, 5)
    for i, a in ipairs(positions) do
        assertTrue(math.abs(a.x - 10) <= size.width / 2 and math.abs(a.z - 20) <= size.length / 2)
        for j, b in ipairs(positions) do
            if i ~= j then
                assertTrue(math.abs(a.x - b.x) >= 1.2 or math.abs(a.z - b.z) >= 1.0, "apart")
            end
        end
    end
end)

test("the console: a product, a reason and a farmer, in any order", function()
    local world, tc = setup()
    assertEquals(world.definition.console.prepareTrigger(1, { "left", "wool", "Tom", "Hargreaves" }), nil)
    local data = world.definition.canTrigger(1)
    assertEquals(data.fillTypeName, "WOOL")
    assertEquals(data.reason, "left")
    assertEquals(data.farmerId, 4)
    world.definition.console.clearTrigger()
    assertTrue(world.definition.console.prepareTrigger(1, { "nobody" }) ~= nil, "an unknown farmer")
end)
