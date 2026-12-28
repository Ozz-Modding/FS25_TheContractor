-- Show site (164, spike): finding the ground for the agricultural show's
-- one combined day (165) on real maps, and dressing it and putting it back,
-- driven from the console (tcDebug showSite) with no show around it yet.
-- The pure half is TCShowSite.
--
--   Picking (getCandidates, server): a field nobody's farm owns, held by a
--     farmer (110), with no live job and no day out on it (135's
--     getFieldRefusal), not a vine or orchard (156's PERMANENT_CROPS: not
--     ground to plough). Any crop otherwise: the site's put back as it was
--     afterwards. Each such field is tried on its own (TCShowSite.
--     splitSingle), and every pair of them next to each other (findPairs)
--     both ways round. The showground's entrance is the road point nearest
--     its field (135's findEntrance). Plots are picked for flat ground
--     (each plot's steepest 8 m, from terrain heights), the showground's
--     slope measured too. Ranked by TCShowSite.rankCandidates: one field
--     before a pair.
--   Dressing (dress, server): every field in the site is snapshotted as
--     143 does for an auction (snapshotField), then painted: every field
--     in the site put down to short grass, then each plot's square to even
--     stubble of the ploughing field's own crop (wheat's if it has none
--     with a cut state), so the plots stand out from the grass round them
--     (182). Nothing ploughed or cultivated in them.
--   Putting it back (restore, server): each field to its snapshot, the
--     plots and all, whatever its crop and stage.
--   Saving: the plan (fields, rectangles, line, plots, entrance), whether
--     it's dressed and the snapshots, in TheContractor.xml, so a save between
--     the two still puts the ground back after a load. The ground itself is
--     synced and saved by the engine, so clients need nothing of ours.
--   The debug lines (this machine, the one the console ran on): the
--     showground green, the ploughing ground's edge and the dividing line
--     yellow, the plots white, the entrance a yellow post.
--
-- 165: the show (tc.Show) owns the site from its announcement: it keeps its
-- plan here (setPlan), calls dress at midnight before the day and clear
-- (restore, then drop) at midnight after or when it's called off. While it
-- does, the console's spike leaves the site alone.
-- Server-wide, not a farm's: nothing to forget when a farm is deleted.

TheContractorShowSite = {}
local TheContractorShowSite_mt = Class(TheContractorShowSite)

-- Metres between the terrain samples a slope is measured from.
TheContractorShowSite.SLOPE_STEP = 8
-- A field smaller than this isn't tried.
TheContractorShowSite.MIN_AREA_HA = 1
-- The candidates listed.
TheContractorShowSite.TOP_CANDIDATES = 8

function TheContractorShowSite.new()
    local self = setmetatable({}, TheContractorShowSite_mt)
    -- Server: { plan, dressed, snapshots = { [fieldId] = snapshot } }, or
    -- nil. plan: { mode, showFieldId, ploughFieldId, showRect, ploughRect,
    -- line (one field only), plots, entrance }.
    self.site = nil
    -- This machine: the plan's lines drawn (the console's).
    self.debugVisible = false
    -- This machine: the clear rectangles the console's last plan found in
    -- its fields, drawn even when no site fits (the console's).
    self.debugRects = nil
    return self
end

-- Measuring (server) ----------------------------------------------------------------------

-- A rectangle's steepest slope (percent, the steepest SLOPE_STEP), from
-- terrain heights; then its average slope (percent) and its rise (m, the
-- highest point less the lowest).
function TheContractorShowSite.measureRectSlope(rect)
    local step = TheContractorShowSite.SLOPE_STEP
    local heights = {}
    for _, point in ipairs(TCAuctionLayout.getSamplePoints(rect, step)) do
        heights[point.row] = heights[point.row] or {}
        heights[point.row][point.col] = getTerrainHeightAtWorldPos(g_terrainNode, point.x, 0, point.z)
    end
    local steepest, average, rise = TCAuctionLayout.measureSlope(heights, step)
    return steepest or 0, average or 0, rise or 0
end

local function getHolder(field)
    return TheContractorEventDay.getHolder(field)
end

-- Why a field can't be part of a show site at all (nil if it can): the
-- console's words. forEventId (165): the show it's for, whose own field it
-- may be.
function TheContractorShowSite.getFieldRefusal(field, forEventId)
    local refusal = TheContractorAuctionSite.getFieldRefusal(field, forEventId, forEventId ~= nil and "show" or nil)
    if refusal ~= nil then
        return refusal
    end
    if getHolder(field) == nil then
        return "no farmer holds it"
    end
    local fieldState = field.getFieldState ~= nil and field:getFieldState() or nil
    local fruitType = fieldState ~= nil and fieldState.fruitTypeIndex ~= nil and
        g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex) or nil
    if fruitType ~= nil and fruitType.name ~= nil and TCSiteClearance.PERMANENT_CROPS[string.upper(fruitType.name)] then
        return "it's a vine or orchard"
    end
    return nil
end

-- 197: each field's rectangles, kept: [fieldId] = { key (its outline's,
-- so a changed one's searched again), rects }. A field's outline doesn't
-- change in a session, and the search takes a while on a big one.
TheContractorShowSite.rectCache = {}

local function copyRect(rect)
    if not rect then
        return nil
    end
    local copy = {}
    for key, value in pairs(rect) do
        copy[key] = value
    end
    return copy
end

-- A field's rectangles (findBestRects': the largest, and the best
-- showground), from the cache where its outline's the same.
local function getFieldRects(fieldId, polygon)
    local parts = {}
    for _, point in ipairs(polygon) do
        table.insert(parts, string.format("%.1f,%.1f", point.x, point.z))
    end
    local key = table.concat(parts, ";")
    local cached = TheContractorShowSite.rectCache[fieldId]
    if cached == nil or cached.key ~= key then
        cached = { key = key, rects = TCAuctionCrowd.findBestRects(polygon, TCShowSite.RECT_LAYOUT,
            { false, TCShowSite.scoreShowground }) }
        TheContractorShowSite.rectCache[fieldId] = cached
    end
    return copyRect(cached.rects[1]), copyRect(cached.rects[2])
end

-- A field's shape: { field, id, polygon, rect, showRect, areaHa,
-- entrance }. rect: its largest rectangle (one field's site, split; a
-- pair's plots); showRect (197): the rectangle best for a pair's
-- showground (TCShowSite.scoreShowground), from the same search.
local function measureField(field, roads)
    local polygon = TCAuctionCrowd.getFieldPolygon(field)
    local rect, showRect = getFieldRects(field:getId(), polygon)
    return {
        field = field,
        id = field:getId(),
        polygon = polygon,
        rect = rect,
        showRect = showRect,
        areaHa = field:getAreaHa() or 0,
        entrance = TCAuctionLayout.findEntrance(polygon, roads, TCShowSite.RULES.entranceReach),
    }
end

-- The plots in a ploughing ground, picked for flat ground (by their
-- steepest): a row, or (197) a block where no row fits, its row nearer the
-- showground (showRect) first. Returns the plots, the steepest of them,
-- (the report's) the highest of their average slopes and of their rises,
-- and whether they're a block. cache (198, optional): the slopes measured
-- so far, shared by every candidate of one search (a field's plots are
-- planned with each showground it's paired with).
local function planPlots(region, showRect, cache)
    local measured = cache or {}
    local function measure(plot)
        -- By where it is: a row's and a block's layouts number theirs alike.
        local key = string.format("plot:%.2f:%.2f", plot.cx, plot.cz)
        if measured[key] == nil then
            local steepest, average, rise = TheContractorShowSite.measureRectSlope(TCShowSite.plotRect(plot))
            measured[key] = { steepest = steepest, average = average, rise = rise }
        end
        return measured[key]
    end
    local toward = showRect ~= nil and { x = showRect.cx, z = showRect.cz } or nil
    local plots, worst, isBlock = TCShowSite.choosePlots(region, nil, function(plot)
        return measure(plot).steepest
    end, toward)
    local average, rise = nil, nil
    for _, plot in ipairs(plots) do
        local m = measure(plot)
        average, rise = math.max(average or 0, m.average), math.max(rise or 0, m.rise)
    end
    return plots, worst, average, rise, isBlock
end

-- 198: a showground's slopes (measureRectSlope's), from the cache where
-- it's been measured in this search.
local function measureShowground(rect, cache)
    if cache == nil then
        return TheContractorShowSite.measureRectSlope(rect)
    end
    local key = string.format("show:%.2f:%.2f:%.4f:%.2f:%.2f", rect.cx, rect.cz, rect.angle, rect.halfU, rect.halfV)
    if cache[key] == nil then
        local steepest, average, rise = TheContractorShowSite.measureRectSlope(rect)
        cache[key] = { steepest, average, rise }
    end
    return cache[key][1], cache[key][2], cache[key][3]
end

-- A field's largest clear rectangle as { length, width } (m), or false with
-- none: the no-site report's.
local function getRectSize(rect)
    if rect == nil then
        return false
    end
    return { length = 2 * math.max(rect.halfU, rect.halfV), width = 2 * math.min(rect.halfU, rect.halfV) }
end

-- A candidate on one field (its shape, measureField's). cache: planPlots'.
function TheContractorShowSite.planSingle(shape, cache)
    local candidate = {
        mode = TCShowSite.MODE.SINGLE,
        fieldIds = { shape.id },
        rects = { shape.rect or false },
        rectSizes = { getRectSize(shape.rect) },
        areaHa = shape.areaHa,
        hasShowground = false,
        plotCount = 0,
        entranceDistance = shape.entrance ~= nil and shape.entrance.distance or nil,
    }
    local split = shape.rect ~= nil and TCShowSite.splitSingle(shape.rect, shape.entrance) or nil
    if split == nil then
        return candidate
    end
    local plots, worst, plotAverage, plotRise, isBlock = planPlots(split.ploughRect, split.showRect, cache)
    candidate.isBlock = isBlock
    candidate.hasShowground = true
    candidate.plotCount = #plots
    candidate.plotSlope = #plots > 0 and worst or nil
    candidate.plotAverage, candidate.plotRise = plotAverage, plotRise
    candidate.showgroundSlope, candidate.showgroundAverage, candidate.showgroundRise =
        measureShowground(split.showRect, cache)
    -- 188: room for breeders' pens.
    candidate.roomy = TCShowSite.isRoomy(split.showRect)
    -- 198: smaller than the showground's full size.
    candidate.compact = not TCShowSite.isFullShowground(split.showRect)
    candidate.plan = {
        mode = TCShowSite.MODE.SINGLE,
        showFieldId = shape.id,
        ploughFieldId = shape.id,
        showRect = split.showRect,
        ploughRect = split.ploughRect,
        line = split.line,
        plots = plots,
        entrance = shape.entrance,
    }
    return candidate
end

-- A candidate on two fields: the showground on one, the plots on the other.
-- 197: the showground's the rectangle picked for it (showRect), wider or
-- longer for breeders' pens where the field allows, not just the biggest.
-- 198: gap, the fields' (TCShowSite.findPairs'); further apart than
-- nearPairGap, the plots' field needs a road of its own. cache:
-- planPlots'.
function TheContractorShowSite.planPair(showShape, ploughShape, gap, cache)
    local showRect = showShape.showRect or showShape.rect
    local candidate = {
        gap = gap,
        mode = TCShowSite.MODE.PAIR,
        fieldIds = { showShape.id, ploughShape.id },
        rects = { showRect or false, ploughShape.rect or false },
        rectSizes = { getRectSize(showRect), getRectSize(ploughShape.rect) },
        areaHa = showShape.areaHa + ploughShape.areaHa,
        hasShowground = TCShowSite.isShowground(showRect),
        plotCount = 0,
        entranceDistance = showShape.entrance ~= nil and showShape.entrance.distance or nil,
    }
    if gap ~= nil and gap > TCShowSite.RULES.nearPairGap then
        candidate.ploughRoad = ploughShape.entrance ~= nil and ploughShape.entrance.distance or false
    end
    if not candidate.hasShowground or ploughShape.rect == nil then
        return candidate
    end
    local plots, worst, plotAverage, plotRise, isBlock = planPlots(ploughShape.rect, showRect, cache)
    candidate.isBlock = isBlock
    candidate.plotCount = #plots
    candidate.plotSlope = #plots > 0 and worst or nil
    candidate.plotAverage, candidate.plotRise = plotAverage, plotRise
    candidate.showgroundSlope, candidate.showgroundAverage, candidate.showgroundRise =
        measureShowground(showRect, cache)
    candidate.roomy = TCShowSite.isRoomy(showRect)
    candidate.compact = not TCShowSite.isFullShowground(showRect)
    candidate.plan = {
        mode = TCShowSite.MODE.PAIR,
        showFieldId = showShape.id,
        ploughFieldId = ploughShape.id,
        showRect = showRect,
        ploughRect = ploughShape.rect,
        plots = plots,
        entrance = showShape.entrance,
    }
    return candidate
end

-- Why a field wasn't tried at all, for the no-site report (getCandidates').
TheContractorShowSite.SKIP = { TOO_SMALL = "tooSmall", NO_OUTLINE = "noOutline" }

-- Server: every field and pair that could be a show site, ranked. Returns
-- the ranked list, how many fields were tried, the fields that weren't:
-- { { id, areaHa, reason } }, reason a SKIP or getFieldRefusal's words,
-- and (198) the pairs tried: { near (fields side by side, each tried both
-- ways round), apart (candidates further apart: only where no one field or
-- pair side by side holds a full match, and only where one field could
-- hold the showground and the other the plots, as there are many) }.
function TheContractorShowSite:getCandidates()
    local roads = TheContractorFallenTree.sampleRoads()
    local shapes, byId, skipped = {}, {}, {}
    for _, field in ipairs(g_fieldManager:getFields()) do
        local areaHa = field:getAreaHa() or 0
        local reason = nil
        if areaHa < TheContractorShowSite.MIN_AREA_HA then
            reason = TheContractorShowSite.SKIP.TOO_SMALL
        else
            reason = TheContractorShowSite.getFieldRefusal(field)
        end
        if reason == nil then
            local shape = measureField(field, roads)
            if #shape.polygon >= 3 then
                table.insert(shapes, shape)
                byId[shape.id] = shape
            else
                reason = TheContractorShowSite.SKIP.NO_OUTLINE
            end
        end
        if reason ~= nil then
            table.insert(skipped, { id = field:getId(), areaHa = areaHa, reason = reason })
        end
    end
    local candidates, cache = {}, {}
    for _, shape in ipairs(shapes) do
        table.insert(candidates, TheContractorShowSite.planSingle(shape, cache))
    end
    -- 198: what each field could be in a pair apart (cheap, no terrain).
    local canShow, canPlough = {}, {}
    for _, shape in ipairs(shapes) do
        canShow[shape.id] = TCShowSite.isShowground(shape.showRect or shape.rect)
        canPlough[shape.id] = shape.rect ~= nil and
            TCShowSite.countPlots(shape.rect) >= TCShowSite.RULES.fewestPlots
    end
    local pairCounts = { near = 0, apart = 0 }
    local apart = {}
    for _, pair in ipairs(TCShowSite.findPairs(shapes)) do
        local a, b = byId[pair.a], byId[pair.b]
        if pair.near then
            pairCounts.near = pairCounts.near + 1
            table.insert(candidates, TheContractorShowSite.planPair(a, b, pair.gap, cache))
            table.insert(candidates, TheContractorShowSite.planPair(b, a, pair.gap, cache))
        else
            table.insert(apart, pair)
        end
    end
    -- 198: fields apart only where nothing nearer holds a full match (they
    -- rank after any that does: rankCandidates), as there are many.
    local hasFullMatch = false
    for _, candidate in ipairs(candidates) do
        if #TCShowSite.getProblems(candidate) == 0 and candidate.plotCount >= TCShowSite.RULES.minPlots then
            hasFullMatch = true
            break
        end
    end
    if not hasFullMatch then
        for _, pair in ipairs(apart) do
            local a, b = byId[pair.a], byId[pair.b]
            for _, way in ipairs({ { a, b }, { b, a } }) do
                if canShow[way[1].id] and canPlough[way[2].id] then
                    table.insert(candidates, TheContractorShowSite.planPair(way[1], way[2], pair.gap, cache))
                    pairCounts.apart = pairCounts.apart + 1
                end
            end
        end
    end
    return TCShowSite.rankCandidates(candidates), #shapes, skipped, pairCounts
end

-- Server: the best site, or nil (165's pick).
function TheContractorShowSite:pickBest()
    local ranked = self:getCandidates()
    local best = ranked[1]
    if best == nil or #best.problems > 0 then
        return nil
    end
    return best
end

-- Server: a plan on a field, or on two (the showground's first). Returns
-- the candidate, or nil and why not. forEventId: the show it's for (165).
function TheContractorShowSite:planOn(fieldId, ploughFieldId, forEventId)
    local roads = TheContractorFallenTree.sampleRoads()
    local shapes = {}
    for _, id in ipairs({ fieldId, ploughFieldId or false }) do
        if id then
            local field = g_fieldManager:getFieldById(id)
            if field == nil then
                return nil, string.format("No field %s.", TCFieldIds.getName(id))
            end
            local refusal = TheContractorShowSite.getFieldRefusal(field, forEventId)
            if refusal ~= nil then
                return nil, string.format("Field %s can't be part of a show site: %s.", TCFieldIds.getName(id), refusal)
            end
            table.insert(shapes, measureField(field, roads))
        end
    end
    if #shapes == 1 then
        return TheContractorShowSite.planSingle(shapes[1])
    end
    -- 198: any two fields, however far apart.
    local gap = TCShowSite.getGap(shapes[1].polygon, shapes[2].polygon)
    return TheContractorShowSite.planPair(shapes[1], shapes[2], gap)
end

-- Dressing and putting back (server) -----------------------------------------------------------

-- 165: the show's plan, not yet dressed (replacing any the console made).
function TheContractorShowSite:setPlan(plan)
    if self.site ~= nil and self.site.dressed then
        self:restore()
    end
    self.site = { plan = plan, dressed = false }
    self.debugVisible = false
    self.debugRects = nil
end

-- 165: whether the show has the site (the console's spike keeps off it).
local function isShowsSite()
    local show = g_currentMission.TheContractor.Show
    return show ~= nil and show:getEvent() ~= nil
end

-- 189: where the ploughing match's secretary stands with their table
-- (server, from a plan: TCShowSite.pickRepSpot on the ploughing field's
-- outline), or nil with no room.
function TheContractorShowSite:getRepSpot(plan)
    local field = plan ~= nil and g_fieldManager:getFieldById(plan.ploughFieldId) or nil
    if field == nil then
        return nil
    end
    return TCShowSite.pickRepSpot(plan, TCAuctionCrowd.getFieldPolygon(field))
end

-- 192: where the ploughing match sponsor's banners stand (server, from a
-- plan and the secretary's spot: TCShowSite.pickBannerSpots on the
-- ploughing field's outline). A list, empty with no room.
function TheContractorShowSite:getBannerSpots(plan, desk)
    local field = plan ~= nil and g_fieldManager:getFieldById(plan.ploughFieldId) or nil
    if field == nil then
        return {}
    end
    return TCShowSite.pickBannerSpots(plan, TCAuctionCrowd.getFieldPolygon(field), desk)
end

-- Where the ploughing match's onlookers stand (server, from a plan, kept
-- apart from what's placed already, { x, z }: TCShowSite.pickWatcherSpots
-- on the ploughing field's outline). A list, empty with no room.
function TheContractorShowSite:getWatcherSpots(plan, placed)
    local field = plan ~= nil and g_fieldManager:getFieldById(plan.ploughFieldId) or nil
    if field == nil then
        return {}
    end
    return TCShowSite.pickWatcherSpots(plan, TCAuctionCrowd.getFieldPolygon(field), placed)
end

-- The site's fields, the showground's first (once each).
function TheContractorShowSite.getFieldIds(plan)
    if plan.ploughFieldId == plan.showFieldId then
        return { plan.showFieldId }
    end
    return { plan.showFieldId, plan.ploughFieldId }
end

-- Snapshots every field in the site, then dresses it: all of it grass, the
-- plots stubble. Returns the text to print.
function TheContractorShowSite:dress()
    local site = self.site
    if site == nil then
        return "There's no show site planned: 'tcDebug showSite <fieldId>' first."
    end
    if site.dressed then
        return "The show site's dressed already."
    end
    local plan = site.plan
    site.snapshots = {}
    for _, fieldId in ipairs(TheContractorShowSite.getFieldIds(plan)) do
        local field = g_fieldManager:getFieldById(fieldId)
        local snapshot = field ~= nil and TCFieldPreparation.snapshotField(field) or nil
        if snapshot == nil then
            site.snapshots = {}
            return string.format("Field %d has no state to keep: nothing dressed.", fieldId)
        end
        site.snapshots[fieldId] = snapshot
    end
    local ploughField = g_fieldManager:getFieldById(plan.ploughFieldId)
    local ploughCrop = site.snapshots[plan.ploughFieldId].fruitType
    -- All grass first (immediate tasks, so in this order), then the plots.
    for _, fieldId in ipairs(TheContractorShowSite.getFieldIds(plan)) do
        TCFieldPreparation.putDownGrass(g_fieldManager:getFieldById(fieldId))
    end
    for _, plot in ipairs(plan.plots or {}) do
        local corners = TCShowSite.getCorners(TCShowSite.plotRect(plot))
        TCFieldPreparation.putDownStubble(ploughField, ploughCrop, TCFieldPreparation.makeArea(corners))
    end
    site.dressed = true
    TCLog.info("TheContractor: show site dressed (%s, showground field %d, plots on field %d)", plan.mode,
        plan.showFieldId, plan.ploughFieldId)
    local stubble = TCFieldPreparation.getStubbleCrop(ploughCrop)
    return string.format("Show site dressed: the site to grass, the plots to %s stubble (field %d was %s). 'tcDebug showSite restore' puts it back.",
        stubble ~= nil and stubble.name or "?", plan.ploughFieldId, ploughCrop)
end

-- Every field back to its snapshot. Returns the text to print.
function TheContractorShowSite:restore()
    local site = self.site
    if site == nil or not site.dressed then
        return "The show site isn't dressed: nothing to put back."
    end
    local restored = {}
    for fieldId, snapshot in pairs(site.snapshots or {}) do
        local field = g_fieldManager:getFieldById(fieldId)
        if field ~= nil and TCFieldPreparation.restoreField(field, snapshot) then
            table.insert(restored, string.format("field %d to %s", fieldId, snapshot.fruitType))
        end
    end
    table.sort(restored)
    site.dressed = false
    site.snapshots = nil
    TCLog.info("TheContractor: show site put back: %s", table.concat(restored, ", "))
    return "Show site put back: " .. (#restored > 0 and table.concat(restored, ", ") or "nothing") .. "."
end

-- The plan dropped (put back first if it's dressed). Returns the text.
function TheContractorShowSite:clear()
    if self.site == nil then
        return "There's no show site."
    end
    local text = "Show site cleared."
    if self.site.dressed then
        text = self:restore() .. " " .. text
    end
    self.site = nil
    self.debugVisible = false
    self.debugRects = nil
    return text
end

-- 182, server: the ground under the laid-out showground's pens and trailer
-- lines bare and trodden (TCShowScene.getPenGround), so no grass comes up
-- through the pens' straw or the lines' gravel. Only on a dressed site,
-- whose snapshot puts it back with the rest. Returns how many areas were
-- painted.
function TheContractorShowSite:paintPenGround(scene)
    local site = self.site
    if site == nil or not site.dressed then
        return 0
    end
    local field = g_fieldManager:getFieldById(site.plan.showFieldId)
    local painted = 0
    for _, corners in ipairs(TCShowScene.getPenGround(scene)) do
        if TCFieldPreparation.paintTrodden(field, TCFieldPreparation.makeArea(corners)) then
            painted = painted + 1
        end
    end
    return painted
end

-- Debug lines -----------------------------------------------------------------------------------

local function drawLoop(points, r, g, b)
    for i = 1, #points do
        local a, c = points[i], points[i % #points + 1]
        local ay = getTerrainHeightAtWorldPos(g_terrainNode, a.x, 0, a.z) + 0.3
        local cy = getTerrainHeightAtWorldPos(g_terrainNode, c.x, 0, c.z) + 0.3
        drawDebugLine(a.x, ay, a.z, r, g, b, c.x, cy, c.z, r, g, b)
    end
end

-- Every frame on a machine with a client: the plan this session made.
function TheContractorShowSite:draw()
    if not self.debugVisible or drawDebugLine == nil then
        return
    end
    for _, rect in ipairs(self.debugRects or {}) do
        if rect then
            drawLoop(TCShowSite.getCorners(rect), 0.2, 0.8, 1)
        end
    end
    local site = self.site
    if site == nil then
        return
    end
    local plan = site.plan
    drawLoop(TCShowSite.getCorners(plan.showRect), 0.2, 1, 0.2)
    drawLoop(TCShowSite.getCorners(plan.ploughRect), 1, 1, 0.2)
    for _, plot in ipairs(plan.plots) do
        drawLoop(TCShowSite.getCorners(TCShowSite.plotRect(plot)), 1, 1, 1)
    end
    if plan.line ~= nil then
        local x, z = plan.line.x, plan.line.z
        local dx, dz = -plan.line.nz * 200, plan.line.nx * 200
        drawLoop({ { x = x - dx, z = z - dz }, { x = x + dx, z = z + dz } }, 1, 1, 0.2)
    end
    local entrance = plan.entrance
    if entrance ~= nil then
        local y = getTerrainHeightAtWorldPos(g_terrainNode, entrance.x, 0, entrance.z)
        drawDebugLine(entrance.x, y, entrance.z, 1, 1, 0, entrance.x, y + 6, entrance.z, 1, 1, 0)
    end
end

-- Console text ----------------------------------------------------------------------------------

local PROBLEM_WORDS = {
    [TCShowSite.PROBLEM.NO_SHOWGROUND] = "no room for the showground",
    [TCShowSite.PROBLEM.TOO_FEW_PLOTS] = "too few plots",
    [TCShowSite.PROBLEM.TOO_STEEP] = "too steep",
    [TCShowSite.PROBLEM.NO_ROAD] = "no road near",
}

local SKIP_WORDS = {
    [TheContractorShowSite.SKIP.TOO_SMALL] = string.format("under %d ha", TheContractorShowSite.MIN_AREA_HA),
    [TheContractorShowSite.SKIP.NO_OUTLINE] = "no outline to measure",
}

local function describeRectSizes(candidate)
    local sizes = {}
    for _, size in ipairs(candidate.rectSizes or {}) do
        table.insert(sizes, size and string.format("%.0f x %.0f", size.length, size.width) or "none")
    end
    return #sizes > 0 and table.concat(sizes, " + ") .. " m" or "?"
end

function TheContractorShowSite.describeCandidate(candidate)
    local problems = {}
    for _, problem in ipairs(candidate.problems or {}) do
        table.insert(problems, PROBLEM_WORDS[problem] or problem)
    end
    local fields = candidate.mode == TCShowSite.MODE.SINGLE and string.format("field %s", TCFieldIds.getName(candidate.fieldIds[1])) or
        string.format("fields %s (showground) + %s (plots)%s", TCFieldIds.getName(candidate.fieldIds[1]),
            TCFieldIds.getName(candidate.fieldIds[2]),
            candidate.gap ~= nil and string.format(", %.0f m apart", candidate.gap) or "")
    local showground = candidate.showgroundSlope ~= nil and string.format("%ssteepest %.1f%% (average %.1f%%, rise %.1f m)",
        candidate.compact and "smaller, " or "", candidate.showgroundSlope, candidate.showgroundAverage or 0,
        candidate.showgroundRise or 0) or "none"
    local road = candidate.entranceDistance ~= nil and string.format("%.0f m away", candidate.entranceDistance) or "none"
    if candidate.ploughRoad ~= nil then
        road = road .. string.format(" (the plots' field %s)",
            candidate.ploughRoad and string.format("%.0f m away", candidate.ploughRoad) or "none")
    end
    return string.format("  %s: %.2f ha, clear rectangle %s, %d plot(s)%s%s, showground %s, road %s - %s", fields,
        candidate.areaHa, describeRectSizes(candidate), candidate.plotCount or 0,
        candidate.isBlock and " in a block" or "",
        candidate.plotSlope ~= nil and string.format(" steepest %.1f%% (average %.1f%%, rise %.1f m)", candidate.plotSlope,
            candidate.plotAverage or 0, candidate.plotRise or 0) or "",
        showground, road,
        #problems == 0 and "can hold the show" or table.concat(problems, ", "))
end

function TheContractorShowSite:getListText()
    local lines = {}
    if self.site ~= nil then
        table.insert(lines, self:describe())
        table.insert(lines, "")
    end
    local started = getTimeSec()
    local ranked, fieldCount = self:getCandidates()
    local R = TCShowSite.RULES
    table.insert(lines, string.format(
        "Show site candidates (a farmer's field, no live job, no vine or orchard; a showground %d x %d m and %d-%d plots of %d m, one field before a pair), best first:",
        R.showgroundLength, R.showgroundWidth, R.fewestPlots, R.maxPlots, R.plotSize))
    for i = 1, math.min(#ranked, TheContractorShowSite.TOP_CANDIDATES) do
        table.insert(lines, TheContractorShowSite.describeCandidate(ranked[i]))
    end
    local qualifying = 0
    for _, candidate in ipairs(ranked) do
        if #candidate.problems == 0 then
            qualifying = qualifying + 1
        end
    end
    table.insert(lines, string.format("%d of %d candidates can hold the show (%d fields tried), checked in %.0f ms.",
        qualifying, #ranked, fieldCount, (getTimeSec() - started) * 1000))
    return table.concat(lines, "\n")
end

-- The near misses the no-site report lists.
TheContractorShowSite.REPORT_NEAREST = 8
-- The field numbers listed for each reason a field wasn't tried.
TheContractorShowSite.REPORT_IDS = 15

-- What a site needs, in metres (pure, from the rules): a row of the fewest
-- plots, and the clear rectangle one field needs either way round (the
-- plots' row along the field past the showground, or across it). The
-- showground's always at an end of the rectangle's long side, so a row
-- across needs it at least as long as it's wide. 198: shortRow, the
-- fewestPlots' row (a short match's).
function TheContractorShowSite.getNeeds(rules)
    rules = rules or TCShowSite.RULES
    local row = rules.minPlots * rules.plotSize + (rules.minPlots - 1) * rules.plotGap
    local head = rules.showgroundLength + rules.divide
    local acrossWidth = math.max(rules.showgroundWidth, row)
    -- 197: the fewest plots as a block of two rows.
    local perRow = math.ceil(rules.minPlots / 2)
    local blockAlong = perRow * rules.plotSize + (perRow - 1) * rules.plotGap
    local blockAcross = 2 * rules.plotSize + rules.rowGap
    local blockLong, blockShort = math.max(blockAlong, blockAcross), math.min(blockAlong, blockAcross)
    local shortRow = rules.fewestPlots * rules.plotSize + (rules.fewestPlots - 1) * rules.plotGap
    return {
        row = row,
        shortRow = { length = shortRow, width = rules.plotSize },
        single = {
            { length = head + row, width = math.max(rules.showgroundWidth, rules.plotSize) },
            { length = math.max(head + rules.plotSize, acrossWidth), width = acrossWidth },
        },
        singleBlock = { length = head + blockShort, width = math.max(rules.showgroundWidth, blockLong) },
        showground = { length = rules.showgroundLength, width = rules.showgroundWidth },
        plots = { length = row, width = rules.plotSize },
        block = { length = blockLong, width = blockShort },
    }
end

-- Server: why no site qualifies, as data: { fieldCount, tried, pairCount
-- (fields side by side; each is two candidates, either way round),
-- apartCount (198: candidates on two fields further apart),
-- candidateCount, qualifying, skipped = { [reason] = { ids } } with reasonOrder (most
-- first), problemCounts = { [PROBLEM] = n } (each candidate once per
-- problem), nearest = the candidates with the fewest problems, the biggest
-- clear rectangle first }.
function TheContractorShowSite:getNoSiteAnalysis()
    local ranked, tried, skippedList, pairCounts = self:getCandidates()
    local analysis = { fieldCount = tried + #skippedList, tried = tried, pairCount = pairCounts.near,
        apartCount = pairCounts.apart,
        candidateCount = #ranked, qualifying = 0,
        skipped = {}, reasonOrder = {}, problemCounts = {}, nearest = {} }
    for _, skip in ipairs(skippedList) do
        if analysis.skipped[skip.reason] == nil then
            analysis.skipped[skip.reason] = {}
            table.insert(analysis.reasonOrder, skip.reason)
        end
        table.insert(analysis.skipped[skip.reason], skip.id)
    end
    table.sort(analysis.reasonOrder, function(a, b)
        if #analysis.skipped[a] ~= #analysis.skipped[b] then
            return #analysis.skipped[a] > #analysis.skipped[b]
        end
        return a < b
    end)
    for _, ids in pairs(analysis.skipped) do
        table.sort(ids)
    end
    local function rectArea(candidate)
        local area = 0
        for _, size in ipairs(candidate.rectSizes or {}) do
            area = area + (size and size.length * size.width or 0)
        end
        return area
    end
    local misses = {}
    for _, candidate in ipairs(ranked) do
        if #candidate.problems == 0 then
            analysis.qualifying = analysis.qualifying + 1
        end
        for _, problem in ipairs(candidate.problems) do
            analysis.problemCounts[problem] = (analysis.problemCounts[problem] or 0) + 1
        end
        table.insert(misses, candidate)
    end
    table.sort(misses, function(a, b)
        if #a.problems ~= #b.problems then
            return #a.problems < #b.problems
        end
        local aArea, bArea = rectArea(a), rectArea(b)
        if math.abs(aArea - bArea) > 0.01 then
            return aArea > bArea
        end
        return (a.fieldIds[1] or 0) < (b.fieldIds[1] or 0)
    end)
    for i = 1, math.min(#misses, TheContractorShowSite.REPORT_NEAREST) do
        analysis.nearest[i] = misses[i]
    end
    return analysis
end

-- Server: the console's report on why no site qualifies.
function TheContractorShowSite:getNoSiteReport()
    local analysis = self:getNoSiteAnalysis()
    local R, needs = TCShowSite.RULES, TheContractorShowSite.getNeeds()
    local lines = {
        "Why:",
        string.format("  Needs: a field nobody's farm owns, held by a farmer, no live job, no vine or orchard, at least %d ha.",
            TheContractorShowSite.MIN_AREA_HA),
        string.format("  One field: a clear rectangle (%d m in from its edge, tried every %d deg) of %.0f x %.0f m or %.0f x %.0f m (a %d x %d m showground, a %d m divide, %d plots of %d m, %d m apart, in a row).",
            TCShowSite.RECT_LAYOUT.inset, TCShowSite.RECT_LAYOUT.angleStepDeg,
            needs.single[1].length, needs.single[1].width, needs.single[2].length, needs.single[2].width,
            R.showgroundLength, R.showgroundWidth, R.divide, R.minPlots, R.plotSize, R.plotGap),
        string.format("  Or with the plots in a block of two rows %d m apart: %.0f x %.0f m.", R.rowGap,
            needs.singleBlock.length, needs.singleBlock.width),
        string.format("  Two fields (side by side, within %d m, first; else the nearest): %.0f x %.0f m on one, %.0f x %.0f m (a row) or %.0f x %.0f m (a block) on the other.",
            R.nearPairGap, needs.showground.length, needs.showground.width, needs.plots.length, needs.plots.width,
            needs.block.length, needs.block.width),
        string.format("  At a pinch, %d plots in a row (%.0f x %.0f m), only where no site takes %d.", R.fewestPlots,
            needs.shortRow.length, needs.shortRow.width, R.minPlots),
        string.format("  Plots at most %d%% steep, the showground %d%%, a road within %d m of the showground's field (and of the plots' field, apart from it).",
            R.maxPlotSlopePercent, R.maxShowgroundSlopePercent, R.entranceReach),
        string.format("Fields on the map: %d. Not tried: %d. Tried: %d (and %d pair(s) of them side by side, each tried both ways round, and %d pairing(s) further apart).",
            analysis.fieldCount, analysis.fieldCount - analysis.tried, analysis.tried, analysis.pairCount,
            analysis.apartCount),
    }
    for _, reason in ipairs(analysis.reasonOrder) do
        local ids = analysis.skipped[reason]
        local shown = {}
        for i = 1, math.min(#ids, TheContractorShowSite.REPORT_IDS) do
            shown[i] = tostring(ids[i])
        end
        table.insert(lines, string.format("  %s: %d (%s%s)", SKIP_WORDS[reason] or reason, #ids,
            table.concat(shown, ", "), #ids > #shown and ", ..." or ""))
    end
    if analysis.tried > 0 then
        local counts = {}
        for _, problem in ipairs({ TCShowSite.PROBLEM.NO_SHOWGROUND, TCShowSite.PROBLEM.TOO_FEW_PLOTS,
                TCShowSite.PROBLEM.TOO_STEEP, TCShowSite.PROBLEM.NO_ROAD }) do
            table.insert(counts, string.format("%s %d", PROBLEM_WORDS[problem], analysis.problemCounts[problem] or 0))
        end
        table.insert(lines, string.format("Of the %d candidate(s) (fields and pairs), %d qualify. Problems: %s.",
            analysis.candidateCount, analysis.qualifying, table.concat(counts, ", ")))
        table.insert(lines, "Nearest misses (fewest problems, then the biggest clear rectangle):")
        for _, candidate in ipairs(analysis.nearest) do
            table.insert(lines, TheContractorShowSite.describeCandidate(candidate))
        end
    end
    return table.concat(lines, "\n")
end

function TheContractorShowSite:describe()
    local site = self.site
    if site == nil then
        return "There's no show site. 'tcDebug showSite <fieldId> [fieldId]' plans one."
    end
    local plan = site.plan
    local lines = {
        string.format("Show site (%s): showground on field %s, %d plot(s) on field %s, %s.", plan.mode,
            TCFieldIds.getName(plan.showFieldId), #plan.plots, TCFieldIds.getName(plan.ploughFieldId), site.dressed and "dressed" or "not dressed"),
        string.format("  Showground %.0f x %.0f m; ploughing ground %.0f x %.0f m; entrance %s.",
            plan.showRect.halfU * 2, plan.showRect.halfV * 2, plan.ploughRect.halfU * 2, plan.ploughRect.halfV * 2,
            plan.entrance ~= nil and string.format("at %.0f, %.0f", plan.entrance.x, plan.entrance.z) or "none"),
    }
    for i, plot in ipairs(plan.plots) do
        table.insert(lines, string.format("  plot %d at %.0f, %.0f", i, plot.cx, plot.cz))
    end
    return table.concat(lines, "\n")
end

-- tcDebug showSite <fieldId> [fieldId]: plans and draws one. Returns the text.
function TheContractorShowSite:consolePlan(fieldId, ploughFieldId)
    if self.site ~= nil and self.site.dressed then
        return "The show site's dressed: 'tcDebug showSite restore' first."
    end
    local candidate, reason = self:planOn(fieldId, ploughFieldId)
    if candidate == nil then
        return reason
    end
    candidate = TCShowSite.rankCandidates({ candidate })[1]
    self.debugRects = candidate.rects
    self.debugVisible = true
    if candidate.plan == nil then
        return "No show site fits:\n" .. TheContractorShowSite.describeCandidate(candidate) ..
            "\nEach field's clear rectangle is drawn blue (this machine)."
    end
    self.site = { plan = candidate.plan, dressed = false }
    return table.concat({
        self:describe(),
        TheContractorShowSite.describeCandidate(candidate),
        "Showground green, ploughing ground and the dividing line yellow, plots white, the entrance a yellow post, each field's clear rectangle blue (this machine). 'tcDebug showSite dress' dresses it.",
    }, "\n")
end

-- Persistence -----------------------------------------------------------------------------------

local RECT_KEYS = { "cx", "cz", "angle", "halfU", "halfV" }

local function saveRect(xmlFile, key, rect)
    for _, name in ipairs(RECT_KEYS) do
        setXMLFloat(xmlFile, key .. "#" .. name, rect[name])
    end
end

local function loadRect(xmlFile, key)
    local rect = {}
    for _, name in ipairs(RECT_KEYS) do
        rect[name] = getXMLFloat(xmlFile, key .. "#" .. name)
        if rect[name] == nil then
            return nil
        end
    end
    return rect
end

function TheContractorShowSite:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() or self.site == nil then
        return
    end
    local key = TheContractor.SaveKey .. ".showSite"
    local site, plan = self.site, self.site.plan
    setXMLString(xmlFile, key .. "#mode", plan.mode)
    setXMLInt(xmlFile, key .. "#showFieldId", plan.showFieldId)
    setXMLInt(xmlFile, key .. "#ploughFieldId", plan.ploughFieldId)
    setXMLBool(xmlFile, key .. "#dressed", site.dressed == true)
    saveRect(xmlFile, key .. ".showRect", plan.showRect)
    saveRect(xmlFile, key .. ".ploughRect", plan.ploughRect)
    if plan.line ~= nil then
        for _, name in ipairs({ "x", "z", "nx", "nz" }) do
            setXMLFloat(xmlFile, key .. ".line#" .. name, plan.line[name])
        end
    end
    if plan.entrance ~= nil then
        setXMLFloat(xmlFile, key .. ".entrance#x", plan.entrance.x)
        setXMLFloat(xmlFile, key .. ".entrance#z", plan.entrance.z)
        setXMLFloat(xmlFile, key .. ".entrance#distance", plan.entrance.distance or 0)
        if plan.entrance.edgeX ~= nil then
            setXMLFloat(xmlFile, key .. ".entrance#edgeX", plan.entrance.edgeX)
            setXMLFloat(xmlFile, key .. ".entrance#edgeZ", plan.entrance.edgeZ)
        end
    end
    for i, plot in ipairs(plan.plots) do
        local plotKey = string.format("%s.plot(%d)", key, i - 1)
        for _, name in ipairs({ "cx", "cz", "angle", "half" }) do
            setXMLFloat(xmlFile, plotKey .. "#" .. name, plot[name])
        end
        if plot.row ~= nil then
            setXMLInt(xmlFile, plotKey .. "#row", plot.row)
        end
    end
    local index = 0
    for fieldId, snapshot in pairs(site.snapshots or {}) do
        local snapshotKey = string.format("%s.snapshot(%d)", key, index)
        setXMLInt(xmlFile, snapshotKey .. "#fieldId", fieldId)
        TCFieldPreparation.saveSnapshot(xmlFile, snapshotKey, snapshot)
        index = index + 1
    end
end

function TheContractorShowSite:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local key = TheContractor.SaveKey .. ".showSite"
    local mode = getXMLString(xmlFile, key .. "#mode")
    if mode == nil then
        return
    end
    local plan = {
        mode = mode,
        showFieldId = getXMLInt(xmlFile, key .. "#showFieldId"),
        ploughFieldId = getXMLInt(xmlFile, key .. "#ploughFieldId"),
        showRect = loadRect(xmlFile, key .. ".showRect"),
        ploughRect = loadRect(xmlFile, key .. ".ploughRect"),
        plots = {},
    }
    if hasXMLProperty(xmlFile, key .. ".line") then
        plan.line = {}
        for _, name in ipairs({ "x", "z", "nx", "nz" }) do
            plan.line[name] = getXMLFloat(xmlFile, key .. ".line#" .. name) or 0
        end
    end
    local entranceX = getXMLFloat(xmlFile, key .. ".entrance#x")
    if entranceX ~= nil then
        -- The edge point: nil from a save before it was kept.
        plan.entrance = { x = entranceX, z = getXMLFloat(xmlFile, key .. ".entrance#z"),
            edgeX = getXMLFloat(xmlFile, key .. ".entrance#edgeX"),
            edgeZ = getXMLFloat(xmlFile, key .. ".entrance#edgeZ"),
            distance = getXMLFloat(xmlFile, key .. ".entrance#distance") or 0 }
    end
    local i = 0
    while hasXMLProperty(xmlFile, string.format("%s.plot(%d)", key, i)) do
        local plotKey = string.format("%s.plot(%d)", key, i)
        local plot = {}
        for _, name in ipairs({ "cx", "cz", "angle", "half" }) do
            plot[name] = getXMLFloat(xmlFile, plotKey .. "#" .. name) or 0
        end
        -- 197: which of a block's rows (nil from before: a row).
        plot.row = getXMLInt(xmlFile, plotKey .. "#row")
        table.insert(plan.plots, plot)
        i = i + 1
    end
    local snapshots = {}
    i = 0
    while hasXMLProperty(xmlFile, string.format("%s.snapshot(%d)", key, i)) do
        local snapshotKey = string.format("%s.snapshot(%d)", key, i)
        local fieldId = getXMLInt(xmlFile, snapshotKey .. "#fieldId")
        local snapshot = TCFieldPreparation.loadSnapshot(xmlFile, snapshotKey)
        if fieldId ~= nil and snapshot ~= nil then
            snapshots[fieldId] = snapshot
        end
        i = i + 1
    end
    if plan.showFieldId == nil or plan.ploughFieldId == nil or plan.showRect == nil or plan.ploughRect == nil or
            (plan.mode == TCShowSite.MODE.SINGLE and plan.line == nil) then
        TCLog.xmlWarning(xmlFile, "TheContractor: skipping the show site")
        return
    end
    self.site = { plan = plan, dressed = getXMLBool(xmlFile, key .. "#dressed") == true, snapshots = snapshots }
end

-- Nothing of ours goes to clients: the ground's the engine's to sync.
function TheContractorShowSite:writeInitialClientState(streamId, connection)
end

function TheContractorShowSite:readInitialClientState(streamId, connection)
end

-- Console ---------------------------------------------------------------------------------------

function TheContractorShowSite.registerConsoleCommands()
    TCConsole.register("debug", "showSite", {
        args = "[fieldId [fieldId]|dress|restore|clear]",
        description = "Show site spike: the best fields (or pairs) for the show, or plan one on a field or two, dress it, put it back or drop it",
        hints = { fieldId = "a field's number (tcDebug showSite lists those that could hold the show)" },
        run = function(_, args)
            local showSite = g_currentMission.TheContractor.ShowSite
            if args[1] == nil then
                return showSite:getListText()
            end
            if isShowsSite() then
                return "The show has the site: 'tcShow cancel' first."
            end
            local action = string.lower(args[1])
            if action == "dress" or action == "restore" or action == "clear" then
                if args[2] ~= nil then
                    return false
                end
                if action == "dress" then
                    return showSite:dress()
                elseif action == "restore" then
                    return showSite:restore()
                end
                return showSite:clear()
            end
            local fieldId = TCFieldIds.parse(args[1])
            local ploughFieldId = args[2] ~= nil and TCFieldIds.parse(args[2]) or nil
            if fieldId == nil or (args[2] ~= nil and ploughFieldId == nil) or args[3] ~= nil then
                return false
            end
            return showSite:consolePlan(math.floor(fieldId), ploughFieldId ~= nil and math.floor(ploughFieldId) or nil)
        end,
    })
end
