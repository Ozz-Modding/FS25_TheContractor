-- TCEquipmentClass.canHarvestFruit: a combine with no cutter of its own
-- harvests what its tank takes (the crop's own fill type), so a grain
-- combine counts for wheat and maize but not cotton, and a forage harvester
-- (chaff, a converter's) for neither; one with its own cutter harvests
-- what that cutter cuts. A header that converts the crop doesn't cut it
-- for a job, except for a crop vanilla never contracts (poplar).

local WHEAT, MAIZE, COTTON, POTATO, POPLAR = 1, 2, 3, 4, 5
local FILL_WHEAT, FILL_MAIZE, FILL_COTTON, FILL_POTATO, FILL_CHAFF, FILL_POPLAR, FILL_WOODCHIPS =
    11, 12, 13, 14, 15, 16, 17

local forageHarvester = {
    [MAIZE] = { fillTypeIndex = FILL_CHAFF, conversionFactor = 1 },
    [WHEAT] = { fillTypeIndex = FILL_CHAFF, conversionFactor = 1 },
    [POPLAR] = { fillTypeIndex = FILL_WOODCHIPS, conversionFactor = 1 },
}

local function setup()
    local world = stubs.install()
    TheContractorNegotiation = {
        rollInitialEagerness = function()
            return 1
        end,
    }
    world:load("src/business/Job.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/util/TCEquipmentClass.lua")
    local fillTypes = { [WHEAT] = FILL_WHEAT, [MAIZE] = FILL_MAIZE, [COTTON] = FILL_COTTON, [POTATO] = FILL_POTATO,
        [POPLAR] = FILL_POPLAR }
    g_fruitTypeManager = {
        fruitTypeConverters = { forageHarvester },
        getFillTypeIndexByFruitTypeIndex = function(_, fruitTypeIndex)
            return fillTypes[fruitTypeIndex]
        end,
        getFruitTypeByIndex = function(_, fruitTypeIndex)
            return { index = fruitTypeIndex, useForFieldMissions = fruitTypeIndex ~= POPLAR }
        end,
    }
    return world
end

local function harvestDef()
    return TheContractorJobGeneration.JOB_TYPES.harvest
end

local function combine(tankFillTypes, cutterFruits)
    local supported = {}
    for _, fillType in ipairs(tankFillTypes) do
        supported[fillType] = true
    end
    local vehicle = {
        spec_combine = { fillUnitIndex = 1 },
        spec_motorized = {},
        getFillUnitSupportsFillType = function(_, index, fillType)
            return index == 1 and supported[fillType] == true
        end,
    }
    if cutterFruits ~= nil then
        vehicle.spec_cutter = { fruitTypeIndices = cutterFruits }
    end
    return vehicle
end

local function header(fruits, converters)
    return { spec_cutter = { fruitTypeIndices = fruits, fruitTypeConverters = converters } }
end

local function contains(list, key)
    for _, value in ipairs(list) do
        if value == key then
            return true
        end
    end
    return false
end

test("a grain combine harvests grain and maize but not cotton", function()
    setup()
    local grainCombine = combine({ FILL_WHEAT, FILL_MAIZE })
    assertTrue(TCEquipmentClass.canHarvestFruit(grainCombine, WHEAT), "wheat")
    assertTrue(TCEquipmentClass.canHarvestFruit(grainCombine, MAIZE), "maize")
    assertTrue(not TCEquipmentClass.canHarvestFruit(grainCombine, COTTON), "cotton")
    assertEquals(TCEquipmentClass.getJobRole(grainCombine, harvestDef(), WHEAT), "harvester")
    assertEquals(TCEquipmentClass.getJobRole(grainCombine, harvestDef(), COTTON), nil)
end)

test("a cotton job with only a grain combine is missing its harvester", function()
    setup()
    local missing = TCEquipmentClass.getMissingEquipment({ combine({ FILL_WHEAT }) }, harvestDef(), COTTON)
    assertTrue(contains(missing, "harvester"), "harvester missing")
    assertTrue(contains(missing, "cutter"), "cutter missing")
end)

test("a forage harvester and its header can't do a grain or maize job", function()
    setup()
    local chopper = combine({ FILL_CHAFF })
    local directCut = header({ WHEAT, MAIZE }, forageHarvester)
    assertTrue(not TCEquipmentClass.canHarvestFruit(chopper, MAIZE), "maize as chaff")
    assertTrue(not TCEquipmentClass.canHarvestFruit(chopper, WHEAT), "wheat as chaff")
    assertTrue(not TCEquipmentClass.canCutFruit(directCut, WHEAT), "header cuts wheat to chaff")
    assertEquals(TCEquipmentClass.getJobRole(chopper, harvestDef(), WHEAT), nil)
    assertEquals(TCEquipmentClass.getJobRole(directCut, harvestDef(), WHEAT), nil)
    local missing = TCEquipmentClass.getMissingEquipment({ chopper, directCut }, harvestDef(), WHEAT)
    assertTrue(contains(missing, "harvester"), "harvester missing")
    assertTrue(contains(missing, "cutter"), "cutter missing")
end)

test("poplar, never contracted by vanilla, can come off as woodchips", function()
    setup()
    local chopper = combine({ FILL_CHAFF, FILL_WOODCHIPS })
    local poplarHeader = header({ POPLAR }, forageHarvester)
    assertTrue(TCEquipmentClass.canHarvestFruit(chopper, POPLAR), "chopper takes poplar")
    assertTrue(TCEquipmentClass.canCutFruit(poplarHeader, POPLAR), "header cuts poplar")
    assertTrue(not TCEquipmentClass.canHarvestFruit(combine({ FILL_WHEAT }), POPLAR), "grain combine")
end)

test("a header that converts one crop still cuts the others as themselves", function()
    setup()
    local mixed = header({ WHEAT, MAIZE }, { [MAIZE] = forageHarvester[MAIZE] })
    assertTrue(TCEquipmentClass.canCutFruit(mixed, WHEAT), "wheat")
    assertTrue(not TCEquipmentClass.canCutFruit(mixed, MAIZE), "maize")
    assertTrue(TCEquipmentClass.canCutFruit(mixed, nil), "any crop")
    assertTrue(not TCEquipmentClass.canCutFruit(header({ MAIZE }, forageHarvester), nil), "only converts")
end)

test("a harvester with its own cutter harvests what the cutter cuts", function()
    setup()
    local cottonHarvester = combine({ FILL_COTTON }, { COTTON })
    assertTrue(TCEquipmentClass.canHarvestFruit(cottonHarvester, COTTON), "cotton")
    assertTrue(not TCEquipmentClass.canHarvestFruit(cottonHarvester, WHEAT), "wheat")
    assertEquals(#TCEquipmentClass.getMissingEquipment({ cottonHarvester }, harvestDef(), COTTON), 0)
end)

test("a grain combine and grain header cover a wheat job", function()
    setup()
    local missing = TCEquipmentClass.getMissingEquipment({ combine({ FILL_WHEAT }), header({ WHEAT }) }, harvestDef(),
        WHEAT)
    assertTrue(not contains(missing, "harvester"), "harvester there")
    assertTrue(not contains(missing, "cutter"), "cutter there")
end)

test("a combine whose tank can't be read still counts", function()
    setup()
    local unknown = { spec_combine = {} }
    assertTrue(TCEquipmentClass.canHarvestFruit(unknown, COTTON), "unknown tank")
    assertTrue(TCEquipmentClass.canHarvestFruit(combine({ FILL_WHEAT }), nil), "any crop")
end)

-- A seed tank is read against FillType.SEEDS at the time it's asked, not
-- when the script's sourced: vanilla fills FillType in only as the map
-- loads, after our scripts, so a copy taken at source time was nil and no
-- tank (Horsch's Partner FT, Kuhn's TF 1512) ever counted.
test("a front seed tank counts once fill types load after the script", function()
    setup()
    local seeds = FillType.SEEDS
    FillType.SEEDS = nil
    dofile("src/util/TCEquipmentClass.lua")
    FillType.SEEDS = seeds
    local tank = {
        getInputAttacherJoints = function()
            return {}
        end,
        spec_fillUnit = { fillUnits = { { capacity = 1600, supportedFillTypes = { [seeds] = true } } } },
    }
    assertTrue(TCEquipmentClass.isSeedTank(tank), "seed tank")
    local sowDef = TheContractorJobGeneration.JOB_TYPES.sow
    assertEquals(TCEquipmentClass.getJobRole(tank, sowDef, WHEAT), "seedTank")
end)
