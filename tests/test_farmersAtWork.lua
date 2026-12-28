-- 250: a farmer out on their own field (FarmersAtWork, TCFarmerFieldAI): the
-- machines picked for the work, one farmer at a time, what they choose to do and
-- when, the field completed at the day's end, coming and going unseen, the
-- outing's effect on the field and the fleet, its save and sync, the tanks,
-- access and the helper limit.

local STAGE

local function setup()
    local world = stubs.install()
    AccessHandler = { EVERYONE = 0 }
    world:load("src/business/Relationships.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/business/FarmerFleet.lua")
    world:load("src/util/TCFarmerFieldAI.lua")
    world:load("src/util/TCLeasedKit.lua")
    HarvestMission, SowMission, g_missionManager = nil, nil, nil
    world:load("src/business/FarmersAtWork.lua")
    STAGE = TheContractorFarmersAtWork.STAGE
    TCVehicleLock = { refresh = function() end }
    TCFarmersAtWorkEvent = { new = function(outing) return { outing = outing } end }
    TheContractorFarmerFleet.getModelPower = function(xmlFilename)
        return ({ weak = 120, strong = 180 })[xmlFilename]
    end
    world.farmer = { id = 7, name = "Farmer", machines = {
        { id = 1, role = "mediumTractor", xmlFilename = "weak" },
        { id = 2, role = "mediumTractor", xmlFilename = "strong" },
        { id = 3, role = "combine", xmlFilename = "combine" },
        { id = 4, role = "header", attachedTo = 3, xmlFilename = "header" },
        { id = 5, role = "cultivator", xmlFilename = "cultivator" },
    } }
    world.protected, world.customerId, world.problem = false, 7, {}
    world.today, world.players, world.finished, world.enabled = 10, {}, {}, true
    world.busy, world.event = false, nil
    g_currentMission.environment = { currentMonotonicDay = 10, currentHour = 10 }
    TCShelter = { isWet = false }
    TCJobFieldMask = { refresh = function() end }
    TCYardFarmers = { getMachineJob = function() return world.busy and {} or nil end }
    TheContractorFallenTree = { getPlayerPositions = function() return world.players end }
    world.cleared = {}
    TCFieldPreparation = {
        finishField = function(job, keepsWindrows)
            job.keepsWindrows = keepsWindrows
            table.insert(world.finished, job)
        end,
        clearWindrows = function(job) table.insert(world.cleared, job) end,
    }
    TheContractorJobGeneration.refreshFieldStates = function() end
    TheContractorJobGeneration.isFieldEligible = function(field, jobDef)
        return not field.done
    end
    local tc = g_currentMission.TheContractor
    tc.Farmers = {
        getPerson = function(_, id) return id == 7 and world.farmer or id == 9 and { id = 9, isOfficial = true } or nil end,
        getCustomerIdForField = function() return world.customerId end,
    }
    tc.Jobs = { jobsByFarm = {}, isFieldProtected = function(_, id)
        return world.protected == true or world.protected == id
    end }
    tc.JobGeneration = { isDoableOnDay = function(_, _, jobDef) return world.notDoable ~= jobDef end }
    tc.PublicEvents = { getActive = function() return nil, world.event end }
    tc.Settings = { get = function() return world.enabled end }
    world.fields = {}
    for _, id in ipairs({ 12, 13, 14 }) do
        table.insert(world.fields, { getId = function() return id end, fruit = 1,
            getAreaHa = function() return 3 end,
            getHasOwner = function() return world.owned == true or world.owned == id end,
            getFieldState = function(field) return { fruitTypeIndex = field.fruit } end })
    end
    g_fieldManager = {
        getFields = function() return world.fields end,
        getFieldById = function(_, id)
            for _, field in ipairs(world.fields) do
                if field:getId() == id then
                    return field
                end
            end
        end,
    }
    tc.FarmersAtWork = TheContractorFarmersAtWork.new()
    world.loaded, world.removed = {}, 0
    tc.FarmersAtWork.engine = {
        load = function(_, outing, machines, mustBeUnseen)
            if world.loadProblem ~= nil then
                return world.loadProblem
            end
            table.insert(world.loaded, { outing = outing, machines = machines, mustBeUnseen = mustBeUnseen })
        end,
        isSpotProblem = TCFarmerFieldAI.isSpotProblem,
        stop = function() end,
        remove = function() world.removed = world.removed + 1 end,
        update = function() end,
    }
    TheContractorFarmersAtWork.getFieldProblem = function(_, work) return world.problem[work], work == "harvest" and 1 or nil end
    return world, tc.FarmersAtWork
end

local function never() return false end

local function getIds(machines)
    local ids = {}
    for _, machine in ipairs(machines or {}) do
        table.insert(ids, machine.id)
    end
    return table.concat(ids, ",")
end

test("machines: the combine with its header, tillage on the strongest medium tractor", function()
    local world = setup()
    local pick, power = TheContractorFarmersAtWork.pickMachines, TheContractorFarmerFleet.getModelPower
    assertEquals(getIds(pick(world.farmer, "harvest", never, power)), "3,4")
    assertEquals(getIds(pick(world.farmer, "cultivate", never, power)), "2,5")
    assertEquals(pick(world.farmer, "plow", never, power), nil, "no plough")
    local function isOut(id) return function(_, machineId) return machineId == id end end
    assertEquals(getIds(pick(world.farmer, "cultivate", isOut(2), power)), "1,5", "the other tractor")
    assertEquals(pick(world.farmer, "cultivate", isOut(5), power), nil)
    assertEquals(pick(world.farmer, "harvest", isOut(4), power), nil, "no combine without its header")
end)

test("sent out: the first work the field needs, one farmer at a time, the field and machines taken", function()
    local world, atWork = setup()
    world.problem.harvest = "not ripe"
    assertEquals(atWork:sendOut(12), nil)
    assertEquals(atWork.outing.work, "cultivate")
    assertEquals(atWork.outing.stage, STAGE.LOADING)
    assertTrue(atWork:isFieldInUse(12))
    assertTrue(not atWork:isFieldInUse(13))
    assertTrue(TheContractorFarmerFleet.isMachineOut(7, 2))
    assertTrue(not TheContractorFarmerFleet.isMachineOut(7, 1))
    assertTrue(atWork:sendOut(12) ~= nil, "nobody else while they're out")
    assertEquals(#world.loaded, 1)
    assertTrue(atWork:endOuting())
    assertEquals(world.removed, 1)
    assertTrue(not TheContractorFarmerFleet.isMachineOut(7, 2))
    assertTrue(not atWork:endOuting())
end)

test("not sent: a player's field, a protected one, the official's, work it doesn't need or they can't do", function()
    local world, atWork = setup()
    assertTrue(atWork:sendOut(99) ~= nil)
    world.owned = true
    assertTrue(atWork:sendOut(12) ~= nil)
    world.owned, world.protected = false, true
    assertTrue(atWork:sendOut(12) ~= nil)
    world.protected, world.customerId = false, 9
    assertTrue(atWork:sendOut(12) ~= nil)
    world.customerId = 7
    assertTrue(atWork:sendOut(12, "plow") ~= nil)
    world.problem.cultivate = "done"
    assertTrue(atWork:sendOut(12, "cultivate") ~= nil)
    assertEquals(atWork.outing, nil)
    assertEquals(#world.loaded, 0)
end)

test("sync: an outing, and nobody out, across the stream", function()
    local world = setup()
    local stream = world:newStream()
    TheContractorFarmersAtWork.writeOuting(stream, { farmerId = 7, fieldId = 12, work = "sow",
        stage = STAGE.WORKING, vehicleIds = { 101, 102 }, machineIds = { 2, 5 } })
    TheContractorFarmersAtWork.writeOuting(stream, nil)
    local outing = TheContractorFarmersAtWork.readOuting(stream)
    assertEquals(outing.farmerId, 7)
    assertEquals(outing.fieldId, 12)
    assertEquals(outing.work, "sow")
    assertEquals(outing.stage, STAGE.WORKING)
    assertEquals(table.concat(outing.vehicleIds, ","), "101,102")
    assertEquals(table.concat(outing.machineIds, ","), "2,5")
    assertEquals(TheContractorFarmersAtWork.readOuting(stream), nil)
end)

test("the rig: header ahead and implement behind, inside the ground it takes, whichever way it faces", function()
    setup()
    local machine = { width = 3, length = 8, height = 4, widthOffset = 0, lengthOffset = 0 }
    local tool = { width = 6, length = 2, height = 2, widthOffset = 0, lengthOffset = 0 }
    local rig = TCFarmerFieldAI.getRigSize({ machine, tool })
    assertEquals(rig.width, 6)
    for _, rotY in ipairs({ 0, 1.1, -2.5 }) do
        for _, isInFront in ipairs({ true, false }) do
            local poses = TCFarmerFieldAI.getRigPoses({ machine, tool }, { [2] = isInFront and "front" or "back" },
                100, 50, rotY)
            local mx, mz, ix, iz = poses[1][1], poses[1][2], poses[2][1], poses[2][2]
            local dirX, dirZ = math.sin(rotY), math.cos(rotY)
            local m = (mx - 100) * dirX + (mz - 50) * dirZ
            local i = (ix - 100) * dirX + (iz - 50) * dirZ
            assertTrue(isInFront == (i > m))
            assertNear(math.abs(i - m), 5 + TCFarmerFieldAI.HITCH_GAP, 0.001, "clear of each other")
            assertNear(math.abs(m) + 4, rig.length * 0.5, 0.001)
            assertNear(math.abs(i) + 1, rig.length * 0.5, 0.001)
        end
    end
end)

test("tanks: a combine's emptied once it's nearly full, fuel and seed topped up only when low", function()
    local world = setup()
    local combine = world:addVehicle({ farmId = 0, dieselUsagePerHour = 20, dieselCapacity = 400, dieselLevel = 50,
        fillUnits = { { capacity = 1000, level = 600, fillType = FillType.SEEDS } } })
    combine.spec_combine = { fillUnitIndex = 1 }
    assertEquals(TCFarmerFieldAI.serviceTanks({ combine }), 0)
    assertEquals(combine.fillUnits[1].level, 600)
    assertEquals(combine.fillUnits[2].level, 400)
    combine.fillUnits[1].level, combine.fillUnits[2].level = 750, 300
    assertEquals(TCFarmerFieldAI.serviceTanks({ combine }), 750)
    assertEquals(combine.fillUnits[1].level, 0)
    assertEquals(combine.fillUnits[2].level, 300)

    local drill = world:addVehicle({ farmId = 0,
        fillUnits = { { capacity = 1000, level = 0, fillType = FillType.SEEDS } } })
    drill.spec_sowingMachine = { fillUnitIndex = 1, seedFillType = FillType.SEEDS }
    TCFarmerFieldAI.serviceTanks({ drill })
    assertEquals(drill.fillUnits[1].level, 1000)
end)

test("access: their machines, on their field, for their work, and nothing else", function()
    local world, atWork = setup()
    local tractor, other = world:addVehicle({ farmId = 0 }), world:addVehicle({ farmId = 1 })
    TCJoyriderRuts = {
        getFieldBoundary = function() return { { 0, 0 }, { 10, 0 }, { 10, 10 } } end,
        isPointInside = function(x) return x < 10 end,
    }
    TCFieldAccess = { getWorkAreaTypeSet = function() return { [3] = true } end }
    assertTrue(not TCFarmerFieldAI.isWorkAllowed(tractor, 5, 5, 3), "nobody out")
    atWork.outing = { farmerId = 7, fieldId = 12, work = "cultivate", stage = STAGE.WORKING,
        vehicleIds = { tractor.id }, machineIds = { 2 } }
    assertTrue(TCFarmerFieldAI.isWorkAllowed(tractor, 5, 5, 3))
    assertTrue(TCFarmerFieldAI.isWorkAllowed(tractor, 5, 5, nil), "finding the field")
    assertTrue(not TCFarmerFieldAI.isWorkAllowed(tractor, 5, 5, 4), "other work")
    assertTrue(not TCFarmerFieldAI.isWorkAllowed(tractor, 15, 5, 3), "off the field")
    assertTrue(not TCFarmerFieldAI.isWorkAllowed(other, 5, 5, 3), "a player's machine")
    assertTrue(not TCFarmerFieldAI.isWorkAllowed(nil, 5, 5, 3))
    assertEquals(TCFarmerFieldAI.getFarmerOnVehicle(tractor), world.farmer)
    assertEquals(TCFarmerFieldAI.getFarmerOnVehicle(other), nil)
end)

test("the helper limit doesn't count a farmer, and there's always a helper to pick", function()
    local world, atWork = setup()
    local tractor, helper = world:addVehicle({ farmId = 0 }), world:addVehicle({ farmId = 1 })
    g_currentMission.maxNumHirables = 2
    local function isReached(active)
        return TCFarmerFieldAI.getAILimitedReached({ activeJobVehicles = active }, function(aiSystem)
            return g_currentMission.maxNumHirables <= #aiSystem.activeJobVehicles
        end)
    end
    assertTrue(isReached({ helper, tractor }), "nobody out: both count")
    atWork.outing = { farmerId = 7, fieldId = 12, vehicleIds = { tractor.id }, machineIds = {} }
    assertTrue(not isReached({ helper, tractor }))
    assertTrue(isReached({ helper, helper, tractor }))
    local manager = { availableHelpers = {}, getRandomIndex = function() return 3 end,
        getHelperByIndex = function(_, index) return "helper" .. index end }
    assertEquals(TCFarmerFieldAI.getRandomHelper(manager, function() error("empty pool") end), "helper3")
    manager.availableHelpers = { "a" }
    assertEquals(TCFarmerFieldAI.getRandomHelper(manager, function() return "a" end), "a")
end)

local function getJob(fieldId, work)
    return { fieldId = fieldId, jobType = work, isOwnField = never, getFruitTypeIndex = function() return 1 end }
end

local function hasChoice(choices, fieldId, work)
    for i, choice in ipairs(choices) do
        if choice.fieldId == fieldId and choice.work == work then
            return i
        end
    end
    return nil
end

local function firstOf() return 1 end

test("choosing: offers let go come first, oldest first, and only blameful ends count", function()
    local world, atWork = setup()
    local REASON = TheContractorRelationships.DECLINE_REASON
    atWork:onJobDeclined(getJob(14, "cultivate"), REASON.LAPSED)
    atWork:onJobDeclined(getJob(13, "harvest"), REASON.QUOTE_REFUSED)
    atWork:onJobDeclined(getJob(14, "cultivate"), nil)
    atWork:onJobDeclined(getJob(12, "harvest"), REASON.MOVED_ON)
    atWork:onJobDeclined(getJob(12, "harvest"), REASON.LAND_SOLD)
    atWork:onJobDeclined(getJob(12, "bale"), REASON.LAPSED)
    assertEquals(#atWork.rejected, 2)
    local choices = atWork:getChoices(firstOf)
    assertEquals(hasChoice(choices, 14, "cultivate"), 1)
    assertEquals(hasChoice(choices, 13, "harvest"), 2)
    assertEquals(#choices, 3 * #TheContractorFarmersAtWork.WORK_ORDER, "each field and work once")
end)

test("choosing: an offer let go is forgotten once the field no longer needs it, or after two months", function()
    local world, atWork = setup()
    atWork:onJobDeclined(getJob(12, "cultivate"))
    atWork:onJobDeclined(getJob(13, "harvest"))
    atWork:onJobDeclined(getJob(14, "plow"))
    world.fields[1].done, world.fields[2].fruit = true, 2
    atWork:getChoices(firstOf)
    assertEquals(#atWork.rejected, 1)
    atWork:onPeriodChanged()
    assertEquals(#atWork.rejected, 1)
    atWork:onPeriodChanged()
    assertEquals(#atWork.rejected, 0)
end)

test("choosing: work with fewer than three fields left is the player's, offers let go aside", function()
    local world, atWork = setup()
    world.protected = 13
    assertEquals(#atWork:getChoices(firstOf), 0)
    atWork:onJobDeclined(getJob(12, "harvest"))
    local choices = atWork:getChoices(firstOf)
    assertEquals(#choices, 1)
    assertEquals(choices[1].fieldId, 12)
end)

test("choosing: no harvest in the wet, nothing out of season, not the same field twice a day", function()
    local world, atWork = setup()
    atWork:onJobDeclined(getJob(12, "harvest"))
    TCShelter.isWet = true
    world.notDoable = TheContractorJobGeneration.JOB_TYPES.sow
    atWork.workedDays[13] = 10
    local choices = atWork:getChoices(firstOf)
    for _, fieldId in ipairs({ 12, 13, 14 }) do
        assertEquals(hasChoice(choices, fieldId, "harvest"), nil)
        assertEquals(hasChoice(choices, fieldId, "sow"), nil)
        for _, work in ipairs({ "herbicide", "fertilize", "lime" }) do
            assertEquals(hasChoice(choices, fieldId, work), nil, "251: no spraying or spreading either")
        end
    end
    assertEquals(hasChoice(choices, 13, "plow"), nil)
    assertTrue(hasChoice(choices, 14, "plow") ~= nil)
    atWork.workedDays[13] = 9
    assertTrue(hasChoice(atWork:getChoices(firstOf), 13, "plow") ~= nil)
end)

test("setting off: on the hour from 8 to 18, with the setting on, no day out and the farmer free", function()
    local world, atWork = setup()
    local function goes(hour)
        g_currentMission.environment.currentHour = hour
        atWork:onHourChanged(hour)
        local isOut = atWork.outing ~= nil
        atWork:endOuting()
        atWork.workedDays, atWork.failedDays = {}, {}
        return isOut
    end
    assertTrue(not goes(7))
    assertTrue(goes(8))
    assertTrue(goes(18))
    assertTrue(not goes(19))
    assertTrue(world.loaded[1].mustBeUnseen)
    world.enabled = false
    assertTrue(not goes(10))
    world.enabled, world.event = true, { day = 10 }
    assertTrue(not goes(10))
    world.event = { day = 11 }
    assertTrue(goes(10))
    world.busy = true
    assertTrue(not goes(10))
    world.busy, world.loadProblem = false, TCFarmerFieldAI.SPOT_PROBLEM.WATCHED
    assertTrue(not goes(10))
end)

test("the day's end: a field that was started is completed at 23, and the machines leave unseen", function()
    local world, atWork = setup()
    local tractor = world:addVehicle({ farmId = 0 })
    tractor.rootNode = 1
    getWorldTranslation = function() return 0, 0, 0 end
    atWork:sendOut(12, "cultivate")
    atWork.outing.vehicleIds = { tractor.id }
    atWork.outing.hasStarted = true
    atWork:onHourChanged(22)
    assertEquals(#world.finished, 0)
    atWork:onHourChanged(23)
    assertEquals(#world.finished, 1)
    assertEquals(world.finished[1].jobType, "cultivate")
    assertEquals(world.finished[1].fieldId, 12)
    assertEquals(atWork.outing.stage, STAGE.LEAVING)
    assertEquals(atWork:getWorkedFieldId(), nil, "it grows again")
    assertTrue(atWork:isFieldInUse(12), "but no offers with the machines on it")
    world.players = { { x = 100, z = 0 } }
    atWork:update(1000)
    assertTrue(atWork.outing ~= nil, "somebody's watching")
    world.players = { { x = 400, z = 0 } }
    atWork:update(1000)
    assertEquals(atWork.outing, nil)
end)

test("the day's end: time jumping past 23 completes it at midnight, and nobody's left out", function()
    local world, atWork = setup()
    atWork:sendOut(12, "cultivate")
    atWork.outing.hasStarted = true
    atWork:onDayChanged()
    assertEquals(#world.finished, 1)
    assertEquals(atWork.outing, nil)
end)

test("over early: never started leaves the field alone, and isn't tried again that day", function()
    local world, atWork = setup()
    atWork:sendOut(12, "cultivate")
    atWork:finish("couldn't be hitched")
    assertEquals(#world.finished, 0)
    atWork:endOuting()
    assertEquals(hasChoice(atWork:getChoices(firstOf), 12, "cultivate"), nil)
    g_currentMission.environment.currentMonotonicDay = 11
    assertTrue(hasChoice(atWork:getChoices(firstOf), 12, "cultivate") ~= nil)
end)

test("the field sold: the farmer leaves it as it is", function()
    local world, atWork = setup()
    atWork:sendOut(12, "cultivate")
    atWork.outing.hasStarted = true
    world.owned = 13
    atWork:onFarmlandOwnerChanged(1, 1, false)
    assertEquals(atWork.outing.stage, STAGE.LOADING)
    world.owned = 12
    atWork:onFarmlandOwnerChanged(1, 1, false)
    assertEquals(atWork.outing.stage, STAGE.LEAVING)
    assertEquals(#world.finished, 0)
end)

test("switched off: a farmer who's out finishes, one the console sent doesn't", function()
    local world, atWork = setup()
    atWork:sendOut(12, "cultivate")
    world.enabled = false
    atWork:onSettingsChanged()
    assertEquals(atWork.outing.stage, STAGE.LOADING)
    atWork.outing.isManual = nil
    atWork:onSettingsChanged()
    assertEquals(atWork.outing.stage, STAGE.LEAVING)
end)

test("a crop their machines can't do: they go, and it isn't tried again", function()
    local world, atWork = setup()
    atWork:sendOut(12, "harvest")
    atWork:onUnsuited(world.loaded[1].machines)
    assertEquals(atWork.outing, nil)
    assertTrue(atWork:sendOut(13, "harvest") ~= nil)
    assertEquals(#world.loaded, 1)
end)

test("save: an outing and the offers let go come back, and the machines come out again", function()
    local world, atWork = setup()
    g_fruitTypeManager = {
        getFruitTypeNameByIndex = function() return "WHEAT" end,
        getFruitTypeIndexByName = function(_, name) return name == "WHEAT" and 1 or nil end,
    }
    atWork:onJobDeclined(getJob(14, "harvest"))
    atWork:sendOut(12, "harvest")
    atWork.outing.hasStarted = true
    local xmlFile = {}
    atWork:saveToXmlFile(xmlFile)

    local loaded = TheContractorFarmersAtWork.new()
    loaded.engine = atWork.engine
    loaded:loadFromXMLFile(xmlFile)
    assertEquals(loaded.rejected[1].fieldId, 14)
    assertEquals(loaded.rejected[1].fruitTypeIndex, 1)
    assertTrue(loaded:isFieldInUse(12), "protected before anything's out")
    assertTrue(loaded:isMachineOut(7, 3))
    loaded:update(16)
    assertEquals(#world.loaded, 2)
    assertEquals(getIds(world.loaded[2].machines), "3,4")
    assertTrue(not world.loaded[2].mustBeUnseen)

    -- Their machines changed meanwhile: the field's completed instead.
    local changed = TheContractorFarmersAtWork.new()
    changed.engine = atWork.engine
    changed:loadFromXMLFile(xmlFile)
    table.remove(world.farmer.machines, 4)
    changed:update(16)
    assertEquals(changed.outing.stage, STAGE.LEAVING)
    assertEquals(#world.finished, 1)

    -- One that's over isn't saved.
    local empty = {}
    changed:saveToXmlFile(empty)
    assertTrue(not hasXMLProperty(empty, TheContractorFarmersAtWork.SAVE_KEY .. ".outing"))
end)

test("a retired farmer's outing goes on as their successor's, and out of the yard", function()
    local world, atWork = setup()
    atWork:sendOut(12, "cultivate")
    assertTrue(atWork:isFarmerOut(7))
    atWork:replacePerson(7, 8)
    assertTrue(atWork:isFarmerOut(8))
    assertTrue(not atWork:isFarmerOut(7))
    atWork:finish("done")
    assertTrue(not atWork:isFarmerOut(8), "home once the work's over")
end)

test("stuck: only once it's stood about in one place for long enough", function()
    setup()
    local outing = {}
    local half = TCFarmerFieldAI.STUCK_MS * 0.5
    assertTrue(not TCFarmerFieldAI.isStuck(outing, 0, 0, half))
    assertTrue(not TCFarmerFieldAI.isStuck(outing, 1, 0, half))
    assertTrue(not TCFarmerFieldAI.isStuck(outing, 20, 0, half), "moved on")
    assertTrue(not TCFarmerFieldAI.isStuck(outing, 20, 1, half))
    assertTrue(TCFarmerFieldAI.isStuck(outing, 21, 0, half))
end)

-- 251 -------------------------------------------------------------------------------------------

local WHEAT, MAIZE, BEET = 1, 2, 3

-- Vanilla's sets, the models' specializations and what their files say:
-- world.models[xml] = { specs = {}, crops = {}, needs = hp, power = hp }.
local function addLeasing(world)
    FruitType = { WHEAT = WHEAT, MAIZE = MAIZE, SUGARBEET = BEET, UNKNOWN = 0 }
    world.models = {
        header = { crops = { WHEAT } },
        maizeHeader = { crops = { MAIZE } },
        setCombine = { specs = { combine = true, drivable = true } },
        setHeader = { specs = { cutter = true }, crops = { MAIZE } },
        beetHarvester = { specs = { combine = true, drivable = true, cutter = true }, crops = { BEET } },
        topper = { specs = { fruitPreparer = true } },
        planter = { specs = { sowingMachine = true }, crops = { MAIZE }, needs = 150 },
        bigPlanter = { specs = { sowingMachine = true }, crops = { MAIZE }, needs = 300 },
        setTractor = { specs = { drivable = true }, power = 350 },
        cart = { specs = { trailer = true } },
    }
    local F = TheContractorFarmerFleet
    local getPower = F.getModelPower
    F.getModelPower = function(xml) return world.models[xml] ~= nil and world.models[xml].power or getPower(xml) end
    F.getModelSpecs = function(xml) return world.models[xml] ~= nil and world.models[xml].specs or nil end
    F.getNeededPower = function(xml) return world.models[xml] ~= nil and world.models[xml].needs or nil end
    F.getHeaderChoices = function() return world.headerChoices or {} end
    F.getSeederChoices = function() return world.seeders or {} end
    world.catalog = { byRole = { combine = {} }, attachments = {} }
    F.buildCatalog = function() return world.catalog end
    F.getScaleTractors = function() return { maxLargePower = world.maxPower } end
    local function canDo(xml, fruit)
        if world.models[xml] == nil or world.models[xml].crops == nil then
            return nil
        end
        for _, crop in ipairs(world.models[xml].crops) do
            if crop == fruit then
                return true
            end
        end
        return false
    end
    TCLeasedKit.canCut, TCLeasedKit.canSow = canDo, canDo
    local function getVariant(mission)
        return mission.fruitTypeIndex == MAIZE and "MAIZE" or mission.fruitTypeIndex == BEET and "SUGARBEET" or "GRAIN"
    end
    HarvestMission = { NAME = "harvestMission", getVehicleVariant = getVariant }
    SowMission = { NAME = "sowMission", getVehicleVariant = getVariant }
    local function set(variant, ...)
        local vehicles = {}
        for _, xml in ipairs({ ... }) do
            table.insert(vehicles, { filename = xml, configurations = { chosen = xml } })
        end
        return { variant = variant, vehicles = vehicles }
    end
    world.set = set
    g_missionManager = { missionVehicles = {
        harvestMission = { medium = { set("MAIZE", "setTractor", "cart", "setCombine", "setHeader"),
            set("SUGARBEET", "beetHarvester", "topper") } },
        sowMission = { medium = { set("MAIZE", "setTractor", "planter") } },
    } }
end

local function getXmls(machines)
    local xmls = {}
    for _, machine in ipairs(machines or {}) do
        table.insert(xmls, machine.xmlFilename)
    end
    return table.concat(xmls, ",")
end

local function pickLeased(world, work, fruit, isOut)
    return TCLeasedKit.pick(world.farmer, work, fruit, 3, isOut or never, TheContractorFarmerFleet.getModelPower, never,
        firstOf)
end

test("251: crop care on the medium tractor, the spreader before the sprayer, a hoe only hoes", function()
    local world = setup()
    local pick, power = TheContractorFarmersAtWork.pickMachines, TheContractorFarmerFleet.getModelPower
    for id, role in pairs({ [6] = "sprayer", [7] = "spreader", [8] = "weeder", [9] = "roller" }) do
        table.insert(world.farmer.machines, { id = id, role = role, xmlFilename = role })
    end
    local isHoe = false
    TheContractorFarmerFleet.getModelFileInfo = function() return { isHoe = isHoe } end
    assertEquals(getIds(pick(world.farmer, "fertilize", never, power)), "2,7")
    assertEquals(getIds(pick(world.farmer, "fertilize", function(_, id) return id == 7 end, power)), "2,6")
    assertEquals(getIds(pick(world.farmer, "lime", never, power)), "2,7")
    assertEquals(getIds(pick(world.farmer, "herbicide", never, power)), "2,6")
    assertEquals(getIds(pick(world.farmer, "roll", never, power)), "2,9")
    assertEquals(getIds(pick(world.farmer, "weed", never, power)), "2,8")
    assertEquals(pick(world.farmer, "hoe", never, power), nil)
    isHoe = true
    assertEquals(getIds(pick(world.farmer, "hoe", never, power)), "2,8")
    assertEquals(pick(world.farmer, "weed", never, power), nil)
end)

test("251: every kind of work has a job type with a finish", function()
    local world = setup()
    FieldGroundType = FieldGroundType or {}
    FieldSprayType = FieldSprayType or {}
    world:load("src/util/TCFieldPreparation.lua")
    for _, work in ipairs(TheContractorFarmersAtWork.WORK_ORDER) do
        assertTrue(TheContractorFarmersAtWork.WORK[work] ~= nil, work)
        assertTrue(TheContractorJobGeneration.JOB_TYPES[work] ~= nil, work)
        assertTrue(TCFieldPreparation.FINISHES[work] ~= nil, work)
    end
end)

test("251: leased: a header for their own combine first, else vanilla's set without its cart", function()
    local world = setup()
    addLeasing(world)
    world.headerChoices = { "header", "maizeHeader" }
    assertEquals(getXmls(pickLeased(world, "harvest", MAIZE)), "combine,maizeHeader")
    local machines = pickLeased(world, "harvest", MAIZE, function(_, id) return id == 3 end)
    assertEquals(getXmls(machines), "setCombine,setHeader", "their combine's out")
    assertEquals(machines[1].id, nil)
    assertEquals(machines[1].configurations.chosen, "setCombine")
    assertEquals(machines[2].place, "front")
    machines = pickLeased(world, "harvest", BEET)
    assertEquals(getXmls(machines), "beetHarvester,topper")
end)

test("251: leased: a planter goes on their own tractor when it has the power, else the set's", function()
    local world = setup()
    addLeasing(world)
    local machines = pickLeased(world, "sow", MAIZE)
    assertEquals(getXmls(machines), "strong,planter")
    assertEquals(machines[1].id, 2)
    assertEquals(machines[2].place, "back")
    local sets = g_missionManager.missionVehicles.sowMission.medium
    sets[1] = world.set("MAIZE", "setTractor", "bigPlanter")
    assertEquals(getXmls(pickLeased(world, "sow", MAIZE)), "setTractor,bigPlanter")
    -- 249: a tractor over the setting's power only with nothing else.
    world.maxPower = 200
    assertEquals(getXmls(pickLeased(world, "sow", MAIZE)), "setTractor,bigPlanter")
    g_missionManager.missionVehicles.sowMission.small = { world.set("MAIZE", "setTractor", "planter") }
    assertEquals(getXmls(pickLeased(world, "sow", MAIZE)), "strong,planter")
end)

test("251: leased: from the store with no set for the crop, and nothing with neither", function()
    local world = setup()
    addLeasing(world)
    g_missionManager.missionVehicles = {}
    assertEquals(pickLeased(world, "harvest", MAIZE), nil)
    assertEquals(pickLeased(world, "sow", MAIZE), nil)
    world.catalog = { byRole = { combine = { { xmlFilename = "setCombine" } } }, attachments = {} }
    local isOut = function(_, id) return id == 3 end
    world.headerChoices, world.seeders = { "maizeHeader" }, { "bigPlanter", "planter" }
    assertEquals(getXmls(pickLeased(world, "harvest", MAIZE, isOut)), "setCombine,maizeHeader")
    assertEquals(getXmls(pickLeased(world, "sow", MAIZE)), "strong,planter", "not one it can't pull")
end)

test("251: never leased: other work, an excluded crop, or while their own machines will do", function()
    local world, atWork = setup()
    addLeasing(world)
    assertEquals(pickLeased(world, "fertilize", MAIZE), nil)
    FruitType.OLIVE = MAIZE
    assertEquals(pickLeased(world, "harvest", MAIZE), nil)
    FruitType.OLIVE = nil

    local field = g_fieldManager:getFieldById(12)
    assertEquals(getXmls(atWork:chooseMachines(world.farmer, "harvest", WHEAT, field)), "combine,header")
    -- Out on a loan: they wait for it.
    TheContractorFarmerFleet.isMachineOut = function(_, id) return id == 3 end
    assertEquals(atWork:chooseMachines(world.farmer, "harvest", WHEAT, field), nil)
    assertEquals(getXmls(atWork:chooseMachines(world.farmer, "harvest", MAIZE, field)), "setCombine,setHeader")
end)

test("251: a leased outing keeps nothing on the fleet, and comes back out with the same machines", function()
    local world, atWork = setup()
    addLeasing(world)
    g_fruitTypeManager = {
        getFruitTypeNameByIndex = function() return "MAIZE" end,
        getFruitTypeIndexByName = function() return MAIZE end,
    }
    TheContractorFarmersAtWork.getFieldProblem = function() return nil, MAIZE end
    local machineCount = #world.farmer.machines
    assertEquals(atWork:sendOut(12, "sow"), nil)
    assertEquals(table.concat(atWork.outing.machineIds, ","), "2,0")
    assertTrue(TheContractorFarmerFleet.isMachineOut(7, 2))
    local xmlFile = {}
    atWork.outing.startState = 1
    atWork:saveToXmlFile(xmlFile)

    local loaded = TheContractorFarmersAtWork.new()
    loaded.engine = atWork.engine
    loaded:loadFromXMLFile(xmlFile)
    assertEquals(loaded.outing.startState, 1)
    loaded:update(16)
    local machines = world.loaded[2].machines
    assertEquals(getXmls(machines), "strong,planter")
    assertEquals(machines[2].place, "back")
    assertEquals(machines[2].configurations.chosen, "planter")
    atWork:endOuting()
    assertEquals(#world.farmer.machines, machineCount)
end)

test("251: a leased machine that can't do the crop isn't tried again", function()
    local world, atWork = setup()
    addLeasing(world)
    TheContractorFarmersAtWork.getFieldProblem = function() return nil, MAIZE end
    atWork:sendOut(12, "harvest")
    assertEquals(getXmls(world.loaded[1].machines), "setCombine,setHeader")
    atWork:onUnsuited(world.loaded[1].machines)
    assertTrue(atWork:sendOut(12, "harvest") ~= nil)
    assertEquals(#world.loaded, 1)
end)

test("251: weeds, lime or rolling switched off: that work never comes up", function()
    local world = stubs.install()
    world:load("src/business/JobGeneration.lua")
    world:load("src/business/FarmersAtWork.lua")
    local G = TheContractorJobGeneration
    G.isFieldEligible = function() return true end
    G.refreshFieldStates = function() end
    local isOff = true
    G.getTypeRejection = function() return isOff and "off" or nil end
    local field = { getFieldState = function() return {} end, updateState = function() end }
    assertTrue(TheContractorFarmersAtWork.getFieldProblem(field, "weed", true) ~= nil)
    isOff = false
    assertEquals(TheContractorFarmersAtWork.getFieldProblem(field, "weed", true), nil)
end)

test("251: the tank takes the work's product, topped up only when low", function()
    local world = setup()
    FillType.HERBICIDE = FillType.HERBICIDE or 901
    FillType.LIQUIDFERTILIZER = FillType.LIQUIDFERTILIZER or 902
    local sprayer = world:addVehicle({ farmId = 0,
        fillUnits = { { capacity = 1000, level = 0, fillType = FillType.HERBICIDE } } })
    sprayer.spec_sprayer = { fillUnitIndex = 1 }
    assertTrue(TCFarmerFieldAI.canDoCrop({ work = "herbicide" }, { sprayer }))
    assertTrue(not TCFarmerFieldAI.canDoCrop({ work = "lime" }, { sprayer }))
    TCFarmerFieldAI.serviceTanks({ sprayer }, nil, "herbicide")
    assertEquals(sprayer.fillUnits[1].level, 1000)
    sprayer.fillUnits[1].level = 600
    TCFarmerFieldAI.serviceTanks({ sprayer }, nil, "herbicide")
    assertEquals(sprayer.fillUnits[1].level, 600)
end)

test("251: the console's crop is sown whatever the field needs, and only a sowable one", function()
    local world, atWork = setup()
    addLeasing(world)
    world.problem.sow = "nothing to sow this month"
    assertTrue(atWork:sendOut(12, "sow") ~= nil)
    g_fruitTypeManager = { getFruitTypes = function()
        return { { name = "WHEAT", index = WHEAT, allowsSeeding = true },
            { name = "MAIZE", index = MAIZE, allowsSeeding = true }, { name = "WEED", index = 9 } }
    end }
    local fruitTypeIndex = TheContractorFarmersAtWork.findSowableCrop("maize")
    assertEquals(fruitTypeIndex, MAIZE)
    local missing, names = TheContractorFarmersAtWork.findSowableCrop("weed")
    assertEquals(missing, nil)
    assertEquals(#names, 2)
    assertEquals(atWork:sendOut(12, "sow", fruitTypeIndex), nil)
    assertEquals(atWork.outing.fruitTypeIndex, MAIZE)
    assertTrue(atWork.outing.isForced)
end)

test("251: machines that never got going: the field's left, and other ones tried once", function()
    local world, atWork = setup()
    addLeasing(world)
    TheContractorFarmersAtWork.getFieldProblem = function() return nil, MAIZE end
    world.models.otherCombine, world.models.otherHeader = world.models.setCombine, world.models.setHeader
    table.insert(g_missionManager.missionVehicles.harvestMission.medium,
        world.set("MAIZE", "otherCombine", "otherHeader"))
    assertEquals(atWork:trySend(12, "harvest"), nil)
    local first = getXmls(world.loaded[1].machines)
    atWork.outing.hasStarted = true
    atWork:onStopped("stuck")
    assertEquals(atWork.outing.stage, STAGE.LEAVING)
    assertEquals(#world.finished, 0)
    atWork:update(TheContractorFarmersAtWork.LEAVE_CHECK_MS)
    assertEquals(#world.loaded, 2)
    assertTrue(getXmls(world.loaded[2].machines) ~= first)
    assertTrue(world.loaded[2].mustBeUnseen)
    atWork:onStopped("stuck")
    atWork:update(TheContractorFarmersAtWork.LEAVE_CHECK_MS)
    assertEquals(atWork.outing, nil)
    assertEquals(#world.loaded, 2, "only once")
    assertEquals(#world.finished, 0)
    assertTrue(atWork:hasFailedToday(12, "harvest"))
    g_currentMission.environment.currentMonotonicDay = 11
    assertEquals(atWork:getFalseStart(12, "harvest"), nil)
end)

test("251: a false start with their own: no retry with nothing else, and leased for a crop", function()
    local world, atWork = setup()
    addLeasing(world)
    atWork:trySend(12, "cultivate")
    atWork:onStopped("stuck")
    atWork:update(TheContractorFarmersAtWork.LEAVE_CHECK_MS)
    assertEquals(atWork.outing, nil)
    assertEquals(#world.loaded, 1)
    assertTrue(atWork:hasFailedToday(12, "cultivate"))

    world.models.header.crops = { MAIZE }
    TheContractorFarmersAtWork.getFieldProblem = function() return nil, MAIZE end
    atWork:trySend(13, "harvest")
    assertEquals(getXmls(world.loaded[2].machines), "combine,header")
    atWork:onStopped("stuck")
    atWork:update(TheContractorFarmersAtWork.LEAVE_CHECK_MS)
    assertEquals(getXmls(world.loaded[3].machines), "setCombine,setHeader")
end)

test("251: once it's got going, stopping completes the field as before", function()
    local world, atWork = setup()
    atWork:trySend(12, "cultivate")
    local outing = atWork.outing
    outing.hasStarted = true
    TCFarmerFieldAI.updateGoing(outing, 0, 0)
    TCFarmerFieldAI.updateGoing(outing, TCFarmerFieldAI.GOING_DISTANCE - 1, 0)
    assertTrue(not outing.isGoing)
    TCFarmerFieldAI.updateGoing(outing, TCFarmerFieldAI.GOING_DISTANCE, 0)
    assertTrue(outing.isGoing)
    atWork:onStopped("stuck")
    assertEquals(#world.finished, 1)
    atWork:update(TheContractorFarmersAtWork.LEAVE_CHECK_MS)
    assertEquals(#world.loaded, 1)
end)

-- 262 -------------------------------------------------------------------------------------------

local ALFALFA = 5

-- A farmer with a mower, and a 100 m square of a map's own grass to mow.
local function addMowing(world)
    table.insert(world.farmer.machines, { id = 6, role = "mower", xmlFilename = "mower" })
    TheContractorFarmersAtWork.getFieldProblem = function(_, work)
        return work ~= "mow" and "not this" or nil, ALFALFA
    end
    world.boundary = { { 0, 0 }, { 100, 0 }, { 100, 100 }, { 0, 100 } }
    TCJoyriderRuts = {
        getFieldBoundary = function() return world.boundary end,
        isPointInside = function(x, z) return x > 0 and x < 100 and z > 0 and z < 100 end,
    }
end

local function leave(atWork)
    atWork:update(TheContractorFarmersAtWork.LEAVE_CHECK_MS)
end

test("262: mown with their own mower on the strongest tractor, never leased, and not in the wet", function()
    local world, atWork = setup()
    addLeasing(world)
    TheContractorFarmersAtWork.getFieldProblem = function(_, work) return work ~= "mow" and "not this" or nil, 1 end
    assertTrue(atWork:sendOut(12, "mow") ~= nil, "no mower")
    assertEquals(#world.loaded, 0)
    addMowing(world)
    assertTrue(hasChoice(atWork:getChoices(firstOf), 12, "mow") ~= nil)
    TCShelter.isWet = true
    assertEquals(hasChoice(atWork:getChoices(firstOf), 12, "mow"), nil)
    assertEquals(atWork:sendOut(12), nil)
    assertEquals(getIds(world.loaded[1].machines), "2,6")
    assertEquals(atWork.outing.fruitTypeIndex, ALFALFA)
end)

test("262: a field's mown by the mow job's own rule, and its crop's known", function()
    local world = stubs.install()
    world:load("src/business/JobGeneration.lua")
    world:load("src/business/FarmersAtWork.lua")
    local G = TheContractorJobGeneration
    G.getTypeRejection = function() return nil end
    local askedDef, isReady = nil, false
    G.isFieldEligible = function(_, jobDef)
        askedDef = jobDef
        return isReady
    end
    local field = { getFieldState = function() return { fruitTypeIndex = ALFALFA } end }
    assertTrue(TheContractorFarmersAtWork.getFieldProblem(field, "mow", true) ~= nil)
    assertEquals(askedDef, G.JOB_TYPES.mow)
    isReady = true
    local problem, fruitTypeIndex = TheContractorFarmersAtWork.getFieldProblem(field, "mow", true)
    assertEquals(problem, nil)
    assertEquals(fruitTypeIndex, ALFALFA)
end)

test("262: a mowing offer that's let go is remembered, done first and then forgotten", function()
    local world, atWork = setup()
    addMowing(world)
    atWork:onJobDeclined(getJob(14, "mow"))
    assertEquals(hasChoice(atWork:getChoices(firstOf), 14, "mow"), 1)
    assertTrue(atWork:sendSomeone())
    assertEquals(atWork.outing.fieldId, 14)
    atWork.outing.hasStarted = true
    atWork:finish("finished")
    assertEquals(#atWork.rejected, 0)
end)

test("262: the cut crop lies there till the machines have gone, however it ends", function()
    local ends = {
        finished = function(atWork) atWork:finish("finished") end,
        stuck = function(atWork)
            atWork.outing.isGoing = true
            atWork:onStopped("stuck")
        end,
        outOfTime = function(atWork) atWork:onHourChanged(23) end,
        switchedOff = function(atWork, world)
            atWork.outing.isManual, world.enabled = nil, false
            atWork:onSettingsChanged()
        end,
    }
    for name, finish in pairs(ends) do
        local world, atWork = setup()
        addMowing(world)
        atWork:sendOut(12, "mow")
        atWork.outing.hasStarted = true
        world.players = { { x = 50, z = 50 } }
        finish(atWork, world)
        assertTrue(world.finished[1].keepsWindrows, name)
        leave(atWork)
        assertEquals(#world.cleared, 0, name .. ": somebody's on the field")
        assertTrue(atWork:isFieldInUse(12), name .. ": still protected")
        world.players = {}
        leave(atWork)
        assertEquals(atWork.outing, nil, name)
        assertEquals(#world.cleared, 1, name)
        assertEquals(world.cleared[1].jobType, "mow")
        assertEquals(world.cleared[1].fieldId, 12)
        assertEquals(world.cleared[1].getFruitTypeIndex(), ALFALFA)
    end
end)

test("262: gone at midnight whoever's watching, or with the machines when they're taken away", function()
    local world, atWork = setup()
    addMowing(world)
    world.players = { { x = 50, z = 50 } }
    atWork:sendOut(12, "mow")
    atWork.outing.hasStarted = true
    atWork:onDayChanged()
    assertEquals(#world.cleared, 1)
    atWork:sendOut(13, "mow")
    atWork.outing.hasStarted = true
    atWork:endOuting()
    assertEquals(#world.cleared, 2)
end)

test("262: near a corner of the field is watching, but only for a crop that's carted off", function()
    local world, atWork = setup()
    addMowing(world)
    world.players = { { x = 100 + TheContractorFarmersAtWork.VIEW_DISTANCE - 1, z = 0 } }
    atWork.outing = { fieldId = 12, work = "mow", hasStarted = true, vehicleIds = {}, machineIds = {} }
    assertTrue(atWork:isWatched())
    atWork.outing.work = "cultivate"
    assertTrue(not atWork:isWatched())
    atWork.outing.work, atWork.outing.hasStarted = "mow", false
    assertTrue(not atWork:isWatched())
end)

test("262: sold while it's mown: the cut crop goes at once, before the new owner's can be there", function()
    local world, atWork = setup()
    addMowing(world)
    atWork:sendOut(12, "mow")
    atWork.outing.hasStarted = true
    world.owned = 12
    atWork:onFarmlandOwnerChanged(1, 1, false)
    assertEquals(#world.finished, 0)
    assertEquals(#world.cleared, 1)
    leave(atWork)
    assertEquals(atWork.outing, nil)
    assertEquals(#world.cleared, 1, "and not again")
end)

test("262: a false start clears nothing, nor does other work", function()
    local world, atWork = setup()
    addMowing(world)
    atWork:sendOut(12, "mow")
    atWork.outing.hasStarted = true
    atWork:onStopped("stuck")
    leave(atWork)
    assertEquals(atWork.outing, nil)
    assertEquals(#world.finished, 0)
    assertEquals(#world.cleared, 0)
    TheContractorFarmersAtWork.getFieldProblem = function() return nil end
    atWork:sendOut(13, "cultivate")
    atWork.outing.hasStarted = true
    atWork:finish("finished")
    assertTrue(not world.finished[1].keepsWindrows)
    leave(atWork)
    assertEquals(#world.cleared, 0)
end)

test("262: saved before the cut crop's gone: it goes after the load, once", function()
    local world, atWork = setup()
    addMowing(world)
    g_fruitTypeManager = {
        getFruitTypeNameByIndex = function(_, index) return index == ALFALFA and "ALFALFA" or nil end,
        getFruitTypeIndexByName = function(_, name) return name == "ALFALFA" and ALFALFA or nil end,
    }
    atWork:sendOut(12, "mow")
    atWork.outing.hasStarted = true
    atWork:finish("finished")
    local xmlFile = {}
    atWork:saveToXmlFile(xmlFile)

    local loaded = TheContractorFarmersAtWork.new()
    loaded.engine = atWork.engine
    loaded:loadFromXMLFile(xmlFile)
    assertEquals(loaded.outing, nil)
    loaded:update(16)
    loaded:update(16)
    assertEquals(#world.cleared, 1)
    assertEquals(world.cleared[1].fieldId, 12)
    assertEquals(world.cleared[1].getFruitTypeIndex(), ALFALFA)

    local again = {}
    loaded:saveToXmlFile(again)
    local after = TheContractorFarmersAtWork.new()
    after:loadFromXMLFile(again)
    assertEquals(after.owedCrop, nil)
end)

-- Each bed's span across the mower, { from, to } (m).
local function newMower(world, spans)
    WorkAreaType = { MOWER = 7 }
    localToLocal = function(node) return node, 0, 0 end
    local mower = world:addVehicle({ farmId = 0 })
    mower.spec_mower = { fruitTypeConverters = { [ALFALFA] = {} } }
    mower.getTypedWorkAreas = function()
        local areas = {}
        for _, span in ipairs(spans) do
            table.insert(areas, { start = span[1], width = span[2], height = span[1] })
        end
        return areas
    end
    return mower
end

test("262: a mower that leaves a strip down its middle, or can't cut the crop, isn't sent", function()
    local world = setup()
    local function can(fruitTypeIndex, spans)
        return TCFarmerFieldAI.canDoCrop({ work = "mow", fruitTypeIndex = fruitTypeIndex }, { newMower(world, spans) })
    end
    assertTrue(can(ALFALFA, { { 1.58, -1.58 } }), "one bed")
    assertTrue(can(ALFALFA, { { 3.15, -0.01 }, { 0, -3.15 } }), "two that meet")
    assertTrue(can(ALFALFA, { { 4, 1 }, { -1, -4 }, { -1.5, 1.5 } }), "a front one between")
    assertTrue(not can(ALFALFA, { { 4.3, 1.06 }, { -1.06, -4.3 } }), "made for a front mower")
    assertTrue(not can(1, { { 1.58, -1.58 } }))
end)

test("262: a mower the tractor can't take isn't tried again", function()
    local world, atWork = setup()
    addMowing(world)
    FarmManager = FarmManager or { SINGLEPLAYER_FARM_ID = 1 }
    TCJobSiteSetup = { hitchImplement = function() return false end }
    atWork:sendOut(12, "mow")
    atWork.outing.vehicleIds = { world:addVehicle({ farmId = 0 }).id, newMower(world, { { 1.5, -1.5 } }).id }
    TCFarmerFieldAI.onLoaded(atWork, atWork.outing, world.loaded[1].machines)
    assertEquals(atWork.outing, nil)
    assertTrue(atWork:sendOut(13, "mow") ~= nil)
    assertEquals(#world.loaded, 1)
end)
