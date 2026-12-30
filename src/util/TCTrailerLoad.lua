-- Bales and pallets sitting on a machine that nothing carries along when it's
-- hidden or parked: strapped or loose on a flatbed, or held on a fork. Moving
-- the machine would leave them behind, so parking leaves a loaded one where
-- it stands (TheContractorParking:leaveLoaded).
--
-- Vanilla knows what's strapped down or held. For what's loose, a trailer
-- with straps is asked what they'd go round (vanilla's own check, belt by
-- belt, which fastens nothing). Any other is checked by where the farm's
-- bales and the map's pallets are: over it, and too high to be on the ground.
--
-- A bale trailer's own bales go with it (TCBaleLoaderCargo), and a baler's
-- or wrapper's are its work, so those are never loaded. Server only, and
-- only while the machine's in sight: once hidden, its load is already behind.

TCTrailerLoad = {}

-- How high above the ground a load's own origin is at least: a bale's is its
-- middle (a big round one on the ground is at 0.9 m), a pallet's its bottom.
TCTrailerLoad.MIN_BALE_HEIGHT = 1.0
TCTrailerLoad.MIN_PALLET_HEIGHT = 0.4

local function hasStrappedLoad(vehicle)
    local spec = vehicle.spec_tensionBelts
    return spec ~= nil and spec.objectsToJoint ~= nil and next(spec.objectsToJoint) ~= nil
end

local function hasHeldLoad(vehicle)
    local spec = vehicle.spec_dynamicMountAttacher
    return spec ~= nil and spec.dynamicMountedObjects ~= nil and next(spec.dynamicMountedObjects) ~= nil
end

-- What the straps would go round. Vanilla only looks as far as the next belt
-- when that one's fastened, so each is given the gap to its neighbours.
local function hasLoadInStraps(vehicle)
    local spec = vehicle.spec_tensionBelts
    if spec == nil or not spec.hasTensionBelts or spec.sortedBelts == nil or vehicle.getObjectToMount == nil then
        return false
    end
    local function getGap(belt, other)
        if other == nil then
            return nil
        end
        local x = localToLocal(belt.startNode, other.startNode, 0, 0, 0)
        return math.abs(x)
    end
    for index, belt in ipairs(spec.sortedBelts) do
        local _, count = vehicle:getObjectToMount({
            id = belt.id,
            startNode = belt.startNode,
            endNode = belt.endNode,
            offset = belt.offset,
            height = belt.height,
            offsetLeft = belt.offsetLeft or getGap(belt, spec.sortedBelts[index - 1]),
            offsetRight = belt.offsetRight or getGap(belt, spec.sortedBelts[index + 1]),
        })
        if (count or 0) > 0 then
            return true
        end
    end
    return false
end

-- Whether the node is over the vehicle and at least minHeight off the ground.
local function isOver(vehicle, node, minHeight)
    if node == nil or node == 0 then
        return false
    end
    local x, y, z = getWorldTranslation(node)
    local localX, _, localZ = worldToLocal(vehicle.rootNode, x, y, z)
    local size = vehicle.size
    return math.abs(localX - (size.widthOffset or 0)) <= size.width * 0.5 and
        math.abs(localZ - (size.lengthOffset or 0)) <= size.length * 0.5 and
        y - getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z) >= minHeight
end

local function hasLooseLoad(vehicle)
    local size = vehicle.size
    if vehicle.rootNode == nil or size == nil or size.width == nil or size.length == nil then
        return false
    end
    local itemSystem = g_currentMission.itemSystem
    for _, entry in pairs(itemSystem ~= nil and itemSystem.itemsToSave or {}) do
        local item = entry.item
        if item ~= nil and not item.isDeleted and item.isa ~= nil and item:isa(Bale) and item.mountObject == nil and
            isOver(vehicle, item.nodeId, TCTrailerLoad.MIN_BALE_HEIGHT) then
            return true
        end
    end
    for _, other in ipairs(g_currentMission.vehicleSystem.vehicles) do
        if other.isPallet and other ~= vehicle and not other.isDeleted and
            isOver(vehicle, other.rootNode, TCTrailerLoad.MIN_PALLET_HEIGHT) then
            return true
        end
    end
    return false
end

-- Whether moving the vehicle would leave a load behind.
function TCTrailerLoad.isLoaded(vehicle)
    if vehicle == nil or vehicle.isDeleted or vehicle.spec_baleLoader ~= nil or vehicle.spec_baler ~= nil or
        vehicle.spec_baleWrapper ~= nil or TCEquipmentVisibility.isHidden(NetworkUtil.getObjectId(vehicle)) then
        return false
    end
    return hasStrappedLoad(vehicle) or hasHeldLoad(vehicle) or hasLoadInStraps(vehicle) or hasLooseLoad(vehicle)
end
