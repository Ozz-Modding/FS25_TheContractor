-- 265, TheContractorFields: a farmland's field given the shape the ground
-- has now (fieldsWorld).

local fieldsWorld = dofile("tests/fieldsWorld.lua")
local setup, rect = fieldsWorld.setup, fieldsWorld.rect
local OWNED, BARE, FARMERS, LET = 1, 2, 3, 4
local FARM = 1

test("a smaller field takes its new shape in place, keeping its id", function()
    local world = setup()
    local field = g_fieldManager:getFieldById(OWNED)
    world.ground[OWNED] = rect(10, 10, 60, 90)
    local answer = world:recalculate(OWNED)
    assertEquals(answer.result, "changed")
    assertNear(answer.beforeHa, 0.64, 0.0001)
    assertNear(answer.afterHa, 0.4, 0.0001)
    assertEquals(g_fieldManager:getFieldById(OWNED), field)
    assertEquals(#g_fieldManager:getFields(), 3)
    assertEquals(field:getId(), OWNED)
    assertNear(field:getAreaHa(), 0.4, 0.0001)
    assertNear(field.posX, 35, 0.001)
    assertEquals(#field.densityMapPolygon.points, 4, "a new polygon, not the old one added to")
    assertEquals(field.nameIndicator, nil, "its number goes in its centre")
    assertEquals(world.farmlands[OWNED].field, field)
    assertEquals(world.statesRead[1], field)
    assertEquals(world.maskRefreshes, 1)
end)

test("a bigger one too, its number centred though the map's own spot is still on it", function()
    local world = setup()
    local field = g_fieldManager:getFieldById(OWNED)
    assertTrue(field.nameIndicator ~= nil)
    world.ground[OWNED] = rect(10, 10, 98, 90)
    assertNear(world:recalculate(OWNED).afterHa, 0.704, 0.0001)
    assertEquals(field.nameIndicator, nil)
    assertNear(field.posX, 54, 0.001)
end)

test("a field ploughed on bare land is a field like any other", function()
    local world = setup()
    world.ground[BARE] = rect(20, 20, 70, 60)
    local answer = world:recalculate(BARE)
    assertEquals(answer.result, "new")
    assertNear(answer.afterHa, 0.2, 0.0001)
    local field = g_fieldManager:getFieldById(BARE)
    assertEquals(field:getId(), BARE)
    assertEquals(g_fieldManager:getFields()[4], field)
    assertEquals(world.farmlands[BARE].field, field)
    assertTrue(field.isMissionAllowed)

    -- And again, changed: still the one field.
    world.ground[BARE] = rect(20, 20, 80, 60)
    assertEquals(world:recalculate(BARE).result, "changed")
    assertEquals(#g_fieldManager:getFields(), 4)
end)

test("an untouched field, or no field ground, changes nothing", function()
    local world = setup()
    local field = g_fieldManager:getFieldById(OWNED)
    local nodes = field.polygonPoints
    assertEquals(world:recalculate(OWNED).result, "same")
    world.ground[OWNED] = nil
    assertEquals(world:recalculate(OWNED).result, "none")
    assertEquals(world:recalculate(BARE).result, "none")
    assertEquals(field.polygonPoints, nodes)
    assertEquals(#world.sent, 0)
    assertEquals(next(world.fields.outlines), nil)
end)

test("asked again with nothing done since, nothing changes; put back, the map's own returns", function()
    local world = setup()
    local field = g_fieldManager:getFieldById(OWNED)
    local nodes, indicator = field.polygonPoints, field.nameIndicator
    world.ground[OWNED] = rect(10, 10, 60, 90)
    world:recalculate(OWNED)
    assertEquals(world:recalculate(OWNED).result, "same")
    assertEquals(#world.sent, 1)

    local ours = field.polygonPoints
    world.ground[OWNED] = rect(10, 10, 90, 90)
    assertEquals(world:recalculate(OWNED).result, "changed")
    assertEquals(field.polygonPoints, nodes)
    assertEquals(field.nameIndicator, indicator)
    assertEquals(field.densityMapPolygon.isMaps, true)
    assertNear(field:getAreaHa(), 0.64, 0.0001)
    assertEquals(world.nodes[ours[1]], nil, "our nodes are gone")
    assertEquals(world.sent[2].changes[1].points, nil)
    assertEquals(next(world.fields.outlines), nil, "nothing to save")
end)

test("a small hole is always taken out, and its slit isn't an edge", function()
    local world = setup()
    local whole, pond = rect(10, 10, 90, 90), rect(40, 40, 52, 52)
    world.ground[OWNED] = function(x, z) return whole(x, z) and not pond(x, z) end
    assertEquals(world:recalculate(OWNED).result, "changed")
    local field = g_fieldManager:getFieldById(OWNED)
    assertNear(field:getAreaHa(), 0.64 - 0.0144, 0.0001)
    local count = 0
    for _ in pairs(field.tcSlits) do
        count = count + 1
    end
    assertEquals(count, 2, "out and back")

    world:load("src/util/TCJoyriderRuts.lua")
    local boundary = TCJoyriderRuts.getFieldBoundary(field)
    local onSlit
    for i in pairs(boundary.slits) do
        local a, b = boundary[i], boundary[i % #boundary + 1]
        onSlit = { (a[1] + b[1]) / 2, (a[2] + b[2]) / 2 }
    end
    assertTrue(TCJoyriderRuts.getDistanceToBoundary(onSlit[1], onSlit[2], boundary) > 5)
end)

test("what's refused, and nothing's changed", function()
    local function refused(expected, prepare, farmlandId)
        local world = setup()
        world.ground[OWNED] = rect(10, 10, 60, 90)
        prepare(world)
        assertEquals(world:recalculate(farmlandId or OWNED).problem, expected)
        assertEquals(#world.sent, 0, expected)
    end
    refused("noPermission", function(world) world.mayManage = false end)
    refused("noPermission", function(world) world.player = nil end)
    refused("notYours", function() end, FARMERS)
    refused("inUse", function(world) world.protected[OWNED] = true end)
    refused("fieldTasks", function()
        g_fieldManager.updateTasks = { { getField = function() return g_fieldManager:getFieldById(OWNED) end } }
    end)
    refused("fieldTasks", function()
        g_fieldManager.currentUpdateTask = { getField = function() return g_fieldManager:getFieldById(OWNED) end }
    end)
end)

test("one at a time, and a job taken on meanwhile stops it", function()
    local world = setup()
    world.ground[OWNED] = rect(10, 10, 60, 90)
    TCRecalculateFieldsEvent.newRequest(OWNED):run(world.connection)
    TCRecalculateFieldsEvent.newRequest(BARE):run(world.connection)
    assertEquals(world.answers[1].problem, "busy")
    world.protected[OWNED] = true
    world.fields:update()
    assertEquals(world.answers[2].problem, "inUse")
    assertEquals(#world.sent, 0)
end)

test("paused, it's done at once, as no updates come", function()
    local world = setup()
    g_currentMission.paused = true
    TCRecalculateFieldsEvent.newRequest(OWNED):run(world.connection)
    assertEquals(world.answers[1].result, "same")
end)

test("land the farm's let is its own to recalculate, a farmer's isn't", function()
    local world = setup()
    assertEquals(world:recalculate(LET).result, "same")
    assertTrue(not TheContractorFields.isFarmsLand(2, LET))
    assertTrue(not TheContractorFields.isFarmsLand(FARM, FARMERS))
    assertTrue(not TheContractorFields.isFarmsLand(0, FARMERS), "nobody's land isn't a spectator's")
end)

test("saved, the outlines are back before vanilla reads its fields", function()
    local world = setup()
    world.ground[OWNED], world.ground[BARE] = rect(10, 10, 60, 90), rect(20, 20, 70, 60)
    world:recalculate(OWNED)
    world:recalculate(BARE)
    local xml = {}
    world.fields:saveToXmlFile(xml)

    world = setup()
    TheContractorFields.installHooks()
    world.fields:loadFromXMLFile(xml)
    assertEquals(#g_fieldManager:getFields(), 3, "not until the map's fields are there")
    g_fieldManager:loadFromXMLFile("fields.xml")
    assertEquals(world.fieldsRead, 4)
    assertNear(g_fieldManager:getFieldById(OWNED):getAreaHa(), 0.4, 0.0001)
    assertNear(g_fieldManager:getFieldById(BARE):getAreaHa(), 0.2, 0.0001)
    world.fields:applySaved()
    assertEquals(#g_fieldManager:getFields(), 4, "once only")
end)

test("a saved outline whose farmland is gone is dropped", function()
    local world = setup()
    world.fields.savedOutlines = { [99] = { { x = 0, z = 0 }, { x = 9, z = 0 }, { x = 9, z = 9 } } }
    world.fields:applySaved()
    assertEquals(#world.warnings, 1)
    assertEquals(next(world.fields.outlines), nil)
end)

test("a client has the outlines it's sent, joining or as they change", function()
    local world = setup()
    world.ground[OWNED], world.ground[BARE] = rect(10, 10, 60, 90), rect(20, 20, 70, 60)
    world:recalculate(OWNED)
    world:recalculate(BARE)
    local joining, change, answer = world:newStream(), world:newStream(), world:newStream()
    world.fields:writeInitialClientState(joining)
    world.sent[1]:writeStream(change)
    TCRecalculateFieldsEvent.newAnswer(world.answers[1]):writeStream(answer)

    world = setup()
    world.fields:readInitialClientState(joining)
    assertNear(g_fieldManager:getFieldById(OWNED):getAreaHa(), 0.4, 0.0001)
    assertNear(g_fieldManager:getFieldById(BARE):getAreaHa(), 0.2, 0.0001)

    world = setup()
    local fromServer = { getIsServer = function() return true end }
    TCRecalculateFieldsEvent.emptyNew():readStream(change, fromServer)
    assertNear(g_fieldManager:getFieldById(OWNED):getAreaHa(), 0.4, 0.0001)
    local got
    world.fields.onAnswer = function(_, read) got = read end
    TCRecalculateFieldsEvent.emptyNew():readStream(answer, fromServer)
    assertEquals(got.result, "changed")
    assertNear(got.afterHa, 0.4, 0.0001)
end)
