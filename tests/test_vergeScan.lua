-- 222's spike, TCVergeScan: finding the band of mowable grass beside a road
-- from a probe, where a side's walk stops, which splines count as the same
-- road, joining bands into stretches, and the counts behind the printout.
-- The verge is made up: a probe answering by offset from the road.

local function setup()
    local world = stubs.install()
    world:load("src/util/TCVergeScan.lua")
    return world
end

local GRASS, MEADOW = 1, 2

-- A road along +x at z = 0; side 1 is +z (getSidePoint: z + dirX * side * offset).
local function roadSample(x, splineIndex)
    return { x = x, y = 0, z = 0, dirX = 1, dirZ = 0, splineIndex = splineIndex or 1 }
end

-- cellAt(offset) -> cell, offset from the road's middle, either side.
local function probeFor(sample, cellAt)
    return function(x, z)
        local dx, dz = x - sample.x, z - sample.z
        return cellAt(math.sqrt(dx * dx + dz * dz))
    end
end

local function grass(cuttable)
    return { fruitIndex = GRASS, mowable = true, cuttable = cuttable == true, land = TCVergeScan.LAND_UNOWNED }
end

local function bare()
    return { land = TCVergeScan.LAND_UNOWNED }
end

test("the band is the run of mowable grass, from cell edge to cell edge", function()
    setup()
    local sample = roadSample(0)
    local profile = TCVergeScan.profileSide(sample, 1, probeFor(sample, function(offset)
        if offset >= 4 and offset <= 7 then
            return grass(offset <= 5)
        end
        return bare()
    end))
    local band = profile.band
    assertTrue(band ~= nil, "a band")
    assertNear(3.75, band.inner, 0.001)
    assertNear(7.25, band.outer, 0.001)
    assertNear(3.5, band.width, 0.001)
    assertEquals(7, band.count)
    assertEquals(7, band.fruits[GRASS])
    assertEquals(3, band.cuttable)
    assertEquals(TCVergeScan.LAND_UNOWNED, band.land)
    assertEquals(nil, profile.stoppedBy)
end)

test("a short gap inside the band is let through, a longer one ends it", function()
    setup()
    local sample = roadSample(0)
    -- One bare cell at 5.5: still one band to 7.
    local profile = TCVergeScan.profileSide(sample, 1, probeFor(sample, function(offset)
        if offset >= 4 and offset <= 7 and math.abs(offset - 5.5) > 0.01 then
            return grass()
        end
        return bare()
    end))
    assertNear(7.25, profile.band.outer, 0.001)
    assertEquals(6, profile.band.count)

    -- Bare from 5.5 to 7: the band ends at 5, the grass at 7.5+ isn't in it.
    profile = TCVergeScan.profileSide(sample, 1, probeFor(sample, function(offset)
        if (offset >= 4 and offset <= 5) or offset >= 7.5 then
            return grass()
        end
        return bare()
    end))
    assertNear(5.25, profile.band.outer, 0.001)
    assertEquals(3, profile.band.count)
end)

test("a band narrower than the least width doesn't count", function()
    setup()
    local sample = roadSample(0)
    local profile = TCVergeScan.profileSide(sample, 1, probeFor(sample, function(offset)
        if math.abs(offset - 4) < 0.01 then
            return grass()
        end
        return bare()
    end))
    assertEquals(nil, profile.band)
end)

test("a crop no mower cuts is counted beside the road, not as a band", function()
    setup()
    local sample = roadSample(0)
    local profile = TCVergeScan.profileSide(sample, 1, probeFor(sample, function(offset)
        if offset >= 3 and offset <= 6 then
            return { fruitIndex = MEADOW, mowable = false, land = TCVergeScan.LAND_NONE }
        end
        return bare()
    end))
    assertEquals(nil, profile.band)
    assertEquals(7, profile.unmowable[MEADOW])
end)

test("a field or another road stops the walk", function()
    setup()
    local sample = roadSample(0)
    local profile = TCVergeScan.profileSide(sample, 1, probeFor(sample, function(offset)
        if offset >= 6 then
            return { onField = true }
        end
        if offset >= 3 then
            return grass()
        end
        return bare()
    end))
    assertEquals("field", profile.stoppedBy)
    -- The field's edge ends the band.
    assertNear(5.75, profile.band.outer, 0.001)

    profile = TCVergeScan.profileSide(sample, 1, probeFor(sample, function(offset)
        if offset >= 5 then
            return { otherRoad = true }
        end
        return bare()
    end))
    assertEquals("road", profile.stoppedBy)
    assertEquals(nil, profile.band)
end)

test("the same spline nearby and a lane alongside are the same road, a crossing road isn't", function()
    setup()
    local own = roadSample(100, 1)
    assertTrue(TCVergeScan.isSameRoad(roadSample(110, 1), own), "own spline, next sample")
    assertTrue(not TCVergeScan.isSameRoad(roadSample(140, 1), own), "own spline, far along")
    -- The other lane, 3.5 m over, running back.
    local lane = { x = 100, z = 3.5, dirX = -1, dirZ = 0, splineIndex = 2 }
    assertTrue(TCVergeScan.isSameRoad(lane, own), "a lane alongside")
    local farLane = { x = 100, z = 12, dirX = 1, dirZ = 0, splineIndex = 2 }
    assertTrue(not TCVergeScan.isSameRoad(farLane, own), "too far over")
    local crossing = { x = 100, z = 3, dirX = 0, dirZ = 1, splineIndex = 3 }
    assertTrue(not TCVergeScan.isSameRoad(crossing, own), "a crossing road")
end)

-- A sample with a band (or none) on each side: sides = { [-1] = bool, [1] = bool }.
local function scanned(x, splineIndex, left, right, bridge)
    local sample = roadSample(x, splineIndex)
    sample.bridge = bridge == true
    local function profile(hasBand)
        return { cells = {}, unmowable = {}, band = hasBand and {
            inner = 4, outer = 7, width = 3, count = 6, cuttable = 2, fruits = { [GRASS] = 6 },
            land = TCVergeScan.LAND_NONE } or nil }
    end
    if not sample.bridge then
        sample.sides = { [-1] = profile(left), [1] = profile(right) }
    end
    return sample
end

test("neighbouring bands on a side make a stretch, a one-sample gap is let through", function()
    setup()
    local samples = {
        scanned(0, 1, true, true),
        scanned(10, 1, true, false),
        scanned(20, 1, true, true),
        scanned(30, 1, true, false),
        scanned(40, 1, false, false),
        scanned(50, 1, true, true),
    }
    local stretches = TCVergeScan.findStretches(samples)
    -- Side -1: 0-30 (40 is one gap, but 50 is the end, so it's let through: 0-50).
    -- Side 1: 0, gap at 10, 20, gaps at 30 and 40 (two: closed), 50 alone.
    assertEquals(3, #stretches)
    assertEquals(-1, stretches[1].side)
    assertEquals(50, stretches[1].length)
    assertEquals(1, stretches[1].first)
    assertEquals(6, stretches[1].last)
    assertNear(5.5 * -1, stretches[1].from.z, 0.001)
    assertEquals(1, stretches[2].side)
    assertEquals(20, stretches[2].length)
    assertEquals(0, stretches[3].length)
    assertEquals(6, stretches[3].first)
end)

test("a stretch ends at its spline's end and at a bridge's gap", function()
    setup()
    local samples = {
        scanned(0, 1, true, false),
        scanned(10, 1, true, false),
        scanned(0, 2, true, false),
        scanned(10, 2, false, false, true),
        scanned(20, 2, false, false, true),
        scanned(30, 2, true, false),
    }
    local stretches = TCVergeScan.findStretches(samples)
    assertEquals(3, #stretches)
    assertEquals(1, stretches[1].splineIndex)
    assertEquals(10, stretches[1].length)
    assertEquals(0, stretches[2].length)
    assertEquals(0, stretches[3].length)
end)

test("the summary counts sides, bands, crops, land and what stopped the walks", function()
    setup()
    local samples = {
        scanned(0, 1, true, true),
        scanned(10, 1, true, false),
        scanned(20, 1, false, false, true),
    }
    samples[2].sides[1].stoppedBy = "field"
    samples[2].sides[1].unmowable[MEADOW] = 3
    samples[1].sides[1].band.inner = 2
    samples[1].sides[1].band.land = TCVergeScan.LAND_OWNED
    local stretches = TCVergeScan.findStretches(samples)
    local summary = TCVergeScan.summarize(samples, stretches)
    assertEquals(3, summary.samples)
    assertEquals(1, summary.bridges)
    assertEquals(4, summary.sides)
    assertEquals(3, summary.withBand)
    assertEquals(18, summary.fruits[GRASS])
    assertEquals(3, summary.unmowable[MEADOW])
    assertEquals(18, summary.bandCells)
    assertEquals(6, summary.cuttableCells)
    assertEquals(2, summary.land[TCVergeScan.LAND_NONE])
    assertEquals(1, summary.land[TCVergeScan.LAND_OWNED])
    assertEquals(1, summary.stoppedBy.field)
    assertEquals(2, summary.inner.min)
    assertEquals(4, summary.inner.median)
    assertEquals(4, summary.inner.max)
    assertEquals(#stretches, summary.stretches)
    assertEquals(10, summary.stretchLength)
end)

test("a probe that leaves land out has it read once, at the band's middle", function()
    setup()
    local sample = roadSample(0)
    local asked = {}
    local profile = TCVergeScan.profileSide(sample, 1, probeFor(sample, function(offset)
        if offset >= 4 and offset <= 6 then
            return { fruitIndex = GRASS, mowable = true }
        end
        return {}
    end), function(x, z)
        table.insert(asked, { x = x, z = z })
        return TCVergeScan.LAND_NOT_BUYABLE
    end)
    assertEquals(TCVergeScan.LAND_NOT_BUYABLE, profile.band.land)
    assertEquals(1, #asked)
    -- Cells 4..6: the middle one is 5 m out on side 1 (+z).
    assertNear(5, asked[1].z, 0.001)
end)

test("222: a road with a spline per lane is walked from its lower-numbered lane only", function()
    setup()
    local samples = {
        roadSample(0, 1), roadSample(10, 1),
        -- The other lane, 3.5 m over and running back.
        { x = 0, z = 3.5, dirX = -1, dirZ = 0, splineIndex = 2 },
        { x = 10, z = 3.5, dirX = -1, dirZ = 0, splineIndex = 2 },
        -- A road crossing it.
        { x = 0, z = 3, dirX = 0, dirZ = 1, splineIndex = 3 },
    }
    TCVergeScan.markLaneDuplicates(samples)
    assertTrue(not samples[1].duplicate and not samples[2].duplicate, "the first lane")
    assertTrue(samples[3].duplicate and samples[4].duplicate, "the second lane")
    assertTrue(not samples[5].duplicate, "a crossing road")
end)
