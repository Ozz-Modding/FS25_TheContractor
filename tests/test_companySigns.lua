-- The dev panel's Signs page: the farm's company signs, the one nearest the
-- player, what each shows, and tcDebug removeSign selling one the
-- construction menu can't pick.

local function setup()
    local world = stubs.install()
    getWorldTranslation = function(node) return node.x, 0, node.z end
    MathUtil = {
        vector2Length = function(x, z) return math.sqrt(x * x + z * z) end,
    }
    MoneyType = { SHOP_PROPERTY_SELL = "shopPropertySell" }
    dofile("src/util/TCPlaceableList.lua")
    world:load("src/util/TCConsole.lua")
    dofile("src/placeables/PlaceableTCLogoSign.lua")
    TCConsole.reset()
    PlaceableTCLogoSign.registerConsoleCommands()

    g_currentMission.terrainSize = 2048
    g_currentMission.placeableSystem = { placeables = {} }
    world.money = {}
    g_currentMission.addMoney = function(_, amount, farmId, moneyType)
        table.insert(world.money, { amount = amount, farmId = farmId, moneyType = moneyType })
    end
    return world
end

-- A sign at x, z, or another placeable with isSign = false.
local function addSign(world, def)
    local placeable = { id = world.nextObjectId, farmId = def.farmId or 1, sellPrice = def.sellPrice or 0,
        rootNode = { x = def.x or 0, z = def.z or 0 }, configurations = { tcSignDesign = def.design or 1 },
        storeItem = { configurations = { tcSignDesign = { { name = "logo" }, { name = "No Entry", filename = "a.dds" } } } } }
    world.nextObjectId = world.nextObjectId + 1
    world.objects[placeable.id] = placeable
    if def.isSign ~= false then
        placeable[PlaceableTCLogoSign.KEY] = { faces = {} }
    end
    function placeable:getOwnerFarmId() return self.farmId end
    function placeable:getName() return "Sign" end
    function placeable:getSellPrice() return self.sellPrice, false end
    function placeable:onSell() self.sold = true end
    function placeable:delete() self.isDeleted = true end
    table.insert(g_currentMission.placeableSystem.placeables, placeable)
    return placeable
end

local function removeSign(farmId, args)
    return TCConsole.groups.debug.subcommands.removesign.run(farmId, args)
end

test("only the farm's own live signs are listed, the nearest picked", function()
    local world = setup()
    local far = addSign(world, { x = -100, z = 50 })
    addSign(world, { farmId = 2 })
    addSign(world, { isSign = false })
    addSign(world, {}).isDeleted = true
    local near = addSign(world, { x = 200, z = -300 })

    local rows, nearestIndex = PlaceableTCLogoSign.getSignRows(1, 203, -304)
    assertEquals(#rows, 2)
    assertEquals(rows[1].placeable, far)
    assertEquals(rows[2].placeable, near)
    assertEquals(nearestIndex, 2)
    assertNear(rows[2].distance, 5, 0.001)
    assertNear(rows[1].mapX, 924, 0.001)
    assertNear(rows[1].mapZ, 1074, 0.001)
end)

test("a sign's row tells a design of the player's from the logo", function()
    local world = setup()
    addSign(world, { design = 1 })
    addSign(world, { design = 2 })
    local rows = PlaceableTCLogoSign.getSignRows(1)
    assertEquals(rows[2].kind, rows[2].placeable.storeItem.configurations.tcSignDesign[2].name)
    assertTrue(rows[1].kind ~= rows[2].kind)
end)

test("removeSign sells the sign to its owner at its sell price", function()
    local world = setup()
    local sign = addSign(world, { sellPrice = 75 })
    removeSign(1, { tostring(sign.id) })
    assertTrue(sign.sold)
    assertTrue(sign.isDeleted)
    assertEquals(#world.money, 1)
    assertEquals(world.money[1].amount, 75)
    assertEquals(world.money[1].farmId, 1)
    assertEquals(#PlaceableTCLogoSign.getSignRows(1), 0)
end)

test("removeSign refuses another farm's sign, anything that isn't one, and an unknown id", function()
    local world = setup()
    local other = addSign(world, { farmId = 2, sellPrice = 100 })
    local building = addSign(world, { isSign = false, sellPrice = 100 })
    removeSign(1, { tostring(other.id) })
    removeSign(1, { tostring(building.id) })
    removeSign(1, { "9999" })
    assertEquals(other.isDeleted, nil)
    assertEquals(building.isDeleted, nil)
    assertEquals(#world.money, 0)
    assertEquals(removeSign(1, {}), false)
end)
