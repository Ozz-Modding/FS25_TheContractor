-- A zone's size, or what it's for and takes (258, PlaceableTCZone).
--   SIZE     client to server: its new sides (TCZoneBrush); server to all:
--            they've been moved.
--   SETUP    client to server: its role and filter (TCZoneSetup); server to
--            all: they've been set.
--   REFUSED  server to the asker alone: why neither was done.
-- The server checks the zone's the farm's, the size, that new ground is the
-- farm's own land, that nothing's in the way of the change in a repair zone,
-- and drops from the filter whatever doesn't belong. A joining client gets
-- all of it with the zone (PlaceableTCZone:onWriteStream). See
-- src/events/README.md.
--
-- SIZE is a yard machine bay's (183) too. That's nobody's farm's, so it's the
-- host's or an admin's to size, and has to stay whole on its farmland.

TCZoneEvent = {}
local TCZoneEvent_mt = Class(TCZoneEvent, Event)

InitEventClass(TCZoneEvent, "TCZoneEvent")

TCZoneEvent.KIND = {
    SIZE = 1,
    SETUP = 2,
    REFUSED = 3,
}
local KIND = TCZoneEvent.KIND

-- Why a change is refused, and the text for it. The stream sends the place
-- in REASONS.
TCZoneEvent.REASONS = { "size", "land", "inUse", "noPermission", "offYard" }
TCZoneEvent.REASON_KEYS = {
    size = "tc_zone_refused_size",
    land = "tc_zone_refused_land",
    inUse = "tc_zone_refused_inUse",
    noPermission = "tc_yardBay_noPermission",
    offYard = "tc_yardBay_offYard",
}
TCZoneEvent.WARNING_MS = 4000

function TCZoneEvent.emptyNew()
    return Event.new(TCZoneEvent_mt)
end

function TCZoneEvent.newSize(zoneId, farmId, bounds)
    local self = TCZoneEvent.emptyNew()
    self.kind = KIND.SIZE
    self.zoneId, self.farmId, self.bounds = zoneId, farmId, bounds
    return self
end

function TCZoneEvent.newSetup(zoneId, farmId, role, filter)
    local self = TCZoneEvent.emptyNew()
    self.kind = KIND.SETUP
    self.zoneId, self.farmId, self.role, self.filter = zoneId, farmId, role, filter
    return self
end

function TCZoneEvent.newRefused(reason)
    local self = TCZoneEvent.emptyNew()
    self.kind = KIND.REFUSED
    self.reason = reason
    return self
end

function TCZoneEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.kind)
    if self.kind == KIND.REFUSED then
        for index, reason in ipairs(TCZoneEvent.REASONS) do
            if reason == self.reason then
                streamWriteUInt8(streamId, index)
            end
        end
        return
    end
    streamWriteInt32(streamId, self.zoneId)
    streamWriteInt32(streamId, self.farmId)
    if self.kind == KIND.SIZE then
        PlaceableTCZone.writeBounds(streamId, self.bounds)
    else
        PlaceableTCZone.writeRole(streamId, self.role)
        PlaceableTCParkingSlot.writeFilter(streamId, self.filter)
    end
end

function TCZoneEvent:readStream(streamId, connection)
    self.kind = streamReadUInt8(streamId)
    if self.kind == KIND.REFUSED then
        self.reason = TCZoneEvent.REASONS[streamReadUInt8(streamId)]
    else
        self.zoneId = streamReadInt32(streamId)
        self.farmId = streamReadInt32(streamId)
        if self.kind == KIND.SIZE then
            self.bounds = PlaceableTCZone.readBounds(streamId)
        else
            self.role = PlaceableTCZone.readRole(streamId)
            self.filter = PlaceableTCParkingSlot.readFilter(streamId)
        end
    end
    self:run(connection)
end

-- Why the land won't do for the size, or nil. Only new ground counts: land
-- sold since doesn't stop a zone shrinking off it. The brush asks too.
function TCZoneEvent.getLandProblem(zone, bounds)
    if not PlaceableTCZone.isBigger(bounds, PlaceableTCZone.getBounds(zone)) then
        return nil
    end
    local area = PlaceableTCZone.getAreaFor(zone, bounds)
    if PlaceableTCYardBay.isBay(zone) then
        if area == nil or not PlaceableTCYardBay.isWhollyOn(area, zone:getFarmlandId()) then
            return "offYard"
        end
    elseif area == nil or not PlaceableTCZone.isOnOwnLand(area, zone:getOwnerFarmId()) then
        return "land"
    end
    return nil
end

-- Why the server won't make the change, or nil.
function TCZoneEvent.getProblem(zone, kind, bounds, role)
    if kind == KIND.SETUP then
        if role ~= PlaceableTCZone.getRole(zone) and TheContractorRepairContracts.isZoneInUse(zone) then
            return "inUse"
        end
        return nil
    end
    if not PlaceableTCZone.isValidBounds(bounds) then
        return "size"
    end
    local landProblem = TCZoneEvent.getLandProblem(zone, bounds)
    if landProblem ~= nil or PlaceableTCYardBay.isBay(zone) then
        return landProblem
    end
    if TheContractorRepairContracts.isZoneInUse(zone, bounds) then
        return "inUse"
    end
    return nil
end

-- Every machine: the change itself.
local function apply(event, zone)
    if event.kind == KIND.SIZE then
        PlaceableTCZone.setBounds(zone, event.bounds)
    else
        PlaceableTCZone.setUp(zone, event.role, event.filter)
    end
    TCParking.updateVisuals()
end

function TCZoneEvent:run(connection)
    if self.kind == KIND.REFUSED then
        local key = TCZoneEvent.REASON_KEYS[self.reason]
        if key ~= nil then
            g_currentMission:showBlinkingWarning(g_i18n:getText(key), TCZoneEvent.WARNING_MS)
        end
        return
    end

    local zone = NetworkUtil.getObject(self.zoneId)
    local isBay = PlaceableTCYardBay.isBay(zone)
    if self.kind == KIND.SETUP then
        if not PlaceableTCZone.isZone(zone) or self.role == nil then
            return
        end
    elseif PlaceableTCZone.getSizedData(zone) == nil then
        return
    end
    if not g_currentMission:getIsServer() then
        apply(self, zone)
        return
    end

    local problem
    if isBay then
        problem = not TheContractorSettings.getCanConnectionChange(connection) and "noPermission" or nil
    elseif zone:getOwnerFarmId() ~= self.farmId then
        return
    end
    problem = problem or TCZoneEvent.getProblem(zone, self.kind, self.bounds, self.role)
    if problem ~= nil then
        connection:sendEvent(TCZoneEvent.newRefused(problem))
        return
    end
    -- Applied here: the broadcast doesn't loop back in single-player.
    if self.kind == KIND.SIZE then
        apply(self, zone)
        if isBay then
            PlaceableTCYardCentre.refreshYard(zone)
        end
        TCLog.info("TheContractor: farm %d sized a zone to %.1f x %.1f m", self.farmId,
            self.bounds.maxX - self.bounds.minX, self.bounds.maxZ - self.bounds.minZ)
        g_server:broadcastEvent(TCZoneEvent.newSize(self.zoneId, self.farmId, self.bounds))
    else
        self.filter = TCParkingSlotFilter.sanitise(self.role, self.farmId, self.filter)
        apply(self, zone)
        TCLog.info("TheContractor: farm %d set a zone up as %s, taking %s", self.farmId, self.role,
            TCParkingSlotFilter.getSummary(self.role, self.filter))
        g_server:broadcastEvent(TCZoneEvent.newSetup(self.zoneId, self.farmId, self.role, self.filter))
    end
end
