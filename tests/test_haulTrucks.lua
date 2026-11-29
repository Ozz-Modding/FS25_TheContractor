-- Haul trucks: a truck with its own bed that takes the crop (the base
-- game's International CV, the Lizard Dragon) is a whole haulage rig for a
-- harvest and haul job's hauler, so no tractor or trailer goes with it,
-- and it never goes with them.

local WHEAT, FILL_WHEAT, FILL_POTATO = 1, 11, 14

local function setup()
    local world = stubs.install()
    TheContractorNegotiation = { rollInitialEagerness = function() return 1 end }
    Class = Class or function()
        return {}
    end
    world:load("src/business/Job.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/util/TCEquipmentClass.lua")
    world:load("src/business/Allocation.lua")
    g_fruitTypeManager = {
        getFillTypeIndexByFruitTypeIndex = function(_, fruitTypeIndex)
            return fruitTypeIndex == WHEAT and FILL_WHEAT or nil
        end,
    }
    TCEquipmentClass.isTractor = function(vehicle) return vehicle.isTractor == true end
    TCEquipmentClass.canHitch = function() return true end
    return world
end

local function addMachine(world, def)
    local vehicle = world:addVehicle({ name = def.name, fillUnits = def.fillUnits })
    function vehicle:getFillUnits() return self.fillUnits end
    if def.motor then
        vehicle.spec_motorized = vehicle.spec_motorized or {}
    end
    if def.trailer then
        vehicle.spec_trailer = {}
    end
    vehicle.isTractor = def.isTractor
    return vehicle
end

local function addTractor(world)
    return addMachine(world, { name = "Tractor", motor = true, isTractor = true })
end

local function addTrailer(world, fillType)
    return addMachine(world, { name = "Trailer", trailer = true,
        fillUnits = { { capacity = 20000, fillType = fillType or FILL_WHEAT } } })
end

local function addTruck(world, fillType)
    return addMachine(world, { name = "Truck", motor = true, trailer = true,
        fillUnits = { { capacity = 15000, fillType = fillType or FILL_WHEAT } } })
end

local function rolesOf(entries)
    local roles = {}
    for _, entry in ipairs(entries) do
        roles[entry.vehicle.name] = entry.role
    end
    return roles
end

test("a truck that takes the crop is a haul truck, not a trailer", function()
    local world = setup()
    local truck = addTruck(world)
    assertTrue(TCEquipmentClass.isHaulTruckFor(truck, FILL_WHEAT), "haul truck")
    assertTrue(not TCEquipmentClass.isTowedTrailerFor(truck, FILL_WHEAT), "not towed")
    assertTrue(not TCEquipmentClass.isHaulTruckFor(addTrailer(world), FILL_WHEAT), "a trailer isn't a truck")
end)

test("a truck whose bed doesn't take the crop is no haul truck", function()
    local world = setup()
    assertTrue(not TCEquipmentClass.isHaulTruckFor(addTruck(world, FILL_POTATO), FILL_WHEAT))
end)

test("a haul truck alone is the whole rig", function()
    local world = setup()
    assertEquals(#TCEquipmentClass.getMissingHaulageEquipment({ addTruck(world) }, FILL_WHEAT), 0)
end)

test("a truck that doesn't take the crop leaves the tractor and trailer missing", function()
    local world = setup()
    local missing = TCEquipmentClass.getMissingHaulageEquipment({ addTruck(world, FILL_POTATO) }, FILL_WHEAT)
    assertEquals(#missing, 2)
    assertEquals(missing[1], "haulTractor")
    assertEquals(missing[2], "trailer")
end)

test("a tractor and trailer still make a rig", function()
    local world = setup()
    assertEquals(#TCEquipmentClass.getMissingHaulageEquipment({ addTractor(world), addTrailer(world) }, FILL_WHEAT), 0)
end)

test("the haulage picks list trucks under their own role", function()
    local world = setup()
    addTractor(world)
    addTrailer(world)
    addTruck(world)
    local allocation = {
        isVehicleFree = function() return true end,
        getJobFillTypeIndex = function() return FILL_WHEAT end,
    }
    local roles = rolesOf(TheContractorAllocation.getEligibleHaulageEquipment(allocation, 1,
        { includesHaulage = true }))
    assertEquals(roles.Tractor, "haulTractor")
    assertEquals(roles.Trailer, "trailer")
    assertEquals(roles.Truck, "haulTruck")
end)

test("a haul truck can't go with a haul tractor or a trailer", function()
    local world = setup()
    local truck, tractor, trailer = addTruck(world), addTractor(world), addTrailer(world)
    local hasDoubled = TheContractorAllocation.hasDoubledMachines
    assertEquals(hasDoubled({}, { truck }, FILL_WHEAT), false, "truck alone")
    assertEquals(hasDoubled({}, { truck, tractor }, FILL_WHEAT), true, "truck and tractor")
    assertEquals(hasDoubled({}, { truck, trailer }, FILL_WHEAT), true, "truck and trailer")
    assertEquals(hasDoubled({}, { truck, addTruck(world) }, FILL_WHEAT), true, "two trucks")
    assertEquals(hasDoubled({}, { tractor, trailer }, FILL_WHEAT), false, "tractor and trailer")
end)
