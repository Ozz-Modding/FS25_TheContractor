-- 222: the verge to cut shown on the ground, as steering assist shows its
-- course (vanilla's drawDebugTriangle and drawDebugLine, which draw in the
-- game). While the local farm has a verge job taken on and the local player
-- (or what they're driving) is within GUIDE_DISTANCE of sections still to
-- cut, each one's verge is drawn on its side: a line
-- down the middle of its strip (no wider than a mower's pass,
-- TheContractorRoadsideVerges.MAX_BAND_WIDTH), a little over the ground, to
-- run the mower's middle along. Sections are 10 m, so every one in reach
-- is drawn, each going once it's green on the map. Client-side
-- and visual only, from the job state every machine has. Drawn only while
-- this machine's showVergeGuide setting is on (off by default), switched
-- from the settings page or TC_TOGGLE_VERGE_GUIDE (right ctrl + G). Its own
-- action, not vanilla's TOGGLE_AI_STEERING_LINES: the input binding takes
-- one event per action, so ours would stop steering assist's in a vehicle.

TCVergeGuide = {}

TCVergeGuide.GUIDE_DISTANCE = 50
-- How often (ms) the sections in reach are looked for again.
TCVergeGuide.PICK_INTERVAL_MS = 500
-- Metres along a stretch between the guide's points, so it follows the
-- ground.
TCVergeGuide.STEP = 2
TCVergeGuide.HEIGHT = 0.25
TCVergeGuide.COLOR = { 0.05, 0.45, 1 }

TCVergeGuide.sections = {}
TCVergeGuide.accumulatedMs = math.huge

-- Pure ------------------------------------------------------------------------------

-- The guide's lines for a section, in the world: for each side with a band
-- on a stretch, STEP-long pieces down the middle of its strip, each
-- { a = { x, z }, b = { x, z } }.
function TCVergeGuide.getLines(section)
    if section.guideLines ~= nil then
        return section.guideLines
    end
    local lines = {}
    local points = section.points
    for i = 1, #points - 1 do
        local a, b = points[i], points[i + 1]
        local dx, dz = b.x - a.x, b.z - a.z
        local length = math.sqrt(dx * dx + dz * dz)
        local count = math.max(1, math.floor(length / TCVergeGuide.STEP + 0.5))
        for _, side in ipairs(TheContractorRoadsideVerges.getSectionSides(section)) do
            local bandA, bandB = TheContractorRoadsideVerges.getStretchBands(a, b, side)
            if bandA ~= nil then
                local middleA = (bandA.inner + bandA.outer) * 0.5
                local middleB = (bandB.inner + bandB.outer) * 0.5
                local function at(t)
                    local px, pz = a.x + dx * t, a.z + dz * t
                    local offset = (middleA + (middleB - middleA) * t) * side
                    return { x = px - a.dirZ * offset, z = pz + a.dirX * offset }
                end
                for k = 0, count - 1 do
                    table.insert(lines, { a = at(k / count), b = at((k + 1) / count) })
                end
            end
        end
    end
    section.guideLines = lines
    return lines
end

-- The undone sections of the jobs' verges with a point within
-- GUIDE_DISTANCE of (x, z).
function TCVergeGuide.pickSections(jobs, x, z)
    local picked = {}
    local reach = TCVergeGuide.GUIDE_DISTANCE ^ 2
    for _, job in ipairs(jobs) do
        for _, section in ipairs(job.verge.sections) do
            if not section.done then
                for _, point in ipairs(section.points) do
                    if (point.x - x) ^ 2 + (point.z - z) ^ 2 <= reach then
                        table.insert(picked, section)
                        break
                    end
                end
            end
        end
    end
    return picked
end

-- Engine side -----------------------------------------------------------------------

-- The local farm's verge jobs taken on (allocated or under way).
function TCVergeGuide.getJobs()
    local jobs = {}
    for _, job in ipairs(TCVergeMap.getJobs()) do
        if job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS then
            table.insert(jobs, job)
        end
    end
    return jobs
end

-- Where the local player is: what they're driving, or themselves.
function TCVergeGuide.getPosition()
    local player = g_localPlayer
    if player == nil then
        return nil
    end
    local vehicle = player.getCurrentVehicle ~= nil and player:getCurrentVehicle() or nil
    if vehicle ~= nil and vehicle.rootNode ~= nil then
        local x, _, z = getWorldTranslation(vehicle.rootNode)
        return x, z
    end
    if player.getPosition ~= nil then
        local x, _, z = player:getPosition()
        return x, z
    end
    return nil
end

function TCVergeGuide.update(dt)
    TCVergeGuide.accumulatedMs = TCVergeGuide.accumulatedMs + dt
    if TCVergeGuide.accumulatedMs < TCVergeGuide.PICK_INTERVAL_MS then
        return
    end
    TCVergeGuide.accumulatedMs = 0
    TCVergeGuide.sections = {}
    local jobs = TCVergeGuide.getJobs()
    if #jobs == 0 then
        return
    end
    local x, z = TCVergeGuide.getPosition()
    if x ~= nil then
        TCVergeGuide.sections = TCVergeGuide.pickSections(jobs, x, z)
    end
end

-- The local showVergeGuide setting (false before the settings exist).
function TCVergeGuide.isShown()
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    return tc ~= nil and tc.Settings ~= nil and tc.Settings:get("showVergeGuide") == true
end

-- Every frame, from TheContractor:draw.
function TCVergeGuide.draw()
    if #TCVergeGuide.sections == 0 or not TCVergeGuide.isShown() or drawDebugLine == nil or
        g_terrainNode == nil then
        return
    end
    local r, g, b = unpack(TCVergeGuide.COLOR)
    local function y(point)
        return getTerrainHeightAtWorldPos(g_terrainNode, point.x, 0, point.z) + TCVergeGuide.HEIGHT
    end
    for _, section in ipairs(TCVergeGuide.sections) do
        if not section.done then
            for _, line in ipairs(TCVergeGuide.getLines(section)) do
                drawDebugLine(line.a.x, y(line.a), line.a.z, r, g, b, line.b.x, y(line.b), line.b.z, r, g, b, false)
            end
        end
    end
end

-- loadMap and deleteMap.
function TCVergeGuide.reset()
    TCVergeGuide.sections = {}
    TCVergeGuide.accumulatedMs = math.huge
end

-- Show/hide toggle ------------------------------------------------------------------
-- TC_TOGGLE_VERGE_GUIDE (modDesc <actions>) flips this machine's
-- showVergeGuide setting, a global player action as TCParking's toggle is,
-- so it works on foot and in a vehicle.

function TCVergeGuide.onToggleAction()
    local tc = g_currentMission.TheContractor
    if tc == nil or tc.Settings == nil then
        return
    end
    local isShown = not TCVergeGuide.isShown()
    tc.Settings:setLocal("showVergeGuide", isShown)
    TCSettingsMenu.refreshControls()
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_INFO,
        g_i18n:getText(isShown and "tc_vergeGuide_shown" or "tc_vergeGuide_hidden"))
end

function TCVergeGuide.registerToggleAction()
    if InputAction.TC_TOGGLE_VERGE_GUIDE == nil then
        return
    end
    local _, eventId = g_inputBinding:registerActionEvent(InputAction.TC_TOGGLE_VERGE_GUIDE, TCVergeGuide,
        TCVergeGuide.onToggleAction, false, true, false, true)
    if eventId ~= nil then
        g_inputBinding:setActionEventTextVisibility(eventId, false)
    end
end

-- Installed once: the class outlives a savegame, and the wrapper looks
-- TCVergeGuide up by name when it runs.
if PlayerInputComponent ~= nil and not PlayerInputComponent.tcToggleVergeGuideHookInstalled then
    PlayerInputComponent.registerGlobalPlayerActionEvents = Utils.appendedFunction(
        PlayerInputComponent.registerGlobalPlayerActionEvents, function()
            TCVergeGuide.registerToggleAction()
        end)
    PlayerInputComponent.tcToggleVergeGuideHookInstalled = true
end
