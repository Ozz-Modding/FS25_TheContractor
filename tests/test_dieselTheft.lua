-- TheContractorDieselTheft (078) on the real random events framework (068):
-- what can be taken, the odds, both versions, the morning window and the
-- messages. 069's theft eligibility is faked: which machines count is its
-- own test's business.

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
        currentPeriod = 1,
        currentDayInPeriod = 1,
        daysPerPeriod = 1,
        plannedDaysPerPeriod = 1,
        currentMonotonicDay = 1,
        currentHour = 0,
    }
    g_farmManager.getFarmById = function(_, farmId)
        return { farmId = farmId }
    end

    TCJobProgress = { POLL_INTERVAL_MS = 3000 }
    world:load("src/util/TCJobSupplies.lua")

    world:load("src/util/TCCalendar.lua")
    world:load("src/util/TCConsole.lua")
    world:load("src/business/Settings.lua")
    world:load("src/business/RandomEvents.lua")
    TheContractorDrivers = { getModEnv = function() return nil end }
    world:load("src/util/TCProDogLife.lua")
    world:load("src/util/TCDoghouse.lua")
    world:load("src/business/DieselTheft.lua")

    TCRandomEventIncidentEvent = {
        new = function(incident, isClosed)
            return { incident = incident, isClosed = isClosed }
        end,
    }

    world.messages, world.notices, world.parked = {}, {}, {}

    local tc = g_currentMission.TheContractor
    tc.Settings = TheContractorSettings.new()
    tc.Company = { companyNames = { [1] = "Test Contracting" } }
    tc.Inbox = {
        registerMessageKind = function() end,
        postMessage = function(_, farmId, kind, titleKey, bodyKey, args)
            -- Rendered as the client would ($volume_ included).
            local resolved = {}
            for i, arg in ipairs(args) do
                if type(arg) == "string" and string.sub(arg, 1, 8) == "$volume_" then
                    resolved[i] = g_i18n:formatVolume(tonumber(string.sub(arg, 9)), 0)
                else
                    resolved[i] = arg
                end
            end
            table.insert(world.messages, { farmId = farmId, kind = kind, titleKey = titleKey, args = args,
                body = string.format(g_i18n:getText(bodyKey), unpack(resolved)) })
            return #world.messages
        end,
    }
    tc.Notices = {
        publish = function(_, farmId, text)
            table.insert(world.notices, text)
        end,
    }
    -- 069's eligibility: whatever's in world.parked.
    tc.Theft = {
        getEligibleVehicles = function(_, farmId)
            local result = {}
            for _, vehicle in ipairs(world.parked) do
                if vehicle.farmId == farmId then
                    table.insert(result, { vehicle = vehicle, weight = 1 })
                end
            end
            return result
        end,
    }
    tc.RandomEvents = TheContractorRandomEvents.new()
    tc.DieselTheft = TheContractorDieselTheft.new()
    tc.DieselTheft:register(tc.RandomEvents, tc.Inbox, tc.Theft)

    function world:addParked(def)
        local vehicle = self:addVehicle({ name = def.name, farmId = def.farmId, dieselUsagePerHour = 10,
            dieselCapacity = def.capacity or 400, dieselLevel = def.level, dieselFillType = def.fillType })
        table.insert(self.parked, vehicle)
        return vehicle
    end

    function world:addDieselTank(level, farmId, fillType)
        return self:addStorage({ farmId = farmId, levels = { [fillType or FillType.DIESEL] = level } })
    end

    return world, tc
end

local function getDiesel(vehicle)
    return vehicle:getFillUnitFillLevel(TCJobSupplies.getDieselConsumer(vehicle).fillUnitIndex)
end

test("nothing to take means no odds and no event", function()
    local world, tc = setup()
    world:addDieselTank(50)
    world:addParked({ name = "dry", level = 5 })
    world:addDieselTank(5000, 2)
    world:addParked({ name = "neighbours", farmId = 2 })

    assertEquals(tc.DieselTheft:getRatePerPeriod(1), 0, "rate")
    assertEquals(tc.DieselTheft:pickVariant(1, 0), nil, "nothing to act on")
end)

test("the version follows what there is to take", function()
    local world, tc = setup()
    world:addParked({ name = "tractor" })
    assertEquals(tc.DieselTheft:pickVariant(1, 0).variant, "siphon", "machines only")
    assertEquals(tc.DieselTheft:getRatePerPeriod(1), TheContractorDieselTheft.RATE_PER_PERIOD, "rate")

    world:addDieselTank(2000)
    assertEquals(tc.DieselTheft:pickVariant(1, 0).variant, "tank", "both, low roll")
    assertEquals(tc.DieselTheft:pickVariant(1, 0.99).variant, "siphon", "both, high roll")

    world.parked = {}
    assertEquals(tc.DieselTheft:pickVariant(1, 0.99).variant, "tank", "tank only")
end)

test("there's no cooldown", function()
    local _, tc = setup()
    assertEquals(tc.RandomEvents:getEventType("dieselTheft").cooldownPeriods, 0, "none")
end)

test("a drained tank loses a share of what's in it, capped", function()
    local world, tc = setup()
    local small = world:addDieselTank(1000)
    local incident = tc.RandomEvents:triggerEvent(1, "dieselTheft")
    assertEquals(incident.data.variant, "tank", "tank")
    local left = small:getFillLevel(FillType.DIESEL)
    assertEquals(incident.data.liters, 1000 - left, "recorded what went")
    assertTrue(incident.data.liters >= 400 and incident.data.liters <= 900, "40-90%: " .. incident.data.liters)

    local world2, tc2 = setup()
    local big = world2:addDieselTank(20000)
    local smaller = world2:addDieselTank(15000)
    local incident2 = tc2.RandomEvents:triggerEvent(1, "dieselTheft")
    assertEquals(incident2.data.liters, TheContractorDieselTheft.TANK_MAX_LITERS, "capped")
    assertEquals(big:getFillLevel(FillType.DIESEL), 20000 - TheContractorDieselTheft.TANK_MAX_LITERS,
        "from the fullest")
    assertEquals(smaller:getFillLevel(FillType.DIESEL), 15000, "the other's left alone")

    assertEquals(#world.messages, 1, "one message")
    assertEquals(world.messages[1].titleKey, "tc_dieselTheft_tankTitle", "tank message")
    assertEquals(world.messages[1].args[1], "$volume_" .. incident.data.liters, "the litres taken")
    assertEquals(#world.notices, 1, "a notice")
    assertEquals(next(tc.RandomEvents.incidents), nil, "over at once")
end)

test("siphoning takes from a few eligible machines only", function()
    local world, tc = setup()
    local machines = {}
    for i = 1, 7 do
        table.insert(machines, world:addParked({ name = "tractor" .. i, level = 400 }))
    end
    local dry = world:addParked({ name = "dry", level = 10 })
    local busy = world:addVehicle({ name = "busy", dieselUsagePerHour = 10, dieselLevel = 400 })

    local incident = tc.RandomEvents:triggerEvent(1, "dieselTheft")
    assertEquals(incident.data.variant, "siphon", "siphon")

    local count, taken = 0, 0
    for _, vehicle in ipairs(machines) do
        local level = getDiesel(vehicle)
        if level < 400 then
            count = count + 1
            taken = taken + 400 - level
            assertTrue(level >= 40 and level <= 200, "50-90% of the tank: " .. level)
        end
    end
    assertTrue(count >= 2 and count <= 5, "2-5 machines: " .. count)
    assertEquals(incident.data.vehicleCount, count, "count recorded")
    assertEquals(incident.data.liters, taken, "litres recorded")
    assertEquals(getDiesel(dry), 10, "too little to bother with")
    assertEquals(getDiesel(busy), 400, "not one 069 would take")

    assertEquals(world.messages[1].titleKey, "tc_dieselTheft_siphonTitle", "siphon message")
    assertEquals(world.messages[1].args[1], count, "how many machines")
end)

test("one parked machine is all that's siphoned if it's all there is", function()
    local world, tc = setup()
    local only = world:addParked({ name = "tractor", level = 300 })
    local incident = tc.RandomEvents:triggerEvent(1, "dieselTheft")
    assertEquals(incident.data.vehicleCount, 1, "one")
    assertTrue(getDiesel(only) < 300, "taken")
end)

test("it's found between 07:00 and 09:00, and nothing's said if there's nothing left by then", function()
    local world, tc = setup()
    local tank = world:addDieselTank(1000)
    -- A certain hit: a high rate at 1 day a month.
    TheContractorDieselTheft.RATE_PER_PERIOD = 1

    tc.RandomEvents:rollNewEvents()
    assertEquals(tank:getFillLevel(FillType.DIESEL), 1000, "nothing taken at midnight")
    local hour = tc.RandomEvents.pendingTriggers[1].hour
    assertTrue(hour >= 7 and hour <= 8, "found 07:00-09:00")

    g_currentMission.environment.currentHour = hour
    tc.RandomEvents:firePendingTriggers()
    assertTrue(tank:getFillLevel(FillType.DIESEL) < 1000, "taken in the morning")
    assertEquals(#world.messages, 1, "message")

    -- Rolled at midnight, but the farm used it all before the morning.
    local environment = g_currentMission.environment
    environment.currentMonotonicDay = environment.currentMonotonicDay + 1
    environment.currentPeriod = environment.currentPeriod + 1
    environment.currentHour = 0
    tc.RandomEvents:rollNewEvents()
    tank:setFillLevel(0, FillType.DIESEL)
    g_currentMission.environment.currentHour = 9
    tc.RandomEvents:firePendingTriggers()
    assertEquals(#world.messages, 1, "no second message")
    assertEquals(next(tc.RandomEvents.incidents), nil, "no incident left open")
end)

test("with FS25_RedDiesel: a tank of red is drained and red machines siphoned, of red", function()
    local world, tc = setup()
    local red = world:addFillType("RED_DIESEL", "Red diesel")
    local tank = world:addStorage({ levels = { [FillType.DIESEL] = 0, [red] = 1000 } })
    local incident = tc.RandomEvents:triggerEvent(1, "dieselTheft")
    assertEquals(incident.data.variant, "tank", "tank")
    assertEquals(tank:getFillLevel(red), 1000 - incident.data.liters, "the red went")
    assertEquals(tank:getFillLevel(FillType.DIESEL), 0, "no white touched")

    local world2, tc2 = setup()
    local red2 = world2:addFillType("RED_DIESEL", "Red diesel")
    local tractor = world2:addParked({ name = "tractor", level = 300, fillType = red2 })
    local incident2 = tc2.RandomEvents:triggerEvent(1, "dieselTheft")
    assertEquals(incident2.data.variant, "siphon", "siphon")
    assertEquals(incident2.data.vehicleCount, 1, "the red tractor")
    assertTrue(getDiesel(tractor) < 300, "taken")
    assertEquals(tractor.fillUnits[1].fillType, red2, "still red")
end)

-- 223: the guard dog. Things at x (z 0); the dog house at the origin.
local function addDog()
    getWorldTranslation = function(node)
        return node.x, 0, node.z
    end
    local spawnNode = { x = 0, z = 0 }
    local doghouse = { rootNode = spawnNode, dog = { name = "Rex" } }
    function doghouse:getSpawnNode() return spawnNode end
    function doghouse:getDog() return self.dog end
    g_currentMission.getDoghouse = function(_, farmId)
        return farmId == 1 and doghouse or nil
    end
end

local FAR = 1000

local function placeParked(world, def, x)
    local vehicle = world:addParked(def)
    vehicle.rootNode = { x = x, z = 0 }
    return vehicle
end

local function placeTank(world, level, x)
    local storage = world:addDieselTank(level)
    storage.rootNode = { x = x, z = 0 }
    return storage
end

test("223: the rate falls with the guarded share of what there is to take", function()
    local world, tc = setup()
    addDog()
    placeTank(world, 2000, 10)
    placeParked(world, { name = "near", level = 300 }, 10)
    placeParked(world, { name = "far", level = 300 }, FAR)
    local rate = TheContractorDieselTheft.RATE_PER_PERIOD
    local chance = TheContractorDieselTheft.TANK_CHANCE
    -- The tank's version guarded, half the siphon version's machines.
    local share = chance + (1 - chance) * 0.5
    assertNear(tc.DieselTheft:getGuardedShare(1), share, 1e-9, "share")
    assertNear(tc.DieselTheft:getRatePerPeriod(1), rate * TCDoghouse.getRateFactor(share), 1e-9, "rate")

    local world2, tc2 = setup()
    placeTank(world2, 2000, 10)
    assertEquals(tc2.DieselTheft:getRatePerPeriod(1), rate, "no dog house, no change")
end)

test("223: a guarded tank can be seen off, leaving the diesel and no incident", function()
    local world, tc = setup()
    addDog()
    local tank = placeTank(world, 2000, 10)
    TCDoghouse.forcedFoil = TCDoghouse.FOIL.ALWAYS
    assertEquals(tc.RandomEvents:triggerEvent(1, "dieselTheft"), nil, "nothing taken")
    assertEquals(tank:getFillLevel(FillType.DIESEL), 2000, "all there")
    assertEquals(#world.messages, 1, "one message")
    assertEquals(world.messages[1].kind, TCDoghouse.MESSAGE_KIND, "the dog's")

    local world2, tc2 = setup()
    addDog()
    local farTank = placeTank(world2, 2000, FAR)
    TCDoghouse.forcedFoil = TCDoghouse.FOIL.ALWAYS
    assertTrue(tc2.RandomEvents:triggerEvent(1, "dieselTheft") ~= nil, "an unguarded tank is drained")
    assertTrue(farTank:getFillLevel(FillType.DIESEL) < 2000, "taken")
end)

test("223: siphoning takes the unguarded machines first, and is seen off only with nothing else", function()
    local world, tc = setup()
    addDog()
    local near = {}
    for i = 1, 3 do
        table.insert(near, placeParked(world, { name = "near" .. i, level = 400 }, 10))
    end
    local far = {}
    for i = 1, 5 do
        table.insert(far, placeParked(world, { name = "far" .. i, level = 400 }, FAR))
    end
    TCDoghouse.forcedFoil = TCDoghouse.FOIL.ALWAYS
    local incident = tc.RandomEvents:triggerEvent(1, "dieselTheft")
    assertEquals(incident.data.variant, "siphon", "siphon, not seen off")
    for _, vehicle in ipairs(near) do
        assertEquals(getDiesel(vehicle), 400, "a guarded machine is left while there are others")
    end

    local world2, tc2 = setup()
    addDog()
    local only = placeParked(world2, { name = "near", level = 400 }, 10)
    TCDoghouse.forcedFoil = TCDoghouse.FOIL.ALWAYS
    assertEquals(tc2.RandomEvents:triggerEvent(1, "dieselTheft"), nil, "only guarded machines: seen off")
    assertEquals(getDiesel(only), 400, "untouched")
    TCDoghouse.forcedFoil = TCDoghouse.FOIL.NEVER
    assertTrue(tc2.RandomEvents:triggerEvent(1, "dieselTheft") ~= nil, "not seen off")
    assertTrue(getDiesel(only) < 400, "siphoned")
end)
