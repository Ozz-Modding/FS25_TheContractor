-- 279: buying bales from farmers. The month's lots (the season, a shop's
-- bale, one a farmer), the price (under the shop's, over what farmers pay,
-- the relationship's part in it), what a purchase is refused for, the bales
-- put out and paid for, the collection job with the farmer's telehandler
-- from purchase to done or missed, bales kept off, a retirement, the request
-- event, and the save and the client's copy. The real BaleSales, Jobs, Job,
-- YardBales, RepairContracts, Farmers, FarmerFleet and Relationships, on
-- test_yardBalesFlow's world.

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

local SHOP = {
    { fillTypeName = "STRAW", liters = 9000, price = 1476, bale = "strawRound.xml" },
    -- Square, so never sold by a farmer.
    { fillTypeName = "SILAGE", liters = 5000, price = 9000, bale = "square.xml", isWrapped = true },
    { fillTypeName = "DRYGRASS_WINDROW", liters = 4500, price = 864, bale = "round.xml" },
    { fillTypeName = "SILAGE", liters = 3500, price = 2094, bale = "round.xml", isWrapped = true },
}

local function setupSales()
    local world, tc = setup()
    world:addFillType("SILAGE", "Silage")
    g_currentMission.economyManager.getBuyPrice = function(_, storeItem) return storeItem.price end
    g_currentMission.economyManager.getPricePerLiter = function() return world.sellPrice or 0.05 end
    Utils = Utils or {}
    Utils.getModNameAndBaseDirectory = function() return nil, "" end
    Utils.getFilename = function(filename) return filename end
    NetworkUtil.convertToNetworkFilename = function(filename) return "net:" .. filename end
    NetworkUtil.convertFromNetworkFilename = function(filename) return (filename:gsub("^net:", "")) end
    local xmls, storeItems = {}, {}
    for i, item in ipairs(SHOP) do
        local filename = "shop" .. i .. ".xml"
        xmls[filename] = {
            ["vehicle.multipleItemPurchase#fillType"] = item.fillTypeName,
            ["vehicle.multipleItemPurchase#filename"] = item.bale,
            ["vehicle.multipleItemPurchase#baleIsWrapped"] = item.isWrapped,
            ["vehicle.fillUnit.fillUnitConfigurations.fillUnitConfiguration(0).fillUnits.fillUnit(0)#capacity"] = item.liters,
        }
        table.insert(storeItems, { xmlFilename = filename, categoryName = "BALES", price = item.price })
    end
    loadXMLFile = function(_, filename) return xmls[filename] end
    delete = function() end
    g_storeManager.getItems = function() return storeItems end
    tc.Yards.getYardUses = function() return { takes = {}, makes = {}, husbandryCount = 0 } end
    TheContractorYardBales.shopBales = nil

    world.baleTypes = {
        { xml = "square.xml", isRound = false, width = 1.2, height = 0.9, length = 1.8 },
        { xml = "round.xml", isRound = true, width = 1.2, diameter = 1.25 },
        { xml = "strawRound.xml", isRound = true, width = 1.2, diameter = 1.25 },
    }
    g_baleManager = {
        getBaleTypeIndexByXMLFilename = function(_, xml)
            for i, bale in ipairs(world.baleTypes) do
                if bale.xml == xml then
                    return i
                end
            end
            return nil
        end,
        getBaleDescByIndex = function(_, i) return world.baleTypes[i] end,
        getIsRoundBale = function(_, i) return world.baleTypes[i].isRound end,
    }
    Bale.new = function()
        local bale = world:addBale(0, 0)
        world.items[bale.uniqueId] = nil
        function bale:loadFromConfigXML(xml, x, y, z)
            self.xml, self.nodeId = xml, { x = x, z = z }
            return not world.balesWontLoad
        end
        function bale:setFillType(fillType) self.fillType = fillType end
        function bale:setFillLevel(level) self.fillLevel = level end
        function bale:setVariationId() end
        function bale:setWrappingState(state) self.wrapped = state end
        function bale:setColor(r, g, b) self.color = { r, g, b } end
        function bale:register() world.items[self.uniqueId] = { item = self } end
        return bale
    end
    TCZoneOutlines = { getFloorY = function() return 0 end }

    world.paid = {}
    g_currentMission.addMoney = function(_, amount, farmId, moneyType)
        table.insert(world.paid, { amount = amount, farmId = farmId, moneyType = moneyType })
    end
    world.balance = 1000000
    g_farmManager.getFarmById = function(_, farmId)
        return { farmId = farmId, getBalance = function() return world.balance end }
    end
    tc.Company = { hasCompany = function() return true end }
    tc.Inbox.removeMessage = function(_, id)
        for i, message in ipairs(world.messages) do
            if message.id == id then
                table.remove(world.messages, i)
                return
            end
        end
    end
    local postMessage = tc.Inbox.postMessage
    tc.Inbox.postMessage = function(...)
        postMessage(...)
        world.messages[#world.messages].id = #world.messages
    end
    TheContractorInbox = TheContractorInbox or {}
    TheContractorInbox.DISMISS_ACTION = { key = "dismiss" }
    TCCalendar.getPeriodIndex = function() return world.periodIndex or 6 end
    g_currentMission.environment.currentHour = 9

    world:load("src/business/BaleSales.lua")
    world:load("src/events/TCBaleSalesEvent.lua")
    tc.BaleSales = TheContractorBaleSales.new()
    tc.BaleSales:register(tc.Inbox)

    function world:addLot(fillTypeName, baleCount)
        local model = TheContractorBaleSales.getBaleModels(fillTypeName)[1]
        local lot = { id = tc.BaleSales.nextLotId, farmerId = 4, fillTypeName = fillTypeName, baleSize = model.liters,
            isRoundbale = model.isRoundbale, baleCount = baleCount, baleFilename = model.baleFilename,
            isWrapped = model.isWrapped }
        tc.BaleSales.nextLotId = lot.id + 1
        tc.BaleSales.lots[lot.id] = lot
        return lot
    end
    -- What the collection's bales are, live.
    function world:getBales(collection)
        local bales = {}
        for _, uniqueId in ipairs(collection.baleIds) do
            table.insert(bales, self.items[uniqueId].item)
        end
        return bales
    end
    return world, tc, tc.BaleSales
end

local B = function() return TheContractorBaleSales end

test("the shop's bales are read with what they put down", function()
    setupSales()
    local models = B().getBaleModels("SILAGE")
    assertEquals(#models, 1)
    assertEquals(models[1].baleFilename, "round.xml")
    assertEquals(models[1].liters, 3500)
    assertTrue(models[1].isRoundbale)
    assertTrue(models[1].isWrapped)
    assertTrue(not B().getBaleModels("STRAW")[1].isWrapped)
end)

-- Farmers 4 to 12 with a yard, and 13 with neither a yard nor a field.
local function addFarmers(tc)
    for id = 5, 12 do
        tc.Farmers.people[id] = { id = id, name = "Farmer " .. id, farmlandIds = { 4 }, yardFarmlandId = 50, machines = {} }
    end
    tc.Farmers.people[13] = { id = 13, name = "No land", farmlandIds = {}, machines = {} }
    tc.Farmers.isSetUp = true
end

local function getTotals(sales)
    local totals = { STRAW = 0, DRYGRASS_WINDROW = 0, SILAGE = 0 }
    for _, lot in pairs(sales.lots) do
        totals[lot.fillTypeName] = totals[lot.fillTypeName] + lot.baleCount
    end
    return totals
end

test("the stock: one lot of a kind a farmer with a yard, never over what they keep, changed once a month", function()
    local world, tc, sales = setupSales()
    addFarmers(tc)
    sales:update(B().CHECK_MS)
    assertEquals(sales.stockedPeriodIndex, 6)
    local seen, farmers = {}, {}
    for _, lot in pairs(sales.lots) do
        local key = lot.farmerId .. lot.fillTypeName
        assertTrue(not seen[key], "one of each")
        seen[key], farmers[lot.farmerId] = true, true
        assertTrue(lot.baleCount >= 1 and lot.baleCount <= B().MAX_STOCK)
    end
    for id = 4, 12 do
        assertTrue(farmers[id], "everyone with a yard has some in August")
    end
    assertTrue(not farmers[13])
    local before = getTotals(sales)
    sales:update(B().CHECK_MS)
    assertEquals(getTotals(sales).STRAW, before.STRAW, "the same month")
    sales:refreshLots(math.random, true, "SILAGE")
    assertEquals(getTotals(sales).SILAGE, 9 * B().MAX_STOCK)
end)

test("a new month: the same lots go on, with some used and some made by the season", function()
    local world, tc, sales = setupSales()
    local lot = world:addLot("DRYGRASS_WINDROW", 10)
    local half = function() return 0.5 end
    sales.stockedPeriodIndex, world.periodIndex = 12, 13
    sales:refreshLots(half)
    assertEquals(sales.lots[lot.id], lot)
    -- March: half gone (a yard with no animals), and none made.
    assertEquals(lot.baleCount, 5)
    assertTrue(B().getNextStock("DRYGRASS_WINDROW", 10, 5, 1, half) > 10, "July's cut")
    assertEquals(B().getNextStock("DRYGRASS_WINDROW", 75, 5, 1, half), B().MAX_STOCK)
    -- Two months slept through count as two.
    lot.baleCount, world.periodIndex = 60, 15
    sales:refreshLots(half)
    local rate = B().LIGHT_USE
    assertEquals(lot.baleCount, B().getNextStock("DRYGRASS_WINDROW",
        B().getNextStock("DRYGRASS_WINDROW", 60, 14, rate, half), 15, rate, half))
end)

test("what's used: less by a farmer with a yard and no animals", function()
    local _, tc = setupSales()
    local farmer = tc.Farmers.people[4]
    assertEquals(B().getUseRate(farmer), B().LIGHT_USE)
    tc.Yards.getYardUses = function(_, farmlandId) return { husbandryCount = farmlandId == 50 and 1 or 0 } end
    assertEquals(B().getUseRate(farmer), 1)
    -- On their other land.
    tc.Yards.getYardUses = function(_, farmlandId) return { husbandryCount = farmlandId == 4 and 1 or 0 } end
    assertEquals(B().getUseRate(farmer), 1)
    tc.Yards.getYardUses = function() return { husbandryCount = 0 } end
    farmer.yardFarmlandId = nil
    assertEquals(B().getUseRate(farmer), 1)
end)

test("by February farmers with animals have no hay or silage to spare, and those without still have some", function()
    local world, tc, sales = setupSales()
    addFarmers(tc)
    world.periodIndex = 24
    sales:refreshLots(math.random, true)
    local totals = getTotals(sales)
    assertTrue(totals.DRYGRASS_WINDROW > 0 and totals.SILAGE > 0)
    tc.Yards.getYardUses = function() return { husbandryCount = 1 } end
    sales:refreshLots(math.random, true)
    totals = getTotals(sales)
    assertEquals(totals.DRYGRASS_WINDROW, 0)
    assertEquals(totals.SILAGE, 0)
end)

test("more than the area takes: bought in more than one go", function()
    local world, tc, sales = setupSales()
    sales:refreshLots(math.random, true, "STRAW")
    local lot = nil
    for _, candidate in pairs(sales.lots) do
        lot = candidate.fillTypeName == "STRAW" and candidate or lot
    end
    assertEquals(lot.baleCount, B().MAX_STOCK)
    local most = B().getMaxPurchase(lot)
    assertTrue(most < lot.baleCount)
    assertEquals(sales:requestBuy(1, lot.id, most + 1), B().PROBLEM.COUNT)
    local _, collection = sales:requestBuy(1, lot.id, most)
    assertEquals(#collection.baleIds, most)
    assertEquals(lot.baleCount, B().MAX_STOCK - most)
end)

test("the season: far more hay in July and straw in August than in early spring", function()
    local world, tc, sales = setupSales()
    addFarmers(tc)
    local function stockIn(period)
        world.periodIndex = 12 + period
        sales:refreshLots(math.random, true)
        return getTotals(sales)
    end
    local spring = stockIn(2)
    assertTrue(stockIn(5).DRYGRASS_WINDROW > spring.DRYGRASS_WINDROW * 1.5)
    assertTrue(stockIn(6).STRAW > spring.STRAW * 1.5)
end)

test("everything's listed: a farmer who's fallen out with the farm too, who won't sell to it", function()
    local world, tc, sales = setupSales()
    local lot = world:addLot("STRAW", 10)
    tc.Relationships:applyScore(1, 4, -60)
    assertEquals(#sales:getLots(1), 1)
    assertEquals(sales:getBuyProblem(1, lot.id, 1), B().PROBLEM.REFUSES)
    assertEquals(sales:getBuyProblem(2, lot.id, 1), nil, "another farm still can")
    tc.Relationships:applyScore(1, 4, 0)
    TheContractorYardBales.shopBales = {}
    assertEquals(sales:getPricePerLiter(1, lot), nil)
    assertEquals(#sales:getLots(1), 0, "nothing without a shop price")
end)

test("a save from before every farmer kept stock gets a new list", function()
    local world, tc, sales = setupSales()
    addFarmers(tc)
    world:addLot("STRAW", 12)
    sales.stockedPeriodIndex = 6
    local xml = {}
    sales:saveToXmlFile(xml)
    local base = TheContractor.SaveKey .. ".baleSales"
    xml[base .. "#stockMonth"], xml[base .. "#stockedPeriodIndex"] = nil, 6
    local loaded = TheContractorBaleSales.new()
    loaded:loadFromXMLFile(xml)
    loaded:update(B().CHECK_MS)
    local farmers = {}
    for _, lot in pairs(loaded.lots) do
        farmers[lot.farmerId] = true
    end
    assertTrue(farmers[4] and farmers[12])
end)

test("the price: under the shop's, and always over what a farmer would pay for them that day", function()
    local world, tc, sales = setupSales()
    for _, factor in ipairs({ 1, 1.5 }) do
        g_currentMission.EconomyScale = { factor = factor }
        -- Vanilla's prices are EconomyScale's already.
        g_currentMission.economyManager.getBuyPrice = function(_, storeItem) return storeItem.price * factor end
        for _, fillTypeName in ipairs({ "STRAW", "DRYGRASS_WINDROW", "SILAGE" }) do
            local lot = world:addLot(fillTypeName, 10)
            local index = g_fillTypeManager:getFillTypeIndexByName(fillTypeName)
            local shop = TheContractorYardBales.getShopPricePerLiter(index)
            for _, sellPrice in ipairs({ 0.03, 0.09, 0.14, 0.2, 0.5 }) do
                world.sellPrice = sellPrice * factor
                for _, score in ipairs({ -30, 0, 100 }) do
                    for period = 1, 12 do
                        world.periodIndex = period
                        tc.Relationships:applyScore(1, 4, score)
                        local price = sales:getPricePerLiter(1, lot)
                        local resale = TheContractorYardBales.getBasePricePerLiter(index) * factor
                        assertTrue(price < shop, "cheaper than the shop")
                        assertTrue(price > resale, "no selling them straight on")
                    end
                end
            end
        end
    end
end)

test("the price: a farmer who thinks well of the farm asks less, and scarce bales cost more", function()
    local world, tc, sales = setupSales()
    world.sellPrice = 0.01
    local lot = world:addLot("DRYGRASS_WINDROW", 10)
    local neutral = sales:getPricePerLiter(1, lot)
    tc.Relationships:applyScore(1, 4, 80)
    assertTrue(sales:getPricePerLiter(1, lot) < neutral)
    tc.Relationships:applyScore(1, 4, 0)
    world.periodIndex = 2
    assertTrue(sales:getPricePerLiter(1, lot) > neutral)
end)

test("refused, with nothing charged or put out: count, funds, a farmer busy, no room, bales that won't load", function()
    local world, tc, sales = setupSales()
    local P = B().PROBLEM
    local lot = world:addLot("STRAW", 8)
    assertEquals(sales:requestBuy(1, 99, 1), P.GONE)
    assertEquals(sales:requestBuy(1, lot.id, 0), P.COUNT)
    assertEquals(sales:requestBuy(1, lot.id, 1.5), P.COUNT)
    assertEquals(sales:requestBuy(1, lot.id, 9), P.GONE, "someone else has had some")
    world.balance = sales:getPricePerBale(1, lot) * 8 - 1
    assertEquals(sales:requestBuy(1, lot.id, 8), P.FUNDS)
    world.balance = 1000000
    tc.Relationships:applyScore(1, 4, -60)
    assertEquals(sales:requestBuy(1, lot.id, 8), P.REFUSES)
    tc.Relationships:applyScore(1, 4, 0)
    TheContractorYards.isOpenGround = function() return false end
    assertEquals(sales:requestBuy(1, lot.id, 8), P.NO_ROOM)
    TheContractorYards.isOpenGround = function() return true end
    world.balesWontLoad = true
    assertEquals(sales:requestBuy(1, lot.id, 8), P.FAILED)
    world.balesWontLoad = false
    world:offer()
    assertEquals(sales:requestBuy(1, lot.id, 8), P.BUSY)
    assertEquals(#world.paid, 0)
    assertEquals(lot.baleCount, 8)
    assertEquals(next(sales.collections), nil)
end)

test("bought: paid once, the bales the farm's in the area, off the lot, and the job taken on with the telehandler", function()
    local world, tc, sales = setupSales()
    local lot = world:addLot("SILAGE", 14)
    local cost = sales:getPricePerBale(1, lot) * 10
    local problem, collection = sales:requestBuy(1, lot.id, 10)
    assertEquals(problem, nil)
    assertEquals(#world.paid, 1)
    assertEquals(world.paid[1].amount, -cost)
    assertEquals(world.paid[1].moneyType, "tcBalePurchase")
    assertEquals(lot.baleCount, 4)

    local bales = world:getBales(collection)
    assertEquals(#bales, 10)
    for i, bale in ipairs(bales) do
        assertEquals(bale.ownerFarmId, 1)
        assertEquals(bale.fillLevel, 3500)
        assertEquals(bale.fillType, g_fillTypeManager:getFillTypeIndexByName("SILAGE"))
        assertEquals(bale.wrapped, 1)
        assertTrue(TheContractorYardBales.isInArea(collection, bale.nodeId.x, bale.nodeId.z))
        for j = 1, i - 1 do
            local other = bales[j].nodeId
            assertTrue(math.sqrt((other.x - bale.nodeId.x) ^ 2 + (other.z - bale.nodeId.z) ^ 2) > 1.25, "not in each other")
        end
    end

    local job = tc.Jobs:getJob(1, collection.jobId)
    assertEquals(job.jobType, B().JOB_TYPE)
    assertEquals(job.state, TheContractorJob.STATE.ACCEPTED)
    assertEquals(job.customerId, 4)
    assertEquals(job:getPrice(), 0)
    assertEquals(job.deadlineDay, g_currentMission.environment.currentMonotonicDay)
    assertTrue(TheContractorYardBales.hasKit(job.yardDelivery))
    tc.RepairContracts:update(TheContractorRepairContracts.PLACE_CHECK_MS)
    local telehandler = world:finishLoad()
    world:finishLoad()
    assertEquals(job.yardDelivery.kitVehicleId, telehandler.id)
    assertTrue(TheContractorRepairContracts.isContractVehicle(telehandler))
    assertEquals(sales:requestBuy(1, lot.id, 4), B().PROBLEM.BUSY, "one job in a yard at a time")
    -- It isn't a call of 124's, nor are its bales asked for by anyone.
    assertEquals(TheContractorYardBales.getOpenJobs()[1], nil)
    assertEquals(TheContractorYardBales.getAvailableHoldings(1)[g_fillTypeManager:getFillTypeIndexByName("SILAGE")][3500], 10)
end)

test("the whole lot bought: it's gone", function()
    local world, tc, sales = setupSales()
    local lot = world:addLot("STRAW", 6)
    sales:requestBuy(1, lot.id, 6)
    assertEquals(sales:getLot(lot.id), nil)
end)

test("bought in the afternoon: till the end of the next day", function()
    local world, tc, sales = setupSales()
    g_currentMission.environment.currentHour = B().LATE_HOUR
    local _, collection = sales:requestBuy(1, world:addLot("STRAW", 6).id, 6)
    assertEquals(tc.Jobs:getJob(1, collection.jobId).deadlineDay, g_currentMission.environment.currentMonotonicDay + 1)
end)

test("the telehandler away: sold all the same, with no kit", function()
    local world, tc, sales = setupSales()
    tc.Farmers.people[4].machines = {}
    local lot = world:addLot("STRAW", 6)
    assertTrue(not B().isKitFree(lot))
    local _, collection = sales:requestBuy(1, lot.id, 6)
    local job = tc.Jobs:getJob(1, collection.jobId)
    assertTrue(not TheContractorYardBales.hasKit(job.yardDelivery))
    assertEquals(#tc.RepairContracts.arrivals, 0)
end)

test("fetched: counted as they go, done with the last, nothing scored or paid, and the telehandler sent home", function()
    local world, tc, sales = setupSales()
    local _, collection = sales:requestBuy(1, world:addLot("STRAW", 6).id, 6)
    local job = tc.Jobs:getJob(1, collection.jobId)
    tc.RepairContracts:update(TheContractorRepairContracts.PLACE_CHECK_MS)
    world:finishLoad()
    world:finishLoad()
    local bales = world:getBales(collection)
    sales:checkCollections()
    assertEquals(job.deliveredLiters, 0)

    bales[1].nodeId.x = collection.x + 300
    bales[2]:delete()
    -- Beside the area, being loaded: still to go.
    bales[3].nodeId.x, bales[3].nodeId.z = collection.x, collection.z + collection.length * 0.5 + 2
    sales:checkCollections()
    assertEquals(job.deliveredLiters, 2 * 9000)
    assertEquals(#collection.baleIds, 4)
    assertEquals(job.state, TheContractorJob.STATE.ACCEPTED)
    assertTrue(sales:getMarkedCollections(1)["bales_" .. collection.id] ~= nil)
    assertEquals(next(sales:getMarkedCollections(2)), nil)

    for i = 3, 6 do
        bales[i].nodeId.x = collection.x + 300
    end
    sales:checkCollections()
    assertEquals(job.state, TheContractorJob.STATE.COMPLETED)
    assertEquals(sales.collections[collection.id], nil)
    assertEquals(#world.reputation, 0)
    assertEquals(#world.invoiced, 0)
    assertEquals(tc.Relationships:getScore(1, 4), 0)
    assertEquals(#world.earned, 0)
    updateYardBales(tc)
    assertTrue(job.yardDelivery.kitCollected)
    assertTrue(not bales[1].isDeleted, "the farm's to keep")
end)

test("left past the deadline: the farmer's put out once, says so, and the bales stay marked until they go", function()
    local world, tc, sales = setupSales()
    local _, collection = sales:requestBuy(1, world:addLot("STRAW", 6).id, 6)
    local job = tc.Jobs:getJob(1, collection.jobId)
    local bales = world:getBales(collection)
    bales[1].nodeId.x = collection.x + 300
    sales:checkCollections()
    local messages = #world.messages
    g_currentMission.environment.currentMonotonicDay = g_currentMission.environment.currentMonotonicDay + 1
    tc.Jobs:onDayChanged()
    tc.Jobs:onDayChanged()
    assertEquals(job.state, TheContractorJob.STATE.MISSED)
    assertEquals(tc.Relationships:getScore(1, 4), -B().MISSED_LOSS)
    assertEquals(#world.reputation, 0)
    assertEquals(#world.messages, messages + 1)
    local message = world.messages[#world.messages]
    assertEquals(message.kind, B().MESSAGE_KIND)
    assertEquals(message.payload.farmerId, 4)
    assertEquals(message.payload.baleCount, 5)
    assertTrue(world.messageKinds[B().MESSAGE_KIND].fromFarmer)
    assertEquals(#B().getMessageArgs(message), 3)
    updateYardBales(tc)
    assertTrue(job.yardDelivery.kitCollected)
    assertTrue(sales:getMarkedCollections(1)["bales_" .. collection.id] ~= nil)

    for i = 2, 6 do
        bales[i].nodeId.x = collection.x + 300
    end
    sales:checkCollections()
    assertEquals(next(sales.collections), nil)
    assertEquals(#world.messages, messages, "nothing more to ask for")
    assertEquals(job.state, TheContractorJob.STATE.MISSED)
end)

test("bales still lying there are kept off by whatever's put down next", function()
    local world, tc, sales = setupSales()
    tc.Yards.getSpots = function() return { x = 0, z = 0, spots = { { x = 0, z = 30 } } } end
    local _, collection = sales:requestBuy(1, world:addLot("STRAW", 6).id, 6)
    assertTrue(TCYardBays.overlapsAny(TCYardBays.getClaims(),
        TCYardBays.makeArea(collection.x, collection.z, 0, 1, 1)))
    local area = TheContractorYardBales.pickDropArea(50, nil, math.random)
    assertTrue(area == nil or not TCYardBays.overlapsAny(sales:getAreas(),
        TCYardBays.makeArea(area.x, area.z, area.rotY, area.width, area.length)))
end)

test("a retirement: the successor sells what they had", function()
    local world, tc, sales = setupSales()
    local lot = world:addLot("STRAW", 12)
    local _, collection = sales:requestBuy(1, lot.id, 6)
    tc.Inbox.messagesById = {}
    -- Their own retirements are test_goodwill's.
    tc.Goodwill = nil
    tc.Farmers:replacePersonReferences(4, 9)
    assertEquals(lot.farmerId, 9)
    assertEquals(collection.farmerId, 9)
    assertEquals(tc.Jobs:getJob(1, collection.jobId).yardDelivery.farmerId, 9)
end)

test("the request: for the player's own farm, only with permission, and answered", function()
    local world, tc, sales = setupSales()
    local lot = world:addLot("STRAW", 6)
    local answers, allowed = {}, false
    local connection = { sendEvent = function(_, event) table.insert(answers, event) end,
        getIsServer = function() return false end }
    g_currentMission.getPlayerByConnection = function() return { farmId = 2 } end
    g_currentMission.getHasPlayerPermission = function(_, permission, _, farmId)
        assertEquals(farmId, 2)
        return allowed
    end
    TCBaleSalesEvent.newRequest(lot.id, 6):run(connection)
    assertEquals(answers[1].problem, B().PROBLEM.PERMISSION)
    assertEquals(#world.paid, 0)
    allowed = true
    TCBaleSalesEvent.newRequest(lot.id, 6):run(connection)
    assertEquals(answers[2].problem, nil)
    assertEquals(world.paid[1].farmId, 2)
end)

test("a client's copy: the lots and collections, without the server's own", function()
    local world, tc, sales = setupSales()
    local lot = world:addLot("SILAGE", 12)
    local _, collection = sales:requestBuy(1, lot.id, 5)
    local stream = world:newStream()
    sales:writeInitialClientState(stream)
    local client = TheContractorBaleSales.new()
    client:readInitialClientState(stream)
    assertEquals(client.lots[lot.id].baleCount, 7)
    assertTrue(client.lots[lot.id].isRoundbale)
    assertEquals(client.lots[lot.id].baleFilename, nil)
    assertEquals(client.collections[collection.id].jobId, collection.jobId)
    assertNear(client.collections[collection.id].z, collection.z, 0.001)
    assertEquals(client.collections[collection.id].baleIds, nil)
    assertEquals(client:getPricePerBale(1, client.lots[lot.id]), sales:getPricePerBale(1, lot))

    local yard = tc.Jobs:getJob(1, collection.jobId).yardDelivery
    local yardStream = world:newStream()
    TheContractorYardBales.writeStream(yardStream, yard)
    assertTrue(TheContractorYardBales.readStream(yardStream).collect)
end)

test("the save: lots, collections and the month come back, but not a lot of a bale that's gone", function()
    local world, tc, sales = setupSales()
    local kept, dropped = world:addLot("STRAW", 12), world:addLot("SILAGE", 9)
    local _, collection = sales:requestBuy(1, kept.id, 5)
    sales.stockedPeriodIndex = 6
    local xml = {}
    sales:saveToXmlFile(xml)
    table.remove(world.baleTypes, 2)
    local loaded = TheContractorBaleSales.new()
    loaded:loadFromXMLFile(xml)
    assertEquals(loaded.stockedPeriodIndex, 6)
    assertEquals(loaded.nextLotId, sales.nextLotId)
    assertEquals(loaded.nextCollectionId, sales.nextCollectionId)
    assertEquals(loaded.lots[kept.id].baleCount, 7)
    assertEquals(loaded.lots[kept.id].baleFilename, "strawRound.xml")
    assertEquals(loaded.lots[dropped.id], nil)
    local again = loaded.collections[collection.id]
    assertEquals(again.jobId, collection.jobId)
    assertEquals(again.farmerId, 4)
    assertEquals(#again.baleIds, 5)
    assertEquals(again.baleIds[5], collection.baleIds[5])
    assertNear(again.width, collection.width, 0.001)

    local jobXml = {}
    TheContractorYardBales.saveToXML(jobXml, "job", tc.Jobs:getJob(1, collection.jobId).yardDelivery, 0)
    assertTrue(TheContractorYardBales.loadFromXML(jobXml, "job").collect)
end)

test("a save's lot of square bales, from before only round ones were sold, is dropped", function()
    local world, _, sales = setupSales()
    local round, square = world:addLot("STRAW", 12), world:addLot("SILAGE", 9)
    local xml = {}
    sales:saveToXmlFile(xml)
    world.baleTypes[g_baleManager:getBaleTypeIndexByXMLFilename(square.baleFilename)].isRound = false
    local loaded = TheContractorBaleSales.new()
    loaded:loadFromXMLFile(xml)
    assertTrue(loaded.lots[round.id] ~= nil)
    assertEquals(loaded.lots[square.id], nil)
end)

-- Tom with no yard, and his field in grass or not.
local function setupGrassField()
    local world, tc, sales = setupSales()
    world:useFieldDrop()
    world.inGrass = true
    TCPrecisionFarming = { updateFieldState = function() end }
    TheContractorJobGeneration.isGrass = function() return world.inGrass end
    return world, tc, sales
end

test("a farmer with no yard: the bales go at the edge of a grass field, left as it is, with no telehandler", function()
    local world, tc, sales = setupGrassField()
    local lot = world:addLot("STRAW", 8)
    assertEquals(#sales:getLots(1), 1)
    assertTrue(B().isFieldLot(lot))
    assertTrue(not B().isKitFree(lot))
    local problem, collection = sales:requestBuy(1, lot.id, 8)
    assertEquals(problem, nil)
    assertEquals(collection.fieldId, 4)
    assertEquals(collection.z, 20)
    assertEquals(#world.painted, 0)
    local job = tc.Jobs:getJob(1, collection.jobId)
    assertTrue(job:isFieldDrop())
    assertTrue(B().isCollectJob(job))
    assertEquals(job.fieldId, 4)
    assertTrue(not TheContractorYardBales.hasKit(job.yardDelivery))
    assertEquals(#tc.RepairContracts.arrivals, 0)

    local stream = world:newStream()
    sales:writeInitialClientState(stream)
    local client = TheContractorBaleSales.new()
    client:readInitialClientState(stream)
    assertTrue(client:isFieldInUse(4))
end)

test("left at a field's edge: the message is about the field, which is kept free until they've gone", function()
    local world, tc, sales = setupGrassField()
    local _, collection = sales:requestBuy(1, world:addLot("STRAW", 6).id, 6)
    local bales = world:getBales(collection)
    g_currentMission.environment.currentMonotonicDay = g_currentMission.environment.currentMonotonicDay + 1
    tc.Jobs:onDayChanged()
    assertEquals(world.messages[#world.messages].bodyKey, "tc_baleSales_leftFieldBody")
    assertTrue(not tc.Jobs:hasLiveJob(4))
    assertTrue(tc.Jobs:isFieldProtected(4))
    for _, bale in ipairs(bales) do
        bale.nodeId.x = collection.x + 300
    end
    sales:checkCollections()
    assertTrue(not tc.Jobs:isFieldProtected(4))
end)

test("no grass field free: not listed or sold, and back once there is", function()
    local world, tc, sales = setupGrassField()
    sales.stockedPeriodIndex = 6
    tc.Farmers.isSetUp = true
    local lot = world:addLot("STRAW", 6)
    world.inGrass = false
    assertEquals(sales:requestBuy(1, lot.id, 6), B().PROBLEM.NO_FIELD)
    sales:update(B().CHECK_MS)
    assertEquals(#sales:getLots(1), 0)
    assertEquals(lot.baleCount, 6, "still theirs")
    assertEquals(sales:requestBuy(1, lot.id, 6), B().PROBLEM.GONE)
    assertEquals(#world.paid, 0)
    world.inGrass = true
    for _ = 1, B().LISTED_CHECK_MS / B().CHECK_MS do
        sales:update(B().CHECK_MS)
    end
    assertEquals(#sales:getLots(1), 1)
end)
