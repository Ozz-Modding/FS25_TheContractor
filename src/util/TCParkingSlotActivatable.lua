-- The "Set parking slot filter" prompt (086), offered while the local player
-- is on foot inside one of their farm's parking slots, opening
-- TCParkingSlotDialog for it. (Slots are only visible in the construction
-- menu unless the player has them showing, TCParking.areSlotsShown.)
--
-- 130: no longer an activatable on R; TCCustomizePrompt offers it on its own
-- key (Shift+R), with the nearest of a slot, a repair zone and a standing
-- spot by getMiddleDistance, so something closer never hides it.

TCParkingSlotActivatable = {}

-- The local farm's slot holding x, z, or nil.
function TCParkingSlotActivatable.getOwnSlotAt(x, z)
    local placeableSystem = g_currentMission.placeableSystem
    if placeableSystem == nil then
        return nil
    end
    local farmId = g_currentMission:getFarmId()
    for _, placeable in ipairs(placeableSystem.placeables) do
        if PlaceableTCParkingSlot.isSlot(placeable) and not placeable.isDeleted and
            not placeable.markedForDeletion and placeable:getOwnerFarmId() == farmId then
            local area = PlaceableTCParkingSlot.getArea(placeable)
            if area ~= nil and PlaceableTCParkingSlot.isInArea(area, x, z) then
                return placeable
            end
        end
    end
    return nil
end

-- How far x, z is from a slot's middle (math.huge without its area).
function TCParkingSlotActivatable.getMiddleDistance(slot, x, z)
    local area = slot ~= nil and PlaceableTCParkingSlot.getArea(slot) or nil
    if area == nil then
        return math.huge
    end
    local middleX = area.x + (area.uX * area.width + area.vX * area.length) * 0.5
    local middleZ = area.z + (area.uZ * area.width + area.vZ * area.length) * 0.5
    return MathUtil.vector2Length(x - middleX, z - middleZ)
end
