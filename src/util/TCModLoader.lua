-- Loading a mod into the running game (246), so an imported company's
-- machines (244) can come across when all they lack is their mod. Only a
-- vehicle mod with nothing in it that's read as a map loads: getStatus says
-- which. Single player only.
--
-- Vanilla's loadMod does most of it, but leaves store items, materials,
-- hoses and the registering of vehicle types to the map load that follows.
-- That's gone by here, so loadOne does those for the new mod alone.
--
-- The shop's pages and the mod's schema icons aren't rebuilt: they come with
-- the next load. A mod that fails part way can't be taken out again, so it's
-- never tried twice.
--
-- Tested in tests/test_modLoader.lua.

TCModLoader = {}

TCModLoader.STATUS = {
    LOADED = "loaded",
    CAN_LOAD = "canLoad",
    -- Installed, but only the next load of the save can bring it in.
    NEEDS_RELOAD = "needsReload",
    NOT_INSTALLED = "notInstalled",
}

-- Why a mod can't be loaded now: getStatus's second value. Its third is the
-- detail (a section, a type, a specialization or a mod).
TCModLoader.REASON = {
    UNAVAILABLE = "unavailable",
    FAILED = "failed",
    DLC = "dlc",
    UNREADABLE = "unreadable",
    SECTION = "section",
    TYPE_SCRIPT = "typeScript",
    TYPE_PARENT = "typeParent",
    SPECIALIZATION = "specialization",
    SCRIPT_SPECIALIZATION = "scriptSpecialization",
    DEPENDENCY = "dependency",
}

-- The modDesc sections a mod can have and still load now. Anything else,
-- known or not, waits for a reload.
TCModLoader.SECTIONS = {
    -- Loaded by loadMod, or by us after it.
    storeItems = true, brands = true, vehicleTypes = true, jointTypes = true, materialTemplates = true,
    connectionHoses = true, l10n = true, dependencies = true,
    -- Every installed mod's are read as the game starts.
    axisIcons = true,
    -- A machine without its own schema icon gets vanilla's.
    vehicleSchemaOverlays = true,
    -- For vanilla's contracts, which we turn off.
    missionVehicles = true,
    -- About the mod.
    author = true, version = true, title = true, description = true, iconFilename = true, multiplayer = true,
    isSelectable = true, contributors = true, contributor = true, translationContributors = true,
}

-- Mods whose loading was started and didn't finish. Kept until the game's
-- restarted, as g_modIsLoaded is.
TCModLoader.failed = {}

-- The game's own globals. A mod sees them through its environment, which
-- blanks loadMod and wraps the type and specialization managers.
function TCModLoader.getGameGlobals()
    local meta = getmetatable(_G)
    local globals = meta ~= nil and meta.__index or nil
    return type(globals) == "table" and globals or nil
end

-- The globals when this game can load a mod now, or nil.
function TCModLoader.getLoader()
    local globals = TCModLoader.getGameGlobals()
    local dynamicInfo = g_currentMission ~= nil and g_currentMission.missionDynamicInfo or nil
    if globals == nil or dynamicInfo == nil or dynamicInfo.isMultiplayer or dynamicInfo.mods == nil then
        return nil
    end
    local types, specializations = globals.g_vehicleTypeManager, globals.g_specializationManager
    local store, materials, hoses = g_storeManager, g_vehicleMaterialManager, g_connectionHoseManager
    if type(globals.loadMod) ~= "function" or globals.ClassUtil == nil or
        globals.ClassUtil.getClassObject == nil or types == nil or types.types == nil or specializations == nil or
        specializations.getSpecializationByName == nil or specializations.getSpecializationObjectByName == nil or
        store == nil or store.modStoreItems == nil or store.loadItem == nil or
        materials == nil or materials.modMaterialTemplatesToLoad == nil or
        materials.loadMaterialTemplatesFromXML == nil or
        hoses == nil or hoses.modConnectionHosesToLoad == nil or hoses.loadConnectionHosesFromXML == nil then
        return nil
    end
    return globals
end

-- What a mod holds --------------------------------------------------------------------

-- A mod's sections and vehicle types from its modDesc, or nil:
-- { sections = { names }, types = { { name, parent, className, filename, specializations = { names } } } }
function TCModLoader.readModDesc(mod)
    local xmlFile = XMLFile.loadIfExists("tcModDesc", mod.modFile)
    if xmlFile == nil then
        return nil
    end
    local desc = { sections = {}, types = {} }
    for _, _, name in xmlFile:iteratorChildren("modDesc") do
        table.insert(desc.sections, name)
    end
    xmlFile:iterate("modDesc.vehicleTypes.type", function(_, key)
        local entry = {
            name = xmlFile:getString(key .. "#name"),
            parent = xmlFile:getString(key .. "#parent"),
            className = xmlFile:getString(key .. "#className"),
            filename = xmlFile:getString(key .. "#filename"),
            specializations = {},
        }
        xmlFile:iterate(key .. ".specialization", function(_, specKey)
            table.insert(entry.specializations, xmlFile:getString(specKey .. "#name"))
        end)
        if entry.name ~= nil then
            table.insert(desc.types, entry)
        end
    end)
    xmlFile:delete()
    return desc
end

-- Vehicle types -------------------------------------------------------------------------

local function isModTypeName(name)
    return string.find(name, ".", 1, true) ~= nil
end

-- Whether a specialization was put on vanilla's types by a script
-- (Courseplay's, AutoDrive's, ADS's) and isn't one of vanilla's own. ADS's
-- goes by a name the manager doesn't know.
local function isScriptSpecialization(globals, name)
    local entry = globals.g_specializationManager:getSpecializationByName(name)
    if entry == nil or isModTypeName(name) then
        return true
    end
    return string.find(entry.filename or "", "^%$?dataS/") == nil
end

local function meetsPrerequisites(specialization, specializations)
    return specialization.prerequisitesPresent ~= nil and
        specialization.prerequisitesPresent(specializations) == true
end

-- The script specializations a type would have been given as the map
-- loaded, had it been there, past those its parent hands on: ones its own
-- specializations newly allow, which every vanilla type that allows them
-- has. Returns { { name, object } }, or nil and the name of one that only
-- some of those have, as we can't tell what its mod would have done.
function TCModLoader.getScriptSpecializations(globals, entry, parent)
    local seen, extras = {}, {}
    local vanillaTypes = {}
    for typeName, typeEntry in pairs(globals.g_vehicleTypeManager.types) do
        if not isModTypeName(typeName) then
            table.insert(vanillaTypes, typeEntry)
        end
    end
    for _, typeEntry in ipairs(vanillaTypes) do
        for name, object in pairs(typeEntry.specializationsByName) do
            if not seen[name] and entry.specializationsByName[name] == nil and
                isScriptSpecialization(globals, name) then
                seen[name] = true
                if meetsPrerequisites(object, entry.specializations) and
                    not meetsPrerequisites(object, parent ~= nil and parent.specializations or {}) then
                    local numAllowed, numWith = 0, 0
                    for _, other in ipairs(vanillaTypes) do
                        if meetsPrerequisites(object, other.specializations) then
                            numAllowed = numAllowed + 1
                            numWith = numWith + (other.specializationsByName[name] ~= nil and 1 or 0)
                        end
                    end
                    if numWith < numAllowed then
                        return nil, name
                    end
                    table.insert(extras, { name = name, object = object })
                end
            end
        end
    end
    table.sort(extras, function(a, b) return a.name < b.name end)
    return extras
end

-- Works out a mod's vehicle type before it's loaded, into planned[full
-- name], with its script specializations in extras. planned has the types
-- worked out so far. Returns nil, or why it can't be loaded now and the
-- detail.
local function planType(globals, modName, desc, planned)
    local types = globals.g_vehicleTypeManager.types
    local fullName = modName .. "." .. desc.name
    if desc.filename ~= nil and string.find(desc.filename, "^%$?dataS/") == nil then
        return TCModLoader.REASON.TYPE_SCRIPT, desc.name
    end
    local parent = nil
    if desc.parent ~= nil then
        local parentName = modName .. "." .. desc.parent
        parent = types[desc.parent] or planned[desc.parent] or types[parentName] or planned[parentName]
        if parent == nil then
            return TCModLoader.REASON.TYPE_PARENT, desc.parent
        end
    end

    local entry = { specializations = {}, specializationsByName = {}, extras = {} }
    local function add(name, object)
        if entry.specializationsByName[name] == nil then
            table.insert(entry.specializations, object)
            entry.specializationsByName[name] = object
        end
    end
    if parent ~= nil then
        for name, object in pairs(parent.specializationsByName) do
            add(name, object)
        end
    end
    for _, name in ipairs(desc.specializations) do
        local object = globals.g_specializationManager:getSpecializationObjectByName(name)
        if object == nil then
            return TCModLoader.REASON.SPECIALIZATION, name
        end
        add(name, object)
    end

    local extras, unclear = TCModLoader.getScriptSpecializations(globals, entry, parent)
    if extras == nil then
        return TCModLoader.REASON.SCRIPT_SPECIALIZATION, unclear
    end
    for _, extra in ipairs(extras) do
        add(extra.name, extra.object)
    end
    entry.extras = extras
    planned[fullName] = entry
    return nil
end

-- Status -------------------------------------------------------------------------------------

-- Adds a mod to the plan, after what it depends on. Returns a status and
-- why, nil when it can be loaded (or is).
local function planMod(globals, modName, plan)
    if plan.seen[modName] then
        return nil
    end
    plan.seen[modName] = true
    local S, R = TCModLoader.STATUS, TCModLoader.REASON
    local mod = g_modManager:getModByName(modName)
    if TCModLoader.failed[modName] then
        return S.NEEDS_RELOAD, R.FAILED, modName
    elseif g_modIsLoaded[modName] then
        return nil
    elseif mod == nil then
        return S.NOT_INSTALLED
    end

    -- Before anything else, as a missing mod is one to get, whatever this
    -- one holds.
    local blocked = nil
    for _, dependency in ipairs(mod.dependencies or {}) do
        local status = planMod(globals, dependency, plan)
        if status == S.NOT_INSTALLED then
            return status, R.DEPENDENCY, dependency
        elseif status ~= nil then
            blocked = blocked or dependency
        end
    end
    if globals == nil then
        return S.NEEDS_RELOAD, R.UNAVAILABLE
    elseif mod.isDLC then
        return S.NEEDS_RELOAD, R.DLC
    elseif blocked ~= nil then
        return S.NEEDS_RELOAD, R.DEPENDENCY, blocked
    end

    local desc = TCModLoader.readModDesc(mod)
    if desc == nil then
        return S.NEEDS_RELOAD, R.UNREADABLE
    end
    for _, section in ipairs(desc.sections) do
        if not TCModLoader.SECTIONS[section] then
            return S.NEEDS_RELOAD, R.SECTION, section
        end
    end
    for _, typeDesc in ipairs(desc.types) do
        local reason, detail = planType(globals, modName, typeDesc, plan.types)
        if reason ~= nil then
            return S.NEEDS_RELOAD, reason, detail
        end
    end
    table.insert(plan.mods, mod)
    return nil
end

local function makePlan(modName)
    -- mods: in the order to load them. types: full name -> planType's entry.
    local plan = { mods = {}, types = {}, seen = {} }
    local status, reason, detail = planMod(TCModLoader.getLoader(), modName, plan)
    if status == nil then
        status = #plan.mods > 0 and TCModLoader.STATUS.CAN_LOAD or TCModLoader.STATUS.LOADED
    end
    return plan, status, reason, detail
end

-- Whether a mod's in this game and usable.
function TCModLoader.isLoaded(modName)
    return g_modIsLoaded[modName] == true and not TCModLoader.failed[modName]
end

-- A mod's STATUS in this game, and for one that can't be loaded now, a
-- REASON and its detail. A mod whose dependency isn't installed is
-- NOT_INSTALLED too, with the dependency as the detail.
function TCModLoader.getStatus(modName)
    local _, status, reason, detail = makePlan(modName)
    return status, reason, detail
end

-- Loading --------------------------------------------------------------------------------------

-- Registers a new vehicle type as vanilla's finalizeTypes does for all of
-- them at once. Running that would register everyone else's twice.
local function finalizeType(globals, typeName, extras)
    local types = globals.g_vehicleTypeManager.types
    local entry = types[typeName]
    if entry == nil then
        return false
    end

    -- Vanilla copies the parent's by asking the manager for each name, and
    -- it doesn't know ADS's.
    local function add(name, object)
        if entry.specializationsByName[name] == nil then
            table.insert(entry.specializations, object)
            table.insert(entry.specializationNames, name)
            entry.specializationsByName[name] = object
        end
    end
    if entry.parent ~= nil then
        for _, name in ipairs(entry.parent.specializationNames) do
            add(name, entry.parent.specializationsByName[name])
        end
    end
    for _, extra in ipairs(extras) do
        add(extra.name, extra.object)
    end

    -- What the parent has already works there. A script can put one on after
    -- vanilla's own check, so it may have no prerequisites to ask (ADS's).
    local inherited = entry.parent ~= nil and entry.parent.specializationsByName or {}
    for _, name in ipairs(entry.specializationNames) do
        if inherited[name] == nil and not meetsPrerequisites(entry.specializationsByName[name], entry.specializations) then
            TCLog.warning("TheContractor: vehicle type '%s' can't be used: '%s' needs something it hasn't got",
                typeName, name)
            types[typeName] = nil
            return false
        end
    end

    local class = globals.ClassUtil.getClassObject(entry.className)
    if class == nil then
        types[typeName] = nil
        return false
    end
    for _, name in ipairs({ "registerEvents", "registerFunctions" }) do
        if class[name] ~= nil then
            class[name](entry)
        end
    end
    for _, name in ipairs({ "registerEvents", "registerFunctions", "registerOverwrittenFunctions",
        "registerEventListeners" }) do
        for _, specialization in ipairs(entry.specializations) do
            if specialization[name] ~= nil then
                specialization[name](entry)
            end
        end
    end
    return true
end

-- What loadMod queued for the next map load, as the two managers'
-- loadMapData reads it.
local function loadQueuedMaterials()
    local templates = g_vehicleMaterialManager.modMaterialTemplatesToLoad
    for i = #templates, 1, -1 do
        local queued = templates[i]
        local xmlFile = XMLFile.load("tcModMaterials", queued.xmlFilename, g_modDescSchema)
        if xmlFile ~= nil then
            g_vehicleMaterialManager:loadMaterialTemplatesFromXML(xmlFile, queued.key, queued.baseDirectory,
                queued.customEnvironment, "calibratedPaint")
            xmlFile:delete()
        end
        table.remove(templates, i)
    end
    local hoses = g_connectionHoseManager.modConnectionHosesToLoad
    for i = #hoses, 1, -1 do
        local queued = hoses[i]
        g_connectionHoseManager:loadConnectionHosesFromXML(queued.xmlFilename, queued.customEnvironment,
            queued.baseDirectory)
        table.remove(hoses, i)
    end
end

local function loadOne(globals, mod, plannedTypes)
    local modName = mod.modName
    -- Until it's done: an error on the way leaves it marked.
    TCModLoader.failed[modName] = true
    if globals[modName] == nil then
        return false
    end

    local queue = g_storeManager.modStoreItems
    local firstItem = #queue + 1
    globals.loadMod(modName, mod.modDir, mod.modFile, mod.title)
    loadQueuedMaterials()

    -- A parent in the same mod goes first, as it may still be waiting for
    -- some of what it hands on.
    local done, allTypesIn = {}, true
    local function finalize(typeName)
        if done[typeName] or plannedTypes[typeName] == nil then
            return
        end
        done[typeName] = true
        local entry = globals.g_vehicleTypeManager.types[typeName]
        if entry ~= nil and entry.parent ~= nil then
            finalize(entry.parent.name)
        end
        if not finalizeType(globals, typeName, plannedTypes[typeName].extras) then
            allTypesIn = false
        end
    end
    local prefix = modName .. "."
    for typeName in pairs(plannedTypes) do
        if string.sub(typeName, 1, #prefix) == prefix then
            finalize(typeName)
        end
    end

    local numItems = 0
    for i = firstItem, #queue do
        local item = queue[i]
        local storeItem = g_storeManager:loadItem(item.xmlFilename, item.baseDir, item.customEnvironment, item.isMod,
            item.isBundleItem, item.dlcTitle, item.extraContentId)
        numItems = numItems + (storeItem ~= nil and 1 or 0)
    end
    -- A machine of a type that didn't go in would fail to load, so it waits
    -- for a reload instead.
    if not allTypesIn or (firstItem <= #queue and numItems == 0) then
        return false
    end
    TCModLoader.failed[modName] = nil
    TCLog.info("TheContractor: mod '%s' loaded into the running game, %d of %d store items", modName, numItems,
        #queue - firstItem + 1)
    return true
end

-- Loads a CAN_LOAD mod and what it depends on, and puts them on the save's
-- list. Returns whether the mod can be used now.
function TCModLoader.load(modName)
    local plan, status = makePlan(modName)
    if status ~= TCModLoader.STATUS.CAN_LOAD then
        return status == TCModLoader.STATUS.LOADED
    end
    local globals = TCModLoader.getLoader()
    for _, mod in ipairs(plan.mods) do
        if not loadOne(globals, mod, plan.types) then
            TCLog.warning("TheContractor: mod '%s' couldn't be loaded into the running game", mod.modName)
            return false
        end
        TCModLoader.addToSave({ mod.modName })
    end
    return true
end

-- Puts installed mods, and what they depend on, on this save's mod list, so
-- they're ticked when it's next loaded. The game still has to be saved.
-- Returns the names added.
function TCModLoader.addToSave(modNames)
    local added, listed = {}, {}
    local dynamicInfo = g_currentMission.missionDynamicInfo
    if dynamicInfo == nil or dynamicInfo.mods == nil or dynamicInfo.isMultiplayer then
        return added
    end
    for _, mod in pairs(dynamicInfo.mods) do
        listed[mod.modName] = true
    end
    local function add(modName)
        local mod = not listed[modName] and g_modManager:getModByName(modName) or nil
        if mod == nil then
            return
        end
        listed[modName] = true
        for _, dependency in ipairs(mod.dependencies or {}) do
            add(dependency)
        end
        table.insert(dynamicInfo.mods, mod)
        table.insert(added, modName)
    end
    for _, modName in ipairs(modNames) do
        add(modName)
    end
    return added
end

-- Console (tcDebug) ---------------------------------------------------------------------------

local function getStatusText(modName)
    local status, reason, detail = TCModLoader.getStatus(modName)
    if reason == nil then
        return status
    end
    return string.format("%s (%s%s)", status, reason, detail ~= nil and ": " .. detail or "")
end

function TCModLoader.getSlotText(slot)
    local mods, problem = TCSaveReader.getMachineMods(slot)
    if mods == nil then
        return problem
    end
    local lines = {}
    for _, mod in ipairs(mods) do
        table.insert(lines, string.format("%s, %d machine(s): %s", mod.modName, mod.numMachines,
            getStatusText(mod.modName)))
    end
    if #lines == 0 then
        return "None of that company's machines are from mods"
    end
    return table.concat(lines, "\n")
end

function TCModLoader.registerConsoleCommands()
    TCConsole.registerHint("modName", "a mod's file name without .zip (tcDebug modStatus <slot>)")
    TCConsole.register("debug", "modStatus", {
        args = "<slot>",
        description = "The mods behind another save's machines, and whether each can be loaded now",
        run = function(_, args)
            local slot = tonumber(args[1])
            return slot ~= nil and TCModLoader.getSlotText(slot) or false
        end,
    })
    TCConsole.register("debug", "loadMod", {
        args = "<modName>",
        description = "Load an installed vehicle mod into the running game",
        run = function(_, args)
            if args[1] == nil then
                return false
            end
            local before = getStatusText(args[1])
            if TCModLoader.load(args[1]) then
                return string.format("%s: %s, now %s", args[1], before, getStatusText(args[1]))
            end
            return string.format("%s wasn't loaded: %s", args[1], getStatusText(args[1]))
        end,
    })
    TCConsole.register("debug", "addMod", {
        args = "<modName>",
        description = "Put an installed mod on this save's mod list, for its next load",
        run = function(_, args)
            if args[1] == nil then
                return false
            end
            local added = TCModLoader.addToSave({ args[1] })
            if #added == 0 then
                return string.format("%s isn't installed, or is on the list already", args[1])
            end
            return string.format("Added %s: save, quit to the menu and load the save again", table.concat(added, ", "))
        end,
    })
end
