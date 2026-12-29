-- 275: maize chopped into a farmer's bunker (JOB_TYPES' maizeSilage). When
-- it's offered (the crop's live growth state and its own growth data, never a
-- month of ours), its bunker (all the field gives), the kit (a forage
-- harvester and header, no grain combine), the field's preparation, progress
-- and finish, and the target brought down to what was really chopped. The
-- real Silage, JobGeneration, TCCropPrediction, TCEquipmentClass,
-- TCFieldPreparation and TCJobProgress, with the map's maize as vanilla's.

local WHEAT, MAIZE, GRASS, OAT = 1, 2, 3, 4
local FORAGE, GREEN, RIPE, DEAD, CUT_GREEN, CUT = 5, 6, 7, 8, 9, 10
local TODAY = 100

-- Vanilla's maize: forage-ready at 5 and 6, ripe at 7.
local function newMaize(growth)
    local maize = {
        index = MAIZE, name = "MAIZE", minForageGrowthState = FORAGE, minHarvestingGrowthState = RIPE,
        maxHarvestingGrowthState = RIPE, cutState = CUT, cutStates = { [CUT_GREEN] = true, [CUT] = true },
        harvestTransitions = { [FORAGE] = CUT_GREEN, [GREEN] = CUT_GREEN, [RIPE] = CUT },
        terrainDataPlaneId = 1, startStateChannel = 0, numStateChannels = 4,
        yieldScales = {},
    }
    function maize:getYieldScale(state) return self.yieldScales[state] or 1 end
    function maize:getMinHarvestingGrowthState() return self.minHarvestingGrowthState end
    function maize:getIsHarvestReady(state) return state == RIPE end
    function maize:getIsCatchCrop() return false end
    function maize:getDefaultSowingGroundType() return "SOWN" end
    function maize:getIsCut(state) return self.cutStates[state] ~= nil end
    function maize:getSeasonalGrowthData() return { periods = growth } end
    return maize
end

local function setup()
    local world = stubs.install()
    MathUtil = { haToSqm = function(ha) return ha * 10000 end }
    math.clamp = math.clamp or function(value, low, high) return math.max(low, math.min(high, value)) end
    Environment = { PERIODS_IN_YEAR = 12 }
    GrowthMode = { DAILY = 1, SEASONAL = 2, DISABLED = 3 }
    FruitType = { UNKNOWN = 0, WHEAT = WHEAT, MAIZE = MAIZE, GRASS = GRASS, OAT = OAT }
    BunkerSilo = { STATE_FILL = 0, STATE_CLOSED = 1, STATE_FERMENTED = 2, STATE_DRAIN = 3 }
    FieldGroundType = {}
    FarmlandManager = { NO_OWNER_FARM_ID = 0 }
    TheContractor = { SaveKey = "TheContractor" }
    -- Three days a month: today's the 2nd of month 5, month 6 is days 102-104.
    g_currentMission.environment = {
        currentYear = 1, currentPeriod = 5, currentDayInPeriod = 2, daysPerPeriod = 3, plannedDaysPerPeriod = 3,
        currentMonotonicDay = TODAY, currentHour = 8, dayTime = 0,
    }
    g_currentMission.missionInfo.growthMode = GrowthMode.SEASONAL
    world.wheat = world:addFillType("WHEAT", "Wheat")
    world.maize = world:addFillType("MAIZE", "Maize")
    world.chaff = world:addFillType("CHAFF", "Chaff")
    world.grass = world:addFillType("GRASS_WINDROW", "Grass")

    world:load("src/util/TCCropPrediction.lua")
    world:load("src/business/Job.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/util/TCEquipmentClass.lua")
    world:load("src/business/Allocation.lua")
    world:load("src/business/Silage.lua")
    world:load("src/util/TCFieldPreparation.lua")
    TheContractorJobGeneration.isGrass = function(index) return index == GRASS end
    TheContractorJobGeneration.getGrassWindrows = function(index)
        return index == GRASS and { fresh = world.grass, dry = world.grass } or nil
    end

    -- Month 5 holds it green, 6 ripens it, 7 kills it.
    world.fruits = {
        [MAIZE] = newMaize({
            [5] = { growthMapping = { [FORAGE] = GREEN, [GREEN] = GREEN, [RIPE] = RIPE } },
            [6] = { growthMapping = { [FORAGE] = RIPE, [GREEN] = RIPE, [RIPE] = RIPE } },
            [7] = { growthMapping = { [RIPE] = DEAD } },
        }),
        [OAT] = newMaize({}), [GRASS] = newMaize({}),
    }
    world.fruits[OAT].index, world.fruits[GRASS].index = OAT, GRASS
    world.converter = { [MAIZE] = { fillTypeIndex = world.chaff, conversionFactor = 8 },
        [OAT] = { fillTypeIndex = world.chaff, conversionFactor = 4 } }
    local ownFillTypes = { [WHEAT] = world.wheat, [MAIZE] = world.maize }
    g_currentMission.getFruitPixelsToSqm = function() return 1 end
    g_fruitTypeManager = {
        getFruitTypeByIndex = function(_, index) return world.fruits[index] end,
        getFruitTypeByName = function(_, name)
            return FruitType[name] ~= nil and { index = FruitType[name] } or nil
        end,
        getFillTypeIndexByFruitTypeIndex = function(_, index) return ownFillTypes[index] end,
        getFruitTypeAreaLiters = function(_, index, pixels, windrow)
            return windrow and -1 or pixels * 0.5
        end,
        getConverterDataByName = function(_, name)
            return name == "FORAGEHARVESTER" and world.converter or nil
        end,
    }

    -- Field 12: 1 ha, harvest multiplier 1.5: 10,000 x 1.5 x 0.5 x 8 = 60,000 l.
    world.state = { isValid = true, fruitTypeIndex = MAIZE, growthState = FORAGE,
        getHarvestScaleMultiplier = function() return 1.5 end }
    world.field = {
        getId = function() return 12 end,
        getAreaHa = function() return 1 end,
        getOwner = function() return 0 end,
        getAngle = function() return 0 end,
        getFieldState = function() return world.state end,
    }
    g_fieldManager = { getFieldById = function() return world.field end }

    world.bunker = { state = 0, fillLevel = 0, compactedPercent = 0, acceptedFillTypes = { [world.chaff] = true },
        bunkerSiloArea = { sx = 0, sz = 0, wx = 10, wz = 0, hx = 0, hz = 20,
            inner = { sx = 0, sz = 0, wx = 10, wz = 0, hx = 0, hz = 20 } } }
    world:register(world.bunker)
    TheContractorSilage.getBunkersOn = function()
        return { { placeable = { getUniqueId = function() return "yard" end }, index = 1, bunker = world.bunker } }
    end
    world.capacity = 60000
    TheContractorSilage.getCapacityLiters = function() return world.capacity end
    TheContractorFieldBreakdowns = { getUsableYard = function() return 7 end }
    TheContractorYardBales = { getOpenJobs = function() return {}, {} end }
    TCFieldIds = { isOnFieldsLand = function(_, x) return x == 1 end }

    local tc = g_currentMission.TheContractor
    tc.Farmers = { getPerson = function() return { id = 5 } end, getCustomerIdForField = function() return 5 end }
    tc.Relationships = { refuses = function() return false end }
    tc.Silage = TheContractorSilage.new()
    tc.Jobs = { jobsByFarm = { [1] = {} }, isFieldProtected = function() return false end, missed = {} }
    function tc.Jobs:getAllJobs(farmId)
        local jobs = {}
        for _, job in pairs(self.jobsByFarm[farmId] or {}) do
            table.insert(jobs, job)
        end
        return jobs
    end
    function tc.Jobs:getJob(farmId, jobId) return self.jobsByFarm[farmId][jobId] end
    function tc.Jobs:missJob(job) table.insert(self.missed, job.id) end
    world.jobDef = TheContractorJobGeneration.JOB_TYPES.maizeSilage

    function world:addJob()
        local job = TheContractorJob.new(7, 1, "maizeSilage", 12, 1, 5, 2, 5000)
        job.fruitTypeName = "MAIZE"
        job.silage = tc.Silage:getFieldPlan(world.field, world.jobDef)
        job.state = TheContractorJob.STATE.IN_PROGRESS
        tc.Jobs.jobsByFarm[1][7] = job
        return job
    end
    return world, tc
end

local function rejection(world, jobDef)
    return TheContractorJobGeneration.getFieldRejection(1, world.field, jobDef or world.jobDef)
end

-- When ---------------------------------------------------------------------------------

test("offered at the forage stage alone: not before, not once it's ripe", function()
    local world = setup()
    for state, expected in pairs({ [4] = "notEligible", [RIPE] = "notEligible", [DEAD] = "notEligible",
        [CUT_GREEN] = "notEligible" }) do
        world.state.growthState = state
        assertEquals(rejection(world), expected, "state " .. state)
    end
    for _, state in ipairs({ FORAGE, GREEN }) do
        world.state.growthState = state
        assertEquals(rejection(world), nil, "state " .. state)
    end
end)

test("a crop with no forage stage, or another crop with one, is never offered", function()
    local world = setup()
    world.fruits[MAIZE].minForageGrowthState = 0
    assertEquals(rejection(world), "notEligible", "no forage stage")
    world = setup()
    world.state.fruitTypeIndex = OAT
    assertEquals(rejection(world), "notEligible", "oats")
    world = setup()
    world.converter[MAIZE] = nil
    assertEquals(rejection(world), "notEligible", "nothing chops it")
end)

test("any month will do: the job type has no season of its own", function()
    local world = setup()
    for period = 1, 12 do
        g_currentMission.environment.currentPeriod = period
        assertEquals(rejection(world), nil, "month " .. period)
    end
    assertEquals(world.jobDef.seasonRule, nil)
end)

test("the deadline: held to the crop's own growth, on through ripe until it dies", function()
    local world = setup()
    local generation = setmetatable({}, { __index = TheContractorJobGeneration })
    -- Ripe through month 7 (days 105-107); month 7's end kills it.
    assertEquals(generation:getLastDoableDay(world.field, world.jobDef, TODAY, TODAY + 30), 107)
    -- A map that kills it as this month ends.
    world.fruits[MAIZE] = newMaize({ [5] = { growthMapping = { [FORAGE] = DEAD } } })
    assertEquals(generation:getLastDoableDay(world.field, world.jobDef, TODAY, TODAY + 30), 101)
    -- Growth off: it stays as it is. Daily growth can't be told ahead.
    g_currentMission.missionInfo.growthMode = GrowthMode.DISABLED
    assertEquals(generation:getLastDoableDay(world.field, world.jobDef, TODAY, TODAY + 30), TODAY + 30)
    g_currentMission.missionInfo.growthMode = GrowthMode.DAILY
    assertEquals(generation:getLastDoableDay(world.field, world.jobDef, TODAY, TODAY + 30), TODAY)
end)

-- The bunker ---------------------------------------------------------------------------

test("the plan: the converter's yield, the bunker holding all of it", function()
    local world, tc = setup()
    local plan = tc.Silage:getFieldPlan(world.field, world.jobDef)
    assertEquals(plan.crop, "maize")
    assertEquals(plan.targetLiters, 54000, "90% of 60,000")
    world.capacity = 59999
    assertEquals(rejection(world), "noBunker", "holds the target, not the yield")
    world.capacity = 60000
    world.bunker.acceptedFillTypes = { [world.grass] = true }
    assertEquals(rejection(world), "noBunker", "takes no chaff")
end)

test("a maize field never gets the grass job, nor grass the maize one", function()
    local world, tc = setup()
    local grassDef = TheContractorJobGeneration.JOB_TYPES.silage
    assertEquals(tc.Silage:getFieldPlan(world.field, grassDef), nil)
    assertEquals(TheContractorSilage.getCropKey(GRASS, grassDef), "grass")
    assertEquals(TheContractorSilage.getCropKey(GRASS, world.jobDef), nil)
end)

-- The kit ------------------------------------------------------------------------------

local function harvester(fillType, isTrailed)
    return {
        spec_combine = { fillUnitIndex = 1 },
        spec_motorized = not isTrailed and {} or nil,
        getFillUnitSupportsFillType = function(_, _, index) return index == fillType end,
        getIsCutterCompatible = function(_, outputs) return outputs[fillType] ~= nil end,
        getAttacherJoints = function() return { { jointType = 1 } } end,
    }
end

local function header(world, isForage)
    local output = isForage and world.chaff or world.maize
    return {
        spec_cutter = { fruitTypeIndices = { MAIZE }, allowsForageGrowthState = isForage,
            fruitTypeConverters = isForage and { [MAIZE] = { fillTypeIndex = world.chaff } } or {},
            outputFillTypes = { [output] = true } },
        getInputAttacherJoints = function() return { { jointType = 1 } } end,
    }
end

test("the kit: a forage harvester and its header; a grain combine and corn header for the harvest", function()
    local world = setup()
    AttacherJoints = { getAttacherJointCompatibility = function() return true end }
    local forage, grain = { harvester(world.chaff), header(world, true) }, { harvester(world.maize), header(world) }
    local harvestDef = TheContractorJobGeneration.JOB_TYPES.harvest
    local function missing(vehicles, jobDef)
        return table.concat(TCEquipmentClass.getMissingEquipment(vehicles, jobDef, MAIZE), ",")
    end
    assertEquals(missing(forage, world.jobDef), "")
    assertEquals(missing(grain, world.jobDef), "cutter,harvester")
    assertEquals(missing(forage, harvestDef), "cutter,harvester")
    assertEquals(missing(grain, harvestDef), "")
    assertEquals(missing({ harvester(world.chaff, true), header(world, true) }, world.jobDef), "tractor", "trailed")
    assertEquals(TCEquipmentClass.getJobRole(forage[1], world.jobDef, MAIZE), "harvester")
    assertEquals(TCEquipmentClass.getJobRole(forage[2], world.jobDef, MAIZE), "header")
    assertEquals(TCEquipmentClass.getJobRole(grain[1], world.jobDef, MAIZE), nil)
    -- A header that converts but can't cut the green stage.
    forage[2].spec_cutter.allowsForageGrowthState = false
    assertEquals(missing(forage, world.jobDef), "cutter")
end)

test("the farm's fields it could do go by the crop on them", function()
    local world = setup()
    AttacherJoints = { getAttacherJointCompatibility = function() return true end }
    local fields = TheContractorJobGeneration.getFulfillableFields({ harvester(world.chaff), header(world, true) },
        world.jobDef, { world.field })
    assertEquals(#fields, 1)
    fields = TheContractorJobGeneration.getFulfillableFields({ harvester(world.maize), header(world) },
        world.jobDef, { world.field })
    assertEquals(#fields, 0)
end)

-- The field ----------------------------------------------------------------------------

local function captureTasks()
    local tasks = {}
    FieldUpdateTask = { new = function()
        local values = {}
        table.insert(tasks, values)
        return setmetatable({ addFilter = function() end }, { __index = function(_, method)
            return function(_, ...) values[method] = { ... } end
        end })
    end }
    g_fieldManager.addFieldUpdateTask = function() end
    TCPrecisionFarming = { updateFieldState = function() end }
    return tasks
end

test("the field: stood green even once it's ripened, left as a green cut's stubble, spilt chaff cleared", function()
    local world = setup()
    local job = world:addJob()
    local tasks = captureTasks()
    world.state.growthState = RIPE
    assertTrue(TCFieldPreparation.prepareFieldForJob(job))
    assertEquals(tasks[1].setFruit[1], MAIZE)
    assertEquals(tasks[1].setFruit[2], FORAGE)

    -- One that gives more a stage on stands there.
    world.fruits[MAIZE].yieldScales[FORAGE] = 0.5
    assertEquals(TheContractorJobGeneration.getForageGrowthState(world.fruits[MAIZE]), GREEN)
    world.fruits[MAIZE].yieldScales[FORAGE] = nil

    assertEquals(TCFieldPreparation.getJobWindrowFillType(job), world.chaff)
    local cleared
    g_densityMapHeightManager = { getDensityMapHeightTypeByFillTypeIndex = function(_, index)
        cleared = index
        return nil
    end }
    tasks = captureTasks()
    assertTrue(TCFieldPreparation.finishField(job))
    assertEquals(tasks[1].setFruit[2], CUT_GREEN)
    assertEquals(cleared, world.chaff)
    g_densityMapHeightManager = nil
end)

-- What was really chopped ----------------------------------------------------------------

local function combine(x)
    return { rootNode = { x = x or 1 }, getOwnerFarmId = function() return 1 end }
end

test("chopped less than expected: the target comes down once the field's done, never up", function()
    local world, tc = setup()
    getWorldTranslation = function(node) return node.x, 0, 0 end
    local sent = {}
    g_server = { broadcastEvent = function(_, event) table.insert(sent, event) end }
    TCSilageTargetEvent = { new = function(farmId, jobId, target) return { farmId, jobId, target } end }
    local job = world:addJob()
    TheContractorSilage.onChopped(combine(), 40000, world.chaff)
    TheContractorSilage.onChopped(combine(2), 9999, world.chaff)
    TheContractorSilage.onChopped(combine(), 9999, world.grass)
    assertEquals(job.silage.choppedLiters, 40000, "only its chaff, off its field")

    TheContractorSilage.getCompletion(job, 0.9)
    tc.Silage:update(TheContractorSilage.CHECK_INTERVAL_MS)
    assertEquals(job.silage.targetLiters, 54000, "still chopping")

    -- Blanketed with all there was: enough, not short.
    TheContractorSilage.getCompletion(job, 1)
    world.bunker.fillLevel, world.bunker.state = 38000, BunkerSilo.STATE_CLOSED
    tc.Silage:update(TheContractorSilage.CHECK_INTERVAL_MS)
    assertEquals(job.silage.targetLiters, 36000)
    assertEquals(#tc.Jobs.missed, 0)
    assertEquals(TheContractorSilage.getCompletion(job, 1), 1)
    assertEquals(#sent, 1)
    assertEquals(sent[1][3], 36000)

    TheContractorSilage.onChopped(combine(), 90000, world.chaff)
    tc.Silage:update(TheContractorSilage.CHECK_INTERVAL_MS)
    assertEquals(job.silage.targetLiters, 36000, "never up")
    g_server = nil
end)

test("what's been chopped is saved, and a grass job counts none", function()
    local world = setup()
    local job = world:addJob()
    job.silage.choppedLiters = 1234
    local xmlFile = {}
    TheContractorSilage.saveToXML(xmlFile, "job", job.silage)
    local loaded = TheContractorSilage.loadFromXML(xmlFile, "job")
    assertEquals(loaded.crop, "maize")
    assertEquals(loaded.choppedLiters, 1234)
    job.silage.choppedLiters = nil
    xmlFile = {}
    TheContractorSilage.saveToXML(xmlFile, "job", job.silage)
    assertEquals(TheContractorSilage.loadFromXML(xmlFile, "job").choppedLiters, nil)
    TheContractorSilage.onChopped(combine(), 500, world.chaff)
    assertEquals(job.silage.choppedLiters, nil)
end)

test("the new target through its event", function()
    local world = setup()
    local job = world:addJob()
    Event = { new = function(mt) return setmetatable({}, mt) end }
    Class = function(class) return { __index = class } end
    InitEventClass = function() end
    dofile("src/events/TCSilageTargetEvent.lua")
    local stream = world:newStream()
    TCSilageTargetEvent.new(1, 7, 36000):writeStream(stream)
    TCSilageTargetEvent.emptyNew():readStream(stream)
    assertEquals(job.silage.targetLiters, 36000)
end)
