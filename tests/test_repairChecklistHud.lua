-- The checklist box for a workshop job's machine: looking on foot at it
-- (or its attachment) shows the Workshop tab's checklist in a box of its
-- own: the progress, what's left with how to fix it, then what's done.
-- Only the local farm's jobs, only with ADS's repair contracts on, rebuilt
-- at most once a second and drawn every frame. The customer's
-- expectations (186) go with it: the tier each consumable came in with,
-- new OEM parts, and a warning for anything fitted below that.
-- The real TCRepairChecklist, TCRepairChecklistHud and 186's
-- getSubstandardGrade; ADS's view, the rest of the repair contracts and
-- the HUD faked.

local function setup()
    local world = stubs.install()
    world.vanillaUpdates, world.vanillaDeletes = 0, 0
    PlayerHUDUpdater = {
        update = function() world.vanillaUpdates = world.vanillaUpdates + 1 end,
        delete = function() world.vanillaDeletes = world.vanillaDeletes + 1 end,
    }
    Platform = { playerInfo = { showVehicleInfo = true } }
    InfoDisplayKeyValueBox = {}
    g_time = 0

    world.adsActive = true
    world.progressReads = 0
    -- vehicleId -> getProgress's result; vehicleId -> getFarmPlan's.
    world.progress, world.farmPlans = {}, {}
    world:load("src/util/TCADSRepairContracts.lua")
    -- The real getFaultChecklist, with ADS's reads faked.
    TCADSRepairContracts.isActive = function() return world.adsActive end
    TCADSRepairContracts.getProgress = function(vehicle)
        world.progressReads = world.progressReads + 1
        return world.progress[vehicle.id]
    end
    TCADSRepairContracts.getText = function(key) return "ads:" .. tostring(key) end
    TCADSRepairContracts.getUpgradeNames = function(toolIds) return table.concat(toolIds, ", ") end
    -- vehicleId -> getFittedParts' list; vehicleId -> { consumableId -> tier now }.
    world.fittedParts, world.tiers = {}, {}
    TCADSRepairContracts.getFittedParts = function(vehicle) return world.fittedParts[vehicle.id] end
    TCADSRepairContracts.getEnv = function()
        return { ADS_Consumables = {
            OIL_TIERS = { LIZARD = 1, ORIGINAL = 2, PREMIUM = 3 },
            LUBRICATION_KEYS = { chassisLubrication = true },
            getTierIndex = function(tier) return ({ LIZARD = 1, ORIGINAL = 2, PREMIUM = 3 })[tier] end,
            getConsumableState = function(vehicle, consumableId)
                local tiers = world.tiers[vehicle.id] or {}
                return tiers[consumableId] ~= nil and { tier = tiers[consumableId] } or nil
            end,
            getStateTier = function(state) return state.tier end,
        } }
    end

    world.jobsByVehicleId = {}
    -- getSubstandardGrade's the real one: what the customer will judge.
    world:load("src/business/RepairContracts.lua")
    local getSubstandardGrade = TheContractorRepairContracts.getSubstandardGrade
    TheContractorRepairContracts = {
        getSubstandardGrade = getSubstandardGrade,
        SUBSTANDARD_GRADE = { USED = "used", AFTERMARKET = "aftermarket" },
        ADS_PART_TYPE_AFTERMARKET = "AFTERMARKET",
        getVehicle = function(job) return job.machine end,
        isFavourJob = function(job) return job.favour == true end,
        getWorkKey = function(job) return job.favour and "favour" or job.workshop.kind end,
        getFarmPlan = function(job, vehicle)
            world.farmPlanJob = job
            return world.farmPlans[vehicle.id]
        end,
    }
    g_currentMission.TheContractor.RepairContracts = {
        getJobForVehicle = function(_, vehicle) return world.jobsByVehicleId[vehicle.id] end,
    }

    world.boxes = {}
    g_currentMission.hud = {
        infoDisplay = {
            createBox = function()
                local box = { lines = {} }
                function box:clear() self.lines, self.title, self.shown = {}, nil, false end
                function box:setTitle(title) self.title = title end
                function box:addLine(label, value, isWarning)
                    table.insert(self.lines, { label = label, value = value, isWarning = isWarning })
                end
                function box:showNextFrame() self.shown = true end
                table.insert(world.boxes, box)
                return box
            end,
            destroyBox = function(_, box) box.destroyed = true end,
        },
    }

    world:load("src/util/TCRepairChecklist.lua")
    world:load("src/util/TCRepairChecklistHud.lua")
    world.updater = { isVehicle = true }
    return world
end

local function addJob(world, def)
    local machine = world:addVehicle({ name = "Machine", farmId = 1 })
    local job = { id = def.id or 1, farmId = def.farmId or 1, favour = def.favour,
        workshop = { kind = def.kind or "repair" }, machine = machine }
    world.jobsByVehicleId[machine.id] = job
    if def.attachment then
        local attachment = world:addVehicle({ name = "Attachment", farmId = 1 })
        world.jobsByVehicleId[attachment.id] = job
        job.attachment = attachment
    end
    return job, machine
end

local function look(world, vehicle)
    world.updater.object = vehicle
    for _, box in ipairs(world.boxes) do
        box:clear()
    end
    PlayerHUDUpdater.update(world.updater, 16)
    return world.boxes[1]
end

-- A fault the farm can only replace, for want of a tool to repair it.
local function replaceOnlyFault(id)
    return { id = id, options = {
        { operation = "repair", canDo = false, missing = { "machineTools" } },
        { operation = "replacement", canDo = true },
    } }
end

test("a job's machine shows the checklist: progress, the parts expected, what's left, then what's done", function()
    local world = setup()
    local job, machine = addJob(world, {})
    world.progress[machine.id] = { total = 3, fixed = 1, items = {
        { id = "1", kind = "fault", nameKey = "engine", componentId = "engine", operation = "repair", done = true },
        { id = "2", kind = "fault", nameKey = "gearbox", componentId = "gearbox", operation = "repair", done = false },
        { id = "3", kind = "consumable", nameKey = "oil", consumableId = "motorOil", operation = "topUp", done = false },
    } }
    world.farmPlans[machine.id] = { faults = { replaceOnlyFault("2") } }
    world.tiers[machine.id] = { motorOil = "ORIGINAL" }

    local content = TCRepairChecklistHud.getContent(job)
    assertEquals(content.titleKey, "tc_repair_kindChip_repair")
    assertEquals(#content.lines, 5)
    local progress = content.lines[1]
    assertEquals(progress.labelKey, "tc_jobDetails_progress")
    assertEquals(progress.valueKey, "tc_repair_progressFixed")
    assertEquals(progress.valueArgs[1], 1)
    assertEquals(progress.valueArgs[2], 3)
    assertTrue(not progress.isWarning, "every fault known")
    local parts = content.lines[2]
    assertEquals(parts.labelKey, "tc_repair_expectedParts", "a fault's to do: new OEM")
    assertEquals(parts.expectation.partTypeKey, "ads_spec_part_types_oem")
    local gearbox = content.lines[3]
    assertEquals(gearbox.nameKey, "gearbox", "what's left first")
    assertEquals(gearbox.row.chipKey, "tc_repair_methodChip_replacement")
    assertTrue(gearbox.isWarning, "replace only: a repair needs a tool")
    local oil = content.lines[4]
    assertEquals(oil.row.chipKey, "tc_repair_methodChip_topUp")
    assertEquals(oil.row.tierKey, "ads_ws_quality_original", "the tier it came in with")
    assertTrue(not oil.isWarning)
    local engine = content.lines[5]
    assertEquals(engine.nameKey, "engine", "then what's done")
    assertEquals(engine.row.chipKey, "tc_repair_chipFixed")
    assertTrue(not engine.isWarning)
    assertEquals(world.farmPlanJob, job, "the job's own plan (a breakdown's field places)")

    local box = look(world, machine)
    assertEquals(world.vanillaUpdates, 1, "vanilla's update still runs")
    assertTrue(box.shown)
    assertEquals(#box.lines, 5)
    assertEquals(box.lines[3].label, "ads:gearbox", "named in ADS's words")
    assertTrue(box.lines[3].isWarning)
end)

test("a service counts what's serviced; a hidden fault makes the progress a warning", function()
    local world = setup()
    local job, machine = addJob(world, { kind = "maintenance" })
    world.progress[machine.id] = { total = 2, fixed = 2, items = {
        { id = "1", kind = "consumable", nameKey = "oil", consumableId = "motorOil", operation = "change", done = true },
        { id = "2", kind = "consumable", nameKey = "filter", consumableId = "oilFilter", operation = "replace",
            done = true },
    } }
    local content = TCRepairChecklistHud.getContent(job)
    assertEquals(content.titleKey, "tc_repair_kindChip_maintenance")
    assertEquals(content.lines[1].valueKey, "tc_repair_progressServiced")
    assertEquals(content.lines[2].row.chipKey, "tc_repair_chipServiced", "no parts row: no fault to do")

    local repair, repairMachine = addJob(world, { id = 2 })
    world.progress[repairMachine.id] = { fixed = 1, items = {
        { id = "1", kind = "fault", nameKey = "engine", operation = "repair", done = true },
    } }
    content = TCRepairChecklistHud.getContent(repair)
    assertEquals(content.lines[1].valueKey, "tc_repair_progressSoFar")
    assertEquals(content.lines[1].valueArgs[1], 1)
    assertTrue(content.lines[1].isWarning, "a fault may still be hidden")

    world.progress[repairMachine.id] = { fixed = 0, items = {} }
    content = TCRepairChecklistHud.getContent(repair)
    assertEquals(content.lines[1].valueKey, "tc_repair_progressNotInspected")
    assertEquals(#content.lines, 1, "nothing found, nothing listed")
end)

test("a favour's part keeps its size and the tier it came in with", function()
    local world = setup()
    local job, machine = addJob(world, { favour = true })
    world.progress[machine.id] = { total = 1, fixed = 0, items = {
        { id = "1", kind = "consumable", nameKey = "battery", consumableId = "battery", operation = "replace",
            grade = "M", done = false },
    } }
    world.tiers[machine.id] = { battery = "PREMIUM" }
    local content = TCRepairChecklistHud.getContent(job)
    assertEquals(content.titleKey, "tc_repair_kindChip_favour")
    assertEquals(content.lines[2].row.chipKey, "tc_repair_methodChip_replace")
    assertEquals(content.lines[2].row.grade, "M")
    assertEquals(content.lines[2].row.tierKey, "ads_ws_quality_premium")
    assertEquals(#TCRepairChecklistHud.format(content).lines, 2)
end)

test("a lubrication point's tier is its grease type", function()
    local world = setup()
    local job, machine = addJob(world, { kind = "maintenance" })
    world.progress[machine.id] = { total = 1, fixed = 0, items = {
        { id = "1", kind = "consumable", nameKey = "chassis", consumableId = "chassisLubrication",
            operation = "grease", done = false },
    } }
    world.tiers[machine.id] = { chassisLubrication = "ORIGINAL" }
    assertEquals(TCRepairChecklistHud.getContent(job).lines[2].row.tierKey, "ads_grease_type_original")
end)

test("what came in with is remembered once a different tier's gone in", function()
    local world = setup()
    local job, machine = addJob(world, { kind = "maintenance" })
    world.progress[machine.id] = { total = 1, fixed = 0, items = {
        { id = "1", kind = "consumable", nameKey = "oil", consumableId = "motorOil", operation = "change", done = false },
    } }
    -- Drained and refilled with better: still due, came in with Original.
    world.tiers[machine.id] = { motorOil = "PREMIUM" }
    world.fittedParts[machine.id] = {
        { kind = "consumable", id = "motorOil", nameKey = "oil", tier = "PREMIUM", acceptedTier = "ORIGINAL" },
    }
    local row = TCRepairChecklistHud.getContent(job).lines[2].row
    assertEquals(row.tierKey, "ads_ws_quality_original")
    assertEquals(row.substandardKey, nil, "better is fine")
    assertEquals(row.tone, "info")
end)

test("anything fitted below what the customer expects is a warning, on the checklist or not", function()
    local world = setup()
    local job, machine = addJob(world, {})
    world.progress[machine.id] = { total = 3, fixed = 3, items = {
        { id = "1", kind = "fault", nameKey = "engine", componentId = "engine", operation = "repair", done = true },
        { id = "2", kind = "fault", nameKey = "gearbox", componentId = "gearbox", operation = "repair", done = true },
        { id = "3", kind = "consumable", nameKey = "oil", consumableId = "motorOil", operation = "change", done = true },
    } }
    world.tiers[machine.id] = { motorOil = "LIZARD", coolant = "LIZARD" }
    world.fittedParts[machine.id] = {
        { kind = "component", id = "engine", nameKey = "engine", partType = "OEM", used = true },
        { kind = "component", id = "gearbox", nameKey = "gearbox", partType = "PREMIUM", used = false },
        { kind = "consumable", id = "motorOil", nameKey = "oil", tier = "LIZARD", acceptedTier = "ORIGINAL" },
        -- Not on the list, but judged all the same: two tiers down.
        { kind = "consumable", id = "coolant", nameKey = "coolant", tier = "LIZARD", acceptedTier = "PREMIUM" },
    }
    local content = TCRepairChecklistHud.getContent(job)
    assertEquals(#content.lines, 5, "progress, three items, the coolant")
    local engine, gearbox, oil, coolant = content.lines[2], content.lines[3], content.lines[4], content.lines[5]
    assertEquals(engine.row.substandardKey, "ads_spec_part_types_used", "a taken-out OEM part is used")
    assertTrue(engine.isWarning)
    assertEquals(engine.row.chipKey, "tc_repair_chipFixed", "still fixed")
    assertEquals(gearbox.row.substandardKey, nil, "premium is fine")
    assertTrue(not gearbox.isWarning)
    assertEquals(oil.row.substandardKey, "ads_ws_quality_lizard")
    assertEquals(oil.row.tierKey, "ads_ws_quality_original", "against what it came in with")
    assertTrue(oil.isWarning)
    assertEquals(coolant.nameKey, "coolant")
    assertTrue(coolant.row.extra)
    assertEquals(coolant.row.chipKey, "tc_repair_chipSubstandard")
    assertEquals(coolant.row.substandardKey, "ads_ws_quality_lizard")
    assertEquals(coolant.row.tierKey, "ads_ws_quality_premium")
    assertTrue(coolant.isWarning)
    assertEquals(#TCRepairChecklistHud.format(content).lines, 5)
end)

test("the attachment shows its machine's checklist", function()
    local world = setup()
    local job, machine = addJob(world, { attachment = true })
    world.progress[machine.id] = { total = 0, fixed = 0, items = {} }
    local box = look(world, job.attachment)
    assertTrue(box.shown)
    assertEquals(#box.lines, 1)
end)

test("no box for another farm's job, without ADS, with vehicle info off, or for any other vehicle", function()
    local world = setup()
    local _, other = addJob(world, { farmId = 2 })
    world.progress[other.id] = { total = 0, fixed = 0, items = {} }
    look(world, other)
    assertEquals(#world.boxes, 0, "another farm's: no box made at all")

    local _, machine = addJob(world, { id = 2 })
    world.progress[machine.id] = { total = 0, fixed = 0, items = {} }
    world.adsActive = false
    look(world, machine)
    assertEquals(#world.boxes, 0, "ADS's repair contracts off")

    world.adsActive = true
    Platform.playerInfo.showVehicleInfo = false
    g_time = 5000
    look(world, machine)
    assertEquals(#world.boxes, 0, "vehicle info off")

    Platform.playerInfo.showVehicleInfo = true
    local tractor = world:addVehicle({ name = "Tractor", farmId = 1 })
    look(world, tractor)
    assertEquals(#world.boxes, 0, "not a workshop job's")

    local box = look(world, machine)
    assertTrue(box.shown, "the job's own machine")
    world.updater.isVehicle = false
    box = look(world, machine)
    assertTrue(not box.shown, "not looking at a vehicle")
end)

test("rebuilt at most once a second, drawn every frame, and destroyed with the updater", function()
    local world = setup()
    local _, machine = addJob(world, {})
    world.progress[machine.id] = { total = 1, fixed = 0, items = {
        { id = "1", kind = "fault", nameKey = "engine", operation = "repair", done = false },
    } }
    look(world, machine)
    assertEquals(world.progressReads, 1)
    g_time = 500
    local box = look(world, machine)
    assertEquals(world.progressReads, 1, "cached")
    assertTrue(box.shown, "still drawn")
    assertEquals(world.updater.tcRepairChecklist.content.lines[3].row.chipKey, "tc_repair_methodChip_repair")

    world.progress[machine.id].fixed = 1
    world.progress[machine.id].items[1].done = true
    g_time = 1000
    box = look(world, machine)
    assertEquals(world.progressReads, 2, "a second on")
    assertTrue(box.shown)
    assertEquals(world.updater.tcRepairChecklist.content.lines[2].row.chipKey, "tc_repair_chipFixed")
    assertEquals(#world.boxes, 1, "one box per updater")

    PlayerHUDUpdater.delete(world.updater)
    assertEquals(world.vanillaDeletes, 1)
    assertTrue(world.boxes[1].destroyed)
    assertEquals(world.updater.tcRepairChecklistBox, nil)
end)
