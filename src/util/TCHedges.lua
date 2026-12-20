-- 222: a map's hedges, for the verge offers' obstacles. Many maps' hedges
-- (FS25_Witcombe's thousands) are meshes in the map with no collision: a
-- mower can't get through one, but the engine's rays and boxes never see
-- it. Physics finds a hedge that has a collision (a placeable hedge's),
-- so this is the rest: every shape in the map's scene (g_currentMission.maps)
-- whose name has "hedge" in it and has no collision, each kept as its
-- world bounding sphere's middle and radius. That's all the engine gives
-- of a shape's size; a hedge piece is long and thin, so the radius is
-- taken as how far it reaches along (TheContractorRoadsideVerges reads it
-- so) and HALF_WIDTH as how far it reaches either side of its middle. A
-- piece bigger than MAX_RADIUS (a whole hedge merged into one mesh) has no
-- middle worth having and is left out.
--
-- Built once on the server, the first time an offer looks (the map's own
-- scene never changes), into a grid for looking up near a point. Nothing
-- kept, saved or synced.

TCHedges = {}

TCHedges.NAME_PATTERN = "hedge"
TCHedges.MIN_RADIUS = 0.5
TCHedges.MAX_RADIUS = 15
TCHedges.HALF_WIDTH = 0.75
TCHedges.GRID_SIZE = 40

-- Pure ------------------------------------------------------------------------------

function TCHedges.isHedgeName(name)
    return type(name) == "string" and string.find(string.lower(name), TCHedges.NAME_PATTERN, 1, true) ~= nil
end

local function cellKey(cellX, cellZ)
    return cellX .. ":" .. cellZ
end

-- A grid of hedges ({ x, z, radius }): { cells = { [key] = { hedge } },
-- maxRadius, count }.
function TCHedges.buildGrid(hedges)
    local size = TCHedges.GRID_SIZE
    local grid = { cells = {}, maxRadius = 0, count = #hedges }
    for _, hedge in ipairs(hedges) do
        local key = cellKey(math.floor(hedge.x / size), math.floor(hedge.z / size))
        grid.cells[key] = grid.cells[key] or {}
        table.insert(grid.cells[key], hedge)
        grid.maxRadius = math.max(grid.maxRadius, hedge.radius)
    end
    return grid
end

-- The hedges with a middle within reach of (x, z), and any whose radius
-- could bring it nearer (the caller works out which really are).
function TCHedges.getNear(grid, x, z, reach)
    local near = {}
    if grid == nil or grid.count == 0 then
        return near
    end
    local size = TCHedges.GRID_SIZE
    local full = reach + grid.maxRadius
    local cellX, cellZ = math.floor(x / size), math.floor(z / size)
    local cells = math.ceil(full / size)
    for dx = -cells, cells do
        for dz = -cells, cells do
            for _, hedge in ipairs(grid.cells[cellKey(cellX + dx, cellZ + dz)] or {}) do
                local hx, hz = hedge.x - x, hedge.z - z
                if hx * hx + hz * hz <= full * full then
                    table.insert(near, hedge)
                end
            end
        end
    end
    return near
end

-- Engine side (server) -------------------------------------------------------------

-- Every hedge shape with no collision under `root`, added to hedges, and
-- how many were too big to keep.
function TCHedges.collect(root, hedges)
    local tooBig = 0
    local stack = { root }
    while #stack > 0 do
        local node = table.remove(stack)
        if getHasClassId(node, ClassIds.SHAPE) and TCHedges.isHedgeName(getName(node)) and
                not getHasCollision(node) then
            local x, _, z, radius = getShapeWorldBoundingSphere(node)
            if radius ~= nil and radius > TCHedges.MAX_RADIUS then
                tooBig = tooBig + 1
            elseif radius ~= nil and radius >= TCHedges.MIN_RADIUS then
                table.insert(hedges, { x = x, z = z, radius = radius, node = node })
            end
        end
        for i = getNumOfChildren(node) - 1, 0, -1 do
            table.insert(stack, getChildAt(node, i))
        end
    end
    return tooBig
end

-- The map's hedges' grid, built the first time it's asked for.
function TCHedges.getGrid()
    if TCHedges.grid ~= nil and TCHedges.gridMission == g_currentMission then
        return TCHedges.grid
    end
    local hedges = {}
    local tooBig = 0
    if getShapeWorldBoundingSphere ~= nil and getHasCollision ~= nil and ClassIds ~= nil and
            g_currentMission ~= nil and g_currentMission.maps ~= nil then
        local started = getTimeSec ~= nil and getTimeSec() or 0
        for _, root in pairs(g_currentMission.maps) do
            if root ~= nil and root ~= 0 then
                tooBig = tooBig + TCHedges.collect(root, hedges)
            end
        end
        TCLog.info("TheContractor: verge cutting: %d hedge pieces with no collision in the map (%d too big to read, left out), in %.1f s",
            #hedges, tooBig, (getTimeSec ~= nil and getTimeSec() or 0) - started)
    end
    TCHedges.grid = TCHedges.buildGrid(hedges)
    TCHedges.gridMission = g_currentMission
    return TCHedges.grid
end
