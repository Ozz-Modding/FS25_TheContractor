-- The show's drop-off zone trailer (TCShowDisplayTrailer): put out once
-- the showground's dressed as the show, in the first end bay that's free;
-- taken away when the dressing goes or changes; a load landing after it's
-- taken away dropped; known on any machine by its owner.

local function makeScene(dressing, seed)
    local rect = { cx = 100, cz = 50, angle = 0, halfU = 60, halfV = 30 }
    local entrance = { x = rect.cx + rect.halfU + 10, z = rect.cz }
    local layout = TCAuctionLayout.layOutOpenRect(rect, entrance)
    local scene = TCAuctionLayout.getScene(layout, entrance, seed or 99)
    scene.dressing = dressing or "show"
    return scene
end

-- A fake engine: the scene, which bays are taken, and what was spawned and
-- deleted. Spawns land when the test says (land).
local function setup()
    local world = stubs.install()
    world:load("src/util/TCAuctionCrowd.lua")
    world:load("src/util/TCAuctionLayout.lua")
    world:load("src/util/TCAuctionScene.lua")
    world:load("src/util/TCShowScene.lua")
    world:load("src/util/TCShowDisplayTrailer.lua")
    TCShowDisplayTrailer.reset()
    local fake = { scene = nil, taken = {}, spawns = {}, deleted = {}, live = {}, model = { name = "trailer" },
        nextId = 500 }
    TCShowDisplayTrailer.ENGINE = {
        getScene = function()
            return fake.scene
        end,
        exists = function(id)
            return fake.live[id] == true
        end,
        isBayTaken = function(_, bay)
            return fake.taken[bay] == true
        end,
        pickModel = function()
            return fake.model
        end,
        spawn = function(storeItem, spot, generation)
            table.insert(fake.spawns, { storeItem = storeItem, spot = spot, generation = generation })
        end,
        deleteVehicle = function(id)
            fake.live[id] = nil
            table.insert(fake.deleted, id)
        end,
    }
    -- The last spawn lands (ok false: it didn't load). Returns its id.
    function fake.land(ok)
        local spawn = fake.spawns[#fake.spawns]
        local id = nil
        if ok ~= false then
            id = fake.nextId
            fake.nextId = fake.nextId + 1
            fake.live[id] = true
        end
        TCShowDisplayTrailer.onSpawned(id, spawn.generation)
        return id
    end
    return world, fake
end

test("put out in the first end bay once the show's dressed, once", function()
    local _, fake = setup()
    TCShowDisplayTrailer.check()
    assertEquals(#fake.spawns, 0, "nothing without a scene")
    fake.scene = makeScene()
    TCShowDisplayTrailer.check()
    assertEquals(#fake.spawns, 1)
    local first = TCShowScene.getDisplayTrailerSpots(fake.scene)[1]
    assertEquals(fake.spawns[1].spot.bay, first.bay)
    assertEquals(fake.spawns[1].storeItem, fake.model)
    TCShowDisplayTrailer.check()
    assertEquals(#fake.spawns, 1, "not again while it loads")
    local id = fake.land()
    TCShowDisplayTrailer.check()
    assertEquals(#fake.spawns, 1, "not again while it's out")
    assertEquals(TCShowDisplayTrailer.vehicleId, id)
end)

test("the other end bay when the first is taken; waits while both are", function()
    local _, fake = setup()
    fake.scene = makeScene()
    local spots = TCShowScene.getDisplayTrailerSpots(fake.scene)
    fake.taken[spots[1].bay] = true
    fake.taken[spots[2].bay] = true
    TCShowDisplayTrailer.check()
    assertEquals(#fake.spawns, 0, "both taken: waits")
    fake.taken[spots[2].bay] = nil
    TCShowDisplayTrailer.check()
    assertEquals(#fake.spawns, 1)
    assertEquals(fake.spawns[1].spot.bay, spots[2].bay)
end)

test("taken away when the dressing goes, and put out afresh for a new one", function()
    local _, fake = setup()
    fake.scene = makeScene()
    TCShowDisplayTrailer.check()
    local id = fake.land()
    fake.scene = makeScene("auction")
    TCShowDisplayTrailer.check()
    assertEquals(fake.deleted[1], id, "another kind's day")
    assertEquals(TCShowDisplayTrailer.vehicleId, nil)
    assertEquals(#fake.spawns, 1)
    fake.scene = makeScene("show", 7)
    TCShowDisplayTrailer.check()
    assertEquals(#fake.spawns, 2, "a new show's dressing")
    local second = fake.land()
    fake.scene = makeScene("show", 8)
    TCShowDisplayTrailer.check()
    assertEquals(fake.deleted[2], second, "the dressing changed")
    assertEquals(#fake.spawns, 3)
end)

test("a load landing after it's taken away is dropped", function()
    local _, fake = setup()
    fake.scene = makeScene()
    TCShowDisplayTrailer.check()
    fake.scene = nil
    TCShowDisplayTrailer.check()
    local id = fake.land()
    assertEquals(TCShowDisplayTrailer.vehicleId, nil)
    assertEquals(fake.deleted[1], id)
end)

test("one that won't load isn't tried again for that dressing; one deleted under it is put back", function()
    local _, fake = setup()
    fake.scene = makeScene()
    TCShowDisplayTrailer.check()
    fake.land(false)
    TCShowDisplayTrailer.check()
    assertEquals(#fake.spawns, 1, "not tried again")
    fake.scene = makeScene("show", 7)
    TCShowDisplayTrailer.check()
    assertEquals(#fake.spawns, 2, "tried for a new dressing")
    local id = fake.land()
    fake.live[id] = nil
    TCShowDisplayTrailer.check()
    assertEquals(#fake.spawns, 3, "put back")
end)

test("no livestock trailer in the store: none, and not asked again", function()
    local _, fake = setup()
    fake.model = nil
    fake.scene = makeScene()
    TCShowDisplayTrailer.check()
    assertEquals(#fake.spawns, 0)
    fake.model = { name = "trailer" }
    TCShowDisplayTrailer.check()
    assertEquals(#fake.spawns, 0)
end)

test("known by its owner: a livestock trailer that's nobody's", function()
    local world = setup()
    local display = world:addVehicle({ name = "display", farmId = AccessHandler.NOBODY })
    local mine = world:addVehicle({ name = "mine", farmId = 1 })
    local lot = world:addVehicle({ name = "lot", farmId = AccessHandler.EVERYONE })
    local tractor = world:addVehicle({ name = "tractor", farmId = AccessHandler.NOBODY })
    for _, vehicle in ipairs({ display, mine, lot }) do
        vehicle.spec_livestockTrailer = {}
    end
    assertTrue(TCShowDisplayTrailer.isDisplayTrailer(display))
    assertTrue(not TCShowDisplayTrailer.isDisplayTrailer(mine))
    assertTrue(not TCShowDisplayTrailer.isDisplayTrailer(lot))
    assertTrue(not TCShowDisplayTrailer.isDisplayTrailer(tractor), "not a livestock trailer")
    assertTrue(not TCShowDisplayTrailer.isDisplayTrailer(nil))
end)
