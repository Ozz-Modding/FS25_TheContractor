-- Show site (164, spike): the pure half of TheContractorShowSite. The
-- agricultural show (165) is one combined day: a showground on grass (the
-- pens, trailer lines, ring, stands and crowd) and a ploughing match on
-- stubble next to it, in 4 to 6 square plots side by side. Everything here
-- works on plain numbers and tables, so it's tested outside the game
-- (tests/test_showSite.lua).
--
--   One field first (the user's call): the field's largest rectangle (135's
--     search) split across its long side. The showground takes the end
--     nearest the road (the entrance), SHOWGROUND_LENGTH along and at least
--     SHOWGROUND_WIDTH across; a DIVIDE strip; the ploughing ground the rest
--     (splitSingle). 188: the showground's longer, up to
--     MAX_SHOWGROUND_LENGTH, when the ploughing ground still has as many
--     plots, so the breeders' pens have room past the trailer lines. The line across the field between them (perpendicular
--     to the long side, through the divide) is where the ground's dressed
--     one way or the other (clipPolygon).
--   Two fields when no one field will do (findPairs): one field's
--     rectangle is the showground, the other's the ploughing ground. 198:
--     any two fields, those side by side (their edges within NEAR_PAIR_GAP)
--     first, then the nearest.
--   The plots (layPlots, pickPlots): squares PLOT_SIZE a side, PLOT_GAP
--     apart (a headland strip between neighbours), in rows along the
--     ploughing ground's long side. The plots are a run of up to MAX_PLOTS
--     side by side in one row (never fewer than MIN_PLOTS), the run whose
--     steepest plot is flattest. 197: where no row has room, a block of two
--     rows ROW_GAP apart (pickBlock, 2 x 2 to 2 x 3), so a small field can
--     take the plots; a row's always preferred (choosePlots).
--   198: on a map of small fields the showground may be smaller than its
--     full size (narrower lanes beside the ring), and the match three plots
--     in a row: each only where nothing better fits (rankCandidates).
--   Ranking (rankCandidates): those that can hold the show first, one field
--     before a pair, then the most plots, the flattest plots, the biggest.
--
-- The plot size is 168's: about 15 real minutes' ploughing for a 3-4
-- furrow plough. The count (4 to 6) is still 164's guess.

TCShowSite = {}

TCShowSite.RULES = {
    plotSize = 35,               -- a plot's side (m), 168's
    plotGap = 10,                -- between neighbouring plots (187: room for a finished AI's tractor beside the next plot's turns)
    -- 197: between a block's two rows: the onlookers' clearance (WATCHERS)
    -- off each, which leaves the AIs' turns room on both sides.
    rowGap = 18,
    minPlots = 4,
    maxPlots = 6,
    -- 198: a match of this many plots in a row, only where no site has
    -- minPlots (rankCandidates).
    fewestPlots = 3,
    -- 198: the showground's least size. Along: the scene's entrance space,
    -- the ring, the trailer lines and the end aisle (TCShowScene's, about
    -- 111 m). Across: the ring with narrower lanes beside it (the scene
    -- narrows them on a narrow showground).
    showgroundLength = 112,      -- along the field, from the entrance end, at least
    -- 188: up to this long, in steps, while the ploughing ground still has
    -- as many plots (splitSingle), so the breeders' pens have room.
    maxShowgroundLength = 160,
    showgroundStep = 10,
    showgroundWidth = 50,        -- across it, at least
    -- 198: a showground this big has full lanes beside the ring and room
    -- at its ends, and ranks before a smaller one.
    fullShowgroundLength = 120,
    fullShowgroundWidth = 60,
    -- 188: a showground this long or this wide has room for breeders'
    -- pens (TCShowScene's), and ranks first (rankCandidates).
    roomyLength = 140,
    roomyWidth = 100,
    divide = 10,                 -- between the showground and the plots
    maxPlotSlopePercent = 6,     -- the steepest 8 m in a plot
    maxShowgroundSlopePercent = 8,
    -- 198: two fields' edges at most this far apart are side by side (a
    -- farm road and its verges between them), and rank first; any two
    -- fields further apart may still be a pair, the nearest first (by
    -- bands of pairGapBand, so a little further doesn't beat a better site).
    nearPairGap = 30,
    pairGapBand = 250,
    entranceReach = 60,          -- a road at most this far from the showground's field
}

-- The largest rectangle's search (TCAuctionCrowd.findBestRects): every
-- 15 degrees, and along each of the field's sides 20 m or longer, so a long
-- field at an angle between the steps isn't cut short. 197: 3 m cells, 3 m
-- in from the field's edge (about 4.5 m with the half cell the rectangle
-- loses each side; 4 m cells and 6 m were about 8 m, a lot of a small
-- field).
TCShowSite.RECT_LAYOUT = { step = 3, inset = 3, angleStepDeg = 15, edgeAngles = true, edgeMinLength = 20,
    edgeMergeDeg = 1 }

-- 197: how a pair's showground field's rectangle is picked (pure): long,
-- short in metres. One that holds the showground first; (198) then one of
-- its full size; then one wide enough for breeders' pens beside the stands
-- (roomyWidth), then long enough for them past the ring (roomyLength);
-- then the biggest.
function TCShowSite.scoreShowground(long, short, rules)
    rules = rules or TCShowSite.RULES
    local score = long * short
    if long >= rules.showgroundLength and short >= rules.showgroundWidth then
        score = score + 8e9
        if long >= rules.fullShowgroundLength and short >= rules.fullShowgroundWidth then
            score = score + 4e9
        end
        if short >= rules.roomyWidth then
            score = score + 2e9
        end
        if long >= rules.roomyLength then
            score = score + 1e9
        end
    end
    return score
end

TCShowSite.MODE = { SINGLE = "single", PAIR = "pair" }

TCShowSite.PROBLEM = {
    NO_SHOWGROUND = "noShowground",
    TOO_FEW_PLOTS = "tooFewPlots",
    TOO_STEEP = "tooSteep",
    NO_ROAD = "noRoad",
}

-- Geometry ---------------------------------------------------------------------------------

-- A rectangle is { cx, cz, angle, halfU, halfV }: u along its long side
-- (angle's direction), v across.
function TCShowSite.toWorld(rect, u, v)
    local cosA, sinA = math.cos(rect.angle), math.sin(rect.angle)
    return rect.cx + u * cosA - v * sinA, rect.cz + u * sinA + v * cosA
end

function TCShowSite.toLocal(rect, x, z)
    local cosA, sinA = math.cos(rect.angle), math.sin(rect.angle)
    local dx, dz = x - rect.cx, z - rect.cz
    return dx * cosA + dz * sinA, -dx * sinA + dz * cosA
end

-- The part of a rectangle between uFrom..uTo and vFrom..vTo, as a rectangle
-- of its own (the same angle).
function TCShowSite.subRect(rect, uFrom, uTo, vFrom, vTo)
    local cx, cz = TCShowSite.toWorld(rect, (uFrom + uTo) * 0.5, (vFrom + vTo) * 0.5)
    return { cx = cx, cz = cz, angle = rect.angle, halfU = (uTo - uFrom) * 0.5, halfV = (vTo - vFrom) * 0.5 }
end

-- A rectangle's corners, in order.
function TCShowSite.getCorners(rect)
    local corners = {}
    for i, c in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
        local x, z = TCShowSite.toWorld(rect, c[1] * rect.halfU, c[2] * rect.halfV)
        corners[i] = { x = x, z = z }
    end
    return corners
end

-- The part of a polygon on one side of a line (Sutherland-Hodgman): the
-- points whose offset from (px, pz) along (nx, nz) isn't negative. A
-- concave polygon may come back with an edge along the line joining two
-- pieces; as a filled area it's still right.
function TCShowSite.clipPolygon(polygon, px, pz, nx, nz)
    local result = {}
    local count = #polygon
    if count == 0 then
        return result
    end
    local function side(p)
        return (p.x - px) * nx + (p.z - pz) * nz
    end
    local previous = polygon[count]
    local previousSide = side(previous)
    for i = 1, count do
        local current = polygon[i]
        local currentSide = side(current)
        if (currentSide >= 0) ~= (previousSide >= 0) then
            local t = previousSide / (previousSide - currentSide)
            table.insert(result, { x = previous.x + (current.x - previous.x) * t,
                z = previous.z + (current.z - previous.z) * t })
        end
        if currentSide >= 0 then
            table.insert(result, { x = current.x, z = current.z })
        end
        previous, previousSide = current, currentSide
    end
    return result
end

-- A polygon's area (m2).
function TCShowSite.getArea(polygon)
    local sum = 0
    for i = 1, #polygon do
        local a, b = polygon[i], polygon[i % #polygon + 1]
        sum = sum + a.x * b.z - b.x * a.z
    end
    return math.abs(sum) * 0.5
end

-- One field ---------------------------------------------------------------------------------

-- A field's rectangle split into the showground (at the entrance's end; the
-- rectangle's -u end without one) and the ploughing ground, or nil when it
-- isn't long or wide enough for the showground and one plot. Returns {
--   showRect, ploughRect (rectangles),
--   line = { x, z, nx, nz } (a point on the dividing line across the field,
--     and its normal, towards the showground),
--   nearSign (1: the showground's at the rectangle's +u end),
-- }.
-- 188: the most plots a ploughing ground can take (pure): a row's, by
-- layPlots' rows, or (197) where no row has minPlots, a block's. 198: a
-- row of fewer than minPlots counts (fewestPlots is getProblems').
function TCShowSite.countPlots(region, rules)
    rules = rules or TCShowSite.RULES
    local best = 0
    for _, row in ipairs(TCShowSite.layPlots(region, rules)) do
        best = math.max(best, math.min(rules.maxPlots, #row))
    end
    if best < rules.minPlots then
        for _, alongShort in ipairs({ false, true }) do
            best = math.max(best,
                TCShowSite.countBlockPlots(TCShowSite.layPlots(region, rules, rules.rowGap, alongShort), rules))
        end
    end
    return best
end

-- 188: whether a showground has room for breeders' pens (pure).
function TCShowSite.isRoomy(rect, rules)
    rules = rules or TCShowSite.RULES
    return rect ~= nil and (2 * rect.halfU >= rules.roomyLength - 0.001 or 2 * rect.halfV >= rules.roomyWidth - 0.001)
end

function TCShowSite.splitSingle(rect, entrance, rules)
    rules = rules or TCShowSite.RULES
    local length = 2 * rect.halfU
    if length < rules.showgroundLength + rules.divide + rules.plotSize or 2 * rect.halfV < rules.showgroundWidth then
        return nil
    end
    -- 188: as long as it can be (to maxShowgroundLength) while the
    -- ploughing ground keeps the plots it has at the shortest.
    local showLength = rules.showgroundLength
    local fewest = TCShowSite.countPlots(TCShowSite.splitAt(rect, entrance, rules, showLength).ploughRect, rules)
    local step = rules.showgroundStep or 10
    local try = rules.maxShowgroundLength or showLength
    while try > showLength + 0.001 do
        if length >= try + rules.divide + rules.plotSize and
                TCShowSite.countPlots(TCShowSite.splitAt(rect, entrance, rules, try).ploughRect, rules) >= fewest then
            showLength = try
            break
        end
        try = try - step
    end
    return TCShowSite.splitAt(rect, entrance, rules, showLength)
end

-- The split with a showground showLength long (splitSingle's).
function TCShowSite.splitAt(rect, entrance, rules, showLength)
    local nearSign = -1
    if entrance ~= nil then
        local eu = TCShowSite.toLocal(rect, entrance.x, entrance.z)
        nearSign = eu >= 0 and 1 or -1
    end
    local halfU, halfV = rect.halfU, rect.halfV
    local showInner = halfU - showLength
    local ploughInner = showInner - rules.divide
    local showRect, ploughRect
    if nearSign > 0 then
        showRect = TCShowSite.subRect(rect, showInner, halfU, -halfV, halfV)
        ploughRect = TCShowSite.subRect(rect, -halfU, ploughInner, -halfV, halfV)
    else
        showRect = TCShowSite.subRect(rect, -halfU, -showInner, -halfV, halfV)
        ploughRect = TCShowSite.subRect(rect, -ploughInner, halfU, -halfV, halfV)
    end
    local lineU = nearSign * (showInner - rules.divide * 0.5)
    local x, z = TCShowSite.toWorld(rect, lineU, 0)
    local cosA, sinA = math.cos(rect.angle), math.sin(rect.angle)
    return {
        showRect = showRect,
        ploughRect = ploughRect,
        line = { x = x, z = z, nx = nearSign * cosA, nz = nearSign * sinA },
        nearSign = nearSign,
    }
end

-- The field's polygon either side of the dividing line: the showground's
-- and the ploughing ground's.
function TCShowSite.splitPolygon(polygon, line)
    return TCShowSite.clipPolygon(polygon, line.x, line.z, line.nx, line.nz),
        TCShowSite.clipPolygon(polygon, line.x, line.z, -line.nx, -line.nz)
end

-- Whether a whole rectangle will do for the showground (two fields).
function TCShowSite.isShowground(rect, rules)
    rules = rules or TCShowSite.RULES
    return rect ~= nil and 2 * rect.halfU >= rules.showgroundLength and 2 * rect.halfV >= rules.showgroundWidth
end

-- 198: whether a showground is its full size, not a small map's smaller
-- one (pure).
function TCShowSite.isFullShowground(rect, rules)
    rules = rules or TCShowSite.RULES
    return rect ~= nil and 2 * rect.halfU >= rules.fullShowgroundLength - 0.001 and
        2 * rect.halfV >= rules.fullShowgroundWidth - 0.001
end

-- The plots --------------------------------------------------------------------------------

-- Every place a plot could go in the ploughing ground: rows along its long
-- side, centred both ways, rowGap apart (197's blocks; nil: plotGap).
-- alongShort (197's blocks): the rows along its short side instead.
-- Returns rows of { cx, cz, angle, half, row, slot }.
function TCShowSite.layPlots(region, rules, rowGap, alongShort)
    rules = rules or TCShowSite.RULES
    local size, gap = rules.plotSize, rules.plotGap
    rowGap = rowGap or gap
    local step = size + gap
    local acrossStep = size + rowGap
    local alongU = region.halfU >= region.halfV
    if alongShort then
        alongU = not alongU
    end
    local long = alongU and region.halfU or region.halfV
    local short = alongU and region.halfV or region.halfU
    local perRow = math.floor((2 * long + gap) / step)
    local rowCount = math.floor((2 * short + rowGap) / acrossStep)
    local rows = {}
    if perRow < 1 or rowCount < 1 then
        return rows
    end
    local alongStart = -(perRow * step - gap) * 0.5 + size * 0.5
    local acrossStart = -(rowCount * acrossStep - rowGap) * 0.5 + size * 0.5
    for r = 1, rowCount do
        local row = {}
        local across = acrossStart + (r - 1) * acrossStep
        for s = 1, perRow do
            local along = alongStart + (s - 1) * step
            local u, v = along, across
            if not alongU then
                u, v = across, along
            end
            local cx, cz = TCShowSite.toWorld(region, u, v)
            table.insert(row, { cx = cx, cz = cz, angle = region.angle, half = size * 0.5, row = r, slot = s })
        end
        table.insert(rows, row)
    end
    return rows
end

-- A plot as a rectangle.
function TCShowSite.plotRect(plot)
    return { cx = plot.cx, cz = plot.cz, angle = plot.angle, halfU = plot.half, halfV = plot.half }
end

-- The plots for the match (pure): in one row, a run of as many as fit up to
-- maxPlots (none with fewer than minPlots, or 198's fewest where given),
-- the run whose steepest plot is flattest; a tie goes to the run nearest
-- its row's middle, then the first. getSlope(plot): the plot's steepest
-- (percent), nil for flat. Returns the plots and the run's steepest.
function TCShowSite.pickPlots(rows, rules, getSlope, fewest)
    rules = rules or TCShowSite.RULES
    fewest = fewest or rules.minPlots
    local best, bestWorst, bestOffset = nil, nil, nil
    for _, row in ipairs(rows) do
        local count = math.min(rules.maxPlots, #row)
        if count >= fewest then
            for first = 1, #row - count + 1 do
                local worst = 0
                for i = first, first + count - 1 do
                    worst = math.max(worst, getSlope ~= nil and getSlope(row[i]) or 0)
                end
                local offset = math.abs((first + (count - 1) * 0.5) - (#row + 1) * 0.5)
                local better = best == nil or worst < bestWorst - 0.001 or
                    (math.abs(worst - bestWorst) <= 0.001 and (count > #best or
                        (count == #best and offset < bestOffset - 0.001)))
                if better then
                    best = {}
                    for i = first, first + count - 1 do
                        table.insert(best, row[i])
                    end
                    bestWorst, bestOffset = worst, offset
                end
            end
        end
    end
    return best or {}, bestWorst
end

-- 197: a block's plots a row from rows r and r + 1 of layPlots': as many
-- as both have, up to half of maxPlots; 0 when twice that's under
-- minPlots.
local function getBlockWidth(rows, r, rules)
    local count = math.min(math.floor(rules.maxPlots / 2), #rows[r], #rows[r + 1])
    return 2 * count >= rules.minPlots and count or 0
end

-- 197: the most plots a block takes from layPlots' rows (pure), 0 for none.
function TCShowSite.countBlockPlots(rows, rules)
    rules = rules or TCShowSite.RULES
    local best = 0
    for r = 1, #rows - 1 do
        best = math.max(best, 2 * getBlockWidth(rows, r, rules))
    end
    return best
end

-- 197: the plots as a block (pure): from two neighbouring rows of
-- layPlots' (laid rowGap apart), the same run of slots in each, as wide as
-- getBlockWidth allows; the block whose steepest plot is flattest, a tie
-- to the one nearest the middle, then the first. getSlope as pickPlots'.
-- Returns the plots (the first row's, then the second's) and the block's
-- steepest; none when no block has minPlots.
function TCShowSite.pickBlock(rows, rules, getSlope)
    rules = rules or TCShowSite.RULES
    local best, bestWorst, bestOffset = nil, nil, nil
    for r = 1, #rows - 1 do
        local count = getBlockWidth(rows, r, rules)
        local a, b = rows[r], rows[r + 1]
        if count > 0 then
            for first = 1, math.min(#a, #b) - count + 1 do
                local worst = 0
                for i = first, first + count - 1 do
                    for _, row in ipairs({ a, b }) do
                        worst = math.max(worst, getSlope ~= nil and getSlope(row[i]) or 0)
                    end
                end
                local offset = math.abs((first + (count - 1) * 0.5) - (#a + 1) * 0.5) +
                    math.abs((r + 0.5) - (#rows + 1) * 0.5)
                local better = best == nil or worst < bestWorst - 0.001 or
                    (math.abs(worst - bestWorst) <= 0.001 and (2 * count > #best or
                        (2 * count == #best and offset < bestOffset - 0.001)))
                if better then
                    best = {}
                    for _, row in ipairs({ a, b }) do
                        for i = first, first + count - 1 do
                            table.insert(best, row[i])
                        end
                    end
                    bestWorst, bestOffset = worst, offset
                end
            end
        end
    end
    return best or {}, bestWorst
end

-- 197: how far a block's second row is from a point beyond its first, on
-- average (pure: pickBlock's plots, the first row's then the second's):
-- 0 when the rows are side by side to it, and for no point.
function TCShowSite.getBlockFacing(plots, toward)
    if toward == nil or #plots < 2 then
        return 0
    end
    local half = #plots / 2
    local near, far = 0, 0
    for i = 1, half do
        local a, b = plots[i], plots[half + i]
        near = near + math.sqrt((a.cx - toward.x) ^ 2 + (a.cz - toward.z) ^ 2)
        far = far + math.sqrt((b.cx - toward.x) ^ 2 + (b.cz - toward.z) ^ 2)
    end
    return math.abs(far - near) / half
end

-- 197: the plots for the match in a ploughing ground (pure): a row
-- (pickPlots) when one has room, else a block (pickBlock), else (198) a
-- row of fewestPlots. toward: the
-- showground's middle { x, z } (nil: as picked), so a block's row nearer
-- it comes first. Each plot's { cx, cz, angle, half, row }: row 1 for a
-- row; in a block 1 for the row nearer the showground, 2 the other.
-- Returns the plots, their steepest (getSlope's), and whether they're a
-- block.
function TCShowSite.choosePlots(region, rules, getSlope, toward)
    rules = rules or TCShowSite.RULES
    local picked, worst = TCShowSite.pickPlots(TCShowSite.layPlots(region, rules), rules, getSlope)
    local isBlock = false
    if #picked == 0 then
        -- Its rows along the ground's long side or across it: the most
        -- plots, then the flattest, then the one whose rows face the
        -- showground (one row nearer it than the other), then along.
        local pickedFacing = 0
        for _, alongShort in ipairs({ false, true }) do
            local block, blockWorst = TCShowSite.pickBlock(TCShowSite.layPlots(region, rules, rules.rowGap, alongShort),
                rules, getSlope)
            local facing = TCShowSite.getBlockFacing(block, toward)
            if #block > #picked or (#block == #picked and #block > 0 and (blockWorst < worst - 0.001 or
                    (math.abs(blockWorst - worst) <= 0.001 and facing > pickedFacing + 0.001))) then
                picked, worst, pickedFacing = block, blockWorst, facing
            end
        end
        isBlock = #picked > 0
        if not isBlock then
            picked, worst = TCShowSite.pickPlots(TCShowSite.layPlots(region, rules), rules, getSlope,
                rules.fewestPlots)
        end
    end
    local plots = {}
    for i, plot in ipairs(picked) do
        plots[i] = { cx = plot.cx, cz = plot.cz, angle = plot.angle, half = plot.half, row = 1 }
    end
    if not isBlock then
        return plots, worst, false
    end
    local half = #plots / 2
    local function rowDistance(from)
        local sum = 0
        for i = from, from + half - 1 do
            local dx, dz = plots[i].cx - toward.x, plots[i].cz - toward.z
            sum = sum + math.sqrt(dx * dx + dz * dz)
        end
        return sum
    end
    local front, back = 1, half + 1
    if toward ~= nil and rowDistance(back) < rowDistance(front) then
        front, back = back, front
    end
    local ordered = {}
    for i = front, front + half - 1 do
        plots[i].row = 1
        table.insert(ordered, plots[i])
    end
    for i = back, back + half - 1 do
        plots[i].row = 2
        table.insert(ordered, plots[i])
    end
    return ordered, worst, true
end

-- Two fields --------------------------------------------------------------------------------

local function pointSegmentDistance(px, pz, ax, az, bx, bz)
    local dx, dz = bx - ax, bz - az
    local lengthSq = dx * dx + dz * dz
    local t = 0
    if lengthSq > 0 then
        t = math.max(0, math.min(1, ((px - ax) * dx + (pz - az) * dz) / lengthSq))
    end
    local x, z = ax + dx * t, az + dz * t
    return math.sqrt((px - x) ^ 2 + (pz - z) ^ 2)
end

local function pointsToEdges(a, b)
    local best = math.huge
    for _, p in ipairs(a) do
        for i = 1, #b do
            local q, r = b[i], b[i % #b + 1]
            best = math.min(best, pointSegmentDistance(p.x, p.z, q.x, q.z, r.x, r.z))
        end
    end
    return best
end

-- The gap between two fields' edges (m): the nearest any corner of either
-- comes to the other's edge.
function TCShowSite.getGap(a, b)
    return math.min(pointsToEdges(a, b), pointsToEdges(b, a))
end

local function getBounds(polygon)
    local bounds = { minX = math.huge, maxX = -math.huge, minZ = math.huge, maxZ = -math.huge }
    for _, p in ipairs(polygon) do
        bounds.minX, bounds.maxX = math.min(bounds.minX, p.x), math.max(bounds.maxX, p.x)
        bounds.minZ, bounds.maxZ = math.min(bounds.minZ, p.z), math.max(bounds.maxZ, p.z)
    end
    return bounds
end

-- Pairs of fields (pure): fields { { id, polygon } }; returns { { a, b
-- (ids, a < b), gap, near } }, nearest first. Those whose edges are within
-- nearGap (RULES.nearPairGap) are near, their gap measured edge to edge.
-- 198: with maxGap nil every other pair too (any distance), its gap the
-- one between their bounding boxes (cheap, and near enough to rank by);
-- else only pairs within maxGap.
function TCShowSite.findPairs(fields, maxGap, nearGap)
    nearGap = nearGap or TCShowSite.RULES.nearPairGap
    local reach = maxGap or math.huge
    local bounds = {}
    for i, field in ipairs(fields) do
        bounds[i] = getBounds(field.polygon)
    end
    local pairs_ = {}
    for i = 1, #fields do
        for j = i + 1, #fields do
            local a, b = bounds[i], bounds[j]
            local dx = math.max(0, a.minX - b.maxX, b.minX - a.maxX)
            local dz = math.max(0, a.minZ - b.maxZ, b.minZ - a.maxZ)
            local gap = math.sqrt(dx * dx + dz * dz)
            if gap <= math.max(nearGap, maxGap or 0) then
                gap = TCShowSite.getGap(fields[i].polygon, fields[j].polygon)
            end
            if gap <= reach then
                local idA, idB = fields[i].id, fields[j].id
                table.insert(pairs_, { a = math.min(idA, idB), b = math.max(idA, idB), gap = gap,
                    near = gap <= nearGap })
            end
        end
    end
    table.sort(pairs_, function(x, y)
        if math.abs(x.gap - y.gap) > 0.001 then
            return x.gap < y.gap
        end
        if x.a ~= y.a then
            return x.a < y.a
        end
        return x.b < y.b
    end)
    return pairs_
end

-- Ranking ----------------------------------------------------------------------------------

-- Why a candidate can't hold the show: a list of PROBLEMs. candidate: {
-- hasShowground, plotCount, plotSlope, showgroundSlope, entranceDistance
-- (nil: no road near) }.
function TCShowSite.getProblems(candidate, rules)
    rules = rules or TCShowSite.RULES
    local P = TCShowSite.PROBLEM
    local problems = {}
    if not candidate.hasShowground then
        table.insert(problems, P.NO_SHOWGROUND)
    end
    if (candidate.plotCount or 0) < rules.fewestPlots then
        table.insert(problems, P.TOO_FEW_PLOTS)
    end
    if (candidate.plotSlope ~= nil and candidate.plotSlope > rules.maxPlotSlopePercent) or
            (candidate.showgroundSlope ~= nil and candidate.showgroundSlope > rules.maxShowgroundSlopePercent) then
        table.insert(problems, P.TOO_STEEP)
    end
    -- 198: plots on a field away from the showground need a road of their
    -- own (candidate.ploughRoad: its distance, false for none, nil where
    -- the plots aren't apart).
    local ploughRoad = candidate.ploughRoad
    local ploughReached = ploughRoad == nil or (ploughRoad ~= false and ploughRoad <= rules.entranceReach)
    if candidate.entranceDistance == nil or candidate.entranceDistance > rules.entranceReach or not ploughReached then
        table.insert(problems, P.NO_ROAD)
    end
    return problems
end

-- The candidates best first (pure): those that can hold the show first,
-- (198) a full match (minPlots) before a short one, one field before a
-- pair, (198) a pair side by side (candidate.gap within nearPairGap)
-- before one apart, the nearer by pairGapBand, then (197) plots in a row
-- before a block (candidate.isBlock), (198) a full-size showground before
-- a smaller one (candidate.compact), then (188) a roomy showground
-- (candidate.roomy: isRoomy's, room for breeders' pens), then the most
-- plots, the flattest plots, the biggest, the nearer. Each gets its
-- problems. Returns a new list.
function TCShowSite.rankCandidates(candidates, rules)
    rules = rules or TCShowSite.RULES
    local function band(candidate)
        local gap = candidate.gap or 0
        if gap <= rules.nearPairGap then
            return 0
        end
        return 1 + math.floor(gap / rules.pairGapBand)
    end
    local ranked = {}
    for i, candidate in ipairs(candidates) do
        candidate.problems = TCShowSite.getProblems(candidate, rules)
        ranked[i] = candidate
    end
    table.sort(ranked, function(a, b)
        local aOk, bOk = #a.problems == 0, #b.problems == 0
        if aOk ~= bOk then
            return aOk
        end
        -- 198: a full match before a short one.
        local aFull, bFull = (a.plotCount or 0) >= rules.minPlots, (b.plotCount or 0) >= rules.minPlots
        if aFull ~= bFull then
            return aFull
        end
        local aSingle, bSingle = a.mode == TCShowSite.MODE.SINGLE, b.mode == TCShowSite.MODE.SINGLE
        if aSingle ~= bSingle then
            return aSingle
        end
        -- 198: side by side first, then the nearest.
        local aBand, bBand = band(a), band(b)
        if aBand ~= bBand then
            return aBand < bBand
        end
        -- 197: plots in a row before a block.
        if (a.isBlock == true) ~= (b.isBlock == true) then
            return b.isBlock == true
        end
        -- 198: a full-size showground before a smaller one.
        if (a.compact == true) ~= (b.compact == true) then
            return b.compact == true
        end
        -- 188: a showground with room for breeders' pens.
        if (a.roomy == true) ~= (b.roomy == true) then
            return a.roomy == true
        end
        if (a.plotCount or 0) ~= (b.plotCount or 0) then
            return (a.plotCount or 0) > (b.plotCount or 0)
        end
        local aSlope, bSlope = a.plotSlope or math.huge, b.plotSlope or math.huge
        if math.abs(aSlope - bSlope) > 0.001 then
            return aSlope < bSlope
        end
        if math.abs((a.areaHa or 0) - (b.areaHa or 0)) > 0.0001 then
            return (a.areaHa or 0) > (b.areaHa or 0)
        end
        if math.abs((a.gap or 0) - (b.gap or 0)) > 0.001 then
            return (a.gap or 0) < (b.gap or 0)
        end
        if (a.fieldIds[1] or 0) ~= (b.fieldIds[1] or 0) then
            return (a.fieldIds[1] or 0) < (b.fieldIds[1] or 0)
        end
        return (a.fieldIds[2] or 0) < (b.fieldIds[2] or 0)
    end)
    return ranked
end

-- 189: the ploughing match secretary's table -------------------------------------------------

-- Metres: how far the secretary's table stands off the row of plots (past
-- 168's 4 m scoring margin and the room a tractor takes to turn: each is
-- tried, the nearer where the farther has no room), how far in from the
-- ploughing field's edge, how far off the showground, and the spacing of
-- the spots tried round the row.
TCShowSite.REP_SPOT = { clear = { 9, 7 }, edge = 3, showground = 2, step = 4 }

-- How far a point is from a rectangle (0 inside it).
function TCShowSite.rectDistance(rect, x, z)
    local u, v = TCShowSite.toLocal(rect, x, z)
    local du = math.max(0, math.abs(u) - rect.halfU)
    local dv = math.max(0, math.abs(v) - rect.halfV)
    return math.sqrt(du * du + dv * dv)
end

-- The point of a rectangle nearest a point outside it.
local function nearestOnRect(rect, x, z)
    local u, v = TCShowSite.toLocal(rect, x, z)
    return TCShowSite.toWorld(rect, math.max(-rect.halfU, math.min(rect.halfU, u)),
        math.max(-rect.halfV, math.min(rect.halfV, v)))
end

local function edgeDistance(polygon, x, z)
    local best = math.huge
    for i = 1, #polygon do
        local a, b = polygon[i], polygon[i % #polygon + 1]
        best = math.min(best, pointSegmentDistance(x, z, a.x, a.z, b.x, b.z))
    end
    return best
end

-- The row of plots as one rectangle (the plots' own angle), or nil.
function TCShowSite.getPlotRowRect(plots)
    if plots == nil or #plots == 0 then
        return nil
    end
    local first = plots[1]
    local base = { cx = first.cx, cz = first.cz, angle = first.angle or 0 }
    local uMin, uMax, vMin, vMax = math.huge, -math.huge, math.huge, -math.huge
    for _, plot in ipairs(plots) do
        local u, v = TCShowSite.toLocal(base, plot.cx, plot.cz)
        uMin, uMax = math.min(uMin, u - plot.half), math.max(uMax, u + plot.half)
        vMin, vMax = math.min(vMin, v - plot.half), math.max(vMax, v + plot.half)
    end
    return TCShowSite.subRect(base, uMin, uMax, vMin, vMax)
end

-- Where the ploughing match's secretary stands with their table (pure): on
-- the ploughing field (polygon: its outline), clear of the row of plots,
-- off the showground, and as near the showground as that allows, so with
-- the plots on a field of their own it's that field's side nearest the
-- showground. The spots tried ring the row at each clearance, REP_SPOT.step
-- apart; the nearest the showground wins, a tie to the first tried (the
-- farther clearance). Returns { x, z, yaw (facing the showground) }, or nil
-- with no room.
function TCShowSite.pickRepSpot(plan, polygon, rules)
    rules = rules or TCShowSite.REP_SPOT
    local row = TCShowSite.getPlotRowRect(plan ~= nil and plan.plots or nil)
    local show = plan ~= nil and plan.showRect or nil
    if row == nil or show == nil or polygon == nil or #polygon < 3 then
        return nil
    end
    local best, bestDistance = nil, math.huge
    for _, clear in ipairs(rules.clear) do
        local halfU, halfV = row.halfU + clear, row.halfV + clear
        local corners = { { -halfU, -halfV }, { halfU, -halfV }, { halfU, halfV }, { -halfU, halfV } }
        for i = 1, 4 do
            local a, b = corners[i], corners[i % 4 + 1]
            local length = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
            local count = math.max(1, math.ceil(length / rules.step))
            for k = 0, count - 1 do
                local t = k / count
                local x, z = TCShowSite.toWorld(row, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t)
                local distance = TCShowSite.rectDistance(show, x, z)
                if distance >= rules.showground and distance < bestDistance - 0.001 and
                        TCAuctionCrowd.pointInPolygon(x, z, polygon) and edgeDistance(polygon, x, z) >= rules.edge then
                    best, bestDistance = { x = x, z = z }, distance
                end
            end
        end
    end
    if best ~= nil then
        local nx, nz = nearestOnRect(show, best.x, best.z)
        best.yaw = math.atan2(nx - best.x, nz - best.z)
    end
    return best
end

-- 192: the ploughing match sponsor's banners ---------------------------------------------------

-- Metres: a corner banner's clearance off the row of plots (each tried, the
-- nearer where the farther has no room: REP_SPOT's, past 168's scoring
-- margin and a turning tractor), how far in from the ploughing field's
-- edge, how far off the showground, how far apart any two banners stand
-- (and a corner's from the secretary's table), and the one by the
-- secretary: deskSide beside them (away from their chalkboard,
-- TCShowScene.PLOUGH_DESK's boardSide) and deskBack behind them, at least
-- deskEdge in from the field's edge.
TCShowSite.BANNER = { clear = { 9, 7 }, edge = 3, showground = 2, apart = 5, deskSide = 2.2, deskBack = 0.3,
    deskEdge = 1 }

-- Whether a banner can stand at (x, z) (pure): on the ploughing field, in
-- from its edge, off the showground, and apart from those already placed.
local function isBannerSpot(x, z, polygon, show, placed, rules, edge)
    if not TCAuctionCrowd.pointInPolygon(x, z, polygon) or edgeDistance(polygon, x, z) < edge then
        return false
    end
    if TCShowSite.rectDistance(show, x, z) < rules.showground then
        return false
    end
    for _, other in ipairs(placed) do
        local dx, dz = other.x - x, other.z - z
        if dx * dx + dz * dz < rules.apart * rules.apart then
            return false
        end
    end
    return true
end

-- Where the ploughing match's sponsor's banners stand (pure): one beside
-- the secretary (desk: pickRepSpot's spot, or nil for none), facing as
-- they do, and one at each corner of the ploughing ground. With the plots
-- on a field of their own (a PAIR plan) a corner is the field's (its
-- largest rectangle's, plan.ploughRect), in from its edge; on one field
-- with the showground, or where the field's corner won't do, it's the
-- row of plots' corner, out diagonally by a clearance, or where the field's
-- too tight for that, out past the row's side or its end. A corner banner
-- faces the showground's middle. Each must be on the ploughing field
-- (polygon: its outline), clear of its edge and the showground, and apart
-- from the others; a corner with no room has none. Returns a list of
-- { x, z, yaw }, the secretary's first; empty without plots.
function TCShowSite.pickBannerSpots(plan, polygon, desk, rules)
    rules = rules or TCShowSite.BANNER
    local spots = {}
    local row = TCShowSite.getPlotRowRect(plan ~= nil and plan.plots or nil)
    local show = plan ~= nil and plan.showRect or nil
    if row == nil or show == nil or polygon == nil or #polygon < 3 then
        return spots
    end
    local placed = {}
    if desk ~= nil then
        -- The secretary's table is in the way of the others too.
        table.insert(placed, { x = desk.x, z = desk.z })
        local fx, fz = math.sin(desk.yaw), math.cos(desk.yaw)
        -- The chalkboard's side is (fz, -fx): the banner on the other.
        local x = desk.x - fz * rules.deskSide - fx * rules.deskBack
        local z = desk.z + fx * rules.deskSide - fz * rules.deskBack
        if isBannerSpot(x, z, polygon, show, {}, rules, rules.deskEdge) then
            table.insert(spots, { x = x, z = z, yaw = desk.yaw })
        end
    end
    for _, spot in ipairs(spots) do
        table.insert(placed, spot)
    end
    local fieldRect = plan.mode == TCShowSite.MODE.PAIR and plan.ploughRect or nil
    for _, corner in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
        local tries = {}
        if fieldRect ~= nil then
            -- The field's corner on the same side of the row as the row's own.
            local rx, rz = TCShowSite.toWorld(row, corner[1] * row.halfU, corner[2] * row.halfV)
            local best, bestDistance = nil, math.huge
            for _, point in ipairs(TCShowSite.getCorners(fieldRect)) do
                local dx, dz = point.x - rx, point.z - rz
                if dx * dx + dz * dz < bestDistance then
                    best, bestDistance = point, dx * dx + dz * dz
                end
            end
            -- Pulled in from the edge, towards the field's middle.
            local mx, mz = fieldRect.cx - best.x, fieldRect.cz - best.z
            local length = math.sqrt(mx * mx + mz * mz)
            if length > rules.edge then
                local x = best.x + mx / length * rules.edge
                local z = best.z + mz / length * rules.edge
                if TCShowSite.rectDistance(row, x, z) >= rules.clear[#rules.clear] - 0.001 then
                    table.insert(tries, { x = x, z = z })
                end
            end
        end
        -- Out diagonally; where the field's too tight for that, out past
        -- the row's side, then its end, level with the corner.
        for _, out in ipairs({ { 1, 1 }, { 0, 1 }, { 1, 0 } }) do
            for _, clear in ipairs(rules.clear) do
                local x, z = TCShowSite.toWorld(row, corner[1] * (row.halfU + clear * out[1]),
                    corner[2] * (row.halfV + clear * out[2]))
                table.insert(tries, { x = x, z = z })
            end
        end
        for _, try in ipairs(tries) do
            if isBannerSpot(try.x, try.z, polygon, show, placed, rules, rules.edge) then
                local spot = { x = try.x, z = try.z, yaw = math.atan2(show.cx - try.x, show.cz - try.z) }
                table.insert(spots, spot)
                table.insert(placed, spot)
                break
            end
        end
    end
    return spots
end

-- The ploughing match's onlookers ---------------------------------------------------------

-- Metres: how far a group of onlookers stands off a plot's far edge (past
-- 168's scoring margin and a turning tractor: each is tried, the nearer
-- where the farther has no room), how far in from the ploughing field's
-- edge, how far off the showground, and how far from the secretary's table,
-- the banners and each other. `along`: where each plot's group stands along
-- its edge, a share of half its side either way of the middle, taken in
-- turn so the groups don't stand in a line.
TCShowSite.WATCHERS = { clear = { 9, 7 }, edge = 3, showground = 2, apart = 5,
    along = { -0.3, 0.2, -0.1, 0.35, -0.25, 0.05 } }

-- Where the ploughing match's onlookers stand (pure): a group behind each
-- plot, off its far edge (TCShowScene.getPlotFrames': away from the
-- showground), facing the plot; where there's no room behind it, off its
-- near edge, the crowd's side, facing in. Each on the ploughing field
-- (polygon: its outline), in from its edge, off the showground and apart
-- from those placed (the secretary's table and the banners: { x, z }) and
-- from each other, and (197) clear of every plot by the nearer clearance,
-- so a block's front row's group in the gap between the rows keeps off
-- the back row; a plot with no room has none. Returns a list of
-- { x, z, yaw }, empty without plots.
function TCShowSite.pickWatcherSpots(plan, polygon, placed, rules)
    rules = rules or TCShowSite.WATCHERS
    local spots = {}
    local show = plan ~= nil and plan.showRect or nil
    if show == nil or polygon == nil or #polygon < 3 then
        return spots
    end
    local taken = {}
    for _, other in ipairs(placed or {}) do
        table.insert(taken, { x = other.x, z = other.z })
    end
    -- 197: clear of every plot, not just its own (a block's other row).
    local nearest = math.huge
    for _, clear in ipairs(rules.clear) do
        nearest = math.min(nearest, clear)
    end
    local function fits(x, z)
        if not TCAuctionCrowd.pointInPolygon(x, z, polygon) or edgeDistance(polygon, x, z) < rules.edge then
            return false
        end
        for _, plot in ipairs(plan.plots or {}) do
            if TCShowSite.rectDistance(TCShowSite.plotRect(plot), x, z) < nearest - 0.001 then
                return false
            end
        end
        if TCShowSite.rectDistance(show, x, z) < rules.showground then
            return false
        end
        for _, other in ipairs(taken) do
            local dx, dz = other.x - x, other.z - z
            if dx * dx + dz * dz < rules.apart * rules.apart then
                return false
            end
        end
        return true
    end
    local frames = TCShowScene.getPlotFrames({ plots = plan.plots, cx = show.cx, cz = show.cz })
    for i, frame in ipairs(frames) do
        local v = rules.along[(i - 1) % #rules.along + 1] * frame.size * 0.5
        local tries = {}
        for _, clear in ipairs(rules.clear) do
            table.insert(tries, { u = frame.size + clear, face = -1 })
        end
        for _, clear in ipairs(rules.clear) do
            table.insert(tries, { u = -clear, face = 1 })
        end
        for _, try in ipairs(tries) do
            local x, z = TCShowScene.plotToWorld(frame, try.u, v)
            if fits(x, z) then
                local spot = { x = x, z = z, yaw = math.atan2(try.face * frame.dirX, try.face * frame.dirZ) }
                table.insert(spots, spot)
                table.insert(taken, spot)
                break
            end
        end
    end
    return spots
end
