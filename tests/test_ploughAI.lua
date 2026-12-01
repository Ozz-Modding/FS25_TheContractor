-- 187: the ploughing plots driven by vanilla's AI (TCPloughAI): a plot's
-- boundary is its square, closed, a point a metre round it; a point's plot
-- found only among the driven ones; repeats dropped after rounding.

local function setup()
    local world = stubs.install()
    world:load("src/util/TCAuctionLayout.lua")
    world:load("src/util/TCAuctionScene.lua")
    world:load("src/util/TCShowScene.lua")
    world:load("src/util/TCPloughAI.lua")
    return world
end

-- A plot 35 m a side, its near edge's middle at (x, z), facing angle.
local function makeFrame(number, x, z, angle)
    local dirX, dirZ = math.cos(angle or 0), math.sin(angle or 0)
    local size = 35
    return { number = number, x = x, z = z, dirX = dirX, dirZ = dirZ, size = size,
        cx = x + dirX * size * 0.5, cz = z + dirZ * size * 0.5 }
end

-- A world point in the plot's (u, v).
local function toPlot(frame, x, z)
    local dx, dz = x - frame.x, z - frame.z
    return dx * frame.dirX + dz * frame.dirZ, dx * frame.dirZ - dz * frame.dirX
end

test("a plot's boundary: its square, closed, every point on an edge, a point about a metre apart", function()
    setup()
    for _, angle in ipairs({ 0, 0.7, -2.1 }) do
        local frame = makeFrame(1, 100, 50, angle)
        local points = TCPloughAI.getBoundary(frame, 1)
        local first, last = points[1], points[#points]
        assertNear(first[1], last[1], 0.0001)
        assertNear(first[2], last[2], 0.0001)
        assertEquals(#points, 4 * 35 + 1)
        local half = frame.size * 0.5
        local seen = { near = false, far = false, left = false, right = false }
        for i, point in ipairs(points) do
            local u, v = toPlot(frame, point[1], point[2])
            local onEdge = math.abs(u) < 0.001 or math.abs(u - frame.size) < 0.001 or
                math.abs(math.abs(v) - half) < 0.001
            assertTrue(onEdge, "on the plot's edge")
            assertTrue(u > -0.001 and u < frame.size + 0.001 and math.abs(v) < half + 0.001, "never outside it")
            if math.abs(u) < 0.001 then seen.near = true end
            if math.abs(u - frame.size) < 0.001 then seen.far = true end
            if math.abs(v + half) < 0.001 then seen.left = true end
            if math.abs(v - half) < 0.001 then seen.right = true end
            if i > 1 then
                local prev = points[i - 1]
                local step = math.sqrt((point[1] - prev[1]) ^ 2 + (point[2] - prev[2]) ^ 2)
                assertNear(step, 1, 0.001)
            end
        end
        for side, found in pairs(seen) do
            assertTrue(found, "goes round its " .. side .. " side")
        end
    end
end)

test("a point's plot: only a driven one it's inside", function()
    setup()
    local frames = { makeFrame(1, 0, 0, 0), makeFrame(2, 0, 41, 0), makeFrame(3, 0, 82, 0) }
    local driven = { [2] = true, [3] = true }
    assertEquals(TCPloughAI.findFrameAt(frames, driven, frames[2].cx, frames[2].cz).number, 2)
    assertEquals(TCPloughAI.findFrameAt(frames, driven, frames[3].x + 1, frames[3].z + 17).number, 3)
    -- In plot 1, which isn't driven; between plots 2 and 3; past plot 2's far edge.
    assertEquals(TCPloughAI.findFrameAt(frames, driven, frames[1].cx, frames[1].cz), nil)
    assertEquals(TCPloughAI.findFrameAt(frames, driven, frames[2].cx, frames[2].z + 20), nil)
    assertEquals(TCPloughAI.findFrameAt(frames, driven, frames[2].x + 36, frames[2].z), nil)
    assertEquals(TCPloughAI.findFrameAt(frames, {}, frames[2].cx, frames[2].cz), nil)
end)

test("repeats after rounding dropped, the line still closed", function()
    setup()
    local kept = TCPloughAI.dropRepeats({ { 0, 0 }, { 0, 0 }, { 1, 0 }, { 1, 0 }, { 1, 1 }, { 0, 0 } })
    assertEquals(#kept, 4)
    assertEquals(kept[1][1], 0)
    assertEquals(kept[#kept][1], 0)
    assertEquals(kept[#kept][2], 0)
end)

test("a plot's headlands: as given, else rolled 1 or 2", function()
    setup()
    assertEquals(TCPloughAI.pickHeadlands(2, function() return 0.99 end), 2)
    assertEquals(TCPloughAI.pickHeadlands(nil, function() return 0 end), 1)
    assertEquals(TCPloughAI.pickHeadlands(nil, function() return 0.9999 end), 2)
    local seen = {}
    for _ = 1, 60 do
        local headlands = TCPloughAI.pickHeadlands(nil, math.random)
        assertTrue(headlands >= 1 and headlands <= 2)
        seen[headlands] = true
    end
    assertTrue(seen[1] and seen[2], "both come up")
end)

test("187: the AI-driven plots ranked by speed: their rolled scores handed out fastest first, then by how much the rest ploughed", function()
    local world = setup()
    world:load("src/util/TCPloughMatch.lua")
    local assigned = TCPloughMatch.assignBySpeed({
        { number = 1, total = 70, minutes = 120 },
        { number = 2, total = 90, minutes = 150 },
        { number = 3, total = 80, minutes = nil, progress = 0.9 },
        { number = 4, total = 60, minutes = 100 },
        { number = 5, total = 85, minutes = nil, progress = 0.5 },
    })
    assertEquals(assigned[4], 90, "the fastest gets the best roll")
    assertEquals(assigned[1], 85)
    assertEquals(assigned[2], 80)
    assertEquals(assigned[3], 70, "unfinished, the most ploughed")
    assertEquals(assigned[5], 60)
    local tie = TCPloughMatch.assignBySpeed({ { number = 2, total = 50, minutes = 90 }, { number = 1, total = 60, minutes = 90 } })
    assertEquals(tie[1], 60, "a tie by plot number")
    assertEquals(next(TCPloughMatch.assignBySpeed({})), nil)
end)

test("187: a farmer's speed: faster the better their skill, never under 70% or over full", function()
    local world = setup()
    world:load("src/util/TCPloughMatch.lua")
    local middle = function() return 0.5 end
    local best = TCPloughMatch.rollFarmerSpeed(1, middle)
    local worst = TCPloughMatch.rollFarmerSpeed(-1, middle)
    assertTrue(best > worst)
    for _ = 1, 50 do
        local speed = TCPloughMatch.rollFarmerSpeed(math.random() * 2 - 1, math.random)
        assertTrue(speed >= 0.7 and speed <= 1)
    end
end)
