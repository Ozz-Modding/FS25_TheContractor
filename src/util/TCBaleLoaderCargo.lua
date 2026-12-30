-- Bales on a bale trailer (vanilla's BaleLoader) stay on it when it's hidden,
-- parked or teleported.
--
-- Vanilla loses them. BaleLoader:removeFromPhysics unlinks each bale from the
-- trailer and leaves it where it stood in the world, and addToPhysics links
-- it back at whatever offset it has from the trailer by then. Move the
-- trailer in between (our parking, vanilla's teleport, EasyDev's) and the
-- bales are still counted, but hang in the air as far off as it was moved.
-- A trailer hidden for a while also left its bales in sight behind it, and
-- a save made meanwhile kept their world position as their place on it.
--
-- So while the trailer's out of physics its bales are carried: held on their
-- places by vanilla's own mount without physics (MountableObject:mount),
-- which moves, hides and saves them with it. They're let go again, where the
-- trailer has got to, just before vanilla puts them back into physics, so it
-- finds them as it left them, only in the right place.
--
-- Hooked on the specialization, so it holds for every teleport, whoever
-- does it. Every machine does it for itself, as leaving physics is local
-- and a client mounts its own bales.
--
-- Only for a BaleLoader. Bales loose or strapped on a flatbed aren't its
-- cargo as far as vanilla's concerned.

TCBaleLoaderCargo = {}

local function getBale(baleId)
    local bale = NetworkUtil.getObject(baleId)
    if bale == nil or bale.isDeleted then
        return nil
    end
    return bale
end

-- Mounts the bale on the node where it is now, out of physics.
local function carry(vehicle, bale, node)
    local x, y, z = localToLocal(bale.nodeId, node, 0, 0, 0)
    local rx, ry, rz = localRotationToLocal(bale.nodeId, node, 0, 0, 0)
    bale:mount(vehicle, node, x, y, z, rx, ry, rz)
    -- Saved with the trailer, not as a bale of its own too.
    bale:setNeedsSaving(false)
    table.insert(vehicle.tcCarriedBales, bale)
end

-- Lets the carried bales go where they are, out of physics as vanilla's
-- removeFromPhysics leaves them. Returns them.
local function release(vehicle)
    local released = {}
    for _, bale in ipairs(vehicle.tcCarriedBales or {}) do
        if not bale.isDeleted and bale.mountObject == vehicle then
            bale:unmount()
            bale:removeFromPhysics()
            table.insert(released, bale)
        end
    end
    vehicle.tcCarriedBales = nil
    return released
end

function TCBaleLoaderCargo.removeFromPhysics(vehicle, vanillaFunc, superFunc)
    -- Taken out twice running: vanilla's meets them as it left them.
    release(vehicle)
    if not vanillaFunc(vehicle, superFunc) then
        return false
    end

    vehicle.tcCarriedBales = {}
    local spec = vehicle.spec_baleLoader
    for _, balePlace in pairs(spec.balePlaces) do
        for _, baleId in pairs(balePlace.bales or {}) do
            local bale = getBale(baleId)
            if bale ~= nil then
                carry(vehicle, bale, balePlace.node)
            end
        end
    end
    for _, baleId in ipairs(spec.startBalePlace.bales) do
        local bale = getBale(baleId)
        if bale ~= nil then
            carry(vehicle, bale, spec.startBalePlace.node)
        end
    end
    return true
end

function TCBaleLoaderCargo.addToPhysics(vehicle, vanillaFunc, superFunc)
    release(vehicle)
    return vanillaFunc(vehicle, superFunc)
end

-- Deleted while out of physics: its bales are left in the world, as vanilla
-- leaves those of any other trailer.
function TCBaleLoaderCargo.onDelete(vehicle)
    for _, bale in ipairs(release(vehicle)) do
        bale:addToPhysics()
        bale:setNeedsSaving(true)
    end
end

-- At source time, before the vehicle types take the functions.
if BaleLoader ~= nil and not BaleLoader.tcCargoHookInstalled and BaleLoader.removeFromPhysics ~= nil and
    BaleLoader.addToPhysics ~= nil and BaleLoader.onDelete ~= nil then
    BaleLoader.removeFromPhysics = Utils.overwrittenFunction(BaleLoader.removeFromPhysics,
        TCBaleLoaderCargo.removeFromPhysics)
    BaleLoader.addToPhysics = Utils.overwrittenFunction(BaleLoader.addToPhysics, TCBaleLoaderCargo.addToPhysics)
    BaleLoader.onDelete = Utils.prependedFunction(BaleLoader.onDelete, TCBaleLoaderCargo.onDelete)
    BaleLoader.tcCargoHookInstalled = true
end
