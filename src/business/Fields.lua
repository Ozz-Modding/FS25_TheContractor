-- 265: fields that have changed since the map was made (tc.Fields).
--
-- Vanilla's fields come from the map file and never change: their outlines
-- stay as drawn whatever's ploughed, painted or landscaped since, and a
-- farmland drawn without a field never has one. A farm manager asks for a
-- farmland's fields to be recalculated (TCFieldsMapAction, on the in-game
-- map); the server reads the ground (264's TCFieldScan), a little a frame,
-- and gives the field the shape it finds. Nothing's scanned unless asked.
--
-- - A field that's there is changed in place, so whatever holds it or its id
--   goes on working. A farmland with none gets a new, ordinary vanilla
--   Field; its id is the farmland's, as every map field's is.
-- - The outline belongs to the land, not to a farm: it stays when the land's
--   sold, let or handed back.
-- - A field with holes gets one outline with a slit out to each. Its slits
--   aren't edges of the field: field.tcSlits marks them (TCFieldScan.getSlits)
--   for anything of ours that measures to an edge.
-- - Several patches are several fields (266): the main one keeps the
--   farmland's number, the others are extra fields with ids and names of
--   their own (TCFieldIds: 12b, 12c). Recalculated again, each keeps the patch
--   it's on (matchPatches). Vanilla only knows the main one as the farmland's;
--   an extra is in its list of fields under its own id, so its jobs, field
--   work and save go on as any field's, and has a label on the map.
-- - No field ground at all changes nothing.
-- - Clients never scan: they apply the outlines the server sends
--   (TCRecalculateFieldsEvent), a joining one before it reads any jobs.
--
-- Only changed farmlands are kept and saved. The outlines go back on just
-- before vanilla reads fields.xml (installHooks), so a new field gets its
-- saved state and planned crop like any other. The map's fields aren't
-- there yet when our own save is read.

TheContractorFields = {}

local TheContractorFields_mt = Class(TheContractorFields)

-- Seconds of scanning a frame.
TheContractorFields.FRAME_BUDGET = 0.004
-- Metres an outline may be off the map's own and still be the map's: about
-- what reading the ground in cells is out by.
TheContractorFields.SAME_DISTANCE = 1
-- 266: a field is only taken to be on a patch if this share of the smaller of
-- the two is in both: less is the edge of a neighbour.
TheContractorFields.MIN_SHARE = 0.1

TheContractorFields.PROBLEM = { NO_PERMISSION = "noPermission", NOT_YOURS = "notYours", IN_USE = "inUse",
    BUSY = "busy", FIELD_TASKS = "fieldTasks" }
TheContractorFields.RESULT = { CHANGED = "changed", NEW = "new", SAME = "same", NONE = "none" }

function TheContractorFields.new()
    local self = setmetatable({}, TheContractorFields_mt)
    -- fieldId (the farmland's for its main field) -> { fieldId, points,
    -- field, nodes, original, hotspot }. original: what the map's field was,
    -- or nil for a field we added. hotspot: an extra field's label.
    self.outlines = {}
    -- From the save, until the map's fields are there: fieldId -> points.
    self.savedOutlines = {}
    -- Server: the last letter each farmland's extra fields have had
    -- (TCFieldIds' index), never used again.
    self.lastLetters = {}
    TCFieldIds.reset()
    -- Server: the scan under way: { farmlandId, farmId, connection, scan }.
    self.request = nil
    return self
end

-- Asking -----------------------------------------------------------------------------

-- Whether the land's a farm's: owned, leased (259, vanilla has it as theirs)
-- or let to a farmer (261, vanilla has it as nobody's).
function TheContractorFields.isFarmsLand(farmId, farmlandId)
    if farmId == nil or farmId == FarmlandManager.NO_OWNER_FARM_ID then
        return false
    end
    if g_farmlandManager:getFarmlandOwner(farmlandId) == farmId then
        return true
    end
    local lettings = g_currentMission.TheContractor.LandLettings
    local letting = lettings ~= nil and lettings:getLetting(farmlandId) or nil
    return letting ~= nil and letting.farmId == farmId
end

-- Whether vanilla still has work queued for a field: it would be painted over
-- the new outline. Read from the queue itself, as fieldNumUpdateTasks is left
-- too high when vanilla drops the task it's on at a month's end.
function TheContractorFields.hasFieldTasks(field)
    local manager = g_fieldManager
    if manager.pendingFieldUpdatesMapping ~= nil and manager.pendingFieldUpdatesMapping[field] then
        return true
    end
    local function isForField(task)
        return task ~= nil and task.getField ~= nil and task:getField() == field
    end
    for _, task in ipairs(manager.updateTasks or {}) do
        if isForField(task) then
            return true
        end
    end
    return isForField(manager.currentUpdateTask)
end

-- Server: why a farmland can't be recalculated now, or nil.
function TheContractorFields.getProblem(farmId, farmlandId)
    local PROBLEM = TheContractorFields.PROBLEM
    if not TheContractorFields.isFarmsLand(farmId, farmlandId) then
        return PROBLEM.NOT_YOURS
    end
    -- Any of its fields: their jobs measure the outline they started with.
    local jobs = g_currentMission.TheContractor.Jobs
    local fields = TCFieldIds.getFields(farmlandId)
    for _, field in ipairs(fields) do
        if jobs:isFieldProtected(field:getId()) then
            return PROBLEM.IN_USE
        end
    end
    for _, field in ipairs(fields) do
        if TheContractorFields.hasFieldTasks(field) then
            return PROBLEM.FIELD_TASKS
        end
    end
    return nil
end

-- Server: starts on a player's request. Returns why not, or nil: the answer
-- goes to the connection when the scan's done.
function TheContractorFields:startRequest(farmId, farmlandId, connection)
    if self.request ~= nil then
        return TheContractorFields.PROBLEM.BUSY
    end
    local problem = TheContractorFields.getProblem(farmId, farmlandId)
    if problem ~= nil then
        return problem
    end
    local scan, scanProblem = TCFieldScan.forFarmland(farmlandId)
    if scan == nil then
        TCLog.info("TheContractor: can't read farmland %d's ground (%s)", farmlandId, scanProblem)
        self:sendAnswer(connection, { farmlandId = farmlandId, result = TheContractorFields.RESULT.NONE })
        return nil
    end
    self.request = { farmlandId = farmlandId, farmId = farmId, connection = connection, scan = scan }
    -- Paused, there are no updates to do it in.
    if g_currentMission.paused then
        self:continueRequest(nil)
    end
    return nil
end

function TheContractorFields:sendAnswer(connection, answer)
    connection:sendEvent(TCRecalculateFieldsEvent.newAnswer(answer))
end

function TheContractorFields:continueRequest(budgetSeconds)
    local request = self.request
    if not request.scan:run(budgetSeconds) then
        return
    end
    self.request = nil
    -- A job may have been taken on, or the land sold, while it was read.
    local problem = TheContractorFields.getProblem(request.farmId, request.farmlandId)
    local answer = problem ~= nil and { farmlandId = request.farmlandId, problem = problem } or
        self:applyScan(request.farmlandId, request.scan)
    TCLog.info("TheContractor: farmland %d's fields recalculated in %.0f ms (longest step %.1f ms): %s, %.2f ha to %.2f ha, %d field(s)",
        request.farmlandId, request.scan.seconds * 1000, request.scan.longestStep * 1000,
        answer.problem or answer.result, answer.beforeHa or 0, answer.afterHa or 0,
        #(answer.fields or {}))
    self:sendAnswer(request.connection, answer)
end

-- Every frame (server).
function TheContractorFields:update()
    if self.request ~= nil then
        self:continueRequest(TheContractorFields.FRAME_BUDGET)
    end
end

local function getTotalArea(fields)
    local areaHa = 0
    for _, field in ipairs(fields) do
        areaHa = areaHa + field:getAreaHa()
    end
    return areaHa
end

-- Which of a farmland's fields has which patch now (266). Each keeps the one
-- it's most on, the main field first, so a field joined back up is the main
-- one's. The main field, there or not, always has a patch: with none of its
-- own left, the biggest. A patch nobody's on is a new field; a field with no
-- patch goes. Returns { [fieldId] = patch } and the patches for new fields,
-- biggest first.
function TheContractorFields.matchPatches(scan, farmlandId, fields)
    local claims = {}
    for _, field in ipairs(fields) do
        local fit = scan:compare(TCAuctionCrowd.getFieldPolygon(field))
        for order, patch in ipairs(scan.patches) do
            if fit.shared[patch] > TheContractorFields.MIN_SHARE * math.min(patch.cells, fit.cells) then
                table.insert(claims, { fieldId = field:getId(), patch = patch, order = order,
                    shared = fit.shared[patch] })
            end
        end
    end
    table.sort(claims, function(a, b)
        if (a.fieldId == farmlandId) ~= (b.fieldId == farmlandId) then
            return a.fieldId == farmlandId
        elseif a.shared ~= b.shared then
            return a.shared > b.shared
        elseif a.order ~= b.order then
            return a.order < b.order
        end
        return a.fieldId < b.fieldId
    end)

    local patches, isTaken = {}, {}
    local function take(fieldId, patch)
        patches[fieldId], isTaken[patch] = patch, true
    end
    if claims[1] == nil or claims[1].fieldId ~= farmlandId then
        take(farmlandId, scan.patches[1])
    end
    for _, claim in ipairs(claims) do
        if patches[claim.fieldId] == nil and not isTaken[claim.patch] then
            take(claim.fieldId, claim.patch)
        end
    end
    local unclaimed = {}
    for _, patch in ipairs(scan.patches) do
        if not isTaken[patch] then
            table.insert(unclaimed, patch)
        end
    end
    return patches, unclaimed
end

-- Whether a patch changes a field, and the outline it then has (nil: the
-- map's own).
function TheContractorFields:getChange(fieldId, patch)
    local points = patch.slitOutline or patch.outline
    local outline = self.outlines[fieldId]
    local field = g_fieldManager:getFieldById(fieldId)
    local mapPoints = nil
    if outline ~= nil then
        mapPoints = outline.original ~= nil and outline.original.points or nil
    elseif field ~= nil then
        mapPoints = TCAuctionCrowd.getFieldPolygon(field)
    end
    -- Back to (or still) what the map drew: nothing to keep.
    if mapPoints ~= nil and #mapPoints >= 3 and
            TCFieldScan.isWithin(points, mapPoints, TheContractorFields.SAME_DISTANCE) then
        points = nil
    end
    if points == nil then
        return outline ~= nil, nil
    end
    return outline == nil or not TCFieldScan.isWithin(points, outline.points, 0.01), points
end

-- Server: gives the farmland's fields the shapes a finished scan found, and
-- tells everyone. Returns the answer: { farmlandId, result, beforeHa, afterHa
-- (all its fields together), fields = { { fieldId, areaHa } } }.
function TheContractorFields:applyScan(farmlandId, scan)
    local RESULT = TheContractorFields.RESULT
    local fields = TCFieldIds.getFields(farmlandId)
    local answer = { farmlandId = farmlandId, beforeHa = getTotalArea(fields) }

    -- Fields going, then the main one, then the rest.
    local changes = {}
    if #scan.patches > 0 then
        local patches, unclaimed = TheContractorFields.matchPatches(scan, farmlandId, fields)
        for _, field in ipairs(fields) do
            if patches[field:getId()] == nil then
                table.insert(changes, { fieldId = field:getId() })
            end
        end
        for _, patch in ipairs(unclaimed) do
            local letter = (self.lastLetters[farmlandId] or 0) + 1
            self.lastLetters[farmlandId] = letter
            patches[TCFieldIds.getExtraId(farmlandId, letter)] = patch
        end
        local fieldIds = {}
        for fieldId in pairs(patches) do
            table.insert(fieldIds, fieldId)
        end
        table.sort(fieldIds)
        for _, fieldId in ipairs(fieldIds) do
            local isChanged, points = self:getChange(fieldId, patches[fieldId])
            if isChanged then
                table.insert(changes, { fieldId = fieldId, points = points })
            end
        end
    end

    if #scan.patches == 0 then
        answer.result = RESULT.NONE
    elseif #changes == 0 then
        answer.result = RESULT.SAME
    else
        answer.result = #fields > 0 and RESULT.CHANGED or RESULT.NEW
        -- A field coming off the mission map is taken off by its outline, so
        -- while it still has the old one.
        TCJobFieldMask.refresh()
        self:applyChanges(changes)
        g_server:broadcastEvent(TCRecalculateFieldsEvent.newState(farmlandId, changes))
    end

    fields = TCFieldIds.getFields(farmlandId)
    answer.afterHa, answer.fields = getTotalArea(fields), {}
    for i, field in ipairs(fields) do
        answer.fields[i] = { fieldId = field:getId(), areaHa = field:getAreaHa() }
    end
    return answer
end

-- Changing a field (every machine) ------------------------------------------------------

local function deleteNodes(outline)
    for _, node in ipairs(outline.nodes or {}) do
        delete(node)
    end
    outline.nodes = nil
end

-- Vanilla and other mods read a field's corners off nodes.
local function makeNodes(points)
    local nodes = {}
    for i, point in ipairs(points) do
        local node = createTransformGroup("tcFieldPoint" .. i)
        link(getRootNode(), node)
        setWorldTranslation(node, point.x, getTerrainHeightAtWorldPos(g_terrainNode, point.x, 0, point.z), point.z)
        nodes[i] = node
    end
    return nodes
end

-- The ground angle along the outline's longest side, as a map's field has one
-- given to it.
local function getAngle(points)
    local bestX, bestZ, bestLength = 0, 1, 0
    for i, point in ipairs(points) do
        local after = points[i % #points + 1]
        local dx, dz = after.x - point.x, after.z - point.z
        local length = math.sqrt(dx * dx + dz * dz)
        if length > bestLength then
            bestX, bestZ, bestLength = dx / length, dz / length, length
        end
    end
    return FSDensityMapUtil.convertToDensityMapAngle(MathUtil.getYRotationFromDirection(bestX, bestZ),
        g_currentMission.fieldGroundSystem:getGroundAngleMaxValue())
end

local function getOriginal(field)
    return {
        points = TCAuctionCrowd.getFieldPolygon(field),
        polygonPoints = field.polygonPoints,
        densityMapPolygon = field.densityMapPolygon,
        areaHa = field.areaHa,
        posX = field.posX,
        posZ = field.posZ,
        nameIndicator = field.nameIndicator,
        teleportNode = field.teleportNode,
    }
end

-- The teleport spot the map placed is kept while it's still on the field;
-- without one vanilla uses the field's centre.
local function keepInside(node, points)
    if node == nil then
        return nil
    end
    local x, _, z = getWorldTranslation(node)
    return TCFieldScan.isInside(points, x, z) and node or nil
end

-- An extra field's own label on the map, as vanilla's is for the farmland's
-- main one. Picking it picks the farmland.
local function addLabel(outline, farmland)
    local hotspot = FarmlandHotspot.new()
    hotspot.tcFieldId = outline.fieldId
    hotspot:setFarmland(farmland)
    hotspot.name = TCFieldIds.getName(outline.fieldId)
    hotspot:setOwnerFarmId(g_farmlandManager:getFarmlandOwner(farmland.id))
    g_currentMission:addMapHotspot(hotspot)
    outline.hotspot = hotspot
end

local function removeLabel(outline)
    if outline.hotspot ~= nil then
        g_currentMission:removeMapHotspot(outline.hotspot)
        outline.hotspot:delete()
        outline.hotspot = nil
    end
end

local function addField(fieldId, farmland, points)
    local field = Field.new()
    field.angle = getAngle(points)
    field:setFarmland(farmland)
    if TCFieldIds.isExtra(fieldId) then
        -- Vanilla answers these from the farmland.
        field.getId = function() return fieldId end
        field.getName = function() return TCFieldIds.getName(fieldId) end
        local main = g_fieldManager:getFieldById(farmland.id)
        if main ~= nil then
            field.isMissionAllowed, field.grassMissionOnly = main.isMissionAllowed, main.grassMissionOnly
            field.plannedFruitTypeIndex = main.plannedFruitTypeIndex
        end
        TCFieldIds.extras[farmland.id] = TCFieldIds.extras[farmland.id] or {}
        TCFieldIds.extras[farmland.id][fieldId] = field
    end
    g_fieldManager:addField(field)
    g_fieldManager.farmlandIdFieldMapping[fieldId] = field
    return field
end

-- An extra field that's gone.
function TheContractorFields:removeField(outline, farmland)
    local field = outline.field
    removeLabel(outline)
    self.outlines[outline.fieldId] = nil
    local extras = TCFieldIds.extras[farmland.id]
    extras[outline.fieldId] = nil
    if next(extras) == nil then
        TCFieldIds.extras[farmland.id] = nil
    end
    table.removeElement(g_fieldManager.fields, field)
    g_fieldManager.farmlandIdFieldMapping[outline.fieldId] = nil
    if g_fieldManager.fieldNumUpdateTasks ~= nil then
        g_fieldManager.fieldNumUpdateTasks[field] = nil
    end
    field:delete()
    field.polygonPoints = {}
    deleteNodes(outline)
end

-- changes: { { fieldId, points } } as applyOutline takes, in order.
function TheContractorFields:applyChanges(changes)
    for _, change in ipairs(changes) do
        self:applyOutline(change.fieldId, change.points)
    end
end

-- Gives a field an outline, adding the field if there's none. nil points puts
-- the map's own back, or takes an extra field away. Returns whether it could.
function TheContractorFields:applyOutline(fieldId, points)
    local farmland = g_farmlandManager:getFarmlandById(TCFieldIds.getFarmlandId(fieldId))
    if farmland == nil then
        return false
    end
    local outline = self.outlines[fieldId]
    if points == nil then
        if outline == nil then
            return false
        end
        if TCFieldIds.isExtra(fieldId) then
            self:removeField(outline, farmland)
            TheContractorFields.updateFarmland(farmland)
            return true
        elseif outline.original == nil then
            return false
        end
        local field, original = outline.field, outline.original
        for _, key in ipairs({ "polygonPoints", "densityMapPolygon", "areaHa", "posX", "posZ" }) do
            field[key] = original[key]
        end
        field.nameIndicator, field.teleportNode = original.nameIndicator, original.teleportNode
        field.tcSlits = nil
        deleteNodes(outline)
        self.outlines[fieldId] = nil
        TheContractorFields.onFieldChanged(farmland, field)
        return true
    end

    local field = g_fieldManager:getFieldById(fieldId)
    if outline == nil then
        outline = { fieldId = fieldId, original = field ~= nil and getOriginal(field) or nil }
        self.outlines[fieldId] = outline
    end
    if field == nil then
        field = addField(fieldId, farmland, points)
    end
    deleteNodes(outline)
    outline.field, outline.points, outline.nodes = field, points, makeNodes(points)

    field.polygonPoints = outline.nodes
    -- A new one: a task already started keeps the shape it had.
    field.densityMapPolygon = TCFieldPreparation.makeArea(points)
    field.areaHa = TCFieldScan.getAreaHa(points)
    -- The spot furthest from any edge, a slit or a hole's included.
    field.posX, field.posZ = MathUtil.getPolygonLabel(outline.nodes, 1)
    field.tcSlits = TCFieldScan.getSlits(points)
    local original = outline.original or {}
    -- Its number goes in its centre (vanilla's fallback), never where the map
    -- put it: that can be still on the field and far off its middle.
    field.nameIndicator = nil
    field.teleportNode = keepInside(original.teleportNode, points)
    if TCFieldIds.isExtra(fieldId) then
        if outline.hotspot == nil then
            addLabel(outline, farmland)
        end
        outline.hotspot:setWorldPosition(field.posX, field.posZ)
    end
    TheContractorFields.onFieldChanged(farmland, field)
    return true
end

function TheContractorFields.onFieldChanged(farmland, field)
    TheContractorFields.updateFarmland(farmland)
    TCPrecisionFarming.updateFieldState(field)
end

function TheContractorFields.updateFarmland(farmland)
    -- Its main field. Moves the farmland's number on the map too.
    farmland:setField(g_fieldManager:getFieldById(farmland.id))
    -- Precision Farming's own figure for the farmland's box, worked out only
    -- as a save loads.
    if farmland.totalFieldArea ~= nil then
        farmland.totalFieldArea = getTotalArea(TCFieldIds.getFields(farmland.id))
    end
end

-- The farmland's label has a new owner's colours, or its owner has new ones:
-- its extra fields' too.
function TheContractorFields:onLabelColoursChanged(hotspot)
    if hotspot.tcFieldId ~= nil or hotspot.farmland == nil then
        return
    end
    for fieldId in pairs(TCFieldIds.extras[hotspot.farmland.id] or {}) do
        local outline = self.outlines[fieldId]
        if outline ~= nil and outline.hotspot ~= nil then
            outline.hotspot:setOwnerFarmId(hotspot.farmId)
        end
    end
end

-- As the map goes. Vanilla's fields go after us.
function TheContractorFields:delete()
    for _, outline in pairs(self.outlines) do
        removeLabel(outline)
        outline.field.polygonPoints = {}
        deleteNodes(outline)
    end
    self.outlines = {}
    TCFieldIds.reset()
    self.request = nil
end

-- The player's side ----------------------------------------------------------------------

function TheContractorFields.showProblem(problem)
    InfoDialog.show(g_i18n:getText("tc_fields_problem_" .. problem))
end

-- Asks the server; the answer comes back to onAnswer once it's read the
-- ground. Returns whether it was asked.
function TheContractorFields.sendRequest(farmlandId)
    if not TheContractorLandLeases.canLocalPlayerManage() then
        TheContractorFields.showProblem(TheContractorFields.PROBLEM.NO_PERMISSION)
        return false
    end
    g_client:getServerConnection():sendEvent(TCRecalculateFieldsEvent.newRequest(farmlandId))
    return true
end

-- An answer's text, as l10n keys with their args: the result's, and with
-- several fields each one's. args: { count or fieldId, areas in hectares }.
function TheContractorFields.getAnswerParts(answer)
    local RESULT = TheContractorFields.RESULT
    local fields = answer.fields or {}
    if #fields > 1 and answer.result ~= RESULT.NONE then
        local parts = { { key = answer.result == RESULT.SAME and "tc_fields_result_sameMany" or "tc_fields_result_many",
            count = #fields, areas = { answer.afterHa } } }
        for _, field in ipairs(fields) do
            table.insert(parts, { key = "tc_fields_part", fieldId = field.fieldId, areas = { field.areaHa } })
        end
        return parts
    end
    local areas = {}
    if answer.result == RESULT.CHANGED then
        areas = { answer.beforeHa, answer.afterHa }
    elseif answer.result ~= RESULT.NONE then
        areas = { answer.afterHa }
    end
    return { { key = "tc_fields_result_" .. answer.result, areas = areas } }
end

function TheContractorFields:onAnswer(answer)
    if answer.problem ~= nil then
        TheContractorFields.showProblem(answer.problem)
        return
    end
    local texts = {}
    for _, part in ipairs(TheContractorFields.getAnswerParts(answer)) do
        local args = {}
        if part.fieldId ~= nil then
            table.insert(args, TCFieldIds.getName(part.fieldId))
        elseif part.count ~= nil then
            table.insert(args, part.count)
        end
        for _, areaHa in ipairs(part.areas) do
            table.insert(args, g_i18n:formatArea(areaHa, 2))
        end
        table.insert(texts, string.format(g_i18n:getText(part.key), unpack(args)))
    end
    InfoDialog.show(table.concat(texts, "\n"))
end

-- Wire and save -----------------------------------------------------------------------------

function TheContractorFields.writePoints(streamId, points)
    streamWriteUInt16(streamId, #points)
    for _, point in ipairs(points) do
        streamWriteFloat32(streamId, point.x)
        streamWriteFloat32(streamId, point.z)
    end
end

function TheContractorFields.readPoints(streamId)
    local points = {}
    for i = 1, streamReadUInt16(streamId) do
        local x = streamReadFloat32(streamId)
        points[i] = { x = x, z = streamReadFloat32(streamId) }
    end
    return points
end

-- By id: the farmlands' main fields first.
function TheContractorFields:getSorted()
    local list = {}
    for _, outline in pairs(self.outlines) do
        table.insert(list, outline)
    end
    table.sort(list, function(a, b) return a.fieldId < b.fieldId end)
    return list
end

function TheContractorFields:writeInitialClientState(streamId, connection)
    local list = self:getSorted()
    streamWriteUInt16(streamId, #list)
    for _, outline in ipairs(list) do
        streamWriteInt32(streamId, outline.fieldId)
        TheContractorFields.writePoints(streamId, outline.points)
    end
end

function TheContractorFields:readInitialClientState(streamId, connection)
    for _ = 1, streamReadUInt16(streamId) do
        local fieldId = streamReadInt32(streamId)
        self:applyOutline(fieldId, TheContractorFields.readPoints(streamId))
    end
end

-- #letter (266) is an extra field's; 265's saves have none.
function TheContractorFields:loadFromXMLFile(xmlFile)
    local index = 0
    while true do
        local key = string.format("%s.fields.field(%d)", TheContractor.SaveKey, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local farmlandId = getXMLInt(xmlFile, key .. "#farmlandId")
        local letter = getXMLInt(xmlFile, key .. "#letter") or 0
        local points = {}
        for x, z in (getXMLString(xmlFile, key .. "#points") or ""):gmatch("(%S+) (%S+)") do
            table.insert(points, { x = tonumber(x), z = tonumber(z) })
        end
        if farmlandId ~= nil and #points >= 3 then
            self.savedOutlines[TCFieldIds.getExtraId(farmlandId, letter)] = points
            self.lastLetters[farmlandId] = math.max(self.lastLetters[farmlandId] or 0, letter)
        end
        index = index + 1
    end
    index = 0
    while true do
        local key = string.format("%s.fields.lastLetter(%d)", TheContractor.SaveKey, index)
        if not hasXMLProperty(xmlFile, key) then
            return
        end
        local farmlandId = getXMLInt(xmlFile, key .. "#farmlandId")
        if farmlandId ~= nil then
            self.lastLetters[farmlandId] = math.max(self.lastLetters[farmlandId] or 0,
                getXMLInt(xmlFile, key .. "#letter") or 0)
        end
        index = index + 1
    end
end

-- Server: the save's outlines, once the map's fields are there. Runs once.
function TheContractorFields:applySaved()
    local saved = self.savedOutlines
    self.savedOutlines = {}
    local fieldIds = {}
    for fieldId in pairs(saved) do
        table.insert(fieldIds, fieldId)
    end
    -- By id: a farmland's main field before its extras.
    table.sort(fieldIds)
    for _, fieldId in ipairs(fieldIds) do
        if self:applyOutline(fieldId, saved[fieldId]) then
            TCLog.info("TheContractor: recalculated field %s is back, %.2f ha", TCFieldIds.getName(fieldId),
                TCFieldScan.getAreaHa(saved[fieldId]))
        else
            TCLog.warning("TheContractor: the map has no farmland %d any more, so its recalculated field is dropped",
                TCFieldIds.getFarmlandId(fieldId))
        end
    end
end

function TheContractorFields:saveToXmlFile(xmlFile)
    for index, outline in ipairs(self:getSorted()) do
        local key = string.format("%s.fields.field(%d)", TheContractor.SaveKey, index - 1)
        setXMLInt(xmlFile, key .. "#farmlandId", TCFieldIds.getFarmlandId(outline.fieldId))
        if TCFieldIds.isExtra(outline.fieldId) then
            setXMLInt(xmlFile, key .. "#letter", TCFieldIds.getLetterIndex(outline.fieldId))
        end
        local parts = {}
        for i, point in ipairs(outline.points) do
            parts[i] = string.format("%.2f %.2f", point.x, point.z)
        end
        setXMLString(xmlFile, key .. "#points", table.concat(parts, " "))
    end
    local farmlandIds = {}
    for farmlandId, letter in pairs(self.lastLetters) do
        if letter > 0 then
            table.insert(farmlandIds, farmlandId)
        end
    end
    table.sort(farmlandIds)
    for index, farmlandId in ipairs(farmlandIds) do
        local key = string.format("%s.fields.lastLetter(%d)", TheContractor.SaveKey, index - 1)
        setXMLInt(xmlFile, key .. "#farmlandId", farmlandId)
        setXMLInt(xmlFile, key .. "#letter", self.lastLetters[farmlandId])
    end
end

-- Vanilla skips a field it doesn't know in fields.xml, so ours go in first.
function TheContractorFields.installHooks()
    FieldManager.loadFromXMLFile = Utils.prependedFunction(FieldManager.loadFromXMLFile, function()
        local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
        if tc ~= nil and tc.Fields ~= nil then
            tc.Fields:applySaved()
        end
    end)
    FarmlandHotspot.updateColors = Utils.appendedFunction(FarmlandHotspot.updateColors, function(hotspot)
        local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
        if tc ~= nil and tc.Fields ~= nil then
            tc.Fields:onLabelColoursChanged(hotspot)
        end
    end)
end
