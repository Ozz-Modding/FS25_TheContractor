-- 279: the Bales view's two tables share one highlight
-- (MenuContractor.findSupplySelection).

local function setup()
    local world = stubs.install()
    TabbedMenuFrameElement = {}
    InputAction = {}
    TCShowDayOff = { ANSWER = { ASKED = 1, YES = 2, NO = 3 } }
    world:load("src/gui/MenuContractor.lua")
end

local function makeShown(ownKeys, saleKeys)
    local own, sale = { list = "own", rows = {} }, { list = "sale", rows = {} }
    for _, key in ipairs(ownKeys) do
        table.insert(own.rows, { key = key })
    end
    for _, key in ipairs(saleKeys) do
        table.insert(sale.rows, { key = key })
    end
    return { own, sale }, own, sale
end

test("the highlighted row is followed into whichever table has it", function()
    setup()
    local shown, own, sale = makeShown({ "bale:STRAW", "supply:1" }, { "lot:1", "lot:2" })
    local entry, index = MenuContractor.findSupplySelection(shown, "lot:2", "own")
    assertEquals(entry, sale)
    assertEquals(index, 2)
    entry, index = MenuContractor.findSupplySelection(shown, "supply:1", "sale")
    assertEquals(entry, own)
    assertEquals(index, 2)
end)

test("a row that's gone leaves the highlight in its table, unless that's empty", function()
    setup()
    local shown, own, sale = makeShown({ "bale:STRAW" }, { "lot:2" })
    local entry, index = MenuContractor.findSupplySelection(shown, "lot:1", "sale")
    assertEquals(entry, sale)
    assertEquals(index, 1)

    shown, own = makeShown({ "bale:STRAW" }, {})
    entry = MenuContractor.findSupplySelection(shown, "lot:1", "sale")
    assertEquals(entry, own)

    shown, own, sale = makeShown({}, { "lot:1" })
    entry = MenuContractor.findSupplySelection(shown, nil, "own")
    assertEquals(entry, sale)
end)

test("nothing in either table highlights nothing", function()
    setup()
    local entry, index = MenuContractor.findSupplySelection((makeShown({}, {})), "lot:1", "own")
    assertEquals(entry, nil)
    assertEquals(index, nil)
end)
