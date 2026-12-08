-- 202 (GitHub issue 31): FS25_RealisticSeeder's and FS25_realSeeders' seed per
-- crop. A sow job's seed tanks take the job's crop's own seed beside SEEDS,
-- are filled from it, and hold the job on another crop's; the Supplies tab
-- lists them as another mod's products.

local fakes = dofile("tests/fakes.lua")

local function setup()
    local world = stubs.install()
    fakes.installContractor(world)

    local fruits = {
        { index = 1, name = "WHEAT" },
        { index = 2, name = "BARLEY" },
        { index = 3, name = "OAT" },
    }
    local byName = {}
    for _, fruit in ipairs(fruits) do
        byName[fruit.name] = fruit
    end
    g_fruitTypeManager = {
        getFruitTypes = function()
            return fruits
        end,
        getFruitTypeByIndex = function(_, index)
            return fruits[index]
        end,
        getFruitTypeByName = function(_, name)
            return byName[name]
        end,
    }
    -- The mod's seeds for wheat and barley; none for oats.
    world.seedWheat = world:addFillType("SEED_WHEAT", "Wheat seed")
    world.seedBarley = world:addFillType("SEED_BARLEY", "Barley seed")

    TCEquipmentClass.SEED_TANK_FILL_TYPE = FillType.SEEDS
    TCEquipmentClass.isJobImplement = function(vehicle)
        return vehicle.spec_sowingMachine ~= nil
    end
    TheContractorJobGeneration.JOB_TYPES = {
        sow = { implementSpec = "spec_sowingMachine", recordsPlannedCrop = true },
        fertilize = { implementSpec = "spec_sprayer", supplyFillTypeNames = { "FERTILIZER" } },
    }
    TheContractorJobGeneration.getFruitTypeIndexByName = function(name)
        local fruit = byName[name]
        return fruit ~= nil and fruit.index or nil
    end
    return world
end

local function addSeeder(world, level, fillType)
    local seeder = world:addVehicle({ name = "Seeder",
        fillUnits = { { capacity = 3000, level = level or 0, fillType = fillType,
            supported = { FillType.SEEDS, world.seedWheat, world.seedBarley } } } })
    seeder.spec_sowingMachine = { fillUnitIndex = 1, seedFillType = FillType.SEEDS }
    return seeder
end

local function addSowJob(world, seeder, crop)
    local job = world:addJob({ jobType = "sow", workerId = 3, vehicles = { seeder }, working = true })
    job.fruitTypeName = crop
    return job
end

test("a crop's own seed is found by its crop, and only for crops the mod has one for", function()
    local world = setup()
    assertEquals(TCRealisticSeeder.getCropSeedFillType(1), world.seedWheat, "wheat")
    assertEquals(TCRealisticSeeder.getCropSeedFillType(3), nil, "oat")
    assertEquals(TCRealisticSeeder.getCropSeedFillType(nil), nil, "no crop")
    assertTrue(TCRealisticSeeder.isCropSeed(world.seedBarley), "barley seed")
    assertTrue(not TCRealisticSeeder.isCropSeed(FillType.SEEDS), "seeds")
    assertTrue(not TCRealisticSeeder.isCropSeed(FillType.WHEAT), "wheat grain")
end)

test("a sow job's seeder takes seed and the job's crop's own seed, never another crop's", function()
    local world = setup()
    local seeder = addSeeder(world)
    local job = addSowJob(world, seeder, "WHEAT")

    local tanks = TCJobSupplies.getJobTanks(job)
    assertEquals(#tanks, 1, "tanks")
    assertEquals(#tanks[1].fillTypes, 2, "fill types")
    assertEquals(tanks[1].fillTypes[1], FillType.SEEDS, "seeds")
    assertEquals(tanks[1].fillTypes[2], world.seedWheat, "wheat seed")
end)

test("an empty seeder is filled from the crop's own seed when that's what the farm has", function()
    local world = setup()
    local seeder = addSeeder(world)
    local job = addSowJob(world, seeder, "WHEAT")
    local pallet = world:addVehicle({ name = "Seed pallet", isPallet = true,
        fillUnits = { { capacity = 1050, level = 1050, fillType = world.seedWheat } } })
    world:addVehicle({ name = "Barley pallet", isPallet = true,
        fillUnits = { { capacity = 1050, level = 1050, fillType = world.seedBarley } } })

    local loaded, status = TCJobSupplies.topUp(job, false)

    assertEquals(loaded, 1050, "loaded")
    assertEquals(status, nil, "status")
    assertEquals(seeder:getFillUnitFillType(1), world.seedWheat, "seeder fill")
    assertEquals(pallet:getFillUnitFillLevel(1), 0, "wheat pallet")
end)

test("another crop's seed in the hopper holds the job as the wrong fill", function()
    local world = setup()
    local seeder = addSeeder(world, 500, world.seedBarley)
    local job = addSowJob(world, seeder, "WHEAT")

    local _, status, fillTypeName = TCJobSupplies.topUp(job, false)

    assertEquals(status, TCJobSupplies.STATUS.WRONG_FILL, "status")
    assertEquals(fillTypeName, "SEED_BARLEY", "fill type")
end)

test("a crop the mod has no seed for takes seed alone", function()
    local world = setup()
    local job = addSowJob(world, addSeeder(world), "OAT")

    local tanks = TCJobSupplies.getJobTanks(job)
    assertEquals(#tanks[1].fillTypes, 1, "fill types")
    assertEquals(tanks[1].fillTypes[1], FillType.SEEDS, "seeds")
end)

test("crop seeds are another mod's products: listed in Supplies only while in stock", function()
    local world = setup()
    world:addStorage({ levels = { [world.seedBarley] = 2000 } })
    world:load("src/util/TCSupplyStock.lua")

    assertTrue(TCJobSupplies.isModProduct(world.seedWheat), "wheat seed is a mod product")
    assertTrue(not TCJobSupplies.isModProduct(FillType.SEEDS), "seeds isn't")

    local listed = {}
    for _, supply in ipairs(TCSupplyStock.getSupplies(1)) do
        listed[supply.fillTypeIndex] = supply.amount
    end
    assertEquals(listed[world.seedBarley], 2000, "barley seed in stock")
    assertEquals(listed[world.seedWheat], nil, "wheat seed, none in stock")
    assertEquals(listed[FillType.SEEDS], 0, "seeds always listed")
end)

-- FS25_realSeeders names its seeds the other way round (<crop>_SEEDS).
test("a Real Seeders seed is found by its crop the same way", function()
    local world = setup()
    local seedOat = world:addFillType("OAT_SEEDS", "Oat seed")

    assertEquals(TCRealisticSeeder.getCropSeedFillType(3), seedOat, "oat")
    assertTrue(TCRealisticSeeder.isCropSeed(seedOat), "oat seed")
    assertTrue(not TCRealisticSeeder.isCropSeed(FillType.SEEDS), "seeds")
    assertEquals(TCRealisticSeeder.getCropSeedFillTypes()[3], seedOat, "listed with the others")
end)

test("a sow job's seeder is filled from its crop's Real Seeders seed", function()
    local world = setup()
    local seedOat = world:addFillType("OAT_SEEDS", "Oat seed")
    local seeder = world:addVehicle({ name = "Seeder",
        fillUnits = { { capacity = 3000, level = 0, supported = { FillType.SEEDS, seedOat } } } })
    seeder.spec_sowingMachine = { fillUnitIndex = 1, seedFillType = FillType.SEEDS }
    local job = addSowJob(world, seeder, "OAT")
    world:addVehicle({ name = "Oat seed bag", isPallet = true,
        fillUnits = { { capacity = 1000, level = 1000, fillType = seedOat } } })

    local loaded, status = TCJobSupplies.topUp(job, false)

    assertEquals(loaded, 1000, "loaded")
    assertEquals(status, nil, "status")
    assertEquals(seeder:getFillUnitFillType(1), seedOat, "seeder fill")
end)
