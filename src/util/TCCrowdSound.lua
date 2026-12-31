-- The crowd's noise: one looped recording (sounds/crowdNoise.ogg), heard
-- all over a day out's site (the auction's or the show's, 140/165) and
-- round a protest's groups (151), and fading out over a buffer past them.
-- Not positional: it's the place's ambience, as loud wherever you stand in
-- it, so it plays as one streamed 2D sample whose volume follows the
-- camera, the loudest of the places it's in or near.
--   - the site: the box round everything its dressing put down (props and
--     the crowd's spots, the bunting round its edge among them), in the
--     scene's own frame, as loud as the share of the crowd that's there
--     (TCAuctionCrowd's hours);
--   - a protest: a circle round each group's people, while it's out.
-- This machine only (a machine with a client), nothing saved or sent.
-- The pure half (the areas and the level) is tested in
-- tests/test_crowdSound.lua.

TCCrowdSound = {}

TCCrowdSound.FILENAME = "sounds/crowdNoise.ogg"
TCCrowdSound.VOLUME = 4
-- How far past the site's edge, or a protest's, it fades to nothing (m).
TCCrowdSound.SITE_BUFFER = 40
TCCrowdSound.PROTEST_BUFFER = 30
-- A protest's group is a handful of people: quieter than a day out's crowd.
TCCrowdSound.PROTEST_WEIGHT = 0.6
-- Below this share of the day's crowd, the site's quiet.
TCCrowdSound.MIN_SHARE = 0.1
-- How fast the volume follows its target (a full swing in this many ms).
TCCrowdSound.FADE_MS = 1500

-- tcDebug crowdSound test: full level wherever the camera is, to hear it.
TCCrowdSound.forced = false

-- Live state (this machine): { sample, isPlaying, isPaused, volume, target }
-- or nil before it's needed; false if it couldn't load.
TCCrowdSound.state = nil

-- Pure ---------------------------------------------------------------------------------

-- The box round a dressed site (pure): scene, TCAuctionLayout.getScene's;
-- dressed, TCAuctionScene.layOut's. Returns { cx, cz, angle, uMin, uMax,
-- vMin, vMax } in the scene's frame (TCAuctionLayout.toLocal), or nil if
-- it put nothing down.
function TCCrowdSound.getSiteBox(scene, dressed)
    if scene == nil or dressed == nil then
        return nil
    end
    local box = nil
    local function add(x, z, halfSize)
        local u, v = TCAuctionLayout.toLocal(scene, x, z)
        halfSize = halfSize or 0
        if box == nil then
            box = { cx = scene.cx, cz = scene.cz, angle = scene.angle, uMin = u - halfSize, uMax = u + halfSize,
                vMin = v - halfSize, vMax = v + halfSize }
        else
            box.uMin, box.uMax = math.min(box.uMin, u - halfSize), math.max(box.uMax, u + halfSize)
            box.vMin, box.vMax = math.min(box.vMin, v - halfSize), math.max(box.vMax, v + halfSize)
        end
    end
    for _, prop in ipairs(dressed.props or {}) do
        add(prop.x, prop.z, math.max(prop.width or 0, prop.length or 0) * 0.5)
    end
    for _, spot in ipairs(dressed.spots or {}) do
        add(spot.x, spot.z)
    end
    return box
end

-- How far a point is outside a box (pure): 0 inside it.
function TCCrowdSound.getBoxDistance(box, x, z)
    local u, v = TCAuctionLayout.toLocal(box, x, z)
    local du = math.max(box.uMin - u, 0, u - box.uMax)
    local dv = math.max(box.vMin - v, 0, v - box.vMax)
    return math.sqrt(du * du + dv * dv)
end

-- A circle round each of a protest's groups (pure): people, TCProtestLayout.
-- layOut's (each with x, z, group). Returns { { x, z, radius } }, the
-- middle of the group's people and the furthest of them from it.
function TCCrowdSound.getGroupCircles(people)
    local groups, order = {}, {}
    for _, person in ipairs(people or {}) do
        local key = person.group or 1
        local group = groups[key]
        if group == nil then
            group = { people = {}, sumX = 0, sumZ = 0 }
            groups[key] = group
            table.insert(order, key)
        end
        table.insert(group.people, person)
        group.sumX, group.sumZ = group.sumX + person.x, group.sumZ + person.z
    end
    local circles = {}
    for _, key in ipairs(order) do
        local group = groups[key]
        local x, z = group.sumX / #group.people, group.sumZ / #group.people
        local radius = 0
        for _, person in ipairs(group.people) do
            radius = math.max(radius, math.sqrt((person.x - x) ^ 2 + (person.z - z) ^ 2))
        end
        table.insert(circles, { x = x, z = z, radius = radius, group = key })
    end
    return circles
end

-- How loud a place is from a distance outside it (pure): full inside,
-- falling evenly to nothing at buffer.
function TCCrowdSound.getLevel(distance, buffer)
    if distance <= 0 then
        return 1
    end
    if buffer == nil or buffer <= 0 or distance >= buffer then
        return 0
    end
    return 1 - distance / buffer
end

-- The volume wanted at a point (pure): the loudest of the areas, each
-- { box or circle, buffer, weight }, at most 1 before VOLUME.
function TCCrowdSound.getTarget(areas, x, z)
    local best = 0
    for _, area in ipairs(areas) do
        local distance
        if area.box ~= nil then
            distance = TCCrowdSound.getBoxDistance(area.box, x, z)
        else
            local circle = area.circle
            distance = math.sqrt((x - circle.x) ^ 2 + (z - circle.z) ^ 2) - circle.radius
        end
        best = math.max(best, (area.weight or 1) * TCCrowdSound.getLevel(distance, area.buffer))
    end
    return math.min(1, best)
end

-- The places making noise now (this machine's live dressing and protests).
function TCCrowdSound.getAreas()
    local areas = {}
    local props = TCAuctionProps ~= nil and TCAuctionProps.active or nil
    local crowd = TCAuctionCrowd ~= nil and TCAuctionCrowd.active or nil
    if props ~= nil and props.crowdBox ~= nil and crowd ~= nil then
        local share = math.min(1, crowd.share or 1)
        if share > TCCrowdSound.MIN_SHARE then
            table.insert(areas, { box = props.crowdBox, buffer = TCCrowdSound.SITE_BUFFER, weight = share })
        end
    end
    for _, entry in pairs(TCProtestCrowd ~= nil and TCProtestCrowd.active or {}) do
        if entry.isOut then
            if entry.crowdCircles == nil then
                entry.crowdCircles = TCCrowdSound.getGroupCircles(entry.people)
            end
            for _, circle in ipairs(entry.crowdCircles) do
                -- 281: one that's been sent off has gone quiet.
                if TCProtestCrowd.isStaying(entry, circle.group) then
                    table.insert(areas, { circle = circle, buffer = TCCrowdSound.PROTEST_BUFFER,
                        weight = TCCrowdSound.PROTEST_WEIGHT })
                end
            end
        end
    end
    return areas
end

-- Engine ------------------------------------------------------------------------------

local function hasClient()
    return g_dedicatedServer == nil and g_currentMission ~= nil and g_currentMission:getIsClient()
end

-- The sample, loaded the first time it's wanted. Nil if it can't be.
local function getState()
    if TCCrowdSound.state ~= nil then
        return TCCrowdSound.state or nil
    end
    TCCrowdSound.state = false
    if createStreamedSample == nil or loadStreamedSample == nil or playStreamedSample == nil
        or pauseStreamedSample == nil or resumeStreamedSample == nil or setStreamedSampleVolume == nil then
        TCLog.info("TheContractor: crowd sound: no streamed samples on this machine")
        return nil
    end
    local filename = Utils.getFilename(TCCrowdSound.FILENAME, TheContractor.dir)
    if not fileExists(filename) then
        TCLog.warning("TheContractor: crowd sound '%s' not found", filename)
        return nil
    end
    local sample = createStreamedSample("tcCrowdNoise", true)
    if sample == nil or sample == 0 then
        return nil
    end
    loadStreamedSample(sample, filename)
    if setStreamedSampleGroup ~= nil then
        setStreamedSampleGroup(sample, AudioGroup.ENVIRONMENT)
    end
    setStreamedSampleVolume(sample, 0)
    TCCrowdSound.state = { sample = sample, isPlaying = false, volume = 0, target = 0 }
    return TCCrowdSound.state
end

-- Every frame (a machine with a client): the volume eased towards the
-- loudest place the camera's in or near; paused while it's silent.
function TCCrowdSound.update(dt)
    if not hasClient() then
        return
    end
    local target = 0
    local areas = TCCrowdSound.getAreas()
    if TCCrowdSound.forced then
        target = TCCrowdSound.VOLUME
    elseif #areas > 0 then
        local x, _, z = TCFigures.getCameraPosition()
        if x ~= nil then
            target = TCCrowdSound.getTarget(areas, x, z) * TCCrowdSound.VOLUME
        end
    end
    local state = TCCrowdSound.state
    if target <= 0 and (state == nil or state == false or not state.isPlaying) then
        return
    end
    state = getState()
    if state == nil then
        return
    end
    state.target = target
    local step = dt / TCCrowdSound.FADE_MS
    if state.volume < target then
        state.volume = math.min(target, state.volume + step)
    else
        state.volume = math.max(target, state.volume - step)
    end
    if state.volume > 0 and not state.isPlaying then
        state.isPlaying = true
        if state.isPaused then
            resumeStreamedSample(state.sample)
        else
            playStreamedSample(state.sample, 0)
        end
        state.isPaused = false
    end
    setStreamedSampleVolume(state.sample, state.volume)
    if state.volume <= 0 and state.isPlaying then
        state.isPlaying = false
        state.isPaused = true
        pauseStreamedSample(state.sample)
    end
end

-- How it's doing, for the console.
function TCCrowdSound.describe()
    local state = TCCrowdSound.state
    if state == false then
        return "Crowd sound: couldn't be loaded on this machine."
    end
    local areas = TCCrowdSound.getAreas()
    if state == nil then
        return string.format("Crowd sound: not loaded yet, %d place(s) making noise.", #areas)
    end
    return string.format("Crowd sound: %s, volume %.2f (wanted %.2f), %d place(s) making noise.",
        state.isPlaying and "playing" or "silent", state.volume, state.target, #areas)
end

-- tcDebug crowdSound: the settings, changed for this session to dial them in.
TCCrowdSound.TUNABLE = {
    volume = "VOLUME",
    siteBuffer = "SITE_BUFFER",
    protestBuffer = "PROTEST_BUFFER",
    protestWeight = "PROTEST_WEIGHT",
}

function TCCrowdSound.describeSettings()
    return string.format("volume %.2f, siteBuffer %.0f m, protestBuffer %.0f m, protestWeight %.2f%s",
        TCCrowdSound.VOLUME, TCCrowdSound.SITE_BUFFER, TCCrowdSound.PROTEST_BUFFER, TCCrowdSound.PROTEST_WEIGHT,
        TCCrowdSound.forced and ", test on (full level everywhere)" or "")
end

function TCCrowdSound.registerConsoleCommands()
    TCConsole.register("debug", "crowdSound", {
        args = "[test | volume|siteBuffer|protestBuffer|protestWeight <value>]",
        description = "The crowd noise's state and settings; change a setting for this session, or play it anywhere (test)",
        serverOnly = false,
        run = function(_, args)
            local name = args[1]
            if name == nil then
                return TCCrowdSound.describe() .. "\nSettings: " .. TCCrowdSound.describeSettings()
            end
            if string.lower(name) == "test" then
                TCCrowdSound.forced = not TCCrowdSound.forced
                return "Settings: " .. TCCrowdSound.describeSettings()
            end
            local key = TCCrowdSound.TUNABLE[name]
            local value = tonumber(args[2])
            if key == nil or value == nil or value < 0 then
                return false
            end
            TCCrowdSound[key] = value
            return "Settings: " .. TCCrowdSound.describeSettings()
        end,
    })
end

-- deleteMap.
function TCCrowdSound.reset()
    local state = TCCrowdSound.state
    if state ~= nil and state ~= false then
        if state.isPlaying then
            pauseStreamedSample(state.sample)
        end
        delete(state.sample)
    end
    TCCrowdSound.state = nil
    TCCrowdSound.forced = false
end
