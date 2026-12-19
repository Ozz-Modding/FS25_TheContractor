-- 225: goodwill with each farmer, and borrowing their machines. The real
-- Goodwill, its event, Relationships (for the bands), Farmers (the
-- neighbour test) and FarmerFleet (machines and attachments), against
-- faked arrivals (100's queue), spots, vehicles and money.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    world.events = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.events, event) end }
    Environment = { PERIODS_IN_YEAR = 12 }
    g_currentMission.environment = { currentMonotonicDay = 10, daysPerPeriod = 1, plannedDaysPerPeriod = 1,
        currentYear = 1, currentPeriod = 1, currentDayInPeriod = 1 }
    world.money = {}
    g_currentMission.addMoney = function(_, amount, farmId, moneyType)
        table.insert(world.money, { amount = amount, farmId = farmId, moneyType = moneyType })
    end

    TheContractorRepairContracts = {
        rollSeed = function() return 1 end,
        isFavourJob = function(job) return job.favour == true end,
        clearCache = function() end,
        describeSpot = function() return "spot" end,
        deleteVehicle = function(vehicle)
            if vehicle ~= nil then
                vehicle.isDeleted = true
                table.insert(world.deleted, vehicle.name)
            end
        end,
    }
    TheContractorJobs = {
        hasNoConsequences = function(job) return job.noConsequences == true end,
        getQualityReputationFactor = function(quality) return quality / 100 end,
    }
    world.yardSpot = { x = 100, z = 200, rotY = 0 }
    TheContractorFieldBreakdowns = {
        getUsableYard = function(farmer) return farmer.yardFarmlandId end,
        pickYardSpot = function()
            if world.yardSpot == nil then
                return nil
            end
            return world.yardSpot.x, world.yardSpot.z, world.yardSpot.rotY
        end,
        pickSpot = function() return nil end,
    }
    TCSiteClearance = { isUsableField = function() return true end }
    TheContractorCourtesyVehicle = { isBusy = function(vehicle) return vehicle.busy == true end }
    TCJobSiteSetup = { unhitchVehicles = function() end }
    getWorldTranslation = function(node) return node.x, 0, node.z end

    world:load("src/business/Farmers.lua")
    world:load("src/business/FarmerFleet.lua")
    world:load("src/business/Goodwill.lua")
    world:load("src/events/TCGoodwillEvent.lua")
    world:load("src/util/TCVehicleIds.lua")
    -- The tank as world:addVehicle builds it (its Motorized consumer).
    TCJobSupplies = { getDieselConsumer = function(vehicle)
        local spec = vehicle.spec_motorized
        return spec ~= nil and spec.consumers[1] or nil
    end }
    local tc = g_currentMission.TheContractor
    local relationships = world:addRelationships()
    TCRelationshipChangedEvent = { new = function() return {} end }

    -- Farmer 2 (yard 20), with a combine and its header, a tractor, and
    -- the official.
    local farmer = { id = 2, name = "Tom", isOfficial = false, farmlandIds = { 21 }, yardFarmlandId = 20,
        machines = {
            { id = 1, role = "mediumTractor", xmlFilename = "medium.xml", seed = 1, hours = 100, fitted = {} },
            { id = 2, role = "combine", xmlFilename = "combine.xml", seed = 2, fitted = {} },
            { id = 3, role = "header", xmlFilename = "header.xml", attachedTo = 2, seed = 3, fitted = {} },
        } }
    local official = { id = 9, name = "The Official", isOfficial = true, farmlandIds = {} }
    tc.Farmers = {
        people = { [2] = farmer, [9] = official },
        getPerson = function(_, id) return id == 2 and farmer or id == 9 and official or nil end,
        getFarmers = function() return { farmer } end,
        hasGenerated = function() return true end,
    }
    world.land = { [21] = { id = 21, x = 0, z = 0, ownerFarmId = 0 } }
    TheContractorFarmers.getLand = function() return world.land end
    world.companies = { [1] = "Acme" }
    tc.Company = { companyNames = world.companies, hasCompany = function(_, farmId) return world.companies[farmId] ~= nil end }
    tc.Settings = { scaleCost = function(_, amount) return amount * 2 end }
    tc.Parking = { removeVehicles = function() end }
    world.messages = {}
    TheContractorInbox = { DISMISS_ACTION = { key = "dismiss", textKey = "tc_inbox_dismissButton" } }
    tc.Inbox = { postMessage = function(_, farmId, kind, titleKey, bodyKey, args, actions, payload)
        table.insert(world.messages, { farmId = farmId, kind = kind, titleKey = titleKey, payload = payload,
            actions = actions })
    end }
    world.arrivals = {}
    tc.RepairContracts = { arrivals = world.arrivals, removals = {},
        queueLoanArrival = function(_, farmId, jobId, person, machine, model, spot, attachment, owner)
            local entry = { farmId = farmId, farmerId = person.id, machineId = machine.id, x = spot.x, z = spot.z,
                rotY = spot.rotY, attachment = attachment, loanOwner = owner }
            table.insert(world.arrivals, entry)
            return entry
        end }
    world.deleted = {}
    local function item(xml, name)
        return { xmlFilename = xml, name = name, categoryName = "X" }
    end
    local items = { ["medium.xml"] = item("medium.xml", "Tractor"), ["combine.xml"] = item("combine.xml", "Combine"),
        ["header.xml"] = item("header.xml", "Header") }
    g_storeManager = { getItemByXMLFilename = function(_, xml) return items[xml] end }
    StoreItemUtil = { getSizeValues = function() return { width = 3, length = 6, height = 3 } end }
    TCParking = { DEFAULT_HEIGHT = 3 }

    tc.Goodwill = TheContractorGoodwill.new()

    -- A loaned machine as it comes out: diesel in its tank, an operating
    -- time, a uniqueId, at the spot.
    function world:addLoanVehicle(name, diesel)
        local vehicle = self:addVehicle({ name = name, dieselUsagePerHour = 10, dieselCapacity = 200,
            dieselLevel = diesel or 100 })
        vehicle.rootNode = { x = self.yardSpot.x, z = self.yardSpot.z }
        vehicle.operatingTime = 0
        function vehicle:getOperatingTime() return self.operatingTime end
        function vehicle:getUniqueId() return "unique-" .. name end
        function vehicle:getFullName() return name end
        table.insert(g_currentMission.vehicleSystem.vehicles, vehicle)
        return vehicle
    end

    return world, tc, tc.Goodwill, relationships, farmer
end

local function messageKeys(world)
    local keys = {}
    for _, message in ipairs(world.messages) do
        table.insert(keys, message.payload.messageKey)
    end
    return table.concat(keys, ",")
end

-- Borrows the combine for days, brings it out, and returns the loan and
-- its vehicle.
local function borrowCombine(world, tc, goodwill, days)
    assertEquals(goodwill:requestBorrow(1, 2, 2, days), nil)
    local loan = goodwill:getLoanForMachine(2, 2)
    local combine = world:addLoanVehicle("combine")
    local header = world:addLoanVehicle("header")
    -- Placed, it leaves 100's queue, as the real one's do.
    local entry = table.remove(world.arrivals)
    goodwill:onLoanArrived(entry, combine, header)
    return loan, combine, header
end

test("a loan's cost: its role's goodwill a day, a neighbour's quarter off, rounded up", function()
    setup()
    local G = TheContractorGoodwill
    assertEquals(G.getCost("combine", 3, false), 48)
    assertEquals(G.getCost("trailer", 1, false), 2)
    assertEquals(G.getCost("combine", 3, true), 36)
    assertEquals(G.getCost("smallTractor", 1, true), 3, "3 exactly")
    assertEquals(G.getCost("trailer", 1, true), 2, "1.5 rounds up")
    assertEquals(G.getCost("header", 1, false), nil, "a header comes with its combine")
end)

test("goodwill is earned only at good and excellent, monthly and by jobs, a neighbour's half as much again", function()
    local world, tc, goodwill, relationships = setup()
    local G = TheContractorGoodwill
    relationships:applyScore(1, 2, 0)
    goodwill:onPeriodChanged()
    assertEquals(goodwill:getBalance(1, 2), 0, "neutral earns nothing")

    relationships:applyScore(1, 2, 20)
    goodwill:onPeriodChanged()
    assertEquals(goodwill:getBalance(1, 2), G.MONTHLY_GAIN.good)
    relationships:applyScore(1, 2, 60)
    goodwill:onPeriodChanged()
    assertEquals(goodwill:getBalance(1, 2), G.MONTHLY_GAIN.good + G.MONTHLY_GAIN.excellent)

    goodwill:onJobCompleted({ farmId = 1, customerId = 2, qualityScore = 100 })
    goodwill:onJobCompleted({ farmId = 1, customerId = 2, favour = true })
    goodwill:onJobCompleted({ farmId = 1, customerId = 2, qualityScore = 100, noConsequences = true })
    goodwill:onJobCompleted({ farmId = 1, customerId = 9, qualityScore = 100 })
    assertEquals(goodwill:getBalance(1, 2), 9 + G.JOB_GAIN + G.FAVOUR_GAIN, "never a no-consequence job")
    assertEquals(goodwill:getBalance(1, 9), 0, "never the official")

    -- A neighbour: land within 500 m of the farm's own.
    world.land[30] = { id = 30, x = 300, z = 0, ownerFarmId = 1 }
    local before = goodwill:getBalance(1, 2)
    goodwill:onPeriodChanged()
    assertEquals(goodwill:getBalance(1, 2), before + G.MONTHLY_GAIN.excellent * G.NEIGHBOUR_GAIN)

    goodwill:adjust(1, 2, 500, "test")
    assertEquals(goodwill:getBalance(1, 2), G.MAX_GOODWILL, "capped")
    assertEquals(world.events[#world.events].kind, TCGoodwillEvent.KIND.BALANCE)
end)

test("a farm's neighbour: a farmer with land within 500 m of land the farm owns", function()
    local world, _, _, _, farmer = setup()
    assertEquals(TheContractorFarmers.isFarmNeighbour(farmer, world.land, 1), false, "the farm owns nothing")
    world.land[30] = { id = 30, x = 800, z = 0, ownerFarmId = 1 }
    assertEquals(TheContractorFarmers.isFarmNeighbour(farmer, world.land, 1), false, "too far")
    world.land[31] = { id = 31, x = 400, z = 0, ownerFarmId = 1 }
    assertEquals(TheContractorFarmers.isFarmNeighbour(farmer, world.land, 1), true)
    assertEquals(TheContractorFarmers.isFarmNeighbour(farmer, world.land, 2), false, "another farm's land")
end)

test("borrowing is refused below neutral, without the goodwill, for an attachment, while out, or for too long", function()
    local world, tc, goodwill, relationships, farmer = setup()
    local P = TheContractorGoodwill.PROBLEM
    goodwill:applyBalance(1, 2, 40)
    relationships:applyScore(1, 2, -20)
    assertEquals(goodwill:getBorrowProblem(1, farmer, 1, 1, false), P.RELATIONSHIP, "poor")
    relationships:applyScore(1, 2, 0)
    assertEquals(goodwill:getBorrowProblem(1, farmer, 1, 1, false), nil, "neutral spends what's banked")
    assertEquals(goodwill:getBorrowProblem(1, farmer, 2, 3, false), P.GOODWILL, "48 for three days of the combine")
    assertEquals(goodwill:getBorrowProblem(1, farmer, 2, 2, false), nil)
    assertEquals(goodwill:getBorrowProblem(1, farmer, 3, 1, false), P.NOT_BORROWABLE, "the header")
    assertEquals(goodwill:getBorrowProblem(1, farmer, 1, 1, true), P.OUT)
    assertEquals(goodwill:getBorrowProblem(1, farmer, 1, 0, false), P.DAYS)
    assertEquals(goodwill:getBorrowProblem(1, farmer, 1, TheContractorGoodwill.MAX_LOAN_DAYS + 1, false), P.DAYS)
    assertEquals(goodwill:getBorrowProblem(2, farmer, 1, 1, false), P.NO_COMPANY)
    assertEquals(goodwill:getBorrowProblem(1, tc.Farmers:getPerson(9), 1, 1, false), P.NOT_FARMER)
    assertEquals(goodwill:getAffordableDays(1, farmer, farmer.machines[2]), 2)
end)

test("an agreed loan takes the goodwill, sends for the machine with its header, and holds both out", function()
    local world, tc, goodwill, _, farmer = setup()
    goodwill:applyBalance(1, 2, 40)
    assertEquals(goodwill:requestBorrow(1, 2, 2, 2), nil)
    assertEquals(goodwill:getBalance(1, 2), 8)
    assertEquals(#world.arrivals, 1)
    assertEquals(world.arrivals[1].loanOwner, "Goodwill")
    assertEquals(world.arrivals[1].attachment.machineId, 3, "the header with it")
    local loan = goodwill:getLoanForMachine(2, 2)
    assertEquals(loan.returnDay, 12)
    assertEquals(loan.state, TheContractorGoodwill.STATE.COMING)
    assertEquals(TheContractorFarmerFleet.isMachineOut(2, 2), true)
    assertEquals(TheContractorFarmerFleet.isMachineOut(2, 3), true, "and its header")
    assertEquals(goodwill:isLoanWanted(world.arrivals[1]), true)
    assertEquals(goodwill:requestBorrow(1, 2, 2, 1), TheContractorGoodwill.PROBLEM.OUT, "not twice")

    -- Nowhere to put it: refused, and nothing taken.
    world.yardSpot = nil
    farmer.machines[1].attachedTo = nil
    assertEquals(goodwill:requestBorrow(1, 2, 1, 1), TheContractorGoodwill.PROBLEM.NO_SPOT)
    assertEquals(goodwill:getBalance(1, 2), 8)
end)

test("collected, then parked back at its spot: the missing fuel's charged, the hours go on the record", function()
    local world, tc, goodwill, _, farmer = setup()
    goodwill:applyBalance(1, 2, 40)
    local loan, combine = borrowCombine(world, tc, goodwill, 2)
    assertEquals(loan.state, TheContractorGoodwill.STATE.WAITING)
    assertEquals(loan.vehicleId, combine.id)
    assertEquals(messageKeys(world), "ready")
    assertEquals(goodwill:isBorrowedVehicle(combine.id), true)

    -- Parked at the spot before anyone's driven it: not returned.
    goodwill:update(TheContractorGoodwill.CHECK_MS)
    assertEquals(loan.state, TheContractorGoodwill.STATE.WAITING)

    combine.rootNode = { x = 400, z = 200 }
    goodwill:update(TheContractorGoodwill.CHECK_MS)
    assertEquals(loan.state, TheContractorGoodwill.STATE.OUT, "driven off")

    -- Back, but someone's in it.
    combine.rootNode = { x = 105, z = 200 }
    combine.busy = true
    goodwill:update(TheContractorGoodwill.CHECK_MS)
    assertEquals(goodwill:getLoan(loan.id) ~= nil, true)

    combine.busy = false
    combine.fillUnits[#combine.fillUnits].level = 60
    combine.operatingTime = 2 * 3600000
    goodwill:update(TheContractorGoodwill.CHECK_MS)
    assertEquals(goodwill:getLoan(loan.id), nil, "returned")
    assertEquals(#world.money, 1)
    assertEquals(world.money[1].amount, -40 * world.dieselPrice, "40 litres missing")
    assertEquals(world.money[1].moneyType, MoneyType.TC_BORROWING)
    assertNear(farmer.machines[2].hours, 2, 0.001, "229: the hours it ran, onto the record")
    assertEquals(table.concat(world.deleted, ","), "header,combine")
    assertEquals(messageKeys(world), "ready,returned")
    assertEquals(world.messages[2].payload.charge, 40 * world.dieselPrice)
    assertEquals(TheContractorFarmerFleet.isMachineOut(2, 2), false)
end)

test("the hours a borrowed machine ran go onto the hours it had", function()
    local world, tc, goodwill, _, farmer = setup()
    goodwill:applyBalance(1, 2, 40)
    farmer.machines[2].hours = 300
    local loan, combine = borrowCombine(world, tc, goodwill, 1)
    combine.rootNode = { x = 400, z = 200 }
    goodwill:update(TheContractorGoodwill.CHECK_MS)
    combine.rootNode = { x = 100, z = 200 }
    combine.operatingTime = 3 * 3600000
    goodwill:update(TheContractorGoodwill.CHECK_MS)
    assertNear(farmer.machines[2].hours, 303, 0.001)
    assertEquals(#world.money, 0, "a full tank costs nothing")
end)

test("reminders the day before and on the day; late days cost goodwill and trust; three late, it's fetched", function()
    local world, tc, goodwill, relationships = setup()
    local G = TheContractorGoodwill
    relationships:applyScore(1, 2, 30)
    goodwill:applyBalance(1, 2, 80)
    local loan, combine = borrowCombine(world, tc, goodwill, 2)
    combine.rootNode = { x = 400, z = 200 }
    goodwill:update(G.CHECK_MS)
    local balance = goodwill:getBalance(1, 2)

    local env = g_currentMission.environment
    env.currentMonotonicDay = 11
    goodwill:onDayChanged()
    env.currentMonotonicDay = 12
    goodwill:onDayChanged()
    assertEquals(messageKeys(world), "ready,dueTomorrow,dueToday")

    env.currentMonotonicDay = 13
    goodwill:onDayChanged()
    assertEquals(goodwill:getBalance(1, 2), balance - G.LATE_GOODWILL)
    assertEquals(relationships:getScore(1, 2), 30 - G.LATE_RELATIONSHIP)
    local late = world.messages[#world.messages].payload
    assertEquals(late.messageKey, "late")
    assertEquals(late.lateDays, 1)
    assertEquals(late.daysLeft, 2)

    env.currentMonotonicDay = 14
    goodwill:onDayChanged()
    -- Someone's in it on the third: fetched as soon as they're out.
    combine.busy = true
    env.currentMonotonicDay = 15
    goodwill:onDayChanged()
    assertEquals(goodwill:getBalance(1, 2), 0, "all the goodwill")
    assertEquals(relationships:getScore(1, 2), 30 - 3 * G.LATE_RELATIONSHIP - G.FETCH_RELATIONSHIP)
    assertEquals(world.money[#world.money].amount, -G.FETCH_FEE * 2, "the scaled fee")
    assertEquals(loan.state, G.STATE.FETCHING)
    assertEquals(combine.isDeleted, nil, "not from under them")

    combine.busy = false
    goodwill:update(G.CHECK_MS)
    assertEquals(goodwill:getLoan(loan.id), nil)
    assertEquals(combine.isDeleted, true)
    local fetched = world.messages[#world.messages].payload
    assertEquals(fetched.messageKey, "fetched")
    assertEquals(fetched.charge, G.FETCH_FEE * 2, "the fee in the message (a full tank)")
end)

test("never collected: taken back unused after its return day; never out in time: called off, goodwill back", function()
    local world, tc, goodwill = setup()
    goodwill:applyBalance(1, 2, 40)
    local loan = borrowCombine(world, tc, goodwill, 1)
    g_currentMission.environment.currentMonotonicDay = 12
    goodwill:onDayChanged()
    assertEquals(goodwill:getLoan(loan.id), nil)
    assertEquals(world.messages[#world.messages].payload.messageKey, "unused")

    assertEquals(goodwill:requestBorrow(1, 2, 2, 1), nil)
    local stuck = goodwill:getLoanForMachine(2, 2)
    local before = goodwill:getBalance(1, 2)
    g_currentMission.environment.currentMonotonicDay = 14
    goodwill:onDayChanged()
    assertEquals(goodwill:getLoan(stuck.id), nil)
    assertEquals(goodwill:getBalance(1, 2), before + stuck.cost)
    assertEquals(world.messages[#world.messages].payload.messageKey, "cancelled")
end)

test("an older save is seeded from its good and excellent relationships, once", function()
    local world, tc, goodwill, relationships = setup()
    local seeds = TheContractorGoodwill.getSeedBalances({ [1] = { [2] = 20, [3] = 60, [4] = 0, [9] = 70 } },
        function(id) return id ~= 9 end)
    assertEquals(seeds[1][2], TheContractorGoodwill.SEED_GOODWILL.good)
    assertEquals(seeds[1][3], TheContractorGoodwill.SEED_GOODWILL.excellent)
    assertEquals(seeds[1][4], nil, "neutral")
    assertEquals(seeds[1][9], nil, "never the official")

    relationships:applyScore(1, 2, 60)
    goodwill:loadFromXMLFile({})
    goodwill:seedFromRelationships()
    assertEquals(goodwill:getBalance(1, 2), TheContractorGoodwill.SEED_GOODWILL.excellent)

    -- Spent to nothing and saved: never seeded again.
    goodwill:applyBalance(1, 2, 0)
    local xmlFile = {}
    goodwill:saveToXmlFile(xmlFile)
    local reloaded = TheContractorGoodwill.new()
    reloaded:loadFromXMLFile(xmlFile)
    reloaded:seedFromRelationships()
    assertEquals(reloaded:getBalance(1, 2), 0)
end)

test("goodwill and loans survive a save, and a joining client gets them", function()
    local world, tc, goodwill = setup()
    goodwill:applyBalance(1, 2, 40)
    local loan, combine = borrowCombine(world, tc, goodwill, 2)
    local xmlFile = {}
    goodwill:saveToXmlFile(xmlFile)

    local reloaded = TheContractorGoodwill.new()
    reloaded:loadFromXMLFile(xmlFile)
    assertEquals(reloaded:getBalance(1, 2), 8)
    local saved = reloaded:getLoan(loan.id)
    assertEquals(saved.uniqueId, "unique-combine")
    assertEquals(saved.startFuel, 100)
    assertEquals(saved.returnDay, 12)
    reloaded:resolveSavedVehicles()
    assertEquals(saved.vehicleId, combine.id)
    assertEquals(reloaded.nextLoanId, loan.id + 1)

    local stream = world:newStream()
    goodwill:writeInitialClientState(stream)
    local client = TheContractorGoodwill.new()
    client:readInitialClientState(stream)
    assertEquals(client:getBalance(1, 2), 8)
    local clientLoan = client:getLoan(loan.id)
    assertEquals(clientLoan.vehicleId, combine.id)
    assertEquals(clientLoan.state, TheContractorGoodwill.STATE.WAITING)
    assertEquals(clientLoan.startFuel, nil, "the server's")
    assertNear(clientLoan.x, saved.x, 0.01, "the spot, for Show on map")
    assertNear(clientLoan.z, saved.z, 0.01, "the spot, for Show on map")
    assertEquals(clientLoan.rotY, nil, "the server's")
end)

test("the messages while a loan's on can show its spot; the marker goes with the loan", function()
    local world, tc, goodwill = setup()
    goodwill:applyBalance(1, 2, 40)
    local loan = borrowCombine(world, tc, goodwill, 2)
    local ready = world.messages[#world.messages]
    assertEquals(ready.payload.messageKey, TheContractorGoodwill.MESSAGE.READY)
    assertEquals(ready.actions[1].key, TheContractorGoodwill.SHOW_ON_MAP_ACTION.key, "Show on map")
    assertEquals(ready.payload.loanId, loan.id, "names its loan")

    -- The client's map: the marker's made on asking, and goes with the loan.
    world.hotspots, world.shown = {}, nil
    PlaceableHotspot = { TYPE = { EXCLAMATION_MARK = 1 }, new = function()
        local hotspot = {}
        function hotspot:setName() end
        function hotspot:createIcon() end
        function hotspot:setPlaceableType() end
        function hotspot:setWorldPosition(x, z) self.x, self.z = x, z end
        function hotspot:delete() self.deleted = true end
        return hotspot
    end }
    g_currentMission.hud = {}
    g_currentMission.addMapHotspot = function(_, hotspot) table.insert(world.hotspots, hotspot) end
    g_currentMission.removeMapHotspot = function(_, hotspot) hotspot.removed = true end
    g_inGameMenu = { openMapOverview = function() end,
        pageMapOverview = { showMapHotspot = function(_, hotspot) world.shown = hotspot end } }
    local kind = { }
    goodwill:registerMessageKinds({ registerMessageKind = function(_, _, definition) kind = definition end })
    assertTrue(kind.onClientAction(ready, TheContractorGoodwill.SHOW_ON_MAP_ACTION.key), "handled here")
    assertEquals(#world.hotspots, 1, "a marker")
    assertEquals(world.shown, world.hotspots[1], "shown")
    assertEquals(world.hotspots[1].x, loan.x, "on the spot")
    kind.onClientAction(ready, TheContractorGoodwill.SHOW_ON_MAP_ACTION.key)
    assertEquals(#world.hotspots, 1, "the same marker again")
    goodwill:applyLoanRemoved(loan.id)
    assertTrue(world.hotspots[1].removed and world.hotspots[1].deleted, "gone with the loan")
    assertTrue(not TheContractorGoodwill.hasLoanMarker(loan.id), "forgotten")
end)

test("a machine out for collecting pops up a notification, for the borrowing farm only, once", function()
    local world, tc, goodwill = setup()
    goodwill:applyBalance(1, 2, 40)
    local loan = borrowCombine(world, tc, goodwill, 1)
    assertEquals(#world.notifications, 1, "the host's, as it comes out")
    assertEquals(world.notifications[1].type, FSBaseMission.INGAME_NOTIFICATION_INFO)

    -- A client: when its copy goes from coming to waiting, not when it
    -- joins with one already waiting, nor for another farm's.
    local STATE = TheContractorGoodwill.STATE
    local function clientLoan(id, farmId, state)
        return { id = id, farmId = farmId, farmerId = 2, machineId = 1, days = 1, cost = 4, returnDay = 11,
            xmlFilename = loan.xmlFilename, state = state }
    end
    goodwill:applyLoan(clientLoan(30, 1, STATE.COMING))
    goodwill:applyLoan(clientLoan(30, 1, STATE.WAITING))
    assertEquals(#world.notifications, 2, "coming to waiting")
    goodwill:applyLoan(clientLoan(30, 1, STATE.WAITING))
    goodwill:applyLoan(clientLoan(31, 1, STATE.WAITING))
    assertEquals(#world.notifications, 2, "never again, nor for one already waiting")
    goodwill:applyLoan(clientLoan(32, 2, STATE.COMING))
    goodwill:applyLoan(clientLoan(32, 2, STATE.WAITING))
    assertEquals(#world.notifications, 2, "another farm's")
end)

test("a loan that never came out is sent for again after a load; one whose machine's gone ends", function()
    local world, tc, goodwill = setup()
    goodwill:applyBalance(1, 2, 40)
    assertEquals(goodwill:requestBorrow(1, 2, 2, 1), nil)
    local coming = goodwill:getLoanForMachine(2, 2)
    goodwill:applyLoan({ id = 7, farmId = 1, farmerId = 2, machineId = 1, days = 1, cost = 4, returnDay = 11,
        state = TheContractorGoodwill.STATE.OUT, uniqueId = "gone" })
    for i = #world.arrivals, 1, -1 do
        world.arrivals[i] = nil
    end
    goodwill:resolveSavedVehicles()
    assertEquals(#world.arrivals, 1, "sent for again")
    assertEquals(world.arrivals[1].machineId, coming.machineId)
    assertEquals(goodwill:getLoan(7), nil)
end)

test("a request and its answer over the wire; balances and loans reach clients", function()
    local world, tc, goodwill = setup()
    goodwill:applyBalance(1, 2, 40)
    local sent = {}
    local toServer = { getIsServer = function() return false end,
        sendEvent = function(_, event) table.insert(sent, event) end }
    local stream = world:newStream()
    TCGoodwillEvent.newRequest(1, 2, 2, 1):writeStream(stream, toServer)
    TCGoodwillEvent.emptyNew():readStream(stream, toServer)
    assertEquals(#sent, 1)
    assertEquals(sent[1].kind, TCGoodwillEvent.KIND.RESULT)
    assertEquals(sent[1].problem, nil, "agreed")

    -- On a client: what the server broadcast, then the answer.
    local server = goodwill
    local client = TheContractorGoodwill.new()
    tc.Goodwill = client
    client.pendingBorrow = { farmerId = 2, machineId = 2 }
    local fromServer = { getIsServer = function() return true end }
    for _, event in ipairs(world.events) do
        stream = world:newStream()
        event:writeStream(stream, fromServer)
        TCGoodwillEvent.emptyNew():readStream(stream, fromServer)
    end
    stream = world:newStream()
    sent[1]:writeStream(stream, fromServer)
    TCGoodwillEvent.emptyNew():readStream(stream, fromServer)
    assertEquals(client:getBalance(1, 2), server:getBalance(1, 2))
    assertEquals(client:getLoanForMachine(2, 2).returnDay, 11)
    local result = client:takeBorrowResult()
    assertEquals(result.machineId, 2)
    assertEquals(result.problem, nil)
    assertEquals(client:takeBorrowResult(), nil, "taken once")
end)

test("farm deletion, a reset vehicle, a calendar change, a retirement and new farmers", function()
    local world, tc, goodwill = setup()
    goodwill:applyBalance(1, 2, 41)
    local loan, combine, header = borrowCombine(world, tc, goodwill, 2)

    goodwill:remapVehicle(combine.id, 99)
    assertEquals(loan.vehicleId, 99)
    goodwill:remapVehicle(header.id, 98)
    assertEquals(loan.attachmentVehicleId, 98)

    local oldRemap = TCCalendar.remapDay
    TCCalendar.remapDay = function(day, fromModel, toModel, isEnd)
        assertEquals(isEnd, true)
        return day + 5
    end
    goodwill:remapDates({}, {})
    TCCalendar.remapDay = oldRemap
    assertEquals(loan.returnDay, 17)

    goodwill:inheritBalances(2, 5)
    goodwill:replacePerson(2, 5)
    assertEquals(goodwill:getBalance(1, 2), 0)
    assertEquals(goodwill:getBalance(1, 5), 4, "half of 9, rounded down")
    assertEquals(loan.farmerId, 5)

    goodwill:forgetMissing({ [2] = true })
    assertEquals(goodwill:getLoan(loan.id), nil, "farmer 5 isn't one now")
    assertEquals(goodwill:getBalance(1, 5), 0)

    goodwill:applyBalance(1, 2, 10)
    goodwill:applyLoan({ id = 20, farmId = 1, farmerId = 2, machineId = 1, days = 1, cost = 4, returnDay = 11,
        state = TheContractorGoodwill.STATE.WAITING })
    goodwill:forgetFarm(1)
    assertEquals(goodwill:getBalance(1, 2), 0)
    assertEquals(#goodwill:getLoans(1), 0)
end)
