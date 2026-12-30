-- 222's spike: whether a map's road verges have grass a mower can cut.
-- On many maps the grass beside a road is decoration foliage, which is no
-- fruit type and no mower touches; on some it's painted with a real grass
-- crop. Roadside verge mowing (222) goes ahead only on maps with the second.
--
-- tcDebug vergeScan walks every AI road spline (SAMPLE_STEP apart) and, at
-- each sample, out square to the road on both sides from START_OFFSET to
-- MAX_OFFSET in OFFSET_STEP steps, reading what's growing there. The run of
-- mowable crop on a side (the MOWER fruit type converter's crops, which is
-- what a mower cuts) is that side's band: where it starts and ends from the
-- road's middle, its crops, how much is ready to cut, and the land its
-- middle is on. A side's walk stops at a field (its polygon) or where it
-- gets nearer another road than this one (a spline alongside, as on a map
-- with one per lane, is the same road). Samples on a bridge (the ground
-- more than MAX_BRIDGE_GAP from the spline) are skipped. Bands on the same
-- side of neighbouring samples make a stretch (a gap of up to GAP_SAMPLES
-- is let through, for a gateway). It prints a summary and the longest
-- stretches, and with "here" the cell-by-cell profile across the road
-- nearest the typing player.
--
-- A testing tool only: nothing's kept, saved or synced, and it runs on the
-- server (TCConsole). The walking and counting are pure functions over a
-- probe(x, z) so the tests can feed them a made-up verge.

TCVergeScan = {}

TCVergeScan.SAMPLE_STEP = 10
TCVergeScan.START_OFFSET = 1.5
TCVergeScan.MAX_OFFSET = 16
TCVergeScan.OFFSET_STEP = 0.5
-- Non-mowable cells let through inside a band (a post, a bare patch).
TCVergeScan.BAND_GAP_CELLS = 2
TCVergeScan.MIN_BAND_WIDTH = 1
-- Samples without a band let through inside a stretch.
TCVergeScan.GAP_SAMPLES = 1
-- Nearer another road than this one by this much: the walk has crossed
-- onto the other road's verge.
TCVergeScan.OTHER_ROAD_MARGIN = 2
-- A spline this close alongside, running within about 25 degrees of the
-- same way or back, is another lane of the same road.
TCVergeScan.LANE_GAP = 8
TCVergeScan.PARALLEL_DOT = 0.9
TCVergeScan.MAX_BRIDGE_GAP = 1.5
TCVergeScan.ROAD_GRID_SIZE = 40
TCVergeScan.STRETCHES_SHOWN = 10
-- Stretches past those shown go to the log if at least this long.
TCVergeScan.STRETCH_LOG_MIN = 100

TCVergeScan.SIDES = { -1, 1 }

-- Land categories (a band's middle).
TCVergeScan.LAND_NONE = "none"
TCVergeScan.LAND_UNOWNED = "unowned"
TCVergeScan.LAND_OWNED = "owned"
TCVergeScan.LAND_NOT_BUYABLE = "notBuyable"

-- Pure ------------------------------------------------------------------------------

-- The point `offset` out from a sample's road middle on `side` (-1 or 1).
function TCVergeScan.getSidePoint(sample, side, offset)
    return sample.x - sample.dirZ * side * offset, sample.z + sample.dirX * side * offset
end

-- Walks out from the road on one side. probe(x, z) returns a cell:
-- { fruitIndex, mowable, cuttable, onField, otherRoad, land }. The band's
-- land is its middle cell's, or landAt(x, z) there if the probe leaves land
-- out (the engine's lookup is only worth it once a band). Returns
-- { cells = { { offset, cell } }, band = nil or { inner, outer, width,
-- fruits = { [index] = count }, cuttable, count, land }, unmowable =
-- { [index] = count }, stoppedBy = nil | "field" | "road" }.
function TCVergeScan.profileSide(sample, side, probe, landAt)
    local V = TCVergeScan
    local result = { cells = {}, unmowable = {} }
    local steps = math.floor((V.MAX_OFFSET - V.START_OFFSET) / V.OFFSET_STEP + 0.5)
    local bandCells = nil
    local lastMowable = nil
    for i = 0, steps do
        local offset = V.START_OFFSET + i * V.OFFSET_STEP
        local x, z = V.getSidePoint(sample, side, offset)
        local cell = probe(x, z)
        if cell.onField then
            result.stoppedBy = "field"
            break
        end
        if cell.otherRoad then
            result.stoppedBy = "road"
            break
        end
        table.insert(result.cells, { offset = offset, cell = cell })
        if cell.mowable then
            bandCells = bandCells or {}
            table.insert(bandCells, { offset = offset, cell = cell })
            lastMowable = i
        elseif cell.fruitIndex ~= nil then
            result.unmowable[cell.fruitIndex] = (result.unmowable[cell.fruitIndex] or 0) + 1
        end
        -- The band's over: anything further out is beyond it.
        if bandCells ~= nil and i - lastMowable > V.BAND_GAP_CELLS then
            break
        end
    end

    if bandCells ~= nil then
        local inner = bandCells[1].offset - V.OFFSET_STEP * 0.5
        local outer = bandCells[#bandCells].offset + V.OFFSET_STEP * 0.5
        if outer - inner >= V.MIN_BAND_WIDTH then
            local band = { inner = inner, outer = outer, width = outer - inner, fruits = {}, cuttable = 0,
                count = #bandCells }
            for _, entry in ipairs(bandCells) do
                local index = entry.cell.fruitIndex
                band.fruits[index] = (band.fruits[index] or 0) + 1
                if entry.cell.cuttable then
                    band.cuttable = band.cuttable + 1
                end
            end
            local middle = bandCells[math.floor((#bandCells + 1) / 2)]
            band.land = middle.cell.land
            if band.land == nil and landAt ~= nil then
                band.land = landAt(V.getSidePoint(sample, side, middle.offset))
            end
            result.band = band
        end
    end
    return result
end

-- Stretches from the samples in road order, each sample { x, z, dirX,
-- dirZ, splineIndex, bridge, sides = { [side] = profile } }. A stretch is
-- { splineIndex, side, first, last (sample indices), length, from = { x, z },
-- to = { x, z } } (from and to are the band's middle), longest first.
function TCVergeScan.findStretches(samples)
    local V = TCVergeScan
    local stretches = {}
    for _, side in ipairs(V.SIDES) do
        local open = nil
        local misses = 0
        local function close()
            if open ~= nil then
                open.length = (open.last - open.first) * V.SAMPLE_STEP
                table.insert(stretches, open)
            end
            open, misses = nil, 0
        end
        for i, sample in ipairs(samples) do
            if open ~= nil and sample.splineIndex ~= open.splineIndex then
                close()
            end
            local profile = sample.sides ~= nil and sample.sides[side] or nil
            local band = profile ~= nil and profile.band or nil
            if band ~= nil and not sample.bridge then
                local middle = (band.inner + band.outer) * 0.5
                local x, z = V.getSidePoint(sample, side, middle)
                if open == nil then
                    open = { splineIndex = sample.splineIndex, side = side, first = i, from = { x = x, z = z } }
                end
                open.last = i
                open.to = { x = x, z = z }
                misses = 0
            elseif open ~= nil then
                misses = misses + 1
                if misses > V.GAP_SAMPLES then
                    close()
                end
            end
        end
        close()
    end
    table.sort(stretches, function(a, b)
        if a.length ~= b.length then
            return a.length > b.length
        end
        if a.splineIndex ~= b.splineIndex then
            return a.splineIndex < b.splineIndex
        end
        if a.first ~= b.first then
            return a.first < b.first
        end
        return a.side < b.side
    end)
    return stretches
end

-- { min, median, max } of a list of numbers, or nil if it's empty.
local function range(values)
    if #values == 0 then
        return nil
    end
    table.sort(values)
    local middle = (#values + 1) / 2
    return { min = values[1], median = (values[math.floor(middle)] + values[math.ceil(middle)]) * 0.5,
        max = values[#values] }
end

-- The counts behind the printout.
function TCVergeScan.summarize(samples, stretches)
    local summary = {
        samples = #samples, bridges = 0, sides = 0, withBand = 0,
        fruits = {}, unmowable = {}, land = {}, stoppedBy = {},
        bandCells = 0, cuttableCells = 0, stretches = #stretches, stretchLength = 0,
    }
    local inners, outers, widths = {}, {}, {}
    for _, sample in ipairs(samples) do
        if sample.bridge then
            summary.bridges = summary.bridges + 1
        else
            for _, side in ipairs(TCVergeScan.SIDES) do
                local profile = sample.sides[side]
                summary.sides = summary.sides + 1
                if profile.stoppedBy ~= nil then
                    summary.stoppedBy[profile.stoppedBy] = (summary.stoppedBy[profile.stoppedBy] or 0) + 1
                end
                for index, count in pairs(profile.unmowable) do
                    summary.unmowable[index] = (summary.unmowable[index] or 0) + count
                end
                local band = profile.band
                if band ~= nil then
                    summary.withBand = summary.withBand + 1
                    table.insert(inners, band.inner)
                    table.insert(outers, band.outer)
                    table.insert(widths, band.width)
                    for index, count in pairs(band.fruits) do
                        summary.fruits[index] = (summary.fruits[index] or 0) + count
                    end
                    summary.bandCells = summary.bandCells + band.count
                    summary.cuttableCells = summary.cuttableCells + band.cuttable
                    local land = band.land or TCVergeScan.LAND_NONE
                    summary.land[land] = (summary.land[land] or 0) + 1
                end
            end
        end
    end
    for _, stretch in ipairs(stretches) do
        summary.stretchLength = summary.stretchLength + stretch.length
    end
    summary.inner = range(inners)
    summary.outer = range(outers)
    summary.width = range(widths)
    return summary
end

-- Engine side -----------------------------------------------------------------------

-- Every road spline's samples in order along it, SAMPLE_STEP apart, inside
-- the map: { x, y, z, dirX, dirZ, splineIndex }.
function TCVergeScan.sampleRoads()
    local samples = {}
    local aiSystem = g_currentMission.aiSystem
    if aiSystem == nil or aiSystem.getRoadSplines == nil then
        return samples
    end
    local splines = {}
    for spline in pairs(aiSystem:getRoadSplines()) do
        table.insert(splines, spline)
    end
    -- The same numbering every scan.
    table.sort(splines)
    for splineIndex, spline in ipairs(splines) do
        local length = getSplineLength(spline)
        if length ~= nil and length > 0 then
            local count = math.max(1, math.floor(length / TCVergeScan.SAMPLE_STEP))
            for i = 0, count do
                local t = i / count
                local x, y, z = getSplinePosition(spline, t)
                local dirX, _, dirZ = getSplineDirection(spline, t)
                local dirLength = math.sqrt(dirX * dirX + dirZ * dirZ)
                if dirLength > 0.001 and TCMapBounds.isInside(x, z) then
                    table.insert(samples, { x = x, y = y, z = z, dirX = dirX / dirLength, dirZ = dirZ / dirLength,
                        splineIndex = splineIndex })
                end
            end
        end
    end
    return samples
end

-- The fields' polygons with their bounding boxes.
local function getFieldPolygons()
    local polygons = {}
    if g_fieldManager == nil or g_fieldManager.getFields == nil then
        return polygons
    end
    for _, field in pairs(g_fieldManager:getFields()) do
        local polygon = TCAuctionCrowd.getFieldPolygon(field)
        if #polygon >= 3 then
            local box = { minX = math.huge, maxX = -math.huge, minZ = math.huge, maxZ = -math.huge }
            for _, point in ipairs(polygon) do
                box.minX, box.maxX = math.min(box.minX, point.x), math.max(box.maxX, point.x)
                box.minZ, box.maxZ = math.min(box.minZ, point.z), math.max(box.maxZ, point.z)
            end
            table.insert(polygons, { polygon = polygon, box = box })
        end
    end
    return polygons
end

-- The fields whose bounding box comes within `reach` of (x, z).
local function getNearbyFields(polygons, x, z, reach)
    local nearby = {}
    for _, entry in ipairs(polygons) do
        local box = entry.box
        if x + reach >= box.minX and x - reach <= box.maxX and z + reach >= box.minZ and z - reach <= box.maxZ then
            table.insert(nearby, entry)
        end
    end
    return nearby
end

local function isOnField(polygons, x, z)
    for _, entry in ipairs(polygons) do
        local box = entry.box
        if x >= box.minX and x <= box.maxX and z >= box.minZ and z <= box.maxZ and
                TCAuctionCrowd.pointInPolygon(x, z, entry.polygon) then
            return true
        end
    end
    return false
end

-- Samples by grid cell, for the nearest road.
local function buildRoadGrid(samples)
    local size = TCVergeScan.ROAD_GRID_SIZE
    local grid = {}
    for _, sample in ipairs(samples) do
        local key = math.floor(sample.x / size) .. ":" .. math.floor(sample.z / size)
        grid[key] = grid[key] or {}
        table.insert(grid[key], sample)
    end
    return grid
end

-- Whether a sample is the scanned road's own: its spline near the scanned
-- sample, or a spline alongside it (a map with a spline per lane), running
-- the same way or back within LANE_GAP of it.
function TCVergeScan.isSameRoad(sample, ownSample)
    local V = TCVergeScan
    local dx, dz = sample.x - ownSample.x, sample.z - ownSample.z
    local along = dx * ownSample.dirX + dz * ownSample.dirZ
    if sample.splineIndex == ownSample.splineIndex then
        return math.abs(along) <= V.SAMPLE_STEP * 1.5
    end
    local across = math.abs(dx * ownSample.dirZ - dz * ownSample.dirX)
    local parallel = math.abs(sample.dirX * ownSample.dirX + sample.dirZ * ownSample.dirZ) >= V.PARALLEL_DOT
    return parallel and across <= V.LANE_GAP and math.abs(along) <= V.SAMPLE_STEP * 1.5
end

-- 222: marks sample.duplicate on every sample with a lane alongside on a
-- lower-numbered spline (isSameRoad), so each road is walked from one lane
-- only. Pure: the samples' positions, directions and splines.
function TCVergeScan.markLaneDuplicates(samples)
    local size = TCVergeScan.ROAD_GRID_SIZE
    local grid = buildRoadGrid(samples)
    for _, sample in ipairs(samples) do
        local cellX, cellZ = math.floor(sample.x / size), math.floor(sample.z / size)
        sample.duplicate = nil
        for dx = -1, 1 do
            for dz = -1, 1 do
                for _, other in ipairs(grid[(cellX + dx) .. ":" .. (cellZ + dz)] or {}) do
                    if other.splineIndex < sample.splineIndex and TCVergeScan.isSameRoad(other, sample) then
                        sample.duplicate = true
                    end
                end
            end
        end
    end
end

-- The other roads' samples a walk from `ownSample` could get near: within
-- the walk's reach plus a sample's stretch, from the grid cells around it.
local function getNearbyRoads(grid, ownSample, reach)
    local size = TCVergeScan.ROAD_GRID_SIZE
    local cellX, cellZ = math.floor(ownSample.x / size), math.floor(ownSample.z / size)
    local cells = math.ceil(reach / size)
    local nearby = {}
    for dx = -cells, cells do
        for dz = -cells, cells do
            for _, sample in ipairs(grid[(cellX + dx) .. ":" .. (cellZ + dz)] or {}) do
                local sx, sz = sample.x - ownSample.x, sample.z - ownSample.z
                if sx * sx + sz * sz <= reach * reach and not TCVergeScan.isSameRoad(sample, ownSample) then
                    table.insert(nearby, sample)
                end
            end
        end
    end
    return nearby
end

-- The distance to the nearest of `roads`' middles (each sample standing
-- for its SAMPLE_STEP of road).
local function getRoadDistance(roads, x, z)
    local halfStep = TCVergeScan.SAMPLE_STEP * 0.5
    local best = math.huge
    for _, sample in ipairs(roads) do
        local sx, sz = x - sample.x, z - sample.z
        local along = math.max(-halfStep, math.min(halfStep, sx * sample.dirX + sz * sample.dirZ))
        local ex, ez = sx - sample.dirX * along, sz - sample.dirZ * along
        best = math.min(best, math.sqrt(ex * ex + ez * ez))
    end
    return best
end

local function getLand(x, z)
    local manager = g_farmlandManager
    local farmlandId = manager ~= nil and manager:getFarmlandIdAtWorldPosition(x, z) or nil
    if farmlandId == nil or farmlandId == 0 then
        return TCVergeScan.LAND_NONE
    end
    if FarmlandManager ~= nil and farmlandId == FarmlandManager.NOT_BUYABLE_FARM_ID then
        return TCVergeScan.LAND_NOT_BUYABLE
    end
    local owner = manager:getFarmlandOwner(farmlandId)
    if owner == nil or owner == 0 then
        return TCVergeScan.LAND_UNOWNED
    end
    return TCVergeScan.LAND_OWNED
end
TCVergeScan.getLand = getLand

-- The crops a mower cuts: the MOWER fruit type converter's.
local function getMowableFruits()
    local converter = g_fruitTypeManager.getConverterDataByName ~= nil and
        g_fruitTypeManager:getConverterDataByName("MOWER") or nil
    local mowable = {}
    for index in pairs(converter or {}) do
        mowable[index] = true
    end
    return mowable
end

-- The probe for a scan over `samples`: probe.forSample(sample) gives the
-- probe(x, z) for walks from that sample, with the fields and other roads
-- it could reach found once rather than at every cell. isCrop(fruitIndex)
-- says which crops make a band (222's job: grass only); by default every
-- crop a mower cuts.
function TCVergeScan.makeProbe(samples, isCrop)
    local V = TCVergeScan
    local polygons = getFieldPolygons()
    local grid = buildRoadGrid(samples)
    local mowable = getMowableFruits()
    if isCrop ~= nil then
        for index in pairs(mowable) do
            mowable[index] = isCrop(index) == true or nil
        end
    end
    -- fruitIndex -> growthState -> whether a mower cuts it now.
    local cuttable = {}
    local function isCuttable(fruitIndex, growthState)
        local byState = cuttable[fruitIndex]
        if byState == nil then
            byState = {}
            cuttable[fruitIndex] = byState
        end
        local value = byState[growthState]
        if value == nil then
            local desc = g_fruitTypeManager:getFruitTypeByIndex(fruitIndex)
            value = desc ~= nil and desc.getIsHarvestable ~= nil and desc:getIsHarvestable(growthState) or false
            byState[growthState] = value
        end
        return value
    end

    local probe = {}
    function probe.forSample(sample)
        local fields = getNearbyFields(polygons, sample.x, sample.z, V.MAX_OFFSET)
        local roads = getNearbyRoads(grid, sample, V.MAX_OFFSET + V.SAMPLE_STEP)
        return function(x, z)
            local cell = {}
            local fruitIndex, growthState = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
            if fruitIndex ~= nil and growthState ~= nil and growthState > 0 then
                cell.fruitIndex = fruitIndex
                cell.growthState = growthState
                cell.mowable = mowable[fruitIndex] == true
                cell.cuttable = cell.mowable and isCuttable(fruitIndex, growthState)
            end
            cell.onField = #fields > 0 and isOnField(fields, x, z)
            if #roads > 0 then
                local dx, dz = x - sample.x, z - sample.z
                local offset = math.sqrt(dx * dx + dz * dz)
                cell.otherRoad = getRoadDistance(roads, x, z) < offset - V.OTHER_ROAD_MARGIN
            end
            return cell
        end
    end
    return probe
end

local function isBridge(sample)
    local groundY = getTerrainHeightAtWorldPos(g_terrainNode, sample.x, 0, sample.z)
    return math.abs(groundY - sample.y) > TCVergeScan.MAX_BRIDGE_GAP
end

-- 278: the road samples alone, no verges: each with bridge, and nearField
-- for a field within fieldReach of the road's middle there.
function TCVergeScan.scanRoads(fieldReach)
    local V = TCVergeScan
    local samples = V.sampleRoads()
    local polygons = getFieldPolygons()
    for _, sample in ipairs(samples) do
        sample.bridge = isBridge(sample)
        local nearby = getNearbyFields(polygons, sample.x, sample.z, fieldReach + V.SAMPLE_STEP)
        sample.nearField = false
        if not sample.bridge and #nearby > 0 then
            for along = -V.SAMPLE_STEP * 0.5, V.SAMPLE_STEP * 0.5, V.SAMPLE_STEP * 0.5 do
                for step = -3, 3 do
                    local across = fieldReach * step / 3
                    sample.nearField = sample.nearField or isOnField(nearby,
                        sample.x + sample.dirX * along - sample.dirZ * across,
                        sample.z + sample.dirZ * along + sample.dirX * across)
                end
            end
        end
    end
    return samples
end

-- Profiles every sample's two sides (isCrop: makeProbe's).
function TCVergeScan.scan(isCrop)
    local samples = TCVergeScan.sampleRoads()
    local probe = TCVergeScan.makeProbe(samples, isCrop)
    for _, sample in ipairs(samples) do
        sample.bridge = isBridge(sample)
        if not sample.bridge then
            local read = probe.forSample(sample)
            sample.sides = {}
            for _, side in ipairs(TCVergeScan.SIDES) do
                sample.sides[side] = TCVergeScan.profileSide(sample, side, read, getLand)
            end
        end
    end
    return samples
end

local function getFruitName(index)
    local desc = g_fruitTypeManager:getFruitTypeByIndex(index)
    return desc ~= nil and desc.name or tostring(index)
end

local function listCounts(counts, nameOf)
    local entries = {}
    for key, count in pairs(counts) do
        table.insert(entries, { name = nameOf ~= nil and nameOf(key) or tostring(key), count = count })
    end
    table.sort(entries, function(a, b)
        if a.count ~= b.count then
            return a.count > b.count
        end
        return a.name < b.name
    end)
    local parts = {}
    for _, entry in ipairs(entries) do
        table.insert(parts, string.format("%s %d", entry.name, entry.count))
    end
    return #parts > 0 and table.concat(parts, ", ") or "none"
end

local function formatRange(r)
    if r == nil then
        return "-"
    end
    return string.format("%.1f / %.1f / %.1f m", r.min, r.median, r.max)
end

function TCVergeScan.formatScan(samples, seconds)
    local V = TCVergeScan
    if #samples == 0 then
        return "Verge scan: this map has no AI road splines to scan."
    end
    local stretches = V.findStretches(samples)
    local summary = V.summarize(samples, stretches)
    local lines = {}
    table.insert(lines, string.format("Verge scan: %d road samples %d m apart (%d on bridges, skipped), %d sides walked %.1f-%.1f m out, in %.1f s.",
        summary.samples, V.SAMPLE_STEP, summary.bridges, summary.sides, V.START_OFFSET, V.MAX_OFFSET, seconds or 0))
    table.insert(lines, string.format("Sides with mowable grass: %d (%.0f%%).", summary.withBand,
        summary.sides > 0 and summary.withBand * 100 / summary.sides or 0))
    if summary.withBand == 0 then
        table.insert(lines, "No mower can cut anything beside this map's roads (decoration foliage isn't a crop, so it doesn't show here).")
    else
        table.insert(lines, string.format("Band from the road's middle (min / median / max): starts %s, ends %s, wide %s.",
            formatRange(summary.inner), formatRange(summary.outer), formatRange(summary.width)))
        table.insert(lines, string.format("Ready to cut now: %.0f%% of the band's cells.",
            summary.bandCells > 0 and summary.cuttableCells * 100 / summary.bandCells or 0))
        table.insert(lines, "Crops in the bands (cells): " .. listCounts(summary.fruits, getFruitName))
        table.insert(lines, "Band land (sides): " .. listCounts(summary.land))
        table.insert(lines, string.format("Stretches: %d, %.0f m in all.", summary.stretches, summary.stretchLength))
    end
    table.insert(lines, "Crops beside the roads no mower cuts (cells): " .. listCounts(summary.unmowable, getFruitName))
    table.insert(lines, "Walks stopped by (sides): " .. listCounts(summary.stoppedBy))
    for i = 1, math.min(V.STRETCHES_SHOWN, #stretches) do
        local stretch = stretches[i]
        table.insert(lines, string.format("  %d. %.0f m, road %d side %s, (%.0f, %.0f) to (%.0f, %.0f)", i, stretch.length,
            stretch.splineIndex, stretch.side < 0 and "A" or "B", stretch.from.x, stretch.from.z, stretch.to.x, stretch.to.z))
    end
    -- The rest worth a look to the log (longest first, so it stops at the first short one).
    for i = V.STRETCHES_SHOWN + 1, #stretches do
        local stretch = stretches[i]
        if stretch.length < V.STRETCH_LOG_MIN then
            break
        end
        TCLog.info("TheContractor: verge stretch %d: %.0f m, road %d side %s, (%.0f, %.0f) to (%.0f, %.0f)", i, stretch.length,
            stretch.splineIndex, stretch.side < 0 and "A" or "B", stretch.from.x, stretch.from.z, stretch.to.x, stretch.to.z)
    end
    return table.concat(lines, "\n")
end

-- The profile across the road nearest (x, z).
function TCVergeScan.formatHere(x, z)
    local V = TCVergeScan
    local samples = V.sampleRoads()
    local nearest, best = nil, math.huge
    for _, sample in ipairs(samples) do
        local dx, dz = sample.x - x, sample.z - z
        local distance = dx * dx + dz * dz
        if distance < best then
            nearest, best = sample, distance
        end
    end
    if nearest == nil then
        return "Verge scan: this map has no AI road splines to scan."
    end
    local probe = V.makeProbe(samples)
    local lines = {}
    table.insert(lines, string.format("Road %d at (%.0f, %.0f), %.0f m away%s.", nearest.splineIndex, nearest.x, nearest.z,
        math.sqrt(best), isBridge(nearest) and ", on a bridge" or ""))
    for _, side in ipairs(V.SIDES) do
        local profile = V.profileSide(nearest, side, probe.forSample(nearest), getLand)
        local band = profile.band
        table.insert(lines, string.format("Side %s: %s%s", side < 0 and "A" or "B",
            band ~= nil and string.format("band %.1f-%.1f m (%s)", band.inner, band.outer, band.land) or "no band",
            profile.stoppedBy ~= nil and (", stopped by " .. profile.stoppedBy) or ""))
        -- 222's offers: what stands on the verge a job would cut.
        local RV = TheContractorRoadsideVerges
        if band ~= nil and RV ~= nil and RV.describeObstacles ~= nil then
            table.insert(lines, "  " .. RV.describeObstacles(nearest, side, band.inner,
                math.min(band.outer, band.inner + RV.MAX_BAND_WIDTH)))
        end
        local parts = {}
        for _, entry in ipairs(profile.cells) do
            local cell = entry.cell
            local what = "-"
            if cell.fruitIndex ~= nil then
                what = string.format("%s:%d%s%s", getFruitName(cell.fruitIndex), cell.growthState,
                    cell.mowable and "" or "(no)", cell.cuttable and "*" or "")
            end
            table.insert(parts, string.format("%.1f %s", entry.offset, what))
        end
        table.insert(lines, "  " .. (#parts > 0 and table.concat(parts, ", ") or "nothing walked"))
    end
    table.insert(lines, "(crop:growth state, (no) a crop no mower cuts, * ready to cut)")
    return table.concat(lines, "\n")
end

function TCVergeScan.registerConsoleCommands()
    TCConsole.register("debug", "vergeScan", {
        args = "[here]",
        description = "222's spike: whether the map's road verges have grass a mower can cut",
        run = function(farmId, args, context)
            if #args > 1 or (args[1] ~= nil and string.lower(args[1]) ~= "here") then
                return false
            end
            if args[1] ~= nil then
                if not TCConsole.hasPosition(context) then
                    return "vergeScan here profiles the road nearest you, so it needs a player in the game"
                end
                return TCVergeScan.formatHere(context.x, context.z)
            end
            local started = getTimeSec()
            local samples = TCVergeScan.scan()
            return TCVergeScan.formatScan(samples, getTimeSec() - started)
        end,
    })
end
