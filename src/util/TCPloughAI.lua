-- 187: the ploughing match's farmers' plots (and 170's worker's) driven by
-- vanilla's AI helper, from the match's start (PloughingMatch:driveRuns).
--
-- Vanilla's AI field work finds its field from the ground at its start
-- (FieldCourse.findClosestField, then FieldCourseField:detectAtPosition's
-- boundary detection), which on the show's field is the whole field. For a
-- plot that's driven, both are hooked: the plot's kit tractor finds its
-- plot (the farm owning no land there), and a field detected inside a
-- driven plot gets the plot's square as its boundary, built the way vanilla
-- builds a rice field's from its polygon (FieldCourseField.lua). Anywhere
-- else, vanilla's own code.
--
-- Only plots in `driven` (server) are hooked, so a player's own AI and the
-- map's fields are never touched. The course is built on the server and
-- streamed to clients with its boundary (FieldCourse:writeStream), so the
-- clients need no hook. 169's WorkArea patch already lets the kit's plough
-- work its plot and the margin round it, and nowhere else.
--
-- On every machine a driven plot is `plot.aiDriven` (streamed, set before
-- the AI starts so a client has it when vanilla's start event lands): the
-- cab has the plot's ploughman in it (getCabStyle, a farmer's figure's
-- look or the worker's own), vanilla's helper notifications are dropped
-- (TCAINotifications) and the map's helper list names the ploughman.
-- Vanilla's own AI restart after a load is dropped for the kit (TCAIRestart):
-- the match starts its AI again itself.
--
-- tcDebug showPloughAI drives a plot by hand (PloughingMatch.lua). Pure
-- parts tested in tests/test_ploughAI.lua.

TCPloughAI = {}

-- Metres: the boundary's points along each side of the plot (vanilla's
-- detected boundaries are a point a terrain pixel or so), and how far
-- vanilla's boundary is pushed out (the rice field's 0.75; 0 leaves it on
-- the plot's edge).
TCPloughAI.BOUNDARY_STEP = 1
TCPloughAI.BOUNDARY_EXTEND = 0
-- The headland laps a driven plot's AI ploughs (vanilla works out as many
-- as its kit's length takes, which the user found too many): rolled between
-- these for each plot, so the plots vary and finish at different times
-- (the user's call: 1 to 3 at first, then 1 or 2).
TCPloughAI.HEADLANDS = { min = 1, max = 2 }

-- Server: plot number -> { aiJob, farmId, headlands, speedFactor, startedAt (game
-- minute), finished (vanilla said the job's done) } for the plots being
-- driven.
TCPloughAI.driven = {}

-- What a driven plot's AI is doing (getStatus).
TCPloughAI.STATUS = { NONE = "none", RUNNING = "running", FINISHED = "finished", STOPPED = "stopped" }

-- Pure ---------------------------------------------------------------------------------------

-- A plot's boundary, closed (the first point again at the end), as
-- vanilla's { x, z } pairs, going round its square from its near left
-- corner, a point every `step` metres. frame: TCShowScene.getPlotFrames'.
function TCPloughAI.getBoundary(frame, step)
    step = step or TCPloughAI.BOUNDARY_STEP
    local size = frame.size
    local half = size * 0.5
    local corners = { { 0, -half }, { size, -half }, { size, half }, { 0, half } }
    local count = math.max(1, math.ceil(size / step))
    local points = {}
    for i = 1, 4 do
        local a, b = corners[i], corners[i % 4 + 1]
        for k = 0, count - 1 do
            local t = k / count
            local x, z = TCShowScene.plotToWorld(frame, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t)
            table.insert(points, { x, z })
        end
    end
    table.insert(points, { points[1][1], points[1][2] })
    return points
end

-- The frame (of frames, by number) a world point is inside, of the plots
-- in `numbers` (a set), or nil.
function TCPloughAI.findFrameAt(frames, numbers, x, z)
    for number in pairs(numbers or {}) do
        local frame = frames[number]
        if frame ~= nil then
            local dx, dz = x - frame.x, z - frame.z
            local u = dx * frame.dirX + dz * frame.dirZ
            local v = dx * frame.dirZ - dz * frame.dirX
            if u >= 0 and u <= frame.size and math.abs(v) <= frame.size * 0.5 then
                return frame
            end
        end
    end
    return nil
end

-- The boundary points with consecutive repeats dropped (rounding each to a
-- terrain pixel can land two on one), still closed.
function TCPloughAI.dropRepeats(points)
    local kept = {}
    for _, point in ipairs(points) do
        local last = kept[#kept]
        if last == nil or math.abs(last[1] - point[1]) > 0.001 or math.abs(last[2] - point[2]) > 0.001 then
            table.insert(kept, point)
        end
    end
    return kept
end

-- Engine ----------------------------------------------------------------------------------------

local function getMatch()
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    return tc ~= nil and tc.PloughingMatch or nil
end

-- The set of plots driven or starting.
local function getDrivenNumbers()
    local numbers = {}
    for number in pairs(TCPloughAI.driven) do
        numbers[number] = true
    end
    return numbers
end

-- The driven plot whose kit tractor this is, or nil.
local function getDrivenPlotOfVehicle(vehicle)
    local match = getMatch()
    if match == nil or vehicle == nil or next(TCPloughAI.driven) == nil then
        return nil
    end
    local root = vehicle.getRootVehicle ~= nil and vehicle:getRootVehicle() or vehicle
    local plot = match:getKitPlot(NetworkUtil.getObjectId(root))
    if plot ~= nil and TCPloughAI.driven[plot.number] ~= nil then
        return plot
    end
    return nil
end

-- FieldCourse.findClosestField: a driven plot's tractor finds its plot,
-- whoever owns the land, and its course gets the plot's headlands (the
-- settings AIDriveStrategyFieldCourse then generates the course with).
function TCPloughAI.findClosestField(superFunc, x, z, dirX, dirZ, farmId, vehicle, intoFieldOffset,
                                     fieldCourseSettings, ...)
    local plot = vehicle ~= nil and getDrivenPlotOfVehicle(vehicle) or nil
    if plot ~= nil then
        local frame = getMatch():getFrame(plot.number)
        if frame ~= nil then
            local entry = TCPloughAI.driven[plot.number]
            if fieldCourseSettings ~= nil and entry.headlands ~= nil then
                fieldCourseSettings.numHeadlands = entry.headlands
            end
            TCLog.info("TheContractor: ploughing plot %d's AI finds its plot (%s headlands)", plot.number,
                fieldCourseSettings ~= nil and tostring(fieldCourseSettings.numHeadlands) or "?")
            return frame.cx, frame.cz, false
        end
    end
    return superFunc(x, z, dirX, dirZ, farmId, vehicle, intoFieldOffset, fieldCourseSettings, ...)
end

-- FieldCourseField:detectAtPosition: inside a driven plot, the plot's
-- square, the rice field's way.
function TCPloughAI.detectAtPosition(field, superFunc, x, z, callback, callbackTarget, ...)
    local match = getMatch()
    local frame = match ~= nil and next(TCPloughAI.driven) ~= nil and
        TCPloughAI.findFrameAt(match:getFrames(), getDrivenNumbers(), x, z) or nil
    if frame == nil then
        return superFunc(field, x, z, callback, callbackTarget, ...)
    end
    field.startX = x
    field.startZ = z
    field.callback = callback
    field.callbackTarget = callbackTarget
    field.terrainDetailResolution = g_currentMission.terrainSize / g_currentMission.terrainDetailMapSize
    field.islandSamplePoints = {}
    local points = TCPloughAI.getBoundary(frame)
    if FieldCourseBoundary.getIsBoundaryLineInverted(points) then
        local inverted = {}
        for i = #points, 1, -1 do
            table.insert(inverted, points[i])
        end
        points = inverted
    end
    for _, point in ipairs(points) do
        point[1], point[2] = g_fieldCourseManager:roundToTerrainDetailPixel(point[1], point[2])
    end
    field.boundaryPositions = TCPloughAI.dropRepeats(points)
    local boundary = FieldCourseBoundary.createByBoundaryLine(field.boundaryPositions, field.segmentSplitAngle)
    if boundary ~= nil and TCPloughAI.BOUNDARY_EXTEND > 0 then
        boundary = boundary:extend(TCPloughAI.BOUNDARY_EXTEND)
    end
    field.fieldRootBoundary = boundary
    if boundary == nil then
        TCLog.warning("TheContractor: ploughing plot %d's AI boundary couldn't be built", frame.number)
        field:finishTask(false)
        return nil
    end
    field.boundaryPositions = table.clone(boundary.boundaryLine, math.huge)
    TCLog.info("TheContractor: ploughing plot %d's AI course boundary is its plot (%d points)", frame.number,
        #field.boundaryPositions)
    field:finishTask(true)
    return field
end

if FieldCourse ~= nil and FieldCourse.findClosestField ~= nil and not FieldCourse.tcPloughAIHookInstalled then
    local original = FieldCourse.findClosestField
    FieldCourse.findClosestField = function(...)
        return TCPloughAI.findClosestField(original, ...)
    end
    FieldCourse.tcPloughAIHookInstalled = true
end

if FieldCourseField ~= nil and FieldCourseField.detectAtPosition ~= nil and
        not FieldCourseField.tcPloughAIHookInstalled then
    FieldCourseField.detectAtPosition = Utils.overwrittenFunction(FieldCourseField.detectAtPosition,
        TCPloughAI.detectAtPosition)
    FieldCourseField.tcPloughAIHookInstalled = true
end

-- Whether an AI job is one of ours on a plot (Drivers' start gate lets it by).
function TCPloughAI.isPlotJob(aiJob)
    return aiJob ~= nil and aiJob.tcPloughPlot ~= nil
end

local function noWage()
    return 0
end

-- The headlands for a plot's run (pure): `headlands` if given, else
-- rolled between HEADLANDS' (random(): 0 to 1, as the match's rolls).
function TCPloughAI.pickHeadlands(headlands, random)
    if headlands ~= nil then
        return headlands
    end
    local range = TCPloughAI.HEADLANDS
    local count = range.max - range.min + 1
    return range.min + math.min(count - 1, math.floor(random() * count))
end

-- Server: a plot's kit driven by vanilla's AI under farmId, with
-- `headlands` laps (nil: rolled) at `speedFactor` of the kit's working
-- speed (TCWorkerFieldSpeed's, nil: full). Returns nil on a start, or the
-- reason it couldn't (plain text, for the log and the console).
function TCPloughAI.start(number, farmId, headlands, speedFactor)
    local match = getMatch()
    local plot = match ~= nil and match:getPlot(number) or nil
    if plot == nil then
        return string.format("There's no plot %d.", number)
    end
    if TCPloughAI.driven[number] ~= nil then
        return string.format("Plot %d's already driven.", number)
    end
    local tractor = plot.tractorId ~= nil and NetworkUtil.getObject(plot.tractorId) or nil
    if tractor == nil then
        return string.format("Plot %d's kit isn't out.", number)
    end
    local aiJob = g_currentMission.aiJobTypeManager:createJob(AIJobType.FIELDWORK)
    aiJob.getPricePerMs = noWage
    aiJob.tcPloughPlot = number
    aiJob.tcFieldSpeedFactor = speedFactor
    aiJob:applyCurrentState(tractor, g_currentMission, farmId, true)
    aiJob:setValues()
    local isValid, validationError = aiJob:validate(farmId)
    if not isValid then
        return string.format("Plot %d's AI job didn't validate: %s", number, tostring(validationError))
    end
    local isStartable, startError = aiJob:getIsStartable(nil)
    if not isStartable then
        return string.format("Plot %d's AI job can't start: %s", number, AIJobFieldWork.getIsStartErrorText(startError))
    end
    TCPloughAI.subscribe()
    TCPloughAI.driven[number] = { aiJob = aiJob, farmId = farmId,
        headlands = TCPloughAI.pickHeadlands(headlands, match.random),
        speedFactor = speedFactor,
        startedAt = match.engine.getGameMinute() }
    -- Every machine: its ploughman's in the cab, not stood by the kit. Sent
    -- before vanilla's start, so each machine has it when the cab's filled.
    plot.aiDriven = true
    match:sync()
    g_currentMission.aiSystem:startJob(aiJob, farmId)
    TCLog.info("TheContractor: ploughing plot %d driven by AI (farm %d, %s, %d headlands, %.0f%% speed)", number,
        farmId, tractor:getName(), TCPloughAI.driven[number].headlands, (speedFactor or 1) * 100)
    return nil
end

-- Server: vanilla's word that an AI job's stopped, kept on its plot's
-- entry (finished, or stopped for anything else).
function TCPloughAI.onAIJobStopped(_, aiJob, aiMessage)
    for _, entry in pairs(TCPloughAI.driven) do
        if entry.aiJob == aiJob then
            entry.finished = aiMessage ~= nil and AIMessageSuccessFinishedJob ~= nil and aiMessage.isa ~= nil and
                aiMessage:isa(AIMessageSuccessFinishedJob)
        end
    end
end

function TCPloughAI.subscribe()
    if not TCPloughAI.subscribed and g_messageCenter ~= nil then
        g_messageCenter:subscribe(MessageType.AI_JOB_STOPPED, TCPloughAI.onAIJobStopped, TCPloughAI)
        TCPloughAI.subscribed = true
    end
end

-- At the map's end: nothing driven, nothing heard.
function TCPloughAI.reset()
    if TCPloughAI.subscribed and g_messageCenter ~= nil then
        g_messageCenter:unsubscribeAll(TCPloughAI)
    end
    TCPloughAI.subscribed = false
    TCPloughAI.driven = {}
end

-- Server: a driven plot's AI (STATUS).
function TCPloughAI.getStatus(number)
    local entry = TCPloughAI.driven[number]
    if entry == nil then
        return TCPloughAI.STATUS.NONE
    elseif entry.aiJob.isRunning then
        return TCPloughAI.STATUS.RUNNING
    elseif entry.finished then
        return TCPloughAI.STATUS.FINISHED
    end
    return TCPloughAI.STATUS.STOPPED
end

-- Server: a plot no longer driven (its AI's stopped already), its
-- ploughman out of the cab.
function TCPloughAI.forget(number)
    TCPloughAI.driven[number] = nil
    local match = getMatch()
    local plot = match ~= nil and match:getPlot(number) or nil
    if plot ~= nil and plot.aiDriven then
        plot.aiDriven = false
        match:sync()
    end
end

-- Server: a plot's AI stopped, if it's driven.
function TCPloughAI.stop(number)
    local entry = TCPloughAI.driven[number]
    if entry == nil then
        return false
    end
    if entry.aiJob.isRunning then
        g_currentMission.aiSystem:stopJob(entry.aiJob, AIMessageSuccessStoppedByUser.new())
    end
    TCPloughAI.forget(number)
    return true
end

function TCPloughAI.stopAll()
    for number in pairs(TCPloughAI.driven) do
        TCPloughAI.stop(number)
    end
end

-- Server: what's driven, for the console.
function TCPloughAI.describe()
    local match = getMatch()
    local lines = {}
    local now = match ~= nil and match.engine.getGameMinute() or 0
    for number, entry in pairs(TCPloughAI.driven) do
        local plot = match ~= nil and match:getPlot(number) or nil
        local tractor = plot ~= nil and plot.tractorId ~= nil and NetworkUtil.getObject(plot.tractorId) or nil
        local x, z = 0, 0
        if tractor ~= nil then
            x, _, z = getWorldTranslation(tractor.rootNode)
        end
        table.insert(lines, string.format(
            "  plot %d: farm %d, %d headlands, %.0f%% speed, %s, %.0f game min, tractor at %.1f %.1f",
            number, entry.farmId, entry.headlands, (entry.speedFactor or 1) * 100,
            entry.aiJob.isRunning and "running" or "stopped",
            now - entry.startedAt, x, z))
    end
    table.sort(lines)
    if #lines == 0 then
        return "No plot's driven by AI."
    end
    return "Plots driven by AI:\n" .. table.concat(lines, "\n")
end

-- Every machine ----------------------------------------------------------------------------------

-- The plot whose kit this vehicle (or its root) is, while it's driven by
-- AI, or nil.
function TCPloughAI.getDrivenPlot(vehicle)
    local match = getMatch()
    if match == nil or vehicle == nil then
        return nil
    end
    local root = vehicle.getRootVehicle ~= nil and vehicle:getRootVehicle() or vehicle
    local plot = match:getKitPlot(NetworkUtil.getObjectId(root))
    return plot ~= nil and plot.aiDriven and plot or nil
end

-- Whether a vehicle's a plot's kit tractor, its ids resolved or still the
-- save's (vanilla's restart runs on the vehicle's first update, which can
-- come before the match resolves them).
function TCPloughAI.isKitVehicle(vehicle)
    local match = getMatch()
    if match == nil or vehicle == nil then
        return false
    end
    if match:getKitPlot(NetworkUtil.getObjectId(vehicle)) ~= nil then
        return true
    end
    local uniqueId = vehicle.getUniqueId ~= nil and vehicle:getUniqueId() or nil
    for _, plot in ipairs(match.plots) do
        if uniqueId ~= nil and plot.uniqueIds ~= nil and plot.uniqueIds.tractor == uniqueId then
            return true
        end
    end
    return false
end

-- The look in a driven kit's cab (the plot's ploughman), or nil.
function TCPloughAI.getCabStyle(vehicle)
    local plot = TCPloughAI.getDrivenPlot(vehicle)
    return plot ~= nil and getMatch():getPloughmanStyle(plot) or nil
end

-- The name the map's helper list gives a driven kit, or nil.
function TCPloughAI.getPloughmanName(vehicle)
    local plot = TCPloughAI.getDrivenPlot(vehicle)
    return plot ~= nil and TheContractorPloughingMatch.getPlotWho(plot) or nil
end
