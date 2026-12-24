-- TCDoghouse (223): finding the farm's dog house, what's within its guard,
-- the rate factor, the seen-off roll and its message. Its effect on the
-- thefts is in test_theft.lua and test_dieselTheft.lua.

local function setup()
    local world = stubs.install()
    getWorldTranslation = function(node)
        return node.x, 0, node.z
    end
    world.doghouses, world.messages = {}, {}
    g_currentMission.getDoghouse = function(_, farmId)
        return world.doghouses[farmId]
    end
    -- The mod's globals, once a test loads it (addKennel).
    TheContractorDrivers = { getModEnv = function(modName)
        return modName == TCProDogLife.MOD_NAME and world.dogMod or nil
    end }
    world:load("src/util/TCConsole.lua")
    world:load("src/util/TCProDogLife.lua")
    world:load("src/util/TCDoghouse.lua")

    local tc = g_currentMission.TheContractor
    tc.Inbox = {
        registerMessageKind = function(_, kind, definition)
            world.kind = { key = kind, definition = definition }
        end,
        postMessage = function(_, farmId, kind, titleKey, bodyKey, args, actions, payload)
            table.insert(world.messages, { farmId = farmId, kind = kind, titleKey = titleKey, bodyKey = bodyKey,
                args = args, payload = payload })
        end,
    }

    -- def: { farmId, x, z, dogName, noSpawnNode }
    function world:addDoghouse(def)
        local doghouse = {
            rootNode = { x = def.x or 0, z = def.z or 0 },
            dog = def.dogName ~= false and { name = def.dogName or "Rex" } or nil,
        }
        if not def.noSpawnNode then
            local spawnNode = { x = (def.x or 0) + 2, z = def.z or 0 }
            function doghouse:getSpawnNode() return spawnNode end
        end
        function doghouse:getDog() return self.dog end
        self.doghouses[def.farmId or 1] = doghouse
        return doghouse
    end

    -- Pro Dog Life (255). def: { farmId, x, z, name, breed, age, dead, noDog,
    -- mode, run }
    function world:addKennel(def)
        self.dogMod = self.dogMod or {
            PDLKennel = { kennels = {}, getSpec = function(kennel) return kennel.spec end },
            PDLCare = { ADULT_AT = 10 },
        }
        local kennel = {
            rootNode = { x = def.x or 0, z = def.z or 0 },
            nameCustom = def.name,
            spec = { breed = def.breed or "kangal", age = def.age or 24, dead = def.dead or false,
                dog = not def.noDog and { mode = def.mode or "home", runRef = def.run } or nil },
        }
        function kennel:getOwnerFarmId() return def.farmId or 1 end
        self.dogMod.PDLKennel.kennels[kennel] = true
        return kennel
    end

    return world, tc
end

test("without a dog house nothing is guarded", function()
    local world = setup()
    assertEquals(TCDoghouse.get(1), nil, "none")
    assertEquals(#TCDoghouse.getGuards(1), 0, "nowhere")
    assertTrue(not TCDoghouse.isGuardedAt(1, 0, 0), "not guarded")
    assertTrue(not TCDoghouse.isVehicleGuarded(1, { rootNode = { x = 0, z = 0 } }), "no vehicle guarded")

    g_currentMission.getDoghouse = nil
    assertEquals(TCDoghouse.get(1), nil, "a mission without dog houses")
    world:addDoghouse({ farmId = 1 })
    assertEquals(TCDoghouse.get(1), nil, "still none")
end)

test("the dog guards its radius round the kennel's spawn node, for its own farm only", function()
    local world = setup()
    world:addDoghouse({ farmId = 1, x = 100, z = 50 })

    local guard = TCDoghouse.getGuards(1)[1]
    local x, z = guard.x, guard.z
    assertEquals(x, 102, "the spawn node's x")
    assertEquals(z, 50, "the spawn node's z")
    assertTrue(TCDoghouse.isGuardedAt(1, 102 + TCDoghouse.GUARD_RADIUS, 50), "on the edge")
    assertTrue(not TCDoghouse.isGuardedAt(1, 102 + TCDoghouse.GUARD_RADIUS + 1, 50), "just past it")
    assertTrue(TCDoghouse.isVehicleGuarded(1, { rootNode = { x = 150, z = 90 } }), "a vehicle near it")
    assertTrue(not TCDoghouse.isVehicleGuarded(1, { rootNode = nil }), "a vehicle with no node")
    assertTrue(not TCDoghouse.isGuardedAt(2, 102, 50), "another farm's yard isn't guarded by it")
end)

test("without a spawn node the placeable's own position is used", function()
    local world = setup()
    world:addDoghouse({ farmId = 1, x = 10, z = 20, noSpawnNode = true })
    local guard = TCDoghouse.getGuards(1)[1]
    local x, z = guard.x, guard.z
    assertEquals(x, 10, "x")
    assertEquals(z, 20, "z")
end)

test("a sold dog house guards nothing", function()
    local world = setup()
    world:addDoghouse({ farmId = 1 }).isDeleted = true
    assertEquals(TCDoghouse.get(1), nil, "deleted")
end)

test("the rate falls with the guarded share, by at most the deterrence", function()
    setup()
    assertEquals(TCDoghouse.getRateFactor(0), 1, "nothing guarded")
    assertNear(TCDoghouse.getRateFactor(1), 1 - TCDoghouse.DETERRENCE, 1e-9, "all guarded")
    assertNear(TCDoghouse.getRateFactor(0.5), 1 - TCDoghouse.DETERRENCE / 2, 1e-9, "half")
    assertNear(TCDoghouse.getRateFactor(2), 1 - TCDoghouse.DETERRENCE, 1e-9, "clamped")
    assertEquals(TCDoghouse.getRateFactor(nil), 1, "no share")
end)

test("an attempt is seen off below the chance, or as the console forces", function()
    setup()
    assertTrue(TCDoghouse.isFoiled(TCDoghouse.FOIL_CHANCE - 0.01), "under the chance")
    assertTrue(not TCDoghouse.isFoiled(TCDoghouse.FOIL_CHANCE), "at it")

    TCDoghouse.forcedFoil = TCDoghouse.FOIL.ALWAYS
    assertTrue(TCDoghouse.isFoiled(0.99), "always")
    TCDoghouse.forcedFoil = TCDoghouse.FOIL.NEVER
    assertTrue(not TCDoghouse.isFoiled(0), "never")
end)

test("the message names the dog, or says your dog without a name", function()
    local world, tc = setup()
    TCDoghouse.register(tc.Inbox)
    assertEquals(world.kind.key, TCDoghouse.MESSAGE_KIND, "registered")
    assertEquals(world.kind.definition.category, "crime", "a crime")

    world:addDoghouse({ farmId = 1, dogName = "Bess" })
    TCDoghouse.postFoiled(1, "theft", { x = 10, z = 0 })
    local message = world.messages[1]
    assertEquals(message.kind, TCDoghouse.MESSAGE_KIND, "kind")
    assertEquals(message.titleKey, "tc_dogFoiled_title", "title")
    assertEquals(message.bodyKey, "tc_dogFoiled_body", "body")
    assertEquals(message.args[1], "Bess", "the dog's name")
    assertEquals(message.payload.eventType, "theft", "whose attempt")

    world.doghouses[1].dog.name = ""
    assertEquals(TCDoghouse.getDogNameArg(TCDoghouse.getGuards(1)[1]), "$l10n_tc_dogFoiled_unnamed", "renamed to nothing")
    world.doghouses[1].dog = nil
    assertEquals(TCDoghouse.getDogNameArg(TCDoghouse.getGuards(1)[1]), "$l10n_tc_dogFoiled_unnamed", "no dog (a client)")
    assertEquals(TCDoghouse.getDogNameArg(nil), "$l10n_tc_dogFoiled_unnamed", "no guard")
end)

test("tcDebug doghouse sets the seen-off roll and refuses anything else", function()
    local world = setup()
    TCConsole.reset()
    TCDoghouse.registerConsoleCommands()
    local run = TCConsole.groups.debug.subcommands.doghouse.run
    assertTrue(type(run(1, { "always" })) == "string", "always")
    assertEquals(TCDoghouse.forcedFoil, TCDoghouse.FOIL.ALWAYS, "forced on")
    assertTrue(type(run(1, { "NEVER" })) == "string", "case-insensitive")
    assertEquals(TCDoghouse.forcedFoil, TCDoghouse.FOIL.NEVER, "forced off")
    run(1, { "roll" })
    assertEquals(TCDoghouse.forcedFoil, nil, "back to the roll")
    assertEquals(run(1, { "sometimes" }), false, "bad argument")
    assertTrue(type(run(1, {})) == "string", "readout with no dog house")
    world:addDoghouse({ farmId = 1 })
    assertTrue(type(run(1, {})) == "string", "readout with one")
end)

test("255: Pro Dog Life's dogs guard round their kennels, with or without a dog house", function()
    local world = setup()
    world:addKennel({ x = 500, name = "Bruno" })
    world:addKennel({ farmId = 2, x = 900 })
    assertEquals(#TCDoghouse.getGuards(1), 1, "its own farm's only")
    assertTrue(TCDoghouse.isGuardedAt(1, 500 + TCDoghouse.GUARD_RADIUS, 0), "round the kennel")
    assertTrue(not TCDoghouse.isGuardedAt(1, 0, 0), "nowhere else")

    world:addDoghouse({ x = 0 })
    assertEquals(#TCDoghouse.getGuards(1), 2, "both")
    assertTrue(TCDoghouse.isGuardedAt(1, 0, 0), "round the dog house too")
    assertTrue(TCDoghouse.isGuardedAt(1, 500, 0), "still round the kennel")
end)

test("255: a cat, an empty kennel, a puppy and a removed kennel guard nothing", function()
    local world = setup()
    world:addKennel({ breed = "cat" })
    world:addKennel({ dead = true })
    world:addKennel({ noDog = true })
    world:addKennel({ age = 9.9 })
    world:addKennel({}).isDeleted = true
    assertEquals(#TCDoghouse.getGuards(1), 0, "none of them")
    world:addKennel({ age = 10 })
    assertEquals(#TCDoghouse.getGuards(1), 1, "grown up")
end)

test("255: a dog sent to a dog run guards from there, until the run's gone", function()
    local world = setup()
    local run = { rootNode = { x = 700, z = 0 } }
    local kennel = world:addKennel({ x = 0, mode = "dogrun", run = run })
    assertEquals(TCDoghouse.getGuards(1)[1].x, 700, "the run")

    -- Just loaded: only the run's id is known.
    kennel.spec.dog.runRef, kennel.spec.dog.runId = nil, "run1"
    world.dogMod.PDLDogRun = { findByUniqueId = function(id) return id == "run1" and run or nil end }
    assertEquals(TCDoghouse.getGuards(1)[1].x, 700, "found by its id")

    run.isDeleted = true
    assertEquals(TCDoghouse.getGuards(1)[1].x, 0, "back to the kennel")
end)

test("255: the message names the dog nearest what the thieves came for", function()
    local world = setup()
    world:addDoghouse({ x = 0, dogName = "Rex" })
    world:addKennel({ x = 80, name = "Bruno" })
    TCDoghouse.postFoiled(1, "theft", { x = 70, z = 0 })
    TCDoghouse.postFoiled(1, "theft", { x = 10, z = 0 })
    assertEquals(world.messages[1].args[1], "Bruno", "the kennel's")
    assertEquals(world.messages[2].args[1], "Rex", "the dog house's")
end)

test("255: a version of the mod without what we read has no dogs", function()
    local world = setup()
    world.dogMod = {}
    assertEquals(#TCDoghouse.getGuards(1), 0, "no kennel class")
    world.dogMod = { PDLKennel = { kennels = { [{}] = true } } }
    assertEquals(#TCDoghouse.getGuards(1), 0, "no getSpec")
end)
