-- 264's spike: tcDebug fieldScan, for judging TCFieldScan on real maps. It
-- prints a farmland's patches of field against the field the map drew, and
-- draws both for DRAW_MS. "all" does the whole map, FRAME_BUDGET a frame,
-- and logs the farmlands that don't match.
--
-- A testing tool only: nothing's kept, saved or synced. It runs on the
-- server, so the lines are drawn on the host's screen only.

TCFieldScanDebug = {}

TCFieldScanDebug.DRAW_MS = 60000
-- Seconds of scanning a frame for "all".
TCFieldScanDebug.FRAME_BUDGET = 0.005
-- A single patch overlapping the map's field by at least this is the same.
TCFieldScanDebug.MATCH_OVERLAP = 0.95
-- A drawn line follows the ground in pieces this long.
TCFieldScanDebug.LINE_STEP = 5
TCFieldScanDebug.LINE_HEIGHT = 0.4

TCFieldScanDebug.COLORS = { map = { 0.2, 0.5, 1 }, outline = { 0.1, 1, 0.1 }, hole = { 1, 0.5, 0 } }

TCFieldScanDebug.STATUS = { NONE = "none", SAME = "same", CHANGED = "changed", SPLIT = "split", NEW = "new",
    GONE = "gone" }

TCFieldScanDebug.lines = nil
TCFieldScanDebug.drawMsLeft = 0
-- "all" under way: { ids, next, scan, rows, frames, seconds, slowest, longestStep }.
TCFieldScanDebug.batch = nil

function TCFieldScanDebug.reset()
    TCFieldScanDebug.lines = nil
    TCFieldScanDebug.drawMsLeft = 0
    TCFieldScanDebug.batch = nil
end

-- A finished scan against the map's outline (nil or empty: no field there):
-- { status, patches, mapHa, comparison }.
function TCFieldScanDebug.judge(scan, mapOutline)
    local STATUS = TCFieldScanDebug.STATUS
    local result = { patches = scan.patches }
    local hasField = mapOutline ~= nil and #mapOutline >= 3
    if hasField then
        result.mapHa = TCFieldScan.getAreaHa(mapOutline)
        result.comparison = scan:compare(mapOutline)
        result.overlap = 0
        for _, overlap in pairs(result.comparison.overlap) do
            result.overlap = math.max(result.overlap, overlap)
        end
    end
    if #scan.patches == 0 then
        result.status = hasField and STATUS.GONE or STATUS.NONE
    elseif #scan.patches > 1 then
        result.status = STATUS.SPLIT
    elseif not hasField then
        result.status = STATUS.NEW
    else
        result.status = result.overlap >= TCFieldScanDebug.MATCH_OVERLAP and STATUS.SAME or STATUS.CHANGED
    end
    return result
end

local function getMapOutline(farmlandId)
    return TCAuctionCrowd.getFieldPolygon(g_fieldManager:getFieldById(farmlandId))
end

-- What the engine makes of a polygon: the hectares it fills, and the share
-- of them that's field ground.
local function measureFill(points)
    local mapId, firstChannel, numChannels = g_currentMission.fieldGroundSystem:getDensityMapData(
        FieldDensityMap.GROUND_TYPE)
    local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)
    filter:setValueCompareParams(DensityValueCompareType.GREATER, 0)
    TCFieldPreparation.makeArea(points):applyToModifier(modifier)
    local _, pixels, totalPixels = modifier:executeGet(filter)
    local pixelSize = g_currentMission.terrainSize / g_currentMission.terrainDetailMapSize
    return (totalPixels or 0) * pixelSize * pixelSize / 10000,
        (totalPixels or 0) > 0 and (pixels or 0) / totalPixels or 0
end

local function getGroundText(groundCounts)
    local entries, total = {}, 0
    for value, count in pairs(groundCounts) do
        table.insert(entries, { value = value, count = count })
        total = total + count
    end
    table.sort(entries, function(a, b) return a.count > b.count end)
    local parts = {}
    for _, entry in ipairs(entries) do
        local groundType = FieldGroundType.getTypeByValue(entry.value)
        local name = groundType ~= nil and FieldGroundType.getName ~= nil and FieldGroundType.getName(groundType) or nil
        table.insert(parts, string.format("%s %.0f%%", name or tostring(entry.value), entry.count * 100 / total))
    end
    return #parts > 0 and table.concat(parts, ", ") or "none"
end

local function getSummaryText(farmlandId, result)
    local text = string.format("farmland %d: %s, %s on the map, %d patch(es)", farmlandId, result.status,
        result.mapHa ~= nil and string.format("%.2f ha", result.mapHa) or "no field", #result.patches)
    for _, patch in ipairs(result.patches) do
        text = text .. string.format(" [%.2f ha%s]", patch.areaHa, result.comparison ~= nil and
            string.format(", %.1f%% overlap", result.comparison.overlap[patch] * 100) or "")
    end
    return text
end

local function getScanText(farmlandId, scan, result)
    local lines = { "Field scan, " .. getSummaryText(farmlandId, result) }
    table.insert(lines, string.format("  %d x %d cells of %.1f m, %.0f ms, longest step %.1f ms; %d small patch(es) dropped",
        scan.cols, scan.rows, scan.cell, scan.seconds * 1000, scan.longestStep * 1000, scan.dropped))
    table.insert(lines, "  Ground: " .. getGroundText(scan.groundCounts))
    for i, patch in ipairs(scan.patches) do
        table.insert(lines, string.format("  Patch %d: %.2f ha of field, outline %.2f ha with %d points, holes %.1f%% (%d of a size to cut out)",
            i, patch.areaHa, patch.outlineHa, #patch.outline, patch.holeShare * 100, #patch.holes))
        local filledHa, fieldShare = measureFill(patch.outline)
        table.insert(lines, string.format("    The engine fills %.2f ha of it, %.1f%% field", filledHa, fieldShare * 100))
        if patch.slitOutline ~= nil then
            filledHa, fieldShare = measureFill(patch.slitOutline)
            table.insert(lines, string.format("    With slits to its holes: outline %.2f ha with %d points, the engine fills %.2f ha, %.1f%% field, %d hole(s) not cut",
                TCFieldScan.getAreaHa(patch.slitOutline), #patch.slitOutline, filledHa, fieldShare * 100, patch.uncutHoles))
        end
    end
    return table.concat(lines, "\n")
end

-- Drawing -----------------------------------------------------------------------------------

local function addLoop(lines, points, color)
    local previous = points[#points]
    for _, point in ipairs(points) do
        local dx, dz = point.x - previous.x, point.z - previous.z
        local steps = math.max(1, math.ceil(math.sqrt(dx * dx + dz * dz) / TCFieldScanDebug.LINE_STEP))
        local last = nil
        for step = 0, steps do
            local x, z = previous.x + dx * step / steps, previous.z + dz * step / steps
            local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z) + TCFieldScanDebug.LINE_HEIGHT
            local place = { x = x, y = y, z = z }
            if last ~= nil then
                table.insert(lines, { a = last, b = place, color = color })
            end
            last = place
        end
        previous = point
    end
end

local function show(scan, mapOutline)
    local colors = TCFieldScanDebug.COLORS
    local lines = {}
    if #mapOutline >= 3 then
        addLoop(lines, mapOutline, colors.map)
    end
    for _, patch in ipairs(scan.patches) do
        addLoop(lines, patch.outline, colors.outline)
        for _, hole in ipairs(patch.holes) do
            addLoop(lines, hole.points, colors.hole)
        end
    end
    TCFieldScanDebug.lines = lines
    TCFieldScanDebug.drawMsLeft = TCFieldScanDebug.DRAW_MS
end

-- Every frame on a machine with a client.
function TCFieldScanDebug.draw()
    if TCFieldScanDebug.lines == nil or drawDebugLine == nil then
        return
    end
    for _, line in ipairs(TCFieldScanDebug.lines) do
        local a, b, color = line.a, line.b, line.color
        drawDebugLine(a.x, a.y, a.z, color[1], color[2], color[3], b.x, b.y, b.z, color[1], color[2], color[3])
    end
end

-- The whole map -------------------------------------------------------------------------------

function TCFieldScanDebug.startAll()
    local ids = {}
    for farmlandId in pairs(g_farmlandManager:getFarmlands()) do
        table.insert(ids, farmlandId)
    end
    table.sort(ids)
    TCFieldScanDebug.batch = { ids = ids, next = 1, rows = {}, frames = 0, seconds = 0, slowest = nil,
        longestStep = 0 }
    return #ids
end

local function finishAll(batch)
    local counts, overlaps = {}, {}
    for _, row in ipairs(batch.rows) do
        local status = row.result.status
        counts[status] = (counts[status] or 0) + 1
        if status == TCFieldScanDebug.STATUS.SAME then
            table.insert(overlaps, row.result.overlap)
        elseif status ~= TCFieldScanDebug.STATUS.NONE then
            TCLog.info("Field scan, %s", getSummaryText(row.farmlandId, row.result))
        end
    end
    table.sort(overlaps)
    local parts = {}
    for _, status in pairs(TCFieldScanDebug.STATUS) do
        table.insert(parts, string.format("%s %d", status, counts[status] or 0))
    end
    table.sort(parts)
    TCLog.info("Field scan of %d farmlands done: %s", #batch.rows, table.concat(parts, ", "))
    if #overlaps > 0 then
        TCLog.info("Field scan: the same fields overlap the map's by %.1f%% at worst, %.1f%% in the middle",
            overlaps[1] * 100, overlaps[math.ceil(#overlaps / 2)] * 100)
    end
    if batch.slowest ~= nil then
        TCLog.info("Field scan: %.2f s over %d frames, longest step %.1f ms; slowest farmland %d at %.0f ms",
            batch.seconds, batch.frames, batch.longestStep * 1000, batch.slowest.farmlandId,
            batch.slowest.seconds * 1000)
    end
end

local function updateBatch(batch)
    batch.frames = batch.frames + 1
    if batch.scan == nil then
        local farmlandId = batch.ids[batch.next]
        if farmlandId == nil then
            TCFieldScanDebug.batch = nil
            finishAll(batch)
            return
        end
        batch.next = batch.next + 1
        batch.farmlandId = farmlandId
        local problem
        batch.scan, problem = TCFieldScan.forFarmland(farmlandId)
        if batch.scan == nil then
            TCLog.info("Field scan: farmland %d skipped (%s)", farmlandId, problem)
            return
        end
    end
    local scan = batch.scan
    if scan:run(TCFieldScanDebug.FRAME_BUDGET) then
        table.insert(batch.rows, { farmlandId = batch.farmlandId,
            result = TCFieldScanDebug.judge(scan, getMapOutline(batch.farmlandId)) })
        batch.seconds = batch.seconds + scan.seconds
        batch.longestStep = math.max(batch.longestStep, scan.longestStep)
        if batch.slowest == nil or scan.seconds > batch.slowest.seconds then
            batch.slowest = { farmlandId = batch.farmlandId, seconds = scan.seconds }
        end
        batch.scan = nil
    end
end

function TCFieldScanDebug.update(dt)
    if TCFieldScanDebug.batch ~= nil then
        updateBatch(TCFieldScanDebug.batch)
    end
    if TCFieldScanDebug.lines ~= nil then
        TCFieldScanDebug.drawMsLeft = TCFieldScanDebug.drawMsLeft - dt
        if TCFieldScanDebug.drawMsLeft <= 0 then
            TCFieldScanDebug.lines = nil
        end
    end
end

function TCFieldScanDebug.registerConsoleCommands()
    TCConsole.register("debug", "fieldScan", {
        args = "[farmlandId|all]",
        description = "Fields read from the ground, against the map's: the farmland you're on, another, or all of them (to the log)",
        run = function(_, args, context)
            if args[2] ~= nil then
                return false
            end
            if args[1] ~= nil and string.lower(args[1]) == "all" then
                local batch = TCFieldScanDebug.batch
                if batch ~= nil then
                    return string.format("Still scanning: %d of %d farmlands so far.", #batch.rows, #batch.ids)
                end
                return string.format("Scanning %d farmlands in the background. The answer goes to the log.",
                    TCFieldScanDebug.startAll())
            end
            local farmlandId
            if args[1] ~= nil then
                farmlandId = tonumber(args[1])
                if farmlandId == nil then
                    return false
                end
            elseif TCConsole.hasPosition(context) then
                farmlandId = g_farmlandManager:getFarmlandIdAtWorldPosition(context.x, context.z)
            else
                return "Say which farmland: you're not standing on one."
            end
            local scan, problem = TCFieldScan.forFarmland(farmlandId)
            if scan == nil then
                return string.format("Can't scan farmland %s (%s).", tostring(farmlandId), problem)
            end
            scan:run()
            local mapOutline = getMapOutline(farmlandId)
            show(scan, mapOutline)
            return getScanText(farmlandId, scan, TCFieldScanDebug.judge(scan, mapOutline))
        end,
    })
end
