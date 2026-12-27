-- Zone outlines (257): parking slots, repair zones, standing and seat
-- spots, yard centres and yard machine bays, outlined HEIGHT above the
-- ground, or above the shed floor over it: a rail round the footprint, a
-- post at each corner and an arrow for the facing. They used to be terrain
-- decals, which a shed's own floor hides.
--
-- The pieces are unit meshes of our own (dev/tools/genZoneOutlineI3d.py),
-- cloned and scaled. Vanilla's Line3D looked crude: its lines overrun their
-- ends, come in whole metres and draw over everything. They're placed again
-- only when something changed: they're shown or hidden
-- (TCParking.updateVisuals calls refresh), or a placeable's come or gone (a
-- zone streamed in or sold, a shed built over one). The construction
-- cursor's preview isn't in the placeable system yet, so it's drawn by
-- itself, again each time it moves. The zone brush's side (258, setEdit) is
-- drawn in its place: the side under the cursor in white, or the whole zone
-- as it would be while one's being moved.
--
-- On each machine by itself, never networked. When they show is
-- TCParking.areSlotsShown.

TCZoneOutlines = {}

TCZoneOutlines.FILENAME = "i3d/zoneOutline.i3d"
-- The pieces, in their order in the i3d.
TCZoneOutlines.PIECES = { "rail", "post", "arrow" }
-- How high the rail is and how thick it and the posts are, in metres.
TCZoneOutlines.HEIGHT = 0.6
TCZoneOutlines.THICKNESS = 0.05
-- How far inside the footprint they stand, so zones placed flush against
-- each other each keep their own line.
TCZoneOutlines.INSET = 0.06
-- How brightly they glow (1 washes the colours out at dusk).
TCZoneOutlines.GLOW = 0.55
-- Metres between the points along a side, so it follows the ground.
TCZoneOutlines.STEP = 1
-- A bump in the ground smaller than this doesn't bend the rail.
TCZoneOutlines.BEND = 0.05
-- How far above the ground (or the floor a zone was placed on) a floor over
-- it is looked for. Low enough to miss roofs and most of what's in a shed.
TCZoneOutlines.MAX_FLOOR = 0.6
-- A zone this far above the ground at its start was placed on a floor.
TCZoneOutlines.ON_FLOOR = 0.1
-- How long after a placeable's added or sold they're drawn again, in ms
-- (its collision has to be in physics).
TCZoneOutlines.REFRESH_DELAY = 500
-- The arrow is in the middle, no longer than this or this share of the
-- zone's length. A zone shorter than SHORT (a spot, with someone in the
-- middle) has it in the front half.
TCZoneOutlines.ARROW_LENGTH = 3
TCZoneOutlines.ARROW_SHARE = 0.4
TCZoneOutlines.SHORT = 4
-- The brush's side: its colour, and how thick it is to the others.
TCZoneOutlines.EDIT_COLOR = { 1, 1, 1 }
TCZoneOutlines.EDIT_THICKNESS = 2.4

-- Red, green, blue by kind (getKind).
TCZoneOutlines.COLORS = {
    vehicle = { 0.05, 0.35, 1 },
    implement = { 0.1, 0.8, 0.1 },
    harvester = { 1, 0.3, 0 },
    repair = { 1, 0.03, 0.03 },
    spot = { 0.9, 0.9, 0.9 },
    yardCentre = { 0.8, 0.05, 0.8 },
    yardBay = { 1, 0.8, 0 },
}

-- The loaded i3d's pieces by name, nil until it's in.
TCZoneOutlines.templates = nil
TCZoneOutlines.templateNode = nil
TCZoneOutlines.requestId = nil
-- The placed zones' pieces and the preview's (newDrawing's, made once needed).
TCZoneOutlines.placed = nil
TCZoneOutlines.preview = nil
TCZoneOutlines.isDirty = true
TCZoneOutlines.lastCount = nil
TCZoneOutlines.refreshTimer = nil
-- Where the preview was last drawn (getPose), nil with none drawn.
TCZoneOutlines.previewPose = nil
-- The brush's { placeable, side, bounds }, and what of it is drawn.
TCZoneOutlines.edit = nil
TCZoneOutlines.drawnEdit = nil
-- The placed zone drawn without its arrow, as one of its sides is being moved.
TCZoneOutlines.drawnMoving = nil

-- Working out the pieces --------------------------------------------------------

-- A marker's COLORS key; class is TCParking.getMarkerClass's.
function TCZoneOutlines.getKind(placeable, class)
    if class == PlaceableTCParkingSlot then
        return PlaceableTCParkingSlot.getSlotType(placeable)
    elseif class == PlaceableTCStandingSpot then
        return "spot"
    elseif class == PlaceableTCYardCentre then
        return "yardCentre"
    elseif class == PlaceableTCYardBay then
        return "yardBay"
    end
    return "repair"
end

-- The points of a side that bend it: its ends, and any more than BEND off
-- the straight line between the ones kept.
function TCZoneOutlines.getBends(points)
    local kept = {}
    local function split(first, last)
        local worst, worstOff = nil, TCZoneOutlines.BEND
        for i = first + 1, last - 1 do
            local share = (i - first) / (last - first)
            local off = math.abs(points[i][2] - (points[first][2] + (points[last][2] - points[first][2]) * share))
            if off > worstOff then
                worst, worstOff = i, off
            end
        end
        if worst ~= nil then
            split(first, worst)
            split(worst, last)
        else
            table.insert(kept, points[last])
        end
    end
    table.insert(kept, points[1])
    split(1, #points)
    return kept
end

-- The sides (PlaceableTCZone.SIDES), in the order they're gone round.
TCZoneOutlines.SIDES = { "back", "right", "front", "left" }

-- What an area (PlaceableTCParkingSlot.getArea's shape) is drawn with, each
-- { piece, position, direction (its +Z), scale }, the last three as
-- { x, y, z }. getY(x, z) is the ground's or floor's height. With onlySide
-- (one of SIDES), just that side's rail, thicker.
function TCZoneOutlines.getPieces(area, getY, hasArrow, onlySide)
    local height, thickness, inset = TCZoneOutlines.HEIGHT, TCZoneOutlines.THICKNESS, TCZoneOutlines.INSET
    local pieces = {}
    local function at(u, v)
        local x = area.x + area.uX * u + area.vX * v
        local z = area.z + area.uZ * u + area.vZ * v
        return { x, getY(x, z), z }
    end
    -- From a to b, both lifted to the rail's height.
    local function between(piece, a, b, scaleX, scaleY, scaleZ)
        local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
        local length = math.sqrt(dx * dx + dy * dy + dz * dz)
        table.insert(pieces, { piece = piece, position = { a[1], a[2] + height, a[3] },
            direction = { dx / length, dy / length, dz / length },
            scale = { scaleX or length, scaleY or length, scaleZ or length } })
    end

    local right, front = area.width - inset, area.length - inset
    local corners = { { inset, inset }, { right, inset }, { right, front }, { inset, front } }
    local railThickness = onlySide ~= nil and thickness * TCZoneOutlines.EDIT_THICKNESS or thickness
    for i, from in ipairs(corners) do
        if onlySide == nil or onlySide == TCZoneOutlines.SIDES[i] then
            local to = corners[i % 4 + 1]
            local length = math.sqrt((to[1] - from[1]) ^ 2 + (to[2] - from[2]) ^ 2)
            local count = math.max(1, math.floor(length / TCZoneOutlines.STEP + 0.5))
            local points = {}
            for j = 0, count do
                table.insert(points, at(from[1] + (to[1] - from[1]) * j / count,
                    from[2] + (to[2] - from[2]) * j / count))
            end
            local bends = TCZoneOutlines.getBends(points)
            for j = 2, #bends do
                between("rail", bends[j - 1], bends[j], railThickness, railThickness)
            end
            if onlySide == nil then
                table.insert(pieces, { piece = "post", position = points[1], direction = { area.vX, 0, area.vZ },
                    scale = { thickness, height + thickness * 0.5, thickness } })
            end
        end
    end
    if hasArrow and onlySide == nil then
        local length = math.min(TCZoneOutlines.ARROW_LENGTH, area.length * TCZoneOutlines.ARROW_SHARE)
        local start = area.length * 0.5
        if area.length >= TCZoneOutlines.SHORT then
            start = start - length * 0.5
        end
        between("arrow", at(area.width * 0.5, start), at(area.width * 0.5, start + length))
    end
    return pieces
end

-- The height the outline stands on at x, z: the ground's, or the floor's over
-- it. baseY is the zone's own height and isOnFloor whether that's a floor's
-- rather than the ground's.
function TCZoneOutlines.getFloorY(x, z, baseY, isOnFloor)
    local groundY = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    local fromY = (isOnFloor and math.max(groundY, baseY) or groundY) + TCZoneOutlines.MAX_FLOOR
    TCZoneOutlines.floorY = groundY
    raycastAll(x, fromY, z, 0, -1, 0, fromY - groundY, "onFloorHit", TCZoneOutlines,
        CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING + CollisionFlag.ROAD)
    return TCZoneOutlines.floorY
end

function TCZoneOutlines:onFloorHit(nodeId, _, y, _, distance)
    -- No distance: the ray started inside something (a wall, a post).
    if nodeId == nil or nodeId == 0 or distance <= 0.001 or (getHasTrigger ~= nil and getHasTrigger(nodeId)) then
        return true
    end
    -- The markers' own pick boxes stand a little proud of the ground.
    if TCParking.getMarkerClass(g_currentMission:getNodeObject(nodeId)) ~= nil then
        return true
    end
    TCZoneOutlines.floorY = math.max(TCZoneOutlines.floorY, y)
    return true
end

-- Drawing -------------------------------------------------------------------------

-- Whether the pieces are in, asking for them the first time.
local function getIsLoaded()
    if TCZoneOutlines.requestId == nil then
        TCZoneOutlines.requestId = g_i3DManager:loadSharedI3DFileAsync(TheContractor.dir .. TCZoneOutlines.FILENAME,
            false, false, TCZoneOutlines.onLoaded, nil)
    end
    return TCZoneOutlines.templates ~= nil
end

function TCZoneOutlines.onLoaded(_, i3dNode)
    if i3dNode == nil or i3dNode == 0 then
        TCLog.warning("TheContractor: %s didn't load, so zones aren't outlined", TCZoneOutlines.FILENAME)
        return
    end
    local root = getChildAt(i3dNode, 0)
    TCZoneOutlines.templateNode = i3dNode
    TCZoneOutlines.templates = {}
    for i, piece in ipairs(TCZoneOutlines.PIECES) do
        TCZoneOutlines.templates[piece] = getChildAt(root, i - 1)
    end
end

-- A set of pieces drawn and cleared together. Its nodes are kept and used
-- again, since a preview is redrawn every frame it moves.
local function newDrawing()
    local drawing = { node = createTransformGroup("tcZoneOutlines"), nodes = {}, used = {} }
    link(getRootNode(), drawing.node)
    for _, piece in ipairs(TCZoneOutlines.PIECES) do
        drawing.nodes[piece], drawing.used[piece] = {}, 0
    end
    return drawing
end

local function clearDrawing(drawing)
    for piece, nodes in pairs(drawing.nodes) do
        for i = 1, drawing.used[piece] do
            setVisibility(nodes[i], false)
        end
        drawing.used[piece] = 0
    end
end

local function drawPiece(drawing, piece, rgb)
    local name = piece.piece
    local index = drawing.used[name] + 1
    local node = drawing.nodes[name][index]
    if node == nil then
        node = clone(TCZoneOutlines.templates[name], false, false, false)
        link(drawing.node, node)
        drawing.nodes[name][index] = node
    end
    drawing.used[name] = index
    local position, direction, scale = piece.position, piece.direction, piece.scale
    setTranslation(node, position[1], position[2], position[3])
    setDirection(node, direction[1], direction[2], direction[3], 0, 1, 0)
    setScale(node, scale[1], scale[2], scale[3])
    local glow = TCZoneOutlines.GLOW
    setShaderParameter(node, "emitColor", rgb[1] * glow, rgb[2] * glow, rgb[3] * glow, 1, false)
    setVisibility(node, true)
end

-- An area's height function (getPieces' getY): where the zone was placed
-- says whether it's on a floor high above the ground.
local function getHeightFunction(placeable, class)
    local x, baseY, z = getWorldTranslation(placeable.rootNode or placeable[class.KEY].startNode)
    local isOnFloor = baseY - getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z) > TCZoneOutlines.ON_FLOOR
    return function(px, pz)
        return TCZoneOutlines.getFloorY(px, pz, baseY, isOnFloor)
    end
end

local function drawPieces(drawing, pieces, rgb)
    for _, piece in ipairs(pieces) do
        drawPiece(drawing, piece, rgb)
    end
end

local function drawPlaceable(drawing, placeable, class)
    local area = class.getArea(placeable)
    if area == nil then
        return
    end
    -- A yard centre has no facing, and a zone being resized has its arrow on
    -- the size it would be (drawEdit).
    local hasArrow = class ~= PlaceableTCYardCentre and placeable ~= TCZoneOutlines.getMoving()
    drawPieces(drawing, TCZoneOutlines.getPieces(area, getHeightFunction(placeable, class), hasArrow),
        TCZoneOutlines.COLORS[TCZoneOutlines.getKind(placeable, class)])
end

-- The brush (258): a zone's side under the cursor, or with bounds being
-- moved, the zone as it would be. nil for neither.
function TCZoneOutlines.setEdit(placeable, side, bounds)
    TCZoneOutlines.edit = placeable ~= nil and { placeable = placeable, side = side, bounds = bounds } or nil
end

-- The zone with a side being moved, if there's one.
function TCZoneOutlines.getMoving()
    local edit = TCZoneOutlines.edit
    return edit ~= nil and edit.bounds ~= nil and edit.placeable or nil
end

local function isSameEdit(a, b)
    if a == nil or b == nil then
        return a == b
    elseif a.placeable ~= b.placeable or a.side ~= b.side or (a.bounds == nil) ~= (b.bounds == nil) then
        return false
    end
    for key, value in pairs(a.bounds or {}) do
        if b.bounds[key] ~= value then
            return false
        end
    end
    return true
end

local function drawEdit(drawing, edit)
    local placeable = edit.placeable
    local class = TCParking.getMarkerClass(placeable)
    if class == nil or placeable.isDeleted then
        return
    end
    local area = class.getArea(placeable)
    if edit.bounds ~= nil then
        area = PlaceableTCZone.getAreaFor(placeable, edit.bounds)
    end
    if area == nil then
        return
    end
    local getY = getHeightFunction(placeable, class)
    if edit.bounds ~= nil then
        drawPieces(drawing, TCZoneOutlines.getPieces(area, getY, true),
            TCZoneOutlines.COLORS[TCZoneOutlines.getKind(placeable, class)])
    end
    drawPieces(drawing, TCZoneOutlines.getPieces(area, getY, false, edit.side), TCZoneOutlines.EDIT_COLOR)
end

-- The construction cursor's preview, if it's one of ours, and its class.
function TCZoneOutlines.getPreview()
    local brush = g_constructionScreen ~= nil and TCParking.isConstructionScreenOpen and g_constructionScreen.brush or nil
    local placeable = brush ~= nil and brush.placeable or nil
    if placeable == nil or placeable.isDeleted or placeable.markedForDeletion or TCZoneOutlines.edit ~= nil or
            (brush.cursor ~= nil and brush.cursor.isVisible == false) then
        return nil
    end
    local class = TCParking.getMarkerClass(placeable)
    if class == nil then
        return nil
    end
    return placeable, class
end

-- Where a marker stands, to tell whether it's moved, turned or changed.
local function getPose(placeable, class)
    local data = placeable[class.KEY]
    local x, y, z = getWorldTranslation(data.startNode)
    local wx, _, wz = getWorldTranslation(data.widthNode)
    local hx, _, hz = getWorldTranslation(data.heightNode)
    return { placeable, x, y, z, wx, wz, hx, hz }
end

local function isSamePose(a, b)
    if a == nil or b == nil then
        return a == b
    end
    for i = 1, #a do
        if a[i] ~= b[i] then
            return false
        end
    end
    return true
end

local function updatePreview()
    local placeable, class = TCZoneOutlines.getPreview()
    local pose = placeable ~= nil and getPose(placeable, class) or nil
    local edit = TCZoneOutlines.edit
    if isSamePose(pose, TCZoneOutlines.previewPose) and isSameEdit(edit, TCZoneOutlines.drawnEdit) then
        return
    end
    if not getIsLoaded() then
        return
    end
    TCZoneOutlines.preview = TCZoneOutlines.preview or newDrawing()
    TCZoneOutlines.previewPose, TCZoneOutlines.drawnEdit = pose, edit
    clearDrawing(TCZoneOutlines.preview)
    if edit ~= nil then
        drawEdit(TCZoneOutlines.preview, edit)
    elseif pose ~= nil then
        drawPlaceable(TCZoneOutlines.preview, placeable, class)
    end
end

local function updatePlaced(dt, placeables)
    local isShown = TCParking.areSlotsShown()
    if isShown then
        if #placeables ~= TCZoneOutlines.lastCount then
            TCZoneOutlines.lastCount = #placeables
            TCZoneOutlines.refreshTimer = TCZoneOutlines.REFRESH_DELAY
        elseif TCZoneOutlines.refreshTimer ~= nil then
            TCZoneOutlines.refreshTimer = TCZoneOutlines.refreshTimer - dt
            if TCZoneOutlines.refreshTimer <= 0 then
                TCZoneOutlines.refreshTimer = nil
                TCZoneOutlines.isDirty = true
            end
        end
    end
    local moving = TCZoneOutlines.getMoving()
    if moving ~= TCZoneOutlines.drawnMoving then
        TCZoneOutlines.drawnMoving = moving
        TCZoneOutlines.isDirty = true
    end
    if not TCZoneOutlines.isDirty then
        return
    end
    if not isShown then
        TCZoneOutlines.isDirty = false
        if TCZoneOutlines.placed ~= nil then
            clearDrawing(TCZoneOutlines.placed)
        end
        return
    end
    if not getIsLoaded() then
        return
    end
    TCZoneOutlines.placed = TCZoneOutlines.placed or newDrawing()
    TCZoneOutlines.isDirty = false
    clearDrawing(TCZoneOutlines.placed)
    for _, placeable in ipairs(placeables) do
        local class = TCParking.getMarkerClass(placeable)
        if class ~= nil and not placeable.isDeleted and not placeable.markedForDeletion then
            drawPlaceable(TCZoneOutlines.placed, placeable, class)
        end
    end
end

-- Draws the placed zones again at the next update.
function TCZoneOutlines.refresh()
    TCZoneOutlines.isDirty = true
end

-- Every frame, on a machine with a player.
function TCZoneOutlines.update(dt)
    if g_dedicatedServer ~= nil or not g_currentMission:getIsClient() or g_terrainNode == nil or
            g_currentMission.placeableSystem == nil then
        return
    end
    updatePlaced(dt, g_currentMission.placeableSystem.placeables)
    updatePreview()
end

-- loadMap and deleteMap.
function TCZoneOutlines.reset()
    for _, drawing in pairs({ TCZoneOutlines.placed, TCZoneOutlines.preview }) do
        delete(drawing.node)
    end
    if TCZoneOutlines.templateNode ~= nil then
        delete(TCZoneOutlines.templateNode)
    end
    if TCZoneOutlines.requestId ~= nil then
        g_i3DManager:releaseSharedI3DFile(TCZoneOutlines.requestId)
    end
    TCZoneOutlines.placed = nil
    TCZoneOutlines.preview = nil
    TCZoneOutlines.templateNode = nil
    TCZoneOutlines.templates = nil
    TCZoneOutlines.requestId = nil
    TCZoneOutlines.isDirty = true
    TCZoneOutlines.lastCount = nil
    TCZoneOutlines.refreshTimer = nil
    TCZoneOutlines.previewPose = nil
    TCZoneOutlines.edit = nil
    TCZoneOutlines.drawnEdit = nil
    TCZoneOutlines.drawnMoving = nil
end
