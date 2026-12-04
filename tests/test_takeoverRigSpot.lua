-- 200: where a taken-over haulage job's tractor and trailer go. Beside the
-- job's machine on the field, facing its way: its left first (where most
-- combines' pipes are), then its right, each a few steps further out, then
-- behind it; never a spot that's taken or that runs off the field.

local function setup()
    local world = stubs.install()
    -- Nodes are { x, z, ry }: turned about y only.
    function getWorldTranslation(node) return node.x, 0, node.z end
    function localDirectionToWorld(node, lx, ly, lz)
        local c, s = math.cos(node.ry), math.sin(node.ry)
        return lx * c + lz * s, ly, -lx * s + lz * c
    end
    MathUtil = MathUtil or {}
    MathUtil.getYRotationFromDirection = function(dx, dz) return math.atan2(dx, dz) end
    TCDispatchFailedEvent = {}
    world:load("src/util/TCEquipmentClass.lua")
    world:load("src/util/TCBallast.lua")
    world:load("src/util/TCEquipmentVisibility.lua")
    TheContractorDrivers = { getModEnv = function() return nil end }
    world:load("src/util/TCManualAttach.lua")
    world:load("src/util/TCAttachImplementsManually.lua")
    world:load("src/util/TCJobSiteSetup.lua")

    -- The field: a square from 0, 0 to world.fieldSize.
    world.fieldSize = 200
    TCJoyriderRuts = {
        getFieldBoundary = function()
            local size = world.fieldSize
            return { { 0, 0 }, { size, 0 }, { size, size }, { 0, size } }
        end,
        isPointInside = function(x, z)
            return x >= 0 and z >= 0 and x <= world.fieldSize and z <= world.fieldSize
        end,
    }
    -- Spots taken: any box whose centre is within 1 m of one listed.
    world.taken = {}
    TCParking = {
        isAreaClear = function(x, z)
            for _, spot in ipairs(world.taken) do
                if math.abs(spot[1] - x) < 1 and math.abs(spot[2] - z) < 1 then
                    return false
                end
            end
            return true
        end,
    }
    return world
end

-- A combine at x, z facing +z (its left is +x), 4 m wide and 10 long.
local function addCombine(x, z)
    return { rootNode = { x = x, z = z, ry = 0 }, size = { width = 4, length = 10 } }
end

test("the rig goes on the machine's left, facing its way", function()
    setup()
    local x, z, dirX, dirZ = TCJobSiteSetup.findRigSpot(addCombine(100, 100), {}, 3, 16, 4)
    -- Half the combine (2) + half the rig (1.5) + the gap.
    assertNear(x, 100 + 3.5 + TCJobSiteSetup.RIG_GAP, 0.001)
    assertNear(z, 100, 0.001)
    assertNear(dirX, 0, 0.001)
    assertNear(dirZ, 1, 0.001)
end)

test("a taken spot moves it further out, then to the other side", function()
    local world = setup()
    local gap = TCJobSiteSetup.RIG_GAP
    world.taken = { { 100 + 3.5 + gap, 100 } }
    local x = TCJobSiteSetup.findRigSpot(addCombine(100, 100), {}, 3, 16, 4)
    assertNear(x, 100 + 3.5 + gap * 2, 0.001)

    for step = 2, TCJobSiteSetup.RIG_SIDE_STEPS do
        table.insert(world.taken, { 100 + 3.5 + gap * step, 100 })
    end
    x = TCJobSiteSetup.findRigSpot(addCombine(100, 100), {}, 3, 16, 4)
    assertNear(x, 100 - 3.5 - gap, 0.001)
end)

test("at the field's edge it goes on the side that's still field, or behind", function()
    local world = setup()
    -- Against the left (+x) edge: nothing on the left fits.
    local x = TCJobSiteSetup.findRigSpot(addCombine(196, 100), {}, 3, 16, 4)
    assertTrue(x < 196, "on the right")

    -- In a lane only as wide as the combine: behind it.
    world.fieldSize = 200
    TCJoyriderRuts.isPointInside = function(px, pz)
        return px >= 97 and px <= 103 and pz >= 0 and pz <= 200
    end
    local bx, bz = TCJobSiteSetup.findRigSpot(addCombine(100, 100), {}, 3, 16, 4)
    assertNear(bx, 100, 0.001)
    assertNear(bz, 100 - 5 - 8 - TCJobSiteSetup.RIG_GAP, 0.001)
end)

test("no spot on the field: nothing", function()
    local world = setup()
    world.fieldSize = 5
    assertEquals(TCJobSiteSetup.findRigSpot(addCombine(2, 2), {}, 3, 16, 4), nil)
end)
