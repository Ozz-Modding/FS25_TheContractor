-- 266: tcDebug fieldCourse. Why vanilla's AI helper finds no field: its own
-- course generator (FieldCourseSegmentGenerator) run from the field's middle,
-- where our jobs start (TCJobSiteSetup), and from spots around it, with the
-- step each one failed at. The helper only ever says "no field found".
-- Changes nothing. The answer goes to the log, as it takes some frames.

TCFieldCourseDebug = {}

-- Metres between the other spots, how far in they're kept, and how many.
TCFieldCourseDebug.SPOT_STEP = 8
TCFieldCourseDebug.SPOT_INSET = 4
TCFieldCourseDebug.MAX_SPOTS = 24

-- The field's middle, then spots in a grid round it, nearest first.
function TCFieldCourseDebug.getSpots(field)
    local D = TCFieldCourseDebug
    local boundary = TCJoyriderRuts.getFieldBoundary(field)
    local cx, cz = field:getCenterOfFieldWorldPosition()
    local others = {}
    for i = -10, 10 do
        for j = -10, 10 do
            local x, z = cx + i * D.SPOT_STEP, cz + j * D.SPOT_STEP
            if (i ~= 0 or j ~= 0) and TCJoyriderRuts.isPointInside(x, z, boundary) and
                    TCJoyriderRuts.getDistanceToBoundary(x, z, boundary) >= D.SPOT_INSET then
                table.insert(others, { x = x, z = z, order = i * i + j * j, index = i * 100 + j })
            end
        end
    end
    table.sort(others, function(a, b)
        if a.order ~= b.order then
            return a.order < b.order
        end
        return a.index < b.index
    end)
    local spots = { { x = cx, z = cz } }
    for i = 1, math.min(#others, D.MAX_SPOTS) do
        table.insert(spots, others[i])
    end
    return spots
end

-- An enum value's name.
local function getStateName(enum, value)
    for name, candidate in pairs(enum) do
        if candidate == value and type(name) == "string" then
            return name
        end
    end
    return tostring(value)
end

-- The box round a line of vanilla's { x, z } points.
local function describeLine(points)
    if points == nil or #points == 0 then
        return "no edge"
    end
    local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
    for _, point in ipairs(points) do
        minX, maxX = math.min(minX, point[1]), math.max(maxX, point[1])
        minZ, maxZ = math.min(minZ, point[2]), math.max(maxZ, point[2])
    end
    return string.format("edge of %d points, %.1f x %.1f m from %.1f, %.1f", #points, maxX - minX, maxZ - minZ,
        minX, minZ)
end

local function startSpot(run, spot)
    local generator
    generator = FieldCourseSegmentGenerator.new(run.settings, function(segments)
        -- The engine calls back twice for one that fails.
        if spot.isDone then
            return
        end
        spot.isDone = true
        local field = generator.courseField
        local text
        if #segments > 0 then
            text = string.format("found, %d segments, %s", #segments, describeLine(field.boundaryPositions))
        elseif spot.failedAt ~= nil then
            text = "FAILED finding the edge: " .. spot.failedAt
        else
            text = string.format("FAILED laying the course (%d headlands fit), %s", #generator.headlandBoundaries,
                describeLine(field ~= nil and field.boundaryPositions or nil))
        end
        TCLog.info("Field course %s, spot %d at %.1f, %.1f: %s", run.name, run.next, spot.x, spot.z, text)
        run.isWaiting = false
    end)
    -- Keeps the step it was at when it gave up. The engine's field is made
    -- in generate(), and can give up before that returns.
    local finishTask = FieldCourseField.finishTask
    FieldCourseField.finishTask = function(field, success)
        if not success then
            spot.failedAt = "the spot isn't on field ground"
        end
        return finishTask(field, success)
    end
    generator:setStartPosition(spot.x, spot.z)
    generator:generate()
    FieldCourseField.finishTask = finishTask
    local courseField = generator.courseField
    if courseField ~= nil and spot.failedAt == nil then
        courseField.finishTask = function(field, success)
            if not success then
                local task = field.boundaryDetectionTask
                spot.failedAt = string.format("%s, %s", getStateName(FieldCourseDetectionState, field.state),
                    describeLine(task ~= nil and task.boundaryPositions or field.boundaryPositions))
            end
            return finishTask(field, success)
        end
    end
end

function TCFieldCourseDebug.update()
    local run = TCFieldCourseDebug.run
    if run == nil or run.isWaiting then
        return
    end
    run.next = run.next + 1
    local spot = run.spots[run.next]
    if spot == nil then
        TCFieldCourseDebug.run = nil
        TCLog.info("Field course %s: done", run.name)
        return
    end
    run.isWaiting = true
    startSpot(run, spot)
end

function TCFieldCourseDebug.reset()
    TCFieldCourseDebug.run = nil
end

function TCFieldCourseDebug.registerConsoleCommands()
    TCConsole.register("debug", "fieldCourse", {
        args = "<fieldId>",
        description = "Whether an AI helper can find a field from its middle and from spots around it, and what fails (to the log)",
        run = function(_, args, context)
            local fieldId = TCFieldIds.parse(args[1])
            if fieldId == nil or args[2] ~= nil then
                return false
            end
            local field = g_fieldManager:getFieldById(fieldId)
            if field == nil then
                return string.format("No field %s.", TCFieldIds.getName(fieldId))
            end
            if TCFieldCourseDebug.run ~= nil then
                return "Still at the last one."
            end
            local vehicle = TCConsole.getVehicle(context)
            vehicle = vehicle ~= nil and vehicle.rootVehicle or vehicle
            local hasTool = vehicle ~= nil and vehicle.getAttachedAIImplements ~= nil and
                #vehicle:getAttachedAIImplements() > 0
            local settings = hasTool and FieldCourseSettings.generate(vehicle) or FieldCourseSettings.new()
            local spots = TCFieldCourseDebug.getSpots(field)
            TCFieldCourseDebug.run = { name = TCFieldIds.getName(fieldId), settings = settings, spots = spots, next = 0 }
            local text = string.format("Field %s: trying %d spots, with %s, %.1f m wide, %d headlands. The answer goes to the log.",
                TCFieldIds.getName(fieldId), #spots, hasTool and vehicle:getName() or "no machine (sit in one to use its tool)",
                settings.implementWidth or 0, settings.numHeadlands or 0)
            TCLog.info("%s", text)
            return text
        end,
    })
end
