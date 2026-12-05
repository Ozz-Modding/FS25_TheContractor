-- 164: the show site. The pure half (TCShowSite): splitting a polygon and a
-- field's rectangle into the showground and the ploughing ground, laying
-- plots and picking the flattest run, pairing fields next to each other, and
-- ranking (one field before a pair). The engine half (TheContractorShowSite):
-- the candidates on fake fields, a vine refused, dressing (each field
-- snapshotted, the showground side grass and the rest stubble of its crop),
-- putting it back, and both kept through a save. The ground painting itself
-- is the engine's, so it's recorded, not run.

local function setup()
    local world = stubs.install()
    world:load("src/util/TCAuctionCrowd.lua")
    world:load("src/util/TCAuctionLayout.lua")
    world:load("src/util/TCShowSite.lua")
    world:load("src/util/TCShowScene.lua")
    return world
end

local function rectPolygon(x1, z1, x2, z2)
    return { { x = x1, z = z1 }, { x = x2, z = z1 }, { x = x2, z = z2 }, { x = x1, z = z2 } }
end

-- An L: a 300 x 100 strip along x with a 100 x 300 leg up from its left end.
local function lPolygon()
    return {
        { x = 0, z = 0 }, { x = 300, z = 0 }, { x = 300, z = 100 }, { x = 100, z = 100 },
        { x = 100, z = 300 }, { x = 0, z = 300 },
    }
end

local function insideRect(rect, x, z, slack)
    local u, v = TCShowSite.toLocal(rect, x, z)
    slack = slack or 0.01
    return math.abs(u) <= rect.halfU + slack and math.abs(v) <= rect.halfV + slack
end

-- The clear rectangle ---------------------------------------------------------------------

-- A w x h rectangle centred on (cx, cz), turned deg degrees.
local function turnedPolygon(cx, cz, w, h, deg)
    local a = math.rad(deg)
    local cosA, sinA = math.cos(a), math.sin(a)
    local polygon = {}
    for _, c in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
        local u, v = c[1] * w / 2, c[2] * h / 2
        table.insert(polygon, { x = cx + u * cosA - v * sinA, z = cz + u * sinA + v * cosA })
    end
    return polygon
end

test("a long field at an angle between the 15-degree steps: tried along its own sides, so it isn't cut short", function()
    setup()
    local polygon = turnedPolygon(500, 500, 320, 90, 37)
    local sweepOnly = {}
    for key, value in pairs(TCShowSite.RECT_LAYOUT) do
        sweepOnly[key] = value
    end
    sweepOnly.edgeAngles = false
    local before = TCAuctionCrowd.findLargestRect(polygon, sweepOnly)
    local after = TCAuctionCrowd.findLargestRect(polygon, TCShowSite.RECT_LAYOUT)
    assertTrue(after.area > before.area)
    assertNear(math.deg(after.angle) % 180, 37, 0.01, "along the field")
    -- Nearly all of it, less the inset and the grid.
    assertTrue(2 * after.halfU >= 320 - 2 * 12)
    assertTrue(2 * after.halfV >= 90 - 2 * 12)
    assertTrue(TCShowSite.splitSingle(after, nil) ~= nil, "room for the showground and the plots past it")

    -- Short sides and angles already tried aren't added again.
    local angles = TCAuctionCrowd.getRectAngles(turnedPolygon(0, 0, 320, 10, 30), TCShowSite.RECT_LAYOUT)
    assertEquals(#angles, 180 / TCShowSite.RECT_LAYOUT.angleStepDeg)
end)

-- Splitting -------------------------------------------------------------------------------

test("a polygon cut along a line: the two sides make up the whole, a concave one too", function()
    setup()
    local square = rectPolygon(0, 0, 100, 100)
    local left = TCShowSite.clipPolygon(square, 40, 0, -1, 0)
    local right = TCShowSite.clipPolygon(square, 40, 0, 1, 0)
    assertNear(TCShowSite.getArea(left), 4000, 0.01)
    assertNear(TCShowSite.getArea(right), 6000, 0.01)
    for _, p in ipairs(right) do
        assertTrue(p.x >= 40 - 0.001, "the right side's right of the line")
    end
    local l = lPolygon()
    local total = TCShowSite.getArea(l)
    local a = TCShowSite.clipPolygon(l, 0, 150, 0.6, 0.8)
    local b = TCShowSite.clipPolygon(l, 0, 150, -0.6, -0.8)
    assertNear(TCShowSite.getArea(a) + TCShowSite.getArea(b), total, 0.01)
    assertEquals(#TCShowSite.clipPolygon(square, 200, 0, 1, 0), 0, "all on the other side")
end)

test("one field: the showground at the road's end, a divide, then the ploughing ground", function()
    setup()
    local R = TCShowSite.RULES
    local rect = { cx = 0, cz = 0, angle = 0, halfU = 180, halfV = 80 }
    local split = TCShowSite.splitSingle(rect, { x = 250, z = 0 })
    local length = split.showRect.halfU * 2
    assertEquals(split.nearSign, 1)
    assertNear(split.showRect.cx, 180 - length / 2, 0.001)
    assertNear(split.ploughRect.halfU * 2, 360 - length - R.divide, 0.001)
    assertNear(split.ploughRect.cx, -180 + split.ploughRect.halfU, 0.001)
    assertNear(split.showRect.halfV, 80, 0.001)
    -- The line's in the divide, its normal towards the showground.
    assertNear(split.line.x, 180 - length - R.divide / 2, 0.001)
    assertNear(split.line.nx, 1, 0.001)

    -- The road at the other end, or none: the showground's at -u.
    local other = TCShowSite.splitSingle(rect, { x = -250, z = 0 })
    assertEquals(other.nearSign, -1)
    assertNear(other.showRect.cx, -180 + length / 2, 0.001)
    assertNear(other.line.nx, -1, 0.001)
    assertEquals(TCShowSite.splitSingle(rect, nil).nearSign, -1)
end)

test("188: the showground as long as it can be while the ploughing ground keeps its plots", function()
    setup()
    local R = TCShowSite.RULES
    -- 360 m: the plots in a row along the ploughing ground, 5 at 120 m; at
    -- 160 m only 4 fit, at 150 m still 5.
    local rect = { cx = 0, cz = 0, angle = 0, halfU = 180, halfV = 80 }
    local split = TCShowSite.splitSingle(rect, { x = 250, z = 0 })
    local length = split.showRect.halfU * 2
    local atShortest = TCShowSite.countPlots(TCShowSite.splitAt(rect, nil, R, R.showgroundLength).ploughRect)
    assertTrue(length > R.showgroundLength and length <= R.maxShowgroundLength, "longer than the least")
    assertEquals(TCShowSite.countPlots(split.ploughRect), atShortest, "no plot lost")
    assertTrue(TCShowSite.countPlots(TCShowSite.splitAt(rect, nil, R, length + R.showgroundStep).ploughRect) < atShortest
        or length + R.showgroundStep > R.maxShowgroundLength, "a step longer would lose one")
    -- A field with plots to spare takes the longest.
    local long = TCShowSite.splitSingle({ cx = 0, cz = 0, angle = 0, halfU = 300, halfV = 80 }, nil)
    assertNear(long.showRect.halfU * 2, R.maxShowgroundLength, 0.001)
    -- Room for breeders: long enough, or wide enough.
    assertTrue(TCShowSite.isRoomy({ halfU = R.roomyLength / 2, halfV = 30 }))
    assertTrue(TCShowSite.isRoomy({ halfU = 60, halfV = R.roomyWidth / 2 }))
    assertTrue(not TCShowSite.isRoomy({ halfU = 60, halfV = 30 }))
end)

test("one field too short or too narrow for the showground and a plot can't be split", function()
    setup()
    local R = TCShowSite.RULES
    local short = R.showgroundLength + R.divide + R.plotSize - 1
    assertEquals(TCShowSite.splitSingle({ cx = 0, cz = 0, angle = 0, halfU = short / 2, halfV = 80 }, nil), nil)
    assertEquals(TCShowSite.splitSingle({ cx = 0, cz = 0, angle = 0, halfU = 200, halfV = R.showgroundWidth / 2 - 1 },
        nil), nil)
end)

test("the field's polygon either side of the line: the showground's side and the rest", function()
    setup()
    local polygon = rectPolygon(-190, -90, 190, 90)
    local split = TCShowSite.splitSingle({ cx = 0, cz = 0, angle = 0, halfU = 180, halfV = 80 }, { x = 250, z = 0 })
    local show, plough = TCShowSite.splitPolygon(polygon, split.line)
    assertNear(TCShowSite.getArea(show) + TCShowSite.getArea(plough), TCShowSite.getArea(polygon), 0.01)
    for _, p in ipairs(show) do
        assertTrue(p.x >= split.line.x - 0.001)
    end
    -- The showground's rectangle is on its side, the ploughing ground's on the other.
    assertTrue(split.showRect.cx - split.showRect.halfU >= split.line.x)
    assertTrue(split.ploughRect.cx + split.ploughRect.halfU <= split.line.x)
end)

-- Plots ------------------------------------------------------------------------------------

test("plots go in rows along the ploughing ground's long side, square, apart, inside, centred", function()
    setup()
    local R = TCShowSite.RULES
    local region = { cx = 50, cz = 20, angle = math.rad(30), halfU = 120, halfV = 50 }
    local rows = TCShowSite.layPlots(region)
    local step = R.plotSize + R.plotGap
    assertEquals(#rows, math.floor((100 + R.plotGap) / step))
    assertEquals(#rows[1], math.floor((240 + R.plotGap) / step))
    local sumU = 0
    for _, row in ipairs(rows) do
        for i, plot in ipairs(row) do
            assertNear(plot.half, R.plotSize / 2, 0.001)
            for _, corner in ipairs(TCShowSite.getCorners(TCShowSite.plotRect(plot))) do
                assertTrue(insideRect(region, corner.x, corner.z), "a plot's corner outside the ground")
            end
            if i > 1 then
                local u1 = TCShowSite.toLocal(region, row[i - 1].cx, row[i - 1].cz)
                local u2 = TCShowSite.toLocal(region, plot.cx, plot.cz)
                assertNear(u2 - u1, step, 0.001)
            end
            sumU = sumU + TCShowSite.toLocal(region, plot.cx, plot.cz)
        end
    end
    assertNear(sumU, 0, 0.01)

    -- Across a ground longer in v, the rows run across it.
    local tall = TCShowSite.layPlots({ cx = 0, cz = 0, angle = 0, halfU = 30, halfV = 120 })
    assertEquals(#tall, 1)
    assertEquals(#tall[1], math.floor((240 + R.plotGap) / step))
    assertNear(tall[1][1].cx, 0, 0.001)
end)

test("the plots: a run in one row, up to the most there can be, the flattest, then the most central", function()
    setup()
    local R = TCShowSite.RULES
    local function row(n, r)
        local plots = {}
        for s = 1, n do
            table.insert(plots, { row = r or 1, slot = s })
        end
        return plots
    end
    -- Eight in a row: six taken; the steep one at the start is left out.
    local slopes = { 9, 2, 1, 1, 1, 1, 1, 1 }
    local plots, worst = TCShowSite.pickPlots({ row(8) }, nil, function(plot) return slopes[plot.slot] end)
    assertEquals(#plots, R.maxPlots)
    assertEquals(plots[1].slot, 3)
    assertEquals(worst, 1)

    -- All flat: the middle six.
    plots = TCShowSite.pickPlots({ row(8) })
    assertEquals(plots[1].slot, 2)

    -- A row with too few; another row's run is taken.
    plots = TCShowSite.pickPlots({ row(R.minPlots - 1, 1), row(R.minPlots, 2) })
    assertEquals(#plots, R.minPlots)
    assertEquals(plots[1].row, 2)
    assertEquals(#TCShowSite.pickPlots({ row(R.minPlots - 1) }), 0)

    -- Of two rows, the flatter.
    plots = TCShowSite.pickPlots({ row(6, 1), row(6, 2) }, nil, function(plot) return plot.row == 1 and 5 or 2 end)
    assertEquals(plots[1].row, 2)
end)

-- Two fields -------------------------------------------------------------------------------

test("fields next to each other pair up, nearest first; fields far apart don't", function()
    setup()
    local fields = {
        { id = 3, polygon = rectPolygon(0, 0, 100, 100) },
        { id = 1, polygon = rectPolygon(110, 0, 200, 100) },   -- 10 m east of 3
        { id = 2, polygon = rectPolygon(0, 104, 60, 200) },    -- 4 m north of 3, well clear of 1
        { id = 4, polygon = rectPolygon(500, 500, 600, 600) }, -- nowhere near
    }
    local pairs_ = TCShowSite.findPairs(fields, 15)
    assertEquals(#pairs_, 2)
    assertEquals(pairs_[1].a, 2)
    assertEquals(pairs_[1].b, 3)
    assertNear(pairs_[1].gap, 4, 0.001)
    assertEquals(pairs_[2].a, 1)
    assertEquals(pairs_[2].b, 3)
    assertNear(pairs_[2].gap, 10, 0.001)
    assertEquals(#TCShowSite.findPairs(fields, 3), 0)
    -- A corner coming near an edge counts, not just corner to corner.
    assertNear(TCShowSite.getGap(rectPolygon(0, 0, 100, 100), { { x = 50, z = 105 }, { x = 60, z = 200 },
        { x = 40, z = 200 } }), 5, 0.001)
end)

-- Ranking ----------------------------------------------------------------------------------

test("ranking: those that can hold the show first, one field before a pair, then plots, flatness, size", function()
    setup()
    local R = TCShowSite.RULES
    local function candidate(id, mode, overrides)
        local c = { mode = mode, fieldIds = { id }, hasShowground = true, plotCount = R.maxPlots, plotSlope = 2,
            showgroundSlope = 2, entranceDistance = 10, areaHa = 10 }
        for key, value in pairs(overrides or {}) do
            c[key] = value
        end
        return c
    end
    local S, P = TCShowSite.MODE.SINGLE, TCShowSite.MODE.PAIR
    local ranked = TCShowSite.rankCandidates({
        candidate(1, P),
        candidate(2, S, { plotCount = R.minPlots }),
        candidate(3, S, { plotSlope = R.maxPlotSlopePercent + 1 }),
        candidate(4, S, { plotSlope = 1 }),
        candidate(5, S),
        candidate(6, S, { entranceDistance = R.entranceReach + 1 }),
        candidate(7, S, { hasShowground = false, plotCount = 0 }),
    })
    local order = {}
    for _, c in ipairs(ranked) do
        table.insert(order, c.fieldIds[1])
    end
    assertEquals(table.concat(order, ","), "4,5,2,1,6,3,7")
    local P_ = TCShowSite.PROBLEM
    assertEquals(ranked[5].problems[1], P_.NO_ROAD)
    assertEquals(ranked[6].problems[1], P_.TOO_STEEP)
    assertEquals(ranked[7].problems[1], P_.NO_SHOWGROUND)
    assertEquals(ranked[7].problems[2], P_.TOO_FEW_PLOTS)

    -- 188: a roomy showground first, before the plots' count, after one
    -- field before a pair.
    ranked = TCShowSite.rankCandidates({
        candidate(1, S),
        candidate(2, S, { roomy = true, plotCount = R.minPlots }),
        candidate(3, P, { roomy = true }),
    })
    order = {}
    for _, c in ipairs(ranked) do
        table.insert(order, c.fieldIds[1])
    end
    assertEquals(table.concat(order, ","), "2,1,3")
end)

-- 197: the plots in a block -----------------------------------------------------------------

-- Whether two plots' squares overlap or come nearer than gap.
local function plotGapBetween(a, b)
    local du = math.abs(a.cx - b.cx) - a.half - b.half
    local dv = math.abs(a.cz - b.cz) - a.half - b.half
    return math.max(du, dv)
end

test("197: a ploughing ground too short for a row takes a block of two rows, rowGap apart, the row nearer the showground first", function()
    setup()
    local R = TCShowSite.RULES
    -- 100 x 80 (as the user's field 60): no row of four (170 m), room for
    -- two rows of two along its short side (80 m), the rows across its
    -- long side (88 m).
    local region = { cx = 0, cz = 0, angle = 0, halfU = 50, halfV = 40 }
    local rows = TCShowSite.layPlots(region)
    assertEquals(#TCShowSite.pickPlots(rows), 0, "no row")
    assertEquals(TCShowSite.countPlots(region), 4)

    -- The showground off to the east (+x), beyond one row.
    local plots, worst, isBlock = TCShowSite.choosePlots(region, nil, nil, { x = 200, z = 0 })
    assertTrue(isBlock)
    assertEquals(#plots, 4)
    assertEquals(worst, 0)
    local byRow = { {}, {} }
    for _, plot in ipairs(plots) do
        table.insert(byRow[plot.row], plot)
        assertTrue(insideRect(region, plot.cx + plot.half, plot.cz + plot.half) and
            insideRect(region, plot.cx - plot.half, plot.cz - plot.half), "inside the ground")
    end
    assertEquals(#byRow[1], 2)
    assertEquals(#byRow[2], 2)
    assertEquals(plots[1].row, 1, "the front row's first")
    assertEquals(plots[2].row, 1)
    assertTrue(byRow[1][1].cx > byRow[2][1].cx, "row 1 nearer the showground")
    -- Along a row plotGap apart, the rows rowGap apart.
    assertNear(plotGapBetween(byRow[1][1], byRow[1][2]), R.plotGap, 0.001)
    assertNear(plotGapBetween(byRow[1][1], byRow[2][1]), R.rowGap, 0.001)

    -- The showground the other way: the other row first.
    local flipped = TCShowSite.choosePlots(region, nil, nil, { x = -200, z = 0 })
    assertTrue(flipped[1].cx < flipped[3].cx)

    -- 108 x 108 fits a block either way round: the one facing the
    -- showground (to the north here), one row nearer it than the other.
    local square = TCShowSite.choosePlots({ cx = 0, cz = 0, angle = 0, halfU = 54, halfV = 54 }, nil, nil,
        { x = 0, z = 200 })
    assertEquals(#square, 4)
    assertTrue(square[1].cz > square[3].cz, "the rows face the showground")
end)

test("197: a row beats a block where both fit; a block's flattest wins; too small for either gets none", function()
    setup()
    local R = TCShowSite.RULES
    -- 200 x 100: room for a row of four and for blocks.
    local plots, _, isBlock = TCShowSite.choosePlots({ cx = 0, cz = 0, angle = 0, halfU = 100, halfV = 50 })
    assertTrue(not isBlock)
    assertEquals(#plots, 4)
    for _, plot in ipairs(plots) do
        assertEquals(plot.row, 1)
    end

    -- 145 x 88: no row of four, a block of 2 x 3.
    local region = { cx = 0, cz = 0, angle = 0, halfU = 72.5, halfV = 44 }
    local rows = TCShowSite.layPlots(region, nil, R.rowGap)
    assertEquals(#rows, 2)
    assertEquals(#rows[1], 3)
    assertEquals(#TCShowSite.choosePlots(region), 6)
    -- Up to four plots: a 2 x 2 block in either of two places, the flat one.
    local four = {}
    for key, value in pairs(R) do
        four[key] = value
    end
    four.maxPlots = 4
    local steep = function(plot) return plot.cx < -20 and 12 or 1 end
    local picked, worst = TCShowSite.choosePlots(region, four, steep)
    assertEquals(#picked, 4)
    assertEquals(worst, 1)
    for _, plot in ipairs(picked) do
        assertTrue(plot.cx > -20, "off the steep end")
    end

    -- 70 x 70: no block of four.
    local none, _, noneBlock = TCShowSite.choosePlots({ cx = 0, cz = 0, angle = 0, halfU = 35, halfV = 35 })
    assertEquals(#none, 0)
    assertTrue(not noneBlock)
end)

test("197: a block's plots all face across both rows, away from the showground, numbered front row first", function()
    setup()
    local region = { cx = 0, cz = 0, angle = math.rad(30), halfU = 50, halfV = 40 }
    -- The block's rows are separated along the region's u: the showground
    -- beyond one of them.
    local showX, showZ = TCShowSite.toWorld(region, 200, 0)
    local plots = TCShowSite.choosePlots(region, nil, nil, { x = showX, z = showZ })
    local frames = TCShowScene.getPlotFrames({ plots = plots, cx = showX, cz = showZ })
    assertEquals(#frames, 4)
    -- Away from the showground: the region's -u.
    local awayX, awayZ = TCShowSite.toWorld({ cx = 0, cz = 0, angle = region.angle }, -1, 0)
    for i, frame in ipairs(frames) do
        assertEquals(frame.number, i)
        assertNear(frame.dirX, awayX, 0.001, "plot " .. i .. " faces away from the showground")
        assertNear(frame.dirZ, awayZ, 0.001)
    end
    -- A row's (no row on its plots, as before 197) still faces across it.
    local old = {}
    for i = 1, 4 do
        old[i] = { cx = (i - 1) * 45, cz = 0, angle = 0, half = 17.5 }
    end
    local oldFrames = TCShowScene.getPlotFrames({ plots = old, cx = 50, cz = 300 })
    for _, frame in ipairs(oldFrames) do
        assertNear(frame.dirX, 0, 0.001)
        assertNear(frame.dirZ, -1, 0.001)
    end
end)

test("197: round a block: the secretary and banners outside it, onlookers in the gap clear of both rows", function()
    setup()
    local R = TCShowSite.RULES
    local W = TCShowSite.WATCHERS
    -- The plots on a field of their own, north of the showground.
    local showRect = { cx = 0, cz = -100, angle = 0, halfU = 60, halfV = 30 }
    local polygon = rectPolygon(-60, -50, 60, 60)
    local ploughRect = { cx = 0, cz = 5, angle = 0, halfU = 54, halfV = 49 }
    local plots = TCShowSite.choosePlots(ploughRect, nil, nil, { x = showRect.cx, z = showRect.cz })
    assertEquals(#plots, 4)
    local plan = { mode = TCShowSite.MODE.PAIR, showRect = showRect, ploughRect = ploughRect, plots = plots }
    local block = TCShowSite.getPlotRowRect(plots)

    local desk = TCShowSite.pickRepSpot(plan, polygon)
    assertTrue(desk ~= nil)
    assertTrue(TCShowSite.rectDistance(block, desk.x, desk.z) >= TCShowSite.REP_SPOT.clear[2] - 0.001,
        "the table outside the block")
    for _, spot in ipairs(TCShowSite.pickBannerSpots(plan, polygon, desk)) do
        assertTrue(TCShowSite.rectDistance(block, spot.x, spot.z) > 0, "no banner in the block or its gap")
    end

    local watchers = TCShowSite.pickWatcherSpots(plan, polygon, { desk })
    assertEquals(#watchers, 4)
    local inGap = 0
    for _, spot in ipairs(watchers) do
        for _, plot in ipairs(plots) do
            assertTrue(TCShowSite.rectDistance(TCShowSite.plotRect(plot), spot.x, spot.z) >= W.clear[2] - 0.001,
                "clear of every plot")
        end
        if TCShowSite.rectDistance(block, spot.x, spot.z) == 0 then
            inGap = inGap + 1
        end
    end
    assertEquals(inGap, 2, "the front row's groups behind it, in the gap")
    assertTrue(R.rowGap >= 2 * W.clear[1], "the gap holds a group clear of both rows")
end)

-- The engine half ------------------------------------------------------------------------------

local function setupGame()
    local world = setup()
    TheContractor = { SaveKey = "TheContractor" }
    FieldGroundType = {}
    world:load("src/util/TCFieldPreparation.lua")
    world:load("src/business/ShowSite.lua")
    TCSiteClearance = { PERMANENT_CROPS = { GRAPE = true } }

    -- The ground's painting, recorded.
    world.painted = {}
    TCFieldPreparation.snapshotField = function(field)
        return { fruitType = field.crop, growthState = 3, weedState = 0, stoneLevel = 0, groundType = "SOWN",
            sprayType = "NONE", sprayLevel = 0, limeLevel = 0, rollerLevel = 0, plowLevel = 0,
            stubbleShredLevel = 0, waterLevel = 0 }
    end
    TCFieldPreparation.makeArea = function(points) return { points = points } end
    TCFieldPreparation.putDownGrass = function(field, area)
        table.insert(world.painted, { what = "grass", fieldId = field:getId(), area = area })
        return true
    end
    TCFieldPreparation.putDownStubble = function(field, crop, area)
        table.insert(world.painted, { what = "stubble", fieldId = field:getId(), crop = crop, area = area })
        return true
    end
    TCFieldPreparation.getStubbleCrop = function(name) return { name = name } end
    TCFieldPreparation.restoreField = function(field, snapshot)
        table.insert(world.painted, { what = "restore", fieldId = field:getId(), crop = snapshot.fruitType })
        return true
    end

    -- Fields: each a polygon, held by a farmer, with a crop.
    world.fields, world.fieldList = {}, {}
    g_fieldManager = {
        getFieldById = function(_, id) return world.fields[id] end,
        getFields = function() return world.fieldList end,
    }
    world.fruits = { WHEAT = { index = 1, name = "WHEAT" }, GRAPE = { index = 2, name = "GRAPE" } }
    g_fruitTypeManager = {
        getFruitTypeByIndex = function(_, index)
            for _, fruit in pairs(world.fruits) do
                if fruit.index == index then
                    return fruit
                end
            end
            return nil
        end,
    }
    function world:addField(id, polygon, crop)
        local field = { id = id, polygon = polygon, crop = crop or "WHEAT", holder = { id = 7 } }
        function field:getId() return self.id end
        function field:getAreaHa() return TCShowSite.getArea(self.polygon) / 10000 end
        function field:getFieldState()
            return { fruitTypeIndex = world.fruits[self.crop] ~= nil and world.fruits[self.crop].index or nil }
        end
        self.fields[id] = field
        table.insert(self.fieldList, field)
        return field
    end
    TCAuctionCrowd.getFieldPolygon = function(field) return field.polygon end
    TheContractorEventDay = { getHolder = function(field) return field.holder end }
    world.refusals = {}
    TheContractorAuctionSite = { getFieldRefusal = function(field) return world.refusals[field:getId()] end }
    world.roads = { { x = 400, z = 50 } }
    TheContractorFallenTree = { sampleRoads = function() return world.roads end }
    world.heights = function() return 10 end
    g_terrainNode = "terrain"
    getTerrainHeightAtWorldPos = function(_, x, _, z) return world.heights(x, z) end
    getTimeSec = function() return 0 end

    local showSite = TheContractorShowSite.new()
    g_currentMission.TheContractor.ShowSite = showSite
    world.showSite = showSite
    return world
end

test("candidates: a big field on its own first, a pair of smaller ones next, a vine or a live job never", function()
    local world = setupGame()
    -- 380 x 110: a showground, a divide and four or more plots in a row.
    world:addField(1, rectPolygon(0, 0, 380, 110))
    -- Two 200 x 110 fields 8 m apart: neither on its own.
    world:addField(2, rectPolygon(0, 300, 200, 410))
    world:addField(3, rectPolygon(208, 300, 408, 410))
    world:addField(4, rectPolygon(0, 600, 380, 710), "GRAPE")
    world:addField(5, rectPolygon(0, 900, 380, 1010))
    world.refusals[5] = "it has a live job"
    world.roads = { { x = 400, z = 50 }, { x = 210, z = 420 }, { x = 400, z = 650 }, { x = 400, z = 950 } }

    local ranked = world.showSite:getCandidates()
    local best = ranked[1]
    assertEquals(#best.problems, 0)
    assertEquals(best.mode, TCShowSite.MODE.SINGLE)
    assertEquals(best.fieldIds[1], 1)
    assertTrue(best.plotCount >= TCShowSite.RULES.minPlots)
    local pairOk = nil
    for _, candidate in ipairs(ranked) do
        assertTrue(candidate.fieldIds[1] ~= 4 and candidate.fieldIds[1] ~= 5, "never a vine or a live job")
        if candidate.mode == TCShowSite.MODE.PAIR and #candidate.problems == 0 then
            pairOk = pairOk or candidate
        end
        if candidate.mode == TCShowSite.MODE.SINGLE and candidate.fieldIds[1] ~= 1 then
            assertTrue(#candidate.problems > 0, "fields 2 and 3 can't on their own")
        end
    end
    assertTrue(pairOk ~= nil, "the pair can")
    local picked = world.showSite:pickBest()
    assertEquals(picked.mode, best.mode)
    assertEquals(picked.fieldIds[1], best.fieldIds[1])
end)

test("the no-site analysis: the fields not tried by reason, each problem counted, the nearest misses first", function()
    local world = setupGame()
    -- 200 x 110 on its own: a showground but too few plots.
    world:addField(1, rectPolygon(0, 0, 200, 110))
    -- 380 x 110 but no road near.
    world:addField(2, rectPolygon(0, 1000, 380, 1110))
    -- Under a hectare.
    world:addField(3, rectPolygon(0, 2000, 50, 2050))
    world:addField(4, rectPolygon(0, 3000, 380, 3110), "GRAPE")
    world:addField(5, rectPolygon(0, 4000, 380, 4110))
    world:addField(6, rectPolygon(0, 5000, 380, 5110))
    world.refusals[5] = "a farm owns it"
    world.refusals[6] = "a farm owns it"
    world.roads = { { x = 210, z = 50 } }

    assertEquals(world.showSite:pickBest(), nil)
    local analysis = world.showSite:getNoSiteAnalysis()
    assertEquals(analysis.fieldCount, 6)
    assertEquals(analysis.tried, 2)
    assertEquals(analysis.pairCount, 0)
    assertEquals(analysis.qualifying, 0)
    assertEquals(analysis.reasonOrder[1], "a farm owns it", "the commonest reason first")
    assertEquals(table.concat(analysis.skipped["a farm owns it"], ","), "5,6")
    assertEquals(table.concat(analysis.skipped[TheContractorShowSite.SKIP.TOO_SMALL], ","), "3")
    assertEquals(table.concat(analysis.skipped["it's a vine or orchard"], ","), "4")
    assertEquals(analysis.problemCounts[TCShowSite.PROBLEM.TOO_FEW_PLOTS], 1)
    -- 198: the two fields far apart pair up both ways round (each could
    -- hold the showground and the other the plots), and field 2's lack of
    -- a road fails those too.
    assertEquals(analysis.apartCount, 2)
    assertEquals(analysis.problemCounts[TCShowSite.PROBLEM.NO_ROAD], 3)
    assertEquals(#analysis.nearest, 4)
    -- One problem each: the bigger clear rectangles first (a pair's two
    -- together), so the singles last, field 2's before field 1's.
    assertEquals(analysis.nearest[1].mode, TCShowSite.MODE.PAIR)
    assertEquals(analysis.nearest[3].fieldIds[1], 2)
    assertEquals(analysis.nearest[4].fieldIds[1], 1)
    assertTrue(world.showSite:getNoSiteReport() ~= nil)
end)

test("what one field needs either way round fits, and a little less doesn't", function()
    setupGame()
    local needs = TheContractorShowSite.getNeeds()
    local R = TCShowSite.RULES
    for _, size in ipairs(needs.single) do
        local rect = { cx = 0, cz = 0, angle = 0, halfU = size.length / 2 + 0.01, halfV = size.width / 2 + 0.01 }
        local split = TCShowSite.splitSingle(rect, nil)
        assertTrue(split ~= nil)
        assertTrue(TCShowSite.countPlots(split.ploughRect) >= R.minPlots)
        local short = { cx = 0, cz = 0, angle = 0, halfU = size.length / 2 - 1, halfV = size.width / 2 - 1 }
        local shortSplit = TCShowSite.splitSingle(short, nil)
        -- 197: a field too small for a row, though, may take a block.
        if shortSplit ~= nil and TCShowSite.countPlots(shortSplit.ploughRect) >= R.minPlots then
            assertTrue(TCShowSite.choosePlots(shortSplit.ploughRect) ~= nil)
            local _, _, isBlock = TCShowSite.choosePlots(shortSplit.ploughRect)
            assertTrue(isBlock, "only as a block")
        end
    end
    -- 197: a field the block's size takes one, and a little less doesn't.
    local block = needs.singleBlock
    local rect = { cx = 0, cz = 0, angle = 0, halfU = block.length / 2 + 0.01, halfV = block.width / 2 + 0.01 }
    local split = TCShowSite.splitSingle(rect, nil)
    assertTrue(split ~= nil)
    local plots, _, isBlock = TCShowSite.choosePlots(split.ploughRect)
    assertTrue(isBlock)
    assertTrue(#plots >= R.minPlots)
    local short = { cx = 0, cz = 0, angle = 0, halfU = block.length / 2 - 1, halfV = block.width / 2 - 1 }
    local shortSplit = TCShowSite.splitSingle(short, nil)
    assertTrue(shortSplit == nil or TCShowSite.countPlots(shortSplit.ploughRect) < R.minPlots)
    -- A pair's plots field the block's size.
    local pairPlots = TCShowSite.choosePlots({ cx = 0, cz = 0, angle = 0, halfU = needs.block.length / 2 + 0.01,
        halfV = needs.block.width / 2 + 0.01 })
    assertEquals(#pairPlots, R.minPlots)
end)

test("197: two small flat fields across a road: the showground on one, the plots in a block on the other", function()
    local world = setupGame()
    -- As the user's 61 and 60: 124 x 84 and 100 x 80 m clear (about 10 m
    -- in from their edges), 21 m apart.
    world:addField(61, rectPolygon(0, 0, 144, 104))
    world:addField(60, rectPolygon(0, 125, 120, 225))
    world.roads = { { x = -10, z = 50 } }
    local candidate = TCShowSite.rankCandidates({ world.showSite:planOn(61, 60) })[1]
    assertEquals(#candidate.problems, 0)
    assertTrue(candidate.isBlock)
    assertEquals(candidate.plotCount, 4)
    assertEquals(candidate.plan.plots[1].row, 1)
    -- Field 60's block lies with its rows side by side as seen from the
    -- showground (only that way round fits): every plot still faces
    -- across both rows.
    local frames = TCShowScene.getPlotFrames({ plots = candidate.plan.plots, cx = candidate.plan.showRect.cx,
        cz = candidate.plan.showRect.cz })
    for _, frame in ipairs(frames) do
        assertNear(frame.dirX, frames[1].dirX, 0.001)
        assertNear(frame.dirZ, frames[1].dirZ, 0.001)
    end

    -- Picked on its own, too.
    local best = world.showSite:pickBest()
    assertTrue(best ~= nil)
    assertEquals(best.plan.showFieldId, 61)
    assertEquals(best.plan.ploughFieldId, 60)

    -- A block's rows through the plan's save; a plan from before has none.
    world.showSite:consolePlan(61, 60)
    local xmlFile = {}
    world.showSite:saveToXmlFile(xmlFile)
    local loaded = TheContractorShowSite.new()
    loaded:loadFromXMLFile(xmlFile)
    assertEquals(loaded.site.plan.plots[1].row, 1)
    assertEquals(loaded.site.plan.plots[4].row, 2)

    -- The entrance keeps its edge point (the showground's site saves it).
    local entrance = world.showSite.site.plan.entrance
    assertTrue(entrance ~= nil and entrance.edgeX ~= nil)
    assertNear(loaded.site.plan.entrance.edgeX, entrance.edgeX, 0.001)
    assertNear(loaded.site.plan.entrance.edgeZ, entrance.edgeZ, 0.001)
end)

test("197: a pair's showground is the rectangle wide enough for breeders' pens where the field has one, not the biggest", function()
    local world = setupGame()
    local R = TCShowSite.RULES
    -- An L: a 220 x 70 m strip (the most area) with a 130 x 112 m block
    -- at one end (wide enough for pens beside the stands).
    local polygon = { { x = 0, z = 0 }, { x = 220, z = 0 }, { x = 220, z = 70 }, { x = 130, z = 70 },
        { x = 130, z = 112 }, { x = 0, z = 112 } }
    local rects = TCAuctionCrowd.findBestRects(polygon, TCShowSite.RECT_LAYOUT,
        { false, function(long, short) return TCShowSite.scoreShowground(long, short) end })
    local largest, showground = rects[1], rects[2]
    assertTrue(2 * largest.halfU > 200, "the biggest is the strip")
    assertTrue(2 * largest.halfV < R.roomyWidth)
    assertTrue(2 * showground.halfV >= R.roomyWidth, "the showground's the wide block")
    assertTrue(2 * showground.halfU >= R.showgroundLength)
    -- The margin's about 4.5 m: the block's nearly all there.
    assertTrue(2 * showground.halfV >= 112 - 2 * 6)

    -- As a pair's showground field, with the plots next door.
    world:addField(1, polygon)
    world:addField(2, rectPolygon(0, 130, 120, 230))
    world.roads = { { x = -10, z = 50 } }
    local candidate = world.showSite:planOn(1, 2)
    assertNear(candidate.plan.showRect.halfV, showground.halfV, 0.001)
    assertTrue(candidate.roomy)

    -- The score (pure): the showground first, then wide, then long, then
    -- the biggest.
    local score = TCShowSite.scoreShowground
    assertTrue(score(120, 60) > score(400, 59), "one that holds it beats a bigger one that doesn't")
    assertTrue(score(120, 100) > score(300, 80), "wide beats long")
    assertTrue(score(140, 60) > score(139, 99), "long beats neither")
    assertTrue(score(150, 100) > score(140, 100))
end)

test("197: a row ranks before a block, all else equal", function()
    setup()
    local base = { hasShowground = true, plotCount = 4, plotSlope = 1, showgroundSlope = 1, entranceDistance = 10,
        areaHa = 3, mode = TCShowSite.MODE.PAIR }
    local block, row = {}, {}
    for key, value in pairs(base) do
        block[key], row[key] = value, value
    end
    block.fieldIds, row.fieldIds = { 1, 2 }, { 3, 4 }
    block.isBlock = true
    local ranked = TCShowSite.rankCandidates({ block, row })
    assertEquals(ranked[1].fieldIds[1], 3)
end)

test("steep plots are passed over for flat ones, and a field steep all over can't hold it", function()
    local world = setupGame()
    -- 600 m long: room for the showground and more plots than are wanted.
    world:addField(1, rectPolygon(0, 0, 600, 110))
    world.roads = { { x = 620, z = 50 } }
    -- The far end (x < 150) climbs steeply.
    world.heights = function(x) return x < 150 and (150 - x) * 0.3 or 0 end
    local candidate = world.showSite:planOn(1)
    assertEquals(candidate.plotCount, TCShowSite.RULES.maxPlots)
    for _, plot in ipairs(candidate.plan.plots) do
        assertTrue(plot.cx - plot.half >= 150 - 0.01, "a plot on the slope")
    end
    assertTrue(candidate.plotSlope < 1)

    world.heights = function(x) return x * 0.2 end
    candidate = TCShowSite.rankCandidates({ world.showSite:planOn(1) })[1]
    assertEquals(candidate.problems[1], TCShowSite.PROBLEM.TOO_STEEP)
end)

test("dressing one field: snapshotted, all of it grass, then each plot a square of stubble of its crop; put back after", function()
    local world = setupGame()
    world:addField(1, rectPolygon(0, 0, 380, 110), "WHEAT")
    world.showSite:consolePlan(1)
    local plan = world.showSite.site.plan
    assertEquals(plan.mode, TCShowSite.MODE.SINGLE)

    world.showSite:dress()
    assertTrue(world.showSite.site.dressed)
    assertEquals(world.showSite.site.snapshots[1].fruitType, "WHEAT")
    assertEquals(#world.painted, 1 + #plan.plots)
    assertEquals(world.painted[1].what, "grass")
    assertEquals(world.painted[1].area, nil, "the whole field, first")
    for i, plot in ipairs(plan.plots) do
        local stubble = world.painted[1 + i]
        assertEquals(stubble.what, "stubble")
        assertEquals(stubble.fieldId, 1)
        assertEquals(stubble.crop, "WHEAT")
        assertNear(TCShowSite.getArea(stubble.area.points), (2 * plot.half) ^ 2, 0.01, "the plot's square")
        local cx, cz = 0, 0
        for _, point in ipairs(stubble.area.points) do
            cx, cz = cx + point.x / 4, cz + point.z / 4
        end
        assertNear(cx, plot.cx, 0.01)
        assertNear(cz, plot.cz, 0.01)
    end
    local painted = #world.painted
    assertTrue(world.showSite:dress() ~= nil and #world.painted == painted, "not dressed twice")

    world.showSite:restore()
    assertEquals(world.painted[painted + 1].what, "restore")
    assertEquals(world.painted[painted + 1].crop, "WHEAT")
    assertTrue(not world.showSite.site.dressed)
end)

test("dressing a pair: both fields grass, the plots stubble of the ploughing field's crop; each put back to its own", function()
    local world = setupGame()
    world:addField(2, rectPolygon(0, 300, 200, 410), "WHEAT")
    world:addField(3, rectPolygon(208, 300, 408, 410), "BARLEY")
    world.roads = { { x = -10, z = 350 } }
    world.showSite:consolePlan(2, 3)
    local plan = world.showSite.site.plan
    assertEquals(plan.mode, TCShowSite.MODE.PAIR)
    world.showSite:dress()
    assertEquals(world.painted[1].what, "grass")
    assertEquals(world.painted[1].fieldId, 2)
    assertEquals(world.painted[1].area, nil, "the whole field")
    assertEquals(world.painted[2].what, "grass")
    assertEquals(world.painted[2].fieldId, 3)
    assertEquals(#world.painted, 2 + #plan.plots)
    for i = 1, #plan.plots do
        assertEquals(world.painted[2 + i].what, "stubble")
        assertEquals(world.painted[2 + i].fieldId, 3)
        assertEquals(world.painted[2 + i].crop, "BARLEY")
    end
    world.showSite:clear()
    local restored = {}
    for _, painted in ipairs(world.painted) do
        if painted.what == "restore" then
            restored[painted.fieldId] = painted.crop
        end
    end
    assertEquals(restored[2], "WHEAT")
    assertEquals(restored[3], "BARLEY")
    assertEquals(world.showSite.site, nil)

    -- 198: fields far apart pair too, the plots' field needing a road of
    -- its own.
    world:addField(4, rectPolygon(600, 300, 800, 410))
    local candidate = TCShowSite.rankCandidates({ world.showSite:planOn(2, 4) })[1]
    assertNear(candidate.gap, 400, 0.001)
    assertEquals(candidate.ploughRoad, false)
    assertEquals(candidate.problems[1], TCShowSite.PROBLEM.NO_ROAD)
    world.roads = { { x = -10, z = 350 }, { x = 810, z = 350 } }
    candidate = TCShowSite.rankCandidates({ world.showSite:planOn(2, 4) })[1]
    assertEquals(#candidate.problems, 0)
    assertEquals(candidate.plan.ploughFieldId, 4)
end)

test("the pens' ground bared on the showground's field, only once the site's dressed", function()
    local world = setupGame()
    world:addField(1, rectPolygon(0, 0, 380, 110), "WHEAT")
    TCFieldPreparation.paintTrodden = function(field, area)
        table.insert(world.painted, { what = "trodden", fieldId = field:getId(), area = area })
        return true
    end
    local rows = { { { x = 1, z = 1 }, { x = 2, z = 1 }, { x = 2, z = 2 }, { x = 1, z = 2 } },
        { { x = 3, z = 1 }, { x = 4, z = 1 }, { x = 4, z = 2 }, { x = 3, z = 2 } } }
    local asked = nil
    TCShowScene = { getPenGround = function(scene)
        asked = scene
        return rows
    end }
    local scene = { dressing = "show" }
    assertEquals(world.showSite:paintPenGround(scene), 0, "no site")
    world.showSite:consolePlan(1)
    assertEquals(world.showSite:paintPenGround(scene), 0, "not dressed: nothing would put it back")
    world.showSite:dress()
    local before = #world.painted
    assertEquals(world.showSite:paintPenGround(scene), 2)
    assertEquals(asked, scene)
    assertEquals(world.painted[before + 1].what, "trodden")
    assertEquals(world.painted[before + 1].fieldId, world.showSite.site.plan.showFieldId)
    assertEquals(world.painted[before + 2].area.points, rows[2])
end)

test("a dressed site survives a save and is still put back after a load; an undressed plan too", function()
    local world = setupGame()
    world:addField(1, rectPolygon(0, 0, 380, 110), "WHEAT")
    world.showSite:consolePlan(1)
    world.showSite:dress()
    local plan = world.showSite.site.plan

    local xmlFile = {}
    world.showSite:saveToXmlFile(xmlFile)
    local loaded = TheContractorShowSite.new()
    loaded:loadFromXMLFile(xmlFile)
    assertTrue(loaded.site.dressed)
    assertEquals(loaded.site.plan.showFieldId, 1)
    assertEquals(#loaded.site.plan.plots, #plan.plots)
    assertNear(loaded.site.plan.line.x, plan.line.x, 0.001)
    assertNear(loaded.site.plan.showRect.halfU, plan.showRect.halfU, 0.001)
    assertNear(loaded.site.plan.plots[2].cx, plan.plots[2].cx, 0.001)
    assertEquals(loaded.site.snapshots[1].fruitType, "WHEAT")
    loaded:restore()
    assertEquals(world.painted[#world.painted].what, "restore")

    local emptyFile = {}
    TheContractorShowSite.new():saveToXmlFile(emptyFile)
    local none = TheContractorShowSite.new()
    none:loadFromXMLFile(emptyFile)
    assertEquals(none.site, nil)
end)

-- 189: the ploughing match secretary's table --------------------------------------------------------

-- A row of plots along x at z, 35 m squares 10 m apart.
local function plotRow(count, x0, z)
    local plots = {}
    for i = 1, count do
        table.insert(plots, { cx = x0 + (i - 1) * 45, cz = z, angle = 0, half = 17.5 })
    end
    return plots
end

local function edgeDistance(polygon, x, z)
    local best = math.huge
    for i = 1, #polygon do
        local a, b = polygon[i], polygon[i % #polygon + 1]
        local dx, dz = b.x - a.x, b.z - a.z
        local t = math.max(0, math.min(1, ((x - a.x) * dx + (z - a.z) * dz) / (dx * dx + dz * dz)))
        best = math.min(best, math.sqrt((x - a.x - dx * t) ^ 2 + (z - a.z - dz * t) ^ 2))
    end
    return best
end

local function assertClearOfPlots(spot, plots, clear)
    for i, plot in ipairs(plots) do
        local square = { cx = plot.cx, cz = plot.cz, angle = plot.angle, halfU = plot.half, halfV = plot.half }
        assertTrue(TCShowSite.rectDistance(square, spot.x, spot.z) >= clear - 0.01, "clear of plot " .. i)
    end
end

test("189: the secretary's table on the plots' field, on its side nearest the showground, facing it", function()
    setup()
    local R = TCShowSite.REP_SPOT
    local showRect = { cx = 0, cz = 0, angle = 0, halfU = 60, halfV = 30 }
    -- The plots on a field of their own north of the showground.
    local polygon = rectPolygon(-100, 50, 150, 160)
    local plots = plotRow(4, -45, 110)
    local spot = TCShowSite.pickRepSpot({ showRect = showRect, plots = plots }, polygon)
    assertTrue(spot ~= nil)
    assertNear(spot.z, 110 - 17.5 - R.clear[1], 0.001, "the plots' side towards the showground, as far off as it can")
    assertTrue(spot.x >= -62.5 and spot.x <= 107.5, "along the row, not past its ends")
    assertClearOfPlots(spot, plots, R.clear[1])
    assertTrue(TCAuctionCrowd.pointInPolygon(spot.x, spot.z, polygon), "on the plots' field")
    -- Facing the showground (-z here).
    assertNear(math.sin(spot.yaw), 0, 0.001)
    assertNear(math.cos(spot.yaw), -1, 0.001)

    -- The same the other way round: the showground north, the plots south.
    local flipped = TCShowSite.pickRepSpot({ showRect = { cx = 0, cz = 200, angle = 0, halfU = 60, halfV = 30 },
        plots = plots }, polygon)
    assertNear(flipped.z, 110 + 17.5 + R.clear[1], 0.001)
    assertNear(math.cos(flipped.yaw), 1, 0.001)
end)

test("189: the secretary's table with no room on that side: nearer the plots, then round the row's end; none with no room at all", function()
    setup()
    local R = TCShowSite.REP_SPOT
    local showRect = { cx = 0, cz = 0, angle = 0, halfU = 60, halfV = 30 }
    local plots = plotRow(4, -45, 110)
    -- Room for the nearer clearance only.
    local polygon = rectPolygon(-100, 92.5 - R.clear[2] - R.edge - 1, 150, 160)
    local spot = TCShowSite.pickRepSpot({ showRect = showRect, plots = plots }, polygon)
    assertNear(spot.z, 92.5 - R.clear[2], 0.001)
    assertClearOfPlots(spot, plots, R.clear[2])

    -- The field's edge right by the plots on that side: round the end of
    -- the row, still clear of every plot and the field's edge.
    polygon = rectPolygon(-100, 90, 150, 160)
    spot = TCShowSite.pickRepSpot({ showRect = showRect, plots = plots }, polygon)
    assertTrue(spot ~= nil)
    assertTrue(spot.x < -62.5 or spot.x > 107.5, "past an end of the row")
    assertClearOfPlots(spot, plots, R.clear[2])
    assertTrue(TCAuctionCrowd.pointInPolygon(spot.x, spot.z, polygon))
    assertTrue(edgeDistance(polygon, spot.x, spot.z) >= R.edge - 0.001, "in from the field's edge")
    assertTrue(spot.x < 0, "the end nearer the showground")

    -- No room anywhere round the row.
    assertEquals(TCShowSite.pickRepSpot({ showRect = showRect, plots = plots }, rectPolygon(-66, 89, 111, 131)), nil)
    assertEquals(TCShowSite.pickRepSpot({ showRect = showRect, plots = {} }, polygon), nil)
end)

test("189: on one field the secretary's table is between the plots and the showground, off the showground", function()
    setup()
    local R = TCShowSite.REP_SPOT
    local rect = { cx = 0, cz = 0, angle = 0, halfU = 180, halfV = 80 }
    local split = TCShowSite.splitSingle(rect, { x = 250, z = 0 })
    local plots = TCShowSite.pickPlots(TCShowSite.layPlots(split.ploughRect))
    assertTrue(#plots > 0)
    local polygon = rectPolygon(-186, -86, 186, 86)
    local plan = { showRect = split.showRect, plots = plots }
    local spot = TCShowSite.pickRepSpot(plan, polygon)
    assertTrue(spot ~= nil)
    assertClearOfPlots(spot, plots, R.clear[#R.clear])
    assertTrue(TCShowSite.rectDistance(split.showRect, spot.x, spot.z) >= R.showground - 0.001, "off the showground")
    local row = TCShowSite.getPlotRowRect(plots)
    assertTrue(TCShowSite.rectDistance(split.showRect, spot.x, spot.z) <
        TCShowSite.rectDistance(split.showRect, row.cx, row.cz), "on the showground's side of the plots")
    -- Facing the showground: a step forward brings it nearer.
    local step = TCShowSite.rectDistance(split.showRect, spot.x + math.sin(spot.yaw), spot.z + math.cos(spot.yaw))
    assertNear(step, TCShowSite.rectDistance(split.showRect, spot.x, spot.z) - 1, 0.01)
end)

-- 192: a banner spot's checks: on the field, in from its edge, off the
-- showground, apart from the others, facing the showground's middle.
local function assertBannerRules(spots, polygon, showRect, firstEdge)
    local B = TCShowSite.BANNER
    for i, spot in ipairs(spots) do
        assertTrue(TCAuctionCrowd.pointInPolygon(spot.x, spot.z, polygon), "banner " .. i .. " on the field")
        local edge = (i == 1 and firstEdge ~= nil) and firstEdge or B.edge
        assertTrue(edgeDistance(polygon, spot.x, spot.z) >= edge - 0.001, "banner " .. i .. " in from the edge")
        assertTrue(TCShowSite.rectDistance(showRect, spot.x, spot.z) >= B.showground - 0.001,
            "banner " .. i .. " off the showground")
        for j = i + 1, #spots do
            local other = spots[j]
            assertTrue(math.sqrt((other.x - spot.x) ^ 2 + (other.z - spot.z) ^ 2) >= B.apart - 0.001,
                "banners " .. i .. " and " .. j .. " apart")
        end
    end
end

local function assertFacesShowground(spot, showRect)
    local toX, toZ = showRect.cx - spot.x, showRect.cz - spot.z
    local length = math.sqrt(toX * toX + toZ * toZ)
    assertNear(math.sin(spot.yaw), toX / length, 0.001)
    assertNear(math.cos(spot.yaw), toZ / length, 0.001)
end

test("192: the sponsor's banners on a field of their own: beside the secretary, and at the field's corners, facing the showground", function()
    setup()
    local B = TCShowSite.BANNER
    local showRect = { cx = 0, cz = 0, angle = 0, halfU = 60, halfV = 30 }
    local polygon = rectPolygon(-100, 50, 150, 160)
    local ploughRect = { cx = 25, cz = 105, angle = 0, halfU = 119, halfV = 49 }
    local plots = plotRow(4, -45, 110)
    local plan = { mode = TCShowSite.MODE.PAIR, showRect = showRect, ploughRect = ploughRect, plots = plots }
    local desk = TCShowSite.pickRepSpot(plan, polygon)
    local spots = TCShowSite.pickBannerSpots(plan, polygon, desk)
    assertEquals(#spots, 5)

    -- Beside the secretary, away from their chalkboard, facing their way.
    local first = spots[1]
    local fx, fz = math.sin(desk.yaw), math.cos(desk.yaw)
    local side = (first.x - desk.x) * fz - (first.z - desk.z) * fx
    local along = (first.x - desk.x) * fx + (first.z - desk.z) * fz
    assertNear(side, -B.deskSide, 0.001, "on the side away from the chalkboard")
    assertNear(along, -B.deskBack, 0.001, "a little behind the secretary")
    assertNear(first.yaw, desk.yaw, 0.001)

    -- One at each of the field's corners, pulled in from it.
    local seen = {}
    for i = 2, 5 do
        local spot = spots[i]
        local nearest, nearestIndex = math.huge, nil
        for c, corner in ipairs(TCShowSite.getCorners(ploughRect)) do
            local distance = math.sqrt((corner.x - spot.x) ^ 2 + (corner.z - spot.z) ^ 2)
            if distance < nearest then
                nearest, nearestIndex = distance, c
            end
        end
        assertNear(nearest, B.edge, 0.001, "at a corner of the field, in from it")
        assertTrue(seen[nearestIndex] == nil, "each corner once")
        seen[nearestIndex] = true
        assertFacesShowground(spot, showRect)
        assertClearOfPlots(spot, plots, B.clear[#B.clear])
    end
    assertBannerRules(spots, polygon, showRect, B.deskEdge)

    -- No secretary: just the corners.
    assertEquals(#TCShowSite.pickBannerSpots(plan, polygon, nil), 4)
    -- No plots: none.
    assertEquals(#TCShowSite.pickBannerSpots({ mode = TCShowSite.MODE.PAIR, showRect = showRect,
        ploughRect = ploughRect, plots = {} }, polygon, desk), 0)
end)

test("192: the sponsor's banners on one field: at the row of plots' corners, out diagonally, or past its side where the field's too tight", function()
    setup()
    local B = TCShowSite.BANNER
    local rect = { cx = 0, cz = 0, angle = 0, halfU = 180, halfV = 80 }
    local split = TCShowSite.splitSingle(rect, { x = 250, z = 0 })
    local plots = TCShowSite.pickPlots(TCShowSite.layPlots(split.ploughRect))
    assertTrue(#plots > 0)
    local row = TCShowSite.getPlotRowRect(plots)
    local plan = { mode = TCShowSite.MODE.SINGLE, showRect = split.showRect, ploughRect = split.ploughRect,
        plots = plots }
    -- Room round the row: each corner out diagonally, the farther
    -- clearance (the field's ploughRect isn't used on one field).
    local wide = rectPolygon(-260, -86, 186, 86)
    local spots = TCShowSite.pickBannerSpots(plan, wide, nil)
    assertEquals(#spots, 4)
    local seen = {}
    for i, spot in ipairs(spots) do
        local u, v = TCShowSite.toLocal(row, spot.x, spot.z)
        assertNear(math.abs(u) - row.halfU, B.clear[1], 0.001, "banner " .. i .. " out diagonally from a corner")
        assertNear(math.abs(v) - row.halfV, B.clear[1], 0.001)
        local key = (u > 0 and "+" or "-") .. (v > 0 and "+" or "-")
        assertTrue(seen[key] == nil, "each corner once")
        seen[key] = true
        assertFacesShowground(spot, split.showRect)
        assertClearOfPlots(spot, plots, B.clear[#B.clear])
    end
    assertBannerRules(spots, wide, split.showRect)

    -- The row runs nearly to the field's far end: those corners' banners
    -- go out past the row's side, level with its end.
    local polygon = rectPolygon(-186, -86, 186, 86)
    assertTrue(row.cx - row.halfU - B.clear[2] < -186 + B.edge, "the far end's too tight for a corner out diagonally")
    spots = TCShowSite.pickBannerSpots(plan, polygon, nil)
    assertEquals(#spots, 4)
    seen = {}
    for i, spot in ipairs(spots) do
        local u, v = TCShowSite.toLocal(row, spot.x, spot.z)
        assertNear(math.abs(v) - row.halfV, B.clear[1], 0.001, "banner " .. i .. " out past the row's side")
        if u < 0 then
            assertNear(u, -row.halfU, 0.001, "level with the far end")
        else
            assertNear(u, row.halfU + B.clear[1], 0.001, "the near end's out diagonally")
        end
        local key = (u > 0 and "+" or "-") .. (v > 0 and "+" or "-")
        assertTrue(seen[key] == nil, "each corner once")
        seen[key] = true
        assertClearOfPlots(spot, plots, B.clear[#B.clear])
    end
    assertBannerRules(spots, polygon, split.showRect)
end)

test("192: a field's corner too near the plots gives way to the row's; a corner with no room has no banner", function()
    setup()
    local B = TCShowSite.BANNER
    local showRect = { cx = 0, cz = 0, angle = 0, halfU = 60, halfV = 30 }
    local plots = plotRow(4, -45, 110)
    -- The field's rectangle hugs the row; its outline has room round it.
    local ploughRect = { cx = 22.5, cz = 110, angle = 0, halfU = 87, halfV = 19.5 }
    local polygon = rectPolygon(-100, 50, 150, 160)
    local plan = { mode = TCShowSite.MODE.PAIR, showRect = showRect, ploughRect = ploughRect, plots = plots }
    local spots = TCShowSite.pickBannerSpots(plan, polygon, nil)
    assertEquals(#spots, 4)
    local row = TCShowSite.getPlotRowRect(plots)
    for _, spot in ipairs(spots) do
        local u, v = TCShowSite.toLocal(row, spot.x, spot.z)
        assertNear(math.abs(u) - row.halfU, B.clear[1], 0.001, "at the row's corner")
        assertNear(math.abs(v) - row.halfV, B.clear[1], 0.001)
    end

    -- The field's edge right along the row's far side: no room at the far
    -- corners, the near ones still have theirs.
    polygon = rectPolygon(-100, 50, 150, 130)
    spots = TCShowSite.pickBannerSpots(plan, polygon, nil)
    assertEquals(#spots, 2)
    for _, spot in ipairs(spots) do
        assertTrue(spot.z < 92.5, "on the showground's side of the row")
    end
    assertBannerRules(spots, polygon, showRect)
end)

-- The ploughing match's onlookers -------------------------------------------------------------

test("the match's onlookers: a group behind each plot, off its far edge, facing it, apart from the table and banners", function()
    setup()
    local W = TCShowSite.WATCHERS
    local showRect = { cx = 0, cz = 0, angle = 0, halfU = 60, halfV = 30 }
    local plots = plotRow(4, -45, 110)
    local polygon = rectPolygon(-100, 50, 150, 200)
    local plan = { mode = TCShowSite.MODE.PAIR, showRect = showRect, plots = plots }
    local spots = TCShowSite.pickWatcherSpots(plan, polygon, {})
    assertEquals(#spots, 4)
    for i, spot in ipairs(spots) do
        local plot = plots[i]
        -- Behind it: past its far edge (away from the showground) by the
        -- farther clearance, within its width.
        assertNear(spot.z, plot.cz + plot.half + W.clear[1], 0.001, "onlookers " .. i .. " behind their plot")
        assertTrue(math.abs(spot.x - plot.cx) < plot.half, "within the plot's width")
        -- Facing the plot: a step forward brings them nearer.
        assertNear(math.sin(spot.yaw), 0, 0.001)
        assertNear(math.cos(spot.yaw), -1, 0.001)
        assertClearOfPlots(spot, plots, W.clear[#W.clear])
    end

    -- Something placed just past where a group would stand: that group
    -- goes to the nearer clearance.
    local placed = { { x = spots[2].x, z = spots[2].z + 3.5 } }
    local moved = TCShowSite.pickWatcherSpots(plan, polygon, placed)
    assertEquals(#moved, 4)
    assertNear(moved[2].z, plots[2].cz + plots[2].half + W.clear[2], 0.001)
    for _, spot in ipairs(moved) do
        assertTrue(math.sqrt((spot.x - placed[1].x) ^ 2 + (spot.z - placed[1].z) ^ 2) >= W.apart - 0.001,
            "apart from what's placed")
    end

    -- No plots: none.
    assertEquals(#TCShowSite.pickWatcherSpots({ showRect = showRect, plots = {} }, polygon, {}), 0)
end)

test("the match's onlookers with the field's edge right behind the plots: in front instead, facing in; none with no room", function()
    setup()
    local W = TCShowSite.WATCHERS
    local showRect = { cx = 0, cz = 0, angle = 0, halfU = 60, halfV = 30 }
    local plots = plotRow(4, -45, 110)
    local plan = { mode = TCShowSite.MODE.PAIR, showRect = showRect, plots = plots }
    local polygon = rectPolygon(-100, 50, 150, 130)
    local spots = TCShowSite.pickWatcherSpots(plan, polygon, {})
    assertEquals(#spots, 4)
    for i, spot in ipairs(spots) do
        assertNear(spot.z, plots[i].cz - plots[i].half - W.clear[1], 0.001, "onlookers " .. i .. " in front")
        assertNear(math.cos(spot.yaw), 1, 0.001, "facing the plot")
        assertTrue(edgeDistance(polygon, spot.x, spot.z) >= W.edge - 0.001)
    end

    -- The field hugging the plots all round: nobody.
    assertEquals(#TCShowSite.pickWatcherSpots(plan, rectPolygon(-70, 90, 140, 130), {}), 0)
end)

-- 198: a map of small fields ---------------------------------------------------------------

test("198: the user's 205 and 156, far apart: a smaller showground on one, three plots in a row on the other", function()
    local world = setupGame()
    local R = TCShowSite.RULES
    -- About 147 x 57 and 132 x 51 m clear (about 4.5 m in from their
    -- edges), 600 m apart, a road by each.
    world:addField(205, rectPolygon(0, 0, 156, 66))
    -- With a 40 x 50 m tab off one side, so it's over a hectare.
    world:addField(156, { { x = 0, z = 666 }, { x = 141, z = 666 }, { x = 141, z = 726 }, { x = 40, z = 726 },
        { x = 40, z = 776 }, { x = 0, z = 776 } })
    world.roads = { { x = -10, z = 30 }, { x = -10, z = 700 } }
    local ranked = world.showSite:getCandidates()
    local best = ranked[1]
    assertEquals(#best.problems, 0)
    assertEquals(best.mode, TCShowSite.MODE.PAIR)
    assertEquals(best.plan.showFieldId, 205)
    assertEquals(best.plan.ploughFieldId, 156)
    assertEquals(best.plotCount, R.fewestPlots)
    assertEquals(best.isBlock, false)
    assertTrue(best.compact, "smaller than the full showground")
    assertTrue(best.gap > R.nearPairGap)
    -- Neither on its own.
    for _, candidate in ipairs(ranked) do
        if candidate.mode == TCShowSite.MODE.SINGLE then
            assertTrue(#candidate.problems > 0)
        end
    end
    assertTrue(world.showSite:pickBest() ~= nil)
    local _, _, _, pairCounts = world.showSite:getCandidates()
    assertEquals(pairCounts.apart, 2, "each way round: either could hold the smaller showground")

    -- With a field that holds a full match on its own, the fields apart
    -- aren't tried (they'd rank after it).
    world:addField(1, rectPolygon(0, 2000, 380, 2110))
    world.roads = { { x = -10, z = 30 }, { x = -10, z = 700 }, { x = 390, z = 2050 } }
    ranked, _, _, pairCounts = world.showSite:getCandidates()
    assertEquals(pairCounts.apart, 0)
    assertEquals(ranked[1].fieldIds[1], 1)
end)

test("198: three plots in a row only where neither four in a row nor a block fits", function()
    setup()
    local R = TCShowSite.RULES
    local short = 3 * R.plotSize + 2 * R.plotGap
    local plots, _, isBlock = TCShowSite.choosePlots({ cx = 0, cz = 0, angle = 0, halfU = short / 2 + 0.01,
        halfV = R.plotSize / 2 + 0.01 })
    assertEquals(#plots, 3)
    assertEquals(isBlock, false)
    assertEquals(TCShowSite.countPlots({ cx = 0, cz = 0, angle = 0, halfU = short / 2 + 0.01,
        halfV = R.plotSize / 2 + 0.01 }), 3)
    -- A little shorter: two, too few.
    plots = TCShowSite.choosePlots({ cx = 0, cz = 0, angle = 0, halfU = short / 2 - 1, halfV = R.plotSize / 2 + 0.01 })
    assertEquals(#plots, 0)
    -- Room for three in a row and a block of four: the block.
    local blockAcross = 2 * R.plotSize + R.rowGap
    plots, _, isBlock = TCShowSite.choosePlots({ cx = 0, cz = 0, angle = 0, halfU = short / 2 + 0.01,
        halfV = blockAcross / 2 + 0.01 })
    assertTrue(#plots >= R.minPlots)
    assertTrue(isBlock)
    -- Three plots are enough to hold the show.
    local problems = TCShowSite.getProblems({ hasShowground = true, plotCount = 3, entranceDistance = 1 })
    assertEquals(#problems, 0)
    problems = TCShowSite.getProblems({ hasShowground = true, plotCount = 2, entranceDistance = 1 })
    assertEquals(problems[1], TCShowSite.PROBLEM.TOO_FEW_PLOTS)
end)

test("198: the showground's least and full sizes", function()
    setup()
    local R = TCShowSite.RULES
    local function rect(length, width)
        return { cx = 0, cz = 0, angle = 0, halfU = length / 2, halfV = width / 2 }
    end
    assertTrue(TCShowSite.isShowground(rect(R.showgroundLength, R.showgroundWidth)))
    assertTrue(not TCShowSite.isShowground(rect(R.showgroundLength - 1, R.showgroundWidth)))
    assertTrue(not TCShowSite.isShowground(rect(R.showgroundLength, R.showgroundWidth - 1)))
    assertTrue(TCShowSite.isFullShowground(rect(R.fullShowgroundLength, R.fullShowgroundWidth)))
    assertTrue(not TCShowSite.isFullShowground(rect(R.fullShowgroundLength, R.fullShowgroundWidth - 1)))
    -- The pair's showground rectangle: a full one before a bigger smaller one.
    local score = TCShowSite.scoreShowground
    assertTrue(score(R.fullShowgroundLength, R.fullShowgroundWidth) > score(400, R.fullShowgroundWidth - 1))
    assertTrue(score(R.showgroundLength, R.showgroundWidth) > score(400, R.showgroundWidth - 1))
end)

test("198: any two fields pair, those side by side marked near, nearest first", function()
    setup()
    local fields = {
        { id = 3, polygon = rectPolygon(0, 0, 100, 100) },
        { id = 1, polygon = rectPolygon(110, 0, 200, 100) },    -- 10 m east of 3
        { id = 4, polygon = rectPolygon(500, 500, 600, 600) },  -- far from both
    }
    local pairs_ = TCShowSite.findPairs(fields)
    assertEquals(#pairs_, 3)
    assertEquals(pairs_[1].a, 1)
    assertEquals(pairs_[1].b, 3)
    assertTrue(pairs_[1].near)
    assertNear(pairs_[1].gap, 10, 0.001)
    assertTrue(not pairs_[2].near)
    assertTrue(not pairs_[3].near)
    assertTrue(pairs_[2].gap <= pairs_[3].gap)
    -- Between bounding boxes: 3's corner (100, 100) to 4's (500, 500).
    assertNear(pairs_[3].gap, math.sqrt(2) * 400, 0.001)
end)

test("198: ranking: a full match first, then one field, then side by side, the nearer, a row, a full showground", function()
    setup()
    local R = TCShowSite.RULES
    local S, P = TCShowSite.MODE.SINGLE, TCShowSite.MODE.PAIR
    local function candidate(id, mode, overrides)
        local c = { mode = mode, fieldIds = { id, id + 100 }, hasShowground = true, plotCount = R.minPlots,
            plotSlope = 2, showgroundSlope = 2, entranceDistance = 10, areaHa = 3 }
        for key, value in pairs(overrides or {}) do
            c[key] = value
        end
        return c
    end
    local ranked = TCShowSite.rankCandidates({
        candidate(1, S, { plotCount = R.fewestPlots }),
        candidate(2, P, { gap = 2000 }),
        candidate(3, P, { gap = 300, compact = true }),
        candidate(4, P, { gap = 310 }),
        candidate(5, P, { gap = 10, isBlock = true }),
        candidate(6, P, { gap = 20 }),
        candidate(7, S, { compact = true }),
    })
    local order = {}
    for _, c in ipairs(ranked) do
        table.insert(order, c.fieldIds[1])
    end
    -- 7: one field with four plots; 6 and 5 side by side (a row before a
    -- block); 4 and 3 in the same band (a full showground first); 2 far;
    -- 1, three plots, last of those that can.
    assertEquals(table.concat(order, ","), "7,6,5,4,3,2,1")
end)
