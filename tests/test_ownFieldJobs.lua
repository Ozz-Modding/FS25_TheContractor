-- 203: jobs on the farm's own field. Which jobs a field can have and when
-- they can be due, making one (accepted, for nobody) and taking it back,
-- what finishing or missing one does and doesn't do, the shorter trip, a
-- hired harvest carted to the farm's silos, the field sold from under it,
-- and the flag kept through a save and a client's copy.

local TODAY = 100

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    TCJobConsequences = {
        saveToXML = function() end,
        loadFromXML = function() end,
        writeReports = function() end,
        readReports = function() return {} end,
        applyOnCompletion = function() end,
    }
    TCVehicleIds = { saveList = function() end, loadList = function() return {} end }
    Season = { SPRING = 1, SUMMER = 2, AUTUMN = 3, WINTER = 4 }
    SeasonPeriod = { EARLY_SPRING = 11, MID_SPRING = 12 }
    FruitType = { UNKNOWN = 0, GRASS = 3 }
    FillType.GRASS_WINDROW = world:addFillType("GRASS_WINDROW", "Grass")
    FillType.DRYGRASS_WINDROW = world:addFillType("DRYGRASS_WINDROW", "Hay")

    world.calls = {}
    local function record(name, result)
        return function(...)
            table.insert(world.calls, { name = name, args = { ... } })
            return result
        end
    end
    function world.count(name)
        local count = 0
        for _, call in ipairs(world.calls) do
            if call.name == name then
                count = count + 1
            end
        end
        return count
    end
    function world.find(name)
        for _, call in ipairs(world.calls) do
            if call.name == name then
                return call
            end
        end
        return nil
    end
    world.record = record

    -- Crops: wheat (plantable in months 2-4), barley (month 9 only), grass.
    world.crops = {
        { index = 1, name = "WHEAT", allowsSeeding = true, months = { [2] = true, [3] = true, [4] = true },
            fillTypeIndex = FillType.WHEAT },
        { index = 2, name = "BARLEY", allowsSeeding = true, months = { [9] = true } },
        { index = 3, name = "GRASS", allowsSeeding = true, months = { [2] = true, [3] = true } },
    }
    for _, crop in ipairs(world.crops) do
        function crop:getIsPlantableInPeriod(_, period)
            return self.months[period] == true
        end
        function crop:getIsHarvestReady(growthState)
            return growthState >= 5
        end
    end
    g_fruitTypeManager = {
        categories = {},
        getFruitTypes = function() return world.crops end,
        getFruitTypeByIndex = function(_, index) return world.crops[index] end,
        getFruitTypeByName = function(_, name)
            for _, crop in ipairs(world.crops) do
                if crop.name == name then
                    return crop
                end
            end
            return nil
        end,
        getFruitTypeNameByIndex = function(_, index) return world.crops[index] ~= nil and world.crops[index].name end,
        getFillTypeIndexByFruitTypeIndex = function(_, index)
            return world.crops[index] ~= nil and world.crops[index].fillTypeIndex or nil
        end,
        getFillTypeByFruitTypeIndex = function() return nil end,
        getWindrowFillTypeIndexByFruitTypeIndex = function() return nil end,
    }
    g_fillTypeManager.getConverterDataByName = function() return nil end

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
    world:load("src/business/Relationships.lua")
    TCJobProgress = { POLL_INTERVAL_MS = 3000, clearJob = record("clearProgress") }
    world:load("src/util/TCHaulage.lua")
    world:load("src/util/TCJobSupplies.lua")
    world:load("src/util/TCOwnFieldJobs.lua")

    -- A month is 10 days: day 100 is month 2 (today), 110 month 3.
    TCCalendar.getPeriodFromDay = function(day) return math.floor(day / 10) - 8 end
    TCCalendar.getDayInPeriodFromDay = function(day) return day % 10 + 1 end
    TCCalendar.getSeasonAtDay = function() return Season.SUMMER end
    TCCalendar.addMonths = function(day, months) return day + months * 10 end
    TCCalendar.formatDay = function(day) return "day " .. day end
    g_currentMission.environment = { currentMonotonicDay = TODAY, currentHour = 10, daysPerPeriod = 10, dayTime = 0 }
    g_currentMission.missionInfo.growthMode = 1

    -- What vanilla's rules say (isFieldEligible's), by job type.
    world.eligible = { cultivate = true, plow = false, harvest = true, mow = false }
    local byDef = {}
    for jobType, jobDef in pairs(TheContractorJobGeneration.JOB_TYPES) do
        byDef[jobDef] = jobType
    end
    TheContractorJobGeneration.isFieldEligible = function(field, jobDef)
        return world.eligible[byDef[jobDef]] == true
    end
    TheContractorJobGeneration.isGrass = function(fruitTypeIndex) return fruitTypeIndex == FruitType.GRASS end
    TheContractorJobGeneration.getReputationPerHa = function() return 10 end
    -- Windrow lying on a field, by field id and fill type.
    world.windrows = {}
    TCFieldPreparation = {
        measureWindrowLiters = function(field, fillTypeIndex)
            local byType = world.windrows[field:getId()]
            return byType ~= nil and byType[fillTypeIndex] or 0
        end,
        recordSubsoiling = function() end, prepareFieldForJob = record("prepareField"),
        clearUpAfterJob = record("clearUp"),
        clearUpAtCompletion = record("clearUpAtCompletion"),
        finishField = record("finishField"),
    }
    world.prediction = nil
    -- The real ready-state rule, the walk faked.
    world:load("src/util/TCCropPrediction.lua")
    local isHarvestReadyState = TCCropPrediction.isHarvestReadyState
    TCCropPrediction = {
        isHarvestReadyState = isHarvestReadyState,
        getEstimatedHarvestReadyDate = function()
            return world.prediction ~= nil and { absoluteDay = world.prediction } or nil
        end,
        isHarvestReadyOnDay = function(_, day)
            return day <= TODAY + 30
        end,
    }

    -- Fields: 1 farm 1's, cultivated bare; 2 farm 1's, wheat; 3 farm 2's.
    world.fields = {}
    local function addField(id, owner, fruitTypeIndex, growthState)
        local field = { id = id, owner = owner, state = { isValid = true, fruitTypeIndex = fruitTypeIndex,
            growthState = growthState or 0 } }
        function field:getId() return self.id end
        function field:getName() return tostring(self.id) end
        function field:getOwner() return self.owner end
        function field:getFieldState() return self.state end
        function field:getAreaHa() return 2 end
        function field:getPlannedFruitTypeIndex() return FruitType.UNKNOWN end
        function field:getFarmland()
            local farmlandId = self.id * 10
            return { id = farmlandId, getId = function() return farmlandId end }
        end
        world.fields[id] = field
        return field
    end
    addField(1, 1, FruitType.UNKNOWN)
    addField(2, 1, 1, 5)
    addField(3, 2, FruitType.UNKNOWN)
    g_fieldManager = {
        getFields = function()
            local list = {}
            for _, field in pairs(world.fields) do
                table.insert(list, field)
            end
            return list
        end,
        getFieldById = function(_, id) return world.fields[id] end,
    }
    g_farmManager.getFarmById = function(_, farmId) return { name = "Farm " .. farmId } end

    local tc = g_currentMission.TheContractor
    tc.Jobs = TheContractorJobs.new()
    tc.JobGeneration = setmetatable({}, { __index = TheContractorJobGeneration })
    tc.JobGeneration.canFulfill = function() return true end
    tc.Company = { hasCompany = function() return true end }
    tc.Finances = { invoiceJob = record("invoice") }
    tc.Reputation = { addReputation = record("reputation") }
    tc.Relationships = { onJobCompleted = record("relationshipCompleted"), onJobMissed = record("relationshipMissed") }
    tc.Claims = { rollForJob = record("claimRoll") }
    tc.RandomEvents = { onJobCompleted = record("randomEvents") }
    tc.Staff = { applyGrowthFromJob = record("growth"), setWorkerStatus = record("workerStatus"),
        getWorker = function() return nil end }
    tc.Cooldown = { startCooldown = record("cooldown") }
    tc.Dispatch = { stopJob = record("stopJob"), takeRanOutOfFill = record("forgetRanOut"),
        isJobActive = function() return false end }
    tc.Parking = { returnVehicles = record("parkVehicles"), returnHiddenVehicles = record("parkHidden") }
    tc.Inbox = { removeMessagesForJob = function() end }
    tc.Logbook = {
        recordJobCompleted = record("logCompleted"),
        recordJobMissed = record("logMissed"),
    }
    TCJobCompletedEvent = { showNotification = record("completedNotification") }
    TCJobMissedEvent = { showNotification = record("missedNotification") }
    AIMessageSuccessFinishedJob = { new = function() return {} end }
    AIMessageSuccessStoppedByUser = { new = function() return {} end }
    TheContractorWorker = { STATUS = { IDLE = "idle" } }
    return world, tc
end

-- An own-field job as the server makes it, on field 1 by default.
local function makeJob(def)
    local job = g_currentMission.TheContractor.Jobs:createJob(1, def.jobType or "cultivate", def.fieldId or 1, 1, 1, 1,
        0, true, def.fruitTypeName, def.deadlineDay or TODAY + 5, false, nil, nil, nil, nil, nil, nil, nil, nil, nil,
        nil, nil, nil, true)
    job.assignedWorkerId = def.workerId
    return job
end

local function findOption(options, jobType)
    for _, option in ipairs(options) do
        if option.jobType == jobType then
            return option
        end
    end
    return nil
end

-- Which jobs, which fields -----------------------------------------------------------

test("field work with equipment only: no bale wrap (the player's alone) or straw delivery", function()
    setup()
    local types = {}
    for _, jobType in ipairs(TCOwnFieldJobs.getJobTypes()) do
        types[jobType] = true
    end
    assertTrue(types.harvest and types.cultivate and types.sow and types.tedder and types.bale, "field work")
    assertTrue(not types.baleWrap, "no bale wrap")
    assertTrue(not types.strawDelivery, "no straw delivery")
end)

test("only the farm's own field, and not one with a job on it already", function()
    local world = setup()
    assertEquals(TCOwnFieldJobs.getFieldProblem(1, world.fields[3]), "tc_ownJob_problemNotOwned")
    assertEquals(TCOwnFieldJobs.getFieldProblem(1, world.fields[1]), nil)
    makeJob({ fieldId = 1 })
    assertEquals(TCOwnFieldJobs.getFieldProblem(1, world.fields[1]), "tc_ownJob_problemLiveJob")
    assertEquals(#TCOwnFieldJobs.getOptions(1, world.fields[1]), 0, "nothing more on it")
    local listed = TCOwnFieldJobs.getFields(1)
    assertEquals(#listed, 1)
    assertEquals(listed[1]:getId(), 2)
end)

test("a job the field can take now, from today up to the end of the year's last month ahead", function()
    local world = setup()
    local options = TCOwnFieldJobs.getOptions(1, world.fields[1])
    local cultivate = findOption(options, "cultivate")
    assertTrue(cultivate ~= nil, "cultivate offered")
    assertEquals(findOption(options, "mow"), nil, "not what vanilla's rules turn down")
    assertEquals(cultivate.days.readyDay, nil, "ready now")
    assertEquals(cultivate.days.firstDay, TODAY)
    assertEquals(cultivate.days.lastDay, TODAY + 119, "to the end of the 11th month after this")
    assertEquals(cultivate.days.defaultDay, TODAY + TheContractorJobGeneration.MAX_EXTRA_DAYS)
end)

test("a bare field can be sown with any crop plantable in the year ahead, from its month; a cropped one can't",
    function()
    local world = setup()
    local sow = findOption(TCOwnFieldJobs.getOptions(1, world.fields[1]), "sow")
    assertTrue(sow ~= nil and sow.crops ~= nil, "sow offered with crops")
    local names = {}
    for _, crop in ipairs(sow.crops) do
        table.insert(names, g_fruitTypeManager:getFruitTypeNameByIndex(crop.fruitTypeIndex))
    end
    assertEquals(table.concat(names, ","), "WHEAT,BARLEY,GRASS")
    -- Wheat stays plantable to the end of month 4 (day 129).
    assertEquals(sow.crops[1].days.readyDay, nil, "wheat now")
    assertEquals(sow.crops[1].days.lastDay, TODAY + 29)
    -- Barley only in month 9 (days 170 to 179).
    assertEquals(sow.crops[2].days.readyDay, 170, "barley from its month")
    assertEquals(sow.crops[2].days.firstDay, 170)
    assertEquals(sow.crops[2].days.lastDay, 179)
    assertEquals(findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "sow"), nil, "wheat growing there")
end)

test("a tedder or bale job only with its windrow already lying on the field", function()
    local world = setup()
    world.fields[2].state.fruitTypeIndex = FruitType.GRASS
    assertEquals(findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "tedder"), nil, "nothing mown")
    world.windrows[2] = { [FillType.GRASS_WINDROW] = 2000 }
    local tedder = findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "tedder")
    assertTrue(tedder ~= nil, "tedder once it's mown")
    assertEquals(tedder.windrowFillTypeIndex, FillType.GRASS_WINDROW)
    local bale = findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "bale")
    assertEquals(bale.windrowFillTypeIndex, FillType.GRASS_WINDROW, "fresh grass baled as silage")
    world.windrows[2][FillType.DRYGRASS_WINDROW] = 3000
    bale = findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "bale")
    assertEquals(bale.windrowFillTypeIndex, FillType.DRYGRASS_WINDROW, "hay first")
end)

test("a harvest of a crop still growing is ready from its predicted day", function()
    local world = setup()
    world.fields[2].state.growthState = 2
    world.prediction = TODAY + 8
    local harvest = findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "harvest")
    assertTrue(harvest ~= nil, "harvest offered")
    assertEquals(harvest.days.readyDay, TODAY + 8)
    assertEquals(harvest.days.firstDay, TODAY + 8, "due no sooner than it's ripe")
    assertEquals(harvest.fruitTypeIndex, 1, "the wheat")
    world.prediction = nil
    assertEquals(findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "harvest"), nil, "no prediction, no job")
end)

-- Plough, cultivate and fertilise always; lime whenever it would do something.
local SPRAY_MAX, LIME_MAX = 2, 3
local function setupFieldLevels(world)
    FieldGroundType = { STUBBLE_TILLAGE = 2, CULTIVATED = 3, SEEDBED = 4, PLOWED = 5, SOWN = 8, HARVEST_READY = 13 }
    FieldSprayType = { NONE = 1, FERTILIZER = 2, LIME = 3 }
    FieldDensityMap = { SPRAY_LEVEL = "SPRAY_LEVEL", LIME_LEVEL = "LIME_LEVEL" }
    g_currentMission.fieldGroundSystem = {
        getMaxValue = function(_, map)
            return map == FieldDensityMap.SPRAY_LEVEL and SPRAY_MAX or LIME_MAX
        end,
    }
    Platform = { gameplay = { useLimeCounter = true } }
    g_currentMission.missionInfo.limeRequired = true
    g_fieldManager.limeLevelMaxValue = LIME_MAX
    for _, crop in ipairs(world.crops) do
        crop.maxHarvestingGrowthState = 6
    end
    -- Field 2's wheat ripe, never fertilised, limed a little, sown ground.
    local state = world.fields[2].state
    state.groundType = FieldGroundType.HARVEST_READY
    state.sprayType = FieldSprayType.NONE
    state.sprayLevel = 0
    state.limeLevel = 1
    return state
end

test("ploughing, cultivating and fertilising are always offered, whatever's on the field", function()
    local world = setup()
    local state = setupFieldLevels(world)
    local function assertAlways(what)
        local options = TCOwnFieldJobs.getOptions(1, world.fields[2])
        for _, jobType in ipairs({ "plow", "cultivate", "fertilize" }) do
            local option = findOption(options, jobType)
            assertTrue(option ~= nil, jobType .. ", " .. what)
            assertEquals(option.days.firstDay, TODAY, jobType .. " from today, " .. what)
            assertEquals(option.days.readyDay, nil)
            assertEquals(option.days.lastDay, TCOwnFieldJobs.getLastBookableDay())
        end
    end
    assertAlways("a ripe crop")
    state.growthState = 3
    assertAlways("a growing one")
    state.fruitTypeIndex = FruitType.UNKNOWN
    state.growthState = 0
    state.groundType = FieldGroundType.PLOWED
    assertAlways("ploughed already")
    state.groundType = FieldGroundType.SEEDBED
    assertAlways("cultivated already")
    state.sprayType = FieldSprayType.FERTILIZER
    state.sprayLevel = SPRAY_MAX
    assertAlways("fertilised to the top")
    TCCalendar.getSeasonAtDay = function() return Season.WINTER end
    assertAlways("in winter")
end)

test("lime wherever it would land before it runs out: bare, just sown or cut, never a growing or ripe crop",
    function()
        local world = setup()
        local state = setupFieldLevels(world)
        assertEquals(findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "lime"), nil, "ripe")
        state.growthState = 3
        assertEquals(findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "lime"), nil, "growing")
        state.growthState = 7
        assertTrue(findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "lime") ~= nil,
            "cut, and not run out yet")
        state.growthState = 1
        assertTrue(findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "lime") ~= nil, "just sown")
        state.fruitTypeIndex = FruitType.UNKNOWN
        state.growthState = 0
        assertTrue(findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "lime") ~= nil, "bare")
        state.limeLevel = LIME_MAX
        assertEquals(findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "lime"), nil, "fully limed")
        state.limeLevel = 0
        g_currentMission.missionInfo.limeRequired = false
        assertEquals(findOption(TCOwnFieldJobs.getOptions(1, world.fields[2]), "lime"), nil, "lime's off on the save")
    end)

-- Making and cancelling ---------------------------------------------------------------

test("made already accepted, for nobody, at no price, with its crop and deadline", function()
    setup()
    local job, problem = TCOwnFieldJobs.create(1, 1, "sow", "WHEAT", TODAY + 4)
    assertEquals(problem, nil)
    assertEquals(job.state, TheContractorJob.STATE.ACCEPTED)
    assertTrue(job:isOwnField(), "own field")
    assertEquals(job.basePrice, 0)
    assertEquals(job.customerId, nil)
    assertEquals(job.fruitTypeName, "WHEAT")
    assertEquals(job.deadlineDay, TODAY + 4)
    assertEquals(job.readyDay, nil)
end)

test("made to start later: not ready till its start, which must be doable and by its deadline", function()
    setup()
    local _, problem = TCOwnFieldJobs.create(1, 1, "cultivate", nil, TODAY + 50, nil, TODAY + 51)
    assertEquals(problem, "tc_ownJob_problemStart", "after its deadline")
    _, problem = TCOwnFieldJobs.create(1, 1, "sow", "BARLEY", TODAY + 75, nil, TODAY + 60)
    assertEquals(problem, "tc_ownJob_problemStart", "before barley can go in")

    local job = TCOwnFieldJobs.create(1, 1, "cultivate", nil, TODAY + 50, nil, TODAY + 40)
    assertEquals(job.readyDay, TODAY + 40)
    assertEquals(job.deadlineDay, TODAY + 50)
    assertTrue(not job:isReady(), "not allocated before its start")
    g_currentMission.TheContractor.Jobs:removeJob(job)

    job = TCOwnFieldJobs.create(1, 1, "sow", "BARLEY", TODAY + 75)
    assertEquals(job.readyDay, 170, "no start given: the first day it's doable")
    g_currentMission.TheContractor.Jobs:removeJob(job)
    job = TCOwnFieldJobs.create(1, 1, "cultivate", nil, TODAY + 5, nil, TODAY)
    assertEquals(job.readyDay, nil, "starting today")
end)

test("the server turns down a field not the farm's, a job it can't take, or a deadline out of range", function()
    setup()
    local _, problem = TCOwnFieldJobs.create(1, 3, "cultivate", nil, TODAY + 2)
    assertEquals(problem, "tc_ownJob_problemNotOwned")
    _, problem = TCOwnFieldJobs.create(1, 1, "mow", nil, TODAY + 2)
    assertEquals(problem, "tc_ownJob_problemNotNow")
    _, problem = TCOwnFieldJobs.create(1, 1, "baleWrap", nil, TODAY + 2)
    assertEquals(problem, "tc_ownJob_problemNotNow")
    _, problem = TCOwnFieldJobs.create(1, 1, "sow", "BARLEY", TODAY + 2)
    assertEquals(problem, "tc_ownJob_problemDeadline", "barley's not till month 9")
    _, problem = TCOwnFieldJobs.create(1, 1, "cultivate", nil, TODAY + 120)
    assertEquals(problem, "tc_ownJob_problemDeadline")
    _, problem = TCOwnFieldJobs.create(1, 1, "cultivate", nil, TODAY - 1)
    assertEquals(problem, "tc_ownJob_problemDeadline")
end)

test("a bale job keeps the windrow it was made for", function()
    local world = setup()
    world.fields[2].state.fruitTypeIndex = FruitType.GRASS
    world.windrows[2] = { [FillType.GRASS_WINDROW] = 2000 }
    local job = TCOwnFieldJobs.create(1, 2, "bale", nil, TODAY + 2)
    assertEquals(job.windrowFillTypeName, "GRASS_WINDROW")
end)

test("cancelled only while it's not allocated, and only the farm's own-field work", function()
    setup()
    local job = makeJob({})
    assertEquals(TCOwnFieldJobs.getRemoveProblem(job), nil)
    job.state = TheContractorJob.STATE.ALLOCATED
    assertEquals(TCOwnFieldJobs.getRemoveProblem(job), "tc_ownJob_problemRemoveState")
    local customers = TheContractorJob.new(99, 1, "cultivate", 2, 1, 1, 1, 1000)
    customers.state = TheContractorJob.STATE.ACCEPTED
    assertEquals(TCOwnFieldJobs.getRemoveProblem(customers), "tc_ownJob_problemNotOwnField")

    job.state = TheContractorJob.STATE.ACCEPTED
    assertEquals(TCOwnFieldJobs.remove(1, job.id), nil)
    assertEquals(g_currentMission.TheContractor.Jobs:getJob(1, job.id), nil, "gone")
end)

test("the host's request is answered under its token", function()
    setup()
    local token = TCOwnFieldJobs.request({ kind = TCOwnFieldJobs.KIND.CREATE, farmId = 1, fieldId = 1,
        jobType = "cultivate", deadlineDay = TODAY + 1 })
    local answer = TCOwnFieldJobs.takeAnswer(token)
    assertEquals(answer.problem, nil)
    assertTrue(g_currentMission.TheContractor.Jobs:getJob(1, answer.jobId):isOwnField(), "the job made")
    assertEquals(TCOwnFieldJobs.takeAnswer(token), nil, "taken once")
end)

-- Finishing and missing -------------------------------------------------------------

test("done: no invoice, quality, reputation, customer, claim or random event; crew, growth and logbook as usual",
    function()
        local world = setup()
        local job = makeJob({ workerId = 4 })
        job.state = TheContractorJob.STATE.IN_PROGRESS
        g_currentMission.TheContractor.Jobs:completeJob(job, true)

        assertEquals(job.state, TheContractorJob.STATE.COMPLETED)
        assertEquals(job.paymentAmount, nil)
        assertEquals(job.qualityScore, nil)
        for _, name in ipairs({ "invoice", "reputation", "relationshipCompleted", "claimRoll", "randomEvents" }) do
            assertEquals(world.count(name), 0, name)
        end
        assertEquals(world.count("cooldown"), 1, "the crew comes home")
        assertEquals(world.count("growth"), 1, "workers learn from it")
        local logged = world.find("logCompleted")
        assertTrue(logged ~= nil, "in the logbook")
        assertEquals(logged.args[3], nil, "with no reputation")
        assertEquals(world.count("completedNotification"), 1)
    end)

test("missed: no reputation or customer knock, a logbook entry, the crew released, its own notice", function()
    local world = setup()
    local job = makeJob({ workerId = 4 })
    job.state = TheContractorJob.STATE.ALLOCATED
    g_currentMission.TheContractor.Jobs:missJob(job)

    assertEquals(job.state, TheContractorJob.STATE.MISSED)
    assertEquals(world.count("reputation"), 0)
    assertEquals(world.count("relationshipMissed"), 0)
    local logged = world.find("logMissed")
    assertTrue(logged ~= nil, "in the logbook")
    assertEquals(logged.args[3], nil, "with no reputation")
    assertEquals(world.count("stopJob"), 1, "the crew's stopped")
    local notice = world.find("missedNotification")
    assertEquals(notice.args[5], true, "own field's notice")
end)

test("the field sold ends the farm's own work on it with nothing lost; a customer's job carries on", function()
    setup()
    local jobs = g_currentMission.TheContractor.Jobs
    local own = makeJob({ fieldId = 1 })
    local customers = TheContractorJob.new(50, 2, "cultivate", 1, 1, 1, 1, 1000)
    customers.state = TheContractorJob.STATE.ACCEPTED
    jobs:registerJob(customers, false)
    local misses = {}
    function jobs:missJob(job, noPenalty)
        table.insert(misses, { id = job.id, noPenalty = noPenalty })
        job.state = TheContractorJob.STATE.MISSED
    end

    jobs:onFarmlandOwnerChanged(10, FarmlandManager.NO_OWNER_FARM_ID, false)

    assertEquals(#misses, 1)
    assertEquals(misses[1].id, own.id)
    assertEquals(misses[1].noPenalty, true)
    assertEquals(customers.state, TheContractorJob.STATE.ACCEPTED)
end)

test("a spreading job on a player farm's field is done once its crew's driven the field", function()
    setup()
    local job = makeJob({ jobType = "fertilize" })
    assertEquals(TheContractorJobs.getDoneThreshold(job, true), 0)
    assertEquals(TheContractorJobs.getDoneThreshold(job, false), TheContractorJobs.COMPLETION_THRESHOLD_PERCENTAGE)
    job.ownField = false
    job.customerFarmId = 2
    assertEquals(TheContractorJobs.getDoneThreshold(job, true), 0, "posted job (207)")
    job.customerFarmId = nil
    assertEquals(TheContractorJobs.getDoneThreshold(job, true), TheContractorJobs.FINISHED_COURSE_THRESHOLD_PERCENTAGE)
end)

test("with MoistureSystem, a tedder job on a player farm's field is done once its crew's driven it", function()
    setup()
    MissionManager = {}
    dofile("src/util/TCFieldAccess.lua")
    dofile("src/util/TCMoistureSystem.lua")
    local env = {}
    TheContractorDrivers = { getModEnv = function(name) return name == "FS25_MoistureSystem" and env or nil end }
    local field = TheContractorJobs.FINISHED_COURSE_FIELD_THRESHOLD_PERCENTAGE

    local job = makeJob({ jobType = "tedder" })
    assertEquals(TheContractorJobs.getDoneThreshold(job, true), 0, "own field")
    assertEquals(TheContractorJobs.getDoneThreshold(job, false), TheContractorJobs.COMPLETION_THRESHOLD_PERCENTAGE)
    job.ownField = false
    job.customerFarmId = 2
    assertEquals(TheContractorJobs.getDoneThreshold(job, true), 0, "posted job")
    job.customerFarmId = nil
    assertEquals(TheContractorJobs.getDoneThreshold(job, true), field, "a customer's: tedded to hay")

    job.ownField = true
    env = nil
    assertEquals(TheContractorJobs.getDoneThreshold(job, true), field, "no MoistureSystem: tedded to hay")
end)

-- The trip --------------------------------------------------------------------------

test("the road part of the trip out and back is shorter; loading and washing aren't", function()
    setup()
    TheContractorWorker.scaleBySpeed = function(_, max) return max end
    TCJobSupplies.getLoadingMinutes = function() return 6 end
    TheContractorProtest = { getTravelDelayMinutes = function() return 4 end }
    TCEquipmentVisibility = { hideVehicles = function() end }
    dofile("src/business/Dispatch.lua")
    dofile("src/business/Cooldown.lua")

    local job = makeJob({ workerId = 4 })
    job.washMinutes = 10
    local road = TheContractorDispatch.TRANSPORT_MAX_MINUTES + 4
    assertEquals(TheContractorDispatch.getTransportWaitMs(job), (road * 0.5 + 6) * 60000)
    assertEquals(TheContractorCooldown.getBufferDurationMs(job),
        ((TheContractorCooldown.MAX_BUFFER_MINUTES + 4) * 0.5 + 10) * 60000)
    job.ownField = false
    assertEquals(TheContractorDispatch.getTransportWaitMs(job), (road + 6) * 60000, "a customer's: the whole trip")
end)

-- The crop -------------------------------------------------------------------------

local function addSilo(world, farmId, level, capacity)
    local storage = world:addStorage({ farmId = farmId, levels = { [FillType.WHEAT] = level }, capacity = capacity })
    world:addPlaceable({ farmId = farmId, specs = { spec_silo = { storages = { storage } } } })
    return storage
end

local function addCombine(world, level)
    local combine = world:addVehicle({ name = "Combine",
        fillUnits = { { capacity = 1000, level = level, fillType = FillType.WHEAT } } })
    combine.spec_combine = { fillUnitIndex = 1 }
    return combine
end

test("a hired crew's own harvest goes to the farm's silos; the crop's never the customer's", function()
    local world = setup()
    local silo = addSilo(world, 1, 0, 600)
    addSilo(world, 2, 0, 100000)
    local job = makeJob({ jobType = "harvest", fieldId = 2, fruitTypeName = "WHEAT", workerId = 4 })
    assertTrue(not TCHaulage.isCustomerCropJob(job), "the farm's crop")
    assertTrue(TCHaulage.isOwnCropJob(job), "carted home")
    assertEquals(TCHaulage.getOwnCropRoom(1, FillType.WHEAT), 600, "only the farm's own silos")

    local combine = addCombine(world, 800)
    job.assignedEquipmentIds = { combine.id }
    assertEquals(TCHaulage.storeOwnCrop(1, FillType.WHEAT, 200), 200)
    assertEquals(silo:getFillLevel(FillType.WHEAT), 200)

    TCHaulage.emptyHarvestersAfterJob(job)
    assertEquals(silo:getFillLevel(FillType.WHEAT), 600, "as much as it'll take")
    assertEquals(combine:getFillUnitFillLevel(1), 400, "the rest stays in the tank")

    local playerJob = makeJob({ jobType = "harvest", fieldId = 2, fruitTypeName = "WHEAT" })
    assertTrue(not TCHaulage.isOwnCropJob(playerJob) and not TCHaulage.isCustomerCropJob(playerJob),
        "a player's combine is theirs to empty")
end)

test("held when the combine's filling and the silos are full", function()
    local world = setup()
    local silo = addSilo(world, 1, 0, 0)
    local job = makeJob({ jobType = "harvest", fieldId = 2, fruitTypeName = "WHEAT", workerId = 4 })
    local combine = addCombine(world, 500)
    job.assignedEquipmentIds = { combine.id }
    assertEquals(TCHaulage.getOwnCropHold(job), nil, "not full enough yet")
    combine.fillUnits[1].level = 800
    assertEquals(TCHaulage.getOwnCropHold(job), TCJobSupplies.STATUS.NO_STORAGE)
    silo.capacity = 1000
    assertEquals(TCHaulage.getOwnCropHold(job), nil, "room again")
end)

-- The silo picked for the crop ----------------------------------------------------

-- A silo placeable of the farm's (or a shared one's, farmId 0, holding a
-- storage per farm), its storages' wheat room, and its network id.
local function addPickedSilo(world, def)
    local storages = {}
    for _, storageDef in ipairs(def.storages) do
        table.insert(storages, world:addStorage({ farmId = storageDef.farmId,
            levels = { [FillType.WHEAT] = storageDef.level or 0 }, capacity = storageDef.capacity }))
    end
    local spec = { storages = storages }
    if def.extensions ~= nil then
        spec.unloadingStation = { targetStorages = {} }
        for _, storage in ipairs(storages) do
            spec.unloadingStation.targetStorages[storage] = storage
        end
        for _, extension in ipairs(def.extensions) do
            spec.unloadingStation.targetStorages[extension] = extension
        end
    end
    local placeable = world:addPlaceable({ name = def.name, farmId = def.farmId, uniqueId = def.uniqueId,
        specs = { spec_silo = spec } })
    return placeable, storages
end

local function setupSilos()
    local world, tc = setup()
    Class = Class or function() return {} end
    Event = Event or {}
    InitEventClass = InitEventClass or function() end
    world:load("src/events/TCCropSiloEvent.lua")
    return world, tc
end

test("a harvest's silos: the farm's own before a shared one, each with the extensions it fills", function()
    local world = setupSilos()
    local shared, sharedStorages = addPickedSilo(world, { name = "Shared", farmId = 0, uniqueId = "shared",
        storages = { { farmId = 1, capacity = 5000 }, { farmId = 2, capacity = 5000 } } })
    local extension = world:addStorage({ farmId = 1, levels = { [FillType.WHEAT] = 0 }, capacity = 200 })
    world:addPlaceable({ name = "Extension", farmId = 1, specs = { spec_siloExtension = { storage = extension } } })
    local own, ownStorages = addPickedSilo(world, { name = "Own", farmId = 1, uniqueId = "own",
        storages = { { farmId = 1, capacity = 1000 } }, extensions = { extension } })

    local silos = TCCropSilo.getSilos(1, FillType.WHEAT)
    assertEquals(#silos, 2, "the extension is its silo's, not one of its own")
    assertEquals(silos[1].placeable, own, "the farm's own first")
    assertTrue(silos[1].isOwn, "its own")
    assertEquals(#silos[1].storages, 2)
    assertEquals(silos[1].storages[1], ownStorages[1], "the silo's own storage first")
    assertEquals(silos[1].storages[2], extension)
    assertEquals(silos[2].placeable, shared)
    assertTrue(not silos[2].isOwn, "shared")
    assertEquals(#silos[2].storages, 1, "only this farm's storage of a shared silo")
    assertEquals(silos[2].storages[1], sharedStorages[1])
    assertEquals(TCCropSilo.getRoom(silos[1], FillType.WHEAT), 1200)
    assertEquals(TCHaulage.getOwnCropRoom(1, FillType.WHEAT), 6200)

    -- No silo picked: the farm's own fills before the shared one.
    assertEquals(TCHaulage.storeOwnCrop(1, FillType.WHEAT, 1500), 1500)
    assertEquals(ownStorages[1]:getFillLevel(FillType.WHEAT), 1000)
    assertEquals(extension:getFillLevel(FillType.WHEAT), 200)
    assertEquals(sharedStorages[1]:getFillLevel(FillType.WHEAT), 300)
    assertEquals(sharedStorages[2]:getFillLevel(FillType.WHEAT), 0, "never another farm's")
end)

test("the server keeps a harvest's silo only if it's the farm's and takes the crop", function()
    local world = setupSilos()
    local own = addPickedSilo(world, { name = "Own", farmId = 1, uniqueId = "own",
        storages = { { farmId = 1, capacity = 1000 } } })
    local theirs = addPickedSilo(world, { name = "Theirs", farmId = 2, uniqueId = "theirs",
        storages = { { farmId = 2, capacity = 1000 } } })

    local _, problem = TCOwnFieldJobs.create(1, 2, "harvest", nil, TODAY + 2, nil, nil, theirs.id)
    assertEquals(problem, "tc_cropSilo_problemSilo", "another farm's")
    _, problem = TCOwnFieldJobs.create(1, 1, "cultivate", nil, TODAY + 2, nil, nil, own.id)
    assertEquals(problem, "tc_cropSilo_problemSilo", "no crop to cart")
    _, problem = TCOwnFieldJobs.create(1, 2, "harvest", nil, TODAY + 2, nil, nil, 999)
    assertEquals(problem, "tc_cropSilo_problemSilo", "gone")

    local job = TCOwnFieldJobs.create(1, 2, "harvest", nil, TODAY + 2, nil, nil, own.id)
    assertEquals(job.cropSiloUniqueId, "own")
    assertEquals(TCCropSilo.getJobSilo(job), own)
    g_currentMission.TheContractor.Jobs:removeJob(job)
    job = TCOwnFieldJobs.create(1, 2, "harvest", nil, TODAY + 2)
    assertEquals(job.cropSiloUniqueId, nil, "none picked")
end)

test("the crop goes in the chosen silo first, then the next with room, and the farm's told once", function()
    local world = setupSilos()
    local big, bigStorages = addPickedSilo(world, { name = "Big", farmId = 1, uniqueId = "big",
        storages = { { farmId = 1, capacity = 10000 } } })
    local small, smallStorages = addPickedSilo(world, { name = "Small", farmId = 1, uniqueId = "small",
        storages = { { farmId = 1, capacity = 300 } } })
    local job = TCOwnFieldJobs.create(1, 2, "harvest", nil, TODAY + 2, nil, nil, small.id)
    job.assignedWorkerId = 4
    local combine = addCombine(world, 200)
    job.assignedEquipmentIds = { combine.id }

    TCHaulage.emptyHarvestersAfterJob(job)
    assertEquals(smallStorages[1]:getFillLevel(FillType.WHEAT), 200, "the chosen one, though listed second")
    assertEquals(bigStorages[1]:getFillLevel(FillType.WHEAT), 0)
    assertEquals(#world.notifications, 0, "nothing to tell")

    combine.fillUnits[1].level = 800
    TCHaulage.emptyHarvestersAfterJob(job)
    assertEquals(smallStorages[1]:getFillLevel(FillType.WHEAT), 300, "full")
    assertEquals(bigStorages[1]:getFillLevel(FillType.WHEAT), 700, "the rest in the next with room")
    assertEquals(#world.notifications, 1, "told")
    assertEquals(job.cropSiloNotified, big)
    local key, args = TCCropSiloEvent.getNotification(job.fieldId, small.id, big.id)
    assertEquals(key, "tc_cropSilo_notifyFull")
    assertEquals(args[1], "2")
    assertEquals(args[2], "Big", "where it went")
    assertEquals(args[3], "Small", "the one that's full")

    combine.fillUnits[1].level = 800
    TCHaulage.emptyHarvestersAfterJob(job)
    assertEquals(bigStorages[1]:getFillLevel(FillType.WHEAT), 1500)
    assertEquals(#world.notifications, 1, "told once, not every load")

    -- Every silo full: held.
    bigStorages[1].capacity = 1500
    combine.fillUnits[1].level = 800
    assertEquals(TCHaulage.getOwnCropHold(job), TCJobSupplies.STATUS.NO_STORAGE)
end)

test("the chosen silo gone: the crop goes in the next, and the farm's told it's gone", function()
    local world = setupSilos()
    local other, otherStorages = addPickedSilo(world, { name = "Other", farmId = 1, uniqueId = "other",
        storages = { { farmId = 1, capacity = 10000 } } })
    local chosen = addPickedSilo(world, { name = "Chosen", farmId = 1, uniqueId = "chosen",
        storages = { { farmId = 1, capacity = 10000 } } })
    local job = TCOwnFieldJobs.create(1, 2, "harvest", nil, TODAY + 2, nil, nil, chosen.id)
    job.assignedWorkerId = 4
    local combine = addCombine(world, 800)
    job.assignedEquipmentIds = { combine.id }
    local placeables = g_currentMission.placeableSystem.placeables
    table.remove(placeables, #placeables)
    world.objects[chosen.id] = nil

    local stored, usedInstead, reason = TCCropSilo.store(1, FillType.WHEAT, 100, job.cropSiloUniqueId)
    assertEquals(stored, 100)
    assertEquals(usedInstead, other)
    assertEquals(reason, "gone")
    TCHaulage.emptyHarvestersAfterJob(job)
    assertEquals(otherStorages[1]:getFillLevel(FillType.WHEAT), 900)
    assertEquals(#world.notifications, 1)
    local key, args = TCCropSiloEvent.getNotification(job.fieldId, 0, other.id)
    assertEquals(key, "tc_cropSilo_notifyGone")
    assertEquals(args[2], "Other")
end)

test("the silo survives a save, and reaches clients as its object id", function()
    local world = setupSilos()
    local own = addPickedSilo(world, { name = "Own", farmId = 1, uniqueId = "own",
        storages = { { farmId = 1, capacity = 1000 } } })
    local jobs = g_currentMission.TheContractor.Jobs
    local job = TCOwnFieldJobs.create(1, 2, "harvest", nil, TODAY + 2, nil, nil, own.id)
    local xmlFile = {}
    jobs:saveToXmlFile(xmlFile)
    jobs:loadFromXMLFile(xmlFile)
    local loaded = jobs:getJob(1, job.id)
    assertEquals(loaded.cropSiloUniqueId, "own", "saved by uniqueId")

    local stream = { values = {}, position = 0 }
    TheContractorJobs.writeJob(stream, loaded)
    local clientJob = TheContractorJobs.readJob(stream)
    assertEquals(clientJob.cropSiloObjectId, own.id)
    assertEquals(clientJob.cropSiloUniqueId, nil, "the uniqueId stays on the server")
    assertEquals(TCCropSilo.getJobSilo(clientJob), own)
end)

-- Save and the client's copy --------------------------------------------------------

test("the flag and an own bale job's windrow survive a save, and the flag reaches clients", function()
    setup()
    local jobs = g_currentMission.TheContractor.Jobs
    local job = makeJob({})
    job.windrowFillTypeName = "GRASS_WINDROW"
    local xmlFile = {}
    jobs:saveToXmlFile(xmlFile)
    jobs:loadFromXMLFile(xmlFile)
    local loaded = jobs:getJob(1, job.id)
    assertTrue(loaded:isOwnField(), "saved")
    assertEquals(loaded.windrowFillTypeName, "GRASS_WINDROW")

    local stream = { values = {}, position = 0 }
    TheContractorJobs.writeJob(stream, loaded)
    assertTrue(TheContractorJobs.readJob(stream):isOwnField(), "streamed")
end)

test("whether a subsoiler counts survives a save and reaches clients, unset told apart from no", function()
    setup()
    local jobs = g_currentMission.TheContractor.Jobs
    local job = makeJob({})
    for _, value in ipairs({ "unset", true, false }) do
        local expected = nil
        if value ~= "unset" then
            expected = value
        end
        job.countsSubsoiling = expected
        local xmlFile = {}
        jobs:saveToXmlFile(xmlFile)
        jobs:loadFromXMLFile(xmlFile)
        job = jobs:getJob(1, job.id)
        assertEquals(job.countsSubsoiling, expected, "saved")
        local stream = { values = {}, position = 0 }
        TheContractorJobs.writeJob(stream, job)
        assertEquals(TheContractorJobs.readJob(stream).countsSubsoiling, expected, "streamed")
    end
end)
