-- 269: a farmer's yard's farmland is labelled with the farmer on the in-game
-- map - which labels change, that the minimap's and the names themselves
-- don't, and that a change of farmer shows.

local function setup()
    local world = stubs.install()
    world:load("src/util/TCYardLabels.lua")
    TCYardLabels.reset()
    g_time = 1000

    world.farmlands = {}
    for id, name in pairs({ [12] = "12", [69] = "69", [70] = "Mill" }) do
        world.farmlands[id] = { id = id, name = name, getName = function(self) return self.name end }
    end
    g_farmlandManager = {
        getFarmlandById = function(_, id) return world.farmlands[id] end,
    }

    world.farmers = {
        { id = 1, name = "Joe Smith", yardFarmlandId = 69 },
        { id = 2, name = "Ann Hill", yardFarmlandId = 70 },
        { id = 3, name = "Off Map" },
    }
    g_currentMission.TheContractor.Farmers = { getFarmers = function() return world.farmers end }

    -- Vanilla's drawing, recording what it was asked for.
    FarmlandHotspot = {
        render = function(hotspot, _, _, _, small)
            world.drawn = { name = hotspot.name, small = small }
        end,
    }
    TCYardLabels.installHooks()
    function world:draw(farmlandId, small, fieldId)
        local farmland = self.farmlands[farmlandId]
        local hotspot = { farmland = farmland, name = farmland.name, tcFieldId = fieldId }
        FarmlandHotspot.render(hotspot, 0, 0, 0, small)
        assertEquals(farmland.name, hotspot.name)
        return self.drawn
    end
    return world
end

test("only a farmer's yard's farmland gets their name", function()
    local world = setup()
    local yard = world:draw(69, false)
    assertEquals(TCYardLabels.format("Joe Smith", "69"), yard.name)
    assertTrue(yard.small)
    local other = world:draw(12, false)
    assertEquals("12", other.name)
    assertEquals(false, other.small)
end)

test("the minimap and an extra field keep their own", function()
    local world = setup()
    assertEquals("69", world:draw(69, true).name)
    local extra = world:draw(69, false, 100069)
    assertEquals("69", extra.name)
    assertEquals(false, extra.small)
end)

test("a new farmer or name shows, and a yard given up goes back", function()
    local world = setup()
    world:draw(69, false)
    world.farmers[1].name = "Sam Reed"
    g_time = g_time + TCYardLabels.REFRESH_MS
    assertEquals(TCYardLabels.format("Sam Reed", "69"), world:draw(69, false).name)
    world.farmers[1].yardFarmlandId = nil
    g_time = g_time + TCYardLabels.REFRESH_MS
    assertEquals("69", world:draw(69, false).name)
end)
