-- TCManualAttach: with FS25_manualAttach loaded, a job hitch (made before
-- the worker's AI starts, so Manual Attach has pulled the PTO and hoses
-- off) gets them connected again through Manual Attach's own attach
-- functions; without it nothing happens.
--
-- The fake follows FS25_manualAttach's g_manualAttach:attachPowerTakeOff /
-- attachConnectionHoses(vehicle, object, noEventSend) and its
-- PowerTakeOffExtension.hasPowerTakeOffs/hasAttachedPowerTakeOffs(object,
-- vehicle) and ConnectionHosesExtension.hasConnectionHoses(object, vehicle)
-- / hasAttachedConnectionHoses(object). An implement's `pto`/`hoses` say
-- whether it has them, `ptoOn`/`hosesOn` whether they're connected.

local function newEnv()
    local env = { calls = {} }
    env.g_manualAttach = {
        attachPowerTakeOff = function(_, vehicle, object, noEventSend)
            table.insert(env.calls, { kind = "pto", vehicle = vehicle, object = object, noEventSend = noEventSend })
            object.ptoOn = true
        end,
        attachConnectionHoses = function(_, vehicle, object, noEventSend)
            table.insert(env.calls, { kind = "hoses", vehicle = vehicle, object = object, noEventSend = noEventSend })
            object.hosesOn = true
            -- Vanilla connects every hose with a target, skipping those in use.
            for _, hose in ipairs(object.hoseList or {}) do
                if hose.hasTarget then
                    hose.used = true
                end
            end
        end,
    }
    env.PowerTakeOffExtension = {
        hasPowerTakeOffs = function(object, vehicle) return object.pto == true and vehicle ~= nil end,
        hasAttachedPowerTakeOffs = function(object) return object.ptoOn == true end,
    }
    env.ConnectionHosesExtension = {
        hasConnectionHoses = function(object, vehicle) return object.hoses == true and vehicle ~= nil end,
        hasAttachedConnectionHoses = function(object) return object.hosesOn == true end,
    }
    return env
end

local function setup(env)
    local world = stubs.install()
    TheContractorDrivers = {
        getModEnv = function(modName)
            if modName == "FS25_manualAttach" then
                return env
            end
            return nil
        end,
    }
    world:load("src/util/TCManualAttach.lua")
    return world
end

local function implement(fields)
    fields.getName = function() return "implement" end
    return fields
end

-- An implement with vanilla's hoses on its input joint: `hoseList` entries
-- are { used, hasTarget } (one with no target on this attacher never
-- connects). Any hose in use is "attached" to Manual Attach.
local function hosedImplement(hoseList, fields)
    fields = fields or {}
    fields.hoses = true
    fields.hoseList = hoseList
    fields.spec_attachable = { inputAttacherJointDescIndex = 1 }
    fields.spec_connectionHoses = {}
    fields.getConnectionHosesByInputAttacherJoint = function(self) return self.hoseList end
    fields.getIsConnectionHoseUsed = function(_, hose) return hose.used == true end
    local vehicle = implement(fields)
    for _, hose in ipairs(hoseList) do
        if hose.used then
            vehicle.hosesOn = true
        end
    end
    return vehicle
end

test("a hitched cultivator gets its PTO and hoses connected, sending Manual Attach's events", function()
    local env = newEnv()
    setup(env)
    local tractor = {}
    local cultivator = implement({ pto = true, hoses = true })

    assertEquals(2, TCManualAttach.connectAll(tractor, cultivator))
    assertTrue(cultivator.ptoOn)
    assertTrue(cultivator.hosesOn)
    assertEquals(2, #env.calls)
    for _, call in ipairs(env.calls) do
        assertEquals(tractor, call.vehicle)
        assertEquals(cultivator, call.object)
        assertEquals(nil, call.noEventSend)
    end
end)

test("only what the implement has, and isn't connected yet, is connected", function()
    local env = newEnv()
    setup(env)
    local tractor = {}

    assertEquals(1, TCManualAttach.connectAll(tractor, implement({ hoses = true })))
    assertEquals("hoses", env.calls[1].kind)

    env.calls = {}
    assertEquals(0, TCManualAttach.connectAll(tractor, implement({ pto = true, ptoOn = true, hoses = true, hosesOn = true })))
    assertEquals(0, TCManualAttach.connectAll(tractor, implement({})))
    assertEquals(0, #env.calls)
end)

test("without Manual Attach, or a version missing what's needed, nothing happens", function()
    setup(nil)
    assertEquals(0, TCManualAttach.connectAll({}, implement({ pto = true, hoses = true })))

    local env = newEnv()
    env.g_manualAttach.attachConnectionHoses = nil
    setup(env)
    assertEquals(0, TCManualAttach.connectAll({}, implement({ pto = true, hoses = true })))
    assertEquals(0, #env.calls)
end)

test("Manual Attach is found under another zip name, past mods that aren't it", function()
    local env = newEnv()
    setup(nil)
    local envs = { FS25_manualAttach_master = env, FS25_other = {} }
    g_modIsLoaded = { FS25_other = true, FS25_noScripts = true, FS25_manualAttach_master = true }
    TheContractorDrivers.getModEnv = function(modName) return envs[modName] end

    assertEquals(2, TCManualAttach.connectAll({}, implement({ pto = true, hoses = true })))
    assertEquals(2, #env.calls)
end)

-- A resumed job's implement is still on its tractor from the save, so the
-- rigging hitches nothing, but its PTO and hoses can have come back off:
-- connectRig connects everything on the rig, down the chain.
local function setupRig(env)
    local world = setup(env)
    AttacherJoints = { getAttacherJointCompatibility = function() return true end }
    TCDispatchFailedEvent = {}
    world:load("src/util/TCEquipmentClass.lua")
    world:load("src/util/TCBallast.lua")
    world:load("src/util/TCEquipmentVisibility.lua")
    world:load("src/util/TCAttachImplementsManually.lua")
    world:load("src/util/TCJobSiteSetup.lua")
    return world
end

local function machine(fields)
    local vehicle = implement(fields)
    vehicle.attached = {}
    function vehicle:getAttachedImplements() return self.attached end
    return vehicle
end

test("everything already on the rig gets its PTO and hoses connected, down the chain", function()
    local env = newEnv()
    setupRig(env)
    local tractor = machine({})
    local tank = machine({ hoses = true })
    local bar = machine({ hoses = true, pto = true })
    local weight = machine({})
    table.insert(tractor.attached, { object = tank })
    table.insert(tractor.attached, { object = weight })
    table.insert(tank.attached, { object = bar })

    assertEquals(3, TCJobSiteSetup.connectRig(tractor))
    assertTrue(tank.hosesOn)
    assertTrue(bar.hosesOn)
    assertTrue(bar.ptoOn)
    assertEquals(3, #env.calls)
    for _, call in ipairs(env.calls) do
        if call.object == bar then
            assertEquals(tank, call.vehicle)
        else
            assertEquals(tractor, call.vehicle)
        end
    end
end)

test("what's already connected on the rig is left alone", function()
    local env = newEnv()
    setupRig(env)
    local tractor = machine({})
    table.insert(tractor.attached, { object = machine({ pto = true, ptoOn = true, hoses = true, hosesOn = true }) })

    assertEquals(1, TCJobSiteSetup.connectRig(tractor))
    assertEquals(0, #env.calls)
end)

test("a half-connected implement gets the rest of its hoses connected", function()
    local env = newEnv()
    setup(env)
    local tractor = {}
    local seeder = hosedImplement({ { used = true, hasTarget = true }, { hasTarget = true }, { hasTarget = true } })

    assertEquals(1, TCManualAttach.connectAll(tractor, seeder))
    assertEquals(3, (TCManualAttach.countHoses(seeder)))
    assertEquals("hoses", env.calls[1].kind)
end)

test("hoses with no target on the tractor don't count as a connection made", function()
    local env = newEnv()
    setup(env)
    local seeder = hosedImplement({ { used = true, hasTarget = true }, { hasTarget = false } })

    assertEquals(0, TCManualAttach.connectAll({}, seeder))
    local connected, total = TCManualAttach.countHoses(seeder)
    assertEquals(1, connected)
    assertEquals(2, total)
end)

test("a header's custom hoses count with its others", function()
    setup(newEnv())
    local header = hosedImplement({ { used = true } })
    header.spec_connectionHoses = {
        customHosesByInputAttacher = { [1] = { { isActive = true }, { isActive = false } } },
        customHoseTargetsByInputAttacher = { [1] = { { isActive = true } } },
    }
    local connected, total = TCManualAttach.countHoses(header)
    assertEquals(3, connected)
    assertEquals(4, total)
end)

test("the rig's state is read per implement, down the chain", function()
    setupRig(newEnv())
    local tractor = machine({})
    local tank = machine({ pto = true, ptoOn = true })
    local bar = hosedImplement({ { used = true }, {} })
    bar.attached = {}
    bar.getAttachedImplements = function(self) return self.attached end
    table.insert(tractor.attached, { object = tank })
    table.insert(tank.attached, { object = bar })

    local tankState = TCManualAttach.getState(tractor, tank)
    assertEquals("on", tankState.pto)
    assertEquals(0, tankState.hosesTotal)
    local barState = TCManualAttach.getState(tank, bar)
    assertEquals(nil, barState.pto)
    assertEquals(1, barState.hosesConnected)
    assertEquals(2, barState.hosesTotal)
    assertTrue(TCJobSiteSetup.describeRig(tractor) ~= "")

    setupRig(nil)
    assertEquals(nil, TCManualAttach.getState(tractor, tank))
    assertEquals("", TCJobSiteSetup.describeRig(tractor))
end)

test("connectRig counts the connections it made", function()
    setupRig(newEnv())
    local tractor = machine({})
    table.insert(tractor.attached, { object = machine({ pto = true, hoses = true }) })
    table.insert(tractor.attached, { object = machine({ pto = true, ptoOn = true }) })

    local count, connections = TCJobSiteSetup.connectRig(tractor)
    assertEquals(2, count)
    assertEquals(2, connections)
    count, connections = TCJobSiteSetup.connectRig(tractor)
    assertEquals(0, connections)
end)

-- Dispatch checks a started job's rig RIG_CHECK_MS later: anything that's
-- come off since goes back on, while the job's AI is still running.
local function setupRigCheck()
    local env = newEnv()
    local world = setupRig(env)
    world:load("src/business/Dispatch.lua")
    world.jobs = {}
    g_currentMission.TheContractor.Jobs = { getJobById = function(_, jobId) return world.jobs[jobId] end }
    local dispatch = TheContractorDispatch.new()
    local tractor = machine({ id = 41 })
    world.objects[41] = tractor
    local cultivator = machine({ pto = true, hoses = true })
    table.insert(tractor.attached, { object = cultivator })
    local job = { id = 7 }
    world.jobs[job.id] = job
    return env, dispatch, job, tractor, cultivator
end

test("a rig whose PTO came off after the AI started is connected again at the check", function()
    local env, dispatch, job, tractor, cultivator = setupRigCheck()
    dispatch:checkRig(job, tractor, "at AI start")
    assertTrue(cultivator.ptoOn)
    dispatch.aiJobByOurJobId[job.id] = {}
    dispatch.rigChecksByJobId[job.id] = { vehicleId = tractor.id, remainingMs = TheContractorDispatch.RIG_CHECK_MS }

    cultivator.ptoOn = false
    env.calls = {}
    dispatch:updateRigChecks(TheContractorDispatch.RIG_CHECK_MS - 1)
    assertEquals(0, #env.calls)
    dispatch:updateRigChecks(1)
    assertTrue(cultivator.ptoOn)
    assertEquals(1, #env.calls)
    assertEquals(nil, dispatch.rigChecksByJobId[job.id])
end)

test("no check once the job's AI has stopped, or its machine is gone", function()
    local env, dispatch, job, tractor, cultivator = setupRigCheck()
    dispatch.rigChecksByJobId[job.id] = { vehicleId = tractor.id, remainingMs = 1 }
    dispatch:updateRigChecks(1)
    assertEquals(0, #env.calls)
    assertEquals(nil, dispatch.rigChecksByJobId[job.id])

    dispatch.aiJobByOurJobId[job.id] = {}
    tractor.isDeleted = true
    dispatch.rigChecksByJobId[job.id] = { vehicleId = tractor.id, remainingMs = 1 }
    dispatch:updateRigChecks(1)
    assertEquals(0, #env.calls)
    assertTrue(not cultivator.ptoOn)

    dispatch.rigChecksByJobId[job.id] = { vehicleId = tractor.id, remainingMs = 1 }
    dispatch:forgetFarm(1, { job.id })
    assertEquals(nil, dispatch.rigChecksByJobId[job.id])
end)
