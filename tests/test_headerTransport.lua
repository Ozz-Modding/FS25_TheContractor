-- A header with its own road wheels (Legacy Premium Cutter Pack) has two
-- input joints: its cutter joint, and a trailer joint (allowsLowering
-- false) for being towed behind its combine. The rigging puts it on the
-- combine's front cutter joint, never on the rear hitch (which rear-first
-- scoring would otherwise pick), and a header left towed behind its
-- combine is moved onto the cutter joint.

local function setup()
    local world = stubs.install()
    TheContractorNegotiation = { rollInitialEagerness = function() return 1 end }
    FruitType = { UNKNOWN = 0, WHEAT = 2 }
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
    return world
end

local function addMachine(world, name, inputJoints)
    local vehicle = world:addVehicle({ name = name })
    vehicle.rootNode = { x = 0, y = 0, z = 0, ry = 0 }
    vehicle.attached = {}
    vehicle.joints = {}
    function vehicle:getAttachedImplements() return self.attached end
    function vehicle:getAttacherVehicle() return self.attacher end
    function vehicle:getAttacherJoints() return self.joints end
    function vehicle:getInputAttacherJoints() return inputJoints end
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

local CUTTER, HITCH = 1, 2
local function addCombine(world)
    local combine = addMachine(world, "Combine", {})
    combine.spec_motorized = {}
    combine.spec_attacherJoints = {}
    combine.joints = {
        [CUTTER] = { jointType = "cutter", attacherJointDirection = 1 },
        [HITCH] = { jointType = "trailer", attacherJointDirection = -1 },
    }
    return combine
end

local CUTTER_INPUT, TOW_INPUT = 1, 2
local function addHeader(world)
    local header = addMachine(world, "Header", {
        [CUTTER_INPUT] = { jointType = "cutter", allowsLowering = true, allowAI = true },
        [TOW_INPUT] = { jointType = "trailer", allowsLowering = false, allowAI = true },
    })
    header.spec_attachable = {}
    function header:getAINeedsLowering() return true end
    return header
end

local function jobWith(...)
    local ids = {}
    for _, vehicle in ipairs({ ... }) do
        table.insert(ids, vehicle.id)
    end
    return { id = 1, farmId = 1, jobType = "harvest", assignedEquipmentIds = ids }
end

test("a header with a tow hitch goes on the combine's cutter joint, not its rear hitch", function()
    local world = setup()
    local combine, header = addCombine(world), addHeader(world)

    local plans, operating = TCJobSiteSetup.planHitches(jobWith(combine, header))

    assertEquals(operating, combine)
    assertEquals(#plans, 1)
    assertEquals(plans[1].attacher, combine)
    assertEquals(plans[1].jointIndex, CUTTER)
    assertEquals(plans[1].inputIndex, CUTTER_INPUT)
end)

test("a header towed behind its combine is moved onto the cutter joint", function()
    local world = setup()
    local combine, header = addCombine(world), addHeader(world)
    table.insert(combine.attached, { object = header, jointDescIndex = HITCH })
    header.attacher = combine
    header.spec_attachable.inputAttacherJointDescIndex = TOW_INPUT

    local plans = TCJobSiteSetup.planHitches(jobWith(combine, header))

    assertEquals(#plans, 1)
    assertEquals(plans[1].implement, header)
    assertEquals(plans[1].jointIndex, CUTTER)
    assertEquals(plans[1].inputIndex, CUTTER_INPUT)
end)

test("a header already on its cutter joint is left there", function()
    local world = setup()
    local combine, header = addCombine(world), addHeader(world)
    table.insert(combine.attached, { object = header, jointDescIndex = CUTTER })
    header.attacher = combine
    header.spec_attachable.inputAttacherJointDescIndex = CUTTER_INPUT

    local plans = TCJobSiteSetup.planHitches(jobWith(combine, header))

    assertEquals(#plans, 0)
end)

test("an implement whose only input can't lower still hitches by it", function()
    local world = setup()
    local combine = addCombine(world)
    local trailed = addMachine(world, "Trailed", {
        { jointType = "trailer", allowsLowering = false, allowAI = true },
    })
    function trailed:getAINeedsLowering() return true end

    local plans = TCJobSiteSetup.planHitches(jobWith(combine, trailed))

    assertEquals(#plans, 1)
    assertEquals(plans[1].jointIndex, HITCH)
end)
