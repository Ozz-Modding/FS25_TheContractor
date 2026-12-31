-- Protest outside the farm (151), a random event (068): a gimmick and a
-- minor annoyance, with no consequences. Locals stand in groups on the
-- roads near the farm's base, holding placards, from 07:00 to 19:00 for
-- one day. The local official (110) warns the farm the evening before.
--
-- When: about once every 24 months by chance (RATE_PER_PERIOD, no
-- cooldown, so two in a year can happen), rolled the evening before
-- (TRIGGER_HOURS) for the next day. Never in winter, never on a day an
-- auction's crowd is up (137: the sale day to its collection days, for the
-- frame rate), and never two on one day (any farm).
--
-- Where (pick): the farm's base, the middle of the farmland with most of
-- its own yard buildings (TCProtestLayout.findBase); GROUPS_MIN-GROUPS_MAX
-- groups on the road samples near it (TCProtestLayout.pickSpots), each a
-- round crowd on the road's middle (isSpotUsable rules out bridges, slopes
-- and walls). The farm with no buildings has no protest.
--
-- Stages: notice posts the official's warning (Show on map) and waits; the
-- server moves it on to out at TCProtestLayout.START_HOUR on the day and
-- closes it at END_HOUR (checkIncidents). Everyone's there while it's out. TCProtestCrowd shows the people, placards,
-- collision and map markers on every machine from the incident's synced
-- data while it's out.
--
-- tcEvent trigger protest now: the protest goes out today, straight away,
-- whatever the hour or season; it ends at the next day change (or tcDebug
-- protest clear).
--
-- While it's out, the farm's crews take TRAVEL_DELAY_MINUTES longer to
-- reach a job (Dispatch) and to get back from one (Cooldown), each with a
-- notification (notifyDelay). It's shared out by the groups still there.
--
-- Sending a group off (281): a player spreading slurry or manure within
-- TCProtestLayout.NEAR_DISTANCE of a group sends that group home, with a
-- notification and nothing else to it. Under COVERED_DISTANCE it covers
-- them: they still go, but the official writes about the complaints and
-- thinks COVERED_LOSS less of the farm. Both count at once, so a group sent
-- off can still be covered, until it's gone.
-- The farm of whoever's driving gets it all, whichever farm the protest is
-- about; a hired worker or AI helper spreading by the road does nothing.
-- Vanilla won't let a spreader work on a road (nobody's land), so it's
-- allowed within SPREAD_REACH of a group, off any field
-- (getIsAccessibleAtWorldPosition). They walk off along the road, away from
-- the spreader (the server finds the way, as only it has the road splines),
-- until nobody's looking (TCProtestCrowd).
--
-- State: none of its own. The incident's data is { day, seed, baseX,
-- baseZ, forced, groupCount, g<n>_x/_z/_dirX/_dirZ/_count/_result/_route }
-- (TCProtestLayout.getGroups).

TheContractorProtest = {}
TheContractorProtest_mt = Class(TheContractorProtest)

TheContractorProtest.EVENT_TYPE = "protest"
TheContractorProtest.MESSAGE_KIND = "protest"
TheContractorProtest.SHOW_ON_MAP_ACTION = { key = "showOnMap", textKey = "tc_protest_showOnMap" }

-- On average one every 24 months.
TheContractorProtest.RATE_PER_PERIOD = 1 / 24
-- Rolled at the day change, triggered (the warning) that evening.
TheContractorProtest.TRIGGER_HOURS = { 18, 21 }

TheContractorProtest.STAGE = {
    NOTICE = "notice",
    OUT = "out",
}
-- The warning stays in the inbox this many days.
TheContractorProtest.MESSAGE_DAYS = 2
TheContractorProtest.CHECK_INTERVAL_MS = 1000
-- While one's out, a crew's trip out to a job and back each take this many
-- in-game minutes longer (getTravelDelayMinutes), with a notification.
TheContractorProtest.TRAVEL_DELAY_MINUTES = 15

-- 281: what covering a group in it costs with the official, and their
-- message about it.
TheContractorProtest.COVERED_LOSS = 10
TheContractorProtest.COVERED_REASON = "protestCovered"
TheContractorProtest.COVERED_MESSAGE_KIND = "protestCovered"
-- A spreader works on anyone's land (but a field) this near one of
-- them (metres), so it's already running once it's in reach.
TheContractorProtest.SPREAD_REACH = 25
TheContractorProtest.SPREAD_FILL_TYPES = { "LIQUIDMANURE", "MANURE" }

-- A spot (isSpotUsable, metres; the road's middle): the spline within MAX_ROAD_HEIGHT_GAP of
-- the ground (else a bridge); the ground within MAX_GROUND_STEP of the
-- middle's GROUND_REACH along the road and either side; and nothing solid
-- (walls, buildings, trees) within ROOM_HALF_ACROSS of the middle,
-- ROOM_HALF_ALONG along it, ROOM_FLOOR to ROOM_TOP up.
TheContractorProtest.MAX_ROAD_HEIGHT_GAP = 1.5
TheContractorProtest.GROUND_REACH = 6
TheContractorProtest.MAX_GROUND_STEP = 1.0
TheContractorProtest.ROOM_HALF_ACROSS = 3
TheContractorProtest.ROOM_HALF_ALONG = 5
TheContractorProtest.ROOM_FLOOR = 0.3
TheContractorProtest.ROOM_TOP = 2.5
-- Seeds below 2^24, so they go over the wire (Float32) exactly.
TheContractorProtest.MAX_SEED = 9999999

local ROOM_MASK = CollisionFlag ~= nil and (CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING +
    CollisionFlag.TREE) or 0

function TheContractorProtest.new()
    local self = {}
    setmetatable(self, TheContractorProtest_mt)
    -- tcEvent trigger protest now: the next one goes out today. Server,
    -- not saved.
    self.consoleNow = false
    self.checkMs = 0
    return self
end

-- Every machine, at load, before the save loads (068).
function TheContractorProtest:register(randomEvents, inbox)
    self.randomEvents = randomEvents
    local STAGE = TheContractorProtest.STAGE

    randomEvents:registerEventType(TheContractorProtest.EVENT_TYPE, {
        l10nKey = "tc_protest_eventName",
        ratePerPeriod = function(farmId)
            return TheContractorProtest.RATE_PER_PERIOD
        end,
        triggerHours = TheContractorProtest.TRIGGER_HOURS,
        canTrigger = function(farmId)
            return self:pick(farmId, math.random)
        end,
        -- tcEvent trigger protest [now]
        console = {
            details = "[now]",
            prepareTrigger = function(farmId, details, context)
                return self:prepareConsole(details)
            end,
            clearTrigger = function()
                self.consoleNow = false
            end,
        },
        stages = {
            { key = STAGE.NOTICE, run = function(incident)
                return self:onNotice(incident)
            end },
            { key = STAGE.OUT, run = function(incident)
                TCLog.info("TheContractor: farm %d incident %d: the protest is out", incident.farmId, incident.id)
                return TheContractorRandomEvents.WAIT
            end },
        },
    })

    inbox:registerMessageKind(TheContractorProtest.MESSAGE_KIND, {
        category = "message",
        chipTone = "warn",
        fromFarmer = true,
        getArgs = function(message)
            return TheContractorProtest.getMessageArgs(message)
        end,
        onClientAction = function(message, actionKey)
            if actionKey ~= TheContractorProtest.SHOW_ON_MAP_ACTION.key then
                return false
            end
            TCProtestCrowd.showOnMap(message.payload.incidentId)
            return true
        end,
    })
    inbox:registerMessageKind(TheContractorProtest.COVERED_MESSAGE_KIND, {
        category = "message",
        chipTone = "warn",
        fromFarmer = true,
    })
end

-- The warning's args, worked out live: the official's name as it is now.
function TheContractorProtest.getMessageArgs(message)
    local farmers = g_currentMission.TheContractor.Farmers
    local person = farmers ~= nil and farmers:getPerson(message.payload.farmerId) or nil
    return { person ~= nil and person.name or g_i18n:getText("tc_protest_councilName") }
end

-- tcEvent trigger protest [now]. Returns nil, or an error.
function TheContractorProtest:prepareConsole(details)
    if #details > 1 or (details[1] ~= nil and string.lower(details[1]) ~= "now") then
        return "Error: protest takes nothing or 'now'"
    end
    self.consoleNow = details[1] ~= nil
    return nil
end

-- Queries (every machine) ---------------------------------------------------------------

-- Every open protest incident (any farm), oldest first.
function TheContractorProtest.getIncidents()
    local tc = g_currentMission.TheContractor
    local result = {}
    if tc == nil or tc.RandomEvents == nil then
        return result
    end
    for _, incident in pairs(tc.RandomEvents.incidents) do
        if incident.eventType == TheContractorProtest.EVENT_TYPE then
            table.insert(result, incident)
        end
    end
    table.sort(result, function(a, b)
        return a.id < b.id
    end)
    return result
end

function TheContractorProtest.isOut(incident)
    return incident.stage == TheContractorProtest.STAGE.OUT
end

-- What a protest adds to a crew's trip out (Dispatch's
-- TRANSPORT_WAIT_FACTORS) or back (Cooldown's BUFFER_FACTORS), in minutes:
-- TRAVEL_DELAY_MINUTES while the job's farm has one out, less the share of
-- its groups that have been sent off (281), else 0.
function TheContractorProtest.getTravelDelayMinutes(job)
    for _, incident in ipairs(TheContractorProtest.getIncidents()) do
        if incident.farmId == job.farmId and TheContractorProtest.isOut(incident) then
            local left, total = 0, 0
            for _, group in ipairs(TCProtestLayout.getGroups(incident.data)) do
                total = total + 1
                left = left + (group.result == nil and 1 or 0)
            end
            return total > 0 and math.floor(TheContractorProtest.TRAVEL_DELAY_MINUTES * left / total + 0.5) or 0
        end
    end
    return 0
end

-- Server: tells the job's farm a protest has slowed its crew's trip
-- (isReturn: the trip back), if it has.
function TheContractorProtest.notifyDelay(job, isReturn)
    local minutes = TheContractorProtest.getTravelDelayMinutes(job)
    if minutes <= 0 then
        return
    end
    TCLog.info("TheContractor: farm %d job %d: the protest adds %d min to the trip %s", job.farmId, job.id, minutes,
        isReturn and "back" or "out")
    TCProtestDelayEvent.showNotification(job.farmId, job.id, minutes, isReturn)
    if g_server ~= nil then
        g_server:broadcastEvent(TCProtestDelayEvent.new(job.farmId, job.id, minutes, isReturn))
    end
end

-- Whether any farm has a protest on that day.
function TheContractorProtest.hasProtestOn(day)
    for _, incident in ipairs(TheContractorProtest.getIncidents()) do
        if incident.data.day == day then
            return true
        end
    end
    return false
end

-- Picking (server) ----------------------------------------------------------------------

-- The farm's own buildings, for TCProtestLayout.findBase: { farmlandId, x,
-- z, isYard }.
function TheContractorProtest.getFarmBuildings(farmId)
    local buildings = {}
    local placeableSystem = g_currentMission.placeableSystem
    for _, placeable in ipairs(placeableSystem ~= nil and placeableSystem.placeables or {}) do
        if not placeable.isDeleted and not placeable.isDeleting and placeable.getOwnerFarmId ~= nil and
                placeable:getOwnerFarmId() == farmId and placeable.getPosition ~= nil then
            local storeItem = placeable.storeItem
            local category = string.upper(storeItem ~= nil and storeItem.categoryName or "UNKNOWN")
            local x, _, z = placeable:getPosition()
            table.insert(buildings, {
                farmlandId = placeable.getFarmlandId ~= nil and placeable:getFarmlandId() or 0,
                x = x,
                z = z,
                isYard = TheContractorYards.isYardCategory(category),
            })
        end
    end
    return buildings
end

local function terrainY(x, z)
    return getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
end

-- Whether a road sample will take a group (engine checks; see the header).
function TheContractorProtest.isSpotUsable(sample)
    local T = TheContractorProtest
    local y = terrainY(sample.x, sample.z)
    if math.abs(y - sample.y) > T.MAX_ROAD_HEIGHT_GAP then
        return false
    end
    local reach = T.GROUND_REACH
    local rightX, rightZ = sample.dirZ, -sample.dirX
    for _, offset in ipairs({ { reach, 0 }, { -reach, 0 }, { 0, reach * 0.5 }, { 0, -reach * 0.5 } }) do
        local x = sample.x + sample.dirX * offset[1] + rightX * offset[2]
        local z = sample.z + sample.dirZ * offset[1] + rightZ * offset[2]
        if math.abs(terrainY(x, z) - y) > T.MAX_GROUND_STEP then
            return false
        end
    end
    local target = { blocked = false }
    function target:onOverlap(node)
        if node ~= g_terrainNode then
            self.blocked = true
            return false
        end
        return true
    end
    local halfHeight = (T.ROOM_TOP - T.ROOM_FLOOR) * 0.5
    overlapBox(sample.x, y + T.ROOM_FLOOR + halfHeight, sample.z, 0,
        MathUtil.getYRotationFromDirection(sample.dirX, sample.dirZ), 0, T.ROOM_HALF_ACROSS, halfHeight,
        T.ROOM_HALF_ALONG, "onOverlap", target, ROOM_MASK, true, true, true, true)
    return not target.blocked
end

local function getToday()
    return g_currentMission.environment.currentMonotonicDay
end

-- canTrigger (068): the incident's starting data, or nil. random is
-- math.random, or the tests' (random() and random(m, n)).
function TheContractorProtest:pick(farmId, random)
    local T = TheContractorProtest
    local L = TCProtestLayout
    local tc = g_currentMission.TheContractor
    local forced = self.consoleNow == true
    local day = forced and getToday() or getToday() + 1

    if not forced and Season ~= nil and TCCalendar.getSeasonAtDay(day) == Season.WINTER then
        return nil
    end
    if T.hasProtestOn(day) then
        return nil
    end
    -- 163: never on a day out's crowd day (an auction's, whatever the kind).
    if tc.PublicEvents ~= nil and tc.PublicEvents:clashesWithCrowdDay(day) then
        return nil
    end

    local baseX, baseZ = L.findBase(T.getFarmBuildings(farmId))
    if baseX == nil then
        return nil
    end
    local samples = TheContractorFallenTree.sampleRoads()
    local spots = L.pickSpots(samples, baseX, baseZ, random(L.GROUPS_MIN, L.GROUPS_MAX), T.isSpotUsable)
    if #spots == 0 then
        return nil
    end
    local groups = {}
    for _, spot in ipairs(spots) do
        table.insert(groups, L.makeGroup(spot, samples, baseX, baseZ, random(L.PEOPLE_MIN, L.PEOPLE_MAX)))
    end
    local data = {
        day = day,
        seed = random(1, T.MAX_SEED),
        baseX = baseX,
        baseZ = baseZ,
        forced = forced,
    }
    L.setGroups(data, groups)
    return data
end

-- Stages (server) -----------------------------------------------------------------------

function TheContractorProtest:onNotice(incident)
    if incident.data.forced then
        return TheContractorProtest.STAGE.OUT
    end
    local tc = g_currentMission.TheContractor
    local official = tc.Farmers ~= nil and tc.Farmers:getOfficial() or nil
    tc.Inbox:postMessage(incident.farmId, TheContractorProtest.MESSAGE_KIND, "tc_protest_noticeTitle",
        "tc_protest_noticeBody", {}, { TheContractorProtest.SHOW_ON_MAP_ACTION, TheContractorInbox.DISMISS_ACTION },
        { incidentId = incident.id, farmerId = official ~= nil and official.id or nil },
        TheContractorProtest.MESSAGE_DAYS)
    TCLog.info("TheContractor: farm %d incident %d: protest set for day %d, %d groups", incident.farmId, incident.id,
        incident.data.day, incident.data.groupCount or 0)
    return TheContractorRandomEvents.WAIT
end

-- What should happen to a protest now: "out" (go out), "close" or nil
-- (nothing), from the day and hour (pure).
function TheContractorProtest.getDue(incident, today, hour)
    local T = TheContractorProtest
    local data = incident.data
    if data.forced then
        return today > data.day and "close" or nil
    end
    if today > data.day or (today == data.day and hour >= TCProtestLayout.END_HOUR) then
        return "close"
    end
    if incident.stage == T.STAGE.NOTICE and today == data.day and hour >= TCProtestLayout.START_HOUR then
        return "out"
    end
    return nil
end

-- Server: moves protests on and ends them (every CHECK_INTERVAL_MS, so a
-- load or a skipped hour catches up).
function TheContractorProtest:checkIncidents()
    local today = getToday()
    local hour = g_currentMission.environment.currentHour or 0
    for _, incident in ipairs(TheContractorProtest.getIncidents()) do
        local due = TheContractorProtest.getDue(incident, today, hour)
        if due == "out" then
            self.randomEvents:goToStage(incident, TheContractorProtest.STAGE.OUT)
        elseif due == "close" then
            self:close(incident)
        end
    end
end

-- Ends a protest: the incident and its warning go.
function TheContractorProtest:close(incident)
    local inbox = g_currentMission.TheContractor.Inbox
    local ids = {}
    for id, message in pairs(inbox.messagesById) do
        if message.kind == TheContractorProtest.MESSAGE_KIND and message.payload.incidentId == incident.id then
            table.insert(ids, id)
        end
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
        inbox:removeMessage(id)
    end
    TCLog.info("TheContractor: farm %d incident %d: the protest's over", incident.farmId, incident.id)
    self.randomEvents:closeIncident(incident)
end

function TheContractorProtest:update(dt)
    if not g_currentMission:getIsServer() then
        return
    end
    self.checkMs = self.checkMs + dt
    if self.checkMs < TheContractorProtest.CHECK_INTERVAL_MS then
        return
    end
    self.checkMs = 0
    self:checkIncidents()
end

-- Muck spreading (281) --------------------------------------------------------------------

function TheContractorProtest.isMuck(fillTypeIndex)
    for _, name in ipairs(TheContractorProtest.SPREAD_FILL_TYPES) do
        if fillTypeIndex ~= nil and fillTypeIndex == FillType[name] then
            return true
        end
    end
    return false
end

-- Whether a spreader's let work at a place because of a protest: near
-- anyone still there on this machine, and not on a field (somebody's crop,
-- and the farm's own needs no letting).
function TheContractorProtest.isSpreadingAllowedAt(x, z)
    for _, incident in ipairs(TheContractorProtest.getIncidents()) do
        if TheContractorProtest.isOut(incident) then
            for _, person in ipairs(TCProtestCrowd.getPeopleHere(incident.id)) do
                if (person.x - x) ^ 2 + (person.z - z) ^ 2 <= TheContractorProtest.SPREAD_REACH ^ 2 then
                    return not FSDensityMapUtil.getIsFieldAtWorldPos(x, z)
                end
            end
        end
    end
    return false
end

-- Every machine (a client works out its own spray's effects). Patched at
-- module scope, like 071's.
function TheContractorProtest.getIsAccessibleAtWorldPosition(vehicle, superFunc, farmId, x, z, workAreaType, ...)
    local isAccessible, landOwner, isBuyable = superFunc(vehicle, farmId, x, z, workAreaType, ...)
    if not isAccessible and workAreaType == WorkAreaType.SPRAYER and vehicle.spec_sprayer ~= nil and
            TheContractorProtest.isMuck(vehicle.spec_sprayer.workAreaParameters.sprayFillType) and
            TheContractorProtest.isSpreadingAllowedAt(x, z) then
        return true, farmId, true
    end
    return isAccessible, landOwner, isBuyable
end

if WorkArea ~= nil and not WorkArea.tcProtestHookInstalled and WorkArea.getIsAccessibleAtWorldPosition ~= nil then
    WorkArea.getIsAccessibleAtWorldPosition = Utils.overwrittenFunction(WorkArea.getIsAccessibleAtWorldPosition,
        TheContractorProtest.getIsAccessibleAtWorldPosition)
    WorkArea.tcProtestHookInstalled = true
end

-- The farm of the player driving a spreader, or nil (nobody, or an AI).
local function getDriverFarmId(vehicle)
    local rootVehicle = vehicle.rootVehicle or vehicle
    if rootVehicle.getIsControlled == nil or not rootVehicle:getIsControlled() or
            (rootVehicle.getIsAIActive ~= nil and rootVehicle:getIsAIActive()) then
        return nil
    end
    return rootVehicle:getActiveFarm()
end

-- Where a spreader's putting it down now (TCProtestLayout's areas).
local function getSpreadAreas(vehicle)
    local areas = {}
    for _, workArea in ipairs(vehicle.spec_workArea.workAreas) do
        if workArea.type == WorkAreaType.SPRAYER and vehicle:getIsWorkAreaActive(workArea) then
            local sx, _, sz = getWorldTranslation(workArea.start)
            local wx, _, wz = getWorldTranslation(workArea.width)
            local hx, _, hz = getWorldTranslation(workArea.height)
            table.insert(areas, { sx = sx, sz = sz, wx = wx, wz = wz, hx = hx, hz = hz })
        end
    end
    return areas
end

-- Server, each tick a sprayer's put something down.
function TheContractorProtest:onSpread(vehicle)
    if not TheContractorProtest.isMuck(vehicle.spec_sprayer.workAreaParameters.sprayFillType) then
        return
    end
    local incidents = TheContractorProtest.getIncidents()
    if #incidents == 0 then
        return
    end
    local farmId = getDriverFarmId(vehicle)
    if farmId == nil then
        return
    end
    local areas = getSpreadAreas(vehicle)
    for _, incident in ipairs(incidents) do
        if TheContractorProtest.isOut(incident) then
            self:onSpreadOver(incident, areas, farmId)
        end
    end
end

-- Server: a farm's spread over these areas while a protest's out.
function TheContractorProtest:onSpreadOver(incident, areas, farmId)
    if #areas == 0 then
        return
    end
    local RESULT = TCProtestLayout.RESULT
    local groups = TCProtestLayout.getGroups(incident.data)
    for n, result in pairs(TCProtestLayout.getSpreadResults(areas, TCProtestCrowd.getPeopleHere(incident.id))) do
        local before = groups[n].result
        if before == nil or (before == RESULT.NEAR and result == RESULT.COVERED) then
            self:sendOff(incident, n, result, farmId, (areas[1].sx + areas[1].wx) * 0.5,
                (areas[1].sz + areas[1].wz) * 0.5)
        end
    end
end

-- Server: the way a group walks off from (fromX, fromZ), as the incident
-- keeps it, or nil with no road that way.
function TheContractorProtest.findRoute(group, fromX, fromZ)
    local points = TCProtestLayout.findRoute(TheContractorFallenTree.sampleRoads(), group, fromX, fromZ,
        function(sample)
            return math.abs(terrainY(sample.x, sample.z) - sample.y) <= TheContractorProtest.MAX_ROAD_HEIGHT_GAP
        end)
    return points ~= nil and TCProtestLayout.encodeRoute(points) or nil
end

-- Server: a group's going home, away from (fromX, fromZ) (TCProtestCrowd
-- walks them off on each machine), and what comes of it for the farm that
-- did it. One already on its way keeps to it.
function TheContractorProtest:sendOff(incident, n, result, farmId, fromX, fromZ)
    local group = TCProtestLayout.getGroups(incident.data)[n]
    if group.result == nil then
        incident.data[string.format("g%d_route", n)] = TheContractorProtest.findRoute(group, fromX, fromZ)
    end
    incident.data[string.format("g%d_result", n)] = result
    self.randomEvents:commitIncident(incident)
    TCLog.info("TheContractor: farm %d incident %d: farm %d sent protest group %d home (%s)", incident.farmId,
        incident.id, farmId, n, result)

    local isCovered = result == TCProtestLayout.RESULT.COVERED
    TCProtestDispersedEvent.showNotification(farmId, isCovered)
    if g_server ~= nil then
        g_server:broadcastEvent(TCProtestDispersedEvent.new(farmId, isCovered))
    end
    if not isCovered then
        return
    end
    local tc = g_currentMission.TheContractor
    local official = tc.Farmers ~= nil and tc.Farmers:getOfficial() or nil
    if official == nil then
        return
    end
    tc.Inbox:postMessage(farmId, TheContractorProtest.COVERED_MESSAGE_KIND, "tc_protest_complaintTitle",
        "tc_protest_complaintBody", {}, nil, { farmerId = official.id })
    tc.Relationships:adjust(farmId, official.id, -TheContractorProtest.COVERED_LOSS,
        TheContractorProtest.COVERED_REASON)
end

-- An event listener, looked up on the specialization as it fires, so
-- wrapping it here reaches every vehicle.
if Sprayer ~= nil and not Sprayer.tcProtestHookInstalled and Sprayer.onEndWorkAreaProcessing ~= nil then
    Sprayer.onEndWorkAreaProcessing = Utils.appendedFunction(Sprayer.onEndWorkAreaProcessing, function(vehicle)
        local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
        if vehicle.isServer and vehicle.spec_sprayer.workAreaParameters.isActive and tc ~= nil and
                tc.Protest ~= nil then
            tc.Protest:onSpread(vehicle)
        end
    end)
    Sprayer.tcProtestHookInstalled = true
end

-- Console --------------------------------------------------------------------------------

-- tcDebug protest disperse <group> [near|covered]: the oldest protest out.
function TheContractorProtest:disperseFromConsole(farmId, args)
    local n = tonumber(args[2])
    local result = string.lower(args[3] or TCProtestLayout.RESULT.NEAR)
    if n == nil or #args > 3 or
            (result ~= TCProtestLayout.RESULT.NEAR and result ~= TCProtestLayout.RESULT.COVERED) then
        return false
    end
    for _, incident in ipairs(TheContractorProtest.getIncidents()) do
        if TheContractorProtest.isOut(incident) then
            local group = TCProtestLayout.getGroups(incident.data)[n]
            if group == nil then
                return string.format("No group %d (tcDebug protest lists them).", n)
            elseif group.result ~= nil then
                return string.format("Group %d has already been sent off.", n)
            end
            -- Away from the farm's base.
            self:sendOff(incident, n, result, farmId, incident.data.baseX or 0, incident.data.baseZ or 0)
            return string.format("Group %d sent off (%s).", n, result)
        end
    end
    return "No protest out."
end

function TheContractorProtest.registerConsoleCommands()
    TCConsole.register("debug", "protest", {
        args = "[clear | disperse <group> [near|covered]]",
        description = "Protests: where they are and how the crowd's doing on this machine, end them all, or send a group off as muck spreading does",
        hints = { group = "a group's number (tcDebug protest)" },
        run = function(farmId, args)
            local protest = g_currentMission.TheContractor.Protest
            if args[1] ~= nil and string.lower(args[1]) == "disperse" then
                return protest:disperseFromConsole(farmId, args)
            end
            if args[1] ~= nil then
                if string.lower(args[1]) ~= "clear" then
                    return false
                end
                local incidents = TheContractorProtest.getIncidents()
                for _, incident in ipairs(incidents) do
                    protest:close(incident)
                end
                return string.format("%d protest(s) ended.", #incidents)
            end
            local lines = {}
            for _, incident in ipairs(TheContractorProtest.getIncidents()) do
                local data = incident.data
                table.insert(lines, string.format("Incident %d, farm %d: %s, day %d%s, base %.0f %.0f, seed %d",
                    incident.id, incident.farmId, incident.stage, data.day, data.forced and " (forced)" or "",
                    data.baseX or 0, data.baseZ or 0, data.seed or 0))
                for n, group in ipairs(TCProtestLayout.getGroups(data)) do
                    table.insert(lines, string.format("  group %d: %d people round %.1f %.1f (%.1f m across), base's way %.2f %.2f, %s, %s",
                        n, group.count or 0, group.x or 0, group.z or 0, 2 * TCProtestLayout.getRadius(group.count or 0),
                        group.dirX or 0, group.dirZ or 0,
                        group.paired and "between the road's two lanes" or "on a lone spline (no other lane found)",
                        group.result ~= nil and "sent off: " .. group.result or "staying"))
                end
            end
            if #lines == 0 then
                table.insert(lines, "No protest set or out.")
            end
            table.insert(lines, TCProtestCrowd.describe())
            return table.concat(lines, "\n")
        end,
    })
    TCConsole.register("debug", "protestShow", {
        args = "",
        description = "Draw the protest's collision blocks' outlines on this machine, or stop",
        serverOnly = false,
        run = function()
            TCProtestCrowd.showBlocks = not TCProtestCrowd.showBlocks
            return TCProtestCrowd.showBlocks and
                "Showing the protest's blocks: people's in yellow, crowds' in red (only those that are down)." or
                "Not showing the protest's blocks."
        end,
    })
    TCConsole.register("debug", "protestPlacard", {
        args = "[rot|pos <x y z>]",
        description = "How protesters hold their placards: the grip's rotation (degrees) or place (metres) against the hand (this machine only)",
        serverOnly = false,
        run = function(_, args)
            local g = TCProtestCrowd.GRIP
            if #args == 0 then
                return string.format("Placard grip: rot %.1f %.1f %.1f, pos %.3f %.3f %.3f", g[4], g[5], g[6],
                    g[1], g[2], g[3])
            end
            local which = string.lower(args[1])
            local x, y, z = tonumber(args[2]), tonumber(args[3]), tonumber(args[4])
            if (which ~= "rot" and which ~= "pos") or #args ~= 4 or x == nil or y == nil or z == nil then
                return false
            end
            local grip = { g[1], g[2], g[3], g[4], g[5], g[6] }
            local first = which == "pos" and 1 or 4
            grip[first], grip[first + 1], grip[first + 2] = x, y, z
            TCProtestCrowd.GRIP = grip
            return string.format("Placard grip now rot %.1f %.1f %.1f, pos %.3f %.3f %.3f (%d placards moved)",
                grip[4], grip[5], grip[6], grip[1], grip[2], grip[3], TCProtestCrowd.regrip())
        end,
    })
end
