-- Power units (TCEquipmentClass.isPowerUnit): a self-propelled swather (the
-- AGCO Swather Pack's, a "mowers" store item, not a tractor category) whose
-- mower headers hitch onto it. It's the tractor for a mow job whose header
-- hitches to it, and offered in the tractor slot for that job, but never for
-- an implement that doesn't hitch to it.

local function setup()
    local world = stubs.install()
    FruitType = { UNKNOWN = 0 }
    AttacherJoints = {
        getAttacherJointCompatibility = function() return true end,
    }
    Class = Class or function()
        return {}
    end
    world:load("src/business/Job.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/util/TCEquipmentClass.lua")
    world:load("src/business/Allocation.lua")
    g_storeManager = { getItemByXMLFilename = function() return { categoryName = "MOWERS" } end }
    TCEquipmentClass.isTractor = function(vehicle) return vehicle.isTractor == true end
    return world
end

local function addMachine(world, name, inputJointType)
    local vehicle = world:addVehicle({ name = name })
    vehicle.joints = {}
    function vehicle:getAttacherJoints() return self.joints end
    function vehicle:getInputAttacherJoints() return { { jointType = inputJointType } } end
    function vehicle:getOwnerFarmId() return 1 end
    return vehicle
end

local function addSwather(world)
    local swather = addMachine(world, "Swather", "swather")
    swather.spec_motorized = {}
    swather.spec_attacherJoints = {}
    swather.joints = { { jointType = "cutter" }, { jointType = "trailer" } }
    return swather
end

local function addTractor(world)
    local tractor = addMachine(world, "Tractor", "none")
    tractor.spec_motorized = {}
    tractor.spec_attacherJoints = {}
    tractor.isTractor = true
    tractor.joints = { { jointType = "implement" } }
    return tractor
end

local function addHeader(world)
    local header = addMachine(world, "Draper", "cutter")
    header.spec_mower = {}
    return header
end

local function addMower(world)
    local mower = addMachine(world, "Mower", "implement")
    mower.spec_mower = {}
    return mower
end

local function mowDef()
    return TheContractorJobGeneration.JOB_TYPES.mow
end

local function hasKey(list, key)
    for _, value in ipairs(list) do
        if value == key then
            return true
        end
    end
    return false
end

test("a swather is a power unit; a tractor, a harvester or an implement isn't", function()
    local world = setup()
    assertTrue(TCEquipmentClass.isPowerUnit(addSwather(world)), "swather")
    assertTrue(not TCEquipmentClass.isPowerUnit(addTractor(world)), "tractor")
    assertTrue(not TCEquipmentClass.isPowerUnit(addHeader(world)), "header")
    local combine = addSwather(world)
    combine.spec_combine = {}
    assertTrue(not TCEquipmentClass.isPowerUnit(combine), "combine")
end)

test("a swather and its header cover a mow job; the header alone is missing a tractor", function()
    local world = setup()
    local swather, header = addSwather(world), addHeader(world)
    assertEquals(#TCEquipmentClass.getMissingEquipment({ swather, header }, mowDef()), 0)
    assertTrue(hasKey(TCEquipmentClass.getMissingEquipment({ header }, mowDef()), "tractor"), "header alone")
end)

test("a swather isn't the tractor for a mower that doesn't hitch to it", function()
    local world = setup()
    local swather, mower = addSwather(world), addMower(world)
    assertTrue(not TCEquipmentClass.canPullAny(swather, { mower }), "three-point mower")
    assertTrue(hasKey(TCEquipmentClass.getMissingEquipment({ swather, mower }, mowDef()), "tractor"), "missing")
end)

test("the tractor slot offers the swather for its header's job, and tractors as before", function()
    local world = setup()
    local swather, header, tractor = addSwather(world), addHeader(world), addTractor(world)
    local job = { jobType = "mow", getFruitTypeIndex = function() return nil end }
    local allocation = setmetatable({ isVehicleFree = function() return true end },
        { __index = TheContractorAllocation })

    local offered = {}
    for _, vehicle in ipairs(allocation:getEligibleTractors(1, job)) do
        offered[vehicle] = true
    end
    assertTrue(offered[swather], "swather")
    assertTrue(offered[tractor], "tractor")
    assertTrue(not offered[header], "header")

    local withoutJob = {}
    for _, vehicle in ipairs(allocation:getEligibleTractors(1)) do
        withoutJob[vehicle] = true
    end
    assertTrue(not withoutJob[swather], "no job: tractors only")
    assertTrue(withoutJob[tractor], "no job: tractor")
end)

-- shouldListTractors: with nothing free to do the work, the picker still
-- lists the tractors rather than nothing at all (issue 78), unless what's
-- out never needed one.
local function listsTractors(busy, jobType)
    local job = { jobType = jobType or "mow", getFruitTypeIndex = function() return nil end }
    local allocation = setmetatable({ isVehicleFree = function(_, _, vehicle) return not busy[vehicle] end },
        { __index = TheContractorAllocation })
    return allocation:shouldListTractors(1, job)
end

test("tractors are listed with the only mower free, busy or not owned", function()
    local world = setup()
    addTractor(world)
    assertTrue(listsTractors({}), "none owned")
    local mower = addMower(world)
    assertTrue(listsTractors({}), "free")
    assertTrue(listsTractors({ [mower] = true }), "busy")
end)

test("tractors aren't listed for a self-propelled mower, free or busy", function()
    local world = setup()
    addTractor(world)
    local mower = addMower(world)
    mower.spec_motorized = {}
    assertTrue(not listsTractors({}), "free")
    assertTrue(not listsTractors({ [mower] = true }), "busy")
end)

test("tractors aren't listed for a harvest with no harvester, nor a job that needs no equipment", function()
    local world = setup()
    addTractor(world)
    assertTrue(not listsTractors({}, "harvest"), "harvest")
    assertTrue(not listsTractors({}, "strawDelivery"), "straw delivery")
end)
