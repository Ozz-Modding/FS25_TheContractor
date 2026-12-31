-- The crowd's noise (TCCrowdSound): the box round a dressed site takes in
-- everything put down on it, turned with the scene; a protest gets a circle
-- round each group; the level is full inside a place and fades to nothing
-- over its buffer; the loudest place wins; and the site's only heard while
-- its crowd's there, a protest only once it's out.

local function setup()
    local world = stubs.install()
    world:load("src/util/TCAuctionCrowd.lua")
    world:load("src/util/TCAuctionLayout.lua")
    world:load("src/util/TCAuctionScene.lua")
    world:load("src/util/TCShowScene.lua")
    world:load("src/util/TCCrowdSound.lua")
    return world
end

local function makeScene(angle, dressing)
    local rect = { cx = 100, cz = 50, angle = angle or 0, halfU = 60, halfV = 30 }
    local cosA, sinA = math.cos(rect.angle), math.sin(rect.angle)
    local entrance = { x = rect.cx + cosA * (rect.halfU + 10), z = rect.cz + sinA * (rect.halfU + 10) }
    local layout = TCAuctionLayout.layOutOpenRect(rect, entrance)
    local scene = TCAuctionLayout.getScene(layout, entrance, 7)
    scene.dressing = dressing
    return scene
end

test("the site's box takes in every prop and spot, in the scene's frame", function()
    setup()
    for _, angle in ipairs({ 0, 0.7 }) do
        local scene = makeScene(angle, "show")
        local dressed = TCAuctionScene.layOut(scene)
        local box = TCCrowdSound.getSiteBox(scene, dressed)
        assertTrue(box ~= nil, "a box")
        for _, item in ipairs(dressed.props) do
            assertEquals(TCCrowdSound.getBoxDistance(box, item.x, item.z), 0)
        end
        for _, item in ipairs(dressed.spots) do
            assertEquals(TCCrowdSound.getBoxDistance(box, item.x, item.z), 0)
        end
        -- Turned with the scene: a point 10 m past its +u edge, along u.
        local u = box.uMax + 10
        local x = scene.cx + u * math.cos(angle) - 0 * math.sin(angle)
        local z = scene.cz + u * math.sin(angle) + 0 * math.cos(angle)
        assertTrue(box.vMin <= 0 and box.vMax >= 0, "the middle line crosses the box")
        assertNear(TCCrowdSound.getBoxDistance(box, x, z), 10, 0.001)
    end
end)

test("nothing put down, no box", function()
    setup()
    assertEquals(TCCrowdSound.getSiteBox(makeScene(0), { props = {}, spots = {} }), nil)
    assertEquals(TCCrowdSound.getSiteBox(nil, nil), nil)
end)

test("a protest gets a circle round each group's people", function()
    setup()
    local circles = TCCrowdSound.getGroupCircles({
        { x = 0, z = 0, group = 1 }, { x = 4, z = 0, group = 1 },
        { x = 100, z = 100, group = 2 },
    })
    assertEquals(#circles, 2)
    assertNear(circles[1].x, 2, 0.001)
    assertNear(circles[1].radius, 2, 0.001)
    assertNear(circles[2].x, 100, 0.001)
    assertEquals(circles[2].radius, 0)
end)

test("full inside, fading evenly to nothing over the buffer", function()
    setup()
    assertEquals(TCCrowdSound.getLevel(0, 40), 1)
    assertNear(TCCrowdSound.getLevel(10, 40), 0.75, 0.001)
    assertEquals(TCCrowdSound.getLevel(40, 40), 0)
    assertEquals(TCCrowdSound.getLevel(80, 40), 0)
end)

test("the loudest place wins, weighted", function()
    setup()
    local areas = {
        { circle = { x = 0, z = 0, radius = 5 }, buffer = 30, weight = 0.6 },
        { box = { cx = 100, cz = 0, angle = 0, uMin = -10, uMax = 10, vMin = -10, vMax = 10 }, buffer = 40,
            weight = 1 },
    }
    assertNear(TCCrowdSound.getTarget(areas, 0, 0), 0.6, 0.001)
    assertNear(TCCrowdSound.getTarget(areas, 100, 5), 1, 0.001)
    assertNear(TCCrowdSound.getTarget(areas, 70, 0), 0.5, 0.001)
    assertEquals(TCCrowdSound.getTarget(areas, 40, 200), 0)
    assertEquals(TCCrowdSound.getTarget({}, 0, 0), 0)
end)

test("the site only while its crowd's there, a protest only once it's out", function()
    setup()
    local box = { cx = 0, cz = 0, angle = 0, uMin = -1, uMax = 1, vMin = -1, vMax = 1 }
    TCAuctionProps = { active = { crowdBox = box } }
    TCProtestCrowd = { active = {}, isStaying = function(entry, n) return entry.left ~= n end }
    TCAuctionCrowd.active = nil
    assertEquals(#TCCrowdSound.getAreas(), 0)
    TCAuctionCrowd.active = { share = 0.05 }
    assertEquals(#TCCrowdSound.getAreas(), 0)
    TCAuctionCrowd.active = { share = 0.5 }
    local areas = TCCrowdSound.getAreas()
    assertEquals(#areas, 1)
    assertEquals(areas[1].weight, 0.5)

    TCAuctionCrowd.active = nil
    local entry = { isOut = false, people = { { x = 0, z = 0, group = 1 }, { x = 50, z = 0, group = 2 } } }
    TCProtestCrowd.active[1] = entry
    assertEquals(#TCCrowdSound.getAreas(), 0)
    entry.isOut = true
    assertEquals(#TCCrowdSound.getAreas(), 2)
    entry.left = 1
    assertEquals(#TCCrowdSound.getAreas(), 1, "one that's been sent off is quiet")
end)
