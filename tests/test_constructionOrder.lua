-- The construction menu's Contractor tab (TCConstructionOrder): our items
-- first, in modDesc's order, however a mod sorted the store.

test("our items come first in modDesc's order, and other mods' keep theirs", function()
    local world = stubs.install()
    TheContractor = { modName = "FS25_TheContractor" }
    world:load("src/util/TCConstructionOrder.lua")
    local function storeItem(name, mod)
        return { xmlFilename = "C:/mods/" .. (mod or TheContractor.modName) .. "/xml/" .. name .. ".xml",
            customEnvironment = mod or TheContractor.modName }
    end
    g_storeManager = { modStoreItems = { { xmlFilename = "xml/zone.xml", customEnvironment = "Other" },
        { xmlFilename = "xml/zone.xml", customEnvironment = "FS25_TheContractor" },
        { xmlFilename = "xml/standingSpot.xml", customEnvironment = "FS25_TheContractor" },
        { xmlFilename = "xml/yardBay.xml", customEnvironment = "FS25_TheContractor" } } }
    ConstructionScreen = { rebuildData = function(screen)
        screen.builds = (screen.builds or 0) + 1
        screen.items = { { { { name = "paint" } }, {
            { name = "b", storeItem = storeItem("b", "Other") }, { name = "yardBay", storeItem = storeItem("yardBay") },
            { name = "zone", storeItem = storeItem("zone") }, { name = "a", storeItem = storeItem("a", "Other") },
            { name = "standingSpot", storeItem = storeItem("standingSpot") } } } }
    end }
    g_constructionScreen = setmetatable({}, { __index = ConstructionScreen })
    TCConstructionOrder.install()
    TCConstructionOrder.install()
    g_constructionScreen:rebuildData()

    assertEquals(g_constructionScreen.builds, 1, "a second load doesn't stack")
    local names = {}
    for _, item in ipairs(g_constructionScreen.items[1][2]) do
        table.insert(names, item.name)
    end
    assertEquals(table.concat(names, ","), "zone,standingSpot,yardBay,b,a")
    assertEquals(g_constructionScreen.items[1][1][1].name, "paint")
end)
