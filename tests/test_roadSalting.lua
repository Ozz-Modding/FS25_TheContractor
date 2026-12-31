-- 278: the council's road salting (TheContractorRoadSalting): when it's
-- offered (snow forecast for tomorrow, once a month, never beside RedTape's
-- schemes), the route and what counts as salted. The roads are made up: a road along +x at z = 0, a sample every 10 m.

local RS, RV
local DAY = 86400000

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    WeatherType = { SUN = 1, SNOW = 5 }
    SaltSpreader = { processSaltSpreaderArea = function() return 12, 34 end }
    world:load("src/util/TCVergeScan.lua")
    world:load("src/business/RoadsideVerges.lua")
    world:load("src/business/RoadSalting.lua")
    RS, RV = TheContractorRoadSalting, TheContractorRoadsideVerges
    TheContractorJobGeneration = { isTypeWanted = function() return true end }
    TheContractorInbox = { getCustomerNamedArgs = function(message) return message.args end }
    TheContractorJob = { STATE = { OFFERED = "offered", ALLOCATED = "allocated", IN_PROGRESS = "inProgress",
        COMPLETED = "completed" } }
    world.messages, world.sent, world.created = {}, {}, {}
    local tc = g_currentMission.TheContractor
    tc.Inbox = { postMessage = function(_, farmId, kind, titleKey, bodyKey, args, _, payload)
        table.insert(world.messages, { farmId = farmId, kind = kind, bodyKey = bodyKey, args = args, payload = payload })
    end }
    tc.Settings = { getJobPayMultiplier = function() return 1 end }
    tc.Company = { hasCompany = function() return true end }
    tc.Jobs = { jobsByFarm = {}, getJob = function(self, farmId, id)
        return self.jobsByFarm[farmId] ~= nil and self.jobsByFarm[farmId][id] or nil
    end }
    g_server = { broadcastEvent = function(_, event) table.insert(world.sent, event) end }
    TCVergeSectionEvent = { new = function(farmId, jobId, index) return { section = index } end }
    TCJobProgress = { getSuccessFactor = function() return 0.98 end }
    Environment = { PERIODS_IN_YEAR = 12 }
    g_currentMission.environment = { currentMonotonicDay = 100, currentYear = 1, currentPeriod = 10,
        currentDayInPeriod = 1, daysPerPeriod = 3, plannedDaysPerPeriod = 3, currentHour = 7 }
    tc.RoadsideVerges = RV.new()
    tc.RoadSalting = RS.new()
    return world, tc
end

local function road(n, edit)
    local samples = {}
    for i = 0, n - 1 do
        samples[i + 1] = { x = i * 10, y = 0, z = 0, dirX = 1, dirZ = 0, splineIndex = 1 }
    end
    if edit ~= nil then
        edit(samples)
    end
    return samples
end

-- A job under way on a road of n 10 m sections, farm 1's.
local function addJob(tc, n, state)
    local segment = { points = {} }
    for i = 0, n do
        table.insert(segment.points, { x = i * 10, z = 0, dirX = 1, dirZ = 0, bands = {} })
    end
    local job = { id = 5, farmId = 1, jobType = RS.JOB_TYPE, customerId = 3, state = state or "allocated",
        verge = { offerId = 1, metres = n * 10, sections = RS.splitSections({ segment }) } }
    function job:isTerminal() return self.state == "completed" end
    tc.Jobs.jobsByFarm[1] = { [5] = job }
    return job
end

local function countDone(job)
    local left, total = RV.getSectionsLeft(job.verge)
    return total - left
end

-- When --------------------------------------------------------------------------------

local function weatherWith(items)
    return { forecastItems = items, getWeatherObjectByIndex = function(_, season, index)
        return { weatherType = index }
    end }
end

local function snow(startDay, startHour, hours)
    return { season = 4, objectIndex = WeatherType.SNOW, startDay = startDay, startDayTime = startHour * 3600000,
        duration = hours * 3600000 }
end

test("snow's forecast for a day when an hour or more of it falls then, from the evening before too", function()
    setup()
    local function isForecast(...) return RS.isSnowForecast(weatherWith({ ... }), 101) end
    assertTrue(isForecast(snow(101, 10, 4)))
    assertTrue(isForecast(snow(100, 20, 8)), "over midnight into it")
    assertEquals(isForecast(snow(100, 20, 4)), false, "over by midnight")
    assertEquals(isForecast(snow(100, 20, 4.5)), false, "half an hour")
    assertEquals(isForecast(snow(102, 0, 5)), false, "the day after")
    assertEquals(isForecast({ season = 4, objectIndex = WeatherType.SUN, startDay = 101, startDayTime = 0,
        duration = DAY }), false)
    assertEquals(RS.isSnowForecast(nil, 101), false)
end)

test("one roll a month, in the morning, when snow's forecast; a month RedTape has isn't used up", function()
    local _, tc = setup()
    local environment = g_currentMission.environment
    environment.weather = weatherWith({ snow(101, 10, 4) })
    local offers, roll = 0, 0
    tc.RoadSalting.makeOffer = function() offers = offers + 1 return "", true end
    local random = math.random
    math.random = function() return roll end

    tc.RoadSalting:onHourChanged(8)
    assertEquals(offers, 0, "not that hour")
    g_currentMission.RedTape = { settings = {}, SchemeSystem = { isEnabled = function() return true end } }
    tc.RoadSalting:onHourChanged(7)
    assertEquals(offers, 0, "RedTape's")
    g_currentMission.RedTape.SchemeSystem.isEnabled = function() return false end
    tc.RoadSalting:onHourChanged(7)
    tc.RoadSalting:onHourChanged(7)
    assertEquals(offers, 1, "its schemes off: ours, once")

    -- Next month: the roll fails, and that's the month's.
    environment.currentPeriod, roll = 11, RS.OFFER_CHANCE
    tc.RoadSalting:onHourChanged(7)
    roll = 0
    tc.RoadSalting:onHourChanged(7)
    assertEquals(offers, 1)
    -- No snow: nothing used up.
    environment.currentPeriod, environment.weather = 12, weatherWith({})
    tc.RoadSalting:onHourChanged(7)
    environment.weather = weatherWith({ snow(101, 10, 4) })
    tc.RoadSalting:onHourChanged(7)
    assertEquals(offers, 2)
    math.random = random
    g_currentMission.RedTape = nil
    assertEquals(RS.isRedTapeSalting(), false)
end)

-- The route ---------------------------------------------------------------------------

test("a route is road off bridges, one lane of it, away from fields, in range, its price by the metre", function()
    local _, tc = setup()
    TCVergeScan.scanRoads = function(reach)
        assertEquals(reach, RS.FIELD_REACH)
        return road(301, function(samples)
            samples[101].bridge, samples[202].nearField = true, true
        end)
    end
    for _, value in ipairs({ 0, 0.5, 0.999 }) do
        local route = tc.RoadSalting:findRoute(function() return value end)
        assertTrue(route.metres >= RS.MIN_TOTAL and route.metres <= RS.MAX_TOTAL)
        assertEquals(#route.sections * TCVergeScan.SAMPLE_STEP, route.metres)
        for _, section in ipairs(route.sections) do
            for _, point in ipairs(section.points) do
                assertTrue(point.x ~= 1000 and point.x ~= 2010, "no bridge and no field")
                assertEquals(point.bands, nil)
            end
            assertNear(math.abs(section.points[2].x - section.points[1].x), 10, 1e-6, "none across a gap")
        end
    end
    TCVergeScan.scanRoads = function() return road(60) end
    assertEquals(tc.RoadSalting:findRoute(), nil, "too little road")

    assertEquals(RS.getPrice(1000, 1), 1000 * RS.RATE_PER_METRE)
    assertEquals(RS.getPrice(100, 2), RS.MIN_PAY * 2)
    assertEquals(RS.getPrice(1000, 1, 400), 1000 * RS.RATE_PER_METRE + 400 * RV.TRAVEL_RATE_PER_METRE)
end)

test("the salt a job's reckoned to have used goes by the road salted, not the whole route", function()
    local _, tc = setup()
    local job = addJob(tc, 10)
    assertEquals(RS.getEstimatedSalt(job), 0, "nothing salted")
    for i = 1, 4 do
        job.verge.sections[i].done = true
    end
    assertNear(RS.getEstimatedSalt(job), 40 * RS.SALT_PER_METRE, 1e-6)
    assertEquals(RS.getEstimatedSalt({}), 0, "no route")
end)

test("a road's near a field within reach of its middle, and not beyond", function()
    local world = setup()
    local fieldZ
    TCVergeScan.sampleRoads = function() return road(3) end
    getTerrainHeightAtWorldPos = function() return 0 end
    g_fieldManager = { getFields = function() return { {} } end }
    TCAuctionCrowd = {
        getFieldPolygon = function()
            return { { x = 8, z = fieldZ }, { x = 12, z = fieldZ }, { x = 12, z = fieldZ + 50 }, { x = 8, z = fieldZ + 50 } }
        end,
        pointInPolygon = function(x, z) return x >= 8 and x <= 12 and z >= fieldZ and z <= fieldZ + 50 end,
    }
    fieldZ = 6
    local samples = TCVergeScan.scanRoads(7)
    assertTrue(samples[2].nearField and not samples[1].nearField and not samples[3].nearField)
    fieldZ = 8
    assertEquals(TCVergeScan.scanRoads(7)[2].nearField, false)
    assertTrue(world ~= nil)
end)

test("every company's offered the same route, due tomorrow", function()
    local world, tc = setup()
    TCVergeScan.scanRoads = function() return road(301) end
    g_farmManager = { getFarms = function() return { { farmId = 1 }, { farmId = 2 } } end }
    RV.findNearestField = function() return { getId = function() return 12 end, getName = function() return "12b" end } end
    tc.Jobs.createJob = function(_, farmId, jobType, fieldId, _, _, _, price, _, _, deadlineDay, ...)
        local job = { id = #world.created + 1, farmId = farmId, jobType = jobType, deadlineDay = deadlineDay,
            verge = (select(16, ...)), getPrice = function() return price end }
        table.insert(world.created, job)
        return job
    end
    local text, offered = tc.RoadSalting:makeOffer(function() return 0 end)
    assertTrue(offered, text)
    local a, b = world.created[1], world.created[2]
    assertEquals(#world.created, 2)
    assertEquals(a.jobType, RS.JOB_TYPE)
    assertEquals(a.deadlineDay, 101)
    assertEquals(a.workTotal, a.verge.metres)
    assertEquals(a.verge.offerId, b.verge.offerId)
    assertTrue(a.verge.sections[1] ~= b.verge.sections[1], "each its own")
    assertEquals(world.messages[2].kind, RS.MESSAGE_KIND)
    assertEquals(world.messages[2].args[1], "12b")
    assertEquals(world.messages[2].payload.jobId, b.id)
end)

-- The work ----------------------------------------------------------------------------

test("a section's done as the salt passes its middle, in either lane, slowly enough, and stays done", function()
    local world, tc = setup()
    local job = addJob(tc, 4)
    assertEquals(RS.onSaltSpread(1, 1, 0, 15), false)
    assertEquals(countDone(job), 0, "only its end")
    assertEquals(RS.onSaltSpread(1, 5, RS.ROAD_REACH + 1, 15), false)
    assertEquals(countDone(job), 0, "off the road")
    assertEquals(RS.onSaltSpread(1, 5, 0, RS.MAX_KMH + 1), true)
    assertEquals(countDone(job), 0, "too fast")
    RS.onSaltSpread(2, 5, 0, 15)
    assertEquals(countDone(job), 0, "another farm's")

    RS.onSaltSpread(1, 5, 4, 15)
    RS.onSaltSpread(1, 15, -4, RS.MAX_KMH)
    assertEquals(countDone(job), 2)
    assertEquals(#world.sent, 2)
    assertEquals(world.sent[2].section, 2)
    assertEquals(RS.onSaltSpread(1, 5, 0, 40), false, "done already: no warning")
    assertEquals(#world.sent, 2)
    assertNear(RS.getJobCompletion(job), 2 / (4 * RV.JOB_DONE_SHARE), 1e-6)

    job.state = "offered"
    RS.onSaltSpread(1, 25, 0, 15)
    assertEquals(countDone(job), 2, "not taken on")
end)

test("a client marks nothing itself", function()
    local _, tc = setup()
    local job = addJob(tc, 2)
    g_currentMission.getIsServer = function() return false end
    assertEquals(RS.onSaltSpread(1, 5, 0, 15), false)
    assertEquals(countDone(job), 0)
    assertEquals(RS.onSaltSpread(1, 5, 0, 30), true, "but it can warn")
end)

test("the spreader's work area counts from its middle, only with salt in, and the salting still happens", function()
    local _, tc = setup()
    local job = addJob(tc, 2)
    getWorldTranslation = function(node) return node.x, 0, node.z end
    local salt = 0
    local spreader = { spec_saltSpreader = { fillUnitIndex = 1 }, getFillUnitFillLevel = function() return salt end,
        getOwnerFarmId = function() return 1 end, getLastSpeed = function() return 18 end,
        getIsActiveForInput = function() return false end }
    local area = { start = { x = 5, z = 5 }, width = { x = 5, z = -5 } }
    local a, b = SaltSpreader.processSaltSpreaderArea(spreader, area)
    assertEquals(a, 12)
    assertEquals(b, 34)
    assertEquals(countDone(job), 0, "empty")
    salt = 100
    SaltSpreader.processSaltSpreaderArea(spreader, area)
    assertEquals(countDone(job), 1)
end)

test("the map draws a road to salt down its middle", function()
    local world, tc = setup()
    world:load("src/util/TCVergeMap.lua")
    local job = addJob(tc, 2)
    local lines = TCVergeMap.getSectionLines(job.verge.sections[2])
    assertEquals(#lines, 1)
    assertEquals(lines[1].x1, 10)
    assertEquals(lines[1].x2, 20)
    assertEquals(lines[1].z1, 0)
end)

-- Save and sync -------------------------------------------------------------------------

test("a route goes through a stream and a save with its done sections and still no bands", function()
    local world, tc = setup()
    local job = addJob(tc, 3)
    job.verge.sections[2].done = true
    local stream = world:newStream()
    RV.writeStream(stream, job.verge)
    local xml = {}
    RV.saveToXML(xml, "job.verge", job.verge)
    for _, read in ipairs({ RV.readStream(stream), RV.loadFromXML(xml, "job.verge") }) do
        assertEquals(#read.sections, 3)
        assertTrue(read.sections[2].done and not read.sections[1].done)
        assertEquals(read.sections[1].points[2].bands, nil)
    end

    tc.RoadSalting.lastPeriodIndex, tc.RoadSalting.lastCentre = 22, { x = 5, z = -6 }
    local save = {}
    tc.RoadSalting:saveToXmlFile(save)
    local loaded = RS.new()
    loaded:loadFromXMLFile(save)
    assertEquals(loaded.lastPeriodIndex, 22)
    assertEquals(loaded.lastCentre.z, -6)
end)
