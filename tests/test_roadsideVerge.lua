-- 222: the council's roadside verge cutting (TheContractorRoadsideVerges):
-- which scanned verges count, segments and the area picked, sections, the
-- cells measured and when a section and the job are done, where the job's
-- farm may mow, the cuttings tidied once it's done, the price, the offer to every company (the first to accept
-- takes it), when it's made, and the verge through the wire and a save.
-- The roads are made up: a road along +x at z = 0, a sample every 10 m.

local GRASS, WHEAT = 1, 2

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    world:load("src/util/TCVergeScan.lua")
    world:load("src/util/TCHedges.lua")
    world:load("src/business/RoadsideVerges.lua")
    TheContractorInbox = { getCustomerNamedArgs = function(message) return message.args end }
    TheContractorJobGeneration = { isGrass = function(index) return index == GRASS end,
        isTypeWanted = function() return true end }
    TheContractorJob = { STATE = { OFFERED = "offered", ACCEPTED = "accepted" } }
    -- The fieldWorkDone setting at its default.
    TCJobProgress = { getSuccessFactor = function() return 0.98 end }

    -- What grows where: world.ground(x, z) -> fruitIndex, growthState.
    -- State 3 is ready to cut, 1 is cut, 2 still growing.
    world.ground = function() return GRASS, 3 end
    FSDensityMapUtil = { getFruitTypeIndexAtWorldPos = function(x, z) return world.ground(x, z) end }
    g_fruitTypeManager = { getFruitTypeByIndex = function(_, index)
        return {
            getIsHarvestable = function(_, state) return state == 3 end,
            getIsCut = function(_, state) return state == 1 end,
        }
    end }
    return world
end

-- A scanned sample at x along the road, with a band on each side given
-- (sides = { [-1] = band or nil, [1] = band or nil }).
local function sample(x, splineIndex, sides, extra)
    local s = { x = x, y = 0, z = 0, dirX = 1, dirZ = 0, splineIndex = splineIndex or 1, sides = {} }
    for _, side in ipairs(TCVergeScan.SIDES) do
        s.sides[side] = { cells = {}, unmowable = {}, band = sides ~= nil and sides[side] or nil }
    end
    for key, value in pairs(extra or {}) do
        s[key] = value
    end
    return s
end

local function band(land, cuttable, count)
    return { inner = 4, outer = 7, width = 3, count = count or 6, cuttable = cuttable or 6, fruits = { [GRASS] = 6 },
        land = land or TCVergeScan.LAND_UNOWNED }
end

-- n samples along the road from x0, each with a band on side 1.
local function road(n, x0, splineIndex, makeBand)
    local samples = {}
    for i = 0, n - 1 do
        table.insert(samples, sample((x0 or 0) + i * 10, splineIndex, { [1] = (makeBand or band)() }))
    end
    return samples
end

-- A verge of one straight segment: n points from x0, bands 4-7 m out on
-- side 1, or on each side listed (sides), split into sections. edit(points)
-- can change the points before they're split.
local function verge(n, x0, sides, edit)
    local points = {}
    for i = 0, n - 1 do
        local bands = {}
        for _, side in ipairs(sides or { 1 }) do
            bands[side] = { inner = 4, outer = 7 }
        end
        table.insert(points, { x = (x0 or 0) + i * 10, z = 0, dirX = 1, dirZ = 0, bands = bands })
    end
    if edit ~= nil then
        edit(points)
    end
    local sections = TheContractorRoadsideVerges.splitSections({ { points = points, length = (n - 1) * 10 } })
    return { offerId = 1, metres = (n - 1) * 10, sections = sections }
end

-- Which verge counts ---------------------------------------------------------------

test("a band counts only on unowned land or none, and mostly ready to cut", function()
    setup()
    local RV = TheContractorRoadsideVerges
    assertTrue(RV.isEligibleBand(band(TCVergeScan.LAND_UNOWNED)), "unowned")
    assertTrue(RV.isEligibleBand(band(TCVergeScan.LAND_NONE)), "no farmland")
    assertTrue(not RV.isEligibleBand(band(TCVergeScan.LAND_OWNED)), "a farm's")
    assertTrue(not RV.isEligibleBand(band(TCVergeScan.LAND_NOT_BUYABLE)), "not buyable")
    assertTrue(RV.isEligibleBand(band(nil, 5, 6)), "5 of 6 ready")
    assertTrue(not RV.isEligibleBand(band(nil, 4, 6)), "4 of 6 ready")
    assertTrue(not RV.isEligibleBand(nil), "no band")
end)

test("a segment is a road piece's run of verge, a gateway let through, at least 50 m", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local samples = road(6, 0, 1)
    -- A gateway (one sample), then more verge: one segment.
    table.insert(samples, sample(60, 1, nil))
    for _, s in ipairs(road(3, 70, 1)) do
        table.insert(samples, s)
    end
    -- Two without: the segment ends; a short run after it is too short.
    table.insert(samples, sample(100, 1, nil))
    table.insert(samples, sample(110, 1, nil))
    for _, s in ipairs(road(4, 120, 1)) do
        table.insert(samples, s)
    end
    local segments = RV.buildSegments(samples)
    assertEquals(1, #segments)
    assertEquals(90, segments[1].length)
    assertEquals(10, #segments[1].points)
    assertEquals(nil, segments[1].points[7].bands)
    assertEquals(4 + TheContractorRoadsideVerges.MAX_BAND_WIDTH, segments[1].points[1].bands[1].outer)
    assertEquals(nil, segments[1].points[1].bands[-1])
end)

test("bridges, a road's second lane and another spline break a segment", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local samples = road(8, 0, 1)
    samples[4].bridge = true
    samples[5].duplicate = true
    for _, s in ipairs(road(7, 0, 2)) do
        table.insert(samples, s)
    end
    local segments = RV.buildSegments(samples)
    -- 0-20 m is too short; 50-70 m too; spline 2 is its own 60 m.
    assertEquals(1, #segments)
    assertEquals(2, segments[1].splineIndex)
    assertEquals(60, segments[1].length)
end)

-- The area ----------------------------------------------------------------------------

local function segmentAt(x, length, splineIndex)
    local points = {}
    for i = 0, length / 10 do
        table.insert(points, { x = x + i * 10, z = 0, dirX = 1, dirZ = 0, bands = { [1] = { inner = 4, outer = 7 } } })
    end
    return { splineIndex = splineIndex, points = points, length = length }
end

test("the area takes the nearest segments within its radius until the total, the last cut short", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local segments = {
        segmentAt(0, 300, 1),
        segmentAt(1000, 300, 2),
        segmentAt(500, 300, 3),
        segmentAt(RV.AREA_RADIUS + 500, 1000, 4),
    }
    local chosen, metres = RV.pickArea(segments, 0, 0, 700)
    assertEquals(700, metres)
    assertEquals(3, #chosen)
    assertEquals(1, chosen[1].splineIndex)
    assertEquals(3, chosen[2].splineIndex)
    assertEquals(2, chosen[3].splineIndex)
    assertEquals(100, chosen[3].length)
end)

test("too little verge near the point is no area; a remainder under 50 m isn't taken", function()
    setup()
    local RV = TheContractorRoadsideVerges
    assertEquals(nil, RV.pickArea({ segmentAt(0, 300, 1) }, 0, 0, 1000))
    local chosen, metres = RV.pickArea({ segmentAt(0, 300, 1), segmentAt(400, 300, 2) }, 0, 0, 640)
    assertEquals(600, metres)
    assertEquals(2, #chosen)
end)

test("an offer takes the first point with the whole total, else the nearest it, down to the floor", function()
    setup()
    local RV = TheContractorRoadsideVerges
    -- 600 m round (0, 0), 900 m round (10000, 0), 1200 m round (20000, 0).
    local segments = {
        segmentAt(0, 600, 1),
        segmentAt(10000, 900, 2),
        segmentAt(20000, 1200, 3),
    }
    local at = function(x) return { x = x, z = 0 } end

    local chosen, metres, centre = RV.pickBestArea(segments, { at(0), at(10000), at(20000) }, 1200)
    assertEquals(1200, metres)
    assertEquals(20000, centre.x)
    assertEquals(3, chosen[1].splineIndex)

    _, metres, centre = RV.pickBestArea(segments, { at(0), at(10000) }, 1200)
    assertEquals(900, metres)
    assertEquals(10000, centre.x)

    local short = { segmentAt(0, 300, 1), segmentAt(10000, 450, 2) }
    assertEquals(nil, RV.pickBestArea(short, { at(0), at(10000) }, 1200))
end)

test("the total is 1 km to 2 km in 50 m steps; the last area's middle is tried last", function()
    setup()
    local RV = TheContractorRoadsideVerges
    assertTrue(RV.MIN_TOTAL < RV.MIN_TARGET, "the fallback floor is under the rolled range")
    assertEquals(RV.MIN_TARGET, RV.rollTarget(function() return 0 end))
    assertEquals(RV.MAX_TOTAL, RV.rollTarget(function() return 0.9999 end))
    assertEquals(0, RV.rollTarget(function() return 0.37 end) % RV.TOTAL_STEP)

    local segments = { segmentAt(0, 100, 1), segmentAt(5000, 100, 2) }
    local order = RV.getCentreOrder(segments, { x = 0, z = 0 }, function() return 0 end)
    assertEquals(2, #order)
    assertEquals(5050, order[1].x)
    assertEquals(50, order[2].x)
end)

-- Sections and cells --------------------------------------------------------------------

test("each side of a segment is its own sections, its run kept through a gateway, a short one left out", function()
    setup()
    local RV = TheContractorRoadsideVerges
    -- Side 1 the whole 60 m; side -1 from 0 to 20 m, then 50 to 60 m (too
    -- short); a gateway point at 30 m with no bands at all.
    local v = verge(7, 0, { -1, 1 }, function(points)
        points[4].bands = nil
        points[5].bands[-1] = nil
        points[6].bands[-1] = nil
    end)
    local bySide = { [-1] = {}, [1] = {} }
    for _, section in ipairs(v.sections) do
        table.insert(bySide[section.side], section)
    end
    -- 10 m sections: side -1's 0-20 m is two, side 1's 0-60 m six, the
    -- gateway point the end of one and the start of the next.
    assertEquals(2, #bySide[-1])
    assertEquals(0, bySide[-1][1].points[1].x)
    assertEquals(20, bySide[-1][2].points[2].x)
    assertEquals(6, #bySide[1])
    assertEquals(60, bySide[1][6].points[2].x)
    assertEquals(nil, bySide[1][3].points[2].bands)
    assertEquals(nil, bySide[1][4].points[1].bands)
end)

test("a segment splits into 10 m sections sharing their ends", function()
    setup()
    local RV = TheContractorRoadsideVerges
    -- 100 m: ten of 10 m, so a tree across one leaves only that one uncut.
    local sections = RV.splitSections({ segmentAt(0, 100, 1) })
    assertEquals(10, #sections)
    for i, section in ipairs(sections) do
        assertEquals(2, #section.points)
        assertEquals((i - 1) * 10, section.points[1].x)
        assertEquals(i * 10, section.points[2].x)
        assertTrue(not section.done, "not done")
    end
end)

test("cells lie across each band, every 2 m along and 0.5 m across, the same every time", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local section = verge(3).sections[1]
    local cells = RV.getCellPositions(section)
    -- 10 m: 5 along, 6 across (4.25 to 6.75), on the section's one side.
    assertEquals(30, #cells)
    for _, cell in ipairs(cells) do
        assertTrue(cell.z > 4 and cell.z < 7, "inside the band, on its side")
        assertTrue(cell.x > 0 and cell.x < 10, "along the stretch")
    end
    assertEquals(30, #RV.getCellPositions(section))
    assertEquals(cells[1].x, RV.getCellPositions(section)[1].x)
end)

test("ready grass is to cut, anything else isn't, and a section's done at 70% of it", function()
    local world = setup()
    local RV = TheContractorRoadsideVerges
    local v = verge(3)
    local section = v.sections[1]
    -- Wheat on the far side (z < 0): nothing to do there.
    world.ground = function(x, z)
        if z < 0 then
            return WHEAT, 3
        end
        return GRASS, 3
    end
    RV.classifySection(section, false)
    local targets, done = RV.countSection(section)
    assertEquals(30, targets)
    assertEquals(0, done)
    assertTrue(not RV.isSectionDone(section), "nothing cut")

    -- Cut some of its cells, leaving the rest standing.
    local positions = RV.getCellPositions(section)
    local function cutAllBut(spare)
        local spared = {}
        for i, state in ipairs(section.cells) do
            if state == RV.CELL_TARGET and #spared < spare then
                spared[#spared + 1] = positions[i]
            end
        end
        world.ground = function(x, z)
            for _, cell in ipairs(spared) do
                if x == cell.x and z == cell.z then
                    return GRASS, 3
                end
            end
            return GRASS, 1
        end
        RV.checkSection(section)
    end
    cutAllBut(10)
    assertEquals(20, select(2, RV.countSection(section)))
    assertTrue(not RV.isSectionDone(section), "20 of 30")
    cutAllBut(9)
    assertEquals(21, select(2, RV.countSection(section)))
    assertTrue(RV.isSectionDone(section), "21 of 30")

    -- Grown back afterwards: still cut.
    world.ground = function() return GRASS, 3 end
    RV.checkSection(section)
    assertEquals(21, select(2, RV.countSection(section)))
end)

test("the job's progress is its sections done, 95% of them reading as all at the setting's default", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local v = { sections = {} }
    for i = 1, 20 do
        v.sections[i] = { done = i <= 18 }
    end
    -- 18 of 20 against 95% of 20 (19).
    assertNear(18 / 19, RV.getCompletion(v, 0.98), 0.0001)
    v.sections[19].done = true
    assertEquals(1, RV.getCompletion(v, 0.98))
    -- A lower field work setting lowers it in proportion: at 90%, 18 do.
    v.sections[19].done = false
    assertNear(RV.JOB_DONE_SHARE * 0.9 / 0.98, RV.getJobDoneShare(0.9), 0.0001)
    assertEquals(1, RV.getCompletion(v, 0.9))
    -- Never more than all of them, whatever the setting.
    assertEquals(1, RV.getJobDoneShare(1.2))
    assertTrue(RV.isSectionDone({ cells = { "-", "-" } }), "nothing to cut")
    assertEquals(1, RV.getCompletion({ sections = {} }))
end)

test("progress looks at a few undone sections at a time and tells every machine as one's done", function()
    local world = setup()
    local RV = TheContractorRoadsideVerges
    RV.SECTIONS_PER_POLL = 2
    local v = verge(7)
    assertEquals(6, #v.sections)
    for _, section in ipairs(v.sections) do
        RV.classifySection(section, false)
    end
    local job = { farmId = 1, id = 9, verge = v }
    g_currentMission.TheContractor.Jobs = { getJob = function() return job end }
    local sent = {}
    g_server = { broadcastEvent = function(_, event) table.insert(sent, event) end }
    TCVergeSectionEvent = { new = function(farmId, jobId, index) return { farmId = farmId, jobId = jobId, index = index } end }

    -- The first two sections cut.
    world.ground = function(x) return GRASS, x < 20 and 1 or 3 end
    RV.getJobCompletion(job)
    assertTrue(v.sections[1].done and v.sections[2].done, "first two done")
    assertEquals(2, #sent)
    assertEquals(2, sent[2].index)
    -- Next time it moves on to the next two.
    RV.getJobCompletion(job)
    assertEquals(4, v.pollIndex)
    assertEquals(2, #sent)
    local left, total = RV.getSectionsLeft(v)
    assertEquals(4, left)
    assertEquals(6, total)
end)

test("the sections near a mower are looked at every time, so a stretch goes green as it's mown", function()
    local world = setup()
    local RV = TheContractorRoadsideVerges
    RV.SECTIONS_PER_POLL = 1
    -- 30 sections of 10 m, 0 to 300 m, all mown already.
    local v = verge(31)
    for _, section in ipairs(v.sections) do
        RV.classifySection(section, false)
    end
    local job = { farmId = 1, id = 9, verge = v }
    g_currentMission.TheContractor.Jobs = { getJob = function() return job end }
    g_server = { broadcastEvent = function() end }
    TCVergeSectionEvent = { new = function() return {} end }
    world.ground = function() return GRASS, 1 end

    -- A mower at 200 m, a tractor (no mower) at 50 m.
    getWorldTranslation = function(node) return node.x, 0, node.z end
    g_currentMission.vehicleSystem.vehicles = {
        { spec_mower = {}, rootNode = { x = 200, z = 5 } },
        { rootNode = { x = 50, z = 5 } },
    }
    RV.getJobCompletion(job)
    -- Within 25 m of the mower: the sections from 170-180 to 220-230 m,
    -- plus the one looked at in turn (the first).
    local done = {}
    for index, section in ipairs(v.sections) do
        if section.done then
            table.insert(done, index)
        end
    end
    assertEquals(7, #done)
    assertEquals(1, done[1])
    assertEquals(18, done[2])
    assertEquals(23, done[7])
    assertTrue(not v.sections[6].done, "the tractor's no mower")
end)

-- Where the farm may mow --------------------------------------------------------------

test("the job's verge is beside its road out to the band's edge, on a side with a band, along its sections", function()
    setup()
    local RV = TheContractorRoadsideVerges
    -- Side -1's verge stops at 30 m.
    local v = verge(8, 0, { -1, 1 }, function(points)
        for i = 5, 8 do
            points[i].bands[-1] = nil
        end
    end)
    assertTrue(RV.isOnVerge(v, 5, 6), "on the verge")
    assertTrue(RV.isOnVerge(v, 5, -6), "the other side's verge")
    assertTrue(RV.isOnVerge(v, 5, 1), "from the road")
    assertTrue(RV.isOnVerge(v, 5, 7.8), "within the margin")
    assertTrue(not RV.isOnVerge(v, 5, 9), "past the band")
    assertTrue(not RV.isOnVerge(v, 45, -6), "a side with no band")
    assertTrue(RV.isOnVerge(v, 45, 6), "the side with one")
    assertTrue(not RV.isOnVerge(v, 80, 6), "past the end")
    assertTrue(not RV.isOnVerge(v, -5, 6), "before the start")
end)

test("the marker's on the nearest section still to cut", function()
    setup()
    local RV = TheContractorRoadsideVerges
    -- 3 sections: 0-10, 10-20, 20-30 m.
    local v = verge(4)
    assertEquals(3, #v.sections)
    v.sections[3].done = true
    local spot = RV.getSpotFor(v, 200, 0)
    assertEquals(10, spot.x)
    assertEquals(RV.SPOT_RADIUS, spot.radius)
    assertEquals(0, RV.getSpotFor(v, nil, nil).x)
    v.sections[1].done, v.sections[2].done = true, true
    assertEquals(0, RV.getSpotFor(v, 200, 0).x)
end)

-- Tidying up ---------------------------------------------------------------------------

test("once it's done, every grass windrow goes from the road's middle to past the band, nothing else", function()
    local world = setup()
    local RV = TheContractorRoadsideVerges
    -- Grass's windrows are 10 (fresh) and 11 (dry); a second grass crop
    -- shares the dry one; wheat has none.
    local windrows = { [GRASS] = { fresh = 10, dry = 11 }, [3] = { fresh = 12, dry = 11 } }
    TheContractorJobGeneration.getGrassWindrows = function(index) return windrows[index] end
    g_fruitTypeManager.getFruitTypes = function()
        return { { index = GRASS }, { index = WHEAT }, { index = 3 } }
    end
    local removed = {}
    DensityMapHeightUtil = {}
    RV.removeHeap = function(area, fillTypeIndex)
        table.insert(removed, { area = area, fillTypeIndex = fillTypeIndex })
        return 100
    end
    RV.findHeapFillType = function() return 10 end

    -- Bands 4-7 m out on side 1 (+z) and -1 (-z), 0-20 m along.
    local job = { id = 5, farmId = 1, verge = verge(3, 0, { -1, 1 }) }
    local areas = RV.getClearAreas(job.verge)
    -- Two stretches a side.
    assertEquals(4, #areas)
    local reach = 7 + RV.CLEAR_MARGIN
    local sideZ = {}
    for _, area in ipairs(areas) do
        assertNear(0, area.z0, 0.001)
        assertNear(area.x0, area.x2, 0.001)
        assertNear(10 + 2 * RV.CLEAR_MARGIN, area.x1 - area.x0, 0.001)
        sideZ[area.z2 > 0 and 1 or -1] = math.abs(area.z2)
    end
    assertNear(reach, sideZ[1], 0.001)
    assertNear(reach, sideZ[-1], 0.001)
    assertNear(-RV.CLEAR_MARGIN, areas[1].x0, 0.001)

    TheContractorRoadsideVerges.new():onJobCompleted(job)
    -- Each area once for each of the three windrows.
    assertEquals(12, #removed)
    local byType = {}
    for _, call in ipairs(removed) do
        byType[call.fillTypeIndex] = (byType[call.fillTypeIndex] or 0) + 1
    end
    assertEquals(4, byType[10])
    assertEquals(4, byType[11])
    assertEquals(4, byType[12])
    assertEquals(nil, byType[WHEAT])
end)

test("tidying up only covers a section's own side", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local areas = RV.getClearAreas(verge(3, 0, { 1 }))
    assertEquals(2, #areas)
    for _, area in ipairs(areas) do
        assertTrue(area.z2 > 0, "the side with verge")
    end
end)

-- Price ---------------------------------------------------------------------------------

test("it pays by the metre of road, never under the minimum, by the job pay setting", function()
    setup()
    local RV = TheContractorRoadsideVerges
    assertEquals(RV.MIN_PAY, RV.getPrice(100, 1))
    assertEquals(RV.RATE_PER_METRE * 1200, RV.getPrice(1200, 1))
    assertEquals(math.floor(RV.RATE_PER_METRE * 1200 * 1.5), RV.getPrice(1200, 1.5))
end)

-- The offer -----------------------------------------------------------------------------

local function offerSetup()
    local world = setup()
    local RV = TheContractorRoadsideVerges
    local tc = g_currentMission.TheContractor
    world.farms = { { farmId = 1 }, { farmId = 2 }, { farmId = 3 } }
    world.companies = { [1] = true, [2] = true }
    tc.Company = { hasCompany = function(_, farmId) return world.companies[farmId] == true end }
    tc.Settings = { getJobPayMultiplier = function() return 1 end }
    world.created, world.messages, world.removed = {}, {}, {}
    world.jobs = {}
    tc.Jobs = {
        createJob = function(_, farmId, jobType, fieldId, skill, period, day, price, equipment, crop, deadlineDay, ...)
            local args = { ... }
            local job = { id = #world.created + 1, farmId = farmId, jobType = jobType, fieldId = fieldId,
                price = price, deadlineDay = deadlineDay, verge = args[16], state = TheContractorJob.STATE.OFFERED,
                getPrice = function(self) return self.price end }
            table.insert(world.created, job)
            world.jobs[farmId] = world.jobs[farmId] or {}
            table.insert(world.jobs[farmId], job)
            return job
        end,
        getAllJobs = function(_, farmId) return world.jobs[farmId] or {} end,
        removeJob = function(_, job) table.insert(world.removed, job) end,
    }
    tc.Inbox = { postMessage = function(_, farmId, kind, titleKey, bodyKey, args, actions, payload)
        table.insert(world.messages, { farmId = farmId, kind = kind, bodyKey = bodyKey, args = args, payload = payload })
    end }
    g_currentMission.environment = { currentMonotonicDay = 100, daysPerPeriod = 3, currentDayInPeriod = 1,
        currentPeriod = 3 }
    TCCalendar = {
        getPeriodFromDay = function() return 3 end,
        getDayInPeriodFromDay = function() return 3 end,
        getMonth = function(period) return period + 2 end,
        getPeriodIndex = function() return world.periodIndex or 3 end,
    }
    RV.findNearestField = function() return { getId = function() return 12 end, getName = function() return "12" end } end
    -- 1,200 m of verge along one road.
    TCVergeScan.scan = function() return road(121, 0, 1) end
    tc.RoadsideVerges = RV.new()
    return world, tc
end

test("one offer goes to every company, each its own copy of the same verge, due at the month's end", function()
    local world, tc = offerSetup()
    local RV = TheContractorRoadsideVerges
    local text, offered = tc.RoadsideVerges:makeOffer(function() return 0.5 end)
    assertTrue(offered, text)
    assertEquals(2, #world.created)
    local a, b = world.created[1], world.created[2]
    assertEquals(1, a.farmId)
    assertEquals(2, b.farmId)
    assertEquals(RV.JOB_TYPE, a.jobType)
    assertEquals(12, a.fieldId)
    assertEquals(102, a.deadlineDay)
    assertEquals(a.verge.offerId, b.verge.offerId)
    assertTrue(a.verge ~= b.verge and a.verge.sections[1].cells ~= b.verge.sections[1].cells, "copies")
    assertEquals(a.verge.metres, a.workTotal)
    assertEquals(RV.getPrice(a.verge.metres, 1), a.price)
    assertTrue(a.verge.metres >= RV.MIN_TOTAL and a.verge.metres <= RV.MAX_TOTAL, "a total in range")
    assertEquals(2, #world.messages)
    assertEquals(RV.MESSAGE_KIND, world.messages[1].kind)
    assertEquals("tc_verge_offerBody", world.messages[1].bodyKey)
    assertEquals("$distance_" .. a.verge.metres, world.messages[1].args[2])
    assertEquals("$money_" .. a.price, world.messages[1].args[3])
    assertEquals(b.id, world.messages[2].payload.jobId)
    assertEquals(2, tc.RoadsideVerges.nextOfferId)
end)

test("no verge, or no company, is no offer", function()
    local world, tc = offerSetup()
    TCVergeScan.scan = function() return road(30, 0, 1) end
    local _, offered = tc.RoadsideVerges:makeOffer()
    assertTrue(not offered, "300 m isn't enough")
    world.companies = {}
    TCVergeScan.scan = function() return road(121, 0, 1) end
    _, offered = tc.RoadsideVerges:makeOffer()
    assertTrue(not offered, "nobody to offer it to")
    assertEquals(0, #world.created)
end)

test("the first company to accept takes it, and the others' copies go", function()
    local world, tc = offerSetup()
    world.companies[3] = true
    tc.RoadsideVerges:makeOffer()
    local first = world.created[2]
    first.state = TheContractorJob.STATE.ACCEPTED
    tc.RoadsideVerges:onJobAccepted(first)
    assertEquals(2, #world.removed)
    assertEquals(1, world.removed[1].farmId)
    assertEquals(3, world.removed[2].farmId)
end)

test("the offer comes on the first day of May and October, once a month", function()
    local world, tc = offerSetup()
    local env = g_currentMission.environment
    local count = 0
    tc.RoadsideVerges.makeOffer = function() count = count + 1 return "", true end
    -- Period 3 is May.
    env.currentDayInPeriod = 2
    tc.RoadsideVerges:onDayChanged()
    assertEquals(0, count)
    env.currentDayInPeriod = 1
    tc.RoadsideVerges:onDayChanged()
    tc.RoadsideVerges:onDayChanged()
    assertEquals(1, count)
    -- June: nothing.
    env.currentPeriod, world.periodIndex = 4, 4
    tc.RoadsideVerges:onDayChanged()
    assertEquals(1, count)
    -- October.
    env.currentPeriod, world.periodIndex = 8, 8
    tc.RoadsideVerges:onDayChanged()
    assertEquals(2, count)
end)

-- Wire and save -----------------------------------------------------------------------

test("a verge streams its points, bands and done sections, never its cells", function()
    local world = setup()
    local RV = TheContractorRoadsideVerges
    local v = verge(11, 0, { -1, 1 })
    v.sections[2].done = true
    for _, section in ipairs(v.sections) do
        RV.classifySection(section, false)
    end
    local stream = world:newStream()
    RV.writeStream(stream, v)
    RV.writeStream(stream, nil)
    local read = RV.readStream(stream)
    assertEquals(nil, RV.readStream(stream))
    assertEquals(v.offerId, read.offerId)
    assertEquals(v.metres, read.metres)
    -- 10 a side, side -1's first.
    assertEquals(20, #read.sections)
    assertTrue(read.sections[2].done and not read.sections[1].done, "done flags")
    assertEquals(-1, read.sections[1].side)
    assertEquals(1, read.sections[11].side)
    assertEquals(2, #read.sections[1].points)
    assertNear(7, read.sections[1].points[2].bands[-1].outer, 0.001)
    assertEquals(nil, read.sections[1].cells)
end)

test("a save keeps the verge and its cells; cells that no longer fit are read from the ground", function()
    local world = setup()
    local RV = TheContractorRoadsideVerges
    local v = verge(11)
    for _, section in ipairs(v.sections) do
        RV.classifySection(section, false)
    end
    v.sections[1].cells[1] = RV.CELL_DONE
    v.sections[2].done = true
    local xml = {}
    RV.saveToXML(xml, "job.verge", v)
    assertEquals(nil, RV.loadFromXML(xml, "job.other"))
    local loaded = RV.loadFromXML(xml, "job.verge")
    assertEquals(v.metres, loaded.metres)
    assertEquals(10, #loaded.sections)
    assertTrue(loaded.sections[2].done, "done kept")
    assertEquals(1, loaded.sections[1].side)
    RV.ensureCells(loaded)
    assertEquals(RV.CELL_DONE, loaded.sections[1].cells[1])
    assertEquals(#v.sections[1].cells, #loaded.sections[1].cells)

    -- A saved string of the wrong length: cut grass reads as done.
    local again = RV.loadFromXML(xml, "job.verge")
    again.sections[1].savedCells = "tt"
    world.ground = function() return GRASS, 1 end
    RV.ensureCells(again)
    assertEquals(RV.CELL_DONE, again.sections[1].cells[1])
end)

test("the subsystem saves its next offer id and the last offer's month and middle", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local verges = RV.new()
    verges.nextOfferId, verges.lastPeriodIndex, verges.lastCentre = 4, 15, { x = 10, z = -20 }
    local xml = {}
    verges:saveToXmlFile(xml)
    local loaded = RV.new()
    loaded:loadFromXMLFile(xml)
    assertEquals(4, loaded.nextOfferId)
    assertEquals(15, loaded.lastPeriodIndex)
    assertEquals(-20, loaded.lastCentre.z)
end)

-- Field access and the mission map ---------------------------------------------------

test("the job's farm may mow its verge while it's taken on, nothing else and nowhere else", function()
    local world = setup()
    local RV = TheContractorRoadsideVerges
    TheContractorJobGeneration.JOB_TYPES = { [RV.JOB_TYPE] = { offField = true, workAreaTypes = { "MOWER" } } }
    WorkAreaType = { MOWER = 7, SOWINGMACHINE = 3 }
    MissionManager = {}
    world:load("src/business/Job.lua")
    world:load("src/util/TCFieldAccess.lua")
    world:load("src/util/TCJobFieldMask.lua")
    g_farmlandManager = { getFarmlandIdAtWorldPosition = function() return 0 end }
    -- The field it's named by: never worked for it.
    g_fieldManager = { getFieldById = function() error("the named field was looked at") end }

    local job = TheContractorJob.new(5, 1, RV.JOB_TYPE, 12, 1, 1, 1, 1500)
    job.verge = verge(6)
    local jobs = { job }
    g_currentMission.TheContractor.Jobs = { getAllJobs = function(_, farmId)
        return farmId == 1 and jobs or {}
    end }

    job.state = TheContractorJob.STATE.OFFERED
    TCFieldAccess.refresh()
    assertTrue(not TCFieldAccess.isJobSiteAt(1, 5, 6, WorkAreaType.MOWER), "not before it's taken on")

    job.state = TheContractorJob.STATE.ALLOCATED
    TCFieldAccess.refresh()
    assertTrue(TCFieldAccess.isJobSiteAt(1, 5, 6, WorkAreaType.MOWER), "mowing its verge")
    assertTrue(not TCFieldAccess.isJobSiteAt(1, 5, 6, WorkAreaType.SOWINGMACHINE), "nothing but mowing")
    assertTrue(not TCFieldAccess.isJobSiteAt(1, 5, 12, WorkAreaType.MOWER), "off the verge")
    assertTrue(not TCFieldAccess.isJobSiteAt(2, 5, 6, WorkAreaType.MOWER), "another farm")
    assertTrue(not TCFieldAccess.isJobSiteAt(1, 5, 6, WorkAreaType.MOWER, true), "not a customer's field's work")

    -- Its named field is never put on the mission map.
    g_server = {}
    g_missionManager = { missionMap = {}, missionMapNumChannels = 4,
        setMissionMapActiveMissionId = function() error("the named field was masked") end }
    TCJobFieldMask.refresh()
end)

test("the map draws each side's line down the middle of its band, and none where a side has none", function()
    local world = setup()
    world:load("src/util/TCVergeMap.lua")
    local section = { points = {
        { x = 0, z = 0, dirX = 1, dirZ = 0, bands = { [1] = { inner = 4, outer = 8 } } },
        { x = 10, z = 0, dirX = 1, dirZ = 0 },
        { x = 20, z = 0, dirX = 1, dirZ = 0, bands = { [1] = { inner = 4, outer = 8 }, [-1] = { inner = 3, outer = 5 } } },
    } }
    local lines = TCVergeMap.getSectionLines(section)
    -- Side 1 on both stretches; side -1 only on the second, where the
    -- gateway point takes its neighbour's bands. None on the first's side -1.
    assertEquals(3, #lines)
    assertEquals(6, lines[1].z1)
    assertEquals(-4, lines[2].z1)
    assertEquals(-4, lines[2].z2)
    assertEquals(6, lines[3].z2)
    assertEquals(20, lines[3].x2)
end)

test("the map's lines are drawn once over another mod's drawFields, whether it calls the class's or not", function()
    local world = setup()
    world:load("src/util/TCVergeMap.lua")
    local realDraw = TCVergeMap.draw
    local draws = 0
    TCVergeMap.draw = function(map)
        draws = draws + 1
        realDraw(map)
    end
    local callsThrough = true
    -- As FS25_minimapPlus: its own drawFields on the HUD's map, calling the
    -- class's (where our hook is) only off the minimap.
    local map = {}
    map.drawFields = function(self)
        if callsThrough then
            TCVergeMap.draw(self)
        end
    end
    TCVergeMap.installInstanceHook(map)
    TCVergeMap.installInstanceHook(map)
    map:drawFields()
    assertEquals(1, draws)
    callsThrough = false
    map:drawFields()
    assertEquals(2, draws)

    -- A map with no drawFields of its own is left to the class's hook.
    local plain = setmetatable({}, { __index = { drawFields = function() end } })
    TCVergeMap.installInstanceHook(plain)
    assertEquals(nil, rawget(plain, "drawFields"))
end)

test("a verge starting far out isn't the road's, and a wide one is cut down to a mower pass or two", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local wide = band()
    wide.inner, wide.outer = 5, 15
    local far = band()
    far.inner, far.outer = RV.MAX_BAND_INNER + 1, RV.MAX_BAND_INNER + 3
    local bands = RV.getSampleBands(sample(0, 1, { [1] = wide, [-1] = far }))
    assertEquals(5, bands[1].inner)
    assertEquals(5 + RV.MAX_BAND_WIDTH, bands[1].outer)
    assertEquals(nil, bands[-1])
end)

test("the guide draws every section still to cut within reach, one line down the middle of each side's strip", function()
    local world = setup()
    world:load("src/util/TCVergeMap.lua")
    world:load("src/util/TCVergeGuide.lua")
    -- 15 sections of 10 m, 0 to 150 m.
    local v = verge(16)
    local job = { verge = v }
    -- 20 m off the road at 70 m: points from 30 to 110 m are within 50 m,
    -- so the sections from 20-30 to 110-120 m.
    local picked = TCVergeGuide.pickSections({ job }, 70, 20)
    assertEquals(10, #picked)
    assertEquals(v.sections[3], picked[1])
    assertEquals(v.sections[12], picked[10])
    v.sections[5].done = true
    assertEquals(9, #TCVergeGuide.pickSections({ job }, 70, 20))
    assertEquals(0, #TCVergeGuide.pickSections({ job }, 70, TCVergeGuide.GUIDE_DISTANCE + 10))

    local lines = TCVergeGuide.getLines(v.sections[1])
    -- One stretch of 10 m, 5 pieces, on the section's side, down the
    -- middle of its band (4 to 7 m out).
    assertEquals(5, #lines)
    assertEquals(5.5, lines[1].a.z)
    assertEquals(2, lines[1].b.x)
end)

-- What stands on the verge --------------------------------------------------------------

-- A look whose rays hit at `offsets` (one per ray that hits, each its own
-- node) and whose box finds `objects` things, recording what it's asked.
local function fakeLook(offsets, objects)
    local look = { asked = {} }
    function look.castRays()
        local hits = {}
        for i, offset in ipairs(offsets or {}) do
            table.insert(hits, { offset = offset, node = "ray" .. i })
        end
        return hits
    end
    function look.countObjects(_, _, from, to, ignore)
        table.insert(look.asked, { from = from, to = to, ignore = ignore })
        return objects or 0
    end
    function look.isRowBlocked()
        return false
    end
    function look.getWaterOffset()
        return nil
    end
    return look
end

test("something most of a sample's rays hit runs along the road; fewer hits stand on their own", function()
    setup()
    local RV = TheContractorRoadsideVerges
    assertEquals(nil, RV.getLineOffset({ 5, 6 }))
    -- A post at 3 m in front of a fence at 6 m.
    assertEquals(6, RV.getLineOffset({ 6.1, 6, 6.2, 6, 3 }))
end)

test("a verge stops short of a wall or fence, goes if one's too near the road, and takes two trees but not three", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local s = sample(0, 1, nil)
    -- Nothing there.
    local outer, reason = RV.clearBand(s, 1, 4, 6.5, fakeLook())
    assertEquals(6.5, outer)
    assertEquals(nil, reason)
    -- A fence at 6.5 m: cut back short of it, its posts not counted as trees.
    local look = fakeLook({ 6.5, 6.5, 6.5, 6.5, 6.5 })
    outer, reason = RV.clearBand(s, 1, 4, 6.5, look)
    assertEquals(6.5 - RV.LINE_CLEARANCE, outer)
    assertEquals("trimmed", reason)
    assertTrue(look.asked[1].ignore.ray1 and look.asked[1].ignore.ray5, "the fence's own")
    assertEquals(outer + RV.OBSTACLE_OUTER_MARGIN, look.asked[1].to)
    -- A wall 4.5 m out leaves too little.
    outer, reason = RV.clearBand(s, 1, 4, 6.5, fakeLook({ 4.5, 4.5, 4.5 }))
    assertEquals(nil, outer)
    assertEquals("line", reason)
    -- Two trees on it: mown round. Three: left out.
    assertEquals(6.5, (RV.clearBand(s, 1, 4, 6.5, fakeLook({ 5 }, 2))))
    outer, reason = RV.clearBand(s, 1, 4, 6.5, fakeLook({ 5 }, 3))
    assertEquals(nil, outer)
    assertEquals("objects", reason)
end)

test("a segment breaks where the verge is walled off, and the offer counts why", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local samples = road(12, 0, 1)
    -- A wall right by the road from 50 to 60 m.
    local look = fakeLook()
    function look.castRays(sample)
        if sample.x >= 50 and sample.x <= 60 then
            return { { offset = 3, node = 1 }, { offset = 3, node = 1 }, { offset = 3, node = 1 } }
        end
        return {}
    end
    local stats = {}
    local segments = RV.buildSegments(samples, look, stats)
    -- 0-40 m is under 50 m; 70-110 m is 40 m: neither's a segment.
    assertEquals(0, #segments)
    assertEquals(2, stats.line)
    -- Without the wall it's one.
    assertEquals(1, #RV.buildSegments(samples, fakeLook(), {}))
    -- A fence set back cuts the band but keeps the segment.
    look = fakeLook({ 6, 6, 6 })
    stats = {}
    segments = RV.buildSegments(samples, look, stats)
    assertEquals(1, #segments)
    -- (Saved to a tenth of a metre.)
    assertNear(6 - RV.LINE_CLEARANCE, segments[1].points[1].bands[1].outer, 0.051)
    assertEquals(12, stats.trimmed)
end)

test("a verge stops short of water, and goes if it's too near the road", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local s = sample(0, 1, nil)
    local function wet(offset)
        local look = fakeLook()
        function look.getWaterOffset(_, _, _, to)
            return offset <= to and offset or nil
        end
        return look
    end
    local outer, reason = RV.clearBand(s, 1, 4, 6.5, wet(7))
    assertEquals(7 - RV.WATER_CLEARANCE, outer)
    assertEquals("trimmed", reason)
    outer, reason = RV.clearBand(s, 1, 4, 6.5, wet(5))
    assertEquals(nil, outer)
    assertEquals("water", reason)
    -- Far enough off already.
    outer, reason = RV.clearBand(s, 1, 4, 6.5, wet(6.5 + RV.WATER_CLEARANCE))
    assertEquals(6.5, outer)
    assertEquals(nil, reason)
end)

test("a gateway's gap is let through, one with water across it ends the segment", function()
    setup()
    local RV = TheContractorRoadsideVerges
    -- Reeds (no band) at 60 m.
    local samples = road(13, 0, 1)
    samples[7].sides[1].band = nil
    assertEquals(1, #RV.buildSegments(samples, fakeLook(), {}))
    local wetSide = 1
    local look = fakeLook()
    function look.getWaterOffset(at, side)
        return at.x == 60 and side == wetSide and 3 or nil
    end
    local segments = RV.buildSegments(samples, look, {})
    assertEquals(2, #segments)
    assertEquals(50, segments[1].points[#segments[1].points].x)
    assertEquals(70, segments[2].points[1].x)
    -- Water on the side with no verge is nothing to it.
    wetSide = -1
    assertEquals(1, #RV.buildSegments(samples, look, {}))
end)

test("water's found where its plane is over the ground, on the side it's on, not where it runs on under the ground", function()
    setup()
    local RV = TheContractorRoadsideVerges
    -- A bank: the ground falls below the water (at 0) past z = 5, and the
    -- water's plane covers everything.
    getTerrainHeightAtWorldPos = function(_, _, _, z) return 5 - z end
    g_currentMission.environmentAreaSystem = { getWaterYAtWorldPosition = function() return 0 end }
    local s = sample(0, 1, nil)
    local offset = RV.look.getWaterOffset(s, 1, 1.5, 8)
    assertTrue(offset ~= nil and offset > 5 and offset <= 5 + RV.WATER_STEP, "just past the edge")
    assertEquals(nil, RV.look.getWaterOffset(s, 1, 1.5, 5))
    assertEquals(nil, RV.look.getWaterOffset(s, -1, 1.5, 8))
    -- No water there at all.
    g_currentMission.environmentAreaSystem.getWaterYAtWorldPosition = function() return nil end
    assertEquals(nil, RV.look.getWaterOffset(s, 1, 1.5, 8))
end)

test("a row of cells with a tree in it is left out, not counted to cut", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local section = verge(3).sections[1]
    -- A tree 3 m along: the rows it stands in (the box reaches a metre
    -- either side) are those whose middle's within 2 m of it.
    local look = fakeLook()
    local asked = 0
    function look.isRowBlocked(x, z, dirX, dirZ, side, from, to)
        asked = asked + 1
        assertEquals(TCVergeScan.START_OFFSET, from)
        assertTrue(to > 6.75, "out past the outer cell")
        return math.abs(x - 3) < RV.CELL_ALONG * 0.5 + RV.OBSTACLE_ALONG_MARGIN
    end
    RV.classifySection(section, false, look)
    -- 5 rows (at 1, 3, 5, 7 and 9 m), asked once each: only the 3 m row's
    -- 6 cells go (the 1 and 5 m rows are just out of reach).
    assertEquals(5, asked)
    local targets = RV.countSection(section)
    assertEquals(24, targets)
    local blocked = 0
    for _, state in ipairs(section.cells) do
        if state == RV.CELL_BLOCKED then
            blocked = blocked + 1
        end
    end
    assertEquals(6, blocked)
    -- Saved and loaded as they are.
    assertEquals(section.cells[7], RV.decodeCells(RV.encodeCells(section.cells))[7])
end)

-- Hedges with no collision ---------------------------------------------------------------

test("a map's hedges are its hedge shapes with no collision, each its bounding sphere, a merged one left out", function()
    setup()
    -- A scene: a group holding two hedge pieces (one with a collision), a
    -- hedge merged into one big mesh, a wall and a hedge's group node.
    local nodes = {
        root = { children = { "group", "wall" } },
        group = { name = "hedgeSet01", children = { "h1", "h2", "merged" } },
        h1 = { name = "hedge01", shape = true, x = 10, z = 5, radius = 2.2 },
        h2 = { name = "Hedge02", shape = true, collision = true, x = 14, z = 5, radius = 2.2 },
        merged = { name = "hedgeLong", shape = true, x = 0, z = 0, radius = 120 },
        wall = { name = "wall01", shape = true, x = 20, z = 5, radius = 3 },
    }
    ClassIds = { SHAPE = 1 }
    getHasClassId = function(node) return nodes[node].shape == true end
    getName = function(node) return nodes[node].name end
    getHasCollision = function(node) return nodes[node].collision == true end
    getShapeWorldBoundingSphere = function(node) local n = nodes[node]; return n.x, 0, n.z, n.radius end
    getNumOfChildren = function(node) return #(nodes[node].children or {}) end
    getChildAt = function(node, i) return nodes[node].children[i + 1] end
    g_currentMission.maps = { "root" }
    local grid = TCHedges.getGrid()
    assertEquals(1, grid.count)
    local near = TCHedges.getNear(grid, 0, 0, 10)
    assertEquals(1, #near)
    assertEquals("h1", near[1].node)
    assertEquals(0, #TCHedges.getNear(grid, 200, 200, 10))
end)

test("a hedge along the road stops the verge short of it, as a wall does; one on the other side doesn't", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local s = sample(0, 1, nil)
    -- Pieces 4 m long (radius 2) every 4 m, their middles 7.5 m out on side 1.
    local hedges = {}
    for x = -8, 8, 4 do
        table.insert(hedges, { x = x, z = 7.5, radius = 2 })
    end
    local hits = RV.getHedgeHits(s, 1, TCVergeScan.START_OFFSET, 7.25, hedges)
    for k = 1, RV.OBSTACLE_SLICES do
        assertEquals(7.5 - TCHedges.HALF_WIDTH, hits[k].offset)
        assertTrue(hits[k].hedge, "a hedge's")
    end
    assertEquals(nil, next(RV.getHedgeHits(s, -1, TCVergeScan.START_OFFSET, 7.25, hedges)))
    -- Out of the rays' reach: nothing.
    assertEquals(nil, RV.getHedgeHits(s, 1, TCVergeScan.START_OFFSET, 6, hedges)[1])
    -- A short piece only reaches the slices near it.
    hits = RV.getHedgeHits(s, 1, TCVergeScan.START_OFFSET, 7.25, { { x = 4, z = 6, radius = 1 } })
    assertEquals(nil, hits[1])
    assertTrue(hits[5] ~= nil, "the slice 4 m along")
end)

test("a row of cells a hedge reaches into is left out, and one beyond the verge isn't", function()
    setup()
    local RV = TheContractorRoadsideVerges
    -- A row at x = 3 on side 1, looked at out to 7 m.
    assertTrue(RV.isRowHedged(3, 0, 1, 0, 1, 1.5, 7, { { x = 6, z = 6, radius = 1 } }), "in it")
    assertTrue(RV.isRowHedged(3, 0, 1, 0, 1, 1.5, 7, { { x = 3, z = 7.5, radius = 1 } }), "its near edge in reach")
    assertTrue(not RV.isRowHedged(3, 0, 1, 0, 1, 1.5, 7, { { x = 3, z = 9, radius = 1 } }), "beyond it")
    assertTrue(not RV.isRowHedged(3, 0, 1, 0, 1, 1.5, 7, { { x = 3, z = -5, radius = 1 } }), "the other side")
    assertTrue(not RV.isRowHedged(3, 0, 1, 0, 1, 1.5, 7, { { x = 10, z = 5, radius = 1 } }), "further along")
end)

-- Travel between segments ------------------------------------------------------------

test("the price adds the driving between segments, nearest end next, each driven to its far end", function()
    setup()
    local RV = TheContractorRoadsideVerges
    local function seg(x1, x2)
        return { points = { { x = x1, z = 0 }, { x = x2, z = 0 } } }
    end
    -- One segment: no driving between.
    assertEquals(0, RV.getTravelMetres({ seg(0, 100) }))
    -- 0-100, then 500-400 (its 400 end nearest: 300 m), driven to 500,
    -- then 1000-1100 (500 m): 800 m.
    assertEquals(800, RV.getTravelMetres({ seg(0, 100), seg(1000, 1100), seg(500, 400) }))
    assertEquals(math.floor((RV.RATE_PER_METRE * 1200 + RV.TRAVEL_RATE_PER_METRE * 800) * 0.8),
        RV.getPrice(1200, 0.8, 800))
    assertEquals(RV.getPrice(1200, 0.8), RV.getPrice(1200, 0.8, 0))
end)
