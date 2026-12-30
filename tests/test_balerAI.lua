-- TCBalerAI (280): the markers a baler gets, and the course that follows a
-- job's rows.

local fakes = dofile("tests/fakes.lua")

local function setup()
    local world = stubs.install()
    world:load("src/util/TCBalerAI.lua")

    local positions, nextNode = {}, 100
    world.positions = positions
    _G.createTransformGroup = function()
        nextNode = nextNode + 1
        return nextNode
    end
    _G.link = function() end
    _G.setTranslation = function(node, x, y, z) positions[node] = { x, y, z } end
    _G.localToLocal = function(node) return unpack(positions[node]) end
    _G.getWorldTranslation = function() return 5, 0, 5 end
    _G.WorkAreaType = { BALER = 1 }
    _G.g_densityMapHeightManager = {
        getDensityMapHeightTypeByFillTypeIndex = function(_, index) return index ~= 99 and {} or nil end,
    }
    _G.FieldCourseSettings = { generate = function() return { implementWidth = 2, numHeadlands = 5 } end }
    _G.TCFieldPreparation = {
        getWindrowLayout = function(areaHa) return { implementWidth = areaHa > 6 and 12 or 9, numHeadlands = 2 } end,
        layRows = function(_, fruitTypeIndex, fillTypeIndex, width, headlands, onDone)
            world.laid = { fruitTypeIndex = fruitTypeIndex, fillTypeIndex = fillTypeIndex, width = width,
                headlands = headlands, onDone = onDone }
        end,
    }
    fakes.installContractor(world)
    local jobs = g_currentMission.TheContractor.Jobs
    jobs.hasLiveJob = function() return world.hasJob == true end
    jobs.isFieldProtected = function() return world.hasJob == true end
    world.field = { getId = function() return 7 end, getAreaHa = function() return 8 end }
    _G.g_farmlandManager = { getFarmlandIdAtWorldPosition = function() return 7 end }
    _G.TCFieldIds = {
        getFields = function() return { world.field } end,
        isOnFieldsLand = function(field) return field ~= nil end,
        getName = tostring,
    }

    positions[4], positions[5], positions[6] = { 1, 0, -1 }, { 1, 0, -2 }, { 1, 0, 3 }
    positions[1], positions[2], positions[3] = { -1, 0.2, 2 }, { 1, 0.4, 2 }, { -1, 0.3, 1.5 }
    local baler = {
        rootNode = 50,
        spec_baler = { pickupFillTypes = { [11] = 0, [99] = 0 } },
        spec_aiImplement = {},
        requirements = {},
        offsets = 0,
        getWheels = function()
            return {
                { repr = 4, physics = { radius = 0.6 } },
                { repr = 5, physics = { radius = 0.6 } },
                { repr = 6, physics = { radius = 0.2 } },
            }
        end,
        getName = function() return "Baler" end,
        getTypedWorkAreas = function() return { { start = 1, width = 2, height = 3 } } end,
        getCanImplementBeUsedForAI = function(self) return self.spec_aiImplement.leftMarker ~= nil end,
        calcAIMarkerAttacherJointOffset = function(self) self.offsets = self.offsets + 1 end,
        addAIDensityHeightTypeRequirement = function(self, index) table.insert(self.requirements, index) end,
    }
    local root = {
        rootNode = 60,
        getIsAIActive = function(self) return self.isAIActive == true end,
        updateAIFieldWorkerImplementData = function(self) self.updated = true end,
        setAIModeFieldCourseSettings = function(self, settings) self.settings = settings end,
        getAIModeFieldCourseSettings = function(self) return self.settings end,
        getOwnerFarmId = function() return 1 end,
    }
    root.childVehicles = { root, baler }
    return world, root, baler
end

test("the markers go at the pickup's corners, left on the vehicle's left", function()
    local world, root, baler = setup()
    TCBalerAI.setUp(root)
    local spec = baler.spec_aiImplement
    assertEquals(world.positions[spec.leftMarker][1], 1)
    assertEquals(world.positions[spec.rightMarker][1], -1)
    assertEquals(world.positions[spec.leftMarker][3], 2)
    assertEquals(world.positions[spec.backMarker][1], 0)
    assertEquals(world.positions[spec.backMarker][3], 1.5)
end)

test("a flat work area still has a back behind its front", function()
    setup()
    local left, _, back = TCBalerAI.getMarkerPositions({ { -1, 0, 2 }, { 1, 0, 2 }, { 1, 0, 2 } })
    assertTrue(back[3] < left[3])
end)

test("the course is the one the field's windrows are laid on", function()
    local _, root, baler = setup()
    TCBalerAI.setUp(root)
    assertTrue(root.updated)
    assertEquals(root.settings.implementWidth, 12)
    assertEquals(root.settings.numHeadlands, 2)
    assertEquals(baler.spec_aiImplement.aiMarkerWidth, 12)
end)

test("a width and headlands given win, with no field needed", function()
    local world, root = setup()
    world.field = nil
    TCBalerAI.setUp(root)
    assertEquals(root.settings, nil, "off a field with nothing given")
    TCBalerAI.setUp(root, 6.5, 3)
    assertEquals(root.settings.implementWidth, 6.5)
    assertEquals(root.settings.numHeadlands, 3)
end)

test("it looks for what it picks up that can lie on the ground, once however often it's run", function()
    local _, root, baler = setup()
    TCBalerAI.setUp(root)
    TCBalerAI.setUp(root, 6, 1)
    assertEquals(#baler.requirements, 1)
    assertEquals(baler.requirements[1], 11)
    assertEquals(baler.offsets, 1)
    assertEquals(root.settings.implementWidth, 6)
end)

test("a baler with markers of its own, or one at work, is left alone", function()
    local _, root, baler = setup()
    root.isAIActive = true
    TCBalerAI.setUp(root)
    assertEquals(baler.spec_aiImplement.leftMarker, nil)
    root.isAIActive = false
    baler.spec_aiImplement.leftMarker = 77
    TCBalerAI.setUp(root)
    assertEquals(baler.spec_aiImplement.leftMarker, 77)
    assertEquals(root.settings, nil)
end)

test("a towed baler never turns in reverse, and backs up straight from its axle", function()
    local world, root, baler = setup()
    TCBalerAI.setUp(root)
    local spec = baler.spec_aiImplement
    assertEquals(spec.allowTurnBackward, false)
    assertEquals(world.positions[spec.toolReverserDirectionNode][3], -1.5, "not the pickup's wheel")
end)

test("forward has no backing up, and can be swapped on a baler set up already", function()
    local _, root, baler = setup()
    local spec = baler.spec_aiImplement
    TCBalerAI.setUp(root, nil, nil, "forward")
    assertEquals(spec.allowTurnBackward, false)
    assertEquals(spec.toolReverserDirectionNode, nil)
    TCBalerAI.setUp(root)
    assertTrue(spec.toolReverserDirectionNode ~= nil)
end)

test("a baler that drives itself turns as it likes", function()
    local _, _, baler = setup()
    baler.spec_motorized = {}
    TCBalerAI.setTurns(baler)
    assertEquals(baler.spec_aiImplement.allowTurnBackward, nil)
end)

-- prepRows ------------------------------------------------------------------------

local function setupRows()
    local world, root = setup()
    _G.g_fruitTypeManager = { getFruitTypeIndexByName = function(_, name) return name end }
    _G.g_fillTypeManager = { getFillTypeIndexByName = function(_, name) return name end }
    return world, root
end

test("the rows laid are what the baler's course then follows", function()
    local world, root = setupRows()
    TCBalerAI.prepareRows(5, 5, 7, 3, "hay")
    assertEquals(world.laid.fillTypeIndex, "DRYGRASS_WINDROW")
    assertEquals(world.laid.width, 7)
    world.laid.onDone(1000)
    TCBalerAI.setUp(root)
    assertEquals(root.settings.implementWidth, 7)
    assertEquals(root.settings.numHeadlands, 3)
end)

test("a job on the field since has rows of its own, and rows that didn't fit count for nothing", function()
    local world, root = setupRows()
    TCBalerAI.prepareRows(5, 5, 7, 3, "grass")
    world.laid.onDone(1000)
    world.hasJob = true
    TCBalerAI.setUp(root)
    assertEquals(root.settings.implementWidth, 12)
    world.hasJob = false
    TCBalerAI.prepareRows(5, 5, 8, 3, "grass")
    world.laid.onDone(0)
    TCBalerAI.setUp(root)
    assertEquals(root.settings.implementWidth, 12)
end)

test("a field with a job is left alone, and so is one still being laid", function()
    local world = setupRows()
    world.hasJob = true
    TCBalerAI.prepareRows(5, 5, 12, 2, "grass")
    assertEquals(world.laid, nil)
    world.hasJob = false
    TCBalerAI.prepareRows(5, 5, 12, 2, "grass")
    local first = world.laid
    TCBalerAI.prepareRows(5, 5, 9, 2, "grass")
    assertEquals(world.laid, first)
end)

-- Folding ------------------------------------------------------------------------

local function addFold(baler, allowUnfoldingByAI)
    local events = {}
    baler.spec_foldable = {
        hasFoldingParts = true,
        allowUnfoldingByAI = allowUnfoldingByAI,
        controlledActionFold = {
            addAIEventListener = function(_, source, name, direction)
                assertEquals(source, baler)
                assertEquals(direction, 1)
                events[name] = (events[name] or 0) + 1
            end,
        },
    }
    return events
end

test("a baler the AI may not unfold is unfolded as it gets ready, hooked up once however often it's hitched", function()
    local _, _, baler = setup()
    local events = addFold(baler, false)
    TCBalerAI.addMarkers(baler)
    TCBalerAI.onFoldableRootChanged(baler)
    TCBalerAI.onFoldableRootChanged(baler)
    assertEquals(events.onAIImplementPrepareForWork, 1)
    assertEquals(events.onAIFieldWorkerPrepareForWork, 1)
end)

test("one the AI unfolds already, or with markers of its own, is left to it", function()
    local _, _, baler = setup()
    local events = addFold(baler, true)
    TCBalerAI.addMarkers(baler)
    TCBalerAI.onFoldableRootChanged(baler)
    assertEquals(next(events), nil)

    _, _, baler = setup()
    events = addFold(baler, false)
    baler.spec_aiImplement.leftMarker = 77
    TCBalerAI.addMarkers(baler)
    TCBalerAI.onFoldableRootChanged(baler)
    assertEquals(next(events), nil)
end)

-- Loading and jobs -----------------------------------------------------------------

test("a baler gets its markers and a width as it loads", function()
    local _, _, baler = setup()
    baler.spec_workArea = {}
    TCBalerAI.onBalerLoaded(baler)
    assertTrue(baler.spec_aiImplement.leftMarker ~= nil)
    assertEquals(baler.spec_aiImplement.aiMarkerWidth, TCBalerAI.DEFAULT_WIDTH)
    assertEquals(baler.spec_aiImplement.allowTurnBackward, false)
end)

test("one that picks up nothing lying in rows is left as it is", function()
    local _, _, baler = setup()
    baler.spec_workArea = {}
    baler.spec_baler.pickupFillTypes = { [99] = 0 }
    TCBalerAI.onBalerLoaded(baler)
    assertEquals(baler.spec_aiImplement.leftMarker, nil)
end)

local function setupJob(def)
    local world, root = setup()
    world:load("src/business/Job.lua")
    world:load("src/business/JobGeneration.lua")
    _G.g_fieldManager = { getFieldById = function() return world.field end }
    local job = { fieldId = 7, jobType = "bale", ownField = false, state = TheContractorJob.STATE.IN_PROGRESS }
    for key, value in pairs(def or {}) do
        job[key] = value
    end
    g_currentMission.TheContractor.Jobs.getAllJobs = function() return { job } end
    return world, root, job
end

test("a worker's baler drives along the rows its job was laid in", function()
    local _, root, job = setupJob()
    assertTrue(TCBalerAI.matchJob(job, root))
    assertEquals(root.settings.implementWidth, 12)
    assertEquals(root.settings.numHeadlands, 2)
end)

test("not on another job, nor on rows the player made", function()
    for _, def in ipairs({ { jobType = "mow" }, { ownField = true }, { customerFarmId = 2 } }) do
        local _, root, job = setupJob(def)
        assertEquals(TCBalerAI.matchJob(job, root), false)
        assertEquals(root.settings, nil)
    end
end)

test("the player's own helper gets their job's rows, but never over a course they've set", function()
    local world, root = setupJob()
    TCBalerAI.matchVehicle(root)
    assertEquals(root.settings.implementWidth, 12)
    -- Ours goes stale on the next field; theirs is theirs.
    world.field.getAreaHa = function() return 3 end
    TCBalerAI.matchVehicle(root)
    assertEquals(root.settings.implementWidth, 9)
    local theirs = { implementWidth = 4 }
    root.settings = theirs
    TCBalerAI.matchVehicle(root)
    assertEquals(root.settings, theirs)
end)

test("a job that isn't under way has no say", function()
    local _, root, job = setupJob()
    job.state = TheContractorJob.STATE.COMPLETED
    TCBalerAI.matchVehicle(root)
    assertEquals(root.settings, nil)
end)
