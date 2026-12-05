-- A job carrying on (Dispatch's RESTART.CARRY_ON: after a load, a supplies
-- restart) stays where it stands if its rig is whole and on the job's
-- field (TCJobSiteSetup.canStayInPlace); otherwise it goes to the centre.
-- The field is a 100 m square at the origin; nodes are plain positions.

local function setup()
    local world = stubs.install()
    getWorldTranslation = function(node) return node.x, 0, node.z end
    world:load("src/util/TCJoyriderRuts.lua")
    world:load("src/util/TCJobSiteSetup.lua")
    local corners = {}
    for _, p in ipairs({ { 0, 0 }, { 100, 0 }, { 100, 100 }, { 0, 100 } }) do
        table.insert(corners, { x = p[1], z = p[2] })
    end
    local field = { getPolygonPoints = function() return corners end }
    return world, field
end

local function tractorAt(x, z)
    return { rootNode = { x = x, z = z } }
end

test("a whole rig on the job's field stays where it stands", function()
    local _, field = setup()
    assertTrue(TCJobSiteSetup.canStayInPlace(field, tractorAt(30, 70), {}))
end)

test("a rig off the job's field goes to the centre", function()
    local _, field = setup()
    assertEquals(false, TCJobSiteSetup.canStayInPlace(field, tractorAt(130, 70), {}))
end)

test("a rig that needs hitching again goes to the centre", function()
    local _, field = setup()
    assertEquals(false, TCJobSiteSetup.canStayInPlace(field, tractorAt(30, 70), { { implement = {} } }))
end)

test("a field without an outline sends the rig to the centre", function()
    local _ = setup()
    local field = { getPolygonPoints = function() return {} end }
    assertEquals(false, TCJobSiteSetup.canStayInPlace(field, tractorAt(30, 70), {}))
end)
