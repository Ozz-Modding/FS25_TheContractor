-- 264, TCFieldScan: fields found from the ground alone. The ground is made
-- up: a function saying whether a spot is field.

local function setup()
    local world = stubs.install()
    world:load("src/util/TCFieldScan.lua")
    world:load("src/util/TCFieldScanDebug.lua")
    return world
end

local function rect(x1, z1, x2, z2)
    return function(x, z)
        return x > x1 and x < x2 and z > z1 and z < z2
    end
end

local function scanOf(size, isField)
    local scan = TCFieldScan.new(0, 0, size, size, isField)
    assertTrue(scan:run(), "done")
    return scan
end

local function outlineOf(x1, z1, x2, z2)
    return { { x = x1, z = z1 }, { x = x2, z = z1 }, { x = x2, z = z2 }, { x = x1, z = z2 } }
end

test("a square field is one patch with its four corners", function()
    setup()
    local scan = scanOf(120, rect(10, 10, 110, 110))
    assertEquals(#scan.patches, 1)
    local patch = scan.patches[1]
    assertNear(patch.areaHa, 1, 0.0001)
    assertNear(patch.outlineHa, 1, 0.0001)
    assertEquals(#patch.outline, 4)
    assertEquals(#patch.holes, 0)
    assertEquals(patch.slitOutline, nil)
end)

test("a field up to the edge of the box is traced whole", function()
    setup()
    local scan = scanOf(60, function() return true end)
    assertEquals(#scan.patches, 1)
    assertNear(scan.patches[1].outlineHa, 0.36, 0.0001)
end)

test("cells land on world positions, also below zero", function()
    setup()
    local scan = TCFieldScan.new(-80.4, -80.4, -10, -10, rect(-70, -60, -20, -30))
    scan:run()
    local outline = scan.patches[1].outline
    local minX, maxZ = math.huge, -math.huge
    for _, point in ipairs(outline) do
        minX, maxZ = math.min(minX, point.x), math.max(maxZ, point.z)
    end
    assertNear(minX, -70, 0.001)
    assertNear(maxZ, -30, 0.001)
end)

test("a track through a field makes two, the biggest first", function()
    setup()
    local field = rect(10, 10, 110, 110)
    local scan = scanOf(120, function(x, z)
        return field(x, z) and not (x > 40 and x < 44)
    end)
    assertEquals(#scan.patches, 2)
    assertNear(scan.patches[1].areaHa, 0.66, 0.0001)
    assertNear(scan.patches[2].areaHa, 0.3, 0.0001)
end)

test("a slanting track one cell wide still makes two", function()
    setup()
    local field = rect(10, 10, 110, 110)
    local scan = scanOf(120, function(x, z)
        return field(x, z) and math.floor(x) ~= math.floor(z)
    end)
    assertEquals(#scan.patches, 2)
end)

test("a join narrower than the smallest is a gap, one as wide isn't", function()
    setup()
    local field = rect(10, 10, 110, 110)
    local function joined(width)
        return function(x, z)
            return field(x, z) and (not (x > 50 and x < 54) or (z > 60 and z < 60 + width))
        end
    end
    assertEquals(#scanOf(120, joined(TCFieldScan.MIN_JOIN - 1)).patches, 2)
    assertEquals(#scanOf(120, joined(TCFieldScan.MIN_JOIN)).patches, 1)
end)

test("an L shape keeps its six corners", function()
    setup()
    local long, short = rect(10, 10, 40, 110), rect(10, 80, 110, 110)
    local scan = scanOf(120, function(x, z) return long(x, z) or short(x, z) end)
    assertEquals(#scan.patches, 1)
    assertEquals(#scan.patches[1].outline, 6)
    assertNear(scan.patches[1].outlineHa, 0.51, 0.0001)
end)

test("a slanting edge comes out straight, not as steps", function()
    setup()
    -- A diamond 100 m across.
    local scan = scanOf(120, function(x, z)
        return math.abs(x - 60) + math.abs(z - 60) < 50
    end)
    local patch = scan.patches[1]
    assertTrue(#patch.outline <= 8, "points: " .. #patch.outline)
    assertNear(patch.outlineHa, patch.areaHa, 0.005)
end)

test("a round field stays within its area and the most points", function()
    setup()
    local scan = scanOf(420, function(x, z)
        return (x - 210) ^ 2 + (z - 210) ^ 2 < 200 ^ 2
    end)
    local patch = scan.patches[1]
    assertNear(patch.outlineHa / (math.pi * 4), 1, 0.01)

    TCFieldScan.MAX_POINTS = 12
    scan = scanOf(420, function(x, z)
        return (x - 210) ^ 2 + (z - 210) ^ 2 < 200 ^ 2
    end)
    assertTrue(#scan.patches[1].outline <= 12)
end)

test("a hole is found, and slits leave it out of one polygon", function()
    setup()
    local field = rect(10, 10, 110, 110)
    local pond, trees = rect(30, 30, 50, 50), rect(70, 60, 80, 90)
    local scan = scanOf(120, function(x, z)
        return field(x, z) and not pond(x, z) and not trees(x, z)
    end)
    assertEquals(#scan.patches, 1)
    local patch = scan.patches[1]
    assertEquals(#patch.holes, 2)
    assertNear(patch.holeShare, 0.07, 0.0001)
    assertNear(patch.outlineHa, 1, 0.0001)
    assertEquals(patch.uncutHoles, 0)
    assertNear(TCFieldScan.getAreaHa(patch.slitOutline), 0.93, 0.0001)
    assertTrue(not TCFieldScan.isInside(patch.slitOutline, 40.3, 40.3), "in the pond")
    assertTrue(not TCFieldScan.isInside(patch.slitOutline, 75.3, 70.3), "in the trees")
    assertTrue(TCFieldScan.isInside(patch.slitOutline, 60.3, 60.3), "on the field")
end)

test("a field inside a field's hole is its own patch", function()
    setup()
    local field, hole, inner = rect(10, 10, 110, 110), rect(30, 30, 90, 90), rect(40, 40, 80, 80)
    local scan = scanOf(120, function(x, z)
        return inner(x, z) or (field(x, z) and not hole(x, z))
    end)
    assertEquals(#scan.patches, 2)
    assertNear(scan.patches[1].holeShare, 0.36, 0.0001)
    assertNear(scan.patches[2].outlineHa, 0.16, 0.0001)
end)

test("small patches are dropped, slivers aren't patches at all", function()
    setup()
    local field, small, sliver = rect(10, 10, 60, 60), rect(80, 80, 90, 90), rect(80, 10, 82, 70)
    local scan = scanOf(120, function(x, z)
        return field(x, z) or small(x, z) or sliver(x, z)
    end)
    assertEquals(#scan.patches, 1)
    assertEquals(scan.dropped, 1)
end)

test("no field finds nothing", function()
    setup()
    local scan = scanOf(50, function() return false end)
    assertEquals(#scan.patches, 0)
    assertEquals(scan.fieldCells, 0)
end)

test("a scan spread over frames finds the same", function()
    setup()
    local time = 0
    getTimeSec = function()
        time = time + 0.001
        return time
    end
    local scan = TCFieldScan.new(0, 0, 120, 120, rect(10, 10, 110, 110))
    local frames = 1
    while not scan:run(0.004) do
        frames = frames + 1
    end
    assertTrue(frames > 10, "frames: " .. frames)
    assertEquals(#scan.patches, 1)
    assertNear(scan.patches[1].outlineHa, 1, 0.0001)
end)

test("a farmland's scan reads its own land, less any rice field", function()
    setup()
    bit32 = {
        rshift = function(value, bits) return math.floor(value / 2 ^ bits) end,
        band = function(value, mask) return value % (mask + 1) end,
    }
    FieldDensityMap = { GROUND_TYPE = 1 }
    -- Ploughed from 10 to 190 across two farmlands that meet at x = 100.
    -- The ground type sits above another map's 2 bits, which are set
    -- everywhere.
    getDensityAtWorldPos = function(_, x, _, z)
        return (rect(10, 10, 190, 90)(x, z) and 4 * 5 or 0) + 3
    end
    g_farmlandManager = {
        getFarmlandById = function(_, id)
            return id <= 2 and { getBoundingBox = function() return (id - 1) * 100, 0, id * 100, 100 end } or nil
        end,
        getFarmlandIdAtWorldPosition = function(_, x) return x < 100 and 1 or 2 end,
    }
    local rice = outlineOf(150, 0, 200, 100)
    g_currentMission = {
        fieldGroundSystem = { getDensityMapData = function() return 99, 2, 4 end },
        placeableSystem = { placeables = { {}, { spec_riceField = { fields = { { polygon = {
            getNumVertices = function() return #rice end,
            getVertex = function(_, i) return rice[i].x, rice[i].z end,
        } } } } } } },
    }

    local scan = TCFieldScan.forFarmland(1)
    scan:run()
    assertEquals(#scan.patches, 1)
    assertNear(scan.patches[1].areaHa, 0.72, 0.0001)
    assertEquals(scan.groundCounts[5], 7200)

    scan = TCFieldScan.forFarmland(2)
    scan:run()
    assertNear(scan.patches[1].areaHa, 0.4, 0.0001)

    local none, problem = TCFieldScan.forFarmland(3)
    assertEquals(none, nil)
    assertEquals(problem, TCFieldScan.PROBLEM.NO_FARMLAND)
end)

test("a scan's judged against the map's field", function()
    setup()
    local STATUS = TCFieldScanDebug.STATUS
    local map = outlineOf(10, 10, 110, 110)
    local field = rect(10, 10, 110, 110)

    local result = TCFieldScanDebug.judge(scanOf(120, field), map)
    assertEquals(result.status, STATUS.SAME)
    assertNear(result.overlap, 1, 0.0001)

    result = TCFieldScanDebug.judge(scanOf(120, rect(10, 10, 60, 110)), map)
    assertEquals(result.status, STATUS.CHANGED)
    assertNear(result.overlap, 0.5, 0.0001)

    local split = function(x, z) return field(x, z) and not (x > 40 and x < 44) end
    assertEquals(TCFieldScanDebug.judge(scanOf(120, split), map).status, STATUS.SPLIT)
    assertEquals(TCFieldScanDebug.judge(scanOf(120, field), {}).status, STATUS.NEW)
    assertEquals(TCFieldScanDebug.judge(scanOf(120, function() return false end), map).status, STATUS.GONE)
    assertEquals(TCFieldScanDebug.judge(scanOf(120, function() return false end), {}).status, STATUS.NONE)
end)
