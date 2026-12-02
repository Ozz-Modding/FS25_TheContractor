-- Carriers (TCEquipmentClass.canCarry): a seeder that only mounts on a
-- power harrow (Amazone's Centaya on its KG, Pöttinger's Aerosem on its
-- Fox) goes out with the harrow. The harrow's offered for a sow job, a
-- seeder with no harrow to go on is missing one, and the rigging puts the
-- seeder on the harrow, never on the tractor's free linkage.

local WHEAT = 2

local function setup()
    local world = stubs.install()
    TheContractorNegotiation = { rollInitialEagerness = function() return 1 end }
    FruitType = { UNKNOWN = 0, WHEAT = WHEAT }
    AttacherJoints = {
        getAttacherJointCompatibility = function() return true end,
    }
    TCDispatchFailedEvent = {}
    Class = Class or function()
        return {}
    end
    world:load("src/business/Job.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/util/TCEquipmentClass.lua")
    world:load("src/util/TCBallast.lua")
    world:load("src/util/TCEquipmentVisibility.lua")
    TheContractorDrivers = { getModEnv = function() return nil end }
    world:load("src/util/TCManualAttach.lua")
    world:load("src/util/TCAttachImplementsManually.lua")
    world:load("src/util/TCJobSiteSetup.lua")
    world:load("src/business/Allocation.lua")
    g_storeManager = { getItemByXMLFilename = function() return { categoryName = "" } end }
    TCEquipmentClass.isTractor = function(vehicle) return vehicle.isTractor == true end
    return world
end

local function addMachine(world, name, inputJointType, fillUnits)
    local vehicle = world:addVehicle({ name = name, fillUnits = fillUnits })
    vehicle.rootNode = { x = 0, y = 0, z = 0, ry = 0 }
    vehicle.attached = {}
    vehicle.joints = {}
    function vehicle:getAttachedImplements() return self.attached end
    function vehicle:getAttacherVehicle() return self.attacher end
    function vehicle:getAttacherJoints() return self.joints end
    function vehicle:getInputAttacherJoints() return { { jointType = inputJointType } } end
    function vehicle:getIsAttachedTo(other) return self.attacher == other end
    function vehicle:getImplementByJointDescIndex(index)
        for _, implement in ipairs(self.attached) do
            if implement.jointDescIndex == index then
                return implement
            end
        end
        return nil
    end
    return vehicle
end

local function hitch(attacher, object, jointIndex)
    table.insert(attacher.attached, { object = object, jointDescIndex = jointIndex })
    object.attacher = attacher
end

local REAR, FRONT = 1, 2
local function addTractor(world)
    local tractor = addMachine(world, "Tractor", "none")
    tractor.spec_motorized = {}
    tractor.spec_attacherJoints = {}
    tractor.isTractor = true
    tractor.joints = {
        [REAR] = { jointType = "implement", attacherJointDirection = -1 },
        [FRONT] = { jointType = "implement", attacherJointDirection = 1 },
    }
    return tractor
end

-- The harrow's top joint takes `seederJointType`.
local function addHarrow(world, seederJointType)
    local harrow = addMachine(world, "Power harrow", "implement")
    harrow.spec_cultivator = {}
    harrow.spec_attacherJoints = {}
    harrow.joints = { { jointType = seederJointType or "seederMount", attacherJointDirection = -1 } }
    return harrow
end

local function addSeeder(world, inputJointType)
    local seeder = addMachine(world, "Seeder", inputJointType or "seederMount",
        { { capacity = 1000, supported = { 99 } } })
    seeder.spec_sowingMachine = { seeds = { WHEAT }, fillUnitIndex = 1 }
    return seeder
end

local function sowDef()
    return TheContractorJobGeneration.JOB_TYPES.sow
end

local function jobWith(...)
    local ids = {}
    for _, vehicle in ipairs({ ... }) do
        table.insert(ids, vehicle.id)
    end
    return { id = 1, farmId = 1, jobType = "sow", assignedEquipmentIds = ids }
end

test("a seeder that only mounts on a harrow is missing its harrow, and complete with it", function()
    local world = setup()
    local tractor, seeder, harrow = addTractor(world), addSeeder(world), addHarrow(world)

    local missing = TCEquipmentClass.getMissingEquipment({ tractor, seeder }, sowDef(), WHEAT)
    assertEquals(#missing, 1)
    assertEquals(missing[1], "carrier")
    assertEquals(#TCEquipmentClass.getMissingEquipment({ tractor, seeder, harrow }, sowDef(), WHEAT), 0)
end)

test("a seeder that fits the tractor, or a tractor whose joints can't be read, needs no carrier", function()
    local world = setup()
    local tractor = addTractor(world)
    assertEquals(#TCEquipmentClass.getMissingEquipment({ tractor, addSeeder(world, "implement") }, sowDef(), WHEAT),
        0, "three-point seeder")
    local unknownTractor = { isTractor = true }
    assertEquals(#TCEquipmentClass.getMissingEquipment({ unknownTractor, addSeeder(world) }, sowDef(), WHEAT), 0,
        "no joints to read")
end)

test("a harrow the seeder doesn't fit doesn't count as its carrier", function()
    local world = setup()
    local tractor, seeder = addTractor(world), addSeeder(world)
    local otherHarrow = addHarrow(world, "somethingElse")
    assertTrue(not TCEquipmentClass.canCarry(otherHarrow, seeder), "wrong joint")
    assertTrue(not TCEquipmentClass.canCarry(tractor, seeder), "a tractor's never a carrier")
    assertTrue(not TCEquipmentClass.canCarry(seeder, seeder), "not itself")
    local missing = TCEquipmentClass.getMissingEquipment({ tractor, seeder, otherHarrow }, sowDef(), WHEAT)
    assertEquals(missing[1], "carrier")
end)

test("the harrow is offered for a sow job as a carrier, only while the seeder's listed", function()
    local world = setup()
    local tractor, seeder, harrow = addTractor(world), addSeeder(world), addHarrow(world)
    addHarrow(world, "somethingElse")
    local job = { jobType = "sow", getFruitTypeIndex = function() return WHEAT end }
    local free = { [seeder] = true, [harrow] = true, [tractor] = true }
    local allocation = { isVehicleFree = function(_, _, vehicle) return free[vehicle] == true end }

    local function roles()
        local result = {}
        for _, entry in ipairs(TheContractorAllocation.getEligibleImplements(allocation, 1, job)) do
            result[entry.vehicle] = entry.role
        end
        return result
    end

    local listed = roles()
    assertEquals(listed[seeder], "implement")
    assertEquals(listed[harrow], "carrier")
    assertEquals(listed[tractor], nil)
    local count = 0
    for _ in pairs(listed) do
        count = count + 1
    end
    assertEquals(count, 2, "the harrow the seeder doesn't fit isn't listed")

    free[seeder] = nil
    assertEquals(roles()[harrow], nil, "seeder busy: no carrier")
    free[seeder], free[harrow] = true, nil
    assertEquals(roles()[harrow], nil, "harrow busy")
end)

test("the harrow goes on the tractor and the seeder on the harrow", function()
    local world = setup()
    local tractor, seeder, harrow = addTractor(world), addSeeder(world), addHarrow(world)

    -- Listed before the harrow, so it would be planned first.
    local plans = TCJobSiteSetup.planHitches(jobWith(tractor, seeder, harrow))

    assertEquals(#plans, 2)
    assertEquals(plans[1].implement, harrow)
    assertEquals(plans[1].attacher, tractor)
    assertEquals(plans[1].jointIndex, REAR)
    assertEquals(plans[2].implement, seeder)
    assertEquals(plans[2].attacher, harrow)
end)

test("a seeder that would also fit the tractor's linkage still goes on its harrow", function()
    local world = setup()
    local tractor = addTractor(world)
    local seeder, harrow = addSeeder(world, "implement"), addHarrow(world, "implement")

    local plans = TCJobSiteSetup.planHitches(jobWith(tractor, seeder, harrow))

    assertEquals(#plans, 2)
    assertEquals(plans[1].implement, harrow)
    assertEquals(plans[1].jointIndex, REAR)
    assertEquals(plans[2].implement, seeder)
    assertEquals(plans[2].attacher, harrow)
end)

test("rigged already (resumed after a load), the seeder is planned back onto its harrow", function()
    local world = setup()
    local tractor, seeder, harrow = addTractor(world), addSeeder(world), addHarrow(world)
    hitch(tractor, harrow, REAR)
    hitch(harrow, seeder, 1)

    local plans = TCJobSiteSetup.planHitches(jobWith(tractor, harrow, seeder))

    assertEquals(#plans, 1, "the harrow's left where it is")
    assertEquals(plans[1].implement, seeder)
    assertEquals(plans[1].attacher, harrow)
    assertEquals(plans[1].occupant, nil)
end)

test("at dispatch the seeder on a job's harrow isn't left in the yard", function()
    local world = setup()
    local tractor, seeder, harrow = addTractor(world), addSeeder(world), addHarrow(world)
    hitch(harrow, seeder, 1)
    assertEquals(#TCJobSiteSetup.detachForeignImplements(jobWith(tractor, harrow, seeder)), 0)
end)

-- Reported: every implement on the farm was offered for a fertilize job.
-- A trailed sprayer hitches to the rear tow hitch of most machines, and
-- each of those was listed as its carrier. It goes on the tractor itself,
-- so nothing carries it.
test("an implement that goes on a tractor itself has no carriers offered", function()
    local world = setup()
    local tractor = addTractor(world)
    tractor.joints[3] = { jointType = "trailer", attacherJointDirection = -1 }
    local sprayer = addMachine(world, "Sprayer", "trailer", { { capacity = 1000, supported = { 1 } } })
    sprayer.spec_sprayer = { fillUnitIndex = 1 }
    sprayer.spec_attacherJoints = {}
    local trailer = addMachine(world, "Trailer", "trailer")
    trailer.spec_attacherJoints = {}
    trailer.joints = { { jointType = "trailer", attacherJointDirection = -1 } }
    assertTrue(TCEquipmentClass.canCarry(trailer, sprayer), "it would hitch to the trailer")

    TCJobSupplies = { getProductFillTypes = function() return { 1 } end }
    local job = { jobType = "fertilize", getFruitTypeIndex = function() return nil end }
    local allocation = { isVehicleFree = function() return true end }
    local listed = {}
    for _, entry in ipairs(TheContractorAllocation.getEligibleImplements(allocation, 1, job)) do
        listed[entry.vehicle] = entry.role
    end
    assertEquals(listed[sprayer], "implement")
    assertEquals(listed[trailer], nil)
end)

test("a seeder that also fits the tractor still has its harrow offered", function()
    local world = setup()
    addTractor(world)
    local seeder, harrow = addSeeder(world, "implement"), addHarrow(world, "implement")
    local job = { jobType = "sow", getFruitTypeIndex = function() return WHEAT end }
    local allocation = { isVehicleFree = function() return true end }
    local listed = {}
    for _, entry in ipairs(TheContractorAllocation.getEligibleImplements(allocation, 1, job)) do
        listed[entry.vehicle] = entry.role
    end
    assertEquals(listed[seeder], "implement")
    assertEquals(listed[harrow], "carrier")
end)
