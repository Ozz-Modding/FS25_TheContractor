-- Manual Attach (FS25_manualAttach, Wopster) compatibility, and the only
-- place this mod touches its globals.
--
-- Manual Attach makes a player connect an implement's PTO and hoses by hand:
-- its specializations listen for onPostAttach and pull the PTO and hoses off
-- again straight after any hitch that isn't made with the AI already
-- running. Our job-site rigging (TCJobSiteSetup) hitches before the worker's
-- AI starts, so without this a job's cultivator went out on the hitch with
-- no hoses, and couldn't unfold (Manual Attach refuses folding, lowering and
-- turning on without them).
--
-- After each job hitch the server connects them again through Manual
-- Attach's own attach functions, which send its own events, so every client
-- connects them too (VehicleAttachEvent goes out first on the same
-- connection, so a client's own disconnect has already happened).

TCManualAttach = {}

TCManualAttach.MOD_NAME = "FS25_manualAttach"

-- Whether `env` is a Manual Attach with everything we call.
local function isUsable(env)
    if type(env) ~= "table" or env.g_manualAttach == nil or env.ConnectionHosesExtension == nil or
        env.PowerTakeOffExtension == nil then
        return false
    end
    local manualAttach = env.g_manualAttach
    return manualAttach.attachConnectionHoses ~= nil and manualAttach.attachPowerTakeOff ~= nil and
        env.ConnectionHosesExtension.hasConnectionHoses ~= nil and
        env.ConnectionHosesExtension.hasAttachedConnectionHoses ~= nil and
        env.PowerTakeOffExtension.hasPowerTakeOffs ~= nil and
        env.PowerTakeOffExtension.hasAttachedPowerTakeOffs ~= nil
end

-- Manual Attach's environment, or nil when it isn't loaded or isn't a
-- version with what we call. A mod is named after its zip, and one built
-- from its GitHub source can be called anything (FS25_manualAttach_master),
-- so past its ModHub name it's found by its globals.
local function getEnv()
    local env = TheContractorDrivers.getModEnv(TCManualAttach.MOD_NAME)
    if isUsable(env) then
        return env
    end
    for modName in pairs(g_modIsLoaded or {}) do
        env = TheContractorDrivers.getModEnv(modName)
        if isUsable(env) then
            return env
        end
    end
    return nil
end

-- How many of `implement`'s hoses on its current input joint are connected,
-- and how many it has there: vanilla's own hoses and its custom ones (a
-- combine header's multicoupler), hose ends and targets alike. Not every
-- hose need have a target on this attacher, so `total` can stay above
-- `connected` on a rig that's as connected as it gets.
function TCManualAttach.countHoses(implement)
    local connected, total = 0, 0
    local attachable = implement ~= nil and implement.spec_attachable or nil
    local spec = implement ~= nil and implement.spec_connectionHoses or nil
    if attachable == nil or spec == nil then
        return connected, total
    end
    local inputIndex = attachable.inputAttacherJointDescIndex
    if implement.getConnectionHosesByInputAttacherJoint ~= nil and implement.getIsConnectionHoseUsed ~= nil then
        for _, hose in ipairs(implement:getConnectionHosesByInputAttacherJoint(inputIndex) or {}) do
            total = total + 1
            if implement:getIsConnectionHoseUsed(hose) then
                connected = connected + 1
            end
        end
    end
    for _, byInput in ipairs({ spec.customHosesByInputAttacher, spec.customHoseTargetsByInputAttacher }) do
        for _, custom in ipairs(byInput ~= nil and byInput[inputIndex] or {}) do
            total = total + 1
            if custom.isActive then
                connected = connected + 1
            end
        end
    end
    return connected, total
end

-- Server-only. Connects the PTO and hoses Manual Attach left off after
-- `attacher` hitched `implement`, as a player would by hand. Does nothing
-- without Manual Attach. Returns how many connections it made (0-2): the
-- PTO, and the hoses if any more of them were connected.
--
-- The hoses are connected whenever the implement has any, even with some
-- already on: Manual Attach counts one connected hose as "attached", so a
-- rig left half connected would otherwise stay that way. Vanilla's hose
-- connecting skips a hose already in use, so it's safe to repeat. The PTO
-- isn't: vanilla queues another mounting for it each time.
function TCManualAttach.connectAll(attacher, implement)
    local env = getEnv()
    if env == nil or attacher == nil or implement == nil then
        return 0
    end
    local manualAttach = env.g_manualAttach
    local hoses = env.ConnectionHosesExtension
    local pto = env.PowerTakeOffExtension

    local connected = 0
    if pto.hasPowerTakeOffs(implement, attacher) and not pto.hasAttachedPowerTakeOffs(implement, attacher) then
        manualAttach:attachPowerTakeOff(attacher, implement)
        connected = connected + 1
    end
    if hoses.hasConnectionHoses(implement, attacher) then
        local wasAttached = hoses.hasAttachedConnectionHoses(implement)
        local before, total = TCManualAttach.countHoses(implement)
        if not wasAttached or before < total then
            manualAttach:attachConnectionHoses(attacher, implement)
            local after = TCManualAttach.countHoses(implement)
            if not wasAttached or after > before then
                connected = connected + 1
            end
        end
    end

    if connected > 0 then
        TCLog.info("TheContractor: Manual Attach - connected %d of PTO/hoses on '%s'", connected, implement:getName())
    end
    return connected
end

-- Server-only, for the log: `implement`'s PTO ("on", "off", or nil without
-- one) and its hoses (connected, total), as Manual Attach sees them; nil
-- without Manual Attach.
function TCManualAttach.getState(attacher, implement)
    local env = getEnv()
    if env == nil or attacher == nil or implement == nil then
        return nil
    end
    local pto = env.PowerTakeOffExtension
    local ptoState = nil
    if pto.hasPowerTakeOffs(implement, attacher) then
        ptoState = pto.hasAttachedPowerTakeOffs(implement, attacher) and "on" or "off"
    end
    local connected, total = 0, 0
    if env.ConnectionHosesExtension.hasConnectionHoses(implement, attacher) then
        connected, total = TCManualAttach.countHoses(implement)
    end
    return { pto = ptoState, hosesConnected = connected, hosesTotal = total }
end
