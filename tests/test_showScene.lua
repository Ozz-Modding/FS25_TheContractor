-- 165: the show's showground (TCShowScene), laid out from the synced scene
-- of 164's showground rectangle: the ring (with its gateway), the pens, the
-- stands and the trailer lines inside the arena and clear of each other;
-- the crowd's lanes clear of every hurdle and stand; the shared entrance
-- dressing with the show's own gate sign; the same on every machine; and
-- nothing of it for another kind's day.

local function setup()
    local world = stubs.install()
    world:load("src/util/TCAuctionCrowd.lua")
    world:load("src/util/TCAuctionLayout.lua")
    world:load("src/util/TCAuctionScene.lua")
    world:load("src/util/TCShowScene.lua")
    return world
end

-- 164's showground: 120 x 60 m by default, its entrance at the +u end.
local function makeScene(halfU, halfV, dressing, seed, angle)
    local rect = { cx = 100, cz = 50, angle = angle or 0, halfU = halfU or 60, halfV = halfV or 30 }
    local cosA, sinA = math.cos(rect.angle), math.sin(rect.angle)
    local entrance = { x = rect.cx + cosA * (rect.halfU + 10), z = rect.cz + sinA * (rect.halfU + 10) }
    local layout = TCAuctionLayout.layOutOpenRect(rect, entrance)
    local scene = TCAuctionLayout.getScene(layout, entrance, seed or 99)
    scene.dressing = dressing or "show"
    return scene, rect
end

-- A world point in the rectangle's frame.
local function toLocal(rect, x, z)
    local cosA, sinA = math.cos(rect.angle), math.sin(rect.angle)
    local dx, dz = x - rect.cx, z - rect.cz
    return dx * cosA + dz * sinA, -dx * sinA + dz * cosA
end

local function byKind(props, kind)
    local found = {}
    for _, prop in ipairs(props) do
        if prop.kind == kind then
            table.insert(found, prop)
        end
    end
    return found
end

-- The distance from a point to a walkway's middle line.
local function distanceToWalkway(walkway, x, z)
    local dx, dz = walkway.x2 - walkway.x1, walkway.z2 - walkway.z1
    local lengthSq = dx * dx + dz * dz
    local t = math.max(0, math.min(1, ((x - walkway.x1) * dx + (z - walkway.z1) * dz) / lengthSq))
    local px, pz = walkway.x1 + dx * t, walkway.z1 + dz * t
    return math.sqrt((x - px) ^ 2 + (z - pz) ^ 2)
end

test("the arena: a ring with a gateway, a row of pens, stands and trailer lines, inside the showground", function()
    setup()
    local scene, rect = makeScene()
    local areas = TCShowScene.getAreas(scene)
    assertTrue(areas ~= nil)
    assertEquals(areas.pens.count, TCShowScene.PENS.default)
    assertEquals(#areas.stands, TCShowScene.STANDS.maxCount)
    assertEquals(areas.lines.count, TCShowScene.TRAILER_LINES.maxBays)
    assertEquals(#areas.lanes, 2)

    local dressed = TCShowScene.layOut(scene)
    local hurdles = byKind(dressed.props, "hurdle")
    -- The ring: 12 + 12 panels along its sides, 8 + 8 across, one left
    -- out for the gateway. The pens: two walls of 8, and 9 across.
    local ringPanels = 2 * (TCShowScene.RING.length + TCShowScene.RING.width) / TCShowScene.PANEL - 1
    assertEquals(#hurdles, ringPanels)
    -- 182: the pens' own, longer hurdles.
    assertEquals(#byKind(dressed.props, "penHurdle"), 2 * 8 + 9)
    assertEquals(#byKind(dressed.props, "stand"), 5)
    -- 182: cones along the lines' two ends and the side facing the ring.
    local G = TCShowScene.GRAVEL
    local L = TCShowScene.TRAILER_LINES
    local across = math.floor(8 * L.bayWidth / G.coneSpacing + 0.5)
    local along = math.floor(L.bayLength / G.coneSpacing + 0.5)
    assertEquals(#byKind(dressed.props, "cone"), across + 1 + 2 * along)
    for _, prop in ipairs(dressed.props) do
        local u, v = toLocal(rect, prop.x, prop.z)
        assertTrue(math.abs(u) <= rect.halfU and math.abs(v) <= rect.halfV, prop.kind .. " in the showground")
        assertTrue(u < scene.nearEdge + 0.01, prop.kind .. " past the entrance space")
    end
end)

test("on a wide showground the pens and stands sit just past the lanes, not out at its edges", function()
    setup()
    local scene = makeScene(60, 60)
    local areas = TCShowScene.getAreas(scene)
    local laneRoom = scene.aisleWidth + 2 * TCShowScene.LANE_CLEARANCE
    assertNear(areas.pens.vTo, areas.ring.vFrom - laneRoom, 0.001, "the pens' inner wall")
    assertTrue(areas.pens.vFrom > -scene.halfV + TCShowScene.EDGE + 10, "well in from the edge")
    for _, stand in ipairs(areas.stands) do
        assertNear(stand.v - TCShowScene.STANDS.depth * 0.5, areas.ring.vTo + laneRoom, 0.001, "a stand's front")
    end
    for _, lane in ipairs(areas.lanes) do
        assertNear(lane.halfWidth, scene.aisleWidth * 0.5, 0.001, "a full lane")
    end
end)

test("the crowd's lanes keep clear of every hurdle and stand, with the default pens or a full row", function()
    setup()
    for _, pens in ipairs({ false, 20 }) do
        local scene = makeScene()
        scene.pens = pens or nil
        local walkways = TCShowScene.getWalkways(scene)
        assertEquals(#walkways, 3, "a lane each side of the ring and the aisle past it")
        local dressed = TCShowScene.layOut(scene)
        for _, prop in ipairs(dressed.props) do
            if prop.kind ~= "cone" and prop.kind ~= "linesGravel" then
                local points = TCAuctionLayout.getFootprintCorners(prop.x, prop.z, prop.yaw, prop.width, prop.length)
                table.insert(points, { x = prop.x, z = prop.z })
                for i, walkway in ipairs(walkways) do
                    for _, point in ipairs(points) do
                        assertTrue(distanceToWalkway(walkway, point.x, point.z) >= walkway.halfWidth - 0.01,
                            prop.kind .. " clear of walkway " .. i)
                    end
                end
            end
        end
    end
end)

test("ringside spectators face the ring, and the stands have people at them", function()
    setup()
    local scene, rect = makeScene()
    local dressed = TCShowScene.layOut(scene)
    local ring, stand = 0, 0
    for _, spot in ipairs(dressed.spots) do
        if spot.category == TCShowScene.SPOT.RING then
            ring = ring + 1
            local _, v = toLocal(rect, spot.x, spot.z)
            -- Facing along v, towards the middle.
            local facingV = math.cos(spot.yaw)
            assertTrue(facingV * v < 0, "facing in")
        elseif spot.category == TCShowScene.SPOT.STAND then
            stand = stand + 1
        end
    end
    assertTrue(ring > 0)
    -- Two at each of the five stands but the two beside the careers stand
    -- (195: its candidates are the people there).
    assertEquals(stand, 6)
    assertEquals(#dressed.candidates, 4)
end)

test("the scene's dressing: the show's gate sign and arena, nothing of the auction's", function()
    setup()
    local scene = makeScene()
    local dressed = TCAuctionScene.layOut(scene)
    assertEquals(#byKind(dressed.props, "showGateSign"), 1)
    assertEquals(#byKind(dressed.props, "gateSign"), 0)
    assertEquals(#byKind(dressed.props, "office"), 0)
    assertTrue(#byKind(dressed.props, "hurdle") > 0)
    assertTrue(#byKind(dressed.props, "car") > 0, "the shared car park")

    local other = TCAuctionScene.layOut(makeScene(nil, nil, "openDay"))
    assertEquals(#byKind(other.props, "hurdle"), 0, "another kind's day has no arena")
    assertEquals(#byKind(other.props, "showGateSign"), 0)
    assertEquals(#TCShowScene.getWalkways(makeScene(nil, nil, "openDay")), 3,
        "the walks are the scene's frame's (only the show asks for them)")
end)

test("every machine lays out the same, at any angle", function()
    setup()
    local a = TCShowScene.layOut(makeScene(nil, nil, nil, 7, 0.7))
    local b = TCShowScene.layOut(makeScene(nil, nil, nil, 7, 0.7))
    assertEquals(#a.props, #b.props)
    assertEquals(#a.spots, #b.spots)
    for i, prop in ipairs(a.props) do
        assertNear(prop.x, b.props[i].x, 0.0001)
        assertNear(prop.yaw, b.props[i].yaw, 0.0001)
    end
end)

test("a showground too small for the ring has no arena; a short one no trailer lines", function()
    setup()
    assertEquals(TCShowScene.getAreas(makeScene(40, 30)), nil)
    assertEquals(#TCShowScene.layOut(makeScene(40, 30)).props, 0)
    assertEquals(#TCShowScene.getWalkways(makeScene(40, 30)), 0)
    local short = TCShowScene.getAreas(makeScene(48, 30))
    assertTrue(short ~= nil)
    assertEquals(short.lines, nil)
end)

-- 182: the pens' animals and rosettes, from ShowLivestock's pens.
local function present(subTypeName, extra)
    local pen = { present = true, subTypeName = subTypeName, age = 20, variation = 2 }
    for key, value in pairs(extra or {}) do
        pen[key] = value
    end
    return pen
end

-- A rosette's spot on its hurdle, in the rectangle's frame (its model moved
-- offsetX along its own x).
local function rosetteLocal(rect, prop)
    local fx, fz = math.sin(prop.yaw), math.cos(prop.yaw)
    return toLocal(rect, prop.x + fz * prop.offsetX, prop.z - fx * prop.offsetX)
end

test("pens: as many as the scene asks, in one row as long as the ring takes", function()
    setup()
    local scene, rect = makeScene()
    scene.pens = 5
    local areas = TCShowScene.getAreas(scene)
    assertEquals(areas.pens.count, 5)
    local pens = TCShowScene.getPens(scene)
    assertEquals(#pens, 5)
    -- Each pen faces the lane (+v), its front hurdle on that side,
    -- numbered from the entrance end.
    for i, pen in ipairs(pens) do
        assertEquals(pen.number, i)
        local _, frontV = toLocal(rect, pen.frontX, pen.frontZ)
        assertNear(frontV, areas.pens.vTo, 0.001)
        assertTrue(math.cos(pen.yaw) > 0.99, "facing +v")
    end
    local function dOf(pen)
        return (toLocal(rect, pen.x, pen.z) - scene.nearEdge) * -scene.nearSign
    end
    assertTrue(dOf(pens[1]) < dOf(pens[2]), "from the entrance end")

    -- More than a row holds: one row still.
    scene.pens = 20
    local perRow = math.min(TCShowScene.PENS.perRow, math.floor(TCShowScene.RING.length / TCShowScene.PENS.size))
    assertEquals(TCShowScene.getAreas(scene).pens.count, perRow)
    assertEquals(#TCShowScene.getPens(scene), perRow)
end)

-- A point's (d, v) in the scene's own frame.
local function dvOf(scene, x, z)
    local cosA, sinA = math.cos(scene.angle), math.sin(scene.angle)
    local dx, dz = x - scene.cx, z - scene.cz
    local u, v = dx * cosA + dz * sinA, -dx * sinA + dz * cosA
    return (u - scene.nearEdge) * -scene.nearSign, v
end


test("trailer lines: gravelled over and past the bays, cones on the ends and the ring's side, the back open", function()
    setup()
    local scene = makeScene()
    local lines = TCShowScene.getAreas(scene).lines
    local G = TCShowScene.GRAVEL
    local vTo = lines.vFrom + lines.count * lines.bayWidth
    local props = TCShowScene.layOut(scene).props
    -- The gravel: tiles filling the bed exactly, ragged only round its outside.
    local tiles = byKind(props, "linesGravel")
    assertTrue(#tiles > 0)
    local area = 0
    for _, tile in ipairs(tiles) do
        area = area + tile.width * tile.length
        assertNear(tile.scaleX * G.tile, tile.width, 0.001)
        assertNear(tile.scaleZ * G.tile, tile.length, 0.001)
        local d, v = dvOf(scene, tile.x, tile.z)
        assertTrue(d > lines.dFrom - G.margin and d < lines.dTo + G.margin, "in the bed")
        assertTrue(v > lines.vFrom - G.margin and v < vTo + G.margin, "in the bed")
        local inner = d - tile.length * 0.5 > lines.dFrom - G.margin + 0.01 and
            d + tile.length * 0.5 < lines.dTo + G.margin - 0.01 and
            v - tile.width * 0.5 > lines.vFrom - G.margin + 0.01 and v + tile.width * 0.5 < vTo + G.margin - 0.01
        if inner then
            assertEquals(tile.fade, 0, "an inner tile isn't ragged")
        else
            assertTrue(tile.fade > 0, "an edge tile is")
        end
    end
    assertNear(area, (lines.dTo - lines.dFrom + 2 * G.margin) * (vTo - lines.vFrom + 2 * G.margin), 0.01,
        "no gap or overlap")
    -- The cones: on the ring's side and both ends, none on the back between its corners.
    local front, ends = 0, 0
    for _, cone in ipairs(byKind(props, "cone")) do
        local d, v = dvOf(scene, cone.x, cone.z)
        if math.abs(d - lines.dFrom) < 0.001 then
            front = front + 1
        else
            assertTrue(math.abs(v - lines.vFrom) < 0.001 or math.abs(v - vTo) < 0.001, "on an end")
            assertTrue(d > lines.dFrom and d <= lines.dTo + 0.001)
            ends = ends + 1
        end
    end
    assertTrue(front >= 2 and ends >= 2)
    -- The ground under it bared, a margin past the bays.
    local ground = TCShowScene.getPenGround(scene)
    local dMin, dMax, vMin, vMax = math.huge, -math.huge, math.huge, -math.huge
    for _, corner in ipairs(ground[#ground]) do
        local d, v = dvOf(scene, corner.x, corner.z)
        dMin, dMax, vMin, vMax = math.min(dMin, d), math.max(dMax, d), math.min(vMin, v), math.max(vMax, v)
    end
    assertNear(dMin, lines.dFrom - G.groundMargin, 0.001)
    assertNear(dMax, lines.dTo + G.groundMargin, 0.001)
    assertNear(vMin, lines.vFrom - G.groundMargin, 0.001)
    assertNear(vMax, vTo + G.groundMargin, 0.001)
end)

test("pens: the ground under the row of pens is bared, a margin past its hurdles", function()
    setup()
    local scene, rect = makeScene()
    scene.pens = 4
    local areas = TCShowScene.getAreas(scene)
    local ground = TCShowScene.getPenGround(scene)
    assertEquals(#ground, 2, "one row, and the trailer lines'")
    local margin = TCShowScene.PEN_GROUND_MARGIN
    local function bounds(corners)
        local uMin, uMax, vMin, vMax = math.huge, -math.huge, math.huge, -math.huge
        for _, corner in ipairs(corners) do
            local u, v = toLocal(rect, corner.x, corner.z)
            uMin, uMax, vMin, vMax = math.min(uMin, u), math.max(uMax, u), math.min(vMin, v), math.max(vMax, v)
        end
        return uMin, uMax, vMin, vMax
    end
    local uMin, uMax, vMin, vMax = bounds(ground[1])
    assertNear(uMax - uMin, 4 * TCShowScene.PENS.size + 2 * margin, 0.001, "the row's pens and the margin")
    assertNear(vMin, areas.pens.vFrom - margin, 0.001)
    assertNear(vMax, areas.pens.vTo + margin, 0.001)
    -- Every pen's middle on it.
    for _, pen in ipairs(TCShowScene.getPens(scene)) do
        local u, v = toLocal(rect, pen.x, pen.z)
        assertTrue(u > uMin and u < uMax and v > vMin and v < vMax)
    end

    assertEquals(#TCShowScene.getPenGround(makeScene(40, 30)), 0, "no arena")
    assertEquals(#TCShowScene.getPenGround(makeScene(nil, nil, "auction")), 0, "not the show's")
end)

-- 182: a straw tile's side's middle (bit: TCShowScene.STRAW_FADE's), in the
-- rectangle's frame, as TCAuctionProps places the model: +z its forward
-- (sin yaw, cos yaw), +x its right (cos yaw, -sin yaw).
local function strawSide(rect, tile, bit)
    local F = TCShowScene.STRAW_FADE
    local fx, fz = math.sin(tile.yaw), math.cos(tile.yaw)
    local rx, rz = fz, -fx
    local dx, dz
    if bit == F.plusX then
        dx, dz = rx * tile.width * 0.5, rz * tile.width * 0.5
    elseif bit == F.minusX then
        dx, dz = -rx * tile.width * 0.5, -rz * tile.width * 0.5
    elseif bit == F.plusZ then
        dx, dz = fx * tile.length * 0.5, fz * tile.length * 0.5
    else
        dx, dz = -fx * tile.length * 0.5, -fz * tile.length * 0.5
    end
    return toLocal(rect, tile.x + dx, tile.z + dz)
end

-- Checks a scene's straw: the tiles fill the bed exactly, and a tile's side
-- is faded exactly when it's on the bed's outer edge.
local function checkStraw(scene, rect)
    local areas = TCShowScene.getAreas(scene)
    local pens = areas.pens
    local margin = TCShowScene.STRAW.margin
    local tiles = byKind(TCShowScene.layOut(scene).props, "penStraw")
    assertTrue(#tiles > 0)
    local function dOf(u)
        return (u - scene.nearEdge) * -scene.nearSign
    end
    local beds = { { count = pens.count, vFrom = pens.vFrom - margin, vTo = pens.vTo + margin,
        edges = { vFrom = true, vTo = true } } }
    local area = 0
    for _, bed in ipairs(beds) do
        bed.dFrom, bed.dTo = pens.dFrom - margin, pens.dFrom + bed.count * pens.size + margin
        area = area + (bed.dTo - bed.dFrom) * (bed.vTo - bed.vFrom)
    end
    local tileArea = 0
    for _, tile in ipairs(tiles) do
        tileArea = tileArea + tile.width * tile.length
        assertNear(tile.width, tile.scaleX * TCShowScene.STRAW.tile, 0.001, "scaled to fit")
        assertNear(tile.length, tile.scaleZ * TCShowScene.STRAW.tile, 0.001)
        assertTrue(tile.scaleX > 0.75 and tile.scaleX < 1.35 and tile.scaleZ > 0.75 and tile.scaleZ < 1.35,
            "never stretched far")
        local cu, cv = toLocal(rect, tile.x, tile.z)
        local bed = nil
        for _, candidate in ipairs(beds) do
            local d = dOf(cu)
            if d > candidate.dFrom and d < candidate.dTo and cv > candidate.vFrom and cv < candidate.vTo then
                bed = candidate
            end
        end
        assertTrue(bed ~= nil, "in a bed")
        for _, bit in pairs(TCShowScene.STRAW_FADE) do
            local u, v = strawSide(rect, tile, bit)
            local d = dOf(u)
            local outer = math.abs(d - bed.dFrom) < 0.001 or math.abs(d - bed.dTo) < 0.001 or
                (bed.edges.vFrom and math.abs(v - bed.vFrom) < 0.001) or (bed.edges.vTo and math.abs(v - bed.vTo) < 0.001)
            local faded = math.floor(tile.fade / bit) % 2 == 1
            assertEquals(faded, outer, "faded only on the bed's outer edge")
        end
    end
    assertNear(tileArea, area, 0.01, "the beds filled, no overlap")
    return tiles
end

test("straw: a bed under the pens in tiles, ragged only round its outside, whichever way the showground runs", function()
    setup()
    local scene, rect = makeScene()
    scene.pens = 4
    checkStraw(scene, rect)
    -- Its edge past the bare ground's, so the ragged edge runs onto grass.
    assertTrue(TCShowScene.STRAW.margin > TCShowScene.PEN_GROUND_MARGIN)
    -- Turned, and with the entrance at the other end (the arena run the
    -- other way along u).
    local turned, turnedRect = makeScene(nil, nil, nil, nil, 0.7)
    turned.pens = 5
    checkStraw(turned, turnedRect)
    local flipped = { cx = 100, cz = 50, angle = 0, halfU = 60, halfV = 30 }
    local layout = TCAuctionLayout.layOutOpenRect(flipped, { x = 100 - 70, z = 50 })
    local other = TCAuctionLayout.getScene(layout, { x = 100 - 70, z = 50 }, 99)
    other.dressing = "show"
    other.pens = 6
    assertTrue(other.nearSign ~= scene.nearSign, "the other way round")
    checkStraw(other, flipped)

    assertEquals(#byKind(TCShowScene.layOut(makeScene(40, 30)).props, "penStraw"), 0, "no arena")
end)

test("pens: a straw bale in a corner of each, inside its hurdles and clear of the animal, the same on every machine", function()
    setup()
    local scene = makeScene(nil, nil, nil, nil, 0.4)
    local perRow = math.min(TCShowScene.PENS.perRow, math.floor(TCShowScene.RING.length / TCShowScene.PENS.size))
    scene.pens = perRow
    local pens = TCShowScene.getPens(scene)
    -- The entrance's bales are bales too: these are the ones with a pen.
    local bales = {}
    for _, prop in ipairs(byKind(TCShowScene.layOut(scene).props, "bale")) do
        if prop.pen ~= nil then
            table.insert(bales, prop)
        end
    end
    assertEquals(#bales, #pens, "one a pen")
    local half = TCShowScene.PENS.size * 0.5
    local feet = TCShowScene.SIZES.penHurdle.width * 0.5
    local animal = TCShowScene.SIZES.penAnimal
    local corners = {}
    for _, bale in ipairs(bales) do
        local pen = pens[bale.pen]
        -- In the pen's frame: a along its front (+v out of it), b across.
        local fx, fz = math.sin(pen.yaw), math.cos(pen.yaw)
        local function inPen(x, z)
            local dx, dz = x - pen.x, z - pen.z
            return dx * fz - dz * fx, dx * fx + dz * fz
        end
        for _, corner in ipairs(TCAuctionLayout.getFootprintCorners(bale.x, bale.z, bale.yaw, bale.width, bale.length)) do
            local a, b = inPen(corner.x, corner.z)
            assertTrue(math.abs(a) < half - feet and math.abs(b) < half - feet, "inside the hurdles' feet")
            assertTrue(math.abs(b) > animal.length * 0.5, "clear of the animal, along a front or back hurdle")
        end
        local a, b = inPen(bale.x, bale.z)
        assertTrue(math.abs(a) > animal.width * 0.5, "in a corner, to one side")
        corners[(a > 0 and "R" or "L") .. (b > 0 and "F" or "B")] = true
    end
    local count = 0
    for _ in pairs(corners) do
        count = count + 1
    end
    assertTrue(count > 1, "not all the same corner")
    -- The same from the same scene.
    local again = byKind(TCShowScene.layOut(scene).props, "bale")
    local first = byKind(TCShowScene.layOut(scene).props, "bale")
    for i = 1, #again do
        assertEquals(again[i].x, first[i].x)
        assertEquals(again[i].yaw, first[i].yaw)
    end
end)

test("pens: bales stacked at each end of the row, on its straw past the end hurdles, clear of the crowd's walks", function()
    setup()
    for _, scene in ipairs({ (makeScene()), (makeScene(nil, nil, nil, 7, 1.1)) }) do
        scene.pens = 6
        local areas = TCShowScene.getAreas(scene)
        local pens = areas.pens
        local E = TCShowScene.PEN_END_STACKS
        local rows = { { count = pens.count, vFrom = pens.vFrom, vTo = pens.vTo } }
        local stacks = {}
        local walkways = TCShowScene.getWalkways(scene)
        local feet = TCShowScene.SIZES.penHurdle.width * 0.5
        local margin = TCShowScene.STRAW.margin
        local cosA, sinA = math.cos(scene.angle), math.sin(scene.angle)
        local function dvOf(x, z)
            local dx, dz = x - scene.cx, z - scene.cz
            local u, v = dx * cosA + dz * sinA, -dx * sinA + dz * cosA
            return (u - scene.nearEdge) * -scene.nearSign, v
        end
        for _, bale in ipairs(byKind(TCShowScene.layOut(scene).props, "bale")) do
            if bale.rowEnd ~= nil then
                local d, v = dvOf(bale.x, bale.z)
                local row = nil
                for index, candidate in ipairs(rows) do
                    if v > candidate.vFrom and v < candidate.vTo then
                        row = index
                    end
                end
                assertTrue(row ~= nil, "across its row's end")
                local key = row .. ":" .. bale.rowEnd .. ":" .. string.format("%.2f", v)
                stacks[key] = math.max(stacks[key] or 0, bale.level + 1)
                local rowFrom, rowTo = pens.dFrom, pens.dFrom + rows[row].count * pens.size
                for _, corner in ipairs(TCAuctionLayout.getFootprintCorners(bale.x, bale.z, bale.yaw, bale.width, bale.length)) do
                    local cd, cv = dvOf(corner.x, corner.z)
                    if bale.rowEnd == 1 then
                        assertTrue(cd < rowFrom - feet and cd > rowFrom - margin, "past the end hurdle, on the straw")
                    else
                        assertTrue(cd > rowTo + feet and cd < rowTo + margin, "past the end hurdle, on the straw")
                    end
                    assertTrue(cv > rows[row].vFrom and cv < rows[row].vTo, "within the row's width")
                    for _, walk in ipairs(walkways) do
                        local ax, az = walk.x2 - walk.x1, walk.z2 - walk.z1
                        local t = math.max(0, math.min(1, ((corner.x - walk.x1) * ax + (corner.z - walk.z1) * az) /
                            (ax * ax + az * az)))
                        local px, pz = walk.x1 + ax * t - corner.x, walk.z1 + az * t - corner.z
                        assertTrue(math.sqrt(px * px + pz * pz) > walk.halfWidth, "off the crowd's walks")
                    end
                end
            end
        end
        local count = 0
        for _, levels in pairs(stacks) do
            count = count + 1
            assertTrue(levels >= E.minLevels and levels <= E.maxLevels)
        end
        assertEquals(count, 2 * 2, "two stacks at each end of the row")
    end
end)

test("ring: a stack of bales in each corner, inside its hurdles, clear of the class's line and the judge, the same from the same scene", function()
    setup()
    local shapesSeen = {}
    for _, seed in ipairs({ 1, 7, 99, 123, 4567, 31 }) do
        local scene = makeScene(nil, nil, nil, seed, 0.3)
        local ring = TCShowScene.getAreas(scene).ring
        local feet = TCShowScene.SIZES.hurdle.width * 0.5
        local reach = 3.5   -- a corner's stack keeps within this of both its hurdles
        local stacks = {}
        local bales = {}
        for _, prop in ipairs(byKind(TCShowScene.layOut(scene).props, "bale")) do
            if prop.ringCorner ~= nil then
                table.insert(bales, prop)
                stacks[prop.ringCorner] = stacks[prop.ringCorner] or { count = 0, top = 0 }
                local stack = stacks[prop.ringCorner]
                stack.count = stack.count + 1
                stack.top = math.max(stack.top, prop.level)
                for _, corner in ipairs(TCAuctionLayout.getFootprintCorners(prop.x, prop.z, prop.yaw, prop.width, prop.length)) do
                    local d, v = dvOf(scene, corner.x, corner.z)
                    assertTrue(d > ring.dFrom + feet and d < ring.dTo - feet, "inside the ring's ends")
                    assertTrue(v > ring.vFrom + feet and v < ring.vTo - feet, "inside the ring's sides")
                    local nearD = math.min(d - ring.dFrom, ring.dTo - d)
                    local nearV = math.min(v - ring.vFrom, ring.vTo - v)
                    assertTrue(nearD < reach and nearV < reach, "in a corner")
                end
            end
        end
        for index = 1, 4 do
            local stack = stacks[index]
            assertTrue(stack ~= nil, "a stack in every corner")
            assertTrue(stack.top <= TCShowScene.RING_BALES.maxLevels - 1)
            shapesSeen[stack.count .. ":" .. stack.top] = true
        end
        -- Clear of where the class stands and the judge walks.
        local line = TCShowScene.getRingLine(scene, 30)
        table.insert(line, TCShowScene.getJudgeSpot(scene, 30, 0, false))
        table.insert(line, TCShowScene.getJudgeSpot(scene, 30, 0.99, false))
        table.insert(line, TCShowScene.getJudgeSpot(scene, 30, 0, true))
        for _, bale in ipairs(bales) do
            for _, spot in ipairs(line) do
                assertTrue(math.sqrt((spot.x - bale.x) ^ 2 + (spot.z - bale.z) ^ 2) > 2.5, "clear of the ring's work")
            end
        end
        local again = byKind(TCShowScene.layOut(scene).props, "bale")
        local first = byKind(TCShowScene.layOut(scene).props, "bale")
        for i = 1, #again do
            assertEquals(again[i].x, first[i].x)
            assertEquals(again[i].yaw, first[i].yaw)
            assertEquals(again[i].level, first[i].level)
        end
    end
    local kinds = 0
    for _ in pairs(shapesSeen) do
        kinds = kinds + 1
    end
    assertTrue(kinds > 2, "not every corner the same stack")
end)

test("pens: an animal in each pen it's there for, facing out, its rosettes along the front hurdle", function()
    setup()
    local scene, rect = makeScene()
    scene.pens = 4
    local pens = {
        present("COW_HOLSTEIN", { placing = 1, champion = true }),
        { subTypeName = "COW_ANGUS", age = 20 },                   -- not there yet
        present("SHEEP_LANDRACE", { placing = 4 }),
        {},                                                        -- empty
        present("COW_ANGUS"),                                      -- past the scene's pens
    }
    local props = TCShowScene.layOutPens(scene, pens)
    local animals, rosettes = byKind(props, "animal"), byKind(props, "rosette")
    assertEquals(#animals, 2)
    assertEquals(animals[1].pen, 1)
    assertEquals(animals[1].subTypeName, "COW_HOLSTEIN")
    assertEquals(animals[1].age, 20)
    assertEquals(animals[1].variation, 2)
    assertEquals(animals[2].pen, 3)
    local places = TCShowScene.getPens(scene)
    assertNear(animals[1].x, places[1].x, 0.001)
    assertNear(animals[1].yaw, places[1].yaw, 0.001)

    assertEquals(#rosettes, 3)
    assertEquals(rosettes[1].rosette, TCShowScene.ROSETTE_CHAMPION, "the champion's first")
    assertEquals(rosettes[2].rosette, "first")
    assertEquals(rosettes[3].rosette, "commended")
    assertEquals(rosettes[3].pen, 3)
    local hurdle = TCShowScene.SIZES.penHurdle
    local lastD = nil
    for i = 1, 2 do
        local prop = rosettes[i]
        assertNear(prop.x, places[1].frontX, 0.001, "on the pen's front hurdle's footprint")
        assertEquals(prop.width, hurdle.length)
        assertEquals(prop.length, hurdle.width)
        local u = rosetteLocal(rect, prop)
        local d = scene.nearEdge - u
        if lastD ~= nil then
            assertNear(d - lastD, TCShowScene.ROSETTE.spacing, 0.001, "spaced, from the entrance end")
        end
        lastD = d
    end
    -- Every prop names what it shows, each name once.
    local keys = {}
    for _, prop in ipairs(props) do
        assertTrue(prop.key ~= nil and not keys[prop.key])
        keys[prop.key] = true
    end
    assertEquals(#TCShowScene.layOutPens(makeScene(40, 30), pens), 0, "no arena")
    assertEquals(#TCShowScene.layOutPens(makeScene(nil, nil, "auction"), pens), 0, "not the show's")
end)

-- 188: the breeders' pens ---------------------------------------------------------------------

-- Breeders, cattle and sheep in turn, each with a trailer (or none).
local function withBreeders(scene, count, trailer)
    scene.breeders = {}
    for i = 1, count or 6 do
        local cattle = i % 2 == 1
        table.insert(scene.breeders, { length = cattle and 4 or 2, depth = 2, trailer = trailer ~= false,
            typeName = cattle and "COW" or "SHEEP" })
    end
    return scene
end

-- A rectangle in (d, v) from a pen of getAreas' units, grown by margin.
local function rectOf(pen, margin)
    margin = margin or 0
    return { dFrom = pen.dFrom - margin, dTo = pen.dTo + margin, vFrom = pen.vFrom - margin, vTo = pen.vTo + margin }
end

local function overlaps(a, b)
    return a.dFrom < b.dTo - 0.001 and b.dFrom < a.dTo - 0.001 and a.vFrom < b.vTo - 0.001 and b.vFrom < a.vTo - 0.001
end

test("199: the lane beside the ring narrowed where that lets a strip of breeders' pens fit past the stands and the pens", function()
    setup()
    local R, S = TCShowScene.RING, TCShowScene.STANDS
    -- 120 x 80 m: with the full 10 m lanes no strip fits past the stands or
    -- the small pens.
    local scene = makeScene(60, 40)
    scene.pens = 9
    local plain = TCShowScene.getAreas(scene)
    local fullStandV = plain.stands[1].v
    assertNear(fullStandV, R.width * 0.5 + 10 + 2 * TCShowScene.LANE_CLEARANCE + S.depth * 0.5, 0.001,
        "no breeders: the full lane")
    withBreeders(scene, 8, false)
    local areas = TCShowScene.getAreas(scene)
    assertTrue(areas.stands[1].v < fullStandV - 0.001, "the stands nearer the ring")
    assertTrue(areas.pens.vTo > plain.pens.vTo + 0.001, "the small pens nearer it too")
    local sides = {}
    for _, unit in pairs(areas.breeders) do
        sides[unit.side] = (sides[unit.side] or 0) + 1
        if unit.side > 0 then
            assertTrue(unit.pen.vFrom >= areas.stands[1].v + S.depth * 0.5 - 0.001, "past the stands")
        else
            assertTrue(unit.pen.vTo <= areas.pens.vFrom + 0.001, "past the small pens")
        end
        assertTrue(math.abs(unit.pen.vFrom) <= 40 - TCShowScene.EDGE + 0.001 and
            math.abs(unit.pen.vTo) <= 40 - TCShowScene.EDGE + 0.001, "inside the showground")
    end
    assertTrue((sides[1] or 0) > 0, "pens past the stands")
    assertTrue((sides[-1] or 0) > 0, "pens past the small pens")
    -- Each side's lane still MIN_RING_LANE wide at least.
    for _, lane in ipairs(areas.lanes) do
        assertTrue(2 * lane.halfWidth >= TCShowScene.MIN_RING_LANE - 0.001)
    end
end)

test("188: breeders' pens: as many as there's room for, inside the arena, clear of the ring, pens, stands, lines and each other", function()
    setup()
    local scene, rect = makeScene(80, 50)
    scene.pens = 9
    withBreeders(scene, 6)
    local areas = TCShowScene.getAreas(scene)
    local units = TCShowScene.listBreederUnits(scene, areas)
    assertEquals(#units, 6, "room for all on a 160 x 100 m showground")
    assertEquals(TCShowScene.countBreederPens(scene), 6)
    local depth = math.abs(scene.farEdge - scene.nearEdge)
    local others = { { dFrom = areas.ring.dFrom, dTo = areas.ring.dTo, vFrom = areas.ring.vFrom, vTo = areas.ring.vTo } }
    local pens = areas.pens
    table.insert(others, { dFrom = pens.dFrom, dTo = pens.dFrom + pens.count * pens.size, vFrom = pens.vFrom,
        vTo = pens.vTo })
    for _, stand in ipairs(areas.stands) do
        local half = TCShowScene.STANDS.depth * 0.5
        table.insert(others, { dFrom = stand.d - half, dTo = stand.d + half, vFrom = stand.v - half, vTo = stand.v + half })
    end
    local lines = areas.lines
    table.insert(others, { dFrom = lines.dFrom, dTo = lines.dTo, vFrom = lines.vFrom,
        vTo = lines.vFrom + lines.count * lines.bayWidth })
    local B = TCShowScene.BREEDERS
    for i, unit in ipairs(units) do
        local pen = unit.pen
        local size = TCShowScene.getBreederUnitSize(scene.breeders[unit.index])
        assertNear(pen.dTo - pen.dFrom, unit.alongD and size.length or size.depth, 0.001, "its stock's size")
        assertTrue(pen.dFrom >= -0.001 and pen.dTo <= depth + 0.001, "inside the arena along it")
        assertTrue(pen.vFrom >= -scene.halfV + TCShowScene.EDGE - 0.001 and pen.vTo <= scene.halfV - TCShowScene.EDGE + 0.001,
            "inside it across")
        for _, other in ipairs(others) do
            assertTrue(not overlaps(rectOf(pen, 1), other), "clear of the ring, pens, stands and lines")
        end
        for j = i + 1, #units do
            assertTrue(not overlaps(rectOf(pen), rectOf(units[j].pen)), "clear of each other")
        end
        -- The trailer behind the pen, the breeder in front.
        local middleD, middleV = (pen.dFrom + pen.dTo) * 0.5, (pen.vFrom + pen.vTo) * 0.5
        assertTrue((unit.trailer.d - middleD) * unit.facing.d + (unit.trailer.v - middleV) * unit.facing.v < 0, "behind")
        assertTrue((unit.holder.d - middleD) * unit.facing.d + (unit.holder.v - middleV) * unit.facing.v > 0, "in front")
        local trailerRect = unit.alongD and { dFrom = unit.trailer.d - B.trailerLength * 0.5,
            dTo = unit.trailer.d + B.trailerLength * 0.5, vFrom = unit.trailer.v - B.trailerWidth * 0.5,
            vTo = unit.trailer.v + B.trailerWidth * 0.5 } or { dFrom = unit.trailer.d - B.trailerWidth * 0.5,
            dTo = unit.trailer.d + B.trailerWidth * 0.5, vFrom = unit.trailer.v - B.trailerLength * 0.5,
            vTo = unit.trailer.v + B.trailerLength * 0.5 }
        assertTrue(trailerRect.vFrom >= -scene.halfV - 0.001 and trailerRect.vTo <= scene.halfV + 0.001,
            "its trailer on the showground")
        for _, other in ipairs(units) do
            assertTrue(not overlaps(trailerRect, rectOf(other.pen)), "its trailer clear of every pen")
        end
        -- 193: it may reach past its pen's ends, but never into another
        -- trailer.
        for j = i + 1, #units do
            local otherUnit = units[j]
            local otherRect = otherUnit.alongD and { dFrom = otherUnit.trailer.d - B.trailerLength * 0.5,
                dTo = otherUnit.trailer.d + B.trailerLength * 0.5, vFrom = otherUnit.trailer.v - B.trailerWidth * 0.5,
                vTo = otherUnit.trailer.v + B.trailerWidth * 0.5 } or { dFrom = otherUnit.trailer.d - B.trailerWidth * 0.5,
                dTo = otherUnit.trailer.d + B.trailerWidth * 0.5, vFrom = otherUnit.trailer.v - B.trailerLength * 0.5,
                vTo = otherUnit.trailer.v + B.trailerLength * 0.5 }
            assertTrue(not overlaps(trailerRect, otherRect), "clear of every other trailer")
        end
    end
    -- In the world: each pen's middle, facing out, its trailer's spot.
    local list = TCShowScene.getBreederPens(scene)
    assertEquals(#list, 6)
    for _, item in ipairs(list) do
        assertTrue(item.placed)
        local u, v = toLocal(rect, item.x, item.z)
        assertTrue(math.abs(u) < rect.halfU and math.abs(v) < rect.halfV)
        assertTrue(item.trailer ~= nil and item.holder ~= nil)
    end
end)

test("188: a small showground has no breeders; a long narrow one has them across the far end, the trailer lines behind them at the back; the rest left out in order", function()
    setup()
    local small = withBreeders(makeScene(60, 30), 6)
    assertEquals(TCShowScene.countBreederPens(small), 0)
    assertEquals(#TCShowScene.getWalkways(small), 3, "no breeders' lanes")
    local long = withBreeders(makeScene(80, 30), 14)
    local areas = TCShowScene.getAreas(long)
    local units = TCShowScene.listBreederUnits(long, areas)
    assertTrue(#units > 0 and #units < 14, "some, not all")
    local B = TCShowScene.BREEDERS
    for _, unit in ipairs(units) do
        assertEquals(unit.side, 0, "across the far end")
        assertTrue(unit.pen.dFrom > areas.crossD, "past the cross aisle")
        assertTrue(unit.trailer.d + B.trailerWidth * 0.5 < areas.lines.dFrom, "before the trailer lines, trailer and all")
    end
    -- Without trailers they take less room.
    local noTrailers = withBreeders(makeScene(80, 30), 14, false)
    assertTrue(TCShowScene.countBreederPens(noTrailers) >= #units)
end)

test("193: a breeder's pen is sized for their stock; small pens without trailers stand a gap apart", function()
    setup()
    -- Four cows: a 3-hurdle front holds them (5 a pen less the bale's corner);
    -- six need four hurdles; eight sheep fit in two.
    assertEquals(TCShowScene.getBreederPenSize("COW", 4).length, 3)
    assertEquals(TCShowScene.getBreederPenSize("COW", 6).length, 4)
    assertEquals(TCShowScene.getBreederPenSize("SHEEP", 8).length, 2)
    assertEquals(TCShowScene.getBreederPenSize("COW", 2).length, 2, "two hurdles at least")
    for _, case in ipairs({ { "COW", 6 }, { "SHEEP", 8 }, { "PIG", 6 }, { "HORSE", 4 } }) do
        local size = TCShowScene.getBreederPenSize(case[1], case[2])
        assertTrue(TCShowScene.getBreederPenRoom(case[1], size.length, size.depth) >= case[2], case[1])
    end

    -- Sheep pens with no trailers along one strip: a gap apart, no more.
    local scene = makeScene(80, 30)
    scene.breeders = {}
    for _ = 1, 4 do
        table.insert(scene.breeders, { length = 2, depth = 2, trailer = false, typeName = "SHEEP" })
    end
    local units = TCShowScene.listBreederUnits(scene, TCShowScene.getAreas(scene))
    assertEquals(#units, 4)
    local byStrip = {}
    for _, unit in ipairs(units) do
        byStrip[unit.strip] = byStrip[unit.strip] or {}
        table.insert(byStrip[unit.strip], unit.alongD and { unit.pen.dFrom, unit.pen.dTo } or
            { unit.pen.vFrom, unit.pen.vTo })
    end
    local pairsChecked = 0
    for _, spans in pairs(byStrip) do
        table.sort(spans, function(a, b) return a[1] < b[1] end)
        for k = 2, #spans do
            assertNear(spans[k][1] - spans[k - 1][2], TCShowScene.BREEDERS.gap, 0.001)
            pairsChecked = pairsChecked + 1
        end
    end
    assertTrue(pairsChecked > 0, "two on a strip at least")
end)

test("the trailer lines are at the back: nothing laid out past them, just behind the far breeders' strips they need, else by the cross aisle", function()
    setup()
    local L = TCShowScene.TRAILER_LINES
    local B = TCShowScene.BREEDERS
    -- Room on the sides for every breeder: no strip across the far end,
    -- the lines straight past the cross aisle.
    local wide = withBreeders(makeScene(80, 50), 2)
    local wideAreas = TCShowScene.getAreas(wide)
    assertEquals(TCShowScene.countBreederPens(wide), 2)
    for _, strip in ipairs(wideAreas.breederStrips) do
        assertTrue(strip.side ~= 0, "the sides only")
    end
    assertNear(wideAreas.lines.dFrom, wideAreas.ring.dTo + L.gap, 0.001)
    -- More: strips across the far end, the lines just behind the last used.
    for _, scene in ipairs({ withBreeders(makeScene(80, 30), 14), withBreeders(makeScene(80, 50), 14) }) do
        local areas = TCShowScene.getAreas(scene)
        local lines = areas.lines
        local farBack = nil
        for _, strip in ipairs(areas.breederStrips) do
            if strip.side == 0 then
                farBack = math.max(farBack or 0, strip.back)
            end
        end
        assertTrue(farBack ~= nil, "strips across the far end")
        assertNear(lines.dFrom, farBack + B.lane, 0.001, "just behind them")
        -- Nothing on the ground past the lines' back: the far bunting's
        -- gap opens straight onto their open back.
        for _, prop in ipairs(TCShowScene.layOut(scene).props) do
            if prop.kind ~= "bunting" and prop.plot == nil then
                local points = TCAuctionLayout.getFootprintCorners(prop.x, prop.z, prop.yaw or 0, prop.width or 1,
                    prop.length or 1)
                for _, point in ipairs(points) do
                    local d = dvOf(scene, point.x, point.z)
                    assertTrue(d < lines.dTo + TCShowScene.GRAVEL.margin + 0.01, prop.kind .. " not past the lines")
                end
            end
        end
    end
end)

test("182: the trailer lines' gravel never runs under the breeders' pens or their straw", function()
    setup()
    for _, scene in ipairs({ (makeScene(80, 50)), (makeScene(80, 30)), (makeScene(80, 50, nil, 5, 0.6)) }) do
        scene.pens = 4
        withBreeders(scene, 6)
        local lines = TCShowScene.getAreas(scene).lines
        local margin = TCShowScene.GRAVEL.margin
        local vTo = lines.vFrom + lines.count * lines.bayWidth
        local props = TCShowScene.layOut(scene).props
        for _, prop in ipairs(props) do
            if prop.kind == "penStraw" or prop.kind == "penHurdle" then
                local points = TCAuctionLayout.getFootprintCorners(prop.x, prop.z, prop.yaw, prop.width, prop.length)
                for _, point in ipairs(points) do
                    local d, v = dvOf(scene, point.x, point.z)
                    local inside = d > lines.dFrom - margin + 0.01 and d < lines.dTo + margin - 0.01 and
                        v > lines.vFrom - margin + 0.01 and v < vTo + margin - 0.01
                    assertTrue(not inside, prop.kind .. " clear of the gravel")
                end
            end
        end
    end
end)

test("188: the crowd's lanes run in front of every strip of breeders' pens, clear of their hurdles and straw", function()
    setup()
    for _, scene in ipairs({ (makeScene(80, 50)), (makeScene(80, 30)), (makeScene(80, 50, nil, 5, 0.6)) }) do
        scene.pens = 4
        withBreeders(scene, 6)
        local walkways = TCShowScene.getWalkways(scene)
        local strips = TCShowScene.getAreas(scene).breederStrips
        assertTrue(#strips > 0)
        -- A side's strip is in two halves either side of the cross aisle,
        -- one lane for both.
        local own, lanes = 0, {}
        for _, strip in ipairs(strips) do
            local key = strip.side .. ":" .. tostring(strip.laneV or strip.laneD)
            if strip.ownLane and not lanes[key] then
                lanes[key] = true
                own = own + 1
            end
        end
        assertEquals(#walkways, 3 + own, "a lane for each strip with its own")
        -- As the crowd walks them: each drawn half the end aisle long at its
        -- far end, which TCAuctionScene.getWalks trims off.
        local trim = (scene.endAisle or 0) * 0.5
        for _, walkway in ipairs(walkways) do
            local dx, dz = walkway.x2 - walkway.x1, walkway.z2 - walkway.z1
            local length = math.sqrt(dx * dx + dz * dz)
            local keep = (length - trim) / length
            walkway.x2, walkway.z2 = walkway.x1 + dx * keep, walkway.z1 + dz * keep
        end
        for _, prop in ipairs(TCShowScene.layOut(scene).props) do
            if prop.kind ~= "cone" and prop.kind ~= "linesGravel" then
                local points = TCAuctionLayout.getFootprintCorners(prop.x, prop.z, prop.yaw, prop.width, prop.length)
                table.insert(points, { x = prop.x, z = prop.z })
                for i, walkway in ipairs(walkways) do
                    for _, point in ipairs(points) do
                        assertTrue(distanceToWalkway(walkway, point.x, point.z) >= walkway.halfWidth - 0.01,
                            prop.kind .. " clear of walkway " .. i)
                    end
                end
            end
        end
    end
end)

test("188: a breeder's pen: hurdles all round, bare ground and straw under it, a bale in a corner, the crowd at its front", function()
    setup()
    local scene = withBreeders(makeScene(80, 50), 2)
    scene.pens = 0
    local areas = TCShowScene.getAreas(scene)
    local dressed = TCShowScene.layOut(scene)
    -- Each pen's walls: (length + depth) * 2 hurdles.
    local expected = 0
    for _, entry in ipairs(scene.breeders) do
        expected = expected + 2 * (entry.length + entry.depth)
    end
    assertEquals(#byKind(dressed.props, "penHurdle"), expected)
    local bales = {}
    for _, prop in ipairs(byKind(dressed.props, "bale")) do
        if prop.breeder ~= nil then
            table.insert(bales, prop)
        end
    end
    assertEquals(#bales, 2, "a bale each")
    local margin = TCShowScene.PEN_GROUND_MARGIN
    local ground = TCShowScene.getPenGround(scene)
    assertEquals(#ground, 3, "bare ground under each, and the trailer lines' after them")
    for i, unit in ipairs(TCShowScene.listBreederUnits(scene, areas)) do
        local dMin, dMax, vMin, vMax = math.huge, -math.huge, math.huge, -math.huge
        for _, corner in ipairs(ground[i]) do
            local d, v = dvOf(scene, corner.x, corner.z)
            dMin, dMax, vMin, vMax = math.min(dMin, d), math.max(dMax, d), math.min(vMin, v), math.max(vMax, v)
        end
        assertNear(dMin, unit.pen.dFrom - margin, 0.001)
        assertNear(vMax, unit.pen.vTo + margin, 0.001)
        local d, v = dvOf(scene, bales[i].x, bales[i].z)
        assertTrue(d > unit.pen.dFrom and d < unit.pen.dTo and v > unit.pen.vFrom and v < unit.pen.vTo, "its bale inside")
    end
    -- Straw: the tiles filling each pen and its margin.
    local strawArea = 0
    for _, tile in ipairs(byKind(dressed.props, "penStraw")) do
        strawArea = strawArea + tile.width * tile.length
    end
    local want = 0
    local S = TCShowScene.STRAW.margin
    for _, unit in ipairs(TCShowScene.listBreederUnits(scene, areas)) do
        want = want + (unit.pen.dTo - unit.pen.dFrom + 2 * S) * (unit.pen.vTo - unit.pen.vFrom + 2 * S)
    end
    assertNear(strawArea, want, 0.01)
    -- Two of the crowd at each pen's front.
    local spots = 0
    for _, spot in ipairs(dressed.spots) do
        if spot.category == TCShowScene.SPOT.STAND then
            spots = spots + 1
        end
    end
    -- (195: none at the gazebos beside the careers stand.)
    local candidateStands = #TCShowScene.getCandidateStands(#areas.stands)
    assertEquals(spots, (#areas.stands - candidateStands) * 2 + 2 * 2)
end)

test("188: a breeder's animals each in a place of their own inside the pen, off the bale's corner, the same on every machine", function()
    setup()
    local scene = withBreeders(makeScene(80, 50, nil, 3, 0.3), 2)
    local areas = TCShowScene.getAreas(scene)
    for index, unit in ipairs(TCShowScene.listBreederUnits(scene, areas)) do
        local spots, bale = TCShowScene.getBreederAnimalSpots(scene, index)
        local stock = scene.breeders[index].typeName == "COW" and 6 or 8
        assertTrue(#spots >= stock, "room for a breeder's stock")
        local cell = TCShowScene.ANIMAL_CELL[scene.breeders[index].typeName]
        local inset = TCShowScene.BREEDERS.inset
        for i, spot in ipairs(spots) do
            local d, v = dvOf(scene, spot.x, spot.z)
            assertTrue(d - cell * 0.5 >= unit.pen.dFrom + inset - 0.01 and d + cell * 0.5 <= unit.pen.dTo - inset + 0.01,
                "inside the hurdles")
            assertTrue(v - cell * 0.5 >= unit.pen.vFrom + inset - 0.01 and v + cell * 0.5 <= unit.pen.vTo - inset + 0.01)
            assertTrue(math.sqrt((spot.x - bale.x) ^ 2 + (spot.z - bale.z) ^ 2) > cell * 0.9, "not on the bale")
            for j = i + 1, #spots do
                assertTrue(math.sqrt((spot.x - spots[j].x) ^ 2 + (spot.z - spots[j].z) ^ 2) > cell * 0.9, "its own place")
            end
        end
        local again = TCShowScene.getBreederAnimalSpots(scene, index)
        assertEquals(again[1].x, spots[1].x)
        assertEquals(again[1].yaw, spots[1].yaw)
    end
end)

test("188: the class in the ring: a line along it, inside it, facing -v; the judge walks it, then stands back", function()
    setup()
    local scene = makeScene()
    local areas = TCShowScene.getAreas(scene)
    for _, count in ipairs({ 1, 5, 14 }) do
        local line = TCShowScene.getRingLine(scene, count)
        assertEquals(#line, count)
        for i, spot in ipairs(line) do
            local d, v = dvOf(scene, spot.x, spot.z)
            assertTrue(d > areas.ring.dFrom and d < areas.ring.dTo and v > areas.ring.vFrom and v < areas.ring.vTo,
                "inside the ring")
            assertTrue(math.cos(spot.yaw) < -0.99, "facing -v")
            for j = i + 1, #line do
                local apart = math.sqrt((spot.x - line[j].x) ^ 2 + (spot.z - line[j].z) ^ 2)
                assertTrue(apart >= TCShowScene.RING_LINE.spacing - 0.01, "spaced")
            end
        end
    end
    assertEquals(#TCShowScene.getRingLine(scene, 0), 0)
    local line = TCShowScene.getRingLine(scene, 5)
    local first = TCShowScene.getJudgeSpot(scene, 5, 0, false)
    local last = TCShowScene.getJudgeSpot(scene, 5, 0.99, false)
    assertNear((dvOf(scene, first.x, first.z)), (dvOf(scene, line[1].x, line[1].z)), 0.001, "in front of the first")
    assertNear((dvOf(scene, last.x, last.z)), (dvOf(scene, line[5].x, line[5].z)), 0.001, "then the last")
    assertTrue(math.cos(first.yaw) > 0.99, "facing the line")
    local back = TCShowScene.getJudgeSpot(scene, 5, 1, true)
    local _, backV = dvOf(scene, back.x, back.z)
    assertNear(backV, TCShowScene.RING_LINE.judgeBackV, 0.001)
    assertEquals(TCShowScene.getRingLine(makeScene(40, 30), 3)[1], nil, "no arena")
end)

test("188: the late props: breeders' animals at their places, the ring's line, a player's animal in the ring out of its pen with its rosettes left on it", function()
    setup()
    local scene = withBreeders(makeScene(80, 50), 2)
    scene.pens = 3
    local pens = { present("COW_HOLSTEIN", { placing = 1 }), present("COW_HOLSTEIN"), {} }
    local extra = {
        inRing = { [2] = true },
        breeders = {
            [1] = { animals = { { id = 1, subTypeName = "COW_HOLSTEIN", age = 14, variation = 2 },
                { id = 3, subTypeName = "COW_HOLSTEIN", age = 30, variation = 1 } }, rosettes = { "champion", "first" } },
            [2] = { animals = {}, rosettes = {} },
        },
        ring = { { subTypeName = "COW_HOLSTEIN", age = 20, variation = 1 },
            { subTypeName = "COW_HOLSTEIN", age = 22, variation = 3 } },
    }
    local props = TCShowScene.layOutPens(scene, pens, extra)
    local inPens, inBreeders, inRing = 0, {}, 0
    for _, prop in ipairs(byKind(props, "animal")) do
        if prop.pen ~= nil then
            inPens = inPens + 1
            assertEquals(prop.pen, 1, "pen 2's animal is in the ring")
        elseif prop.breeder ~= nil then
            table.insert(inBreeders, prop)
        elseif prop.ring ~= nil then
            inRing = inRing + 1
        end
    end
    assertEquals(inPens, 1)
    assertEquals(inRing, 2)
    assertEquals(#inBreeders, 2)
    local spots = TCShowScene.getBreederAnimalSpots(scene, 1)
    assertNear(inBreeders[1].x, spots[1].x, 0.001, "animal 1 at the first place")
    assertNear(inBreeders[2].x, spots[3].x, 0.001, "animal 3 at the third")
    local ring = TCShowScene.getRingLine(scene, 2)
    for _, prop in ipairs(byKind(props, "animal")) do
        if prop.ring ~= nil then
            assertNear(prop.x, ring[prop.ring].x, 0.001)
        end
    end
    -- Rosettes: pen 1's, and breeder 1's along their pen's front.
    local breederRosettes, penRosettes = {}, 0
    for _, prop in ipairs(byKind(props, "rosette")) do
        if prop.breeder ~= nil then
            table.insert(breederRosettes, prop)
        else
            penRosettes = penRosettes + 1
        end
    end
    assertEquals(penRosettes, 1)
    assertEquals(#breederRosettes, 2)
    assertEquals(breederRosettes[1].rosette, "champion", "in the order given")
    local unit = TCShowScene.getAreas(scene).breeders[1]
    for _, prop in ipairs(breederRosettes) do
        local fx, fz = math.sin(prop.yaw), math.cos(prop.yaw)
        local d, v = dvOf(scene, prop.x + fz * prop.offsetX, prop.z - fx * prop.offsetX)
        if unit.alongD then
            assertNear(v, unit.front, 0.001, "on the front's hurdles")
            assertTrue(d > unit.pen.dFrom and d < unit.pen.dTo)
        else
            assertNear(d, unit.front, 0.001)
            assertTrue(v > unit.pen.vFrom and v < unit.pen.vTo)
        end
    end
    -- Every prop names what it shows, each name once.
    local keys = {}
    for _, prop in ipairs(props) do
        assertTrue(prop.key ~= nil and not keys[prop.key], tostring(prop.key))
        keys[prop.key] = true
    end
end)

test("182: a stall's stand carries its role for its sign, the other stands none", function()
    setup()
    local scene = makeScene()
    local dressed = TCShowScene.layOut(scene)
    local stalls = TCShowScene.getStallStands(#TCShowScene.getAreas(scene).stands)
    local roles = {}
    local plain = 0
    for _, prop in ipairs(byKind(dressed.props, "stand")) do
        if prop.stall ~= nil then
            assertEquals(roles[prop.stall], nil, "one stand a stall")
            roles[prop.stall] = true
        else
            plain = plain + 1
        end
    end
    for role in pairs(stalls) do
        assertTrue(roles[role], "a signed stand for " .. role)
    end
    local stallCount = 0
    for _ in pairs(stalls) do
        stallCount = stallCount + 1
    end
    -- 205: three stalls on five stands (the ball-throwing stall's the third).
    assertEquals(stallCount, 3)
    assertEquals(plain, #byKind(dressed.props, "stand") - stallCount)
end)

-- The drop-off boards: one past each end of the lines, halfway along the
-- bays, facing out along them, in the showground and clear of the bays.
test("182: a drop-off board past each end of the lines, halfway along, facing out", function()
    setup()
    for _, case in ipairs({ { 60, 30, 0 }, { 60, 30, 1.1 }, { 80, 50, 0.4 } }) do
        local scene, rect = makeScene(case[1], case[2], nil, nil, case[3])
        local areas = TCShowScene.getAreas(scene)
        local lines = areas.lines
        local vTo = lines.vFrom + lines.count * lines.bayWidth
        local spots = TCShowScene.getDropOffSigns(scene, areas)
        assertEquals(#spots, 2, "one at each end")
        local signs = byKind(TCShowScene.layOut(scene).props, "showDropOffSign")
        assertEquals(#signs, 2)
        local faces = {}
        for i, spot in ipairs(spots) do
            assertNear(spot.d, (lines.dFrom + lines.dTo) * 0.5, 0.001, "halfway along the bays")
            if spot.faceV < 0 then
                assertTrue(spot.v < lines.vFrom, "past the -v end")
            else
                assertTrue(spot.v > vTo, "past the +v end")
            end
            faces[spot.faceV] = true
            local sign = signs[i]
            local _, v = toLocal(rect, sign.x, sign.z)
            assertTrue(math.abs(v) <= rect.halfV, "in the showground")
            -- Facing out: away from the lines' middle, across the showground.
            local cosA, sinA = math.cos(rect.angle), math.sin(rect.angle)
            local fx, fz = math.sin(sign.yaw), math.cos(sign.yaw)
            local facingV = -fx * sinA + fz * cosA
            assertTrue(facingV * spot.faceV > 0.99, "facing out along the lines")
        end
        assertTrue(faces[-1] and faces[1])
    end
end)

test("182: with no room past the lines' ends, one board at the mouth of the middle line", function()
    setup()
    -- 8 bays of 5 m fill 2 * (21.5 - 1.5) = 40 m exactly.
    local scene = makeScene(60, 21.5)
    local areas = TCShowScene.getAreas(scene)
    local lines = areas.lines
    assertEquals(lines.count, 8)
    local spots = TCShowScene.getDropOffSigns(scene, areas)
    assertEquals(#spots, 1)
    assertNear(spots[1].v, lines.vFrom + math.floor(lines.count / 2) * lines.bayWidth, 0.001)
    local size = TCShowScene.SIZES.showDropOffSign
    assertTrue(spots[1].d + size.length * 0.5 < lines.dFrom, "at the mouth, not in a bay")
    assertTrue(spots[1].d - size.length * 0.5 > areas.crossD + areas.crossHalf, "past the cross aisle")
    assertEquals(spots[1].faceV, nil, "facing the ring")
end)

-- The parked trailer: the middle of an end bay, nose to the ring, the end
-- from the seed first, then the other; none with too few bays or for
-- another kind's day.
test("the drop-off zone's trailer: an end bay's middle, nose to the ring, both ends tried", function()
    setup()
    for _, case in ipairs({ { 60, 30, 0 }, { 60, 30, 1.1 }, { 80, 50, 0.4 } }) do
        local scene, rect = makeScene(case[1], case[2], nil, nil, case[3])
        local lines = TCShowScene.getAreas(scene).lines
        local spots = TCShowScene.getDisplayTrailerSpots(scene)
        assertEquals(#spots, 2)
        local bays = {}
        for _, spot in ipairs(spots) do
            bays[spot.bay] = true
            assertEquals(TCShowScene.findBay(scene, spot.x, spot.z), spot.bay, "in its bay")
            local u, v = toLocal(rect, spot.x, spot.z)
            assertNear(v, lines.vFrom + (spot.bay - 0.5) * lines.bayWidth, 0.001, "across the bay's middle")
            -- Facing along the lines towards the ring (the entrance end, +u).
            local cosA, sinA = math.cos(rect.angle), math.sin(rect.angle)
            local fx, fz = math.sin(spot.yaw), math.cos(spot.yaw)
            assertTrue(fx * cosA + fz * sinA > 0.99, "nose to the ring")
        end
        assertTrue(bays[1] and bays[lines.count], "one end, then the other")
    end
end)

test("the drop-off zone's trailer: same spots on every machine, the end first from the seed", function()
    setup()
    local firsts = {}
    for seed = 1, 20 do
        local a = TCShowScene.getDisplayTrailerSpots(makeScene(nil, nil, nil, seed))
        local b = TCShowScene.getDisplayTrailerSpots(makeScene(nil, nil, nil, seed))
        assertEquals(a[1].bay, b[1].bay)
        assertNear(a[1].x, b[1].x, 0.0001)
        firsts[a[1].bay] = true
    end
    assertTrue(firsts[1] and firsts[TCShowScene.TRAILER_LINES.maxBays], "either end can come first")
end)

test("the drop-off zone's trailer: none with too few bays, no lines or another kind's day", function()
    setup()
    local scene = makeScene()
    local areas = TCShowScene.getAreas(scene)
    local real = TCShowScene.getAreas
    TCShowScene.getAreas = function()
        areas.lines.count = TCShowScene.DISPLAY_TRAILER.minBays - 1
        return areas
    end
    assertEquals(#TCShowScene.getDisplayTrailerSpots(scene), 0, "one bay left for the players")
    TCShowScene.getAreas = function()
        areas.lines = nil
        return areas
    end
    assertEquals(#TCShowScene.getDisplayTrailerSpots(scene), 0, "no lines")
    TCShowScene.getAreas = real
    assertEquals(#TCShowScene.getDisplayTrailerSpots(makeScene(nil, nil, "auction")), 0, "the auction's")
    assertEquals(#TCShowScene.getDisplayTrailerSpots(nil), 0)
end)

test("182: no trailer lines, no drop-off board", function()
    setup()
    local scene = makeScene()
    local areas = TCShowScene.getAreas(scene)
    areas.lines = nil
    assertEquals(#TCShowScene.getDropOffSigns(scene, areas), 0)
end)

-- The results board: the chalkboard's show face, in front of the ring's
-- near side by its corner, facing the entrance, on the open ground between
-- the near cross aisle and the ring, clear of the crowd's walks.
test("182: the results board in front of the ring by its corner, facing the entrance, clear of the walks", function()
    setup()
    for _, case in ipairs({ { 60, 30, 0 }, { 60, 30, 1.1 }, { 80, 50, 0.4 }, { 60, 21.5, 2.5 } }) do
        local scene = makeScene(case[1], case[2], nil, nil, case[3])
        withBreeders(scene, 12)
        local areas = TCShowScene.getAreas(scene)
        local ring = areas.ring
        local boards = {}
        for _, prop in ipairs(byKind(TCShowScene.layOut(scene).props, "board")) do
            if prop.board == TCShowScene.RESULTS_BOARD.board then
                table.insert(boards, prop)
            end
        end
        assertEquals(#boards, 1)
        local board = boards[1]
        local corners = TCAuctionLayout.getFootprintCorners(board.x, board.z, board.yaw, board.width, board.length)
        for _, point in ipairs(corners) do
            local d, v = dvOf(scene, point.x, point.z)
            assertTrue(d > 0 and d < ring.dFrom - 0.25, "between the near aisle and the ring's hurdle feet")
            assertTrue(v > 0 and v < ring.vTo, "by the ring's +v corner, not past it into the lane")
        end
        -- Facing the entrance: towards the arena's near edge.
        local d0 = dvOf(scene, board.x, board.z)
        local d1 = dvOf(scene, board.x + math.sin(board.yaw), board.z + math.cos(board.yaw))
        assertNear(d1 - d0, -1, 0.001, "facing the entrance")
        for i, walk in ipairs(TCAuctionScene.getWalks(scene, TCShowScene.getWalkways(scene))) do
            for _, point in ipairs(corners) do
                assertTrue(distanceToWalkway(walk, point.x, point.z) >= walk.halfWidth - 0.01, "clear of walk " .. i)
            end
        end
    end
end)

test("the bunting round the showground keeps clear of the arena, the breeders' pens and their trailers", function()
    setup()
    local B = TCShowScene.BREEDERS
    for _, scene in ipairs({ (makeScene()), withBreeders((makeScene(80, 50)), 12), withBreeders((makeScene(110, 24)), 8),
        withBreeders((makeScene(80, 50, nil, 7, 0.9)), 12) }) do
        scene.pens = 9
        local function box(points)
            local box = { dFrom = math.huge, dTo = -math.huge, vFrom = math.huge, vTo = -math.huge }
            for _, point in ipairs(points) do
                local d, v = dvOf(scene, point.x, point.z)
                box.dFrom, box.dTo = math.min(box.dFrom, d), math.max(box.dTo, d)
                box.vFrom, box.vTo = math.min(box.vFrom, v), math.max(box.vTo, v)
            end
            return box
        end
        local function propBox(prop)
            return box(TCAuctionLayout.getFootprintCorners(prop.x, prop.z, prop.yaw, prop.width, prop.length))
        end
        local taken = {}
        for _, prop in ipairs(TCShowScene.layOut(scene).props) do
            table.insert(taken, { kind = prop.kind, box = propBox(prop) })
        end
        local areas = TCShowScene.getAreas(scene)
        for _, unit in ipairs(TCShowScene.listBreederUnits(scene, areas)) do
            if unit.trailer ~= nil then
                local alongD = unit.side ~= 0
                local halfD = (alongD and B.trailerLength or B.trailerWidth) * 0.5
                local halfV = (alongD and B.trailerWidth or B.trailerLength) * 0.5
                table.insert(taken, { kind = "trailer", box = { dFrom = unit.trailer.d - halfD,
                    dTo = unit.trailer.d + halfD, vFrom = unit.trailer.v - halfV, vTo = unit.trailer.v + halfV } })
            end
        end
        local strands = 0
        for _, prop in ipairs(TCAuctionScene.layOut(scene).props) do
            if prop.perimeter then
                strands = strands + 1
                local own = propBox(prop)
                for _, other in ipairs(taken) do
                    assertTrue(not overlaps(own, other.box), "bunting through a " .. other.kind)
                end
            end
        end
        assertTrue(strands > 0)
    end
end)

test("on a showground far bigger than the arena the bunting goes round what's laid out, not its edges", function()
    setup()
    local scene, rect = makeScene(200, 120)
    scene.pens = 9
    withBreeders(scene, 4)
    local nearD, farD, sideV = math.huge, -math.huge, 0
    for _, prop in ipairs(TCAuctionScene.layOut(scene).props) do
        if prop.perimeter then
            local d, v = dvOf(scene, prop.x, prop.z)
            nearD, farD, sideV = math.min(nearD, d), math.max(farD, d), math.max(sideV, math.abs(v))
        end
    end
    -- The rectangle reaches scene.farEdge + endAisle past the arena's near
    -- edge; the arena itself ends well short of that here.
    local rectFarD = math.abs(scene.farEdge - scene.nearEdge) + scene.endAisle
    assertTrue(farD < rectFarD - 40, "the far end drawn in")
    assertTrue(sideV < rect.halfV - 10, "the sides drawn in")
    -- Everything of the arena's inside it.
    for _, prop in ipairs(TCShowScene.layOut(scene).props) do
        if prop.plot == nil then
            local d, v = dvOf(scene, prop.x, prop.z)
            assertTrue(d < farD and math.abs(v) < sideV, prop.kind .. " inside the bunting")
        end
    end
    -- And the crowd's walks.
    local walks = TCAuctionScene.getWalks(scene, TCShowScene.getWalkways(scene))
    assertTrue(#walks > 0)
    for _, walk in ipairs(walks) do
        for _, point in ipairs({ { walk.x1, walk.z1 }, { walk.x2, walk.z2 } }) do
            local d, v = dvOf(scene, point[1], point[2])
            assertTrue(d < farD and math.abs(v) < sideV, "a walk inside the bunting")
        end
    end
end)

test("189: the ploughing match secretary's table: the table in front of them, the board beside it, both facing their way; none without a desk", function()
    setup()
    local D = TCShowScene.PLOUGH_DESK
    for _, yaw in ipairs({ 0, 1.2, math.pi }) do
        local scene = makeScene()
        scene.ploughDesk = { x = 40, z = 200, yaw = yaw }
        local layout = TCShowScene.layOut(scene)
        local stall = nil
        for _, entry in ipairs(layout.stalls) do
            if entry.role == TCShowScene.PLOUGH_DESK_ROLE then
                stall = entry
            end
        end
        assertTrue(stall ~= nil, "the secretary's a stallholder")
        assertEquals(stall.x, 40)
        assertEquals(stall.z, 200)
        assertEquals(stall.yaw, yaw)
        local fx, fz = math.sin(yaw), math.cos(yaw)
        local tables = {}
        for _, prop in ipairs(byKind(layout.props, "standTable")) do
            if prop.stall == TCShowScene.PLOUGH_DESK_ROLE then
                table.insert(tables, prop)
            end
        end
        assertEquals(#tables, 1)
        local tbl = tables[1]
        assertNear((tbl.x - 40) * fx + (tbl.z - 200) * fz, D.tableOut, 0.001, "in front of the secretary")
        assertNear(tbl.yaw, yaw, 0.001)
        local boards = {}
        for _, prop in ipairs(byKind(layout.props, "board")) do
            if prop.board == D.board then
                table.insert(boards, prop)
            end
        end
        assertEquals(#boards, 1)
        local board = boards[1]
        assertNear(board.yaw, yaw, 0.001, "facing the way the secretary does")
        local side = math.abs((board.x - tbl.x) * fz - (board.z - tbl.z) * fx)
        assertTrue(side >= tbl.length * 0.5 + board.width * 0.5, "beside the table's end, not on it")
    end

    -- No desk on the scene: no secretary, no table or board of theirs.
    local layout = TCShowScene.layOut(makeScene())
    for _, entry in ipairs(layout.stalls) do
        assertTrue(entry.role ~= TCShowScene.PLOUGH_DESK_ROLE)
    end
    for _, prop in ipairs(byKind(layout.props, "board")) do
        assertTrue(prop.board ~= D.board)
    end
    -- A showground with no room for an arena still has the desk by its plots.
    local small = makeScene(10, 10)
    small.ploughDesk = { x = 0, z = 0, yaw = 0 }
    assertEquals(#TCShowScene.layOut(small).stalls, 1)
end)

test("192: the sponsor's banners at the scene's spots, facing their way, with its brand; none without a sponsor", function()
    setup()
    local scene = makeScene()
    scene.sponsor = { brand = "FENDT", banners = { { x = 10, z = 220, yaw = 0.5 }, { x = -30, z = 260, yaw = 2.1 } } }
    local banners = byKind(TCShowScene.layOut(scene).props, "sponsorBanner")
    assertEquals(#banners, 2)
    for i, banner in ipairs(banners) do
        local spot = scene.sponsor.banners[i]
        assertEquals(banner.x, spot.x)
        assertEquals(banner.z, spot.z)
        assertEquals(banner.yaw, spot.yaw)
        assertEquals(banner.brand, "FENDT")
        assertEquals(banner.width, TCShowScene.SIZES.sponsorBanner.width)
    end
    -- None without a sponsor, and none on a showground with no arena's
    -- room either way: they're by the plots.
    assertEquals(#byKind(TCShowScene.layOut(makeScene()).props, "sponsorBanner"), 0)
    local small = makeScene(10, 10)
    small.sponsor = scene.sponsor
    assertEquals(#byKind(TCShowScene.layOut(small).props, "sponsorBanner"), 2)
end)

test("190: the livestock steward's table just past an end of the trailer lines, facing out, clear of the walks and breeders", function()
    setup()
    for _, case in ipairs({ { 60, 30, 0 }, { 60, 30, 1.1 }, { 80, 50, 0.4 }, { 70, 30, 2.5 } }) do
        for _, breeders in ipairs({ 0, 12 }) do
            local scene = makeScene(case[1], case[2], nil, nil, case[3])
            if breeders > 0 then
                withBreeders(scene, breeders)
            end
            local areas = TCShowScene.getAreas(scene)
            local lines = areas.lines
            local vTo = lines.vFrom + lines.count * lines.bayWidth
            local layout = TCShowScene.layOut(scene)
            local steward = nil
            for _, stall in ipairs(layout.stalls) do
                if stall.role == TCShowScene.LIVESTOCK_DESK_ROLE then
                    steward = stall
                end
            end
            assertTrue(steward ~= nil, "a steward on every showground the site picks")
            local d, v = dvOf(scene, steward.x, steward.z)
            assertTrue(v < lines.vFrom or v > vTo, "past an end of the lines")
            assertTrue(d >= lines.dFrom and d <= lines.dTo, "beside them")
            -- Facing out along the lines: a step forward is further from them.
            local _, v2 = dvOf(scene, steward.x + math.sin(steward.yaw), steward.z + math.cos(steward.yaw))
            assertNear(math.abs(v2) - math.abs(v), 1, 0.001, "facing out")
            local desk = {}
            for _, prop in ipairs(layout.props) do
                if (prop.kind == "standTable" and prop.stall == TCShowScene.LIVESTOCK_DESK_ROLE) or
                        (prop.kind == "board" and prop.board == TCShowScene.LIVESTOCK_DESK.board) then
                    table.insert(desk, prop)
                end
            end
            assertEquals(#desk, 2, "a table and a board")
            local walks = TCAuctionScene.getWalks(scene, TCShowScene.getWalkways(scene))
            for _, prop in ipairs(desk) do
                local corners = TCAuctionLayout.getFootprintCorners(prop.x, prop.z, prop.yaw, prop.width, prop.length)
                for _, point in ipairs(corners) do
                    local pd, pv = dvOf(scene, point.x, point.z)
                    assertTrue(math.abs(pv) <= scene.halfV, "on the showground")
                    for i, walk in ipairs(walks) do
                        assertTrue(distanceToWalkway(walk, point.x, point.z) >= walk.halfWidth - 0.01,
                            "clear of walk " .. i)
                    end
                    for _, unit in pairs(areas.breeders or {}) do
                        local pen = rectOf(unit.pen)
                        assertTrue(not (pd > pen.dFrom and pd < pen.dTo and pv > pen.vFrom and pv < pen.vTo),
                            "clear of a breeder's pen")
                    end
                end
            end
        end
    end
    -- A showground narrower than the site ever picks, its lines end to end:
    -- no room, no steward.
    local narrow = makeScene(60, 21.5)
    for _, stall in ipairs(TCShowScene.layOut(narrow).stalls) do
        assertTrue(stall.role ~= TCShowScene.LIVESTOCK_DESK_ROLE)
    end
end)

test("the match's onlookers: a small group at each watcher spot, facing its way, there only round the match; the same on every machine", function()
    local world = setup()
    world:load("src/util/TCPloughMatch.lua")
    local W = TCShowScene.PLOUGH_WATCHERS
    local start, finish = TCPloughMatch.START_HOUR, TCPloughMatch.END_HOUR
    local scene = makeScene()
    scene.ploughWatchers = {}
    for i = 1, 12 do
        table.insert(scene.ploughWatchers, { x = i * 45, z = 220 + (i % 2) * 10, yaw = i * 0.5 })
    end
    local function watchers(result)
        local list = {}
        for _, spot in ipairs(result.spots) do
            if spot.category == TCShowScene.SPOT.PLOUGH then
                table.insert(list, spot)
            end
        end
        return list
    end
    local spots = watchers(TCShowScene.layOut(scene))
    local byGroup = {}
    for _, spot in ipairs(spots) do
        byGroup[spot.group] = byGroup[spot.group] or {}
        table.insert(byGroup[spot.group], spot)
    end
    local groups = 0
    for _, group in pairs(byGroup) do
        groups = groups + 1
        assertTrue(#group >= W.minGroup and #group <= W.maxGroup, "minGroup to maxGroup a group")
    end
    assertEquals(groups, 12)
    for _, spot in ipairs(spots) do
        local nearest = math.huge
        local centre
        for _, watcher in ipairs(scene.ploughWatchers) do
            local distance = math.sqrt((spot.x - watcher.x) ^ 2 + (spot.z - watcher.z) ^ 2)
            if distance < nearest then
                nearest, centre = distance, watcher
            end
        end
        assertTrue(nearest <= W.spacing * (W.perRow + 1) * 0.5 + W.jitter, "beside the watcher spot")
        -- Never in front of it (towards the plot): the second row's behind.
        local ahead = (spot.x - centre.x) * math.sin(centre.yaw) + (spot.z - centre.z) * math.cos(centre.yaw)
        assertTrue(ahead <= W.jitter * 0.5 + 0.001, "not out in front")
        assertEquals(spot.yaw, centre.yaw)
        assertTrue(spot.hours.from >= start - W.arrive and spot.hours.from <= start, "there by the start")
        assertTrue(spot.hours.to >= finish and spot.hours.to <= finish + W.leave, "gone soon after the end")
    end

    -- The same again (every machine).
    local again = watchers(TCShowScene.layOut(scene))
    assertEquals(#again, #spots)
    for i, spot in ipairs(spots) do
        assertEquals(again[i].x, spot.x)
        assertEquals(again[i].hours.from, spot.hours.from)
    end

    -- None without watcher spots.
    assertEquals(#watchers(TCShowScene.layOut(makeScene())), 0)
end)
