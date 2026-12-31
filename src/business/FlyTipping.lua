-- Fly-tipping (075), a random event (068): someone has dumped a pile of
-- junk, either just inside an NPC's field by the gate (the farmer offers
-- the job) or on a road's verge (148: the local official offers it, for the
-- council). The player carries the pieces (TCDebris) to a skip the farm has
-- placed (PlaceableTCDisposalSkip), where they disappear. Each piece from a
-- job costs a small tipping fee.
--
-- Which (pick): ROADSIDE_SHARE of hits go to a verge, the rest to a field;
-- if the one rolled has nowhere to go, the other is tried. The console can
-- ask for either, and then gets only that one.
--
-- Which fields (getEligibleFields): owned by nobody (an NPC's) and with no
-- live job for any farm on it. Never the farm's own, never another
-- player's. Any season.
--
-- Which verges (findRoadsideSpot, 148): points on AI road splines
-- (TheContractorFallenTree.sampleRoads), in random order, the pile
-- VERGE_OFFSET out from the road's middle on a random side. Skipped on a
-- bridge, where the verge drops or rises too far from the road (a ditch, a
-- bank), where the ground under the pile is steeper than the last of
-- SLOPE_LIMITS (the flattest spots are taken first, as the fallen tree's
-- are: a pile on a slope rolls away), near another road (a
-- junction), where anything's in the way (walls, hedges, buildings,
-- vehicles, players), with a player within MIN_PLAYER_DISTANCE (nobody sees
-- it appear), or with no field without a live job within the fallen tree's
-- MAX_FIELD_DISTANCE: the nearest names the job ("Roadside by Field 12")
-- and is its field, nothing more (JOB_TYPES' flyTippingRoadside is
-- offField, so the official is its customer, 110). No ruts, and the pieces'
-- own map markers show where it is. Turned down or left to lapse, it costs
-- a little reputation (JOB_TYPES' declineReputation) as well as the usual
-- relationship knock with the official.
--
-- The job (JobGeneration's flyTipping type) is due this month, like 072's
-- plow job, priced per piece. Its pieces are tracked by item uniqueId in
-- job.debrisIds, server-only and saved; taking one to a skip counts it
-- (job.debrisDisposed) and TCJobProgress measures the rest. Whatever's left
-- of the pile goes when the job's over (TCFieldPreparation.clearUpAfterJob),
-- or when the offer is declined or runs out.
--
-- On a field the pile goes on the flattest of the spots planDumpSite could
-- pick (orderSites, the gate's winning a tie).
--
-- The pile settling (issue 40): before anything's offered the pile is
-- dropped as a trial (its pieces aren't saved, TCDebris:getNeedsSaving)
-- and given SETTLE_MS. If a piece has rolled off, or sunk through the
-- ground, it's all taken away and tried on the next spot (a field's next
-- flattest, or another verge away from those tried), up to
-- SETTLE_ATTEMPTS; with none that stays put there's no event. Only the
-- spot that's kept gets its ruts. Saved mid-trial, the incident's still
-- on its dump stage, and starts a new trial after the load. Verges come
-- from road samples well inside the map (TCMapBounds), since the roads run
-- on past its edge.
--
-- The pile stays put (update, server, every DRIFT_CHECK_MS): a job piece
-- lying on the ground more than DRIFT_DISTANCE from its dump site
-- (job.dumpSite, saved and sent to clients) with no vehicle near has
-- rolled off, and goes back on the pile, up to MAX_RETURNS times a session.
-- One that's fallen through the ground goes back wherever it is, and once
-- it's out of returns it's lost (deleted, and off the job's list).
-- One a player has held or strapped this session (handledIds, polled every
-- HANDLED_CHECK_MS) has been moved on purpose, and is left alone. The dump
-- site also has vanilla's contract circle on the map (TCJobHotspots) while
-- the job's live, instead of its field's.
--
-- State: none of its own (handledIds and returnCounts are this session's
-- only). The incident's data is { fieldId }, plus roadside, x, z for a
-- verge (148).

TheContractorFlyTipping = {}
TheContractorFlyTipping_mt = Class(TheContractorFlyTipping)

TheContractorFlyTipping.EVENT_TYPE = "flyTipping"
TheContractorFlyTipping.MESSAGE_KIND = "flyTipping"
-- 112: the body that ends with the customer's name (getCustomerNamedArgs).
TheContractorFlyTipping.NAMED_BODY_KEYS = { tc_flyTipping_offerBody = true }
TheContractorFlyTipping.JOB_TYPE = "flyTipping"
-- 148: the same on a road's verge, for the council.
TheContractorFlyTipping.ROADSIDE_JOB_TYPE = "flyTippingRoadside"
TheContractorFlyTipping.NAMED_BODY_KEYS.tc_flyTipping_roadsideOfferBody = true

-- 148: the share of hits that go to a verge rather than a field.
TheContractorFlyTipping.ROADSIDE_SHARE = 0.5
-- The console's names for the two (tcEvent trigger flyTipping [field|road]).
TheContractorFlyTipping.SITES = { field = "field", road = "road" }

-- About one every couple of years, like joyriders: it's the area's fields
-- that get hit, not the farm's.
TheContractorFlyTipping.RATE_PER_PERIOD = 0.04
TheContractorFlyTipping.COOLDOWN_PERIODS = 4

TheContractorFlyTipping.MIN_PIECES = 10
TheContractorFlyTipping.MAX_PIECES = 30

-- Where the pile lands: TCJoyriderRuts.planDumpSite's spot 4-7 m in from
-- the field's edge, by its gate where it can, with the van's ruts painted in
-- to it and the ground churned up under it, so it can be found from the
-- edge. A field without a boundary falls back to GATE_INSET in from its
-- gate (its teleport point) towards its middle. Metres.
TheContractorFlyTipping.GATE_INSET = 6

-- Per job piece taken to a skip, 1x UK (a landfill gate fee's share for a
-- bulky item), charged through scaleCost. An old ADS part (103) costs the
-- same.
TheContractorFlyTipping.TIPPING_FEE = 5

-- 148: finding a verge (see the header). Metres.
TheContractorFlyTipping.SPOT_TRIES = 120
-- The pile's middle from the road's middle, and how close it may be to any
-- road's middle (a junction's other road).
TheContractorFlyTipping.VERGE_OFFSET = 6
TheContractorFlyTipping.MIN_ROAD_DISTANCE = 5
-- The ground under the spline (a bridge if further), and the verge's
-- against the road's (a ditch or a bank if further).
TheContractorFlyTipping.MAX_ROAD_HEIGHT_GAP = 1.5
TheContractorFlyTipping.MAX_VERGE_STEP = 1
-- The pile's footprint (half its side), and how steep the ground under it
-- may be (rise over run from its middle to a corner): spots up to each
-- limit in turn, the flattest first, never steeper than the last.
TheContractorFlyTipping.PILE_HALF_SIZE = 2
TheContractorFlyTipping.SLOPE_LIMITS = { 0.03, 0.08, 0.15 }
-- The room it needs above the ground.
TheContractorFlyTipping.ROOM_FLOOR = 0.3
TheContractorFlyTipping.ROOM_TOP = 2.5
TheContractorFlyTipping.MIN_PLAYER_DISTANCE = 150

-- The pile staying put (see the header). Real-time ms and metres. A piece
-- higher than ON_GROUND_HEIGHT over the ground (on a trailer) or within
-- NEAR_VEHICLE_DISTANCE of a vehicle (in a bucket, being pushed) isn't
-- rolling.
TheContractorFlyTipping.DRIFT_CHECK_MS = 5000
TheContractorFlyTipping.HANDLED_CHECK_MS = 1000
TheContractorFlyTipping.DRIFT_DISTANCE = 20
TheContractorFlyTipping.ON_GROUND_HEIGHT = 1.5
TheContractorFlyTipping.NEAR_VEHICLE_DISTANCE = 12
TheContractorFlyTipping.MAX_RETURNS = 5
-- Dropped back this far up, as spawnPileAt drops a piece.
TheContractorFlyTipping.RETURN_HEIGHT = 0.6
-- A piece this far under the ground has fallen through the world: it's
-- put back wherever it is, and once it's been put back MAX_RETURNS times
-- it's lost, and leaves the job.
TheContractorFlyTipping.FALLEN_DEPTH = 10

-- The pile settling (issue 40, see the header): real-time ms it's given,
-- how far from the spot a piece may end up (well inside DRIFT_DISTANCE, so
-- the drift check doesn't start on it at once) or under the ground, how
-- many spots are tried, and how far from a tried verge the next is looked
-- for. Metres.
TheContractorFlyTipping.SETTLE_MS = 8000
TheContractorFlyTipping.SETTLE_RADIUS = 10
TheContractorFlyTipping.SETTLE_SINK = 1
TheContractorFlyTipping.SETTLE_ATTEMPTS = 3
TheContractorFlyTipping.TRIED_DISTANCE = 100

table.insert(FinanceStats.statNames, "tcWasteDisposal")
FinanceStats.statNameToIndex["tcWasteDisposal"] = #FinanceStats.statNames

function TheContractorFlyTipping.new()
    local self = {}
    setmetatable(self, TheContractorFlyTipping_mt)

    MoneyType.TC_WASTE_DISPOSAL = MoneyType.register("tcWasteDisposal", "tc_moneyType_wasteDisposal")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1

    -- The pile staying put (server, this session only): item uniqueIds a
    -- player has held or strapped -> true, and how often each has been put
    -- back.
    self.handledIds = {}
    self.returnCounts = {}
    self.driftMs = 0
    self.handledMs = 0
    -- The pile settling (server, this session only): incident id -> trial.
    self.trials = {}

    return self
end

-- Every machine, at load, before the save loads (068).
function TheContractorFlyTipping:register(randomEvents, inbox)
    self.randomEvents = randomEvents
    randomEvents:registerEventType(TheContractorFlyTipping.EVENT_TYPE, {
        l10nKey = "tc_flyTipping_eventName",
        jobTypes = { TheContractorFlyTipping.JOB_TYPE, TheContractorFlyTipping.ROADSIDE_JOB_TYPE },
        cooldownPeriods = TheContractorFlyTipping.COOLDOWN_PERIODS,
        ratePerPeriod = function(farmId)
            return TheContractorFlyTipping.RATE_PER_PERIOD
        end,
        canTrigger = function(farmId)
            return self:pick(farmId, math.random)
        end,
        -- tcEvent trigger flyTipping [field|road]
        console = {
            details = "[field|road]",
            prepareTrigger = function(farmId, details, context)
                return self:prepareConsole(details)
            end,
            clearTrigger = function()
                self.consoleSite = nil
            end,
        },
        stages = {
            { key = "dump", run = function(incident)
                return self:onDump(incident)
            end },
        },
    })

    inbox:registerMessageKind(TheContractorFlyTipping.MESSAGE_KIND, {
        category = "job",
        endsWithJob = true,
        chipTone = "bad",
        -- 112: the offer names the farmer.
        getArgs = function(message)
            return TheContractorInbox.getCustomerNamedArgs(message, TheContractorFlyTipping.NAMED_BODY_KEYS)
        end,
    })
end

-- Fields (server) -------------------------------------------------------------------

function TheContractorFlyTipping:getEligibleFields(farmId)
    local result = {}
    local jobs = g_currentMission.TheContractor.Jobs
    for _, field in ipairs(g_fieldManager:getFields()) do
        local fieldId = field:getId()
        if fieldId ~= nil and field:getOwner() == FarmlandManager.NO_OWNER_FARM_ID and
            not jobs:isFieldProtected(fieldId) and TCSiteClearance.isUsableField(field) then
            table.insert(result, field)
        end
    end
    return result
end

-- A random eligible field's data, or nil.
function TheContractorFlyTipping:pickField(farmId)
    local fields = self:getEligibleFields(farmId)
    if #fields == 0 then
        return nil
    end
    return { fieldId = fields[math.random(1, #fields)]:getId() }
end

-- tcEvent trigger flyTipping [field|road]. Returns nil, or an error.
function TheContractorFlyTipping:prepareConsole(details)
    local site = details[1] ~= nil and TheContractorFlyTipping.SITES[string.lower(details[1])] or nil
    if #details > 1 or (details[1] ~= nil and site == nil) then
        return "Error: flyTipping takes nothing, 'field' or 'road'"
    end
    self.consoleSite = site
    return nil
end

-- canTrigger (068): the incident's starting data, or nil. ROADSIDE_SHARE
-- of the time a verge, else a field, falling back to the other (148). The
-- console's choice has no fallback. 282: never a site whose job the company's
-- turned off (both off is only ever the console). random is for the tests.
function TheContractorFlyTipping:pick(farmId, random)
    if not TCDebris.hasRandomProps() then
        return nil
    end
    local SITES = TheContractorFlyTipping.SITES
    local first = self.consoleSite
    if first == nil then
        first = random() < TheContractorFlyTipping.ROADSIDE_SHARE and SITES.road or SITES.field
    end
    local order = { first }
    if self.consoleSite == nil then
        table.insert(order, first == SITES.road and SITES.field or SITES.road)
    end
    local wantsField = TheContractorJobGeneration.isTypeWanted(farmId, TheContractorFlyTipping.JOB_TYPE)
    local wantsRoad = TheContractorJobGeneration.isTypeWanted(farmId, TheContractorFlyTipping.ROADSIDE_JOB_TYPE)
    if self.consoleSite == nil and wantsField ~= wantsRoad then
        order = { wantsRoad and SITES.road or SITES.field }
    end
    for _, site in ipairs(order) do
        local data
        if site == SITES.road then
            data = self:pickRoadside(random)
        else
            data = self:pickField(farmId)
        end
        if data ~= nil then
            return data
        end
    end
    return nil
end

-- Verges (server, 148) -----------------------------------------------------------------

-- The distance from (x, z) to the nearest road's middle, each sample
-- standing for the stretch of road ROAD_SAMPLE_STEP long through it.
function TheContractorFlyTipping.getRoadDistance(x, z, samples)
    local halfStep = TheContractorFallenTree.ROAD_SAMPLE_STEP * 0.5
    local best = math.huge
    for _, sample in ipairs(samples) do
        local dx, dz = x - sample.x, z - sample.z
        local along = math.max(-halfStep, math.min(halfStep, dx * sample.dirX + dz * sample.dirZ))
        local ex, ez = dx - sample.dirX * along, dz - sample.dirZ * along
        best = math.min(best, math.sqrt(ex * ex + ez * ez))
    end
    return best
end

-- How steep the ground under the pile is: the steepest rise over run from
-- its middle to a corner of its footprint.
function TheContractorFlyTipping.getGroundSlope(x, z)
    local T = TheContractorFlyTipping
    local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    local h = T.PILE_HALF_SIZE
    local run = h * math.sqrt(2)
    local steepest = 0
    for _, corner in ipairs({ { -h, -h }, { h, -h }, { h, h }, { -h, h } }) do
        local cornerY = getTerrainHeightAtWorldPos(g_terrainNode, x + corner[1], 0, z + corner[2])
        steepest = math.max(steepest, math.abs(cornerY - y) / run)
    end
    return steepest
end

-- Which of SLOPE_LIMITS the ground under the pile is within (1 the
-- flattest), or nil if it's steeper than them all.
function TheContractorFlyTipping.getSlopeTier(x, z)
    local slope = TheContractorFlyTipping.getGroundSlope(x, z)
    for tier, limit in ipairs(TheContractorFlyTipping.SLOPE_LIMITS) do
        if slope <= limit then
            return tier
        end
    end
    return nil
end

-- A field's dump sites in the order they're tried (the pile settling): the
-- flattest tier first, each tier in the sites' own order (the gate's lead),
-- then any steeper than SLOPE_LIMITS, the least steep first (the farmer
-- still gets their pile if it stays put).
function TheContractorFlyTipping.orderSites(sites)
    local ranked = {}
    for i, site in ipairs(sites) do
        local tier = TheContractorFlyTipping.getSlopeTier(site.x, site.z)
        table.insert(ranked, { site = site, index = i, tier = tier or math.huge,
            slope = tier == nil and TheContractorFlyTipping.getGroundSlope(site.x, site.z) or 0 })
    end
    table.sort(ranked, function(a, b)
        if a.tier ~= b.tier then
            return a.tier < b.tier
        elseif a.slope ~= b.slope then
            return a.slope < b.slope
        end
        return a.index < b.index
    end)
    local ordered = {}
    for _, entry in ipairs(ranked) do
        table.insert(ordered, entry.site)
    end
    return ordered
end

-- The first site orderSites would try.
function TheContractorFlyTipping.pickFlattestSite(sites)
    return TheContractorFlyTipping.orderSites(sites)[1]
end

-- Whether nothing's in the pile's way: static objects, buildings, trees,
-- vehicles, traffic, dynamic objects, players (the terrain and the road
-- aren't in it).
function TheContractorFlyTipping.hasRoom(x, z, rotY)
    local T = TheContractorFlyTipping
    local mask = CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING + CollisionFlag.TREE +
        CollisionFlag.VEHICLE + CollisionFlag.DYNAMIC_OBJECT + CollisionFlag.TRAFFIC_VEHICLE + CollisionFlag.PLAYER
    local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    local halfHeight = (T.ROOM_TOP - T.ROOM_FLOOR) * 0.5
    local target = { blocked = false }
    function target:onOverlap(node)
        if node ~= g_terrainNode then
            self.blocked = true
            return false
        end
        return true
    end
    overlapBox(x, y + T.ROOM_FLOOR + halfHeight, z, 0, rotY, 0, T.PILE_HALF_SIZE, halfHeight, T.PILE_HALF_SIZE,
        "onOverlap", target, mask, true, true, true, true)
    return not target.blocked
end

local function isNearAny(x, z, points, distance)
    for _, point in ipairs(points) do
        local dx, dz = x - point.x, z - point.z
        if dx * dx + dz * dz < distance * distance then
            return true
        end
    end
    return false
end

-- A verge that will do (see the header), as { x, z, fieldId }, or nil.
-- avoid (optional): { x, z } spots already tried, kept TRIED_DISTANCE from.
-- random is for the tests.
function TheContractorFlyTipping.findRoadsideSpot(random, avoid)
    local T = TheContractorFlyTipping
    local samples = TheContractorFallenTree.sampleRoads()
    local order = {}
    for i = 1, #samples do
        order[i] = samples[i]
    end
    for i = #order, 2, -1 do
        local j = math.min(i, math.floor(random() * i) + 1)
        order[i], order[j] = order[j], order[i]
    end

    -- The cheap checks for every try; the room and a field to name it by
    -- for the flattest tier's spots first.
    local function tryRoom(spot)
        if T.hasRoom(spot.x, spot.z, spot.rotY) then
            local field = TheContractorFallenTree.findNearestField(spot.x, spot.z)
            if field ~= nil then
                return { x = spot.x, z = spot.z, fieldId = field:getId() }
            end
        end
        return nil
    end
    local players = TheContractorFallenTree.getPlayerPositions()
    local byTier = {}
    for i = 1, math.min(T.SPOT_TRIES, #order) do
        local sample = order[i]
        local side = random() < 0.5 and -1 or 1
        -- Square off the road, to one side.
        local x = sample.x - sample.dirZ * side * T.VERGE_OFFSET
        local z = sample.z + sample.dirX * side * T.VERGE_OFFSET
        local roadY = getTerrainHeightAtWorldPos(g_terrainNode, sample.x, 0, sample.z)
        local vergeY = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
        local tier = nil
        if math.abs(roadY - sample.y) <= T.MAX_ROAD_HEIGHT_GAP and
                math.abs(vergeY - roadY) <= T.MAX_VERGE_STEP and
                not isNearAny(x, z, players, T.MIN_PLAYER_DISTANCE) and
                not isNearAny(x, z, avoid or {}, T.TRIED_DISTANCE) and
                T.getRoadDistance(x, z, samples) >= T.MIN_ROAD_DISTANCE then
            tier = T.getSlopeTier(x, z)
        end
        if tier ~= nil then
            local spot = { x = x, z = z, rotY = MathUtil.getYRotationFromDirection(sample.dirX, sample.dirZ) }
            if tier == 1 then
                local found = tryRoom(spot)
                if found ~= nil then
                    return found
                end
            else
                byTier[tier] = byTier[tier] or {}
                table.insert(byTier[tier], spot)
            end
        end
    end
    for tier = 2, #T.SLOPE_LIMITS do
        for _, spot in ipairs(byTier[tier] or {}) do
            local found = tryRoom(spot)
            if found ~= nil then
                return found
            end
        end
    end
    return nil
end

-- A verge's data, or nil.
function TheContractorFlyTipping:pickRoadside(random)
    local spot = TheContractorFlyTipping.findRoadsideSpot(random)
    if spot == nil then
        return nil
    end
    return { fieldId = spot.fieldId, roadside = true, x = spot.x, z = spot.z }
end

-- The fallback spot (see GATE_INSET): in from the field's gate towards its
-- middle (or halfway there, on a field that small).
function TheContractorFlyTipping.getDumpSpot(field)
    local gateX, gateZ = field:getTeleportPosition()
    local centreX, centreZ = field:getCenterOfFieldWorldPosition()
    local dx, dz = centreX - gateX, centreZ - gateZ
    local distance = math.sqrt(dx * dx + dz * dz)
    if distance < 0.01 then
        return gateX, gateZ
    end
    local inset = math.min(TheContractorFlyTipping.GATE_INSET, distance * 0.5)
    return gateX + dx / distance * inset, gateZ + dz / distance * inset
end

-- Stages (server) ---------------------------------------------------------------------

-- The dump (issue 40): the pile's dropped on the first spot as a trial
-- (its pieces aren't saved) and the stage waits. update gives it SETTLE_MS;
-- if every piece is still on the spot it's the job's pile (offerPile), else
-- it's taken away and the next spot tried, up to SETTLE_ATTEMPTS, and with
-- none left that stays put there's no event.
function TheContractorFlyTipping:onDump(incident)
    local tc = g_currentMission.TheContractor
    local data = incident.data
    local field = g_fieldManager:getFieldById(data.fieldId)
    -- Someone may have taken a job on it since the roll (a load in between).
    if field == nil or tc.Jobs:isFieldProtected(data.fieldId) then
        return TheContractorRandomEvents.DONE
    end
    -- 156: or the crop's grown too tall to find anything in.
    if not data.roadside and not TCSiteClearance.isUsableField(field) then
        TCLog.info("TheContractor: farm %d incident %d: field %d's crop is too tall to fly-tip in now",
            incident.farmId, incident.id, data.fieldId)
        return TheContractorRandomEvents.DONE
    end
    if not self:startTrial(incident) then
        return TheContractorRandomEvents.DONE
    end
    return TheContractorRandomEvents.WAIT
end

-- Server: a new trial for the incident, its first pile down. False if
-- there's nowhere to put it or nothing was dropped.
function TheContractorFlyTipping:startTrial(incident)
    local trial = {
        count = math.random(TheContractorFlyTipping.MIN_PIECES, TheContractorFlyTipping.MAX_PIECES),
        attempt = 0,
        tried = {},
        elapsedMs = 0,
        pieces = {},
    }
    if not incident.data.roadside then
        local field = g_fieldManager:getFieldById(incident.data.fieldId)
        trial.sites = TheContractorFlyTipping.orderSites(TCSiteClearance.planDumpSites(field))
        if #trial.sites == 0 then
            -- No boundary: in from the gate.
            local x, z = TheContractorFlyTipping.getDumpSpot(field)
            trial.sites = { { x = x, z = z, isGateSpot = true } }
        end
    end
    self.trials[incident.id] = trial
    if not self:dropTrialPile(incident, trial) then
        self.trials[incident.id] = nil
        return false
    end
    return true
end

-- The next spot to try, as { x, z, ... }, or nil: a field's from its list,
-- a verge the one rolled first and then another found away from those tried
-- (the incident's data follows it: its spot and the field naming it).
function TheContractorFlyTipping:nextTrialSite(incident, trial)
    local data = incident.data
    if not data.roadside then
        return trial.sites[trial.attempt]
    end
    if trial.attempt == 1 then
        return { x = data.x, z = data.z }
    end
    local spot = TheContractorFlyTipping.findRoadsideSpot(math.random, trial.tried)
    if spot == nil then
        return nil
    end
    data.x, data.z, data.fieldId = spot.x, spot.z, spot.fieldId
    return spot
end

-- Drops the trial's pile on the next spot. False with no spot left, no
-- attempt left, or nothing dropped.
function TheContractorFlyTipping:dropTrialPile(incident, trial)
    trial.attempt = trial.attempt + 1
    if trial.attempt > TheContractorFlyTipping.SETTLE_ATTEMPTS then
        return false
    end
    local site = self:nextTrialSite(incident, trial)
    if site == nil then
        return false
    end
    table.insert(trial.tried, { x = site.x, z = site.z })
    trial.site = site
    trial.elapsedMs = 0
    trial.pieces = TCDebris.spawnPileAt(site.x, site.z, trial.count, incident.farmId)
    for _, debris in ipairs(trial.pieces) do
        debris.isTrial = true
    end
    TCLog.info("TheContractor: farm %d incident %d: trying a pile of %d at (%.0f, %.0f), try %d of %d",
        incident.farmId, incident.id, #trial.pieces, site.x, site.z, trial.attempt,
        TheContractorFlyTipping.SETTLE_ATTEMPTS)
    return #trial.pieces > 0
end

local function deletePieces(pieces)
    for _, debris in ipairs(pieces) do
        if not debris.isDeleted then
            debris:delete()
        end
    end
end

-- Whether every piece has stayed on the spot (x, z): none gone, none
-- further than SETTLE_RADIUS from it, none sunk into the ground.
function TheContractorFlyTipping.isPileSettled(pieces, x, z)
    local T = TheContractorFlyTipping
    for _, debris in ipairs(pieces) do
        if debris.isDeleted or debris.nodeId == nil or debris.nodeId == 0 then
            return false
        end
        local px, py, pz = getWorldTranslation(debris.nodeId)
        local dx, dz = px - x, pz - z
        if dx * dx + dz * dz > T.SETTLE_RADIUS * T.SETTLE_RADIUS then
            return false
        end
        if py < getTerrainHeightAtWorldPos(g_terrainNode, px, 0, pz) - T.SETTLE_SINK then
            return false
        end
    end
    return true
end

-- Server, every frame from update: each trial's pile judged once it's had
-- SETTLE_MS. An incident waiting on its dump with no trial (a load since:
-- the trial's pieces weren't saved) gets a new one.
function TheContractorFlyTipping:updateTrials(dt)
    local randomEvents = self.randomEvents
    if randomEvents == nil then
        return
    end
    for id, trial in pairs(self.trials) do
        local incident = randomEvents.incidents[id]
        if incident == nil then
            -- Closed some other way (its farm deleted).
            deletePieces(trial.pieces)
            self.trials[id] = nil
        else
            trial.elapsedMs = trial.elapsedMs + dt
            if trial.elapsedMs >= TheContractorFlyTipping.SETTLE_MS then
                self:judgeTrial(incident, trial)
            end
        end
    end
    for _, incident in pairs(randomEvents.incidents) do
        if incident.eventType == TheContractorFlyTipping.EVENT_TYPE and incident.stage == "dump" and
                self.trials[incident.id] == nil then
            TCLog.info("TheContractor: farm %d incident %d: its pile was still settling at the save, trying again",
                incident.farmId, incident.id)
            if not self:startTrial(incident) then
                randomEvents:closeIncident(incident)
            end
        end
    end
end

-- The pile's had its time: the job's if it stayed put, else the next spot.
function TheContractorFlyTipping:judgeTrial(incident, trial)
    local site = trial.site
    if TheContractorFlyTipping.isPileSettled(trial.pieces, site.x, site.z) then
        self.trials[incident.id] = nil
        for _, debris in ipairs(trial.pieces) do
            debris.isTrial = nil
        end
        self:offerPile(incident, trial)
        self.randomEvents:closeIncident(incident)
        return
    end
    TCLog.info("TheContractor: farm %d incident %d: the pile at (%.0f, %.0f) didn't stay put",
        incident.farmId, incident.id, site.x, site.z)
    deletePieces(trial.pieces)
    trial.pieces = {}
    if not self:dropTrialPile(incident, trial) then
        deletePieces(trial.pieces)
        self.trials[incident.id] = nil
        TCLog.info("TheContractor: farm %d incident %d: nowhere the pile stays put, no fly-tipping",
            incident.farmId, incident.id)
        self.randomEvents:closeIncident(incident)
    end
end

-- A settled pile becomes the job: a field's site gets its ruts, and the
-- offer goes out.
function TheContractorFlyTipping:offerPile(incident, trial)
    local tc = g_currentMission.TheContractor
    local data = incident.data
    local field = g_fieldManager:getFieldById(data.fieldId)
    local pieces = trial.pieces
    local x, z = trial.site.x, trial.site.z
    if field == nil or tc.Jobs:isFieldProtected(data.fieldId) then
        -- Taken for something else while it settled.
        deletePieces(pieces)
        return
    end
    if not data.roadside and not trial.site.isGateSpot then
        TCSiteClearance.paintPlannedDumpSite(field, trial.site)
    end

    local jobType = data.roadside and TheContractorFlyTipping.ROADSIDE_JOB_TYPE or TheContractorFlyTipping.JOB_TYPE
    local job = tc.JobGeneration:createJobOnField(incident.farmId, jobType, field, true, #pieces, { x = x, z = z })
    if job == nil then
        deletePieces(pieces)
        TCLog.info("TheContractor: farm %d incident %d: fly-tipping by field %d, but no job could be dated",
            incident.farmId, incident.id, data.fieldId)
        return
    end
    for _, debris in ipairs(pieces) do
        table.insert(job.debrisIds, debris:getUniqueId())
    end
    job.workTotal = #pieces

    local titleKey, bodyKey = "tc_flyTipping_offerTitle", "tc_flyTipping_offerBody"
    if data.roadside then
        titleKey, bodyKey = "tc_flyTipping_roadsideOfferTitle", "tc_flyTipping_roadsideOfferBody"
    end
    tc.Inbox:postMessage(incident.farmId, TheContractorFlyTipping.MESSAGE_KIND, titleKey,
        bodyKey, { TCFieldIds.getName(data.fieldId), #pieces }, nil,
        { incidentId = incident.id, jobId = job.id })
    TCLog.info("TheContractor: farm %d incident %d: %d pieces fly-tipped %s field %d, job %d offered",
        incident.farmId, incident.id, #pieces, data.roadside and "on the verge by" or "on", data.fieldId, job.id)
end

-- Disposal (server) -------------------------------------------------------------------

-- The live (not finished) job a piece of debris belongs to, or nil.
function TheContractorFlyTipping:getJobForDebris(debris)
    local uniqueId = debris:getUniqueId()
    if uniqueId == nil then
        return nil, nil
    end
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(g_currentMission.TheContractor.Jobs:getAllJobs(farm.farmId)) do
            if job.debrisIds ~= nil and not job:isTerminal() then
                for i, id in ipairs(job.debrisIds) do
                    if id == uniqueId then
                        return job, i
                    end
                end
            end
        end
    end
    return nil, nil
end

-- The tipping fee for one piece, at today's prices.
function TheContractorFlyTipping.getTippingFee()
    return g_currentMission.TheContractor.Settings:scaleCost(TheContractorFlyTipping.TIPPING_FEE)
end

-- A skip took a piece: it counts towards its job (and costs the job's farm
-- the tipping fee), then it's gone. Debris from no job goes for nothing.
function TheContractorFlyTipping:disposeDebris(debris)
    local job, index = self:getJobForDebris(debris)
    if job ~= nil then
        table.remove(job.debrisIds, index)
        job.debrisDisposed = job.debrisDisposed + 1
        local fee = TheContractorFlyTipping.getTippingFee()
        if fee > 0 then
            g_currentMission:addMoney(-fee, job.farmId, MoneyType.TC_WASTE_DISPOSAL, true, true)
            g_currentMission.TheContractor.Finances:recordDisposal(job.farmId, fee)
        end
        TCLog.info("TheContractor: farm %d job %d: debris taken to a skip (%d taken, %d left), fee %.0f",
            job.farmId, job.id, job.debrisDisposed, #job.debrisIds, fee)
    end
    debris:delete()
    return job
end

-- A skip took an old part a replacement left (103, TCADSStock.isUsedPart):
-- its owner pays the tipping fee, then it's gone. Selling it to a dealer
-- through ADS stays the other way out. Returns the fee charged.
function TheContractorFlyTipping:disposeUsedPart(part)
    local farmId = part.getOwnerFarmId ~= nil and part:getOwnerFarmId() or nil
    local fee = 0
    if farmId ~= nil and farmId ~= FarmManager.SPECTATOR_FARM_ID then
        fee = TheContractorFlyTipping.getTippingFee()
        if fee > 0 then
            g_currentMission:addMoney(-fee, farmId, MoneyType.TC_WASTE_DISPOSAL, true, true)
            g_currentMission.TheContractor.Finances:recordDisposal(farmId, fee)
        end
    end
    TCLog.info("TheContractor: farm %s: old part %s taken to a skip, fee %.0f", tostring(farmId),
        part.getName ~= nil and part:getName() or "?", fee)
    part:delete()
    return fee
end

-- The pile staying put (server, 075) ----------------------------------------------------

-- Every frame from TheContractor:update. Cheap: a handful of jobs, each a
-- pile of at most MAX_PIECES.
function TheContractorFlyTipping:update(dt)
    if not g_currentMission:getIsServer() then
        return
    end
    self:updateTrials(dt)
    local T = TheContractorFlyTipping
    self.handledMs = self.handledMs + dt
    self.driftMs = self.driftMs + dt
    if self.handledMs < T.HANDLED_CHECK_MS and self.driftMs < T.DRIFT_CHECK_MS then
        return
    end
    local checkHandled = self.handledMs >= T.HANDLED_CHECK_MS
    local checkDrift = self.driftMs >= T.DRIFT_CHECK_MS
    if checkHandled then
        self.handledMs = 0
    end
    if checkDrift then
        self.driftMs = 0
    end
    for _, piece in ipairs(self:getLivePieces()) do
        if checkHandled then
            self:noteHandled(piece.debris)
        end
        if checkDrift and not self:loseIfFallenThrough(piece.job, piece.debris) then
            self:returnIfDrifted(piece.job, piece.debris)
        end
    end
end

-- Every job piece still lying about on a live job with a dump site, as
-- { job, debris }.
function TheContractorFlyTipping:getLivePieces()
    local pieces = {}
    local tc = g_currentMission.TheContractor
    if tc ~= nil and tc.Jobs ~= nil and g_currentMission.itemSystem ~= nil then
        for _, farm in ipairs(g_farmManager:getFarms()) do
            for _, job in ipairs(tc.Jobs:getAllJobs(farm.farmId)) do
                if job.dumpSite ~= nil and job.debrisIds ~= nil and #job.debrisIds > 0 and not job:isTerminal() then
                    for _, uniqueId in ipairs(job.debrisIds) do
                        local debris = g_currentMission.itemSystem:getItemByUniqueId(uniqueId)
                        if debris ~= nil and not debris.isDeleted and debris.nodeId ~= nil and debris.nodeId ~= 0 then
                            table.insert(pieces, { job = job, debris = debris })
                        end
                    end
                end
            end
        end
    end
    return pieces
end

-- A piece in a player's hands, strapped or on a fork has been moved on
-- purpose: it's never put back this session.
function TheContractorFlyTipping:noteHandled(debris)
    local uniqueId = debris:getUniqueId()
    if uniqueId ~= nil and (TCDebris.isHeld(debris) or not debris:getIsFree()) then
        self.handledIds[uniqueId] = true
    end
end

-- Whether a vehicle stands within distance of (x, z).
function TheContractorFlyTipping.isVehicleNear(x, z, distance)
    local vehicleSystem = g_currentMission.vehicleSystem
    if vehicleSystem == nil or vehicleSystem.vehicles == nil then
        return false
    end
    for _, vehicle in ipairs(vehicleSystem.vehicles) do
        if vehicle.rootNode ~= nil and vehicle.rootNode ~= 0 then
            local vx, _, vz = getWorldTranslation(vehicle.rootNode)
            local dx, dz = vx - x, vz - z
            if dx * dx + dz * dz < distance * distance then
                return true
            end
        end
    end
    return false
end

-- Whether this piece has rolled off its pile (see the header): on the
-- ground, too far from the dump site, nobody's moved it and no vehicle's
-- by it.
function TheContractorFlyTipping:hasDrifted(job, debris)
    local T = TheContractorFlyTipping
    local uniqueId = debris:getUniqueId()
    if uniqueId == nil or self.handledIds[uniqueId] or (self.returnCounts[uniqueId] or 0) >= T.MAX_RETURNS then
        return false
    end
    if TCDebris.isHeld(debris) or not debris:getIsFree() then
        return false
    end
    if T.hasFallenThrough(debris) then
        return true
    end
    local x, y, z = getWorldTranslation(debris.nodeId)
    local dx, dz = x - job.dumpSite.x, z - job.dumpSite.z
    if dx * dx + dz * dz <= T.DRIFT_DISTANCE * T.DRIFT_DISTANCE then
        return false
    end
    if y - getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z) > T.ON_GROUND_HEIGHT then
        return false
    end
    return not T.isVehicleNear(x, z, T.NEAR_VEHICLE_DISTANCE)
end

-- Whether a piece is FALLEN_DEPTH or more under the ground: through it,
-- and falling.
function TheContractorFlyTipping.hasFallenThrough(debris)
    local x, y, z = getWorldTranslation(debris.nodeId)
    return y < getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z) - TheContractorFlyTipping.FALLEN_DEPTH
end

-- A piece that's fallen through the world (hasFallenThrough)
-- and been put back as often as it will be is lost: it's deleted and
-- leaves the job, so the rest can still finish it (TCJobProgress counts
-- only the pieces there are).
function TheContractorFlyTipping:loseIfFallenThrough(job, debris)
    local T = TheContractorFlyTipping
    local uniqueId = debris:getUniqueId()
    if uniqueId == nil or (self.returnCounts[uniqueId] or 0) < T.MAX_RETURNS then
        return false
    end
    if not T.hasFallenThrough(debris) then
        return false
    end
    local x, _, z = getWorldTranslation(debris.nodeId)
    for i, id in ipairs(job.debrisIds) do
        if id == uniqueId then
            table.remove(job.debrisIds, i)
            break
        end
    end
    debris:delete()
    TCLog.warning("TheContractor: farm %d job %d: debris %s fell through the world at (%.0f, %.0f), lost (%d left)",
        job.farmId, job.id, tostring(uniqueId), x, z, #job.debrisIds)
    return true
end

-- Puts a piece that's rolled off back on its pile, dropped as spawnPileAt
-- drops one, still, and tells clients (PhysicsObject's sync).
function TheContractorFlyTipping:returnIfDrifted(job, debris)
    if not self:hasDrifted(job, debris) then
        return false
    end
    local T = TheContractorFlyTipping
    local uniqueId = debris:getUniqueId()
    self.returnCounts[uniqueId] = (self.returnCounts[uniqueId] or 0) + 1
    local fromX, _, fromZ = getWorldTranslation(debris.nodeId)
    local x = job.dumpSite.x + (math.random() - 0.5) * TCDebris.PILE_SPREAD
    local z = job.dumpSite.z + (math.random() - 0.5) * TCDebris.PILE_SPREAD
    local y = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z) + T.RETURN_HEIGHT
    local qx, qy, qz, qw = getWorldQuaternion(debris.nodeId)
    debris:setWorldPositionQuaternion(x, y, z, qx, qy, qz, qw, true)
    setLinearVelocity(debris.nodeId, 0, 0, 0)
    setAngularVelocity(debris.nodeId, 0, 0, 0)
    debris:wakeUp()
    TCLog.info("TheContractor: farm %d job %d: debris %s rolled off to (%.0f, %.0f), put back on the pile (%d of %d)",
        job.farmId, job.id, tostring(uniqueId), fromX, fromZ, self.returnCounts[uniqueId], T.MAX_RETURNS)
    return true
end
