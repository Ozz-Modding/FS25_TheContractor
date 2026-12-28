-- 264: a farmland's real fields, read from the ground.
--
-- Vanilla's Field objects come from the map file and never change, so a
-- field made smaller, split by a track or ploughed from nothing isn't known
-- to anything that asks them. This reads the ground instead: every cell of
-- the farmland (CELL_SIZE apart) whose ground type is above 0 is field, the
-- cells are gathered into patches, and each patch gets its outline.
--
-- Vanilla's own detection (FieldCourseField) needs a starting point on the
-- field and runs on over a farmland's edge, so it can't do this.
--
-- - A join narrower than MIN_JOIN is a gap: a patch is made of MIN_JOIN
--   square blocks of field, joined where they overlap by all but one cell.
--   A stray cell across a new track doesn't make one field of two, and a
--   sliver narrower than that isn't field at all.
-- - Patches under MIN_AREA_HA are dropped.
-- - An outline is traced along the cells' edges, then simplified to about
--   half a cell and at most MAX_POINTS points.
-- - Holes (a pond, trees) are traced too. slitOutline is the outline with a
--   slit out to each hole, so one polygon leaves them out. Vanilla's
--   outlines simply cover theirs.
--
-- A scan is an object worked through in small steps, so it can be spread
-- over frames: scan:run(budgetSeconds) every frame until it returns true.
-- The logic is pure, over an isField(x, z) function; forFarmland is the
-- engine's side of it. It changes nothing: 265's TheContractorFields puts
-- what it finds to use.

TCFieldScan = {}

local TCFieldScan_mt = Class(TCFieldScan)

TCFieldScan.CELL_SIZE = 1
TCFieldScan.MIN_JOIN = 3
TCFieldScan.MIN_AREA_HA = 0.05
TCFieldScan.MIN_HOLE_HA = 0.01
TCFieldScan.MAX_HOLES = 20
TCFieldScan.MAX_POINTS = 250
-- How far an outline may be off the cells' edges, in cells.
TCFieldScan.MAX_ERROR = 0.55
-- Two straight runs of at least this many cells meet at a real corner;
-- anything shorter is the staircase of a slanting edge.
TCFieldScan.CORNER_RUN = 3
-- Cells gathered into a patch in one step.
TCFieldScan.CELLS_PER_STEP = 2000

TCFieldScan.PROBLEM = { NO_FARMLAND = "noFarmland", NO_BOUNDS = "noBounds", NO_GROUND = "noGround" }

-- Polygons (pure): lists of { x, z } ---------------------------------------------------

-- Positive for an outline as traced here (clockwise on the map), negative
-- for a hole.
function TCFieldScan.getSignedArea(points)
    local sum = 0
    local previous = points[#points]
    for _, point in ipairs(points) do
        sum = sum + previous.x * point.z - point.x * previous.z
        previous = point
    end
    return sum * 0.5
end

function TCFieldScan.getAreaHa(points)
    return math.abs(TCFieldScan.getSignedArea(points)) / 10000
end

-- Where a polygon's edges cross the line at z, sorted: inside is between
-- the first and second, the third and fourth, and so on.
function TCFieldScan.getCrossings(points, z)
    local crossings = {}
    local previous = points[#points]
    for _, point in ipairs(points) do
        if (point.z > z) ~= (previous.z > z) then
            table.insert(crossings, point.x + (z - point.z) * (previous.x - point.x) / (previous.z - point.z))
        end
        previous = point
    end
    table.sort(crossings)
    return crossings
end

function TCFieldScan.isInside(points, x, z)
    local inside = false
    for _, crossing in ipairs(TCFieldScan.getCrossings(points, z)) do
        if crossing > x then
            inside = not inside
        end
    end
    return inside
end

local function getSquaredDistance(a, b)
    local dx, dz = a.x - b.x, a.z - b.z
    return dx * dx + dz * dz
end

local function getSquaredSegmentDistance(point, a, b)
    local dx, dz = b.x - a.x, b.z - a.z
    local lengthSquared = dx * dx + dz * dz
    if lengthSquared == 0 then
        return getSquaredDistance(point, a)
    end
    local t = ((point.x - a.x) * dx + (point.z - a.z) * dz) / lengthSquared
    t = math.max(0, math.min(1, t))
    local ex, ez = point.x - (a.x + dx * t), point.z - (a.z + dz * t)
    return ex * ex + ez * ez
end

local function findFarthest(points, from)
    local best, bestDistance = 1, -1
    for i, point in ipairs(points) do
        local distance = getSquaredDistance(point, from)
        if distance > bestDistance then
            best, bestDistance = i, distance
        end
    end
    return best
end

-- Douglas-Peucker round a closed outline, from its two farthest points.
local function simplifyOnce(points, maxError)
    local first = findFarthest(points, points[1])
    local ring = {}
    for i = 0, #points do
        ring[i + 1] = points[(first - 1 + i) % #points + 1]
    end
    local count = #points
    local second = findFarthest(points, ring[1])
    second = (second - first) % count + 1

    local keep = { [1] = true, [second] = true }
    local limit = maxError * maxError
    local stack = { { 1, second }, { second, count + 1 } }
    while #stack > 0 do
        local span = table.remove(stack)
        local from, to = span[1], span[2]
        local farthest, farthestDistance = nil, limit
        for i = from + 1, to - 1 do
            local distance = getSquaredSegmentDistance(ring[i], ring[from], ring[to])
            if distance > farthestDistance then
                farthest, farthestDistance = i, distance
            end
        end
        if farthest ~= nil then
            keep[farthest] = true
            table.insert(stack, { from, farthest })
            table.insert(stack, { farthest, to })
        end
    end

    local result = {}
    for i = 1, count do
        if keep[i] then
            table.insert(result, ring[i])
        end
    end
    return result
end

-- Coarser until it's within maxPoints.
function TCFieldScan.simplify(points, maxError, maxPoints)
    if #points <= 3 then
        return points
    end
    local result = simplifyOnce(points, maxError)
    while #result > maxPoints do
        maxError = maxError * 1.5
        result = simplifyOnce(points, maxError)
    end
    return result
end

local function getSide(a, b, point)
    return (b.x - a.x) * (point.z - a.z) - (b.z - a.z) * (point.x - a.x)
end

-- Whether a slit from a to b crosses or touches an edge that isn't at one
-- of its own ends.
local function isCrossing(a, b, points)
    local previous = points[#points]
    for _, point in ipairs(points) do
        if previous ~= a and previous ~= b and point ~= a and point ~= b and
                getSide(a, b, previous) * getSide(a, b, point) <= 0 and
                getSide(previous, point, a) * getSide(previous, point, b) <= 0 then
            return true
        end
        previous = point
    end
    return false
end

-- The edges of a polygon that are slits out to holes (cutHoles): each is
-- there and back again, so it isn't an edge of what the polygon covers.
-- { [i] = true } for the edge from point i to the next, or nil for none.
function TCFieldScan.getSlits(points)
    local function getKey(a, b)
        return string.format("%.2f,%.2f,%.2f,%.2f", a.x, a.z, b.x, b.z)
    end
    local edges = {}
    for i, point in ipairs(points) do
        edges[getKey(point, points[i % #points + 1])] = true
    end
    local slits = nil
    for i, point in ipairs(points) do
        if edges[getKey(points[i % #points + 1], point)] then
            slits = slits or {}
            slits[i] = true
        end
    end
    return slits
end

-- Whether two outlines are nowhere further than distance apart, going by
-- each one's points against the other's edges.
function TCFieldScan.isWithin(a, b, distance)
    local limit = distance * distance
    local function isNear(points, others)
        for _, point in ipairs(points) do
            local nearest = math.huge
            local previous = others[#others]
            for _, other in ipairs(others) do
                nearest = math.min(nearest, getSquaredSegmentDistance(point, previous, other))
                previous = other
            end
            if nearest > limit then
                return false
            end
        end
        return true
    end
    return isNear(a, b) and isNear(b, a)
end

-- The nearest clear way from an outline to a hole, of the ways given, or nil.
local function findWay(ways, outline, hole, isBlocked)
    table.sort(ways, function(a, b)
        if a.distance ~= b.distance then
            return a.distance < b.distance
        end
        return a.i < b.i or (a.i == b.i and a.j < b.j)
    end)
    for _, way in ipairs(ways) do
        if not isBlocked(outline[way.i], hole[way.j]) then
            return way
        end
    end
    return nil
end

-- One polygon that leaves the holes out: the outline with a slit (there
-- and back along the same line) to each. Returns it, and how many holes
-- had no clear way out and are still covered.
function TCFieldScan.cutHoles(outline, holes)
    local result = outline
    local left = 0
    for index, hole in ipairs(holes) do
        local function isBlocked(a, b)
            if isCrossing(a, b, result) then
                return true
            end
            for other = index, #holes do
                if isCrossing(a, b, holes[other]) then
                    return true
                end
            end
            return false
        end
        -- Each point's own nearest first: nearly always enough, and sorting
        -- every way there is takes far longer.
        local nearest, ways = {}, {}
        for i, a in ipairs(result) do
            local best = nil
            for j, b in ipairs(hole) do
                local distance = getSquaredDistance(a, b)
                if best == nil or distance < best.distance then
                    best = { i = i, j = j, distance = distance }
                end
            end
            nearest[i] = best
        end
        local way = findWay(nearest, result, hole, isBlocked)
        if way == nil then
            for i, a in ipairs(result) do
                for j, b in ipairs(hole) do
                    table.insert(ways, { i = i, j = j, distance = getSquaredDistance(a, b) })
                end
            end
            way = findWay(ways, result, hole, isBlocked)
        end

        if way == nil then
            left = left + 1
        else
            local merged = {}
            for i, point in ipairs(result) do
                table.insert(merged, point)
                if i == way.i then
                    for step = 0, #hole do
                        table.insert(merged, hole[(way.j - 1 + step) % #hole + 1])
                    end
                    table.insert(merged, point)
                end
            end
            result = merged
        end
    end
    return result, left
end

-- The scan (pure) -------------------------------------------------------------------------

-- The cells of a box, isField(x, z) asked at each one's middle.
function TCFieldScan.new(minX, minZ, maxX, maxZ, isField)
    local self = setmetatable({}, TCFieldScan_mt)
    local cell = TCFieldScan.CELL_SIZE
    self.cell = cell
    self.originX = math.floor(minX / cell) * cell
    self.originZ = math.floor(minZ / cell) * cell
    self.cols = math.max(1, math.ceil((maxX - self.originX) / cell))
    self.rows = math.max(1, math.ceil((maxZ - self.originZ) / cell))
    self.isField = isField
    self.block = math.max(1, math.floor(TCFieldScan.MIN_JOIN / cell + 0.5))

    self.fieldCells = 0
    -- Cell index -> true where a block of field has its last corner.
    self.anchors = {}
    -- Column -> rows in a row up to this one wide enough for a block.
    self.depths = {}
    -- Cell index -> the patch it's in.
    self.labels = {}
    -- Cell index -> true once its bottom edge is on a traced line.
    self.traced = {}
    self.found = {}
    self.patches = {}
    self.dropped = 0

    self.phase = TCFieldScan.readRow
    self.row = 1
    self.seconds = 0
    self.longestStep = 0
    return self
end

local function nextPhase(self, phase)
    self.phase = phase
    self.row = 1
end

-- Reads a row, and marks where a whole block of field ends on it.
function TCFieldScan:readRow()
    local row, cols, block, cell = self.row, self.cols, self.block, self.cell
    local z = self.originZ + (row - 0.5) * cell
    local x = self.originX - 0.5 * cell
    local depths, anchors, isField = self.depths, self.anchors, self.isField
    local base = (row - 1) * cols
    local width, count = 0, 0
    for col = 1, cols do
        if isField(x + col * cell, z) then
            width = width + 1
            count = count + 1
        else
            width = 0
        end
        if width >= block then
            local depth = (depths[col] or 0) + 1
            depths[col] = depth
            if depth >= block then
                anchors[base + col] = true
            end
        else
            depths[col] = 0
        end
    end
    self.fieldCells = self.fieldCells + count
    self.row = row + 1
    if self.row > self.rows then
        nextPhase(self, TCFieldScan.gatherPatches)
    end
end

-- Gathers blocks that sit side by side into patches, and gives each patch
-- its blocks' cells. A cell two patches' blocks share is the first's.
function TCFieldScan:gatherPatches()
    local cols, block = self.cols, self.block
    local anchors, labels = self.anchors, self.labels
    local queue = self.queue
    if queue == nil then
        local base = (self.row - 1) * cols
        for index = base + 1, base + cols do
            if anchors[index] then
                anchors[index] = nil
                self.queue = { index }
                self.current = { label = #self.found + 1, cells = 0, first = index }
                table.insert(self.found, self.current)
                return
            end
        end
        self.row = self.row + 1
        if self.row > self.rows then
            self.anchors, self.depths = nil, nil
            for _, patch in ipairs(self.found) do
                if patch.cells * self.cell * self.cell >= TCFieldScan.MIN_AREA_HA * 10000 then
                    table.insert(self.patches, patch)
                else
                    self.dropped = self.dropped + 1
                end
            end
            table.sort(self.patches, function(a, b)
                if a.cells ~= b.cells then
                    return a.cells > b.cells
                end
                return a.label < b.label
            end)
            nextPhase(self, TCFieldScan.traceOutline)
        end
        return
    end

    local patch = self.current
    local label = patch.label
    for _ = 1, TCFieldScan.CELLS_PER_STEP do
        local index = table.remove(queue)
        if index == nil then
            self.queue, self.current = nil, nil
            return
        end
        for up = 0, block - 1 do
            local last = index - up * cols
            for other = last - block + 1, last do
                if labels[other] == nil then
                    labels[other] = label
                    patch.cells = patch.cells + 1
                    if other < patch.first then
                        patch.first = other
                    end
                end
            end
        end
        -- A block never ends in the first column unless it's one cell
        -- wide, so the row's ends need care only then.
        local col = (index - 1) % cols + 1
        if col > 1 and anchors[index - 1] then
            anchors[index - 1] = nil
            table.insert(queue, index - 1)
        end
        if col < cols and anchors[index + 1] then
            anchors[index + 1] = nil
            table.insert(queue, index + 1)
        end
        if anchors[index - cols] then
            anchors[index - cols] = nil
            table.insert(queue, index - cols)
        end
        if anchors[index + cols] then
            anchors[index + cols] = nil
            table.insert(queue, index + cols)
        end
    end
end

function TCFieldScan:isLabelled(col, row, label)
    return col >= 1 and col <= self.cols and row >= 1 and row <= self.rows and
        self.labels[(row - 1) * self.cols + col] == label
end

-- Follows a patch's edge from a corner of the cells, the patch on the
-- right, back to where it began. Returns the corners it turned at, in
-- cells from the origin.
function TCFieldScan:follow(label, startX, startZ, startDirX, startDirZ)
    local corners = {}
    local x, z, dirX, dirZ = startX, startZ, startDirX, startDirZ
    repeat
        if dirX == -1 then
            -- Along the bottom of the cell above.
            self.traced[(z - 1) * self.cols + x] = true
        end
        x, z = x + dirX, z + dirZ
        if not self:isLabelled(x + (dirX - dirZ + 1) / 2, z + (dirX + dirZ + 1) / 2, label) then
            dirX, dirZ = -dirZ, dirX
            table.insert(corners, { x = x, z = z })
        elseif self:isLabelled(x + (dirX + dirZ + 1) / 2, z + (dirZ - dirX + 1) / 2, label) then
            dirX, dirZ = dirZ, -dirX
            table.insert(corners, { x = x, z = z })
        end
    until x == startX and z == startZ and dirX == startDirX and dirZ == startDirZ
    return corners
end

-- An edge along the cells as world points. A slanting edge is a staircase,
-- so it goes through the middles of the steps; a corner is kept only
-- between two real sides.
function TCFieldScan:toWorldPoints(corners)
    local points = {}
    local function add(x, z)
        table.insert(points, { x = self.originX + x * self.cell, z = self.originZ + z * self.cell })
    end
    local count = #corners
    local function getRun(i)
        local a, b = corners[(i - 1) % count + 1], corners[i % count + 1]
        return math.abs(b.x - a.x) + math.abs(b.z - a.z)
    end
    for i, corner in ipairs(corners) do
        local after = corners[i % count + 1]
        local length = getRun(i)
        local dirX, dirZ = (after.x - corner.x) / length, (after.z - corner.z) / length
        if length >= TCFieldScan.CORNER_RUN and getRun(i - 1) >= TCFieldScan.CORNER_RUN then
            add(corner.x, corner.z)
        end
        add(corner.x + dirX * 0.5, corner.z + dirZ * 0.5)
        if length > 1 then
            add(after.x - dirX * 0.5, after.z - dirZ * 0.5)
        end
    end
    return TCFieldScan.simplify(points, TCFieldScan.MAX_ERROR * self.cell, TCFieldScan.MAX_POINTS)
end

-- One patch's outer edge, from its first cell's top left corner.
function TCFieldScan:traceOutline()
    local patch = self.patches[self.row]
    if patch == nil then
        self.kept = {}
        for _, kept in ipairs(self.patches) do
            self.kept[kept.label] = kept
        end
        nextPhase(self, TCFieldScan.traceHoles)
        return
    end
    self.row = self.row + 1

    local col = (patch.first - 1) % self.cols + 1
    local row = math.floor((patch.first - 1) / self.cols) + 1
    local corners = self:follow(patch.label, col - 1, row - 1, 1, 0)
    patch.areaHa = patch.cells * self.cell * self.cell / 10000
    patch.coveredHa = TCFieldScan.getAreaHa(corners) * self.cell * self.cell
    patch.outline = self:toWorldPoints(corners)
    patch.outlineHa = TCFieldScan.getAreaHa(patch.outline)
    patch.holesHa = 0
    patch.holes = {}
end

-- A row's edges facing down that no outline went along are holes' tops.
function TCFieldScan:traceHoles()
    local row, cols = self.row, self.cols
    local labels, traced = self.labels, self.traced
    local base = (row - 1) * cols
    for col = 1, cols do
        local label = labels[base + col]
        local patch = label ~= nil and self.kept[label] or nil
        if patch ~= nil and not traced[base + col] and not self:isLabelled(col, row + 1, label) then
            local corners = self:follow(label, col, row, -1, 0)
            local area = TCFieldScan.getSignedArea(corners)
            -- The other way round is a scrap of the patch cut off by
            -- another's cells, not a hole.
            if area < 0 then
                local areaHa = -area * self.cell * self.cell / 10000
                patch.holesHa = patch.holesHa + areaHa
                if areaHa >= TCFieldScan.MIN_HOLE_HA then
                    table.insert(patch.holes, { areaHa = areaHa, points = self:toWorldPoints(corners) })
                end
            end
        end
    end
    self.row = row + 1
    if self.row > self.rows then
        self.traced = nil
        nextPhase(self, TCFieldScan.cutPatchHoles)
    end
end

function TCFieldScan:cutPatchHoles()
    local patch = self.patches[self.row]
    if patch == nil then
        self.phase = nil
        return
    end
    self.row = self.row + 1
    patch.holeShare = patch.coveredHa > 0 and patch.holesHa / patch.coveredHa or 0
    table.sort(patch.holes, function(a, b) return a.areaHa > b.areaHa end)
    local holes = {}
    for i = 1, math.min(#patch.holes, TCFieldScan.MAX_HOLES) do
        holes[i] = patch.holes[i].points
    end
    patch.uncutHoles = #patch.holes
    if #holes > 0 then
        local left
        patch.slitOutline, left = TCFieldScan.cutHoles(patch.outline, holes)
        patch.uncutHoles = #patch.holes - #holes + left
    end
end

-- Works for up to budgetSeconds (nil: to the end), always at least a step.
-- Returns whether the scan's done.
function TCFieldScan:run(budgetSeconds)
    local started = getTimeSec()
    local before = started
    while self.phase ~= nil do
        self.phase(self)
        local now = getTimeSec()
        self.longestStep = math.max(self.longestStep, now - before)
        before = now
        if budgetSeconds ~= nil and now - started >= budgetSeconds then
            break
        end
    end
    self.seconds = self.seconds + (before - started)
    return self.phase == nil
end

-- How a finished scan's patches fit an outline (a map's field): { cells,
-- shared = { [patch] = cells in both }, overlap = { [patch] = share of the
-- two together that's in both, 0-1 } }.
function TCFieldScan:compare(points)
    local result = { cells = 0, shared = {}, overlap = {} }
    local shared = {}
    local cell = self.cell
    for row = 1, self.rows do
        local crossings = TCFieldScan.getCrossings(points, self.originZ + (row - 0.5) * cell)
        local base = (row - 1) * self.cols
        for i = 1, #crossings - 1, 2 do
            -- The cells whose middles are between the two.
            local from = math.ceil((crossings[i] - self.originX) / cell + 0.5)
            local to = math.ceil((crossings[i + 1] - self.originX) / cell + 0.5) - 1
            result.cells = result.cells + math.max(0, to - from + 1)
            for col = math.max(1, from), math.min(self.cols, to) do
                local label = self.labels[base + col]
                if label ~= nil then
                    shared[label] = (shared[label] or 0) + 1
                end
            end
        end
    end
    for _, patch in ipairs(self.patches) do
        local both = shared[patch.label] or 0
        result.shared[patch] = both
        result.overlap[patch] = both / math.max(1, patch.cells + result.cells - both)
    end
    return result
end

-- Engine side --------------------------------------------------------------------------------

-- Rice fields' outlines near a box: they're placeables with a polygon of
-- their own, never one of these fields.
local function getRiceFields(minX, minZ, maxX, maxZ)
    local outlines = {}
    local placeableSystem = g_currentMission.placeableSystem
    for _, placeable in ipairs(placeableSystem ~= nil and placeableSystem.placeables or {}) do
        local spec = placeable.spec_riceField
        for _, field in ipairs(spec ~= nil and spec.fields or {}) do
            local points = {}
            local isNear = { false, false, false, false }
            for i = 1, field.polygon ~= nil and field.polygon:getNumVertices() or 0 do
                local x, z = field.polygon:getVertex(i)
                table.insert(points, { x = x, z = z })
                isNear[1], isNear[2] = isNear[1] or x <= maxX, isNear[2] or x >= minX
                isNear[3], isNear[4] = isNear[3] or z <= maxZ, isNear[4] or z >= minZ
            end
            if #points >= 3 and isNear[1] and isNear[2] and isNear[3] and isNear[4] then
                table.insert(outlines, points)
            end
        end
    end
    return outlines
end

-- A scan of a farmland, not yet run, or nil and a PROBLEM. groundCounts
-- fills with the cells of each ground type value as it reads.
function TCFieldScan.forFarmland(farmlandId)
    local farmland = g_farmlandManager:getFarmlandById(farmlandId)
    if farmland == nil then
        return nil, TCFieldScan.PROBLEM.NO_FARMLAND
    end
    local minX, minZ, maxX, maxZ = farmland:getBoundingBox()
    if minX == nil then
        return nil, TCFieldScan.PROBLEM.NO_BOUNDS
    end
    local mapId, firstChannel, numChannels = g_currentMission.fieldGroundSystem:getDensityMapData(
        FieldDensityMap.GROUND_TYPE)
    if mapId == nil then
        return nil, TCFieldScan.PROBLEM.NO_GROUND
    end

    local riceFields = getRiceFields(minX, minZ, maxX, maxZ)
    local mask = 2 ^ numChannels - 1
    local groundCounts = {}
    local function isField(x, z)
        local value = bit32.band(bit32.rshift(getDensityAtWorldPos(mapId, x, 0, z), firstChannel), mask)
        if value == 0 or g_farmlandManager:getFarmlandIdAtWorldPosition(x, z) ~= farmlandId then
            return false
        end
        for _, outline in ipairs(riceFields) do
            if TCFieldScan.isInside(outline, x, z) then
                return false
            end
        end
        groundCounts[value] = (groundCounts[value] or 0) + 1
        return true
    end

    local scan = TCFieldScan.new(minX, minZ, maxX, maxZ, isField)
    scan.farmlandId = farmlandId
    scan.groundCounts = groundCounts
    return scan
end
