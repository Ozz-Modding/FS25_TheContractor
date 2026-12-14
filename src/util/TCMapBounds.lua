-- The map's playable area (issue 40): anything we put down where nobody
-- placed it (a fallen tree, a fly-tipped pile, a protest, an auction sign)
-- keeps EDGE_MARGIN in from the edge. Vanilla's AI road splines run past
-- it (traffic drives on and off the map), out where there's no terrain to
-- land on and players can't go: a pile dropped there falls for ever.
--
-- The area is the map's size (mapWidth/mapHeight from the map's xml),
-- centred on the origin as vanilla's AISystem reads it, kept inside the
-- terrain. EDGE_MARGIN clears the invisible wall most maps put round the
-- player, and vanilla's own placement border (PlaceableSystem's 40 m).

TCMapBounds = {}

-- Metres in from the edge.
TCMapBounds.EDGE_MARGIN = 100

-- Half the playable area's width and depth (x, z), or nil before the map's
-- loaded.
function TCMapBounds.getHalfSize()
    local mission = g_currentMission
    if mission == nil then
        return nil, nil
    end
    local terrainSize = mission.terrainSize
    if terrainSize ~= nil and terrainSize <= 1 then
        -- FSBaseMission's placeholder until the terrain's loaded.
        terrainSize = nil
    end
    local width = mission.mapWidth or terrainSize
    local height = mission.mapHeight or terrainSize
    if width == nil or height == nil then
        return nil, nil
    end
    if terrainSize ~= nil then
        width = math.min(width, terrainSize)
        height = math.min(height, terrainSize)
    end
    return width * 0.5, height * 0.5
end

-- Whether (x, z) is at least margin (EDGE_MARGIN if nil) in from the
-- playable area's edge. True when the size isn't known: nothing's refused
-- on a guess.
function TCMapBounds.isInside(x, z, margin)
    local halfWidth, halfHeight = TCMapBounds.getHalfSize()
    if halfWidth == nil then
        return true
    end
    margin = margin or TCMapBounds.EDGE_MARGIN
    return math.abs(x) <= halfWidth - margin and math.abs(z) <= halfHeight - margin
end
