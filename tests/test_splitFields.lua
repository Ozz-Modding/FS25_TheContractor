-- 266: several fields on one farmland (TheContractorFields, TCFieldIds).

local fieldsWorld = dofile("tests/fieldsWorld.lua")
local setup, rect = fieldsWorld.setup, fieldsWorld.rect
local OWNED, BARE = 1, 2
local FARM = 1
local OWNED_B, OWNED_C = 100001, 200001

-- The owned field, less some strips.
local function without(...)
    local whole, gaps = rect(10, 10, 90, 90), { ... }
    return function(x, z)
        for _, gap in ipairs(gaps) do
            if gap(x, z) then
                return false
            end
        end
        return whole(x, z)
    end
end

-- A track up the field: 24 m of it left on one side, 50 m on the other.
local TRACK = rect(34, 0, 40, 100)

local function split(world)
    world.ground[OWNED] = without(TRACK)
    return world:recalculate(OWNED)
end

local function getArea(fieldId)
    return g_fieldManager:getFieldById(fieldId):getAreaHa()
end

local function getAnswerIds(answer)
    local ids = {}
    for i, field in ipairs(answer.fields) do
        ids[i] = tostring(field.fieldId)
    end
    return table.concat(ids, " ")
end

test("an extra field's id gives its farmland, letter and name, with no field there", function()
    setup()
    assertEquals(TCFieldIds.getExtraId(12, 1), 100012)
    assertEquals(TCFieldIds.getFarmlandId(100012), 12)
    assertEquals(TCFieldIds.getLetterIndex(100012), 1)
    assertTrue(TCFieldIds.isExtra(100012) and not TCFieldIds.isExtra(12))
    assertEquals(TCFieldIds.getName(100012), "12b")
    assertEquals(TCFieldIds.getName(200012), "12c")
    assertEquals(TCFieldIds.getName(12), "12")
    assertEquals(TCFieldIds.getLetters(25), "z")
    assertEquals(TCFieldIds.getLetters(26), "aa")
    for _, id in ipairs({ 12, 100012, 2500012, 2600012, 5300012 }) do
        assertEquals(TCFieldIds.parse(TCFieldIds.getName(id)), id)
    end
    assertEquals(TCFieldIds.parse("12a"), nil)
    assertEquals(TCFieldIds.parse("auto"), nil)
    local ids = { 13, 200012, 12, 100012 }
    table.sort(ids, TCFieldIds.isBefore)
    assertEquals(table.concat(ids, " "), "12 100012 200012 13")
end)

test("a field cut in two: the biggest part keeps its number, the other's a field too", function()
    local world = setup()
    local main = g_fieldManager:getFieldById(OWNED)
    main.grassMissionOnly = true
    local answer = split(world)
    assertEquals(answer.result, "changed")
    assertNear(answer.beforeHa, 0.64, 0.0001)
    assertNear(answer.afterHa, 0.592, 0.0001)
    assertEquals(getAnswerIds(answer), "1 100001")
    assertEquals(#TheContractorFields.getAnswerParts(answer), 3)

    assertEquals(g_fieldManager:getFieldById(OWNED), main)
    assertNear(getArea(OWNED), 0.4, 0.0001)
    local extra = g_fieldManager:getFieldById(OWNED_B)
    assertNear(extra:getAreaHa(), 0.192, 0.0001)
    assertEquals(extra:getId(), OWNED_B)
    assertEquals(extra:getName(), "1b")
    assertEquals(extra:getFarmland(), world.farmlands[OWNED])
    assertEquals(extra:getOwner(), FARM)
    assertTrue(extra.grassMissionOnly)
    assertEquals(#g_fieldManager:getFields(), 4)
    assertEquals(world.farmlands[OWNED].field, main, "vanilla's one is still the main one")
    assertEquals(#world.labels, 1)
    assertEquals(world.labels[1].name, "1b")
    assertNear(world.labels[1].x, 22, 0.01)
end)

test("a 265 save's cut field gets its other half the next time", function()
    local world = setup()
    world.ground[OWNED] = rect(40, 10, 90, 90)
    world:recalculate(OWNED)
    assertEquals(getAnswerIds(split(world)), "1 100001")
end)

test("recalculated with the sizes swapped, the numbers stay where they were", function()
    local world = setup()
    split(world)
    local extra = g_fieldManager:getFieldById(OWNED_B)
    world.ground[OWNED] = without(rect(34, 0, 70, 100))
    assertEquals(world:recalculate(OWNED).result, "changed")
    assertNear(getArea(OWNED), 0.16, 0.0001)
    assertNear(getArea(OWNED_B), 0.192, 0.0001)
    assertEquals(g_fieldManager:getFieldById(OWNED_B), extra)
    assertEquals(#world.sent[2].changes, 1, "only the one that changed")
    assertEquals(world:recalculate(OWNED).result, "same")
end)

test("joined back up it's the main field's, even if the extra had more of it", function()
    local world = setup()
    split(world)
    world.ground[OWNED] = without(rect(34, 0, 70, 100))
    world:recalculate(OWNED)
    local extra = g_fieldManager:getFieldById(OWNED_B)
    local nodes = extra.polygonPoints
    local label = world.labels[1]
    world.ground[OWNED] = rect(10, 10, 90, 90)
    local answer = world:recalculate(OWNED)
    assertEquals(getAnswerIds(answer), "1")
    assertNear(getArea(OWNED), 0.64, 0.0001)
    assertEquals(g_fieldManager:getFieldById(OWNED_B), nil)
    assertEquals(#g_fieldManager:getFields(), 3)
    assertEquals(#world.labels, 0)
    assertTrue(label.isDeleted)
    assertEquals(world.nodes[nodes[1]], nil)
    assertEquals(world.fieldsDeleted, 1)
    assertEquals(next(world.fields.outlines), nil)
    assertEquals(TCFieldIds.getName(OWNED_B), "1b", "a finished job can still say where it was")
end)

test("a letter's never used twice, saved or not", function()
    local world = setup()
    split(world)
    world.ground[OWNED] = rect(10, 10, 90, 90)
    world:recalculate(OWNED)
    local xml = {}
    world.fields:saveToXmlFile(xml)

    world = setup()
    world.fields:loadFromXMLFile(xml)
    world.fields:applySaved()
    assertEquals(getAnswerIds(split(world)), "1 200001")
end)

test("the main field's ground gone, it takes the biggest part left", function()
    local world = setup()
    split(world)
    world.ground[OWNED] = rect(10, 10, 34, 90)
    local answer = world:recalculate(OWNED)
    assertEquals(getAnswerIds(answer), "1")
    assertNear(getArea(OWNED), 0.192, 0.0001)
    assertEquals(#world.labels, 0)
end)

test("a part cut again, and a new patch beside it, are new letters", function()
    local world = setup()
    split(world)
    world.ground[OWNED] = without(TRACK, rect(40, 40, 100, 46))
    assertEquals(getAnswerIds(world:recalculate(OWNED)), "1 100001 200001")
    assertNear(getArea(OWNED), 0.22, 0.0001)
    assertNear(getArea(OWNED_C), 0.15, 0.0001)
end)

test("bare land ploughed in two parts is two fields", function()
    local world = setup()
    local left, right = rect(10, 10, 40, 90), rect(50, 10, 90, 90)
    world.ground[BARE] = function(x, z) return left(x, z) or right(x, z) end
    local answer = world:recalculate(BARE)
    assertEquals(answer.result, "new")
    assertEquals(getAnswerIds(answer), "2 100002")
    assertNear(getArea(BARE), 0.32, 0.0001)
    assertEquals(world.farmlands[BARE].field, g_fieldManager:getFieldById(BARE))
end)

test("a job or vanilla's work on either part stops it being recalculated", function()
    local world = setup()
    split(world)
    world.protected[OWNED_B] = true
    assertEquals(world:recalculate(OWNED).problem, "inUse")
    world.protected[OWNED_B] = nil
    local extra = g_fieldManager:getFieldById(OWNED_B)
    g_fieldManager.updateTasks = { { getField = function() return extra end } }
    assertEquals(world:recalculate(OWNED).problem, "fieldTasks")
end)

test("a job on one part keeps the whole farmland from being leased or sold", function()
    local world = setup()
    split(world)
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    world:load("src/business/LandLeases.lua")
    assertTrue(not TheContractorLandLeases.isLandInUse(OWNED))
    world.protected[OWNED_B] = true
    assertTrue(TheContractorLandLeases.isLandInUse(OWNED))
    assertEquals((TheContractorLandLeases.getFieldsText(OWNED)), "1, 1b")
end)

test("a job on one part gives access to that part only", function()
    local world = setup()
    split(world)
    world:load("src/util/TCJoyriderRuts.lua")
    MissionManager = { getIsMissionWorkAllowed = function() return false end }
    world:load("src/util/TCFieldAccess.lua")
    TCFieldAccess.isJobWorkable = function() return true end
    TCFieldAccess.isOnPlayerField = function() return false end
    TCFieldAccess.getWorkAreaTypeSet = function() return {} end
    g_farmManager.getFarms = function() return { { farmId = 2 } } end
    g_currentMission.TheContractor.Jobs.getAllJobs = function() return { { fieldId = OWNED_B, jobType = "sow" } } end
    TCFieldAccess.refresh()
    assertTrue(TCFieldAccess.isJobSiteAt(2, 20, 50))
    assertTrue(not TCFieldAccess.isJobSiteAt(2, 60, 50))
    assertTrue(TCFieldAccess.isJobFarmland(world.farmlands[OWNED]), "the land's not for sale meanwhile")
end)

test("land by one part is that part's, not the other's", function()
    local world = setup()
    world:load("src/util/TCJoyriderRuts.lua")
    local main = g_fieldManager:getFieldById(OWNED)
    assertTrue(TCFieldIds.isOnFieldsLand(main, 2, 50))
    split(world)
    local extra = g_fieldManager:getFieldById(OWNED_B)
    assertTrue(TCFieldIds.isOnFieldsLand(extra, 2, 50) and not TCFieldIds.isOnFieldsLand(main, 2, 50))
    assertTrue(TCFieldIds.isOnFieldsLand(main, 95, 50) and not TCFieldIds.isOnFieldsLand(extra, 95, 50))
    assertTrue(not TCFieldIds.isOnFieldsLand(extra, 102, 50), "another farmland")
end)

test("its label takes the farmland's owner and colours", function()
    local world = setup()
    TheContractorFields.installHooks()
    split(world)
    assertEquals(world.labels[1].farmId, FARM)
    local farmlandsOwn = FarmlandHotspot.new()
    farmlandsOwn:setFarmland(world.farmlands[OWNED])
    farmlandsOwn:setOwnerFarmId(3)
    assertEquals(world.labels[1].farmId, 3)
end)

test("saved, both parts are back before vanilla reads its fields", function()
    local world = setup()
    split(world)
    local xml = {}
    world.fields:saveToXmlFile(xml)

    world = setup()
    TheContractorFields.installHooks()
    world.fields:loadFromXMLFile(xml)
    g_fieldManager:loadFromXMLFile("fields.xml")
    assertEquals(world.fieldsRead, 4)
    assertNear(getArea(OWNED), 0.4, 0.0001)
    assertNear(getArea(OWNED_B), 0.192, 0.0001)
    assertEquals(#world.labels, 1)
    world.fields:delete()
    assertEquals(#world.labels, 0)
end)

test("a client has both parts, joining or as they're split and joined", function()
    local world = setup()
    split(world)
    local joining, change, joinedUp, answer = world:newStream(), world:newStream(), world:newStream(), world:newStream()
    world.fields:writeInitialClientState(joining)
    world.sent[1]:writeStream(change)
    TCRecalculateFieldsEvent.newAnswer(world.answers[1]):writeStream(answer)
    world.ground[OWNED] = rect(10, 10, 90, 90)
    world:recalculate(OWNED)
    world.sent[2]:writeStream(joinedUp)

    world = setup()
    world.fields:readInitialClientState(joining)
    assertNear(getArea(OWNED_B), 0.192, 0.0001)

    world = setup()
    local fromServer = { getIsServer = function() return true end }
    TCRecalculateFieldsEvent.emptyNew():readStream(change, fromServer)
    assertNear(getArea(OWNED), 0.4, 0.0001)
    assertNear(getArea(OWNED_B), 0.192, 0.0001)
    local got
    world.fields.onAnswer = function(_, read) got = read end
    TCRecalculateFieldsEvent.emptyNew():readStream(answer, fromServer)
    assertEquals(getAnswerIds(got), "1 100001")
    TCRecalculateFieldsEvent.emptyNew():readStream(joinedUp, fromServer)
    assertEquals(g_fieldManager:getFieldById(OWNED_B), nil)
    assertNear(getArea(OWNED), 0.64, 0.0001)
end)
