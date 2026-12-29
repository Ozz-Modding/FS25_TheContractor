-- 254: selling a farmer's animals. The pick (herds their trailer takes and a
-- dealer buys, a farmer once a year, the rate), the yard first then a field,
-- loading the trailer (vanilla's way and through RL's API), selling (only
-- stopped, only at a dealer), bringing the trailer back, a deadline with the
-- animals sold (the real Jobs: half pay, both losses) and unsold, a reset,
-- the save and the stream, and keeping the trailer out of vanilla's animal
-- triggers. The real YardAnimals, Jobs, Job, Goodwill.pickSpot,
-- Relationships and TCAnimalDealers, with the farmers, their yards, the
-- vehicles and the triggers faked.

local COW, SHEEP = 1, 2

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
    table.hasElement = table.hasElement or function(list, value)
        for _, element in ipairs(list) do
            if element == value then return true end
        end
        return false
    end
    world.period = 20
    TCCalendar = {
        getPeriodIndex = function() return world.period end,
        getPeriodFromDay = function() return 1 end,
        getDayInPeriodFromDay = function() return 1 end,
        formatDay = tostring,
    }
    TheContractorTraining = { CERTIFICATIONS = {} }
    getWorldTranslation = function(node) return node.x or 0, 0, node.z or 0 end

    -- Vanilla's trigger and prompt, as far as the hooks go.
    AnimalLoadingTrigger = {
        load = function() return true end,
        loadFromXML = function() return true end,
        delete = function() end,
        triggerCallback = function(self, _, otherId, onEnter)
            self:setLoadingTrailer(onEnter and g_currentMission.nodeToObject[otherId] or nil)
        end,
        setLoadingTrailer = function(self, vehicle) self.loadingVehicle = vehicle end,
    }
    AnimalLoadingTrigger.__index = AnimalLoadingTrigger
    LivestockTrailerActivatable = { getIsActivatable = function() return true end }
    g_currentMission.nodeToObject = {}

    world:load("src/util/TCVehicleIds.lua")
    world:load("src/util/TCAnimalDealers.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/business/Job.lua")
    world:load("src/business/YardBales.lua")
    world:load("src/business/YardHaul.lua")
    world:load("src/business/YardPallets.lua")
    world:load("src/business/YardAnimals.lua")
    world:load("src/business/Transport.lua")
    world:load("src/business/Goodwill.lua")
    world:load("src/business/Jobs.lua")
    TCRealisticLivestock = {
        isLoaded = function() return world.rl == true end,
        hasAPI = function() return world.api ~= nil end,
        getAPI = function() return world.api end,
    }

    -- Cattle (subtype 1) and sheep (2).
    world.cow = world:addFillType("COW_ANGUS", "Angus")
    world.sheep = world:addFillType("SHEEP_LANDRACE", "Landrace")
    local subTypes = {
        { name = "COW_ANGUS", typeIndex = COW, fillTypeIndex = world.cow },
        { name = "SHEEP_LANDRACE", typeIndex = SHEEP, fillTypeIndex = world.sheep },
    }
    g_currentMission.animalSystem = {
        getSubTypeByIndex = function(_, index) return subTypes[index] end,
        getSubTypeIndexByName = function(_, name)
            for index, subType in ipairs(subTypes) do
                if subType.name == name then return index end
            end
        end,
        getSubTypeByName = function(self, name) return subTypes[self:getSubTypeIndexByName(name) or 0] end,
        getTypeByIndex = function(_, index) return { name = index == COW and "COW" or "SHEEP", typeIndex = index } end,
        getVisualByAge = function(_, _, age) return age >= (world.modelFrom or 0) and {} or nil end,
    }

    -- The yards: farmland -> the subtypes in its barns.
    world.herds = { [40] = { 2 }, [50] = { 1 } }
    TheContractorYardHerds = { GROWN_AGE = 24, getYardEntry = function(farmlandId)
        local barns = {}
        for _, index in ipairs(world.herds[farmlandId] or {}) do
            table.insert(barns, { herd = { subTypeIndex = index } })
        end
        return { barns = barns }
    end }
    world.slots = { SHEEP = 13, COW = 6 }
    world.outMachines = {}
    TheContractorFarmerFleet = {
        ROLE = { LIVESTOCK_TRAILER = "livestockTrailer" },
        getMachinesByRole = function(farmer) return farmer.machines end,
        getHerdTypes = function() return {} end,
        getAnimalSlots = function() return world.slots end,
        getSizeModel = function(xml) return { xmlFilename = xml, name = xml, width = 2.5, length = 10, height = 3 } end,
        isAnyOut = function(farmer) return world.outMachines[farmer.id] == true end,
        getMachine = function(farmer) return farmer.machines[1] end,
    }

    -- Room: in the yards (world.yardRoom) and on fields (world.fieldRoom).
    world.yardRoom, world.fieldRoom = true, true
    TheContractorFieldBreakdowns = {
        getUsableYard = function(farmer) return farmer ~= nil and farmer.yardFarmlandId or nil end,
        pickYardSpot = function() if world.yardRoom then return 100, 200, 1 end end,
        pickSpot = function(fieldId) if world.fieldRoom then return fieldId * 10, 500, 2 end end,
    }
    TCSiteClearance = { isUsableField = function() return true end }
    world.fields = {}
    for _, id in ipairs({ 4, 5, 6 }) do
        world.fields[id] = {
            getId = function() return id end, getName = function() return tostring(id) end,
            getAreaHa = function() return 2 end,
            getFarmland = function() return { getId = function() return id == 6 and 4 or id end } end,
            getCenterOfFieldWorldPosition = function() return id * 10, 500 end,
        }
    end
    g_fieldManager = {
        getFieldById = function(_, id) return world.fields[id] end,
        getFields = function() return { world.fields[4], world.fields[5], world.fields[6] } end,
    }

    local tc = g_currentMission.TheContractor
    world:addRelationships()
    tc.Farmers = {
        people = {
            [1] = { id = 1, name = "Tom Hargreaves", farmlandIds = { 4 }, yardFarmlandId = 40,
                machines = { { id = 7, xmlFilename = "noah.xml" } } },
            [2] = { id = 2, name = "Ann Ridley", farmlandIds = { 5 }, yardFarmlandId = 50,
                machines = { { id = 8, xmlFilename = "noah.xml" } } },
        },
        getFarmers = function(self) return { self.people[1], self.people[2] } end,
        getPerson = function(self, id) return self.people[id] end,
        getCustomerIdForJob = function(_, job) return job.yardAnimals ~= nil and job.yardAnimals.farmerId or nil end,
    }
    tc.Company = { companyNames = { [1] = "Smith Contracting" } }
    tc.Settings = { getJobPayMultiplier = function() return 1 end }
    world.messages = {}
    tc.Inbox = {
        postMessage = function(_, farmId, kind, titleKey, bodyKey, args, _, payload)
            table.insert(world.messages, { farmId = farmId, kind = kind, titleKey = titleKey, bodyKey = bodyKey,
                args = args, payload = payload })
        end,
        removeMessagesForJob = function() end,
        getMessageCustomer = function() return tc.Farmers.people[1] end,
    }
    world.queued, world.collected = {}, {}
    TheContractorRepairContracts = {
        getContractVehicleIds = function()
            local result = {}
            for _, farmJobs in pairs(tc.Jobs.jobsByFarm) do
                for _, job in pairs(farmJobs) do
                    for _, id in ipairs(TheContractorYardAnimals.getTrailerIds(job.yardAnimals)) do
                        result[id] = job
                    end
                end
            end
            return result
        end,
        clearCache = function() end,
        deleteVehicle = function() end,
    }
    tc.RepairContracts = {
        queueLoanArrival = function(_, farmId, jobId, farmer, machine, _, spot, _, owner)
            local entry = { farmId = farmId, jobId = jobId, farmerId = farmer.id, machineId = machine.id, x = spot.x,
                z = spot.z, rotY = spot.rotY, yardFarmlandId = spot.yardFarmlandId, fieldId = spot.fieldId,
                loanOwner = owner }
            table.insert(world.queued, entry)
            return entry
        end,
        queueLoanCollection = function(_, _, _, vehicleId) table.insert(world.collected, vehicleId) end,
    }
    tc.Jobs = TheContractorJobs.new()
    tc.YardAnimals = TheContractorYardAnimals.new()

    -- A dealer at (3000, 0) for everything, listed as the map loads it.
    function world:addDealer(def)
        local trigger = setmetatable({ isDealer = def.isDealer ~= false, isEnabled = true,
            triggerNode = { x = def.x, z = def.z or 0 }, animalTypes = def.animalTypes }, AnimalLoadingTrigger)
        trigger:load()
        return trigger
    end
    world.dealer = world:addDealer({ x = 3000 })

    -- A livestock trailer, holding up to 13.
    function world:addTrailer(x, z)
        local trailer = self:addVehicle({ name = "Noah" })
        trailer.rootNode = { x = x or 100, z = z or 200 }
        trailer.clusters, trailer.speed = {}, 0
        g_currentMission.nodeToObject[trailer.id] = trailer
        function trailer:getUniqueId() return "noah" .. self.id end
        function trailer:getFullName() return self.name end
        function trailer:getOwnerFarmId() return 1 end
        function trailer:getSupportsAnimalType() return true end
        function trailer:getSupportsAnimalSubType() return true end
        function trailer:getNumOfFreeAnimalSlots() return world.freeSlots or 13 end
        function trailer:addAnimals(subTypeIndex, count, age)
            table.insert(self.clusters, { subTypeIndex = subTypeIndex, count = count, age = age })
        end
        function trailer:getClusters() return self.clusters end
        function trailer:getLastSpeed() return self.speed end
        function trailer:getAttacherVehicle() return self.attacher end
        function trailer:getClusterSystem()
            local gone = {}
            return {
                getClusters = function() return self.clusters end,
                addPendingRemoveCluster = function(_, cluster) gone[cluster] = true end,
                updateNow = function()
                    for i = #self.clusters, 1, -1 do
                        if gone[self.clusters[i]] then table.remove(self.clusters, i) end
                    end
                end,
            }
        end
        return trailer
    end

    -- An offer from the event, taken on by the farm's players.
    function world:makeOffer()
        local data = tc.YardAnimals:pickRequest(1)
        assertTrue(data ~= nil, "a farmer asks")
        tc.YardAnimals:onAsked({ id = 1, farmId = 1, data = data })
        for _, job in pairs(tc.Jobs.jobsByFarm[1]) do
            return job
        end
    end
    function world:takeOn(job)
        job.state = TheContractorJob.STATE.ALLOCATED
        tc.YardAnimals:onJobAccepted(job)
        local entry = self.queued[#self.queued]
        local trailer = self:addTrailer(entry.x, entry.z)
        tc.YardAnimals:onLoanArrived(entry, trailer)
        return trailer
    end
    function world:tick() tc.YardAnimals:update(TheContractorYardAnimals.CHECK_MS) end
    function world:enter(trigger, trailer, onEnter)
        trigger:triggerCallback(0, trailer.id, onEnter ~= false, onEnter == false)
    end
    -- To the dealer, and back unhitched.
    function world:sell(trailer)
        self:enter(self.dealer, trailer)
        self:tick()
        self:enter(self.dealer, trailer, false)
    end

    return world, tc
end

test("the offer: a herd the trailer takes, filling it, waiting in the yard, priced there and back", function()
    local world, tc = setup()
    tc.YardAnimals.forcedFarmerId = 1
    local job = world:makeOffer()
    local animals = job.yardAnimals
    assertEquals(animals.subTypeName, "SHEEP_LANDRACE")
    assertEquals(animals.count, 13)
    assertEquals(animals.age, TheContractorYardAnimals.SELL_AGE.SHEEP)
    assertEquals(animals.x, 100)
    assertTrue(not job:isFieldDrop() and job:isYardJob())
    assertEquals(job.customerId, 1)
    assertEquals(job.fieldId, 6, "their nearest field")
    assertEquals(animals.dealerX, 3000)
    local distance = math.sqrt(2900 ^ 2 + 200 ^ 2)
    assertEquals(job:getPrice(), TheContractorYardAnimals.getBasePrice(distance, 1))
    assertEquals(world.messages[1].args[3], "yard")
    assertEquals(world.messages[1].payload.jobId, job.id)
end)

test("no room in the yard: the edge of a field nothing else is on, and the offer says so", function()
    local world, tc = setup()
    world.yardRoom = false
    tc.YardAnimals.forcedFarmerId = 1
    world.protected = 4
    tc.Jobs.isFieldProtected = function(_, fieldId) return fieldId == world.protected end
    local job = world:makeOffer()
    assertEquals(job.yardAnimals.fieldId, 6)
    assertEquals(job.fieldId, 6, "held from other work")
    assertTrue(job:isFieldDrop())
    assertEquals(world.messages[1].args[3], "field")
    world:takeOn(job)
    assertEquals(world.queued[1].fieldId, 6)
    assertEquals(world.queued[1].yardFarmlandId, nil)

    world.fieldRoom = false
    tc.Jobs.jobsByFarm = {}
    tc.YardAnimals.askedPeriods = {}
    assertEquals(tc.YardAnimals:pickRequest(1), nil, "nowhere at all")
end)

test("nobody asks: no herd, no trailer free, no dealer for them, one on already, RL without its API", function()
    local world, tc = setup()
    tc.YardAnimals.forcedFarmerId = 1
    assertTrue(tc.YardAnimals:pickRequest(1) ~= nil)
    world.herds[40] = {}
    assertEquals(tc.YardAnimals:pickRequest(1), nil, "no herd")
    world.herds[40] = { 2 }
    world.slots = { COW = 6 }
    assertEquals(tc.YardAnimals:pickRequest(1), nil, "the trailer won't take them")
    world.slots = { SHEEP = 13 }
    world.outMachines[1] = true
    assertEquals(tc.YardAnimals:pickRequest(1), nil, "trailer out")
    world.outMachines = {}
    world.rl = true
    assertEquals(tc.YardAnimals:pickRequest(1), nil, "RL's API missing")
    world.rl = false
    world.dealer:delete()
    assertEquals(tc.YardAnimals:pickRequest(1), nil, "no dealer")
    world:addDealer({ x = 10, animalTypes = { COW } })
    world:addDealer({ x = 20, isDealer = false })
    assertEquals(tc.YardAnimals:pickRequest(1), nil, "a dealer in cattle only, and a barn")
    world:addDealer({ x = 30, animalTypes = { COW, SHEEP } })
    world:makeOffer()
    assertEquals(tc.YardAnimals:pickRequest(1), nil, "one at a time")
end)

test("how often: each farmer who could ask once a year, shared by the companies, never twice in a year", function()
    local world, tc = setup()
    assertNear(tc.YardAnimals:getRate(), 2 / 12, 1e-9)
    tc.Company.companyNames[2] = "Jones Contracting"
    assertNear(tc.YardAnimals:getRate(), 1 / 12, 1e-9)
    world.herds[50] = {}
    assertNear(tc.YardAnimals:getRate(), 0.5 / 12, 1e-9)

    world:makeOffer()
    tc.Jobs.jobsByFarm = {}
    world.period = 31
    assertEquals(tc.YardAnimals:pickRequest(1), nil, "Tom asked 11 months ago")
    -- Through a save, and to a successor.
    local xmlFile = {}
    tc.YardAnimals:saveToXmlFile(xmlFile)
    tc.YardAnimals = TheContractorYardAnimals.new()
    tc.YardAnimals:loadFromXMLFile(xmlFile)
    assertTrue(tc.YardAnimals:isWaiting(1))
    tc.YardAnimals:replacePerson(1, 9)
    assertTrue(tc.YardAnimals:isWaiting(9) and not tc.YardAnimals:isWaiting(1))
    tc.YardAnimals:replacePerson(9, 1)
    -- The console asks whoever it likes.
    assertEquals(tc.YardAnimals:prepareTrigger({ "sick", "field", "1" }), nil)
    local data = tc.YardAnimals:pickRequest(1)
    assertEquals(data.reason, "sick")
    assertTrue(data.fieldOnly)
    tc.YardAnimals:clearForced()
    world.period = 32
    assertTrue(tc.YardAnimals:pickRequest(1) ~= nil, "a year on")
end)

test("loading: vanilla's way, no more than it holds; an age with no model gives way to a grown one", function()
    local world, tc = setup()
    world.modelFrom = 20
    world.freeSlots = 5
    tc.YardAnimals.forcedFarmerId = 1
    local job = world:makeOffer()
    local trailer = world:takeOn(job)
    assertEquals(trailer.clusters[1].count, 5)
    assertEquals(trailer.clusters[1].age, TheContractorYardHerds.GROWN_AGE)
    assertEquals(job.yardAnimals.count, 5)
    assertEquals(job.yardAnimals.trailerVehicleId, trailer.id)
end)

test("loading with RealisticLivestock: through its API only, and again once it's ready", function()
    local world, tc = setup()
    world.rl = true
    local made = {}
    local api = {
        createAnimal = function(options) table.insert(made, options) return options end,
        addAnimalsTo = function(vehicle, animals, farmId)
            assertEquals(farmId, 1)
            for _, animal in ipairs(animals) do table.insert(vehicle.clusters, animal) end
            return true
        end,
    }
    world.api = api
    tc.YardAnimals.forcedFarmerId = 1
    local job = world:makeOffer()
    world.api = nil
    local trailer = world:takeOn(job)
    assertEquals(#trailer.clusters, 0, "not ready, and never vanilla's addAnimals")
    world:enter(world.dealer, trailer)
    world:tick()
    assertTrue(not job.yardAnimals.sold, "not sold empty")
    world:enter(world.dealer, trailer, false)
    world.api = api
    world:tick()
    assertEquals(#trailer.clusters, 13)
    assertEquals(made[1].subType, "SHEEP_LANDRACE")
    assertEquals(made[1].pregnant, false)
end)

test("selling: only stopped, only at a dealer that takes them, and it empties the trailer", function()
    local world, tc = setup()
    tc.YardAnimals.forcedFarmerId = 1
    local job = world:makeOffer()
    local trailer = world:takeOn(job)
    world:tick()
    assertTrue(not job.yardAnimals.sold, "nowhere near")
    world:enter(world:addDealer({ x = 5, isDealer = false }), trailer)
    world:enter(world:addDealer({ x = 6, animalTypes = { COW } }), trailer)
    world:tick()
    assertTrue(not job.yardAnimals.sold, "a barn, and a dealer in cattle")
    trailer.speed = 20
    world:enter(world.dealer, trailer)
    world:tick()
    assertTrue(not job.yardAnimals.sold, "driving through")
    trailer.speed = 0
    world:tick()
    assertTrue(job.yardAnimals.sold)
    assertEquals(#trailer.clusters, 0)
end)

test("bringing it back: sold, unhitched and near its spot", function()
    local world, tc = setup()
    tc.YardAnimals.forcedFarmerId = 1
    local job = world:makeOffer()
    local trailer = world:takeOn(job)
    assertEquals(TheContractorYardAnimals.getCompletion(job), 0, "on its spot, but not sold")
    trailer.attacher = {}
    trailer.rootNode.x = 3000
    world:sell(trailer)
    assertEquals(TheContractorYardAnimals.getCompletion(job), TheContractorYardAnimals.SOLD_SHARE)
    trailer.rootNode.x = 110
    assertEquals(TheContractorYardAnimals.getCompletion(job), TheContractorYardAnimals.SOLD_SHARE, "still hitched")
    trailer.attacher = nil
    assertEquals(TheContractorYardAnimals.getCompletion(job), 1)
    trailer.rootNode.x = 100 + TheContractorYardAnimals.RETURN_RADIUS + 1
    assertEquals(TheContractorYardAnimals.getCompletion(job), TheContractorYardAnimals.SOLD_SHARE, "too far off")
end)

test("the circles: the trailer and the dealer, then where it goes back", function()
    local world, tc = setup()
    tc.YardAnimals.forcedFarmerId = 1
    local job = world:makeOffer()
    assertEquals(TheContractorYardAnimals.getSpots(job), nil, "only once it's taken on")
    local trailer = world:takeOn(job)
    trailer.rootNode.x = 700
    local pickup, dealer, back = TheContractorYardAnimals.getSpots(job)
    assertEquals(pickup.x, 700)
    assertEquals(dealer.x, 3000)
    assertEquals(back, nil)
    world:sell(trailer)
    pickup, dealer, back = TheContractorYardAnimals.getSpots(job)
    assertTrue(pickup == nil and dealer == nil)
    assertEquals(back.x, 100)
end)

-- The deadline, by the real Jobs, with what completing and missing touch
-- recorded.
local function setupDeadline()
    local world, tc = setup()
    tc.YardAnimals.forcedFarmerId = 1
    local job = world:makeOffer()
    local trailer = world:takeOn(job)
    world.reputation, world.invoiced, world.eventsRolled = 0, nil, 0
    tc.Reputation = { addReputation = function(_, _, amount) world.reputation = world.reputation + amount end }
    tc.Finances = { invoiceJob = function(_, invoiced) world.invoiced = invoiced.paymentAmount end }
    tc.Claims = { rollForJob = function() end }
    tc.Cooldown = { startCooldown = function() end }
    tc.Logbook = { recordJobCompleted = function() end, recordJobMissed = function() end }
    tc.Dispatch = { stopJob = function() end, isJobActive = function() return false end,
        takeRanOutOfFill = function() end }
    tc.Parking = { returnVehicles = function() end, returnHiddenVehicles = function() end }
    tc.Staff = { applyGrowthFromJob = function() end, setWorkerStatus = function() end }
    tc.Association = { getReputationBonus = function() return 0 end }
    tc.RandomEvents = { onJobCompleted = function() world.eventsRolled = world.eventsRolled + 1 end }
    tc.Goodwill = { onJobCompleted = TheContractorGoodwill.onJobCompleted, earned = 0,
        earn = function(self, _, _, amount) self.earned = self.earned + amount end }
    TheContractorRepairContracts.isFavourJob = function() return false end
    TCJobConsequences = { applyOnCompletion = function() end }
    TCJobProgress = { clearJob = function() end, POLL_INTERVAL_MS = 3000 }
    TCHaulage = { stopDelivery = function() end, emptyHarvestersAfterJob = function() end }
    TCFieldPreparation = { clearUpAfterJob = function() end, finishField = function() end }
    TheContractorQuotes = { getReputationFactor = function() return 1 end, onJobCompleted = function() end }
    TCJobCompletedEvent = { new = function() return {} end, showNotification = function() end }
    TCJobStateChangedEvent = { new = function() return {} end }
    TCJobMissedEvent = { new = function() return {} end, showNotification = function() end }
    AIMessageSuccessFinishedJob = { new = function() end }
    AIMessageSuccessStoppedByUser = { new = function() end }
    world.messages = {}
    return world, tc, job, trailer
end

test("the deadline with the animals sold and the trailer out: done, for half, and both think less of you", function()
    local world, tc, job, trailer = setupDeadline()
    world:sell(trailer)
    trailer.rootNode.x = 3000
    tc.Jobs:missJob(job)
    assertEquals(job.state, TheContractorJob.STATE.COMPLETED)
    assertNear(world.invoiced, job:getPrice() * TheContractorYardAnimals.LATE_PAY_SHARE, 0.01)
    assertEquals(world.reputation, -TheContractorYardAnimals.LATE_REPUTATION)
    assertEquals(tc.Relationships:getScore(1, 1), -TheContractorYardAnimals.LATE_RELATIONSHIP)
    assertEquals(tc.Goodwill.earned, 0)
    assertEquals(world.eventsRolled, 0)
    assertEquals(world.messages[1].kind, TheContractorYardAnimals.LATE_KIND)
    assertEquals(world.messages[1].payload.farmerId, 1)
    world:tick()
    world:tick()
    assertEquals(#world.collected, 1, "the farmer fetches it, once")
end)

test("the deadline with the trailer just back: done in full; with nothing sold: an ordinary miss", function()
    local world, tc, job, trailer = setupDeadline()
    world:sell(trailer)
    tc.Jobs:missJob(job)
    assertEquals(job.state, TheContractorJob.STATE.COMPLETED)
    assertNear(world.invoiced, job:getPrice(), 0.01)
    assertTrue(world.reputation > 0 and tc.Relationships:getScore(1, 1) > 0)
    assertEquals(#world.messages, 0)

    world, tc, job, trailer = setupDeadline()
    tc.Jobs:missJob(job)
    assertEquals(job.state, TheContractorJob.STATE.MISSED)
    assertEquals(world.invoiced, nil)
    assertTrue(world.reputation < 0)
    world:tick()
    assertEquals(world.collected[1], trailer.id, "animals and all")
end)

test("a reset from the map: loaded again if they weren't sold, left empty if they were", function()
    local world, tc = setup()
    tc.YardAnimals.forcedFarmerId = 1
    local job = world:makeOffer()
    local trailer = world:takeOn(job)
    local copy = world:addTrailer(900, 900)
    tc.YardAnimals:remapVehicle(trailer.id, copy.id)
    world:tick()
    assertEquals(job.yardAnimals.trailerVehicleId, copy.id)
    assertEquals(copy.clusters[1].count, 13)
    world:sell(copy)
    assertTrue(job.yardAnimals.sold)
    local again = world:addTrailer(900, 900)
    tc.YardAnimals:remapVehicle(copy.id, again.id)
    world:tick()
    assertEquals(#again.clusters, 0)
end)

test("the save and the stream; a trailer lost with the save is sent for again, or let go once they're sold", function()
    local world, tc = setup()
    tc.YardAnimals.forcedFarmerId = 1
    world.yardRoom = false
    local job = world:makeOffer()
    local trailer = world:takeOn(job)
    job.yardAnimals.sold = true
    local xmlFile = {}
    TheContractorYardAnimals.saveToXML(xmlFile, "job", job.yardAnimals)
    local loaded = TheContractorYardAnimals.loadFromXML(xmlFile, "job")
    for _, name in ipairs({ "farmerId", "yardFarmlandId", "machineId", "subTypeName", "count", "age", "reason", "x", "z",
        "rotY", "fieldId", "dealerX", "dealerZ", "sold", "stocked", "trailerUniqueId" }) do
        assertEquals(loaded[name], job.yardAnimals[name], name)
    end
    assertTrue(not loaded.late)
    assertEquals(TheContractorYardAnimals.loadFromXML({}, "job"), nil)

    local stream = world:newStream()
    TheContractorYardAnimals.writeStream(stream, job.yardAnimals)
    TheContractorYardAnimals.writeStream(stream, nil)
    local copy = TheContractorYardAnimals.readStream(stream)
    assertEquals(copy.trailerVehicleId, trailer.id)
    assertEquals(copy.fieldId, job.yardAnimals.fieldId)
    assertTrue(copy.sold)
    assertEquals(copy.stocked, nil, "the server's own")
    assertEquals(TheContractorYardAnimals.readStream(stream), nil)

    TCVehicleIds.getObjectId = function() return nil end
    tc.YardAnimals:resolveSavedVehicles()
    assertEquals(#world.queued, 1, "sold: nothing to send for")
    assertEquals(TheContractorYardAnimals.getCompletion(job), 1)
    job.yardAnimals.sold, job.yardAnimals.trailerGone = false, nil
    tc.YardAnimals:resolveSavedVehicles()
    assertEquals(#world.queued, 2)
end)

test("a client: the trailer's out, then sold", function()
    local world, tc = setup()
    tc.YardAnimals.forcedFarmerId = 1
    local job = world:makeOffer()
    tc.YardAnimals:applyState(1, job.id, { trailerVehicleId = 77, count = 9, x = 1, z = 2, rotY = 3, sold = false })
    assertEquals(job.yardAnimals.trailerVehicleId, 77)
    assertEquals(job.yardAnimals.count, 9)
    assertEquals(job.yardAnimals.x, 1)
    tc.YardAnimals:applyState(1, job.id, { trailerVehicleId = 77, count = 9, x = 1, z = 2, rotY = 3, sold = true })
    assertTrue(job.yardAnimals.sold)
end)

test("vanilla's animal menus never get a job's trailer, and still get anyone else's", function()
    local world, tc = setup()
    local other = world:addTrailer(0, 0)
    world:enter(world.dealer, other)
    assertEquals(world.dealer.loadingVehicle, other)
    assertTrue(LivestockTrailerActivatable.getIsActivatable({ livestockTrailer = other }))
    world:enter(world.dealer, other, false)

    tc.YardAnimals.forcedFarmerId = 1
    local trailer = world:takeOn(world:makeOffer())
    world:enter(world.dealer, trailer)
    assertEquals(world.dealer.loadingVehicle, nil)
    assertTrue(not LivestockTrailerActivatable.getIsActivatable({ livestockTrailer = trailer }))
    -- In it before we knew whose it was (a load).
    world.dealer:setLoadingTrailer(trailer)
    TCAnimalDealers.update(TCAnimalDealers.CHECK_MS)
    assertEquals(world.dealer.loadingVehicle, nil)
end)
