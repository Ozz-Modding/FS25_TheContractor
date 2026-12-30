-- 280: vanilla's AI helper on balers, for hired workers' bale jobs and the
-- player's own helper. Vanilla has the driving for one (AIDriveStrategyBaler
-- slows as the chamber fills and waits for the bale to drop) but the base
-- game's balers have no AI markers, so the helper never counts them as
-- something it can work with.
--
-- Each baler without markers gets, as it loads (every machine), what a
-- windrower's xml would have: markers at the corners of its pickup's work
-- area, a working width apart from them (as some windrowers have, since the
-- rows are wider apart than the pickup) and the windrows it looks for on the
-- ground. One that has markers of its own is left alone.
--
-- Rows: a bale job's windrows are laid along vanilla's own field course
-- (TCFieldPreparation.getWindrowLayout), so an AI given the same width and
-- headlands drives along them. matchJob sets that as a hired worker's AI
-- starts, and matchVehicle as a player's does on their own bale job. On rows
-- the player made (their own field) the width is theirs to set, in vanilla's
-- AI settings dialog, which is why a worker can't be hired for those
-- (JOB_TYPES' playerRowsPlayerOnly).
--
-- How it turns: ten of the base game's balers don't say they're trailed
-- (allowTurnBackward), so the AI reversed round its turns with them as if
-- they were mounted, and jackknifed, going round in a circle. A towed one's
-- set as vanilla's trailed windrowers are: it turns going forward and only
-- backs up straight, steered by a node at the tool's axle. TURNS.forward
-- never backs up at all, which needs more room.
--
-- Folding: a square baler's back door is a fold vanilla keeps the AI from
-- opening (allowUnfoldingByAI), and it can't be turned on with the door
-- shut. The AI then takes it for something that needn't be on, and drives
-- the course picking nothing up. Ours is opened as the AI gets ready, and
-- vanilla's own turning on, which keeps trying, follows once it's open.
--
-- Testing: tcDebug prepRows lays a field in rows with no job, and tcDebug
-- balerAI sets the rig you're in to a width, headlands and way of turning.

TCBalerAI = {}

-- Vanilla's own limits for the width and headlands (FieldCourseSettings).
TCBalerAI.MIN_WIDTH = 0.5
TCBalerAI.MAX_WIDTH = 60
TCBalerAI.MIN_HEADLANDS = 1
TCBalerAI.MAX_HEADLANDS = 10
-- The working width a baler starts with, for the AI settings dialog: the
-- rows' on most fields.
TCBalerAI.DEFAULT_WIDTH = 9
TCBalerAI.TURNS = { straight = true, forward = true }
-- What prepRows can lay: the crop left cut, and its windrow (by name, as
-- the types are the map's).
TCBalerAI.ROWS = {
    grass = { fruitType = "GRASS", fillType = "GRASS_WINDROW" },
    hay = { fruitType = "GRASS", fillType = "DRYGRASS_WINDROW" },
    straw = { fruitType = "WHEAT", fillType = "STRAW" },
}
TCBalerAI.ROWS_WIDTH = 12
TCBalerAI.ROWS_HEADLANDS = 2
-- The rows prepRows has laid, by field id: { width, headlands }.
TCBalerAI.laidRows = {}
TCBalerAI.layingFieldId = nil
-- A wheel at least this share of the biggest one's radius is on the axle
-- (the pickup's own gauge wheels aren't).
TCBalerAI.AXLE_WHEEL_SHARE = 0.6
-- The least there can be between the front and back markers.
TCBalerAI.MIN_LENGTH = 0.1

-- Where the markers go for a work area's corners, all { x, y, z } from the
-- vehicle's root (x to its left, z ahead): left, right and back.
function TCBalerAI.getMarkerPositions(corners)
    local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
    local y = 0
    for _, corner in ipairs(corners) do
        minX, maxX = math.min(minX, corner[1]), math.max(maxX, corner[1])
        minZ, maxZ = math.min(minZ, corner[3]), math.max(maxZ, corner[3])
        y = y + corner[2] / #corners
    end
    minZ = math.min(minZ, maxZ - TCBalerAI.MIN_LENGTH)
    return { maxX, y, maxZ }, { minX, y, maxZ }, { (minX + maxX) / 2, y, minZ }
end

-- The baler in a rig, or nil.
function TCBalerAI.findBaler(root)
    for _, vehicle in ipairs(root.childVehicles or { root }) do
        if vehicle.spec_baler ~= nil and vehicle.spec_aiImplement ~= nil then
            return vehicle
        end
    end
    return nil
end

local function addMarker(baler, name, position)
    local node = createTransformGroup(name)
    link(baler.rootNode, node)
    setTranslation(node, position[1], position[2], position[3])
    return node
end

-- Has the AI unfold a baler vanilla says it mustn't, as it gets ready for
-- work. The flag itself is left alone: with it on, the AI would fold the
-- baler again to drive anywhere, and vanilla only reads it as it's hitched.
local function addUnfolding(baler)
    local spec = baler.spec_foldable
    local action = spec ~= nil and spec.controlledActionFold or nil
    if action == nil or action.tcUnfolds or not spec.hasFoldingParts or spec.allowUnfoldingByAI then
        return
    end
    action:addAIEventListener(baler, "onAIFieldWorkerPrepareForWork", 1)
    action:addAIEventListener(baler, "onAIImplementPrepareForWork", 1)
    action.tcUnfolds = true
end

-- Gives a baler its markers and the windrows it looks for. Returns what's
-- wrong if it can't, else nil. One that has them from us already is left as
-- it is.
function TCBalerAI.addMarkers(baler)
    local spec = baler.spec_aiImplement
    if spec.tcBalerMarkers then
        return nil
    end
    if baler:getCanImplementBeUsedForAI() then
        return "it has AI markers of its own, so the helper can use it as it is"
    end
    local workArea = baler:getTypedWorkAreas(WorkAreaType.BALER)[1]
    if workArea == nil then
        return "it has no pickup work area"
    end

    -- Any windrow it picks up, as vanilla's windrower does.
    local windrows = {}
    for fillTypeIndex in pairs(baler.spec_baler.pickupFillTypes) do
        if g_densityMapHeightManager:getDensityMapHeightTypeByFillTypeIndex(fillTypeIndex) ~= nil then
            table.insert(windrows, fillTypeIndex)
        end
    end
    if #windrows == 0 then
        return "it picks up nothing that lies in rows"
    end

    local corners = {}
    for _, node in ipairs({ workArea.start, workArea.width, workArea.height }) do
        table.insert(corners, { localToLocal(node, baler.rootNode, 0, 0, 0) })
    end
    local left, right, back = TCBalerAI.getMarkerPositions(corners)
    spec.leftMarker = addMarker(baler, "tcAiMarkerLeft", left)
    spec.rightMarker = addMarker(baler, "tcAiMarkerRight", right)
    spec.backMarker = addMarker(baler, "tcAiMarkerBack", back)
    baler:calcAIMarkerAttacherJointOffset(spec.leftMarker, spec.rightMarker, spec.backMarker)

    for _, fillTypeIndex in ipairs(windrows) do
        baler:addAIDensityHeightTypeRequirement(fillTypeIndex)
    end
    spec.aiMarkerWidth = TCBalerAI.DEFAULT_WIDTH
    TCBalerAI.setTurns(baler)
    spec.tcBalerMarkers = true
    return nil
end

-- How far ahead of its root a baler's axle is (the middle of several), or
-- nil if it has no wheels to tell by.
function TCBalerAI.getAxleZ(baler)
    local wheels = baler.getWheels ~= nil and baler:getWheels() or {}
    local maxRadius = 0
    for _, wheel in ipairs(wheels) do
        maxRadius = math.max(maxRadius, wheel.physics.radius or 0)
    end
    local minZ, maxZ = math.huge, -math.huge
    for _, wheel in ipairs(wheels) do
        if (wheel.physics.radius or 0) >= maxRadius * TCBalerAI.AXLE_WHEEL_SHARE then
            local _, _, z = localToLocal(wheel.repr, baler.rootNode, 0, 0, 0)
            minZ, maxZ = math.min(minZ, z), math.max(maxZ, z)
        end
    end
    return minZ <= maxZ and (minZ + maxZ) / 2 or nil
end

-- Sets how a towed baler turns (TURNS). One that drives itself is left to
-- turn as it likes.
function TCBalerAI.setTurns(baler, turns)
    if baler.spec_motorized ~= nil then
        return
    end
    local spec = baler.spec_aiImplement
    spec.allowTurnBackward = false
    if spec.tcReverserNode == nil then
        local z = TCBalerAI.getAxleZ(baler)
        spec.tcReverserNode = z ~= nil and addMarker(baler, "tcAiReverserNode", { 0, 0, z }) or spec.backMarker
    end
    spec.toolReverserDirectionNode = turns ~= "forward" and spec.tcReverserNode or nil
end

-- As a baler loads, on every machine (Baler.onPostLoad, once it knows what it
-- picks up).
function TCBalerAI.onBalerLoaded(baler)
    if baler.spec_aiImplement == nil or baler.spec_workArea == nil or baler.calcAIMarkerAttacherJointOffset == nil then
        return
    end
    local problem = TCBalerAI.addMarkers(baler)
    if problem ~= nil then
        TCLog.info("TheContractor: %s isn't set up for AI helpers: %s", baler:getName(), problem)
    end
end

-- As anything that folds is hitched: its fold action's made then.
function TCBalerAI.onFoldableRootChanged(vehicle)
    local spec = vehicle.spec_baler ~= nil and vehicle.spec_aiImplement or nil
    if spec ~= nil and spec.tcBalerMarkers then
        addUnfolding(vehicle)
    end
end

-- Sets a rig's AI course to rows this far apart. Returns the settings.
function TCBalerAI.setCourse(root, width, headlands)
    root:updateAIFieldWorkerImplementData()
    local settings = FieldCourseSettings.generate(root)
    settings.implementWidth = width
    settings.numHeadlands = headlands
    -- Up and down first, then round the headlands (the user's call).
    settings.headlandsFirst = false
    root:setAIModeFieldCourseSettings(settings)
    -- Told apart from ones the player's set in the dialog (matchVehicle).
    root.tcBalerCourse = settings
    return settings
end

-- Whether a job's rows are ones we laid.
local function hasOurRows(job)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    return jobDef ~= nil and jobDef.playerRowsPlayerOnly == true and not job.ownField and job.customerFarmId == nil
end

-- Server: a rig about to start on a job drives along the job's rows. Returns
-- whether it was set.
function TCBalerAI.matchJob(job, vehicle)
    local root = vehicle.rootVehicle or vehicle
    if not hasOurRows(job) or root.setAIModeFieldCourseSettings == nil or TCBalerAI.findBaler(root) == nil then
        return false
    end
    local field = g_fieldManager:getFieldById(job.fieldId)
    if field == nil then
        return false
    end
    local layout = TCFieldPreparation.getWindrowLayout(field:getAreaHa(), 0, false)
    TCBalerAI.setCourse(root, layout.implementWidth, layout.numHeadlands)
    return true
end

-- Server: an AI helper the player's starting. On the field of a bale job of
-- theirs it gets the job's rows, unless they've set the course themselves.
function TCBalerAI.matchVehicle(vehicle)
    local root = vehicle.rootVehicle or vehicle
    if root.getAIModeFieldCourseSettings == nil or root.rootNode == nil or TCBalerAI.findBaler(root) == nil then
        return
    end
    local current = root:getAIModeFieldCourseSettings()
    if current ~= nil and current ~= root.tcBalerCourse then
        return
    end
    local x, _, z = getWorldTranslation(root.rootNode)
    local field = TCBalerAI.getFieldAt(x, z)
    if field == nil then
        return
    end
    for _, job in ipairs(g_currentMission.TheContractor.Jobs:getAllJobs(root:getOwnerFarmId())) do
        if job.fieldId == field:getId() and (job.state == TheContractorJob.STATE.ALLOCATED or
                job.state == TheContractorJob.STATE.IN_PROGRESS) and TCBalerAI.matchJob(job, root) then
            return
        end
    end
end

-- The field a spot's on the land of, or nil.
function TCBalerAI.getFieldAt(x, z)
    local farmlandId = g_farmlandManager:getFarmlandIdAtWorldPosition(x, z)
    if farmlandId == nil then
        return nil
    end
    for _, field in ipairs(TCFieldIds.getFields(farmlandId)) do
        if TCFieldIds.isOnFieldsLand(field, x, z) then
            return field
        end
    end
    return nil
end

function TCBalerAI.reset()
    TCBalerAI.laidRows = {}
    TCBalerAI.layingFieldId = nil
end

-- The width and headlands of the rows on a field: what prepRows laid there,
-- or what a bale job lays. A job on the field has laid its own since.
function TCBalerAI.getRows(field)
    local fieldId = field:getId()
    local laid = TCBalerAI.laidRows[fieldId]
    if laid ~= nil and not g_currentMission.TheContractor.Jobs:hasLiveJob(fieldId, true) then
        return laid.width, laid.headlands
    end
    local layout = TCFieldPreparation.getWindrowLayout(field:getAreaHa(), 0, false)
    return layout.implementWidth, layout.numHeadlands
end

-- Cuts the field a spot's on and lays it in rows (a ROWS key). Returns the
-- text to print; the log says when they're down. Server.
function TCBalerAI.prepareRows(x, z, width, headlands, rowsKey)
    local field = TCBalerAI.getFieldAt(x, z)
    if field == nil then
        return "Error: stand in a field first."
    end
    local fieldId = field:getId()
    local name = TCFieldIds.getName(fieldId)
    if TCBalerAI.layingFieldId ~= nil then
        return string.format("Error: still laying field %s.", TCFieldIds.getName(TCBalerAI.layingFieldId))
    end
    if g_currentMission.TheContractor.Jobs:isFieldProtected(fieldId, true) then
        return string.format("Error: field %s has a job or an event on it.", name)
    end
    local rows = TCBalerAI.ROWS[rowsKey]
    local fruitTypeIndex = g_fruitTypeManager:getFruitTypeIndexByName(rows.fruitType)
    local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(rows.fillType)
    if fruitTypeIndex == nil or fillTypeIndex == nil then
        return string.format("Error: this map has no %s.", rowsKey)
    end

    TCBalerAI.layingFieldId = fieldId
    TCBalerAI.laidRows[fieldId] = { width = width, headlands = headlands }
    TCFieldPreparation.layRows(field, fruitTypeIndex, fillTypeIndex, width, headlands, function(liters)
        TCBalerAI.layingFieldId = nil
        if liters <= 0 then
            TCBalerAI.laidRows[fieldId] = nil
        end
        TCLog.info("Field %s: %.0f litres of %s rows laid", name, liters, rowsKey)
    end)
    return string.format("Field %s (%.1f ha): cut, and laying %s rows %.1f m apart with %d headlands. The log says when they're down.",
        name, field:getAreaHa(), rowsKey, width, headlands)
end

-- Sets the rig up. width and headlands nil: the rows' own on the field
-- it's on (getRows). turns: a TURNS key, nil for straight. Returns the text to print.
function TCBalerAI.setUp(root, width, headlands, turns)
    local baler = TCBalerAI.findBaler(root)
    if baler == nil then
        return "Error: there's no baler on that."
    end
    if root.setAIModeFieldCourseSettings == nil or root.updateAIFieldWorkerImplementData == nil then
        return "Error: the AI helper can't drive that."
    end
    if root:getIsAIActive() then
        return "Error: stop the AI first."
    end

    local x, _, z = getWorldTranslation(root.rootNode)
    local field = TCBalerAI.getFieldAt(x, z)
    if field == nil and (width == nil or headlands == nil) then
        return "Error: drive it onto the field first, or give the width and headlands."
    end
    if field ~= nil then
        local rowsWidth, rowsHeadlands = TCBalerAI.getRows(field)
        width = width or rowsWidth
        headlands = headlands or rowsHeadlands
    end

    local problem = TCBalerAI.addMarkers(baler)
    if problem ~= nil then
        return string.format("Error: %s: %s.", baler:getName(), problem)
    end
    baler.spec_aiImplement.aiMarkerWidth = width
    TCBalerAI.setTurns(baler, turns)
    local settings = TCBalerAI.setCourse(root, width, headlands)

    local text = string.format("%s: lanes %.1f m apart, %d headlands%s. Start the AI helper as usual.",
        baler:getName(), width, headlands,
        field ~= nil and string.format(" (field %s, %.1f ha)", TCFieldIds.getName(field:getId()), field:getAreaHa()) or "")
    TCLog.info("%s Tool from %.2f to %.2f m, turn radius %.1f m, split angle %.0f, turns in reverse %s, backs up straight %s.", text, settings.toolFrontOffset or 0,
        settings.toolBackOffset or 0, settings.minTurnRadius or 0, settings.segmentSplitAngle or 0,
        tostring(settings.canTurnBackward), tostring(settings.allowStraightReversing))
    return text
end

-- A number argument: nil if it isn't given, false if it's no good.
local function readNumber(text, min, max)
    if text == nil then
        return nil
    end
    local number = tonumber(text)
    return number ~= nil and number >= min and number <= max and number or false
end

-- The [width] [headlands] arguments, false for one that's no good.
local function readLayout(args)
    local width = readNumber(args[1], TCBalerAI.MIN_WIDTH, TCBalerAI.MAX_WIDTH)
    local headlands = readNumber(args[2], TCBalerAI.MIN_HEADLANDS, TCBalerAI.MAX_HEADLANDS)
    if headlands and headlands % 1 ~= 0 then
        headlands = false
    end
    return width, headlands
end

-- Takes a last argument that's one of a set's keys off the arguments.
-- Returns it (nil if there isn't one) and the rest.
local function takeKeyword(args, set)
    local word = args[#args] ~= nil and string.lower(args[#args]) or nil
    if word == nil or set[word] == nil then
        return nil, args
    end
    return word, { unpack(args, 1, #args - 1) }
end

function TCBalerAI.registerConsoleCommands()
    TCConsole.register("debug", "prepRows", {
        args = "[width] [headlands] [grass|hay|straw]",
        description = "Cut the field you're in and lay it in rows to bale (12 m apart, 2 headlands, grass)",
        run = function(_, args, context)
            local rowsKey
            rowsKey, args = takeKeyword(args, TCBalerAI.ROWS)
            local width, headlands = readLayout(args)
            if width == false or headlands == false or args[3] ~= nil then
                return false
            end
            local vehicle = TCConsole.getVehicle(context)
            local x, z
            if vehicle ~= nil then
                local _
                x, _, z = getWorldTranslation(vehicle.rootNode)
            elseif TCConsole.hasPosition(context) then
                x, z = context.x, context.z
            else
                return "Error: stand in a field first."
            end
            return TCBalerAI.prepareRows(x, z, width or TCBalerAI.ROWS_WIDTH, headlands or TCBalerAI.ROWS_HEADLANDS,
                rowsKey or "grass")
        end,
    })

    TCConsole.register("debug", "balerAI", {
        args = "[width] [headlands] [straight|forward]",
        description = "Set the AI course of the baler you're in: how far apart its lanes are, its headlands and how it turns",
        run = function(_, args, context)
            local turns
            turns, args = takeKeyword(args, TCBalerAI.TURNS)
            local width, headlands = readLayout(args)
            if width == false or headlands == false or args[3] ~= nil then
                return false
            end
            local vehicle = TCConsole.getVehicle(context)
            if vehicle == nil then
                return "Error: get in the tractor with the baler on first."
            end
            return TCBalerAI.setUp(vehicle.rootVehicle or vehicle, width, headlands, turns)
        end,
    })
end

-- At source time, guarded so they can't stack: vanilla raises both events by
-- looking the function up on the specialization.
if Baler ~= nil and Foldable ~= nil and not Baler.tcAIHooksInstalled then
    Baler.onPostLoad = Utils.appendedFunction(Baler.onPostLoad, TCBalerAI.onBalerLoaded)
    Foldable.onRootVehicleChanged = Utils.appendedFunction(Foldable.onRootVehicleChanged,
        TCBalerAI.onFoldableRootChanged)
    Baler.tcAIHooksInstalled = true
end
