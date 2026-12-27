-- The zone's construction brush (258). On open ground it's vanilla's own
-- placeable brush: a new zone (PlaceableTCZone) goes down where it's
-- clicked. With the cursor on a side of one of the farm's zones it's that
-- side it works on instead: click picks the side up, it follows the cursor
-- square to itself, and another click puts it down there (TCZoneEvent, which
-- the server checks). A yard machine bay (183) is sized with it too, by the
-- host or an admin. Both kinds' sides can be moved whichever of the two store
-- items is picked. Back drops it where it was. Clicks, not drags, so a
-- gamepad does it the same way.
--
-- TCZoneOutlines draws the side under the cursor, and the zone as it would
-- be while one's held. Snapping (vanilla's own toggle) makes the zone's size
-- go in SNAP_STEP.
--
-- Sourced by g_constructionBrushTypeManager:addBrushType (main.lua).

TCZoneBrush = {}
local TCZoneBrush_mt = Class(TCZoneBrush, ConstructionBrushPlaceable)

-- How near a side the cursor has to be, in metres.
TCZoneBrush.REACH = 1
-- What the size goes in, in metres, with snapping on and off.
TCZoneBrush.SNAP_STEP = 0.5
TCZoneBrush.FREE_STEP = 0.1

function TCZoneBrush.new(subclass_mt, cursor)
    local self = TCZoneBrush:superClass().new(subclass_mt or TCZoneBrush_mt, cursor)
    -- { zone, side }: the side under the cursor, and the one picked up,
    -- with the bounds it's been moved to and its problem, if it can't go there
    -- (TCZoneEvent.REASONS').
    self.hovered = nil
    self.held = nil
    return self
end

function TCZoneBrush:deactivate()
    self.hovered, self.held = nil, nil
    TCZoneOutlines.setEdit(nil)
    TCZoneBrush:superClass().deactivate(self)
end

local function isGone(zone)
    return zone.isDeleted or zone.markedForDeletion
end

-- What the local player can size: their farm's zones, and the yard machine
-- bays if they may place those.
function TCZoneBrush.getSizable(farmId)
    local sizable = TCParking.getZones(farmId)
    if TheContractorSettings.getCanLocalPlayerChange() then
        for _, placeable in ipairs(g_currentMission.placeableSystem.placeables) do
            if PlaceableTCYardBay.isActiveBay(placeable) then
                table.insert(sizable, placeable)
            end
        end
    end
    return sizable
end

-- The nearest side of anything the player can size to x, z, if there's one in
-- reach: { zone, side }. Where two zones meet, the one the cursor's in.
function TCZoneBrush.findSide(farmId, x, z)
    local best, bestDistance = nil, math.huge
    for _, zone in ipairs(TCZoneBrush.getSizable(farmId)) do
        local localX, localZ = PlaceableTCZone.toLocal(zone, x, z)
        if localX ~= nil then
            local bounds = PlaceableTCZone.getBounds(zone)
            local side, distance = PlaceableTCZone.getSideAt(bounds, localX, localZ, TCZoneBrush.REACH)
            if side ~= nil then
                local isInside = localX >= bounds.minX and localX <= bounds.maxX and localZ >= bounds.minZ and
                    localZ <= bounds.maxZ
                distance = distance + (isInside and 0 or 0.01)
                if distance < bestDistance then
                    best, bestDistance = { zone = zone, side = side }, distance
                end
            end
        end
    end
    return best
end

-- The bounds with the side moved to the cursor, the size a whole number of
-- steps.
function TCZoneBrush.getMovedBounds(zone, sideName, x, z, step)
    local localX, localZ = PlaceableTCZone.toLocal(zone, x, z)
    local bounds = PlaceableTCZone.getBounds(zone)
    if localX == nil then
        return bounds
    end
    local side = PlaceableTCZone.SIDES[sideName]
    local opposite = bounds[side.opposite]
    local size = (side.axis == "x" and localX or localZ) - opposite
    return PlaceableTCZone.moveSide(bounds, sideName, opposite + math.floor(size / step + 0.5) * step)
end

function TCZoneBrush:updateSides()
    local x, _, z = self.cursor:getPosition()
    if self.held ~= nil then
        local held = self.held
        if isGone(held.zone) then
            self.held = nil
        elseif x ~= nil then
            held.bounds = TCZoneBrush.getMovedBounds(held.zone, held.side, x, z,
                self.snappingActive and TCZoneBrush.SNAP_STEP or TCZoneBrush.FREE_STEP)
            held.problem = TCZoneEvent.getLandProblem(held.zone, held.bounds)
        end
    end
    self.hovered = nil
    if self.held == nil and x ~= nil and not self.isPlacing and self:hasPlayerPermission() then
        self.hovered = TCZoneBrush.findSide(g_currentMission:getFarmId(), x, z)
    end

    local shown = self.held or self.hovered
    if shown ~= nil then
        TCZoneOutlines.setEdit(shown.zone, shown.side, shown.bounds)
    else
        TCZoneOutlines.setEdit(nil)
    end
end

-- Vanilla's update calls this every frame: the preview follows the cursor
-- and says what's wrong. A side takes its place.
function TCZoneBrush:updatePlaceablePosition()
    local before = (self.held ~= nil and "held") or (self.hovered ~= nil and "hovered") or nil
    self:updateSides()
    local after = (self.held ~= nil and "held") or (self.hovered ~= nil and "hovered") or nil
    if before ~= after then
        self:setInputTextDirty()
    end
    if after == nil then
        TCZoneBrush:superClass().updatePlaceablePosition(self)
        return
    end

    if self.placeable ~= nil then
        setVisibility(self.placeable.rootNode, false)
    end
    if self.held ~= nil and self.held.problem ~= nil then
        self.cursor:setErrorMessage(g_i18n:getText(TCZoneEvent.REASON_KEYS[self.held.problem]))
        return
    end
    local shown = self.held or self.hovered
    local bounds = shown.bounds or PlaceableTCZone.getBounds(shown.zone)
    self.cursor:setMessage(string.format(g_i18n:getText("tc_zone_size"), bounds.maxX - bounds.minX,
        bounds.maxZ - bounds.minZ))
end

function TCZoneBrush:onButtonPrimary(...)
    if self.held ~= nil then
        self:putDown()
    elseif self.hovered ~= nil then
        self.held = { zone = self.hovered.zone, side = self.hovered.side,
            bounds = PlaceableTCZone.copyBounds(PlaceableTCZone.getBounds(self.hovered.zone)) }
        self.hovered = nil
        self:setInputTextDirty()
    else
        TCZoneBrush:superClass().onButtonPrimary(self, ...)
    end
end

function TCZoneBrush:putDown()
    local held = self.held
    if held.problem ~= nil then
        return
    end
    self.held = nil
    self:setInputTextDirty()
    if isGone(held.zone) then
        return
    end
    local bounds = PlaceableTCZone.getBounds(held.zone)
    if PlaceableTCZone.isBigger(held.bounds, bounds) or PlaceableTCZone.isBigger(bounds, held.bounds) then
        g_client:getServerConnection():sendEvent(TCZoneEvent.newSize(NetworkUtil.getObjectId(held.zone),
            held.zone:getOwnerFarmId(), held.bounds))
    end
end

function TCZoneBrush:canCancel()
    return self.held ~= nil or TCZoneBrush:superClass().canCancel(self)
end

function TCZoneBrush:cancel()
    if self.held ~= nil then
        self.held = nil
        self:setInputTextDirty()
        return
    end
    TCZoneBrush:superClass().cancel(self)
end

function TCZoneBrush:getButtonPrimaryText()
    if self.held ~= nil then
        return g_i18n:getText("tc_zone_putDown")
    elseif self.hovered ~= nil then
        return g_i18n:getText("tc_zone_moveSide")
    end
    return TCZoneBrush:superClass().getButtonPrimaryText(self)
end
