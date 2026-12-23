-- TCModLoader (246): which mods can be loaded into the running game, and
-- what loading one does that vanilla leaves to the map load.

local S, R

local function spec(name, needs)
    local object = { name = name, registered = {} }
    object.prerequisitesPresent = function(specializations)
        for _, needed in ipairs(needs or {}) do
            local found = false
            for _, other in ipairs(specializations) do
                found = found or other.name == needed
            end
            if not found then
                return false
            end
        end
        return true
    end
    object.registerEventListeners = function(entry) table.insert(object.registered, entry.name) end
    return object
end

local function setup()
    local world = stubs.install()
    world.descs, world.installed, world.objects, world.loadedItems = {}, {}, {}, {}
    g_modIsLoaded = {}
    g_modManager = { getModByName = function(_, name) return world.installed[name] end }

    local types = {}
    local manager = { types = types }
    local specializations = {
        getSpecializationByName = function(_, name)
            return world.objects[name] ~= nil and { filename = world.objects[name].filename or "dataS/spec.lua" } or nil
        end,
        getSpecializationObjectByName = function(_, name) return world.objects[name] end,
    }
    g_storeManager = { modStoreItems = {}, loadItem = function(_, filename)
        if filename == "broken.xml" then
            return nil
        end
        table.insert(world.loadedItems, filename)
        return { xmlFilename = filename }
    end }
    g_vehicleMaterialManager = { modMaterialTemplatesToLoad = {}, loadMaterialTemplatesFromXML = function() end }
    g_connectionHoseManager = { modConnectionHosesToLoad = {}, loadConnectionHosesFromXML = function() end }

    XMLFile = {
        loadIfExists = function(_, path)
            local desc = world.descs[path]
            if desc == nil then
                return nil
            end
            return {
                iteratorChildren = function()
                    local i = 0
                    return function()
                        i = i + 1
                        if desc.sections[i] ~= nil then
                            return i, "", desc.sections[i]
                        end
                    end
                end,
                iterate = function(_, key, closure)
                    local index = key:match("type%((%d+)%)%.specialization$")
                    local list = index ~= nil and desc.types[tonumber(index) + 1].specializations or desc.types
                    for i = 1, #list do
                        closure(i, string.format("%s(%d)", key, i - 1))
                    end
                end,
                getString = function(_, key)
                    local typeIndex, specIndex = key:match("type%((%d+)%)%.specialization%((%d+)%)")
                    if typeIndex ~= nil then
                        return desc.types[tonumber(typeIndex) + 1].specializations[tonumber(specIndex) + 1]
                    end
                    local index, attribute = key:match("type%((%d+)%)#(%w+)$")
                    return desc.types[tonumber(index) + 1][attribute]
                end,
                delete = function() end,
            }
        end,
    }

    world.globals = {
        g_vehicleTypeManager = manager,
        g_specializationManager = specializations,
        ClassUtil = { getClassObject = function() return {} end },
    }
    -- As vanilla's: a parent's specialization the manager doesn't know is lost.
    world.globals.loadMod = function(modName, _, modFile)
        world.numLoads = (world.numLoads or 0) + 1
        g_modIsLoaded[modName] = true
        local desc = world.descs[modFile]
        for _, typeDesc in ipairs(desc.types) do
            local parent = types[typeDesc.parent] or types[modName .. "." .. typeDesc.parent]
            local entry = { name = modName .. "." .. typeDesc.name, className = "Vehicle", parent = parent,
                specializations = {}, specializationNames = {}, specializationsByName = {} }
            local names = {}
            for _, name in ipairs(parent.specializationNames) do table.insert(names, name) end
            for _, name in ipairs(typeDesc.specializations) do table.insert(names, name) end
            for _, name in ipairs(names) do
                if world.objects[name] ~= nil then
                    table.insert(entry.specializations, world.objects[name])
                    table.insert(entry.specializationNames, name)
                    entry.specializationsByName[name] = world.objects[name]
                end
            end
            types[entry.name] = entry
        end
        for _, filename in ipairs(desc.items) do
            table.insert(g_storeManager.modStoreItems, { xmlFilename = filename })
        end
    end

    world:load("src/util/TCModLoader.lua")
    TCModLoader.failed = {}
    TCModLoader.getGameGlobals = function() return world.globals end
    S, R = TCModLoader.STATUS, TCModLoader.REASON
    g_currentMission.missionDynamicInfo = { mods = {}, isMultiplayer = false }

    function world:addMod(name, def)
        def = def or {}
        self.installed[name] = { modName = name, modFile = name .. "/modDesc.xml", dependencies = def.dependencies,
            isDLC = def.isDLC }
        self.globals[name] = {}
        local types = def.types or {}
        for _, entry in ipairs(types) do entry.specializations = entry.specializations or {} end
        self.descs[name .. "/modDesc.xml"] = { sections = def.sections or { "title", "storeItems" }, types = types,
            items = def.items or { name .. ".xml" } }
    end
    function world:addType(name, names, unknown)
        local entry = { name = name, specializations = {}, specializationNames = {}, specializationsByName = {} }
        for _, specName in ipairs(names) do
            local object = self.objects[specName] or unknown
            table.insert(entry.specializations, object)
            table.insert(entry.specializationNames, specName)
            entry.specializationsByName[specName] = object
        end
        types[name] = entry
    end
    world.types = types
    return world
end

local function assertStatus(modName, status, reason, detail)
    local gotStatus, gotReason, gotDetail = TCModLoader.getStatus(modName)
    assertEquals(gotStatus, status)
    assertEquals(gotReason, reason)
    assertEquals(gotDetail, detail)
end

test("a mod is loaded, loadable or not installed", function()
    local world = setup()
    world:addMod("here")
    world:addMod("plain")
    g_modIsLoaded.here = true
    assertStatus("here", S.LOADED)
    assertStatus("plain", S.CAN_LOAD)
    assertStatus("gone", S.NOT_INSTALLED)
end)

test("scripts, an unknown section and a DLC wait for a reload", function()
    local world = setup()
    world:addMod("scripted", { sections = { "storeItems", "extraSourceFiles" } })
    world:addMod("odd", { sections = { "somethingNew" } })
    world:addMod("dlc", { isDLC = true })
    assertStatus("scripted", S.NEEDS_RELOAD, R.SECTION, "extraSourceFiles")
    assertStatus("odd", S.NEEDS_RELOAD, R.SECTION, "somethingNew")
    assertStatus("dlc", S.NEEDS_RELOAD, R.DLC)
end)

test("nothing loads in multiplayer or without vanilla's functions", function()
    local world = setup()
    world:addMod("plain")
    g_currentMission.missionDynamicInfo.isMultiplayer = true
    assertStatus("plain", S.NEEDS_RELOAD, R.UNAVAILABLE)
    assertEquals(#TCModLoader.addToSave({ "plain" }), 0)
    g_currentMission.missionDynamicInfo.isMultiplayer = false
    world.globals.loadMod = nil
    assertStatus("plain", S.NEEDS_RELOAD, R.UNAVAILABLE)
    assertEquals(TCModLoader.load("plain"), false)
end)

test("a mod is only as loadable as what it depends on", function()
    local world = setup()
    world:addMod("scripted", { sections = { "extraSourceFiles" } })
    world:addMod("base")
    world:addMod("a", { dependencies = { "base" } })
    world:addMod("b", { dependencies = { "scripted" } })
    world:addMod("c", { dependencies = { "gone" } })
    world:addMod("loopA", { dependencies = { "loopB" } })
    world:addMod("loopB", { dependencies = { "loopA" } })
    assertStatus("a", S.CAN_LOAD)
    assertStatus("b", S.NEEDS_RELOAD, R.DEPENDENCY, "scripted")
    assertStatus("c", S.NOT_INSTALLED, R.DEPENDENCY, "gone")
    assertStatus("loopA", S.CAN_LOAD)
end)

test("a vehicle type with a script, an unknown parent or specialization waits", function()
    local world = setup()
    world.objects.wheels = spec("wheels")
    world:addType("trailer", { "wheels" })
    world:addMod("script", { types = { { name = "t", parent = "trailer", filename = "MyVehicle.lua" } } })
    world:addMod("parent", { types = { { name = "t", parent = "spaceship" } } })
    world:addMod("special", { types = { { name = "t", parent = "trailer", specializations = { "laser" } } } })
    world:addMod("chain", { types = { { name = "t", parent = "trailer" }, { name = "u", parent = "t" } } })
    assertStatus("script", S.NEEDS_RELOAD, R.TYPE_SCRIPT, "t")
    assertStatus("parent", S.NEEDS_RELOAD, R.TYPE_PARENT, "spaceship")
    assertStatus("special", S.NEEDS_RELOAD, R.SPECIALIZATION, "laser")
    assertStatus("chain", S.CAN_LOAD)
end)

test("loading takes in the store items and lists each mod on the save once", function()
    local world = setup()
    world:addMod("base")
    world:addMod("a", { dependencies = { "base" }, items = { "one.xml", "two.xml" } })
    g_storeManager.modStoreItems = { { xmlFilename = "earlier.xml" } }
    assertTrue(TCModLoader.load("a"))
    assertEquals(table.concat(world.loadedItems, " "), "base.xml one.xml two.xml")
    assertTrue(TCModLoader.load("a"), "loaded already")
    assertEquals(world.numLoads, 2)
    assertEquals(#TCModLoader.addToSave({ "a", "base" }), 0)
    assertEquals(#g_currentMission.missionDynamicInfo.mods, 2)
    assertStatus("a", S.LOADED)
end)

test("a mod that fails isn't tried again or listed on the save", function()
    local world = setup()
    world:addMod("bad", { items = { "broken.xml" } })
    assertEquals(TCModLoader.load("bad"), false)
    assertStatus("bad", S.NEEDS_RELOAD, R.FAILED, "bad")
    assertEquals(TCModLoader.load("bad"), false)
    assertEquals(world.numLoads, 1)
    assertEquals(#g_currentMission.missionDynamicInfo.mods, 0)
end)

test("a new type keeps what scripts gave its parent, and only it is registered", function()
    local world = setup()
    world.objects.motorized = spec("motorized")
    -- On the type by a name the manager doesn't know, as ADS's is.
    local ads = spec("ads")
    world:addType("tractor", { "motorized", "ads" }, ads)
    world:addMod("mf", { types = { { name = "b", parent = "a" }, { name = "a", parent = "tractor" } } })
    -- Vanilla needs a parent defined first.
    local types = world.descs["mf/modDesc.xml"].types
    types[1], types[2] = types[2], types[1]
    assertTrue(TCModLoader.load("mf"))
    assertEquals(world.types["mf.a"].specializationsByName.ads, ads)
    assertEquals(world.types["mf.b"].specializationsByName.ads, ads)
    table.sort(ads.registered)
    assertEquals(table.concat(ads.registered, " "), "mf.a mf.b")
end)

test("a script's specialization with no prerequisites is handed on", function()
    local world = setup()
    world.objects.fillable, world.objects.cover = spec("fillable"), spec("cover", { "fillable" })
    -- Vanilla never asks for them: ADS's goes on after its check.
    local ads = spec("ads")
    ads.prerequisitesPresent = nil
    world:addType("carFillable", { "fillable", "ads" }, ads)
    world:addMod("man", { types = { { name = "van", parent = "carFillable", specializations = { "cover" } } } })
    assertTrue(TCModLoader.load("man"))
    assertEquals(world.types["man.van"].specializationsByName.ads, ads)
    assertEquals(table.concat(ads.registered, " "), "man.van")
end)

test("a mod whose vehicle type can't go in waits for a reload", function()
    local world = setup()
    world.objects.wheels, world.objects.cover = spec("wheels"), spec("cover", { "fillable" })
    world:addType("trailer", { "wheels" })
    world:addMod("bad", { types = { { name = "t", parent = "trailer", specializations = { "cover" } } } })
    assertEquals(TCModLoader.load("bad"), false)
    assertEquals(world.types["bad.t"], nil)
    assertStatus("bad", S.NEEDS_RELOAD, R.FAILED, "bad")
end)

test("a type gets a script's specialization its own ones newly allow", function()
    local world = setup()
    world.objects.wheels, world.objects.combine = spec("wheels"), spec("combine")
    world.objects["cp.unloader"] = spec("cp.unloader", { "combine" })
    world:addType("trailer", { "wheels" })
    world:addType("harvester", { "wheels", "combine", "cp.unloader" })
    world:addMod("h", { types = { { name = "t", parent = "trailer", specializations = { "combine" } } } })
    assertTrue(TCModLoader.load("h"))
    assertTrue(world.types["h.t"].specializationsByName["cp.unloader"] ~= nil)

    -- Only some of the types that allow it have it.
    world:addType("beet", { "wheels", "combine" })
    world:addMod("h2", { types = { { name = "t", parent = "trailer", specializations = { "combine" } } } })
    assertStatus("h2", S.NEEDS_RELOAD, R.SCRIPT_SPECIALIZATION, "cp.unloader")
end)

test("adding to the save brings dependencies and skips what isn't installed", function()
    local world = setup()
    world:addMod("base")
    world:addMod("ads", { sections = { "extraSourceFiles" }, dependencies = { "base" } })
    local added = TCModLoader.addToSave({ "ads", "gone" })
    assertEquals(table.concat(added, " "), "base ads")
    assertEquals(g_modIsLoaded.ads, nil)
end)
