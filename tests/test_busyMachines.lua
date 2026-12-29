-- 018 follow-up: why a machine can't be picked for a job
-- (Allocation:getBusyReason), and which busy machines are behind a gap
-- (getBusyMachines): a planter hitched to a tractor a worker's driving.

local COTTON, WHEAT = 2, 3

local function setup()
    local world = stubs.install()
    FruitType = { UNKNOWN = 0, COTTON = COTTON, WHEAT = WHEAT }
    world:load("src/business/Job.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/util/TCEquipmentClass.lua")
    world:load("src/business/Allocation.lua")

    local isTractor = TCEquipmentClass.isTractor
    TCEquipmentClass.isTractor = function(vehicle)
        return vehicle.kind == "tractor" or isTractor(vehicle)
    end

    local flags = { cooldown = {}, stolen = {}, lent = {}, tipped = {}, bindings = {} }
    local jobs = {}
    NetworkUtil.getObjectId = function(vehicle) return vehicle.id end
    local tc = g_currentMission.TheContractor
    tc.Cooldown = { isVehicleInCooldown = function(_, id) return flags.cooldown[id] == true end }
    tc.Theft = { isStolen = function(_, id) return flags.stolen[id] == true end }
    tc.LendRequests = { isLentOut = function(_, id) return flags.lent[id] == true end }
    tc.TippedTrailer = { isAtScene = function(_, id) return flags.tipped[id] == true end }
    tc.Drivers = { getBinding = function(_, vehicle) return flags.bindings[vehicle.id] end }
    tc.Jobs = { getAllJobs = function() return jobs end }

    local function sower(id, seeds)
        return { id = id, spec_sowingMachine = { seeds = seeds, fillUnitIndex = 1 },
            getFillUnitCapacity = function() return 2000 end }
    end
    local fleet = {
        planter = sower(1, { COTTON }),
        drill = sower(2, { WHEAT }),
        tractor = { id = 3, kind = "tractor" },
        tractor2 = { id = 4, kind = "tractor" },
    }
    TheContractorJobGeneration.getFarmVehicles = function()
        return { fleet.planter, fleet.drill, fleet.tractor, fleet.tractor2 }
    end

    local job = { jobType = "sow", fieldId = 55, getFruitTypeIndex = function() return COTTON end }
    return TheContractorAllocation.new(), fleet, flags, jobs, job
end

local function missingBusy(allocation, job)
    local owned, free = allocation:getMissingEquipment(1, job)
    assertEquals(#owned, 0, "the farm owns all it needs")
    return free
end

test("a free machine has no reason", function()
    local allocation, fleet = setup()
    assertEquals(allocation:getBusyReason(1, fleet.planter), nil)
    assertTrue(allocation:isVehicleFree(1, fleet.planter))
end)

test("each way of being busy gives its own reason", function()
    local allocation, fleet, flags, jobs = setup()
    local BUSY = TheContractorAllocation.BUSY
    for flag, reason in pairs({ cooldown = BUSY.COOLDOWN, stolen = BUSY.STOLEN, lent = BUSY.LENT,
        tipped = BUSY.TIPPED }) do
        flags[flag][1] = true
        assertEquals(allocation:getBusyReason(1, fleet.planter), reason)
        assertTrue(not allocation:isVehicleFree(1, fleet.planter), flag)
        flags[flag][1] = nil
    end

    local other = { state = TheContractorJob.STATE.IN_PROGRESS, getAllEquipmentIds = function() return { 1 } end }
    table.insert(jobs, other)
    local reason, detail = allocation:getBusyReason(1, fleet.planter)
    assertEquals(reason, BUSY.JOB)
    assertEquals(detail, other)
    other.state = TheContractorJob.STATE.COMPLETED
    assertEquals(allocation:getBusyReason(1, fleet.planter), nil, "a finished job lets it go")
end)

test("a planter out behind a driven tractor is named, with its driver", function()
    local allocation, fleet, flags, _, job = setup()
    local binding = { workerId = 2 }
    flags.bindings[1], flags.bindings[3] = binding, binding
    -- Busy too, but no use for cotton.
    flags.cooldown[2] = true

    local missing = missingBusy(allocation, job)
    assertEquals(#missing, 1)
    assertEquals(missing[1], "implement")
    local machines = allocation:getBusyMachines(1, job, missing)
    assertEquals(#machines, 1, "not the tractor (another's free) or the drill")
    assertEquals(machines[1].vehicle, fleet.planter)
    assertEquals(machines[1].reason, TheContractorAllocation.BUSY.DRIVER)
    assertEquals(machines[1].detail, binding)
end)

test("with every tractor busy too, they're all named", function()
    local allocation, _, flags, _, job = setup()
    flags.cooldown[1], flags.cooldown[3], flags.lent[4] = true, true, true
    assertEquals(#allocation:getBusyMachines(1, job, missingBusy(allocation, job)), 3)
end)

test("a busy trailer is named for the haulage rig", function()
    local allocation, fleet, flags, _, job = setup()
    allocation.getJobFillTypeIndex = function() return 9 end
    local trailer = { id = 5, spec_trailer = {}, getFillUnits = function() return { {} } end,
        getFillUnitSupportsFillType = function(_, _, fillType) return fillType == 9 end }
    TheContractorJobGeneration.getFarmVehicles = function() return { fleet.planter, fleet.tractor, trailer } end
    flags.stolen[5] = true
    local machines = allocation:getBusyMachines(1, job, { "trailer" }, true)
    assertEquals(#machines, 1)
    assertEquals(machines[1].vehicle, trailer)
end)

test("nothing's named when there's no gap", function()
    local allocation, _, flags, _, job = setup()
    flags.cooldown[3] = true
    assertEquals(#allocation:getBusyMachines(1, job, missingBusy(allocation, job)), 0)
end)

test("every reason has its text, and the driver is found by worker or player", function()
    setup()
    local vehicle = { getFullName = function() return "M" end }
    for _, reason in pairs(TheContractorAllocation.BUSY) do
        if reason ~= "driver" and reason ~= "job" then
            TheContractorAllocation.getBusyMachineText(1, { vehicle = vehicle, reason = reason })
        end
    end
    TheContractorAllocation.getBusyMachineText(1, { vehicle = vehicle, reason = "job",
        detail = { getLocationText = function() return "F" end } })

    TheContractorDrivers = { isSelfBinding = function(binding) return binding.userId ~= nil end }
    TheContractorStaff = { getListName = function(worker) return worker.name end }
    g_currentMission.TheContractor.Staff = {
        getWorker = function(_, _, id) return id == 2 and { name = "Kevin" } or nil end }
    g_currentMission.userManager = { getUserByUserId = function(_, id)
        return id == 7 and { getNickname = function() return "Anna" end } or nil
    end }
    assertEquals(TheContractorAllocation.getDriverName(1, { workerId = 2 }), "Kevin")
    assertEquals(TheContractorAllocation.getDriverName(1, { userId = 7 }), "Anna")
    assertEquals(TheContractorAllocation.getDriverName(1, { userId = 8 }), nil)
    for _, binding in ipairs({ { workerId = 2 }, { userId = 8 } }) do
        TheContractorAllocation.getBusyMachineText(1, { vehicle = vehicle, reason = "driver", detail = binding })
    end
end)

test("busy machines are still owned, and one short isn't, haulage and a breakdown's kit included", function()
    local allocation, fleet, flags, _, job = setup()
    local hasKit = false
    TheContractorRepairContracts = {
        isBreakdownJob = function(asked) return asked.workshop ~= nil end,
        hasBreakdownKit = function() return hasKit end,
    }
    flags.cooldown[1], flags.cooldown[3], flags.cooldown[4] = true, true, true
    assertTrue(allocation:ownsEquipmentFor(1, job), "busy")

    allocation.getJobFillTypeIndex = function() return 9 end
    job.includesHaulage = true
    assertTrue(not allocation:ownsEquipmentFor(1, job), "no trailer")
    job.includesHaulage = nil

    TheContractorJobGeneration.getFarmVehicles = function() return { fleet.drill, fleet.tractor } end
    assertTrue(not allocation:ownsEquipmentFor(1, job), "no planter for cotton")

    local breakdown = { jobType = "adsBreakdown", workshop = { serviceLevel = 1 } }
    assertTrue(not allocation:ownsEquipmentFor(1, breakdown), "no field kit")
    hasKit = true
    assertTrue(allocation:ownsEquipmentFor(1, breakdown), "with it")

    assertTrue(not allocation:ownsEquipmentFor(1, { jobType = "yardBales" }), "can't be judged")
    TheContractorRepairContracts.isBreakdownJob = function() return false end
    assertTrue(allocation:ownsEquipmentFor(1, { jobType = "adsFavour", workshop = {} }), "fitted by hand")
end)
