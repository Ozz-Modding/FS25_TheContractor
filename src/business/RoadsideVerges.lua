-- 222: roadside verge cutting. On the first day of every May and October
-- the local official (110) offers the council's verge cutting to every
-- company: a set of verge segments within AREA_RADIUS of one point, a total
-- rolled from MIN_TARGET to MAX_TOTAL of road (down to MIN_TOTAL if no
-- point has the total near it). One offer, a copy in each company's inbox
-- (each an ordinary offered job of type roadsideVerge, the copies sharing
-- verge.offerId); the first to accept takes it and the others' copies go
-- (onJobAccepted). Paid RATE_PER_METRE of road, at least MIN_PAY, and
-- TRAVEL_RATE_PER_METRE of the driving between its segments, due by the
-- month's end, player only, never quoted (fixedPrice).
--
-- Where: TCVergeScan's walk of the roads (222's spike), counting grass only
-- (TheContractorJobGeneration.isGrass) ready to cut, on land nobody owns or
-- no farmland at all (vanilla never lets contract work on not-buyable land,
-- and a player farm's verge isn't the council's). A segment is a road
-- piece's run of such verge, either side, a lane of a road only once
-- (TCVergeScan.markLaneDuplicates), MIN_SEGMENT at least. Road pieces aren't
-- joined: a job is a total, and the map's lines show every segment.
--
-- Obstacles: a verge is offered only where a mower can get at it from the
-- road. At each sample, OBSTACLE_SLICES rays go out across its verge
-- (clearBand): something LINE_SLICES of them hit runs along the road (a
-- wall, fence or hedge with a collision), and the verge stops
-- LINE_CLEARANCE short of it, or isn't one if too little's left. Things
-- standing on their own (a tree, a post, a sign), found by a box over the
-- verge, are mown round, up to MAX_OBSTACLES a sample; more and the side's
-- left out there. Then at the offer each row of cells (CELL_ALONG of one
-- side) with something standing in it, from the road out, is left out
-- (CELL_BLOCKED), so a tree costs only the grass round it, never the
-- section. A hedge with no collision (most maps' are meshes only), which
-- the engine's rays never see, is TCHedges': a ray reaching it hits it, and
-- a row it reaches into is left out, as for anything else. Water is no
-- obstacle to the engine's rays or box, and a map's grass can be painted on
-- under it, so it's looked for on its own (look.getWaterOffset): the verge
-- stops WATER_CLEARANCE short of it, or isn't one, and a gap with water
-- across it always ends a segment (the line would run through it).
--
-- What's done: each segment is split into sections of SECTION_SAMPLES of
-- the scan's samples (10 m), short so a tree or a post across one stretch
-- leaves only that bit uncut. At the offer the server lays cells over
-- each section's verge (CELL_ALONG by CELL_ACROSS) and keeps those with
-- grass ready to cut; a cell's done (for good) once it isn't any more, as
-- after a mower's been over it. Measuring a verge is rough (its edges, a
-- post, a bend), so a section's done at SECTION_DONE_SHARE of its cells
-- (green on the map), and the job at JOB_DONE_SHARE of its sections, scaled
-- by the fieldWorkDone setting as a field's share is (getJobDoneShare: the
-- default 98% gives 95%). The cells are
-- the server's (saved as a string per section); clients hold each section's
-- points and bands (for the map's lines and TCFieldAccess, which every
-- machine checks) and whether it's done (TCVergeSectionEvent).
--
-- Working it: TCFieldAccess lets the job's farm mow (MOWER) on the
-- sections' verge, out to its band's outer edge, nowhere else. The job's
-- named field (the nearest to the area's middle) only says where it is
-- (offField): never worked, protected, masked or circled for it.
--
-- Once it's done (onJobCompleted) the cuttings are tidied away: any grass
-- windrow, fresh or dry, from the road's middle to CLEAR_MARGIN past each
-- section's band, along each stretch and CLEAR_MARGIN past its ends.

TheContractorRoadsideVerges = {}
local TheContractorRoadsideVerges_mt = Class(TheContractorRoadsideVerges)

local RV = TheContractorRoadsideVerges

RV.JOB_TYPE = "roadsideVerge"
RV.MESSAGE_KIND = "roadsideVerge"
RV.NAMED_BODY_KEYS = { tc_verge_offerBody = true }

-- Calendar months (TCCalendar.getMonth) with an offer on their first day.
RV.OFFER_MONTHS = { [5] = true, [10] = true }

-- Metres of road. The total's rolled from MIN_TARGET to MAX_TOTAL; MIN_TOTAL
-- is the least an offer settles for where no point has the total near it.
RV.MIN_SEGMENT = 50
RV.MIN_TARGET = 1000
RV.MIN_TOTAL = 500
RV.MAX_TOTAL = 2000
RV.TOTAL_STEP = 50
-- How far from the area's middle a segment may be.
RV.AREA_RADIUS = 2000
-- Middles tried before giving up on an offer.
RV.CENTRE_TRIES = 10

RV.RATE_PER_METRE = 3
RV.MIN_PAY = 1500
-- Per metre of driving between the job's segments (getTravelMetres): about
-- half what mowing pays for the time.
RV.TRAVEL_RATE_PER_METRE = 0.25

-- The scan's samples a section spans (its points are one more), and the
-- fewest left over for a section of its own (else the last takes them).
-- A section is one side of the road; a side's run of verge shorter than
-- MIN_SIDE_SAMPLES isn't one. One sample: 10 m sections (a job saved with
-- longer ones keeps them, its points saved).
RV.SECTION_SAMPLES = 1
RV.MIN_LAST_SECTION_SAMPLES = 1
RV.MIN_SIDE_SAMPLES = 2

-- The share of a band's cells ready to cut for it to count, of a
-- section's cells cut for it to be done, and of the job's sections done
-- for it to be (at the fieldWorkDone setting's default).
RV.MIN_READY_SHARE = 0.75
-- How far from the road's middle a side's verge may start, and how wide it
-- may be from there, its edge nearest the road (metres): past that it's a
-- meadow beside the road, not its verge, more than a mower's pass.
RV.MAX_BAND_INNER = 8
RV.MAX_BAND_WIDTH = 2.5
RV.SECTION_DONE_SHARE = 0.7
RV.JOB_DONE_SHARE = 0.95

-- Metres between cells along the road and across the verge.
RV.CELL_ALONG = 2
RV.CELL_ACROSS = 0.5
-- Sections checked each time the job's progress is read (every 3 s): every
-- undone one within MOWER_REACH metres of a mower (vanilla's spec_mower),
-- and SECTIONS_PER_POLL more in turn.
RV.SECTIONS_PER_POLL = 30
RV.MOWER_REACH = 25
-- Metres past the band's outer edge, and past a section's ends, a mower's
-- work area still works.
RV.ACCESS_MARGIN = 1
-- Metres past a band's outer edge, and past a stretch's ends, the
-- cuttings are tidied away once the job's done (a mower throws its swath
-- a little wider than it cuts).
RV.CLEAR_MARGIN = 2
-- The map marker's circle (metres).
RV.SPOT_RADIUS = 20

-- A cell's state: grass to cut, cut, or nothing to do there.
RV.CELL_TARGET = "t"
RV.CELL_DONE = "d"
RV.CELL_NONE = "-"
-- Grass a mower can't reach for something standing on the verge.
RV.CELL_BLOCKED = "x"

-- Sides of the road, as TCVergeScan's (-1, 1), by save name.
RV.SIDE_NAMES = { [-1] = "a", [1] = "b" }

-- What stands on or beside a verge (see "Obstacles" in the header): what
-- a mower hits, OBSTACLE_FLOOR to OBSTACLE_TOP metres above the ground (a
-- kerb's below it, a tree's crown above).
RV.OBSTACLE_MASK = CollisionFlag ~= nil and (CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING +
    CollisionFlag.TREE) or 0
RV.OBSTACLE_FLOOR = 0.3
RV.OBSTACLE_TOP = 2
-- Rays out across the verge at each sample, OBSTACLE_SLICES of them
-- CELL_ALONG apart, at each of these heights above the ground.
RV.OBSTACLE_RAY_HEIGHTS = { 0.5, 1.2 }
RV.OBSTACLE_SLICES = 5
-- Something hit by this many of a sample's rays runs along the road (a
-- wall, a fence, a hedge): the verge stops LINE_CLEARANCE short of it.
RV.LINE_SLICES = 3
RV.LINE_CLEARANCE = 0.75
-- Water is looked for at most WATER_STEP metres apart across the verge, and
-- the verge stops WATER_CLEARANCE short of where it's found (more than a
-- step, as its edge can be up to a step nearer).
RV.WATER_STEP = 1
RV.WATER_CLEARANCE = 1.5
-- Things standing on their own on a sample's verge (a tree, a post) that
-- a mower can go round; more and it's left out.
RV.MAX_OBSTACLES = 2
-- Metres along the road either side of a row of cells that something
-- standing there takes the row out (the mower lifted round it), and past
-- the row's outer edge it's looked for.
RV.OBSTACLE_ALONG_MARGIN = 1
RV.OBSTACLE_OUTER_MARGIN = 0.25

function RV.new()
    local self = setmetatable({}, TheContractorRoadsideVerges_mt)
    self.nextOfferId = 1
    -- The period index (TCCalendar.getPeriodIndex) last offered in, and
    -- where (the area's middle), kept away from next time.
    self.lastPeriodIndex = nil
    self.lastCentre = nil
    return self
end

function RV:register(inbox)
    inbox:registerMessageKind(RV.MESSAGE_KIND, {
        category = "job",
        endsWithJob = true,
        getArgs = function(message)
            return TheContractorInbox.getCustomerNamedArgs(message, RV.NAMED_BODY_KEYS)
        end,
    })
end

-- Pure ------------------------------------------------------------------------------

local function round(value, places)
    local factor = 10 ^ places
    return math.floor(value * factor + 0.5) / factor
end

function RV.isOfferMonth(month)
    return RV.OFFER_MONTHS[month] == true
end

-- The price for so many metres of road, and travelMetres between its
-- segments (getTravelMetres), before TCEconomyScale.
function RV.getPrice(metres, payMultiplier, travelMetres)
    return math.floor((math.max(RV.MIN_PAY, RV.RATE_PER_METRE * metres) + RV.TRAVEL_RATE_PER_METRE * (travelMetres or 0)) *
        (payMultiplier or 1))
end

-- The metres of driving between a job's segments, straight line, on a
-- route from the first (the nearest the area's middle) along each in turn
-- to the nearest end of the next not yet on it, which is then driven to
-- its other end. Pure: the segments' points.
function RV.getTravelMetres(segments)
    if #segments < 2 then
        return 0
    end
    local function distance(a, b)
        return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
    end
    local visited = { [1] = true }
    local at = segments[1].points[#segments[1].points]
    local travel = 0
    for _ = 2, #segments do
        local best, bestDistance, bestFirst = nil, math.huge, true
        for index, segment in ipairs(segments) do
            if not visited[index] and #segment.points > 0 then
                local toFirst = distance(at, segment.points[1])
                local toLast = distance(at, segment.points[#segment.points])
                if toFirst < bestDistance then
                    best, bestDistance, bestFirst = index, toFirst, true
                end
                if toLast < bestDistance then
                    best, bestDistance, bestFirst = index, toLast, false
                end
            end
        end
        if best == nil then
            break
        end
        visited[best] = true
        travel = travel + bestDistance
        local points = segments[best].points
        at = bestFirst and points[#points] or points[1]
    end
    return travel
end

-- Whether a scanned band (TCVergeScan.profileSide's) is the council's to
-- cut: on no farmland or unowned land, and mostly ready to cut.
function RV.isEligibleBand(band)
    if band == nil or (band.count or 0) == 0 then
        return false
    end
    if band.land ~= TCVergeScan.LAND_NONE and band.land ~= TCVergeScan.LAND_UNOWNED then
        return false
    end
    return band.cuttable / band.count >= RV.MIN_READY_SHARE
end

-- The offset a wall, fence or hedge stands at, from a sample's rays' first
-- hits (offsets, one per ray that hit): the LINE_SLICES-th nearest, so
-- something nearer hit by fewer rays stands on its own. Nil if fewer rays
-- hit anything.
function RV.getLineOffset(offsets)
    if #offsets < RV.LINE_SLICES then
        return nil
    end
    local sorted = {}
    for i, offset in ipairs(offsets) do
        sorted[i] = offset
    end
    table.sort(sorted)
    return sorted[RV.LINE_SLICES]
end

-- Where a hedge (TCHedges': { x, z, radius }) is from a road's middle at
-- (x, z) going (dirX, dirZ): how far along, and how far out on `side`
-- (negative: the other side).
local function getHedgePlace(hedge, x, z, dirX, dirZ, side)
    local dx, dz = hedge.x - x, hedge.z - z
    return dx * dirX + dz * dirZ, (dz * dirX - dx * dirZ) * side
end

-- The hedges' hits on a sample's rays (castRays' slices, `from` to `to`
-- out on `side`): { [slice] = { offset, node, hedge = true } }, each the
-- nearest hedge reaching along to that slice (its radius), at its middle's
-- offset less TCHedges.HALF_WIDTH.
function RV.getHedgeHits(sample, side, from, to, hedges)
    local hits = {}
    for _, hedge in ipairs(hedges) do
        local along, across = getHedgePlace(hedge, sample.x, sample.z, sample.dirX, sample.dirZ, side)
        local offset = math.max(from, across - TCHedges.HALF_WIDTH)
        if across > 0 and offset <= to then
            for k = 1, RV.OBSTACLE_SLICES do
                local sliceAlong = (k - (RV.OBSTACLE_SLICES + 1) * 0.5) * RV.CELL_ALONG
                if math.abs(along - sliceAlong) <= hedge.radius and (hits[k] == nil or offset < hits[k].offset) then
                    hits[k] = { offset = offset, node = hedge.node or hedge, hedge = true }
                end
            end
        end
    end
    return hits
end

-- Whether a hedge reaches into a row of cells (isRowBlocked's).
function RV.isRowHedged(x, z, dirX, dirZ, side, from, to, hedges)
    local halfAlong = RV.CELL_ALONG * 0.5 + RV.OBSTACLE_ALONG_MARGIN
    for _, hedge in ipairs(hedges) do
        local along, across = getHedgePlace(hedge, x, z, dirX, dirZ, side)
        if math.abs(along) <= halfAlong + hedge.radius and across + TCHedges.HALF_WIDTH >= from and
                across - TCHedges.HALF_WIDTH <= to then
            return true
        end
    end
    return false
end

-- A side's band at a sample, inner to outer, with what stands there
-- (look: RV.look's getWaterOffset, castRays and countObjects): its outer
-- edge brought in WATER_CLEARANCE short of water and LINE_CLEARANCE short of
-- a wall, fence or hedge, or nil if that leaves under
-- TCVergeScan.MIN_BAND_WIDTH or more than MAX_OBSTACLES things stand on it.
-- Returns the outer edge (or nil) and why: "trimmed", "water", "line",
-- "objects" or nil (nothing in the way).
function RV.clearBand(sample, side, inner, outer, look)
    local from = TCVergeScan.START_OFFSET
    local water = look.getWaterOffset(sample, side, from, outer + RV.WATER_CLEARANCE)
    local isTrimmed = water ~= nil and water - RV.WATER_CLEARANCE < outer
    if isTrimmed then
        outer = water - RV.WATER_CLEARANCE
        if outer - inner < TCVergeScan.MIN_BAND_WIDTH then
            return nil, "water"
        end
    end
    local hits = look.castRays(sample, side, from, outer + RV.LINE_CLEARANCE)
    local offsets = {}
    for _, hit in ipairs(hits) do
        table.insert(offsets, hit.offset)
    end
    local line = RV.getLineOffset(offsets)
    local ignore = {}
    if line ~= nil then
        outer = math.min(outer, line - RV.LINE_CLEARANCE)
        for _, hit in ipairs(hits) do
            if hit.offset >= line then
                ignore[hit.node] = true
            end
        end
    end
    if outer - inner < TCVergeScan.MIN_BAND_WIDTH then
        return nil, "line"
    end
    if look.countObjects(sample, side, from, outer + RV.OBSTACLE_OUTER_MARGIN, ignore) > RV.MAX_OBSTACLES then
        return nil, "objects"
    end
    return outer, (isTrimmed or line ~= nil) and "trimmed" or nil
end

-- Whether water lies across the verge at the gap points ending `points` (a
-- segment's so far), on a side with a band both before the gap and after it
-- (`bands`): the verge there takes its neighbours' bands, so it would run
-- through the water.
function RV.isGapWet(points, bands, look)
    local last = #points
    while last > 0 and points[last].bands == nil do
        last = last - 1
    end
    if last == 0 then
        return false
    end
    for _, side in ipairs(TCVergeScan.SIDES) do
        local before, after = points[last].bands[side], bands[side]
        if before ~= nil and after ~= nil then
            local to = math.max(before.outer, after.outer) + RV.WATER_CLEARANCE
            for i = last + 1, #points do
                if look.getWaterOffset(points[i], side, TCVergeScan.START_OFFSET, to) ~= nil then
                    return true
                end
            end
        end
    end
    return false
end

-- A sample's eligible bands, { [side] = { inner, outer } }, or nil. With
-- look (RV.look's), each is cleared of what stands there (clearBand), and
-- stats (if given) counts its reasons.
function RV.getSampleBands(sample, look, stats)
    if sample.bridge or sample.duplicate or sample.sides == nil then
        return nil
    end
    local bands = nil
    for _, side in ipairs(TCVergeScan.SIDES) do
        local profile = sample.sides[side]
        local band = profile ~= nil and profile.band or nil
        if RV.isEligibleBand(band) and band.inner <= RV.MAX_BAND_INNER then
            local outer = math.min(band.outer, band.inner + RV.MAX_BAND_WIDTH)
            local reason = nil
            if look ~= nil then
                outer, reason = RV.clearBand(sample, side, band.inner, outer, look)
            end
            if stats ~= nil and reason ~= nil then
                stats[reason] = (stats[reason] or 0) + 1
            end
            if outer ~= nil then
                bands = bands or {}
                bands[side] = { inner = round(band.inner, 1), outer = round(outer, 1) }
            end
        end
    end
    return bands
end

local function makePoint(sample, bands)
    return { x = round(sample.x, 2), z = round(sample.z, 2), dirX = round(sample.dirX, 4),
        dirZ = round(sample.dirZ, 4), bands = bands }
end

local function getLength(points)
    return math.max(0, #points - 1) * TCVergeScan.SAMPLE_STEP
end

-- Segments from scanned samples in road order: each a road piece's run of
-- samples with an eligible band on either side, a gap of up to
-- TCVergeScan.GAP_SAMPLES let through (a gateway, never water: isGapWet),
-- at least MIN_SEGMENT.
-- { splineIndex, points = { { x, z, dirX, dirZ, bands } }, length }. look
-- and stats: getSampleBands'. options (278's roads): getBands in place of
-- getSampleBands, and gapSamples in place of GAP_SAMPLES.
function RV.buildSegments(samples, look, stats, options)
    local getSampleBands = options ~= nil and options.getBands or RV.getSampleBands
    local gapSamples = options ~= nil and options.gapSamples or TCVergeScan.GAP_SAMPLES
    local segments = {}
    local open, misses = nil, 0
    local function close()
        if open ~= nil then
            while #open.points > 0 and open.points[#open.points].bands == nil do
                table.remove(open.points)
            end
            open.length = getLength(open.points)
            if open.length >= RV.MIN_SEGMENT then
                table.insert(segments, open)
            end
        end
        open, misses = nil, 0
    end
    for _, sample in ipairs(samples) do
        if open ~= nil and sample.splineIndex ~= open.splineIndex then
            close()
        end
        local bands = getSampleBands(sample, look, stats)
        if bands ~= nil then
            if open ~= nil and misses > 0 and look ~= nil and RV.isGapWet(open.points, bands, look) then
                close()
            end
            open = open or { splineIndex = sample.splineIndex, points = {} }
            table.insert(open.points, makePoint(sample, bands))
            misses = 0
        elseif open ~= nil then
            misses = misses + 1
            if misses > gapSamples then
                close()
            else
                table.insert(open.points, makePoint(sample, nil))
            end
        end
    end
    close()
    return segments
end

-- The distance from (x, z) to a segment's nearest point.
function RV.getSegmentDistance(segment, x, z)
    local best = math.huge
    for _, point in ipairs(segment.points) do
        local dx, dz = point.x - x, point.z - z
        best = math.min(best, math.sqrt(dx * dx + dz * dz))
    end
    return best
end

-- The segment cut down to at most `length` metres from its start, or nil
-- if what's left is under MIN_SEGMENT.
function RV.trimSegment(segment, length)
    local points = {}
    local count = math.floor(length / TCVergeScan.SAMPLE_STEP) + 1
    for i = 1, math.min(count, #segment.points) do
        points[i] = segment.points[i]
    end
    while #points > 0 and points[#points].bands == nil do
        table.remove(points)
    end
    local trimmed = { splineIndex = segment.splineIndex, points = points, length = getLength(points) }
    return trimmed.length >= RV.MIN_SEGMENT and trimmed or nil
end

-- The segments within AREA_RADIUS of (x, z), nearest first, until `target`
-- metres (the last cut short to fit). Returns the segments and their
-- metres, or nil if they come to less than minTotal (MIN_TOTAL if nil).
function RV.pickArea(segments, x, z, target, minTotal)
    local candidates = {}
    for index, segment in ipairs(segments) do
        local distance = RV.getSegmentDistance(segment, x, z)
        if distance <= RV.AREA_RADIUS then
            table.insert(candidates, { segment = segment, distance = distance, index = index })
        end
    end
    table.sort(candidates, function(a, b)
        if a.distance ~= b.distance then
            return a.distance < b.distance
        end
        return a.index < b.index
    end)
    local chosen, metres = {}, 0
    for _, candidate in ipairs(candidates) do
        local remaining = target - metres
        if remaining < RV.MIN_SEGMENT then
            break
        end
        local segment = candidate.segment
        if segment.length > remaining then
            segment = RV.trimSegment(segment, remaining)
        end
        if segment ~= nil then
            table.insert(chosen, segment)
            metres = metres + segment.length
        end
    end
    if metres < (minTotal or RV.MIN_TOTAL) then
        return nil
    end
    return chosen, metres
end

-- A segment's middle point (where an area can be centred).
function RV.getSegmentMiddle(segment)
    local point = segment.points[math.floor((#segment.points + 1) / 2)]
    return point.x, point.z
end

-- The total to aim for, MIN_TARGET to MAX_TOTAL in TOTAL_STEP steps.
function RV.rollTarget(random)
    local steps = math.floor((RV.MAX_TOTAL - RV.MIN_TARGET) / RV.TOTAL_STEP)
    return RV.MIN_TARGET + math.min(steps, math.floor((random or math.random)() * (steps + 1))) * RV.TOTAL_STEP
end

-- The area for an offer from the first CENTRE_TRIES of `centres` (in
-- order): the first with the whole target, else the one coming nearest it
-- (the earlier on a tie), so long as it's MIN_TOTAL (pickArea's floor).
-- Returns the segments, their metres and the centre, or nil.
function RV.pickBestArea(segments, centres, target, minTotal)
    local best = nil
    for i = 1, math.min(RV.CENTRE_TRIES, #centres) do
        local centre = centres[i]
        local chosen, metres = RV.pickArea(segments, centre.x, centre.z, target, minTotal)
        if chosen ~= nil then
            if metres >= target then
                return chosen, metres, centre
            end
            if best == nil or metres > best.metres then
                best = { chosen = chosen, metres = metres, centre = centre }
            end
        end
    end
    if best == nil then
        return nil
    end
    return best.chosen, best.metres, best.centre
end

-- The middles to try, in order: shuffled, those at least AREA_RADIUS from
-- the last offer's middle first.
function RV.getCentreOrder(segments, lastCentre, random)
    random = random or math.random
    local far, near = {}, {}
    for _, segment in ipairs(segments) do
        local x, z = RV.getSegmentMiddle(segment)
        local isNear = lastCentre ~= nil and math.sqrt((x - lastCentre.x) ^ 2 + (z - lastCentre.z) ^ 2) < RV.AREA_RADIUS
        table.insert(isNear and near or far, { x = x, z = z })
    end
    local function shuffle(list)
        for i = #list, 2, -1 do
            local j = math.min(i, math.floor(random() * i) + 1)
            list[i], list[j] = list[j], list[i]
        end
    end
    shuffle(far)
    shuffle(near)
    for _, centre in ipairs(near) do
        table.insert(far, centre)
    end
    return far
end

-- The segments split into sections, { points, side, done = false }: each
-- one side of the road (so a side mown is done whatever the other's like),
-- SECTION_SAMPLES of the scan's samples long (sharing their end points),
-- the last taking any short remainder. A side's run is its points with a
-- band on that side, a gap point (no bands at all, a gateway) kept inside
-- it; one under MIN_SIDE_SAMPLES long is left out.
function RV.splitSections(segments)
    local sections = {}
    local function chunk(points, side)
        local first = 1
        while first < #points do
            local last = math.min(first + RV.SECTION_SAMPLES, #points)
            if #points - last < RV.MIN_LAST_SECTION_SAMPLES then
                last = #points
            end
            local section = { points = {}, side = side, done = false }
            for i = first, last do
                table.insert(section.points, points[i])
            end
            table.insert(sections, section)
            first = last
        end
    end
    for _, segment in ipairs(segments) do
        for _, side in ipairs(TCVergeScan.SIDES) do
            local run = {}
            local function flush()
                while #run > 0 and run[#run].bands == nil do
                    table.remove(run)
                end
                if #run - 1 >= RV.MIN_SIDE_SAMPLES then
                    chunk(run, side)
                end
                run = {}
            end
            for _, point in ipairs(segment.points) do
                if point.bands == nil then
                    if #run > 0 then
                        table.insert(run, point)
                    end
                elseif point.bands[side] ~= nil then
                    table.insert(run, point)
                else
                    flush()
                end
            end
            flush()
        end
    end
    return sections
end

-- The sides of the road a section covers: its own (a section from before
-- sections were one side each covers both).
function RV.getSectionSides(section)
    if section.side ~= nil then
        return { section.side }
    end
    return TCVergeScan.SIDES
end

-- A point's bands, or the next one's (a gap point has none).
local function getBands(a, b, t)
    if t < 0.5 then
        return a.bands or b.bands
    end
    return b.bands or a.bands
end

-- A stretch's band on one side at each of its ends (a gap point taking its
-- neighbour's), or nil for a side with none at either end: what the map's
-- lines and the in-world guide draw.
function RV.getStretchBands(a, b, side)
    local bandA = (a.bands or b.bands or {})[side]
    local bandB = (b.bands or a.bands or {})[side]
    if bandA == nil or bandB == nil then
        return nil, nil
    end
    return bandA, bandB
end

-- Where a section's cells are, { { x, z, side, offset, roadX, roadZ,
-- dirX, dirZ } } (offset from the road's middle, the road's middle and
-- way across from the cell's row), the same every time for the
-- same points: CELL_ALONG apart along each stretch between points,
-- CELL_ACROSS apart across each side's band.
function RV.getCellPositions(section)
    local cells = {}
    local points = section.points
    for i = 1, #points - 1 do
        local a, b = points[i], points[i + 1]
        local dx, dz = b.x - a.x, b.z - a.z
        local length = math.sqrt(dx * dx + dz * dz)
        local count = math.max(1, math.floor(length / RV.CELL_ALONG + 0.5))
        for k = 0, count - 1 do
            local t = (k + 0.5) / count
            local px, pz = a.x + dx * t, a.z + dz * t
            local bands = getBands(a, b, t)
            for _, side in ipairs(RV.getSectionSides(section)) do
                local band = bands ~= nil and bands[side] or nil
                if band ~= nil then
                    local across = 0
                    local offset = band.inner + RV.CELL_ACROSS * 0.5
                    while offset < band.outer do
                        table.insert(cells, { x = px - a.dirZ * side * offset, z = pz + a.dirX * side * offset,
                            side = side, offset = offset, roadX = px, roadZ = pz, dirX = a.dirX, dirZ = a.dirZ })
                        across = across + 1
                        offset = band.inner + RV.CELL_ACROSS * (across + 0.5)
                    end
                end
            end
        end
    end
    return cells
end

-- The cells (getCellPositions') a mower can't reach for something standing
-- on the verge, { [index] = true }: every cell of a row across (one side,
-- one place along) with something in its way from the road out to just past
-- its outer cell, or within OBSTACLE_ALONG_MARGIN along (the mower lifted
-- round it). look: RV.look's isRowBlocked.
function RV.getBlockedCells(cells, look)
    local rows, order = {}, {}
    for i, cell in ipairs(cells) do
        local key = string.format("%s:%s:%d", tostring(cell.roadX), tostring(cell.roadZ), cell.side)
        if rows[key] == nil then
            rows[key] = { outer = cell.offset, indices = {}, cell = cell }
            table.insert(order, key)
        end
        local row = rows[key]
        row.outer = math.max(row.outer, cell.offset)
        table.insert(row.indices, i)
    end
    local blocked = {}
    for _, key in ipairs(order) do
        local row = rows[key]
        local cell = row.cell
        if cell.roadX ~= nil and look.isRowBlocked(cell.roadX, cell.roadZ, cell.dirX, cell.dirZ, cell.side,
                TCVergeScan.START_OFFSET, row.outer + RV.CELL_ACROSS * 0.5 + RV.OBSTACLE_OUTER_MARGIN) then
            for _, index in ipairs(row.indices) do
                blocked[index] = true
            end
        end
    end
    return blocked
end

-- A section's cells to cut and cut, from its states.
function RV.countSection(section)
    local targets, done = 0, 0
    for _, state in ipairs(section.cells or {}) do
        if state == RV.CELL_TARGET then
            targets = targets + 1
        elseif state == RV.CELL_DONE then
            targets = targets + 1
            done = done + 1
        end
    end
    return targets, done
end

function RV.isSectionDone(section)
    local targets, done = RV.countSection(section)
    return targets == 0 or done >= targets * RV.SECTION_DONE_SHARE
end

-- The share of its sections a job's done at: JOB_DONE_SHARE, scaled by
-- the fieldWorkDone setting against vanilla's 98% (fieldWorkDoneFactor, as
-- TCJobProgress.getSuccessFactor gives it), never over all of them.
function RV.getJobDoneShare(fieldWorkDoneFactor)
    return math.min(1, RV.JOB_DONE_SHARE * (fieldWorkDoneFactor or 0.98) / 0.98)
end

-- 0-1: the job's sections done, getJobDoneShare of them reading as all.
function RV.getCompletion(verge, fieldWorkDoneFactor)
    local total = #verge.sections
    if total == 0 then
        return 1
    end
    local done = total - RV.getSectionsLeft(verge)
    return math.min(1, done / (total * RV.getJobDoneShare(fieldWorkDoneFactor)))
end

-- Sections not yet done, and how many there are.
function RV.getSectionsLeft(verge)
    local left = 0
    for _, section in ipairs(verge.sections) do
        if not section.done then
            left = left + 1
        end
    end
    return left, #verge.sections
end

-- A section's points' bounding box, out to its widest band and the margin.
function RV.getBox(section)
    if section.box == nil then
        local reach = RV.ACCESS_MARGIN
        local box = { minX = math.huge, maxX = -math.huge, minZ = math.huge, maxZ = -math.huge }
        for _, point in ipairs(section.points) do
            for _, band in pairs(point.bands or {}) do
                reach = math.max(reach, band.outer + RV.ACCESS_MARGIN)
            end
            box.minX, box.maxX = math.min(box.minX, point.x), math.max(box.maxX, point.x)
            box.minZ, box.maxZ = math.min(box.minZ, point.z), math.max(box.maxZ, point.z)
        end
        box.minX, box.maxX = box.minX - reach, box.maxX + reach
        box.minZ, box.maxZ = box.minZ - reach, box.maxZ + reach
        section.box = box
    end
    return section.box
end

-- Whether (x, z) is on the job's verge: beside one of its stretches, on a
-- side with a band, no further out than the band's outer edge (and the
-- margin). Anywhere from the road's middle out, so a mower working the
-- verge from the road works it to its inner edge.
function RV.isOnVerge(verge, x, z)
    local margin = RV.ACCESS_MARGIN
    for _, section in ipairs(verge.sections) do
        local box = RV.getBox(section)
        if x >= box.minX and x <= box.maxX and z >= box.minZ and z <= box.maxZ then
            local points = section.points
            for i = 1, #points - 1 do
                local a, b = points[i], points[i + 1]
                local dx, dz = b.x - a.x, b.z - a.z
                local length = math.sqrt(dx * dx + dz * dz)
                if length > 0.001 then
                    local along = ((x - a.x) * dx + (z - a.z) * dz) / length
                    if along >= -margin and along <= length + margin then
                        local t = math.max(0, math.min(1, along / length))
                        local px, pz = a.x + dx * t, a.z + dz * t
                        local signed = (x - px) * -a.dirZ + (z - pz) * a.dirX
                        local side = signed < 0 and -1 or 1
                        local bands = getBands(a, b, t)
                        local band = bands ~= nil and (section.side == nil or section.side == side) and bands[side] or
                            nil
                        if band ~= nil and math.abs(signed) <= band.outer + margin then
                            return true
                        end
                    end
                end
            end
        end
    end
    return false
end

-- A section's middle point.
function RV.getSectionMiddle(section)
    local point = section.points[math.floor((#section.points + 1) / 2)]
    return point.x, point.z
end

-- The ground to tidy once the job's done: for each stretch between a
-- section's points and each side it covers with a band, a parallelogram
-- { x0, z0, x1, z1, x2, z2 } (start, along to the end, across to the far
-- edge) from the road's middle out to the wider end's band's outer edge
-- plus CLEAR_MARGIN, CLEAR_MARGIN past both ends.
function RV.getClearAreas(verge)
    local areas = {}
    local margin = RV.CLEAR_MARGIN
    for _, section in ipairs(verge.sections) do
        local points = section.points
        for i = 1, #points - 1 do
            local a, b = points[i], points[i + 1]
            local dx, dz = b.x - a.x, b.z - a.z
            local length = math.sqrt(dx * dx + dz * dz)
            if length > 0.001 then
                local ux, uz = dx / length, dz / length
                local sx, sz = a.x - ux * margin, a.z - uz * margin
                local ex, ez = b.x + ux * margin, b.z + uz * margin
                for _, side in ipairs(RV.getSectionSides(section)) do
                    local bandA, bandB = RV.getStretchBands(a, b, side)
                    if bandA ~= nil then
                        local reach = math.max(bandA.outer, bandB.outer) + margin
                        -- Across as the cells are (the road's own direction).
                        local nx, nz = -a.dirZ * side, a.dirX * side
                        table.insert(areas, { x0 = sx, z0 = sz, x1 = ex, z1 = ez,
                            x2 = sx + nx * reach, z2 = sz + nz * reach })
                    end
                end
            end
        end
    end
    return areas
end

-- The fill types tidied away: every grass crop's windrows, fresh and dry
-- (TheContractorJobGeneration.getGrassWindrows), never anything else lying
-- there.
function RV.getCuttingFillTypes()
    local fillTypes, seen = {}, {}
    for _, fruitType in ipairs(g_fruitTypeManager:getFruitTypes() or {}) do
        local windrows = TheContractorJobGeneration.getGrassWindrows(fruitType.index)
        if windrows ~= nil then
            for _, fillTypeIndex in ipairs({ windrows.fresh, windrows.dry }) do
                if fillTypeIndex ~= nil and not seen[fillTypeIndex] then
                    seen[fillTypeIndex] = true
                    table.insert(fillTypes, fillTypeIndex)
                end
            end
        end
    end
    return fillTypes
end

-- Engine side, replaced in the tests: one fill type's heap taken off a
-- parallelogram, its litres. Not vanilla's removeFromGroundByArea, which
-- clears the heap's type before its height with a filter on that type, so
-- the height's never matched and nothing goes: here the height's cleared
-- first, while the type still picks it out, then the type.
local heapModifiers = nil
function RV.removeHeap(area, fillTypeIndex)
    local manager = g_densityMapHeightManager
    if manager == nil or not manager:getIsValid() then
        return 0
    end
    local heightType = manager:getDensityMapHeightTypeByFillTypeIndex(fillTypeIndex)
    if heightType == nil then
        return 0
    end
    if heapModifiers == nil then
        local id = DensityMapHeightUtil.terrainDetailHeightId
        local typeModifier = DensityMapModifier.new(id, DensityMapHeightUtil.typeFirstChannel,
            DensityMapHeightUtil.typeNumChannels)
        heapModifiers = {
            height = DensityMapModifier.new(id, DensityMapHeightUtil.heightFirstChannel,
                DensityMapHeightUtil.heightNumChannels),
            type = typeModifier,
            filter = DensityMapFilter.new(typeModifier),
        }
    end
    local height, typeModifier, filter = heapModifiers.height, heapModifiers.type, heapModifiers.filter
    filter:setValueCompareParams(DensityValueCompareType.EQUAL, heightType.index)
    height:setParallelogramWorldCoords(area.x0, area.z0, area.x1, area.z1, area.x2, area.z2,
        DensityCoordType.POINT_POINT_POINT)
    typeModifier:setParallelogramWorldCoords(area.x0, area.z0, area.x1, area.z1, area.x2, area.z2,
        DensityCoordType.POINT_POINT_POINT)
    local density = height:executeSetWithStats(0, filter)
    typeModifier:executeSet(0, filter)
    return (density or 0) * manager:getMinValidLiterValue(fillTypeIndex)
end

-- Engine side, replaced in the tests: the fill type of a heap on a
-- parallelogram (the first found), or nil for none.
function RV.findHeapFillType(area)
    local fillTypeIndex = DensityMapHeightUtil.getFillTypeAtArea(area.x0, area.z0, area.x1, area.z1, area.x2, area.z2)
    if fillTypeIndex == nil or fillTypeIndex == FillType.UNKNOWN then
        return nil
    end
    return fillTypeIndex
end

local function getFillTypeName(fillTypeIndex)
    local name = g_fillTypeManager ~= nil and g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex) or nil
    return name or tostring(fillTypeIndex)
end

-- Server: a verge job's cuttings tidied away. Returns what it did: the
-- litres, the stretches, the fill types cleared and what lay there first
-- (by fill type, stretches it was found on), for checking the ground's
-- covered.
function RV.tidyCuttings(job)
    if job.verge == nil or DensityMapHeightUtil == nil then
        return "no verge to tidy"
    end
    local areas = RV.getClearAreas(job.verge)
    local fillTypes = RV.getCuttingFillTypes()
    local found = {}
    local removed = 0
    for _, area in ipairs(areas) do
        local lying = RV.findHeapFillType(area)
        if lying ~= nil then
            found[lying] = (found[lying] or 0) + 1
        end
        for _, fillTypeIndex in ipairs(fillTypes) do
            removed = removed + RV.removeHeap(area, fillTypeIndex)
        end
    end
    local names, foundText = {}, {}
    for _, fillTypeIndex in ipairs(fillTypes) do
        table.insert(names, getFillTypeName(fillTypeIndex))
    end
    for fillTypeIndex, count in pairs(found) do
        table.insert(foundText, string.format("%s on %d", getFillTypeName(fillTypeIndex), count))
    end
    table.sort(foundText)
    return string.format("%.0f l over %d stretches (clearing %s; lying there: %s)", removed, #areas,
        #names > 0 and table.concat(names, ", ") or "none", #foundText > 0 and table.concat(foundText, ", ") or "nothing")
end

-- Server, from Jobs:completeJob: the job's cuttings tidied away.
function RV:onJobCompleted(job)
    if job.jobType == "roadSalting" then
        return
    end
    TCLog.info("TheContractor: farm %d job %d: verge cuttings tidied, %s", job.farmId, job.id, RV.tidyCuttings(job))
end

-- The map marker: the middle of the undone section nearest (x, z) (the
-- first undone one with no position), or the first section's once they're
-- all done.
function RV.getSpotFor(verge, x, z)
    local best, bestDistance = nil, math.huge
    for _, section in ipairs(verge.sections) do
        if not section.done then
            local sx, sz = RV.getSectionMiddle(section)
            local distance = x ~= nil and ((sx - x) ^ 2 + (sz - z) ^ 2) or 0
            if best == nil or distance < bestDistance then
                best, bestDistance = { x = sx, z = sz }, distance
            end
        end
    end
    if best == nil and verge.sections[1] ~= nil then
        local sx, sz = RV.getSectionMiddle(verge.sections[1])
        best = { x = sx, z = sz }
    end
    if best ~= nil then
        best.radius = RV.SPOT_RADIUS
    end
    return best
end

-- A copy of a verge for another company's offer (its own cells).
function RV.copyVerge(verge)
    local copy = { offerId = verge.offerId, metres = verge.metres, sections = {} }
    for i, section in ipairs(verge.sections) do
        local cells = nil
        if section.cells ~= nil then
            cells = {}
            for j, state in ipairs(section.cells) do
                cells[j] = state
            end
        end
        copy.sections[i] = { points = section.points, side = section.side, done = section.done, cells = cells }
    end
    return copy
end

function RV.encodeCells(cells)
    return table.concat(cells or {})
end

function RV.decodeCells(text)
    local cells = {}
    for i = 1, #(text or "") do
        cells[i] = string.sub(text, i, i)
    end
    return cells
end

-- Engine side (server) -------------------------------------------------------------

-- What's at a cell now: "ready" (grass ready to cut), "cut" (grass in a cut
-- state) or nil.
function RV.readCell(x, z)
    local fruitIndex, growthState = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
    if fruitIndex == nil or growthState == nil or not TheContractorJobGeneration.isGrass(fruitIndex) then
        return nil
    end
    local desc = g_fruitTypeManager:getFruitTypeByIndex(fruitIndex)
    if desc == nil then
        return nil
    end
    if desc:getIsHarvestable(growthState) then
        return "ready"
    end
    if desc.getIsCut ~= nil and desc:getIsCut(growthState) then
        return "cut"
    end
    return nil
end

-- A section's cells from the ground: ready grass to cut, and (asCut, for a
-- save whose cells no longer match) grass already cut as done, but none a
-- mower can't reach for something standing there (getBlockedCells; look
-- RV.look by default).
function RV.classifySection(section, asCut, look)
    section.cells = {}
    local positions = RV.getCellPositions(section)
    local blocked = RV.getBlockedCells(positions, look or RV.look)
    for i, cell in ipairs(positions) do
        local reading = RV.readCell(cell.x, cell.z)
        if blocked[i] then
            section.cells[i] = RV.CELL_BLOCKED
        elseif reading == "ready" then
            section.cells[i] = RV.CELL_TARGET
        elseif reading == "cut" and asCut then
            section.cells[i] = RV.CELL_DONE
        else
            section.cells[i] = RV.CELL_NONE
        end
    end
end

-- The job's cells in place: from the save where they match the cells'
-- positions, else read from the ground.
function RV.ensureCells(verge)
    for _, section in ipairs(verge.sections) do
        if section.cells == nil then
            local saved = section.savedCells
            section.savedCells = nil
            if saved ~= nil and #saved == #RV.getCellPositions(section) then
                section.cells = RV.decodeCells(saved)
            else
                RV.classifySection(section, true)
            end
        end
    end
end

-- Cells to cut in a section looked at again: done once their grass isn't
-- ready to cut any more.
function RV.checkSection(section)
    local positions = RV.getCellPositions(section)
    for i, state in ipairs(section.cells) do
        if state == RV.CELL_TARGET and positions[i] ~= nil and RV.readCell(positions[i].x, positions[i].z) ~= "ready" then
            section.cells[i] = RV.CELL_DONE
        end
    end
end

-- What stands on a verge, found by the engine (server; the tests put in
-- their own). Anything with a collision a mower hits (OBSTACLE_MASK),
-- OBSTACLE_FLOOR to OBSTACLE_TOP above the ground, but never the terrain
-- or a road's own mesh.
RV.look = {}

local function getGroundY(x, z)
    return getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
end

local function isObstacleNode(node)
    if node == nil or node == 0 or node == g_terrainNode then
        return false
    end
    if CollisionFlag ~= nil and CollisionFlag.getHasGroupFlagSet ~= nil and CollisionFlag.ROAD ~= nil and
            CollisionFlag.getHasGroupFlagSet(node, CollisionFlag.ROAD) then
        return false
    end
    return true
end

-- A box from `from` to `to` metres out from the road's middle at (x, z)
-- on `side`, halfAlong either way along it: the nodes standing in it not in
-- ignore, { [node] = true }, and how many.
local function overlapVerge(x, z, dirX, dirZ, side, from, to, halfAlong, ignore)
    local target = { nodes = {}, count = 0 }
    function target:onOverlap(node)
        if isObstacleNode(node) and not (ignore ~= nil and ignore[node]) and not self.nodes[node] then
            self.nodes[node] = true
            self.count = self.count + 1
        end
        return true
    end
    if overlapBox == nil then
        return target.nodes, 0
    end
    local middle = (from + to) * 0.5
    local cx, cz = x - dirZ * side * middle, z + dirX * side * middle
    local halfHeight = (RV.OBSTACLE_TOP - RV.OBSTACLE_FLOOR) * 0.5
    overlapBox(cx, getGroundY(cx, cz) + RV.OBSTACLE_FLOOR + halfHeight, cz, 0,
        MathUtil.getYRotationFromDirection(dirX, dirZ), 0, (to - from) * 0.5, halfHeight, halfAlong,
        "onOverlap", target, RV.OBSTACLE_MASK, true, true, true, true)
    return target.nodes, target.count
end

-- OBSTACLE_SLICES rays out across a sample's verge on `side`, from `from`
-- to `to` metres from the road's middle, CELL_ALONG apart along the
-- sample's SAMPLE_STEP: { { offset, node } } for each that hit something
-- (its nearest hit at any of OBSTACLE_RAY_HEIGHTS, or a hedge with no
-- collision, TCHedges', if nearer: getHedgeHits).
function RV.look.castRays(sample, side, from, to)
    local hits = {}
    if to <= from then
        return hits
    end
    local reach = to + TCVergeScan.SAMPLE_STEP
    local hedgeHits = RV.getHedgeHits(sample, side, from, to, TCHedges.getNear(TCHedges.getGrid(), sample.x,
        sample.z, reach))
    local acrossX, acrossZ = -sample.dirZ * side, sample.dirX * side
    local canCast = RaycastUtil ~= nil and RaycastUtil.raycastClosest ~= nil
    for k = 1, RV.OBSTACLE_SLICES do
        local along = (k - (RV.OBSTACLE_SLICES + 1) * 0.5) * RV.CELL_ALONG
        local best = nil
        if canCast then
            local x = sample.x + sample.dirX * along + acrossX * from
            local z = sample.z + sample.dirZ * along + acrossZ * from
            local y = getGroundY(x, z)
            for _, height in ipairs(RV.OBSTACLE_RAY_HEIGHTS) do
                local hitId, _, _, _, distance = RaycastUtil.raycastClosest(x, y + height, z, acrossX, 0, acrossZ,
                    to - from, RV.OBSTACLE_MASK)
                if isObstacleNode(hitId) and distance ~= nil and (best == nil or from + distance < best.offset) then
                    best = { offset = from + distance, node = hitId }
                end
            end
        end
        local hedge = hedgeHits[k]
        if hedge ~= nil and (best == nil or hedge.offset < best.offset) then
            best = hedge
        end
        if best ~= nil then
            table.insert(hits, best)
        end
    end
    return hits
end

-- Whether the ground at (x, z) is under water.
local function isUnderWater(x, z)
    local areas = g_currentMission.environmentAreaSystem
    if areas == nil or areas.getWaterYAtWorldPosition == nil then
        return false
    end
    local groundY = getGroundY(x, z)
    local waterY = areas:getWaterYAtWorldPosition(x, groundY, z)
    return waterY ~= nil and groundY < waterY
end

-- How far from the road's middle the nearest water is across a sample's
-- verge on `side`, `from` to `to` metres out (castRays' slices along it,
-- at most WATER_STEP apart across), or nil if there's none.
function RV.look.getWaterOffset(sample, side, from, to)
    local steps = math.max(1, math.ceil((to - from) / RV.WATER_STEP))
    for i = 0, steps do
        local offset = from + (to - from) * i / steps
        for k = 1, RV.OBSTACLE_SLICES do
            local along = (k - (RV.OBSTACLE_SLICES + 1) * 0.5) * RV.CELL_ALONG
            if isUnderWater(sample.x + sample.dirX * along - sample.dirZ * side * offset,
                    sample.z + sample.dirZ * along + sample.dirX * side * offset) then
                return offset
            end
        end
    end
    return nil
end

-- How many things stand on a sample's verge on `side`, `from` to `to`
-- metres out, along its SAMPLE_STEP, leaving out ignore's nodes.
function RV.look.countObjects(sample, side, from, to, ignore)
    local _, count = overlapVerge(sample.x, sample.z, sample.dirX, sample.dirZ, side, from, to,
        TCVergeScan.SAMPLE_STEP * 0.5, ignore)
    return count
end

-- Whether something stands across a row of cells: from the road's middle
-- at (x, z), `from` to `to` metres out on `side`, CELL_ALONG long and
-- OBSTACLE_ALONG_MARGIN more each way (or a hedge with no collision there,
-- isRowHedged).
function RV.look.isRowBlocked(x, z, dirX, dirZ, side, from, to)
    if RV.isRowHedged(x, z, dirX, dirZ, side, from, to,
            TCHedges.getNear(TCHedges.getGrid(), x, z, to + RV.CELL_ALONG + RV.OBSTACLE_ALONG_MARGIN)) then
        return true
    end
    local _, count = overlapVerge(x, z, dirX, dirZ, side, from, to, RV.CELL_ALONG * 0.5 + RV.OBSTACLE_ALONG_MARGIN)
    return count > 0
end

-- Where every mower in the world is, { { x, z } } (server).
function RV.getMowerPositions()
    local positions = {}
    local vehicleSystem = g_currentMission ~= nil and g_currentMission.vehicleSystem or nil
    if vehicleSystem == nil or vehicleSystem.vehicles == nil then
        return positions
    end
    for _, vehicle in ipairs(vehicleSystem.vehicles) do
        if vehicle.spec_mower ~= nil and vehicle.rootNode ~= nil and not vehicle.isDeleted then
            local x, _, z = getWorldTranslation(vehicle.rootNode)
            table.insert(positions, { x = x, z = z })
        end
    end
    return positions
end

-- The undone sections' indices with a point within MOWER_REACH of one of
-- the positions.
function RV.getSectionsNear(verge, positions)
    local near = {}
    if #positions == 0 then
        return near
    end
    local reach = RV.MOWER_REACH ^ 2
    for index, section in ipairs(verge.sections) do
        if not section.done then
            local found = false
            for _, point in ipairs(section.points) do
                for _, position in ipairs(positions) do
                    if (point.x - position.x) ^ 2 + (point.z - position.z) ^ 2 <= reach then
                        found = true
                        break
                    end
                end
                if found then
                    break
                end
            end
            if found then
                table.insert(near, index)
            end
        end
    end
    return near
end

-- TCJobProgress (server, every 3 s while the job's taken on): the undone
-- sections near a mower, so a stretch goes green as it's mown, then up to
-- SECTIONS_PER_POLL more in turn (one mown with nothing we know of as a
-- mower); one newly done goes to every machine.
function RV.getJobCompletion(job)
    local verge = job.verge
    if verge == nil or #verge.sections == 0 then
        return 0
    end
    RV.ensureCells(verge)
    local checkedIndices = {}
    local function check(index)
        checkedIndices[index] = true
        local section = verge.sections[index]
        RV.checkSection(section)
        if RV.isSectionDone(section) then
            RV.applySectionDone(job.farmId, job.id, index)
            if g_server ~= nil then
                g_server:broadcastEvent(TCVergeSectionEvent.new(job.farmId, job.id, index))
            end
        end
    end
    for _, index in ipairs(RV.getSectionsNear(verge, RV.getMowerPositions())) do
        check(index)
    end
    local count = #verge.sections
    local checked = 0
    for _ = 1, count do
        if checked >= RV.SECTIONS_PER_POLL then
            break
        end
        verge.pollIndex = (verge.pollIndex or 0) % count + 1
        local index = verge.pollIndex
        if not verge.sections[index].done and not checkedIndices[index] then
            check(index)
            checked = checked + 1
        end
    end
    return RV.getCompletion(verge, TCJobProgress.getSuccessFactor())
end

-- Every machine (TCVergeSectionEvent on a client).
function RV.applySectionDone(farmId, jobId, sectionIndex)
    local tc = g_currentMission.TheContractor
    local job = tc ~= nil and tc.Jobs ~= nil and tc.Jobs:getJob(farmId, jobId) or nil
    local section = job ~= nil and job.verge ~= nil and job.verge.sections[sectionIndex] or nil
    if section ~= nil and not section.done then
        section.done = true
        TCLog.info("TheContractor: farm %d job %d: road section %d of %d done", farmId, jobId, sectionIndex,
            #job.verge.sections)
    end
end

-- TCFieldAccess (every machine).
function RV.isJobSiteAt(job, x, z)
    return job.verge ~= nil and RV.isOnVerge(job.verge, x, z)
end

-- TCJobHotspots (every machine): its marker, while it's on offer or taken
-- on, on the nearest section still to cut.
function RV.getSpot(job)
    if job.verge == nil or job:isTerminal() then
        return nil
    end
    local x, z = nil, nil
    if g_localPlayer ~= nil and g_localPlayer.getPosition ~= nil then
        local px, _, pz = g_localPlayer:getPosition()
        x, z = px, pz
    end
    return RV.getSpotFor(job.verge, x, z)
end

-- The companies an offer of jobType goes to: those that want it (282).
function RV.getCompanies(jobType)
    local company = g_currentMission.TheContractor.Company
    local farmIds = {}
    for _, farm in ipairs(g_farmManager:getFarms()) do
        local farmId = farm.farmId
        if farmId ~= FarmManager.SPECTATOR_FARM_ID and company:hasCompany(farmId) and
                TheContractorJobGeneration.isTypeWanted(farmId, jobType) then
            table.insert(farmIds, farmId)
        end
    end
    table.sort(farmIds)
    return farmIds
end

-- The field nearest (x, z), to name the job by, or nil.
function RV.findNearestField(x, z)
    local best, bestDistance = nil, math.huge
    for _, field in ipairs(g_fieldManager:getFields()) do
        if field:getId() ~= nil then
            local fx, fz = field:getCenterOfFieldWorldPosition()
            local distance = (fx - x) ^ 2 + (fz - z) ^ 2
            if distance < bestDistance then
                best, bestDistance = field, distance
            end
        end
    end
    return best
end

-- The verge for an offer from the roads now, or nil and why not.
function RV:findVerge(random)
    local samples = TCVergeScan.scan(TheContractorJobGeneration.isGrass)
    TCVergeScan.markLaneDuplicates(samples)
    local stats = {}
    local segments = RV.buildSegments(samples, RV.look, stats)
    TCLog.info("TheContractor: verge cutting: sides cut back short of a wall, fence, hedge or water %d, left out for a wall, fence or hedge %d, for water %d, for more than %d things standing %d",
        stats.trimmed or 0, stats.line or 0, stats.water or 0, RV.MAX_OBSTACLES, stats.objects or 0)
    if #segments == 0 then
        return nil, "no verge of grass ready to cut and clear to mow"
    end
    local target = RV.rollTarget(random)
    local centres = RV.getCentreOrder(segments, self.lastCentre, random)
    local chosen, metres, centre = RV.pickBestArea(segments, centres, target)
    if chosen ~= nil then
        local sections = RV.splitSections(chosen)
        local blockedCells = 0
        for _, section in ipairs(sections) do
            RV.classifySection(section, false)
            section.done = RV.isSectionDone(section)
            for _, state in ipairs(section.cells) do
                if state == RV.CELL_BLOCKED then
                    blockedCells = blockedCells + 1
                end
            end
        end
        return { metres = metres, sections = sections, centre = centre, segmentCount = #chosen,
            blockedCells = blockedCells, travelMetres = RV.getTravelMetres(chosen) }
    end
    return nil, string.format("no %d m of verge within %d m of a point", RV.MIN_TOTAL, RV.AREA_RADIUS)
end

-- Server: a council offer of road work, a copy to every company that wants it
-- (222's verges, 278's salting): { jobType, messageKind, titleKey, bodyKey (its
-- args the field, the road's length and the price), field, price,
-- deadlineDay, metres, sections }. Returns its offerId and the
-- "farmId:jobId"s.
function RV:postOffer(offer)
    local tc = g_currentMission.TheContractor
    local offerId = self.nextOfferId
    self.nextOfferId = self.nextOfferId + 1
    local verge = { offerId = offerId, metres = offer.metres, sections = offer.sections }
    local jobIds = {}
    for i, farmId in ipairs(RV.getCompanies(offer.jobType)) do
        local job = tc.Jobs:createJob(farmId, offer.jobType, offer.field:getId(), 1,
            TCCalendar.getPeriodFromDay(offer.deadlineDay), TCCalendar.getDayInPeriodFromDay(offer.deadlineDay),
            offer.price, true, nil, offer.deadlineDay, false, nil, nil, nil, nil,
            nil, nil, nil, nil, nil, nil, nil, nil, false, nil, i == 1 and verge or RV.copyVerge(verge))
        if job ~= nil then
            job.workTotal = offer.metres
            tc.Inbox:postMessage(farmId, offer.messageKind, offer.titleKey, offer.bodyKey,
                { offer.field:getName(), "$distance_" .. offer.metres, "$money_" .. math.floor(job:getPrice()) }, nil,
                { jobId = job.id })
            table.insert(jobIds, string.format("%d:%d", farmId, job.id))
        end
    end
    return offerId, jobIds
end

-- Server: the council's offer to every company. Returns the text to log
-- (or print), and whether it went out.
function RV:makeOffer(random)
    local tc = g_currentMission.TheContractor
    local farmIds = RV.getCompanies(RV.JOB_TYPE)
    if #farmIds == 0 then
        return "Verge cutting: no company to offer it to", false
    end
    local found, reason = self:findVerge(random)
    if found == nil then
        return "Verge cutting: no offer, " .. reason, false
    end
    local field = RV.findNearestField(found.centre.x, found.centre.z)
    if field == nil then
        return "Verge cutting: no offer, no field to name it by", false
    end

    local environment = g_currentMission.environment
    local deadlineDay = environment.currentMonotonicDay + environment.daysPerPeriod - environment.currentDayInPeriod
    local price = RV.getPrice(found.metres, tc.Settings:getJobPayMultiplier(), found.travelMetres)
    self.lastCentre = { x = found.centre.x, z = found.centre.z }
    local offerId, jobIds = self:postOffer({ jobType = RV.JOB_TYPE, messageKind = RV.MESSAGE_KIND,
        titleKey = "tc_verge_offerTitle", bodyKey = "tc_verge_offerBody", field = field, price = price,
        deadlineDay = deadlineDay, metres = found.metres, sections = found.sections })
    local text = string.format("Verge cutting offered (offer %d): %d m of road in %d sections (%d segments) near field %s, around (%.0f, %.0f), %.0f (%.0f of it for %.0f m between segments), due day %d, jobs %s, %d cells left out beside something standing",
        offerId, found.metres, #found.sections, found.segmentCount, field:getName(), found.centre.x, found.centre.z,
        price, price - RV.getPrice(found.metres, tc.Settings:getJobPayMultiplier()), found.travelMetres or 0, deadlineDay, table.concat(jobIds, ", "), found.blockedCells or 0)
    TCLog.info("TheContractor: %s", text)
    return text, true
end

function RV:startDailyTick()
    if not g_currentMission:getIsServer() then
        return
    end
    g_messageCenter:subscribe(MessageType.DAY_CHANGED, self.onDayChanged, self)
end

function RV:stopDailyTick()
    g_messageCenter:unsubscribe(MessageType.DAY_CHANGED, self)
end

-- Server, at midnight: an offer on the first day of an offer month, once a
-- month.
function RV:onDayChanged()
    local environment = g_currentMission.environment
    if environment.currentDayInPeriod ~= 1 or not RV.isOfferMonth(TCCalendar.getMonth(environment.currentPeriod)) then
        return
    end
    local periodIndex = TCCalendar.getPeriodIndex()
    if self.lastPeriodIndex == periodIndex then
        return
    end
    self.lastPeriodIndex = periodIndex
    local text, offered = self:makeOffer()
    if not offered then
        TCLog.info("TheContractor: %s", text)
    end
end

-- Server: one company's taken the offer on, so the others' copies go.
function RV:onJobAccepted(job)
    if job.verge == nil then
        return
    end
    local jobs = g_currentMission.TheContractor.Jobs
    local others = {}
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, other in ipairs(jobs:getAllJobs(farm.farmId)) do
            if other ~= job and other.verge ~= nil and other.verge.offerId == job.verge.offerId and
                    other.state == TheContractorJob.STATE.OFFERED then
                table.insert(others, other)
            end
        end
    end
    for _, other in ipairs(others) do
        jobs:removeJob(other)
    end
    if #others > 0 then
        TCLog.info("TheContractor: farm %d took verge offer %d; %d other companies' copies withdrawn", job.farmId,
            job.verge.offerId, #others)
    end
end

-- Wire ------------------------------------------------------------------------------

local function writeOffset(streamId, value)
    streamWriteUInt8(streamId, math.max(0, math.min(255, math.floor(value * 10 + 0.5))))
end

local function readOffset(streamId)
    return streamReadUInt8(streamId) / 10
end

function RV.writeStream(streamId, verge)
    if not streamWriteBool(streamId, verge ~= nil) then
        return
    end
    streamWriteInt32(streamId, verge.offerId or 0)
    streamWriteInt32(streamId, verge.metres or 0)
    streamWriteUInt16(streamId, #verge.sections)
    for _, section in ipairs(verge.sections) do
        streamWriteBool(streamId, section.done == true)
        -- 0: both sides (a section from before they were one side each).
        streamWriteInt8(streamId, section.side or 0)
        streamWriteUInt8(streamId, #section.points)
        for _, point in ipairs(section.points) do
            streamWriteFloat32(streamId, point.x)
            streamWriteFloat32(streamId, point.z)
            streamWriteFloat32(streamId, point.dirX)
            streamWriteFloat32(streamId, point.dirZ)
            for _, side in ipairs(TCVergeScan.SIDES) do
                local band = point.bands ~= nil and point.bands[side] or nil
                if streamWriteBool(streamId, band ~= nil) then
                    writeOffset(streamId, band.inner)
                    writeOffset(streamId, band.outer)
                end
            end
        end
    end
end

function RV.readStream(streamId)
    if not streamReadBool(streamId) then
        return nil
    end
    local verge = { offerId = streamReadInt32(streamId), metres = streamReadInt32(streamId), sections = {} }
    local sectionCount = streamReadUInt16(streamId)
    for i = 1, sectionCount do
        local section = { done = streamReadBool(streamId), points = {} }
        local side = streamReadInt8(streamId)
        section.side = side ~= 0 and side or nil
        local pointCount = streamReadUInt8(streamId)
        for j = 1, pointCount do
            local point = { x = streamReadFloat32(streamId), z = streamReadFloat32(streamId),
                dirX = streamReadFloat32(streamId), dirZ = streamReadFloat32(streamId) }
            for _, side in ipairs(TCVergeScan.SIDES) do
                if streamReadBool(streamId) then
                    point.bands = point.bands or {}
                    point.bands[side] = { inner = readOffset(streamId), outer = readOffset(streamId) }
                end
            end
            section.points[j] = point
        end
        verge.sections[i] = section
    end
    return verge
end

-- Save ------------------------------------------------------------------------------

function RV.saveToXML(xmlFile, key, verge)
    if verge == nil then
        return
    end
    setXMLInt(xmlFile, key .. "#offerId", verge.offerId or 0)
    setXMLInt(xmlFile, key .. "#metres", verge.metres or 0)
    for i, section in ipairs(verge.sections) do
        local sectionKey = string.format("%s.section(%d)", key, i - 1)
        setXMLBool(xmlFile, sectionKey .. "#done", section.done == true)
        if section.side ~= nil then
            setXMLInt(xmlFile, sectionKey .. "#side", section.side)
        end
        local cells = section.cells ~= nil and RV.encodeCells(section.cells) or section.savedCells
        if cells ~= nil then
            setXMLString(xmlFile, sectionKey .. "#cells", cells)
        end
        for j, point in ipairs(section.points) do
            local pointKey = string.format("%s.point(%d)", sectionKey, j - 1)
            setXMLFloat(xmlFile, pointKey .. "#x", point.x)
            setXMLFloat(xmlFile, pointKey .. "#z", point.z)
            setXMLFloat(xmlFile, pointKey .. "#dirX", point.dirX)
            setXMLFloat(xmlFile, pointKey .. "#dirZ", point.dirZ)
            for side, name in pairs(RV.SIDE_NAMES) do
                local band = point.bands ~= nil and point.bands[side] or nil
                if band ~= nil then
                    setXMLFloat(xmlFile, pointKey .. "#" .. name .. "Inner", band.inner)
                    setXMLFloat(xmlFile, pointKey .. "#" .. name .. "Outer", band.outer)
                end
            end
        end
    end
end

function RV.loadFromXML(xmlFile, key)
    if not hasXMLProperty(xmlFile, key) then
        return nil
    end
    local verge = { offerId = getXMLInt(xmlFile, key .. "#offerId") or 0,
        metres = getXMLInt(xmlFile, key .. "#metres") or 0, sections = {} }
    local i = 0
    while true do
        local sectionKey = string.format("%s.section(%d)", key, i)
        if not hasXMLProperty(xmlFile, sectionKey) then
            break
        end
        local section = { done = getXMLBool(xmlFile, sectionKey .. "#done") == true, points = {},
            savedCells = getXMLString(xmlFile, sectionKey .. "#cells"), side = getXMLInt(xmlFile, sectionKey .. "#side") }
        local j = 0
        while true do
            local pointKey = string.format("%s.point(%d)", sectionKey, j)
            local x = getXMLFloat(xmlFile, pointKey .. "#x")
            local z = getXMLFloat(xmlFile, pointKey .. "#z")
            if x == nil or z == nil then
                break
            end
            local point = { x = x, z = z, dirX = getXMLFloat(xmlFile, pointKey .. "#dirX") or 1,
                dirZ = getXMLFloat(xmlFile, pointKey .. "#dirZ") or 0 }
            for side, name in pairs(RV.SIDE_NAMES) do
                local inner = getXMLFloat(xmlFile, pointKey .. "#" .. name .. "Inner")
                local outer = getXMLFloat(xmlFile, pointKey .. "#" .. name .. "Outer")
                if inner ~= nil and outer ~= nil then
                    point.bands = point.bands or {}
                    point.bands[side] = { inner = inner, outer = outer }
                end
            end
            table.insert(section.points, point)
            j = j + 1
        end
        if #section.points >= 2 then
            table.insert(verge.sections, section)
        end
        i = i + 1
    end
    return verge
end

-- The subsystem's own: the next offer id, and the last offer's month and
-- middle.
function RV:saveToXmlFile(xmlFile)
    local key = TheContractor.SaveKey .. ".roadsideVerges"
    setXMLInt(xmlFile, key .. "#nextOfferId", self.nextOfferId)
    if self.lastPeriodIndex ~= nil then
        setXMLInt(xmlFile, key .. "#lastPeriodIndex", self.lastPeriodIndex)
    end
    if self.lastCentre ~= nil then
        setXMLFloat(xmlFile, key .. "#lastX", self.lastCentre.x)
        setXMLFloat(xmlFile, key .. "#lastZ", self.lastCentre.z)
    end
end

function RV:loadFromXMLFile(xmlFile)
    local key = TheContractor.SaveKey .. ".roadsideVerges"
    if not hasXMLProperty(xmlFile, key) then
        return
    end
    self.nextOfferId = getXMLInt(xmlFile, key .. "#nextOfferId") or 1
    self.lastPeriodIndex = getXMLInt(xmlFile, key .. "#lastPeriodIndex")
    local x = getXMLFloat(xmlFile, key .. "#lastX")
    local z = getXMLFloat(xmlFile, key .. "#lastZ")
    if x ~= nil and z ~= nil then
        self.lastCentre = { x = x, z = z }
    end
end

-- Nothing of the subsystem's own goes to clients (the jobs carry their
-- verges).
function RV:writeInitialClientState(streamId, connection)
end

function RV:readInitialClientState(streamId, connection)
end

-- Console ---------------------------------------------------------------------------

local function getFruitName(fruitIndex)
    local desc = fruitIndex ~= nil and g_fruitTypeManager:getFruitTypeByIndex(fruitIndex) or nil
    return desc ~= nil and desc.name or tostring(fruitIndex)
end

-- tcDebug vergeScan here and vergeHere: what stands on a verge at a
-- sample (or a section's point), inner to outer on `side`, as an offer
-- reads it (clearBand), now.
function RV.describeObstacles(sample, side, inner, outer)
    local from = TCVergeScan.START_OFFSET
    local hits = RV.look.castRays(sample, side, from, outer + RV.LINE_CLEARANCE)
    local offsets = {}
    for _, hit in ipairs(hits) do
        table.insert(offsets, string.format("%.1f%s", hit.offset, hit.hedge and " hedge" or ""))
    end
    local cleared, reason = RV.clearBand(sample, side, inner, outer, RV.look)
    local _, standing = overlapVerge(sample.x, sample.z, sample.dirX, sample.dirZ, side, from,
        outer + RV.OBSTACLE_OUTER_MARGIN, TCVergeScan.SAMPLE_STEP * 0.5)
    local result
    if reason == "line" then
        result = "left out, a wall, fence or hedge too near the road"
    elseif reason == "water" then
        result = "left out, water too near the road"
    elseif reason == "objects" then
        result = string.format("left out, more than %d things standing on it", RV.MAX_OBSTACLES)
    elseif reason == "trimmed" then
        result = string.format("cut back to %.1f m, short of a wall, fence, hedge or water", cleared)
    else
        result = "clear"
    end
    local water = RV.look.getWaterOffset(sample, side, from, outer + RV.WATER_CLEARANCE)
    return string.format("obstacles: rays hit %d of %d (at %s m), water %s, %d things standing out to %.1f m; verge %.1f-%.1f m %s",
        #hits, RV.OBSTACLE_SLICES, #offsets > 0 and table.concat(offsets, ", ") or "-",
        water ~= nil and string.format("at %.1f m", water) or "none", standing,
        outer + RV.OBSTACLE_OUTER_MARGIN, inner, outer, result)
end

-- tcDebug vergeHere: the farm's verge section nearest (x, z), measured now,
-- where its cells still to cut are, and the ground across the road there.
function RV.consoleHere(farmId, x, z)
    local tc = g_currentMission.TheContractor
    local best, bestJob, bestIndex, bestPoint, bestDistance = nil, nil, nil, nil, math.huge
    for _, job in ipairs(tc.Jobs:getAllJobs(farmId)) do
        if job.verge ~= nil and job.jobType == RV.JOB_TYPE and not job:isTerminal() then
            for index, section in ipairs(job.verge.sections) do
                for _, point in ipairs(section.points) do
                    local distance = (point.x - x) ^ 2 + (point.z - z) ^ 2
                    if distance < bestDistance then
                        best, bestJob, bestIndex, bestPoint, bestDistance = section, job, index, point, distance
                    end
                end
            end
        end
    end
    if best == nil then
        return "vergeHere: your farm has no verge job on"
    end
    RV.ensureCells(bestJob.verge)
    RV.checkSection(best)
    local targets, done = RV.countSection(best)
    local lines = {}
    local sideText = best.side == nil and "both sides" or ("side " .. (best.side < 0 and "A" or "B"))
    table.insert(lines, string.format("Job %d, section %d of %d (%s, %s): %d of %d cells cut (%d%%, done at %d%%), its nearest point %.0f m away at (%.0f, %.0f)",
        bestJob.id, bestIndex, #bestJob.verge.sections, sideText, best.done and "done" or "to cut", done, targets,
        targets > 0 and math.floor(done * 100 / targets) or 100, math.floor(RV.SECTION_DONE_SHARE * 100),
        math.sqrt(bestDistance), bestPoint.x, bestPoint.z))
    -- Cells by side and offset: still to cut / to cut.
    local positions = RV.getCellPositions(best)
    for _, side in ipairs(TCVergeScan.SIDES) do
        local byOffset, offsets = {}, {}
        local blocked = 0
        for i, cell in ipairs(positions) do
            local state = best.cells[i]
            if cell.side == side and state == RV.CELL_BLOCKED then
                blocked = blocked + 1
            elseif cell.side == side and state ~= RV.CELL_NONE then
                local key = string.format("%.2f", cell.offset)
                if byOffset[key] == nil then
                    byOffset[key] = { left = 0, total = 0 }
                    table.insert(offsets, key)
                end
                byOffset[key].total = byOffset[key].total + 1
                if state == RV.CELL_TARGET then
                    byOffset[key].left = byOffset[key].left + 1
                end
            end
        end
        table.sort(offsets, function(a, b) return tonumber(a) < tonumber(b) end)
        local parts = {}
        for _, key in ipairs(offsets) do
            table.insert(parts, string.format("%s m %d/%d", key, byOffset[key].left, byOffset[key].total))
        end
        local band = bestPoint.bands ~= nil and bestPoint.bands[side] or nil
        table.insert(lines, string.format("Side %s: band here %s; still to cut by offset: %s; %d cells left out beside something standing",
            side < 0 and "A" or "B", band ~= nil and string.format("%.1f-%.1f m", band.inner, band.outer) or "none",
            #parts > 0 and table.concat(parts, ", ") or "nothing", blocked))
        if band ~= nil then
            table.insert(lines, "  " .. RV.describeObstacles(bestPoint, side, band.inner, band.outer))
        end
        -- The ground across at the nearest point, from the road's middle out.
        local ground = {}
        for offset = 0.5, 10, 0.5 do
            local gx, gz = bestPoint.x - bestPoint.dirZ * side * offset, bestPoint.z + bestPoint.dirX * side * offset
            local fruitIndex, growthState = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(gx, gz)
            local reading = RV.readCell(gx, gz)
            table.insert(ground, string.format("%.1f %s", offset, fruitIndex ~= nil and
                string.format("%s:%s%s", getFruitName(fruitIndex), tostring(growthState),
                    reading == "ready" and "*" or "") or "-"))
        end
        table.insert(lines, "  ground: " .. table.concat(ground, ", "))
    end
    table.insert(lines, "(offset from the road's middle; still to cut/to cut; crop:growth state, * ready to cut)")
    return table.concat(lines, "\n")
end

function RV.registerConsoleCommands()
    TCConsole.register("debug", "vergeOffer", {
        args = "",
        description = "222: the council's verge cutting offered now, as on the first of May or October",
        run = function(farmId, args)
            if #args > 0 then
                return false
            end
            local text = g_currentMission.TheContractor.RoadsideVerges:makeOffer()
            return text
        end,
    })
    TCConsole.register("debug", "vergeTidy", {
        args = "",
        description = "222: your verge job's cuttings tidied away now, as when it's done, and what lay there",
        run = function(farmId, args)
            if #args > 0 then
                return false
            end
            for _, job in ipairs(g_currentMission.TheContractor.Jobs:getAllJobs(farmId)) do
                if job.verge ~= nil and job.jobType == RV.JOB_TYPE and not job:isTerminal() then
                    return string.format("vergeTidy: job %d, %s", job.id, RV.tidyCuttings(job))
                end
            end
            return "vergeTidy: your farm has no verge job on"
        end,
    })
    TCConsole.register("debug", "vergeHere", {
        args = "",
        description = "222: your verge job's section nearest you, measured now, and the ground across the road there",
        run = function(farmId, args, context)
            if #args > 0 then
                return false
            end
            if not TCConsole.hasPosition(context) then
                return "vergeHere looks at the section nearest you, so it needs a player in the game"
            end
            return RV.consoleHere(farmId, context.x, context.z)
        end,
    })
end
