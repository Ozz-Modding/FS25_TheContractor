-- 239: animals in farmers' yards. The herd pick (the same for the same
-- farmer and barn, another for another farmer, a successor or another
-- barn, within the barn's own subtypes, mostly grown, coats in turn),
-- which barns count, showing inside the distance and hiding past the outer
-- one without flickering, the server's filling after a load and when a
-- yard's taken, emptying on a farmland sale, getProducts, and the local
-- display preference.

local SUBTYPES = {
    -- Sheep: a breed with a lamb model and three coats, goats with one
    -- model (milk only), and a breed with no model at all.
    [1] = { name = "SHEEP_LANDRACE", output = { pallets = { fillType = 70 } } },
    [2] = { name = "GOAT", output = { milk = { fillType = 71 } } },
    [3] = { name = "SHEEP_NOMODEL", output = { pallets = { fillType = 72 } } },
    -- Chickens.
    [4] = { name = "CHICKEN", output = { pallets = { fillType = 73 } } },
}

local world

local function setup()
    world = stubs.install()
    world.texts.ui_on = "On"
    world.texts.ui_off = "Off"
    world:load("src/util/TCIdleStaff.lua")
    world:load("src/util/TCConsole.lua")
    world:load("src/business/YardHerds.lua")
    world:load("src/business/Settings.lua")
    g_currentMission.TheContractor.Settings = TheContractorSettings.new()
    g_currentMission.getIsClient = function() return true end

    local coats = { { tileUIndex = 0, tileVIndex = 0 }, { tileUIndex = 1, tileVIndex = 0 },
        { tileUIndex = 2, tileVIndex = 0 } }
    local visuals = {
        [1] = { { minAge = 0, visualAnimalIndex = 1, visualAnimal = { variations = coats } },
            { minAge = 12, visualAnimalIndex = 2, visualAnimal = { variations = coats } } },
        [2] = { { minAge = 0, visualAnimalIndex = 3, visualAnimal = { variations = { coats[1] } } } },
        [4] = { { minAge = 0, visualAnimalIndex = 4, visualAnimal = { variations = { coats[1] } } } },
    }
    g_currentMission.animalSystem = {
        getSubTypeByIndex = function(_, index) return SUBTYPES[index] end,
        getVisualByAge = function(_, subTypeIndex, age)
            local found = nil
            for _, visual in ipairs(visuals[subTypeIndex] or {}) do
                if visual.minAge <= age then found = visual end
            end
            return found
        end,
    }
    g_currentMission.environment = { dayTime = 1000 }
    g_currentMission.missionDynamicInfo = { isMultiplayer = false }
    g_soundManager = { getIsIndoor = function() return false end }
    CollisionMask = { ANIMAL_SINGLEPLAYER = 1, ANIMAL_MULTIPLAYER = 2, ANIMAL_POSITIONING = 4 }
    AudioGroup = { ENVIRONMENT = 1 }

    -- The engine's husbandries.
    world.husbandries = {}
    local nextId = 100
    createAnimalHusbandry = function(typeName, navMesh)
        nextId = nextId + 1
        world.husbandries[nextId] = { typeName = typeName, navMesh = navMesh, ready = true, animals = {} }
        return nextId
    end
    isHusbandryReady = function(id) return world.husbandries[id].ready end
    setAnimalUseOutdoorAudioSetup = function() end
    setAnimalDaytime = function() end
    local nextAnimal = 0
    addHusbandryAnimal = function(id, visualIndex)
        nextAnimal = nextAnimal + 1
        world.husbandries[id].animals[nextAnimal] = { visualIndex = visualIndex }
        return nextAnimal
    end
    setAnimalTextureTile = function() end
    getAnimalRootNode = function() return 1 end
    getAnimalShaderParameter = function() return 0, 0, 0, 0 end
    I3DUtil = { setShaderParameterRec = function() end }
    removeHusbandryAnimal = function(id, animalId) world.husbandries[id].animals[animalId] = nil end
    delete = function(id) world.husbandries[id].deleted = true end
    AnimalHusbandryFeedingType = { FOOD = 1, WATER = 2 }
    addFeedingPlace = function() return 1, true end
    g_currentMission.animalFoodSystem = {
        getAnimalFood = function() return { groups = { { fillTypes = { 11 } }, { fillTypes = { 12 } } } } end,
    }

    -- The camera, where the test puts it.
    world.camera = { x = 10000, z = 10000 }
    g_cameraManager = { getActiveCamera = function() return 1 end }
    getWorldTranslation = function() return world.camera.x, 0, world.camera.z end

    -- Farmland owners (0: nobody), yards and farmers.
    world.owners = {}
    g_farmlandManager = {
        getFarmlandOwner = function(_, farmlandId) return world.owners[farmlandId] or 0 end,
    }
    world.yards = {}
    world.farmers = {}
    g_currentMission.TheContractor.Yards = {
        getYards = function() return world.yards end,
        getYard = function(_, farmlandId)
            for _, yard in ipairs(world.yards) do
                if yard.farmlandId == farmlandId then return yard end
            end
            return nil
        end,
    }
    g_currentMission.TheContractor.Farmers = {
        isSetUp = true,
        getFarmers = function() return world.farmers end,
    }
end

-- A barn at (x, z): animal type (default sheep, subtypes 1-3), a
-- navigation mesh unless noMesh, room for 40 and 20 drawn, a trough of
-- 1000 l taking 11 and 12, and 500 l of water and straw at its station.
local function addBarn(def)
    def = def or {}
    local barn = {
        spec_husbandryAnimals = {
            animalType = { name = def.typeName or "SHEEP", subTypes = def.subTypes or { 1, 2, 3 },
                configFilename = "sheep.xml" },
            navigationMesh = not def.noMesh and 55 or nil,
            maxNumVisualAnimals = 20,
        },
        spec_husbandryFood = { animalTypeIndex = 1, supportedFillTypes = { [11] = true, [12] = true },
            fillLevels = { [11] = 0, [12] = 0 }, foodPlaces = { { node = 71 } } },
        spec_husbandryStraw = { inputFillType = 30 },
        spec_husbandryWater = { fillType = 40, waterPlaces = { { node = 91 } } },
        x = def.x or 0, z = def.z or 0, station = {},
    }
    barn.spec_husbandry = { storage = {
        getFillLevel = function(_, fillType) return barn.station[fillType] or 0 end,
        setFillLevel = function(_, level, fillType) barn.station[fillType] = level end,
    } }
    function barn:getPosition() return self.x, 0, self.z end
    function barn:getMaxNumOfAnimals() return 40 end
    function barn:getFoodCapacity() return 1000 end
    function barn:getTotalFood()
        local total = 0
        for _, litres in pairs(self.spec_husbandryFood.fillLevels) do total = total + litres end
        return total
    end
    function barn:addFood(farmId, litres, fillTypeIndex)
        local levels = self.spec_husbandryFood.fillLevels
        levels[fillTypeIndex] = levels[fillTypeIndex] + litres
        self.fedAs = farmId
        return litres
    end
    function barn:removeFood(litres, fillTypeIndex)
        local levels = self.spec_husbandryFood.fillLevels
        local taken = math.min(litres, levels[fillTypeIndex])
        levels[fillTypeIndex] = levels[fillTypeIndex] - taken
        return taken
    end
    function barn:getHusbandryFillLevel(fillType) return self.station[fillType] or 0 end
    function barn:getHusbandryFreeCapacity(fillType) return 500 - self:getHusbandryFillLevel(fillType) end
    function barn:addHusbandryFillLevelFromTool(_, litres, fillType)
        self.station[fillType] = self:getHusbandryFillLevel(fillType) + litres
        return litres
    end
    function barn:getName() return "Barn" end
    function barn:getOwnerFarmId() return 15 end
    return barn
end

local function addYard(farmlandId, buildings, x, z)
    local group = { buildings = {} }
    for _, placeable in ipairs(buildings) do
        table.insert(group.buildings, { placeable = placeable })
    end
    table.insert(world.yards, { farmlandId = farmlandId, x = x or 0, z = z or 0, group = group })
end

local function addFarmer(id, yardFarmlandId)
    local farmer = { id = id, yardFarmlandId = yardFarmlandId }
    table.insert(world.farmers, farmer)
    return farmer
end

local function pick(barn, farmerId)
    return TheContractorYardHerds.pickHerd(g_currentMission.animalSystem, barn, farmerId, 20)
end

local function sameHerd(a, b)
    if a.subTypeIndex ~= b.subTypeIndex or #a.animals ~= #b.animals then
        return false
    end
    for i, animal in ipairs(a.animals) do
        local other = b.animals[i]
        if animal.visualIndex ~= other.visualIndex or animal.variation ~= other.variation then
            return false
        end
    end
    return true
end

local function tick(ms)
    TheContractorYardHerds.update(ms or TheContractorYardHerds.CHECK_INTERVAL)
end

test("the herd is the same for the same farmer and barn, from the barn's own subtypes", function()
    setup()
    local barn = addBarn({ x = 120.3, z = -40.6 })
    local first = pick(barn, 7)
    local again = pick(addBarn({ x = 119.8, z = -40.9 }), 7)
    assertTrue(sameHerd(first, again), "the same pick for a barn at the same rounded spot")
    for farmerId = 1, 40 do
        local herd = pick(barn, farmerId)
        assertTrue(herd.subTypeIndex == 1 or herd.subTypeIndex == 2, "one of the barn's subtypes with a model")
    end
end)

test("another farmer, a successor or another barn picks again", function()
    setup()
    local barn = addBarn({ x = 100, z = 100 })
    local differs = 0
    for farmerId = 2, 30 do
        if not sameHerd(pick(barn, 1), pick(barn, farmerId)) then
            differs = differs + 1
        end
    end
    assertTrue(differs > 0, "other farmers' herds differ")
    local otherBarns = 0
    for i = 1, 30 do
        if not sameHerd(pick(barn, 1), pick(addBarn({ x = 100 + i * 7, z = 100 }), 1)) then
            otherBarns = otherBarns + 1
        end
    end
    assertTrue(otherBarns > 0, "other barns' herds differ")
    local subTypes = {}
    for i = 1, 30 do
        subTypes[pick(addBarn({ x = i * 13, z = 5 }), 3).subTypeIndex] = true
    end
    assertTrue(subTypes[1] and subTypes[2], "both breeds come up")
end)

test("mostly grown with a few young where there's a young model, coats in turn", function()
    setup()
    local barn = addBarn({ subTypes = { 1 } })
    local herd = pick(barn, 4)
    assertEquals(1, herd.subTypeIndex)
    assertTrue(herd.youngCount >= 2 and herd.youngCount <= 5, "10-25% young")
    local young, grown = 0, 0
    for i, animal in ipairs(herd.animals) do
        if animal.young then
            young = young + 1
            assertEquals(0, animal.visualIndex)
        else
            grown = grown + 1
            assertEquals(1, animal.visualIndex)
        end
        local nextAnimal = herd.animals[i + 1]
        if nextAnimal ~= nil then
            assertEquals((animal.variation.tileUIndex + 1) % 3, nextAnimal.variation.tileUIndex)
        end
    end
    assertEquals(herd.youngCount, young)
    assertTrue(grown > young, "mostly grown")

    local goats = pick(addBarn({ subTypes = { 2 } }), 4)
    assertEquals(0, goats.youngCount)
    assertTrue(goats.animals[1].variation == nil, "a single coat isn't set")
    assertTrue(pick(addBarn({ subTypes = { 3 } }), 4) == nil, "no model, no herd")
end)

test("only yards a farmer holds on land no player owns, and barns with a mesh", function()
    setup()
    local barn, bare = addBarn(), addBarn({ noMesh = true })
    addYard(4, { barn, bare, {} })
    addYard(5, { addBarn() })
    addYard(6, { addBarn() })
    addFarmer(1, 4)
    addFarmer(2, 6)
    world.owners[6] = 1
    local plan = TheContractorYardHerds.buildPlan()
    assertEquals(1, #plan)
    assertEquals(4, plan[1].farmlandId)
    assertEquals(1, #plan[1].barns)
    assertTrue(plan[1].barns[1].placeable == barn, "the barn with a mesh")
    assertEquals(2, #plan[1].buildings)
    assertEquals(20, plan[1].barns[1].herd.count)
end)

test("shown inside the distance, gone past the outer one, steady between", function()
    setup()
    local barn = addBarn()
    addYard(4, { barn }, 0, 0)
    addFarmer(1, 4)
    local H = TheContractorYardHerds
    tick()
    assertTrue(H.shown[barn] == nil, "far away")

    world.camera = { x = H.SHOW_DISTANCE - 10, z = 0 }
    tick()
    local shown = H.shown[barn]
    assertTrue(shown ~= nil, "shown when near")
    tick(16)
    assertEquals(20, #shown.animalIds)
    local count = 0
    for _ in pairs(world.husbandries[shown.husbandryId].animals) do count = count + 1 end
    assertEquals(20, count)

    world.camera = { x = (H.SHOW_DISTANCE + H.HIDE_DISTANCE) / 2, z = 0 }
    tick()
    assertTrue(H.shown[barn] == shown, "kept between the two")
    world.camera = { x = H.HIDE_DISTANCE + 10, z = 0 }
    tick()
    assertTrue(H.shown[barn] == nil, "gone past the outer distance")
    assertTrue(world.husbandries[shown.husbandryId].deleted, "its husbandry deleted")
    world.camera = { x = (H.SHOW_DISTANCE + H.HIDE_DISTANCE) / 2, z = 0 }
    tick()
    assertTrue(H.shown[barn] == nil, "not back until inside the show distance")
end)

test("a successor's herd replaces the old one; a bought yard's goes", function()
    setup()
    local barn = addBarn()
    addYard(4, { barn }, 0, 0)
    local farmer = addFarmer(1, 4)
    world.camera = { x = 0, z = 0 }
    local H = TheContractorYardHerds
    tick()
    local first = H.shown[barn]
    farmer.id = 99
    H.plan = nil
    tick()
    assertTrue(H.shown[barn] ~= nil and H.shown[barn].key ~= first.key, "the successor's herd")

    world.owners[4] = 1
    tick()
    assertTrue(H.shown[barn] == nil, "a player's land shows nothing")
end)

test("the display preference off shows nothing; back on shows again", function()
    setup()
    local barn = addBarn()
    addYard(4, { barn }, 0, 0)
    addFarmer(1, 4)
    world.camera = { x = 0, z = 0 }
    local settings = g_currentMission.TheContractor.Settings
    assertTrue(TheContractorSettings.isLocalItem("showFarmerAnimals"), "a local item")
    assertEquals(true, settings:get("showFarmerAnimals"))
    tick()
    assertTrue(TheContractorYardHerds.shown[barn] ~= nil, "on by default")
    settings:set("showFarmerAnimals", false)
    TheContractorYardHerds.refresh()
    tick(0)
    assertTrue(next(TheContractorYardHerds.shown) == nil, "off shows nothing")
    assertEquals(1000, barn:getTotalFood())
    settings:set("showFarmerAnimals", true)
    tick()
    assertTrue(TheContractorYardHerds.shown[barn] ~= nil, "back on")
end)

test("the server fills a held yard after a load and when a farmer takes one, never a client", function()
    setup()
    local barn, other = addBarn(), addBarn({ x = 500 })
    addYard(4, { barn })
    addYard(5, { other })
    local farmer = addFarmer(1, 4)
    tick()
    assertEquals(1000, barn:getTotalFood())
    assertEquals(15, barn.fedAs)
    assertEquals(500, barn.station[40])
    assertEquals(500, barn.station[30])
    assertEquals(0, other:getTotalFood())

    -- Taken down a little; the same farmer isn't filled again this session.
    barn.spec_husbandryFood.fillLevels[11] = 100
    TheContractorYardHerds.plan = nil
    tick()
    assertEquals(600, barn:getTotalFood())

    -- A successor tops it up.
    farmer.id = 2
    TheContractorYardHerds.plan = nil
    tick()
    assertEquals(1000, barn:getTotalFood())

    -- A farmer takes the other yard; a client never fills.
    g_currentMission.getIsServer = function() return false end
    addFarmer(3, 5)
    TheContractorYardHerds.plan = nil
    tick()
    assertEquals(0, other:getTotalFood())
    g_currentMission.getIsServer = function() return true end
    TheContractorYardHerds.plan = nil
    tick()
    assertEquals(1000, other:getTotalFood())
end)

test("piped water isn't filled, and nothing's filled before the farmers are set up", function()
    setup()
    local barn = addBarn()
    barn.spec_husbandryWater.automaticWaterSupply = true
    addYard(4, { barn })
    addFarmer(1, 4)
    g_currentMission.TheContractor.Farmers.isSetUp = false
    tick()
    assertEquals(0, barn:getTotalFood())
    g_currentMission.TheContractor.Farmers.isSetUp = true
    TheContractorYardHerds.plan = nil
    tick()
    assertEquals(1000, barn:getTotalFood())
    assertTrue(barn.station[40] == nil, "piped water left alone")
end)

test("a farmland sale to a player empties the barns, and only a sale to a player", function()
    setup()
    local barn = addBarn()
    addYard(4, { barn })
    addFarmer(1, 4)
    tick()
    assertEquals(1000, barn:getTotalFood())
    TheContractorYardHerds.onFarmlandOwnerChanged(4, FarmlandManager.NO_OWNER_FARM_ID)
    assertEquals(1000, barn:getTotalFood())

    world.owners[4] = 1
    TheContractorYardHerds.onFarmlandOwnerChanged(4, 1)
    assertEquals(0, barn:getTotalFood())
    assertEquals(0, barn.station[40])
    assertEquals(0, barn.station[30])
    tick()
    assertEquals(0, barn:getTotalFood())
    assertTrue(TheContractorYardHerds.filledFor[4] == nil, "forgotten, so a farmer later fills it again")
end)

test("253: the kinds of animal on a farmer's yard, none with no herd or no farmer", function()
    setup()
    addYard(4, { addBarn({ subTypes = { 1 } }), addBarn({ typeName = "chicken", subTypes = { 4 }, x = 30 }) })
    addYard(6, { addBarn({ noMesh = true }) })
    addYard(7, { addBarn() })
    addFarmer(1, 4)
    addFarmer(3, 6)
    local types = TheContractorYardHerds.getAnimalTypes(4)
    assertTrue(types.SHEEP and types.CHICKEN)
    assertTrue(next(TheContractorYardHerds.getAnimalTypes(6)) == nil)
    assertTrue(next(TheContractorYardHerds.getAnimalTypes(7)) == nil)
end)

test("getProducts: the picked subtypes' pallets, nothing for milk only, nil with no herd", function()
    setup()
    addYard(4, { addBarn({ subTypes = { 1 } }), addBarn({ typeName = "CHICKEN", subTypes = { 4 }, x = 30 }) })
    addYard(5, { addBarn({ subTypes = { 2 } }) })
    addYard(6, { addBarn({ noMesh = true }) })
    addYard(7, { addBarn() })
    addFarmer(1, 4)
    addFarmer(2, 5)
    addFarmer(3, 6)
    local pallets, milk = TheContractorYardHerds.getProducts(4)
    assertEquals(2, #pallets)
    assertEquals(70, pallets[1])
    assertEquals(73, pallets[2])
    assertEquals(0, #milk)

    local goatPallets, goatMilk = TheContractorYardHerds.getProducts(5)
    assertEquals(0, #goatPallets)
    assertEquals(71, goatMilk[1])
    assertTrue(TheContractorYardHerds.getProducts(6) == nil, "no mesh, no herd")
    assertTrue(TheContractorYardHerds.getProducts(7) == nil, "no farmer, no herd")
end)

test("tcYard check's lines cover a held yard's barns only", function()
    setup()
    addYard(4, { addBarn(), addBarn({ x = 40 }) })
    addFarmer(1, 4)
    assertEquals(3, #TheContractorYardHerds.getCheckLines(4))
    assertTrue(TheContractorYardHerds.getCheckLines(5) == nil, "not a held yard")
end)
