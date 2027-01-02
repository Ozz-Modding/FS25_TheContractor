-- 230: grass silage into a farmer's bunker (TheContractorSilage). The offer
-- (a grass field, its farmer's yard, an empty bunker there that takes the
-- grass, holds the target and isn't held; the smallest that fits), the
-- target from the field's yield, progress from the mow and the bunker,
-- done only once it's blanketed with the target in, a bunker blanketed
-- short missed at once, a miss clearing the bunker, the feed-out once it's
-- fermented, the tipping access on the bunker while the job's worked, and
-- the job's silage through the save and the stream. The real Silage, Jobs,
-- JobGeneration and CropSpill's access hooks, with vanilla's bunkers, the
-- farmers and the rest of the mod faked.

local GRASS, WHEAT = 1, 2

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    world.texts.ui_on = "On"
    world.texts.ui_off = "Off"
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    FarmManager.SPECTATOR_FARM_ID = 0
    Environment = { PERIODS_IN_YEAR = 12 }
    g_currentMission.environment = {
        currentYear = 1, currentPeriod = 3, currentDayInPeriod = 4, daysPerPeriod = 10, plannedDaysPerPeriod = 10,
        currentMonotonicDay = 24, dayTime = 36000000,
        getPeriodFromDay = function(_, day) return 3 end,
        getDayInPeriodFromDay = function(_, day) return 5 end,
    }
    g_farmManager.getFarmById = function(_, farmId) return { farmId = farmId } end
    world.farms = { { farmId = 1 }, { farmId = 2 } }
    TCJobConsequences = {
        saveToXML = function() end,
        loadFromXML = function() end,
        writeReports = function() end,
        readReports = function() return {} end,
        applyOnCompletion = function() end,
    }
    TCVehicleIds = { saveList = function() end, loadList = function() return {} end }
    math.clamp = math.clamp or function(value, low, high)
        return math.max(low, math.min(high, value))
    end
    table.hasElement = table.hasElement or function(list, value)
        for _, element in ipairs(list) do
            if element == value then
                return true
            end
        end
        return false
    end
    MathUtil = { haToSqm = function(ha) return ha * 10000 end }

    -- Engine classes the access hooks patch as they load.
    world.vanillaAccess = false
    Shovel = { getCanShovelAtPosition = function() return world.vanillaAccess end }
    Dischargeable = { getCanDischargeToLand = function() return world.vanillaAccess end }
    FarmlandManager = { getCanAccessLandAtWorldPosition = function() return world.vanillaAccess end }
    localToWorld = function(node, x, y, z)
        return node.x + x, 0, node.z + z
    end
    -- Vanilla's bunker states.
    BunkerSilo = { STATE_FILL = 0, STATE_CLOSED = 1, STATE_FERMENTED = 2, STATE_DRAIN = 3 }

    world.grassWindrow = world:addFillType("GRASS_WINDROW", "Grass")
    world.hay = world:addFillType("DRYGRASS_WINDROW", "Hay")
    world.chaff = world:addFillType("CHAFF", "Chaff")

    world:load("src/business/Job.lua")
    world:load("src/business/Jobs.lua")
    world:load("src/business/YardBales.lua")
    world:load("src/business/YardHaul.lua")
    world:load("src/business/YardPallets.lua")
    world:load("src/business/YardAnimals.lua")
    world:load("src/business/Transport.lua")
    world:load("src/business/EmergencyRefuel.lua")
    world:load("src/util/TCLotInspections.lua")
    world:load("src/util/TCOwnJobPosting.lua")
    world:load("src/util/TCCropSilo.lua")
    world:load("src/util/TCVergeScan.lua")
    world:load("src/business/RoadsideVerges.lua")
    world:load("src/business/CropSpill.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/util/TCEquipmentClass.lua")
    world:load("src/business/Allocation.lua")
    world:load("src/business/Settings.lua")
    world:load("src/business/RandomEvents.lua")
    world:load("src/business/Silage.lua")
    TCJobProgress = { POLL_INTERVAL_MS = 3000, clearJob = function() end }
    world:load("src/util/TCHaulage.lua")

    -- Grass by its windrows (the real getGrassWindrows reads converters).
    TheContractorJobGeneration.isGrass = function(index) return index == GRASS end
    TheContractorJobGeneration.getGrassWindrows = function(index)
        return index == GRASS and { fresh = world.grassWindrow, dry = world.hay } or nil
    end

    world.calls = {}
    TCFieldPreparation = {
        recordSubsoiling = function() end, prepareFieldForJob = function() end,
        clearUpAfterJob = function() end,
        clearUpAtCompletion = function() end,
        finishField = function() end,
    }
    TCFieldAccess = { refresh = function() end }
    TCJobSupplies = { topUp = function() end }
    TCHaulage.emptyHarvestersAfterJob = function() end

    -- A grass field gives 20 l a square metre of grass (at harvest scale 1),
    -- which the mower lays down at half (its conversion).
    FruitType = { UNKNOWN = 0, GRASS = GRASS, WHEAT = WHEAT }
    g_currentMission.getFruitPixelsToSqm = function() return 1 end
    g_fruitTypeManager = {
        getFruitTypeByName = function(_, name)
            return name == "GRASS" and { index = GRASS } or nil
        end,
        getFruitTypeByIndex = function(_, index)
            return { index = index, name = index == GRASS and "GRASS" or "WHEAT" }
        end,
        getFruitTypeNameByIndex = function(_, index)
            return index == GRASS and "GRASS" or "WHEAT"
        end,
        getFruitTypeAreaLiters = function(_, index, pixels, useWindrow)
            world.usedWindrow = useWindrow
            return pixels * 20
        end,
        getFillTypeIndexByFruitTypeIndex = function() return nil end,
        getConverterDataByName = function(_, name)
            if name == "MOWER" then
                return { [GRASS] = { fillTypeIndex = world.grassWindrow, conversionFactor = 0.5 } }
            end
            return nil
        end,
    }
    -- Field 12: 0.5 ha of grass, field 13 wheat.
    g_densityMapHeightManager = nil
    world.fields = {}
    local function addField(id, fruitTypeIndex, areaHa)
        world.fields[id] = {
            getId = function() return id end,
            getName = function() return tostring(id) end,
            getAreaHa = function() return areaHa end,
            getFieldState = function()
                return { fruitTypeIndex = fruitTypeIndex, getHarvestScaleMultiplier = function() return 1 end }
            end,
        }
    end
    addField(12, GRASS, 0.5)
    addField(13, WHEAT, 0.5)
    g_fieldManager = { getFieldById = function(_, fieldId) return world.fields[fieldId] end,
        getFields = function() return {} end }

    -- Farmers: Tom (id 5) holds the fields, his yard on farmland 7.
    world.farmers = { [5] = { id = 5, name = "Tom", yardFarmlandId = 7, farmlandIds = { 1 } },
        [9] = { id = 9, name = "Council", isOfficial = true } }
    world.customerByField = { [12] = 5, [13] = 5 }
    TheContractorFieldBreakdowns = { getUsableYard = function(farmer) return farmer.yardFarmlandId end }

    local tc = g_currentMission.TheContractor
    tc.Farmers = {
        getPerson = function(_, id) return world.farmers[id] end,
        getCustomerIdForField = function(_, fieldId) return world.customerByField[fieldId] or 9 end,
        getCustomerIdForJob = function(_, job) return world.customerByField[job.fieldId] or 9 end,
        getFarmers = function() return { world.farmers[5] } end,
    }
    tc.Settings = TheContractorSettings.new()
    tc.Jobs = TheContractorJobs.new()
    tc.Allocation = TheContractorAllocation.new()
    tc.CropSpill = TheContractorCropSpill.new()
    tc.RandomEvents = TheContractorRandomEvents.new()
    tc.Silage = TheContractorSilage.new()
    tc.Staff = { getWorker = function() return nil end, applyGrowthFromJob = function() end }
    tc.Dispatch = {
        isJobActive = function() return false end,
        stopJob = function() end,
        takeRanOutOfFill = function() end,
    }
    tc.Cooldown = { startCooldown = function() end }
    tc.Parking = { returnVehicles = function() end, returnHiddenVehicles = function() end }
    world.reputation = {}
    world:addRelationships()
    tc.Reputation = {
        addReputation = function(_, farmId, delta) table.insert(world.reputation, delta) end,
        getStanding = function() return 0.5 end,
    }
    world.invoiced = {}
    tc.Finances = { invoiceJob = function(_, job) table.insert(world.invoiced, job.paymentAmount) end }
    tc.Association = { getReputationBonus = function() return 0 end }
    tc.Claims = { rollForJob = function() end }
    tc.Logbook = { recordJobCompleted = function() end, recordJobMissed = function() end, onCrewChanged = function() end }
    tc.Inbox = { removeMessagesForJob = function() end, postMessage = function() return 1 end }
    TCJobMissedEvent = { showNotification = function() end }
    TCJobCompletedEvent = { showNotification = function() end }
    AIMessageSuccessFinishedJob = { new = function() return {} end }
    AIMessageSuccessStoppedByUser = { new = function() return {} end }

    -- A bunker in a placeable on a farmland: def { uniqueId, farmlandId,
    -- width, length (its inner area, m), state, fillLevel, compactedPercent,
    -- accepts (fill types, default grass and hay), count (bunkers in the
    -- placeable) }. Returns the placeable's bunkers.
    function world:addBunker(def)
        local bunkers = {}
        for _ = 1, def.count or 1 do
            local width, length = def.width or 10, def.length or 40
            local accepted = {}
            for _, fillTypeIndex in ipairs(def.accepts or { world.grassWindrow, world.hay, world.chaff }) do
                accepted[fillTypeIndex] = true
            end
            local bunker = {
                state = def.state or BunkerSilo.STATE_FILL,
                fillLevel = def.fillLevel or 0,
                compactedPercent = def.compactedPercent or 0,
                acceptedFillTypes = accepted,
                bunkerSiloArea = { sx = 0, sz = 0, wx = width + 0.5, wz = 0, hx = 0, hz = length + 0.5,
                    inner = { sx = 0.25, sz = 0.25, wx = width + 0.25, wz = 0.25, hx = 0.25, hz = length + 0.25 } },
                cleared = 0,
            }
            function bunker:clearSiloArea() self.cleared = self.cleared + 1 end
            function bunker:setState(state) self.state = state end
            function bunker:updateCompacting(level)
                self.compactedFillLevel = level
                self.compactedPercent = 0
            end
            self:register(bunker)
            table.insert(bunkers, bunker)
        end
        local specs = #bunkers == 1 and { spec_bunkerSilo = { bunkerSilo = bunkers[1] } } or
            { spec_multiBunkerSilo = { bunkerSilos = bunkers } }
        local placeable = self:addPlaceable({ uniqueId = def.uniqueId or "bunker", farmId = 0, specs = specs })
        local farmlandId = def.farmlandId or 7
        function placeable:getFarmlandId() return farmlandId end
        return bunkers
    end

    -- A silage job on field 12, for its plan, in a state.
    function world:addSilageJob(state, id)
        local job = TheContractorJob.new(id or 7, 1, "silage", 12, 1, 3, 4, 5000)
        job.fruitTypeName = "GRASS"
        job.customerId = 5
        job.silage = tc.Silage:getFieldPlan(world.fields[12])
        job.state = state or TheContractorJob.STATE.IN_PROGRESS
        tc.Jobs:registerJob(job, false)
        return job
    end

    return world, tc
end

-- The offer ----------------------------------------------------------------------------

test("a grass field's target: 90% of what the mower lays down over it", function()
    setup()
    -- 0.5 ha = 5,000 m², 20 l each, the mower's half: 50,000 l, 90% of it.
    assertEquals(TheContractorSilage.getTargetLiters(g_fieldManager:getFieldById(12), "grass", GRASS), 45000)
end)

test("the plan: the farmer's yard's bunker, empty, holding the target, the smallest that fits", function()
    local world, tc = setup()
    -- 5 x 10 m holds about 96,000 l; 4 x 3 m about 7,600 l (too small).
    world:addBunker({ uniqueId = "big", width = 10, length = 40 })
    world:addBunker({ uniqueId = "tiny", width = 4, length = 3 })
    local medium = world:addBunker({ uniqueId = "medium", width = 5, length = 10 })[1]
    local plan, rejection = tc.Silage:getFieldPlan(world.fields[12])
    assertEquals(rejection, nil)
    assertEquals(plan.placeableUniqueId, "medium", "the smallest that holds the field's 50,000 l")
    assertEquals(plan.bunkerIndex, 1)
    assertEquals(plan.bunkerObjectId, medium.id)
    assertEquals(plan.targetLiters, 45000)
    assertEquals(plan.yardFarmlandId, 7)
    assertEquals(plan.crop, "grass")
    assertNear(plan.area.wx, 5.5, 1e-9, "the outer area, to the walls' middles")
end)

test("a bunker's capacity: heaped to the fill height, sloping at its open ends", function()
    local world = setup()
    local bunker = world:addBunker({ width = 5, length = 40 })[1]
    -- 40 degrees: 3 m up takes 3.575 m along, half of it lost at each end.
    local run = 3 / math.tan(math.rad(40))
    assertNear(TheContractorSilage.getCapacityLiters(bunker), 5 * 3 * (40 - run) * 1000, 1)
    -- Too short to reach 3 m: a ridge, its slopes meeting in the middle.
    local short = world:addBunker({ uniqueId = "short", width = 5, length = 4 })[1]
    assertNear(TheContractorSilage.getCapacityLiters(short), 5 * 4 * 2 * math.tan(math.rad(40)) / 2 * 1000, 1)
end)

test("a bunker's capacity: the slope, density and height limit are the map's own", function()
    local world = setup()
    local bunker = world:addBunker({ width = 5, length = 40 })[1]
    bunker.inputFillType = world.chaff
    -- 45 degrees, heaps to 2 m, 500 l a cubic metre, pixels 0.5 m across.
    g_densityMapHeightManager = {
        densityToWorldMap = 0.5, volumePerPixel = 2 * 0.25, literPerPixel = 500 * 2 * 0.25,
        getDensityMapHeightTypeByFillTypeIndex = function(_, index)
            return index == world.chaff and { maxSurfaceAngle = math.rad(45) } or nil
        end,
    }
    assertNear(TheContractorSilage.getCapacityLiters(bunker), 5 * 2 * (40 - 2) * 500, 1)
end)

test("no plan: a bunker that holds the target but not all the field gives", function()
    local world, tc = setup()
    world:addBunker({})
    TheContractorSilage.getCapacityLiters = function() return 47000 end
    local plan, rejection = tc.Silage:getFieldPlan(world.fields[12])
    assertEquals(plan, nil)
    assertEquals(rejection, TheContractorSilage.REJECTION.NO_BUNKER)
end)

test("the plan: a multi-bunker placeable's bunkers each count, by their index", function()
    local world, tc = setup()
    local bunkers = world:addBunker({ uniqueId = "row", width = 5, length = 10, count = 3 })
    bunkers[1].fillLevel = 5000
    local plan = tc.Silage:getFieldPlan(world.fields[12])
    assertEquals(plan.placeableUniqueId, "row")
    assertEquals(plan.bunkerIndex, 2, "the first empty one")
end)

test("no plan: not grass, the official's field, no yard, or another yard job on", function()
    local world, tc = setup()
    world:addBunker({})
    local _, rejection = tc.Silage:getFieldPlan(world.fields[13])
    assertEquals(rejection, TheContractorSilage.REJECTION.NO_CROP)

    world.customerByField[12] = 9
    _, rejection = tc.Silage:getFieldPlan(world.fields[12])
    assertEquals(rejection, TheContractorSilage.REJECTION.NO_FARMER)
    world.customerByField[12] = 5

    world.farmers[5].yardFarmlandId = nil
    _, rejection = tc.Silage:getFieldPlan(world.fields[12])
    assertEquals(rejection, TheContractorSilage.REJECTION.NO_YARD)
    world.farmers[5].yardFarmlandId = 7

    -- A bale delivery to Tom's yard.
    local job = TheContractorJob.new(20, 2, "yardBales", 12, 1, 3, 4, 100)
    job.yardDelivery = { farmerId = 5 }
    job.state = TheContractorJob.STATE.ACCEPTED
    tc.Jobs:registerJob(job, false)
    _, rejection = tc.Silage:getFieldPlan(world.fields[12])
    assertEquals(rejection, TheContractorSilage.REJECTION.YARD_BUSY)
end)

test("no plan: the yard's bunker is full, blanketed, too small, takes no grass or is elsewhere", function()
    local cases = {
        { fillLevel = 500 },
        { state = 1 },
        { width = 4, length = 3 },
        { accepts = { 99 } },
        { farmlandId = 8 },
    }
    for i, def in ipairs(cases) do
        local world, tc = setup()
        world:addBunker(def)
        local plan, rejection = tc.Silage:getFieldPlan(world.fields[12])
        assertEquals(plan, nil, "case " .. i)
        assertEquals(rejection, TheContractorSilage.REJECTION.NO_BUNKER, "case " .. i)
    end
end)

test("no plan: the bunker's held by another farm's live job, or a feed-out to come", function()
    local world, tc = setup()
    world:addBunker({})
    local job = world:addSilageJob(TheContractorJob.STATE.ACCEPTED)
    job.fieldId = 99
    job.customerId = 6
    local _, rejection = tc.Silage:getFieldPlan(world.fields[12])
    assertEquals(rejection, TheContractorSilage.REJECTION.NO_BUNKER)

    job.state = TheContractorJob.STATE.COMPLETED
    assertTrue(tc.Silage:getFieldPlan(world.fields[12]) ~= nil, "free once that job's over")
    table.insert(tc.Silage.feedOuts, { placeableUniqueId = "bunker", bunkerIndex = 1 })
    _, rejection = tc.Silage:getFieldPlan(world.fields[12])
    assertEquals(rejection, TheContractorSilage.REJECTION.NO_BUNKER)
end)

test("the job type: offered only on a field with a bunker for it", function()
    local world = setup()
    local jobDef = TheContractorJobGeneration.JOB_TYPES.silage
    assertTrue(jobDef.fillsBunker and jobDef.playerOnly and jobDef.noOwnField)
    assertTrue(table.hasElement(TheContractorJobGeneration.JOB_TYPE_KEYS, "silage"))
    world.fields[12].getOwner = function() return 0 end
    FarmlandManager.NO_OWNER_FARM_ID = 0
    TheContractorJobGeneration.isFieldEligible = function() return true end
    assertEquals(TheContractorJobGeneration.getFieldRejection(1, world.fields[12], jobDef), "noBunker")
    world:addBunker({})
    assertEquals(TheContractorJobGeneration.getFieldRejection(1, world.fields[12], jobDef), nil)
    -- A mow job doesn't ask.
    world.fields[12].getOwner = function() return 0 end
    assertEquals(TheContractorJobGeneration.getFieldRejection(1, world.fields[12],
        TheContractorJobGeneration.JOB_TYPES.mow), nil)
end)

-- Progress -----------------------------------------------------------------------------

test("progress: the mow, then the bunker filled, then its compaction, held under done", function()
    local world = setup()
    local bunker = world:addBunker({ width = 5, length = 10 })[1]
    local job = world:addSilageJob()
    assertNear(TheContractorSilage.getCompletion(job, 0.5), 0.15, 1e-9, "half mown")
    assertEquals(TheContractorSilage.getStage(job), "mow")

    bunker.fillLevel = 22500
    assertNear(TheContractorSilage.getCompletion(job, 1), 0.3 + 0.25, 1e-9, "half the target in")
    local stage, share = TheContractorSilage.getStage(job)
    assertEquals(stage, "fill")
    assertNear(share, 0.5, 1e-9)

    bunker.fillLevel = 46000
    bunker.compactedPercent = 50
    assertNear(TheContractorSilage.getCompletion(job, 0.9), 0.3 + 0.5 + 0.095, 1e-9,
        "filled counts as mown, and half compacted")
    assertEquals(TheContractorSilage.getStage(job), "compact")

    bunker.compactedPercent = 100
    assertTrue(TheContractorSilage.getCompletion(job, 1) < 1, "not done till it's blanketed")
    assertEquals(TheContractorSilage.getStage(job), "blanket")

    bunker.state = BunkerSilo.STATE_CLOSED
    assertEquals(TheContractorSilage.getCompletion(job, 1), 1)
    assertEquals(TheContractorSilage.getStage(job), "done")
end)

test("progress: blanketed short is never done", function()
    local world = setup()
    local bunker = world:addBunker({ width = 5, length = 10 })[1]
    local job = world:addSilageJob()
    bunker.fillLevel = 30000
    bunker.state = BunkerSilo.STATE_CLOSED
    assertTrue(TheContractorSilage.getCompletion(job, 1) < 1)
end)

test("progress: a client finds the bunker by its network id", function()
    local world = setup()
    local bunker = world:addBunker({ width = 5, length = 10 })[1]
    local job = world:addSilageJob()
    job.silage.placeableUniqueId = nil
    g_currentMission.getIsServer = function() return false end
    bunker.fillLevel = 45000
    assertEquals(TheContractorSilage.getReadings(job).filled, 1)
end)

test("the job's done at 100% only, even when an AI helper's driven its course", function()
    setup()
    local job = TheContractorJob.new(1, 1, "silage", 12, 1, 3, 4, 5000)
    assertEquals(TheContractorJobs.getDoneThreshold(job, true), TheContractorJobs.COMPLETION_THRESHOLD_PERCENTAGE)
    local mow = TheContractorJob.new(2, 1, "mow", 12, 1, 3, 4, 5000)
    assertTrue(TheContractorJobs.getDoneThreshold(mow, true) < TheContractorJobs.COMPLETION_THRESHOLD_PERCENTAGE)
end)

-- Ending -------------------------------------------------------------------------------

test("completed: paid, and the bunker fed out once it's fermented", function()
    local world, tc = setup()
    local bunker = world:addBunker({ width = 5, length = 10 })[1]
    local job = world:addSilageJob()
    bunker.fillLevel = 45000
    bunker.state = BunkerSilo.STATE_CLOSED
    job.completionPercentage = 100
    tc.Jobs:completeJob(job)
    assertEquals(job.state, TheContractorJob.STATE.COMPLETED)
    assertEquals(#world.invoiced, 1)
    assertEquals(#tc.Silage.feedOuts, 1)
    assertEquals(bunker.cleared, 0, "left to ferment")

    tc.Silage:checkFeedOuts()
    assertEquals(#tc.Silage.feedOuts, 1, "still fermenting")
    assertTrue(tc.Silage:getFieldPlan(world.fields[12]) == nil, "held while it ferments")

    bunker.state = BunkerSilo.STATE_FERMENTED
    tc.Silage:checkFeedOuts()
    assertEquals(bunker.cleared, 1, "fed out")
    assertEquals(bunker.state, BunkerSilo.STATE_FILL)
    assertEquals(bunker.fillLevel, 0)
    assertEquals(#tc.Silage.feedOuts, 0)
end)

test("a feed-out: opened counts as fermented; one emptied by someone else, or gone, is forgotten", function()
    local world, tc = setup()
    local bunkers = world:addBunker({ uniqueId = "row", count = 2, fillLevel = 40000, state = BunkerSilo.STATE_DRAIN })
    bunkers[2].state = BunkerSilo.STATE_FILL
    bunkers[2].fillLevel = 0
    tc.Silage.feedOuts = { { placeableUniqueId = "row", bunkerIndex = 1 }, { placeableUniqueId = "row", bunkerIndex = 2 },
        { placeableUniqueId = "gone", bunkerIndex = 1 } }
    tc.Silage:checkFeedOuts()
    assertEquals(bunkers[1].cleared, 1)
    assertEquals(bunkers[2].cleared, 0)
    assertEquals(#tc.Silage.feedOuts, 0)
end)

test("completed by hand before it's blanketed: the bunker's cleared, nothing to ferment", function()
    local world, tc = setup()
    local bunker = world:addBunker({ width = 5, length = 10 })[1]
    local job = world:addSilageJob()
    bunker.fillLevel = 20000
    tc.Jobs:completeJob(job, true)
    assertEquals(bunker.cleared, 1)
    assertEquals(#tc.Silage.feedOuts, 0)
end)

test("missed: the bunker's cleared at once and nothing's paid", function()
    local world, tc = setup()
    local bunker = world:addBunker({ width = 5, length = 10 })[1]
    local job = world:addSilageJob()
    bunker.fillLevel = 20000
    bunker.compactedPercent = 40
    tc.Jobs:missJob(job)
    assertEquals(job.state, TheContractorJob.STATE.MISSED)
    assertEquals(bunker.cleared, 1)
    assertEquals(bunker.fillLevel, 0)
    assertEquals(bunker.compactedPercent, 0)
    assertEquals(#world.invoiced, 0)
    assertEquals(#tc.Silage.feedOuts, 0)
end)

test("blanketed short: missed at the next check, the bunker cleared", function()
    local world, tc = setup()
    local bunker = world:addBunker({ width = 5, length = 10 })[1]
    local job = world:addSilageJob()
    bunker.fillLevel = 30000
    tc.Silage:checkJobs()
    assertEquals(job.state, TheContractorJob.STATE.IN_PROGRESS, "still filling")
    bunker.state = BunkerSilo.STATE_CLOSED
    tc.Silage:checkJobs()
    assertEquals(job.state, TheContractorJob.STATE.MISSED)
    assertEquals(bunker.cleared, 1)
end)

-- Tipping access -----------------------------------------------------------------------

local function discharge(farmId, x, z)
    local vehicle = { getActiveFarm = function() return farmId end }
    return TheContractorCropSpill.getCanDischargeToLand(vehicle, Dischargeable.getCanDischargeToLand,
        { info = { node = { x = x, z = z }, width = 1, zOffset = 0 } })
end

test("tipping: on the bunker while the job's worked, for its farm only, and nowhere else", function()
    local world = setup()
    world:addBunker({ width = 5, length = 10 })
    local job = world:addSilageJob(TheContractorJob.STATE.ACCEPTED)
    TheContractorCropSpill.refreshSites()
    assertTrue(not discharge(1, 2.5, 5), "not before it's allocated")

    job.state = TheContractorJob.STATE.ALLOCATED
    TheContractorCropSpill.refreshSites()
    assertTrue(discharge(1, 2.5, 5), "in the bunker")
    assertTrue(not discharge(1, 2.5, 12), "past its end")
    assertTrue(not discharge(1, 5.2, 5), "over its wall")
    assertTrue(not discharge(2, 2.5, 5), "another farm")

    job.state = TheContractorJob.STATE.MISSED
    TheContractorCropSpill.refreshSites()
    assertTrue(not discharge(1, 2.5, 5), "gone with the job")
end)

test("the bunker's area: a turned parallelogram's inside and out", function()
    setup()
    -- 4 m by 10 m, turned 90 degrees: width along -z, length along +x.
    local area = { sx = 0, sz = 0, wx = 0, wz = -4, hx = 10, hz = 0 }
    assertTrue(TheContractorSilage.isInArea(area, 5, -2))
    assertTrue(not TheContractorSilage.isInArea(area, 5, 1))
    assertTrue(not TheContractorSilage.isInArea(area, 11, -2))
    assertNear(TheContractorSilage.getAreaSqm(area), 40, 1e-9)
end)

test("the map marker: on the bunker's middle, as wide as its diagonal", function()
    local world = setup()
    world:addBunker({ width = 5, length = 10 })
    local job = world:addSilageJob()
    local spot = TheContractorSilage.getSpot(job)
    assertNear(spot.x, 2.75, 1e-9)
    assertNear(spot.z, 5.25, 1e-9)
    assertNear(spot.radius, math.sqrt(5.5 ^ 2 + 10.5 ^ 2), 1e-9)
end)

-- Save and stream ----------------------------------------------------------------------

test("the job's silage through the stream and the save", function()
    local world, tc = setup()
    local bunker = world:addBunker({ width = 5, length = 10 })[1]
    local job = world:addSilageJob()
    local stream = world:newStream()
    TheContractorSilage.writeStream(stream, job.silage)
    local read = TheContractorSilage.readStream(stream)
    assertEquals(read.bunkerObjectId, bunker.id)
    assertEquals(read.targetLiters, 45000)
    assertEquals(read.bunkerIndex, 1)
    assertEquals(read.yardFarmlandId, 7)
    assertEquals(read.placeableUniqueId, nil, "the uniqueId stays on the server")
    assertNear(read.area.hz, 10.5, 1e-9)

    local xmlFile = {}
    TheContractorSilage.saveToXML(xmlFile, "job", job.silage)
    local loaded = TheContractorSilage.loadFromXML(xmlFile, "job")
    assertEquals(loaded.placeableUniqueId, "bunker")
    assertEquals(loaded.bunkerObjectId, nil, "found again by its placeable")
    assertEquals(loaded.targetLiters, 45000)
    assertNear(loaded.area.wx, 5.5, 1e-9)
    assertEquals(TheContractorSilage.getBunker(loaded), bunker)
    assertEquals(TheContractorSilage.loadFromXML(xmlFile, "other"), nil)
end)

test("the feed-outs through the save", function()
    local _, tc = setup()
    tc.Silage.feedOuts = { { placeableUniqueId = "a", bunkerIndex = 1 }, { placeableUniqueId = "b", bunkerIndex = 3 } }
    local xmlFile = {}
    tc.Silage:saveToXmlFile(xmlFile)
    local loaded = TheContractorSilage.new()
    loaded:loadFromXMLFile(xmlFile)
    assertEquals(#loaded.feedOuts, 2)
    assertEquals(loaded.feedOuts[2].placeableUniqueId, "b")
    assertEquals(loaded.feedOuts[2].bunkerIndex, 3)
end)

test("a whole job through Jobs' stream", function()
    local world = setup()
    world:addBunker({ width = 5, length = 10 })
    local job = world:addSilageJob()
    local stream = world:newStream()
    TheContractorJobs.writeJob(stream, job)
    local read = TheContractorJobs.readJob(stream)
    assertEquals(read.silage.targetLiters, 45000)
end)

test("the details' mown share: none till progress reads it, then the mow's own share", function()
    local world = setup()
    world:addBunker({ width = 5, length = 10 })
    local job = world:addSilageJob()
    assertEquals(TheContractorSilage.getMownShare(job), nil)
    TheContractorSilage.getCompletion(job, 0.4)
    assertNear(TheContractorSilage.getMownShare(job), 0.4, 1e-9)
    TheContractorSilage.getCompletion(job, 1.2)
    assertEquals(TheContractorSilage.getMownShare(job), 1, "never over all of it")
    TheContractorSilage.clearJob(job.id)
    assertEquals(TheContractorSilage.getMownShare(job), nil, "forgotten once the job's over")
end)

-- A farmer's yard's buildings belong to nobody, so vanilla's prompt says no
-- to every farm.
test("blanketing: the job's farm may, while it's worked and the bunker's filling; nobody else", function()
    local world = setup()
    local bunker = world:addBunker({ width = 5, length = 10 })[1]
    local other = world:addBunker({ uniqueId = "other", width = 5, length = 10 })[1]
    local job = world:addSilageJob(TheContractorJob.STATE.IN_PROGRESS)
    local function vanilla() return false end
    local function hasAccess(target, farmId)
        return TheContractorSilage.getActivatableHasAccess({ bunkerSilo = target }, vanilla, farmId)
    end
    assertTrue(hasAccess(bunker, 1), "the job's farm, its bunker")
    assertTrue(not hasAccess(bunker, 2), "another farm")
    assertTrue(not hasAccess(other, 1), "another bunker")
    bunker.state = BunkerSilo.STATE_FERMENTED
    assertTrue(not hasAccess(bunker, 1), "only to blanket it, not to open it")
    bunker.state = BunkerSilo.STATE_FILL
    job.state = TheContractorJob.STATE.ACCEPTED
    assertTrue(not hasAccess(bunker, 1), "not before it's being worked")
    assertTrue(TheContractorSilage.getActivatableHasAccess({ bunkerSilo = other }, function() return true end, 2),
        "vanilla's yes stands")
end)

test("blanketing: vanilla's prompt class is patched as the file loads", function()
    stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    BunkerSiloActivatable = { getHasAccess = function() return false end }
    Utils = { overwrittenFunction = function(original, replacement)
        return function(self, ...) return replacement(self, original, ...) end
    end }
    dofile("src/business/Silage.lua")
    assertTrue(BunkerSiloActivatable.tcSilageHookInstalled)
    -- No job, no bunker: vanilla's answer.
    assertTrue(not BunkerSiloActivatable.getHasAccess({}, 1))
    BunkerSiloActivatable, Utils = nil, nil
end)

