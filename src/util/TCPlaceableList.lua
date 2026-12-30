-- A farm's placed things of one kind as rows, with where each is in the
-- minimap's coordinates (0, 0 the map's corner, as gsTeleport takes them)
-- and the one nearest a position, and selling one the construction menu
-- can't pick. The dev panel's Parking and Signs pages and their typed twins
-- (tcDebug zones, removeZone, signs, removeSign) share it.

TCPlaceableList = {}

-- Still there: not deleted or about to be.
function TCPlaceableList.isLive(placeable)
    return placeable ~= nil and not placeable.isDeleted and not placeable.markedForDeletion
end

-- The farm's placeables isKind(placeable) says yes to, in placement order.
function TCPlaceableList.getOwned(farmId, isKind)
    local owned = {}
    local placeableSystem = g_currentMission.placeableSystem
    if placeableSystem == nil then
        return owned
    end
    for _, placeable in ipairs(placeableSystem.placeables) do
        if isKind(placeable) and TCPlaceableList.isLive(placeable) and placeable:getOwnerFarmId() == farmId then
            table.insert(owned, placeable)
        end
    end
    return owned
end

-- Its root node's world x, z, or nil without one.
function TCPlaceableList.getRootPosition(placeable)
    if placeable.rootNode == nil then
        return nil
    end
    local x, _, z = getWorldTranslation(placeable.rootNode)
    return x, z
end

-- World x, z in the minimap's coordinates.
function TCPlaceableList.toMapCoordinates(x, z)
    local half = (g_currentMission.terrainSize or 0) * 0.5
    return x + half, z + half
end

-- The placeables as rows, by id: { placeable, id, kind, name, x, z (world),
-- mapX, mapZ, distance }, and the index of the one nearest px, pz (distance
-- and the index are nil without a position). getKind(placeable) is the
-- row's kind, getPosition(placeable) its world x, z.
function TCPlaceableList.getRows(placeables, getKind, getPosition, px, pz)
    local rows = {}
    for _, placeable in ipairs(placeables) do
        local x, z = getPosition(placeable)
        if x ~= nil then
            local mapX, mapZ = TCPlaceableList.toMapCoordinates(x, z)
            table.insert(rows, {
                placeable = placeable,
                id = NetworkUtil.getObjectId(placeable),
                kind = getKind(placeable),
                name = placeable:getName(),
                x = x,
                z = z,
                mapX = mapX,
                mapZ = mapZ,
                distance = px ~= nil and pz ~= nil and MathUtil.vector2Length(x - px, z - pz) or nil,
            })
        end
    end
    table.sort(rows, function(a, b)
        return (a.id or 0) < (b.id or 0)
    end)
    local nearestIndex
    for index, row in ipairs(rows) do
        if row.distance ~= nil and (nearestIndex == nil or row.distance < rows[nearestIndex].distance) then
            nearestIndex = index
        end
    end
    return rows, nearestIndex
end

-- The rows as console text, one a line.
function TCPlaceableList.describeRows(rows, nearestIndex)
    local lines = {}
    for index, row in ipairs(rows) do
        table.insert(lines, string.format("%d: %s (%s) at x %d, z %d%s", row.id, row.kind, row.name,
            math.floor(row.mapX + 0.5), math.floor(row.mapZ + 0.5),
            index == nearestIndex and string.format(", nearest you (%d m)", math.floor(row.distance + 0.5)) or ""))
    end
    return table.concat(lines, "\n")
end

-- Server: sells a placeable as the construction menu would
-- (SellPlaceableEvent), at its sell price, to its owner. Returns the price.
function TCPlaceableList.sell(placeable)
    local farmId = placeable:getOwnerFarmId()
    local sellPrice = placeable.getSellPrice ~= nil and placeable:getSellPrice() or 0
    if placeable.onSell ~= nil then
        placeable:onSell()
    end
    if sellPrice > 0 then
        g_currentMission:addMoney(sellPrice, farmId, MoneyType.SHOP_PROPERTY_SELL, true, true)
    end
    placeable:delete()
    return sellPrice
end
