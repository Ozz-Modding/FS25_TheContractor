-- The world the lease tests share (test_landLeases.lua, 259, and
-- test_landlords.lua, 260, and test_landLettings.lua, 261), as a function
-- making a fresh one. The real LandLeases, LandLettings, Farmers, Jobs, Relationships and Settings with the real event
-- and vanilla hooks; the map, money and inbox are faked, the message centre
-- delivering at once as vanilla's publish does.

-- The farmland leased unless a test names another.
local LEASED = 2

local function makeEventClass()
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
end

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, FIELD_BUY = "fieldBuy", register = function(name) return name end }
    Environment = { PERIODS_IN_YEAR = 12 }
    Enterable = {}
    TCJobConsequences = { writeReports = function() end, readReports = function() return {} end }
    TheContractorJobGeneration = { JOB_TYPES = { plow = {} }, getOperationSkill = function() return nil end }
    makeEventClass()

    -- Vanilla's message centre: publish runs every subscriber there and then.
    MessageType = { PERIOD_CHANGED = 1, FARMLAND_OWNER_CHANGED = 2, FARM_PROPERTY_CHANGED = 3, HOUR_CHANGED = 4,
        DAY_CHANGED = 5 }
    world.subscribers = {}
    g_messageCenter = {
        subscribe = function(_, messageType, func, target)
            table.insert(world.subscribers, { messageType = messageType, func = func, target = target })
        end,
        unsubscribe = function() end,
        publish = function(_, messageType, ...)
            for _, subscriber in ipairs(world.subscribers) do
                if subscriber.messageType == messageType then
                    subscriber.func(subscriber.target, ...)
                end
            end
        end,
    }

    -- The vanilla classes the hooks go round.
    world.soldFarmlands = {}
    FarmlandStateEvent = { run = function(event) table.insert(world.soldFarmlands, event.id) end }
    Farm = {
        getEquity = function(farm)
            local equity = 0
            for id, farmland in pairs(world.farmlands) do
                if world.owners[id] == farm.farmId then
                    equity = equity + farmland.price
                end
            end
            return equity
        end,
    }
    FarmlandManager.getIsOwnedByFarmAlongLine = function() return true end
    Landscaping = { isModificationAreaOnOwnedLand = function() return true end }
    AccessHandler.canFarmAccessLand = function() return true end

    world:load("src/util/TCWorkerAppearance.lua")
    world:load("src/business/Job.lua")
    world:load("src/business/Jobs.lua")
    world:load("src/business/FarmerSplit.lua")
    world:load("src/business/Farmers.lua")
    world:load("src/business/FarmerFleet.lua")
    TheContractorFarmerFleet.ensureAll = function() return 0 end
    world.texts.ui_on, world.texts.ui_off = "On", "Off"
    world:load("src/business/Settings.lua")
    world:load("src/business/LandLeases.lua")
    world:load("src/events/TCLandLeaseEvent.lua")
    world:load("src/business/LandLettings.lua")
    world:load("src/events/TCLandLettingEvent.lua")
    world:load("src/util/TCLandLeaseHooks.lua")

    -- Farmlands 1 to 6 in a row, 100 m wide, each with a field of its number;
    -- farmland 3 has field 7 too. Worth 120000 each, and 2.4 acres of field a
    -- farmland, so a rent of 200 a month at the setting's 1000 an acre.
    world.owners, world.farmlands, world.fields = {}, {}, {}
    local farmlandHectares = 2.4 / 2.471
    local function addField(fieldId, farmlandId, areaHa)
        table.insert(world.fields, {
            areaHa = areaHa,
            getId = function() return fieldId end,
            getFarmland = function() return { getId = function() return farmlandId end } end,
            getAreaHa = function(self) return self.areaHa end,
            getCenterOfFieldWorldPosition = function() return farmlandId * 100 + 50, 0 end,
        })
    end
    for id = 1, 6 do
        world.farmlands[id] = { id = id, price = 120000, areaInHa = 5 }
        addField(id, id, id == 3 and farmlandHectares / 2 or farmlandHectares)
    end
    addField(7, 3, farmlandHectares / 2)
    g_fieldManager = { getFields = function() return world.fields end }
    g_farmlandManager = {
        getFarmlandOwner = function(_, id) return world.owners[id] or 0 end,
        getFarmlandById = function(_, id) return world.farmlands[id] end,
        getFarmlandIdAtWorldPosition = function(_, x) return math.floor(x / 100) end,
        setLandOwnership = function(_, id, farmId, loadFromSavegame)
            world.owners[id] = farmId
            g_messageCenter:publish(MessageType.FARMLAND_OWNER_CHANGED, id, farmId, loadFromSavegame == true)
            return true
        end,
    }
    world.isMissionRunning = false
    -- 261: what a farm's put on its land ({ [farmlandId] = farmId }).
    world.placeablesOn = {}
    g_currentMission.placeableSystem = { placeables = {}, getArePlaceablesOnFarmland = function(_, farmId, farmlandId)
        return world.placeablesOn[farmlandId] == farmId
    end }
    g_missionManager = { getIsMissionRunningOnFarmland = function() return world.isMissionRunning end }

    world.balances = { [1] = 50000, [2] = 50000 }
    world.farmObjects = {}
    for farmId = 1, 2 do
        world.farmObjects[farmId] = {
            farmId = farmId, name = "Farm " .. farmId, loanUpdates = 0,
            getBalance = function() return world.balances[farmId] end,
            updateMaxLoan = function(self) self.loanUpdates = self.loanUpdates + 1 end,
        }
    end
    g_farmManager = { getFarmById = function(_, farmId) return world.farmObjects[farmId] end }

    -- Everything paid: { farmId, amount, type }.
    world.payments = {}
    g_currentMission.addMoney = function(_, amount, farmId, moneyType)
        world.balances[farmId] = world.balances[farmId] + amount
        table.insert(world.payments, { farmId = farmId, amount = -amount, type = moneyType })
    end
    g_currentMission.environment = { currentPeriod = 1, currentYear = 1, currentDay = 1, currentMonotonicDay = 1,
        currentDayInPeriod = 1, daysPerPeriod = 1, plannedDaysPerPeriod = 1 }
    world.period = 10
    TCCalendar.getPeriodIndex = function() return world.period end
    TCCalendar.getMonotonicDay = function(periodIndex) return periodIndex end

    -- Broadcasts, in order.
    world.events = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.events, event) end }
    TCFarmerLandEvent = { new = function(farmer) return { landOf = farmer.id } end }
    TCRelationshipChangedEvent = { new = function() return { relationship = true } end }
    TCFarmersEvent = { new = function() return { farmers = true } end }

    local tc = g_currentMission.TheContractor
    tc.Company = { hasCompany = function(_, farmId) return farmId <= 2 and not world.noCompany end }
    tc.Settings = TheContractorSettings.new()
    -- The tests work their rents out at 1000 an acre, whatever the default is.
    tc.Settings:set("landRentPerAcre", 1000)
    tc.Finances = { recordOverheads = function(_, farmId, amount)
        world.recorded = (world.recorded or 0) + amount
    end }
    world.buildingsOn, world.yardOn = nil, nil
    tc.Yards = {
        getYards = function() return {} end,
        getYard = function(_, id) return world.yardOn == id and {} or nil end,
        hasBuildings = function(_, id) return world.buildingsOn == id end,
    }
    world.notices = 0
    tc.Notices = { publish = function() world.notices = world.notices + 1 end }
    world.nextMessageId = 1
    tc.Inbox = {
        messagesById = {},
        kinds = {},
        registerMessageKind = function(self, kind, definition) self.kinds[kind] = definition end,
        postMessage = function(self, farmId, kind, titleKey, bodyKey, args, actions, payload, days)
            self.messagesById[world.nextMessageId] = { id = world.nextMessageId, farmId = farmId, kind = kind,
                titleKey = titleKey, bodyKey = bodyKey, args = args, actions = actions or {}, payload = payload,
                days = days }
            world.nextMessageId = world.nextMessageId + 1
            return world.nextMessageId - 1
        end,
        getMessages = function(self, farmId)
            local list = {}
            for _, message in pairs(self.messagesById) do
                if message.farmId == farmId then
                    table.insert(list, message)
                end
            end
            return list
        end,
        removeMessage = function(self, id)
            if id ~= nil then
                self.messagesById[id] = nil
            end
        end,
    }
    world:addRelationships()

    -- Jobs: the real field checks, with what ends a job recorded.
    tc.Jobs = TheContractorJobs.new()
    world.ended = {}
    tc.Jobs.transitionJobState = function(_, _, jobId, state, _, reason)
        table.insert(world.ended, { jobId = jobId, state = state, reason = reason })
    end
    g_messageCenter:subscribe(MessageType.FARMLAND_OWNER_CHANGED, tc.Jobs.onFarmlandOwnerChanged, tc.Jobs)

    -- The official (#1); Ann (#2) with farmlands 1 to 3; Bob (#3) with 4, 5
    -- and room for more than Ann. Farmland 6 is nobody's.
    local farmers = TheContractorFarmers.new()
    tc.Farmers = farmers
    local function addPerson(id, name, farmlandIds, targetAcres, isOfficial)
        farmers.people[id] = { id = id, name = name, gender = "female", isOfficial = isOfficial == true,
            farmlandIds = farmlandIds, targetAcres = targetAcres }
    end
    addPerson(1, "Official", {}, 0, true)
    addPerson(2, "Ann", { 1, 2, 3 }, 1)
    addPerson(3, "Bob", { 4, 5 }, 1000)
    farmers.officialId = 1
    farmers.nextId = 4
    farmers.isSetUp = true
    farmers:startListening()
    TheContractorFarmerFleet.onMonthPassed = function() end

    tc.LandLeases = TheContractorLandLeases.new()
    tc.LandLeases:registerMessageKinds(tc.Inbox)
    tc.LandLeases:startListening()
    world.leases = tc.LandLeases
    tc.LandLettings = TheContractorLandLettings.new()
    tc.LandLettings:registerMessageKinds(tc.Inbox)
    tc.LandLettings:startListening()
    world.lettings = tc.LandLettings

    function world:holderId(farmlandId)
        local holder = farmers:getHolder(farmlandId)
        return holder ~= nil and holder.id or nil
    end
    function world:lease(years, farmlandId)
        local problem = self.leases:handleRequest(1, "lease", farmlandId or LEASED, years or 1)
        assertEquals(problem, nil, "leasing")
        return self.leases:getLease(farmlandId or LEASED)
    end
    function world:monthsPass(months)
        self.period = self.period + months
        g_messageCenter:publish(MessageType.PERIOD_CHANGED)
    end
    function world:paid(moneyType)
        local total, count = 0, 0
        for _, payment in ipairs(self.payments) do
            if payment.type == moneyType then
                total, count = total + payment.amount, count + 1
            end
        end
        return total, count
    end
    function world:addJob(id, fieldId, state)
        local job = TheContractorJob.new(id, 2, "plow", fieldId, 1, 1, 1, 1000)
        job.state = state
        tc.Jobs.jobsByFarm[2] = tc.Jobs.jobsByFarm[2] or {}
        tc.Jobs.jobsByFarm[2][id] = job
        return job
    end
    return world
end

return setup
