-- TheContractorLendRequests (227) on the real random events framework (068),
-- with Theft's busy checks (069), FarmerFleet's roles (121) and
-- Relationships' bands (113): what a farmer may ask for and who asks, the
-- request's answers, the loan and its return, and save/load.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    world.texts.ui_on = "On"
    world.texts.ui_off = "Off"
    for month = 1, 12 do
        world.texts["ui_month" .. month] = "Month " .. month
    end
    Environment = { PERIODS_IN_YEAR = 12 }
    g_currentMission.environment = {
        currentYear = 1,
        currentPeriod = 6,
        currentDayInPeriod = 1,
        daysPerPeriod = 10,
        plannedDaysPerPeriod = 10,
        currentMonotonicDay = 1,
    }
    g_farmManager.getFarmById = function(_, farmId)
        return { farmId = farmId }
    end

    VehiclePropertyState = { OWNED = 2, LEASED = 3, MISSION = 4 }
    Vehicle.getCanBeSold = function() return true end
    Vehicle.getIsInUse = function() return false end
    TheContractorJob = { STATE = { ALLOCATED = "allocated", IN_PROGRESS = "in_progress" } }

    world.hidden, world.returned, world.messages, world.unhitched = {}, {}, {}, {}
    world.cooldown, world.jobs, world.categories, world.earned, world.adjusted = {}, {}, {}, {}, {}
    world.weights, world.contract = {}, {}

    TCEquipmentVisibility = {
        isHidden = function(vehicleId) return world.hidden[vehicleId] == true end,
        setVisibleEverywhere = function(vehicleIds, isVisible)
            for _, vehicleId in ipairs(vehicleIds) do
                world.hidden[vehicleId] = not isVisible or nil
            end
        end,
    }
    TCVehicleLock = {
        isLocked = function() return false end,
        refresh = function() end,
    }
    TCJobSiteSetup = {
        unhitchVehicles = function(vehicleIds)
            for _, vehicleId in ipairs(vehicleIds) do
                local vehicle = NetworkUtil.getObject(vehicleId)
                if vehicle.attacher ~= nil then
                    for i, implement in ipairs(vehicle.attacher.implements) do
                        if implement.object == vehicle then
                            table.remove(vehicle.attacher.implements, i)
                            break
                        end
                    end
                    vehicle.attacher = nil
                end
                table.insert(world.unhitched, vehicleId)
            end
        end,
    }
    TCEquipmentClass = {
        getCategory = function(vehicle) return world.categories[vehicle.id] end,
    }
    TCBallast = { isWeight = function(vehicle) return world.weights[vehicle.id] == true end }
    TheContractorRepairContracts = {
        isContractVehicle = function(vehicle) return world.contract[vehicle.id] == true end,
    }
    TheContractorCourtesyVehicle = {
        isLentToFarm = function(vehicle) return vehicle.propertyState == VehiclePropertyState.MISSION end,
    }
    TCJobSupplies = {
        getDieselConsumer = function(vehicle)
            return vehicle.spec_motorized ~= nil and vehicle.spec_motorized.consumers[1] or nil
        end,
    }
    TCVehicleIds = {
        getObjectId = function(uniqueId)
            for id, object in pairs(world.objects) do
                if object.uniqueId == uniqueId and not object.isDeleted then
                    return id
                end
            end
            return nil
        end,
    }
    TheContractorDrivers = {
        isVehicleDriven = function(vehicle) return vehicle:getIsAIActive() end,
    }
    TheContractorGoodwill = { EARN_BANDS = { good = true, excellent = true } }

    world:load("src/util/TCCalendar.lua")
    world:load("src/util/TCConsole.lua")
    world:load("src/business/Settings.lua")
    world:load("src/business/RandomEvents.lua")
    world:load("src/util/TCProDogLife.lua")
    world:load("src/util/TCDoghouse.lua")
    world:load("src/business/Theft.lua")
    world:load("src/business/Relationships.lua")
    world:load("src/business/FarmerFleet.lua")
    world:load("src/business/LendRequests.lua")

    TCRandomEventIncidentEvent = {
        new = function(incident, isClosed) return { incident = incident, isClosed = isClosed } end,
    }

    local tc = g_currentMission.TheContractor
    tc.Settings = TheContractorSettings.new()
    tc.Company = { companyNames = { [1] = "Test Contracting" } }
    tc.Jobs = { getAllJobs = function() return world.jobs end }
    tc.Cooldown = {
        isVehicleInCooldown = function(_, vehicleId) return world.cooldown[vehicleId] == true end,
    }
    tc.Parking = {
        isPending = function() return false end,
        returnHiddenVehicles = function(_, farmId, vehicleIds)
            for _, vehicleId in ipairs(vehicleIds) do
                assertTrue(world.hidden[vehicleId], "only a hidden vehicle goes to the parking queue")
                table.insert(world.returned, vehicleId)
            end
        end,
    }
    tc.Drivers = { hasDriver = function() return false end }

    -- Farmers: id -> { id, name, isOfficial, machines }, and each one's score.
    world.farmers, world.scores = {}, {}
    tc.Farmers = {
        getPerson = function(_, id) return world.farmers[id] end,
        getFarmers = function()
            local result = {}
            for _, farmer in pairs(world.farmers) do
                if not farmer.isOfficial then
                    table.insert(result, farmer)
                end
            end
            table.sort(result, function(a, b) return a.id < b.id end)
            return result
        end,
    }
    tc.Relationships = {
        getScore = function(_, farmId, farmerId) return world.scores[farmerId] or 0 end,
        adjust = function(_, farmId, farmerId, delta, reason)
            table.insert(world.adjusted, { farmerId = farmerId, delta = delta, reason = reason })
        end,
    }
    tc.Goodwill = {
        earn = function(_, farmId, farmer, amount, reason)
            table.insert(world.earned, { farmerId = farmer.id, amount = amount, reason = reason })
        end,
    }

    world.kinds = {}
    tc.Inbox = {
        registerMessageKind = function(_, kind, definition) world.kinds[kind] = definition end,
        postMessage = function(_, farmId, kind, titleKey, bodyKey, args, actions, payload)
            local message = { id = #world.messages + 1, farmId = farmId, kind = kind, titleKey = titleKey,
                bodyKey = bodyKey, args = args, actions = actions, payload = payload }
            table.insert(world.messages, message)
            return message.id
        end,
        removeMessage = function(_, messageId) world.messages[messageId].removed = true end,
    }
    tc.RandomEvents = TheContractorRandomEvents.new()
    tc.Theft = TheContractorTheft.new()
    tc.Theft:register(tc.RandomEvents, tc.Inbox)
    tc.LendRequests = TheContractorLendRequests.new()
    tc.LendRequests:register(tc.RandomEvents, tc.Inbox)

    -- def: { name, farmId, specs = { "spec_plow", ... }, category, drivable,
    --        propertyState, controlled, diesel (litres) }
    function world:addMachine(def)
        local vehicle = self:addVehicle({ name = def.name, farmId = def.farmId,
            dieselUsagePerHour = def.diesel ~= nil and 10 or nil, dieselCapacity = def.diesel })
        for _, spec in ipairs(def.specs or {}) do
            vehicle[spec] = {}
        end
        vehicle.spec_drivable = def.drivable and {} or nil
        vehicle.propertyState = def.propertyState or VehiclePropertyState.OWNED
        vehicle.uniqueId = "unique" .. vehicle.id
        vehicle.controlled = def.controlled
        vehicle.implements = {}
        world.categories[vehicle.id] = def.category
        function vehicle:getUniqueId() return self.uniqueId end
        function vehicle:getIsControlled() return self.controlled == true end
        function vehicle:getAttachedImplements() return self.implements end
        function vehicle:getAttacherVehicle() return self.attacher end
        return vehicle
    end

    function world:hitch(vehicle, implement)
        table.insert(vehicle.implements, { object = implement })
        implement.attacher = vehicle
    end

    -- roles: the fleet's roles. score: the farm's relationship with them.
    function world:addFarmer(id, score, roles, isOfficial)
        local machines = {}
        for i, role in ipairs(roles or {}) do
            table.insert(machines, { id = i, role = role })
        end
        self.farmers[id] = { id = id, name = "Farmer " .. id, isOfficial = isOfficial, machines = machines }
        self.scores[id] = score
        return self.farmers[id]
    end

    function world:nextDay()
        local environment = g_currentMission.environment
        environment.currentMonotonicDay = environment.currentMonotonicDay + 1
        tc.RandomEvents:advanceDueIncidents()
    end

    function world:runUntilClosed()
        for _ = 1, 60 do
            if next(tc.RandomEvents.incidents) == nil then
                return
            end
            self:nextDay()
        end
        error("incident never closed")
    end

    -- The request's answer, as the inbox gives it (then takes it down).
    function world:answer(messageId, actionKey)
        local message = self.messages[messageId]
        self.kinds[message.kind].onAction(message.farmId, message, actionKey)
        message.removed = true
    end

    return world, tc
end

local function eligibleNames(tc, anyMonth)
    local names = {}
    for _, entry in ipairs(tc.LendRequests:getEligibleVehicles(1, anyMonth)) do
        table.insert(names, entry.vehicle.name)
    end
    table.sort(names)
    return table.concat(names, ",")
end

test("only the farm's own free machines of a kind a farmer wants can be asked for", function()
    local world, tc = setup()
    world:addMachine({ name = "plough", specs = { "spec_plow" } })
    world:addMachine({ name = "leased", specs = { "spec_plow" }, propertyState = VehiclePropertyState.LEASED })
    world:addMachine({ name = "borrowed", specs = { "spec_plow" }, propertyState = VehiclePropertyState.MISSION })
    world:addMachine({ name = "neighbours", specs = { "spec_plow" }, farmId = 2 })
    world:addMachine({ name = "mediumTractor", drivable = true, category = "TRACTORSM" })
    world:addMachine({ name = "largeTractor", drivable = true, category = "TRACTORSL", diesel = 400 })
    world:addMachine({ name = "drill", specs = { "spec_sprayer", "spec_sowingMachine" } })
    world:addMachine({ name = "cultivatorRoller", specs = { "spec_roller", "spec_cultivator" } })
    world.cooldown[world:addMachine({ name = "cooldown", specs = { "spec_plow" } }).id] = true
    world.weights[world:addMachine({ name = "weight", specs = { "spec_plow" } }).id] = true
    world.contract[world:addMachine({ name = "customers", specs = { "spec_plow" } }).id] = true
    local onJob = world:addMachine({ name = "onJob", specs = { "spec_baler" } })
    world.jobs = { { state = "in_progress", getAllEquipmentIds = function() return { onJob.id } end } }

    -- Hitched: free behind an idle tractor, not behind a driven one.
    local idle = world:addMachine({ name = "idleTractor", drivable = true, category = "TRACTORSM" })
    local idlePlough = world:addMachine({ name = "hitchedPlough", specs = { "spec_plow" } })
    world:hitch(idle, idlePlough)
    local driven = world:addMachine({ name = "drivenTractor", drivable = true, category = "TRACTORSM",
        controlled = true })
    world:hitch(driven, world:addMachine({ name = "drivenPlough", specs = { "spec_plow" } }))

    assertEquals(eligibleNames(tc, true), "hitchedPlough,idleTractor,largeTractor,mediumTractor,plough", "eligible")
end)

test("a request asks for what suits the month, from a farmer on good terms who has none", function()
    local world, tc = setup()
    local ROLE = TheContractorFarmerFleet.ROLE
    world:addMachine({ name = "plough", specs = { "spec_plow" } })
    world:addMachine({ name = "sprayer", specs = { "spec_sprayer" } })
    world:addFarmer(1, 30, { ROLE.PLOUGH })
    world:addFarmer(2, 60, { ROLE.CULTIVATOR })
    world:addFarmer(3, 0, {})
    world:addFarmer(4, 80, {}, true)

    local function pairs_(candidates)
        local names = {}
        for _, candidate in ipairs(candidates) do
            table.insert(names, candidate.farmer.id .. ":" .. candidate.vehicle.name)
        end
        table.sort(names)
        return table.concat(names, ",")
    end

    -- August: ploughing time, not spraying time. Farmer 1 has a plough of
    -- their own, 3 is only neutral, 4 is the official.
    g_currentMission.environment.currentPeriod = 6
    assertEquals(pairs_(tc.LendRequests:getCandidates(1)), "2:plough", "August")
    assertEquals(tc.LendRequests:getRatePerPeriod(1), TheContractorLendRequests.RATE_PER_PERIOD, "something to ask")

    -- March: spraying, which no farmer has.
    g_currentMission.environment.currentPeriod = 1
    assertEquals(pairs_(tc.LendRequests:getCandidates(1)), "1:sprayer,2:sprayer", "March")

    -- December: nothing.
    g_currentMission.environment.currentPeriod = 10
    assertEquals(#tc.LendRequests:getCandidates(1), 0, "December")
    assertEquals(tc.LendRequests:getRatePerPeriod(1), 0, "nothing to ask for")
end)

test("a tractor of any size is asked for by farmers who have one already", function()
    local world, tc = setup()
    local ROLE = TheContractorFarmerFleet.ROLE
    world:addFarmer(1, 30, { ROLE.SMALL_TRACTOR, ROLE.MEDIUM_TRACTOR, ROLE.LARGE_TRACTOR })
    world:addMachine({ name = "Medium tractor", drivable = true, category = "TRACTORSM" })
    g_currentMission.environment.currentPeriod = 6
    local candidates = tc.LendRequests:getCandidates(1)
    assertEquals(#candidates, 1, "asked for")
    assertEquals(candidates[1].kind.key, "mediumTractor", "the tractor")
    -- Not in winter.
    g_currentMission.environment.currentPeriod = 10
    assertEquals(#tc.LendRequests:getCandidates(1), 0, "December")
end)

test("lent: hidden and locked out, then back through parking with fuel used and the farmer's thanks", function()
    local world, tc = setup()
    world:addFarmer(2, 60, {})
    local tractor = world:addMachine({ name = "Big tractor", drivable = true, category = "TRACTORSL", diesel = 400 })
    g_currentMission.environment.currentPeriod = 7

    local incident = tc.RandomEvents:triggerEvent(1, TheContractorLendRequests.EVENT_TYPE)
    assertEquals(incident.stage, TheContractorLendRequests.STAGE.UNANSWERED, "waiting for an answer")
    assertEquals(incident.data.vehicleId, tractor.id, "the tractor")
    assertEquals(incident.data.farmerId, 2, "the farmer")
    local request = world.messages[1]
    assertEquals(request.bodyKey, "tc_lendRequest_askBody", "the request")
    assertEquals(request.payload.farmerId, 2, "from the farmer")
    assertEquals(#request.actions, 2, "Lend and Decline")
    assertTrue(not tc.LendRequests:isLentOut(tractor.id), "free while it's asked for")
    -- Not asked for twice.
    assertEquals(#tc.LendRequests:getEligibleVehicles(1, true), 0, "asked for already")

    world:answer(request.id, TheContractorLendRequests.ACTION.LEND)
    assertEquals(incident.stage, TheContractorLendRequests.STAGE.BACK, "lent")
    assertTrue(incident.nextStageDay > 1, "back on a day to come")
    assertTrue(world.hidden[tractor.id], "hidden")
    assertTrue(tc.LendRequests:isLentOut(tractor.id), "lent out")
    assertTrue(tc.LendRequests:getLentVehicleIds()[tractor.id], "locked")
    assertTrue(not tc.LendRequests:isLendable(1, tractor), "not lendable twice")
    assertEquals(world.messages[2].bodyKey, "tc_lendRequest_lentBody", "lent message")
    -- Its return date, worked out live from the incident.
    local args = world.kinds.lendRequest.getArgs(world.messages[2])
    assertEquals(args[1], "Farmer 2", "farmer")
    assertEquals(args[2], "Big tractor", "machine")
    assertEquals(args[3], TCCalendar.formatDay(incident.nextStageDay), "return date")
    assertEquals(#world.earned, 0, "no thanks till it's back")

    world:runUntilClosed()
    assertEquals(world.returned[1], tractor.id, "back through the parking queue")
    assertTrue(not tc.LendRequests:isLentOut(tractor.id), "not lent any more")
    local level = tractor.fillUnits[1].level
    assertTrue(level >= 400 * 0.5 - 0.01 and level <= 400 * 0.8 + 0.01, "20-50% of its fuel used: " .. level)
    assertEquals(world.earned[1].amount, TheContractorLendRequests.LEND_GOODWILL, "goodwill")
    assertEquals(world.adjusted[1].delta, TheContractorLendRequests.LEND_RELATIONSHIP, "relationship")
    assertEquals(world.messages[3].bodyKey, "tc_lendRequest_returnedBody", "returned message")
end)

test("an implement comes back as it went", function()
    local world, tc = setup()
    world:addFarmer(2, 60, {})
    local tractor = world:addMachine({ name = "Tractor", drivable = true, category = "TRACTORSM" })
    local plough = world:addMachine({ name = "Plough", specs = { "spec_plow" } })
    world:hitch(tractor, plough)

    tc.RandomEvents:triggerEvent(1, TheContractorLendRequests.EVENT_TYPE)
    world:answer(1, TheContractorLendRequests.ACTION.LEND)
    assertEquals(plough.attacher, nil, "unhitched")
    assertEquals(#tractor.implements, 0, "the tractor stays")
    assertTrue(not world.hidden[tractor.id], "the tractor isn't hidden")
    assertTrue(world.hidden[plough.id], "the plough is")
    world:runUntilClosed()
    assertEquals(world.returned[1], plough.id, "back")
end)

test("declining or leaving it costs nothing", function()
    local world, tc = setup()
    world:addFarmer(2, 60, {})
    local plough = world:addMachine({ name = "Plough", specs = { "spec_plow" } })

    local incident = tc.RandomEvents:triggerEvent(1, TheContractorLendRequests.EVENT_TYPE)
    world:answer(1, TheContractorLendRequests.ACTION.DECLINE)
    assertEquals(tc.RandomEvents:getIncident(incident.id), nil, "over")
    assertTrue(not world.hidden[plough.id], "not lent")
    assertEquals(#world.adjusted + #world.earned, 0, "no change")

    incident = tc.RandomEvents:triggerEvent(1, TheContractorLendRequests.EVENT_TYPE)
    local messageId = incident.data.messageId
    world:runUntilClosed()
    assertTrue(world.messages[messageId].removed, "the request taken down")
    assertTrue(not world.hidden[plough.id], "not lent")
    assertEquals(#world.adjusted + #world.earned, 0, "no change")
end)

test("a machine no longer free when Lend is pressed stays home", function()
    local world, tc = setup()
    world:addFarmer(2, 60, {})
    local plough = world:addMachine({ name = "Plough", specs = { "spec_plow" } })

    local incident = tc.RandomEvents:triggerEvent(1, TheContractorLendRequests.EVENT_TYPE)
    world.cooldown[plough.id] = true
    world:answer(1, TheContractorLendRequests.ACTION.LEND)
    assertEquals(tc.RandomEvents:getIncident(incident.id), nil, "over")
    assertEquals(world.messages[2].bodyKey, "tc_lendRequest_notFreeBody", "told why")
    assertTrue(not world.hidden[plough.id], "not lent")
end)

test("the console names the farmer, whatever the month or band", function()
    local world, tc = setup()
    world:addFarmer(3, 0, {})
    world:addMachine({ name = "Sprayer", specs = { "spec_sprayer" } })
    g_currentMission.environment.currentPeriod = 10

    local definition = tc.RandomEvents:getEventType(TheContractorLendRequests.EVENT_TYPE)
    assertEquals(definition.console.prepareTrigger(1, { "Nobody" }) ~= nil, true, "an unknown farmer")
    definition.console.clearTrigger()
    assertEquals(definition.console.prepareTrigger(1, { "3" }), nil, "by id")
    local incident = tc.RandomEvents:triggerEvent(1, TheContractorLendRequests.EVENT_TYPE)
    definition.console.clearTrigger()
    assertEquals(incident.data.farmerId, 3, "that farmer")
    assertEquals(tc.LendRequests.forcedFarmerId, nil, "cleared")
end)

test("after a reload a lent machine is found by its uniqueId and hidden again", function()
    local world, tc = setup()
    world:addFarmer(2, 60, {})
    local plough = world:addMachine({ name = "Plough", specs = { "spec_plow" } })
    local incident = tc.RandomEvents:triggerEvent(1, TheContractorLendRequests.EVENT_TYPE)
    world:answer(1, TheContractorLendRequests.ACTION.LEND)

    local xmlFile = {}
    tc.RandomEvents:saveToXmlFile(xmlFile)

    world.hidden = {}
    world.objects[plough.id] = nil
    world:register(plough)
    local randomEvents = TheContractorRandomEvents.new()
    local lendRequests = TheContractorLendRequests.new()
    lendRequests:register(randomEvents, tc.Inbox)
    randomEvents:loadFromXMLFile(xmlFile)
    tc.RandomEvents, tc.LendRequests = randomEvents, lendRequests

    lendRequests:resolveSavedVehicles()
    assertEquals(randomEvents:getIncident(incident.id).data.vehicleId, plough.id, "new object id")
    assertTrue(world.hidden[plough.id], "hidden again")
    assertTrue(lendRequests:isLentOut(plough.id), "still lent")

    world:runUntilClosed()
    assertEquals(world.returned[1], plough.id, "back as normal")
end)
