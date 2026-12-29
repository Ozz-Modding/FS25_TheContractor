-- 121: farmer fleets. The real FarmerFleet and Farmers (for acres and the
-- live-map wrapper) against a faked store: its items, their vehicle types'
-- specializations and their shop combinations.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    TheContractorRepairContracts = {
        rollSeed = function(random) return math.floor(random() * 1000000) + 1 end,
    }
    world:load("src/business/Farmers.lua")
    world:load("src/business/FarmerFleet.lua")

    -- The store: { xml, category, specs, combinations (xmls or { category }),
    -- jointTypes }. A model's file holds only its input attacher joints:
    -- jointTypes, or a tractor's drawbar for anything with a trailer.
    world.items = {}
    world.xmlFiles = {}
    loadXMLFile = function(_, filename) return world.xmlFiles[filename] end
    delete = function() end
    -- fileKeys (226): more of the model's file, key -> value.
    function world:addItem(xml, category, specs, combinations, jointTypes, fileKeys)
        local item = { xmlFilename = xml, categoryName = category, categoryNames = { category }, name = xml,
            specs = { combinations = {} }, specializations = specs }
        jointTypes = jointTypes or (specs ~= nil and specs.trailer ~= nil and { "trailer" }) or {}
        local file = {}
        for key, value in pairs(fileKeys or {}) do
            file[key] = value
        end
        for i, jointType in ipairs(jointTypes) do
            file[string.format("vehicle.attachable.inputAttacherJoints.inputAttacherJoint(%d)#jointType", i - 1)] =
                jointType
        end
        self.xmlFiles[xml] = file
        for _, combination in ipairs(combinations or {}) do
            if type(combination) == "table" then
                table.insert(item.specs.combinations, { filterCategories = combination })
            else
                table.insert(item.specs.combinations, { xmlFilename = combination })
            end
        end
        table.insert(self.items, item)
        return item
    end
    local function findItem(xml)
        for _, item in ipairs(world.items) do
            if item.xmlFilename == xml then
                return item
            end
        end
        return nil
    end
    g_storeManager = {
        getItems = function() return world.items end,
        getItemByXMLFilename = function(_, xml) return findItem(xml) end,
        getItemsByCombinationData = function(_, data)
            local found = {}
            if data.xmlFilename ~= nil then
                table.insert(found, { storeItem = findItem(data.xmlFilename) })
            else
                for _, item in ipairs(world.items) do
                    for _, category in ipairs(data.filterCategories) do
                        if item.categoryName == category then
                            table.insert(found, { storeItem = item })
                        end
                    end
                end
            end
            return found
        end,
    }
    g_vehicleTypeManager = {
        getObjectTypeFromXML = function(_, xml)
            local item = findItem(xml)
            return item ~= nil and { specializationsByName = item.specializations } or nil
        end,
    }
    StoreItemUtil = { loadSpecsFromXML = function() end }
    TheContractorFarmerFleet.clearCatalog()

    -- The farmers' land: farmland id -> acres.
    world.land = {}
    function world:addFarmer(id, acres, yardFarmlandId, machines)
        self.land[id] = { id = id, acres = acres, ownerFarmId = 0 }
        return { id = id, name = "Farmer " .. id, isOfficial = false, farmlandIds = { id },
            yardFarmlandId = yardFarmlandId, machines = machines }
    end
    -- 226: a seed drill hitched by jointType, with seedCapacity of its own.
    function world:addDrill(xml, jointType, seedCapacity, specs)
        local prefix = "vehicle.fillUnit.fillUnitConfigurations.fillUnitConfiguration(0).fillUnits.fillUnit"
        return self:addItem(xml, "SEEDERS", specs or { sowingMachine = true }, nil, { jointType }, {
            [prefix .. "(0)#fillTypes"] = "seeds",
            [prefix .. "(0)#capacity"] = seedCapacity,
            [prefix .. "(1)#fillTypes"] = "fertilizer",
            [prefix .. "(1)#capacity"] = 2000,
        })
    end
    return world
end

local DRIVES = { drivable = true }

-- A store with one of everything, and some that mustn't be picked.
local function addStore(world)
    world:addItem("small.xml", "TRACTORSS", DRIVES)
    world:addItem("medium.xml", "TRACTORSM", DRIVES)
    world:addItem("large.xml", "TRACTORSL", DRIVES)
    world:addItem("teli.xml", "TELELOADERVEHICLES", DRIVES, { { "TELELOADERTOOLS" } })
    world:addItem("telehandlerBaleFork.xml", "TELELOADERTOOLS", { dynamicMountAttacher = true })
    world:addItem("telehandlerFork.xml", "TELELOADERTOOLS", { dynamicMountAttacher = true })
    world:addItem("telehandlerShovel.xml", "TELELOADERTOOLS", { shovel = true, dynamicMountAttacher = true })
    world:addItem("combine.xml", "HARVESTERS", { drivable = true, combine = true },
        { "grainHeader.xml", "cornHeader.xml", "headerTrailer.xml" })
    world:addItem("bareCombine.xml", "HARVESTERS", { drivable = true, combine = true })
    world:addItem("grainHeader.xml", "CUTTERS", { cutter = true })
    world:addItem("cornHeader.xml", "CORNHEADERS", { cutter = true })
    world:addItem("headerTrailer.xml", "CUTTERTRAILERS", { trailer = true })
    world:addItem("forager.xml", "HARVESTERS", { drivable = true })
    world:addItem("tipper.xml", "TRAILERS", { trailer = true })
end

local function countRoles(farmer)
    local counts = {}
    for _, machine in ipairs(farmer.machines) do
        counts[machine.role] = (counts[machine.role] or 0) + 1
    end
    return counts
end

local function always(value)
    return function() return value end
end

-- The store ---------------------------------------------------------------------------------

test("the store's models by role, and only what fits a combine or telehandler goes on it", function()
    local world = setup()
    addStore(world)
    local catalog = TheContractorFarmerFleet.buildCatalog()
    local function xmls(models)
        local list = {}
        for _, model in ipairs(models) do
            table.insert(list, model.xmlFilename)
        end
        return table.concat(list, ",")
    end
    assertEquals(xmls(catalog.byRole.smallTractor), "small.xml")
    assertEquals(xmls(catalog.byRole.mediumTractor), "medium.xml")
    assertEquals(xmls(catalog.byRole.largeTractor), "large.xml")
    assertEquals(xmls(catalog.byRole.telehandler), "teli.xml")
    assertEquals(xmls(catalog.byRole.combine), "bareCombine.xml,combine.xml", "not the forager")
    assertEquals(xmls(catalog.byRole.trailer), "tipper.xml", "not the header trailer")
    assertEquals(xmls(catalog.attachments["combine.xml"]), "grainHeader.xml", "a grain header over a corn one")
    assertEquals(xmls(catalog.attachments["bareCombine.xml"]), "")
    assertEquals(xmls(catalog.attachments["teli.xml"]), "telehandlerBaleFork.xml",
        "not the pallet fork or the shovel")

    -- A combine is one with a header that fits, while there is one.
    assertEquals(TheContractorFarmerFleet.pickModel(catalog, "combine", always(0)).xmlFilename, "combine.xml")
end)

test("135: implements by what they do, a drill before a cultivator, and never in a farmer's fleet", function()
    local world = setup()
    addStore(world)
    world:addItem("mower.xml", "MOWERS", { mower = true })
    world:addItem("selfMower.xml", "MOWERVEHICLES", { drivable = true, mower = true })
    world:addItem("tedder.xml", "TEDDERS", { tedder = true })
    world:addItem("rake.xml", "WINDROWERS", { windrower = true })
    world:addItem("baler.xml", "BALERS", { baler = true, pickup = true })
    world:addItem("plough.xml", "PLOWS", { plow = true })
    world:addItem("cultivator.xml", "CULTIVATORS", { cultivator = true })
    world:addDrill("drill.xml", "implement", 3000, { sowingMachine = true, cultivator = true })
    world:addItem("potatoPlanter.xml", "POTATOPLANTERS", { sowingMachine = true })
    local catalog = TheContractorFarmerFleet.buildCatalog()
    local ROLE = TheContractorFarmerFleet.ROLE
    local function only(role)
        local models = catalog.byRole[role]
        return #models == 1 and models[1].xmlFilename or tostring(#models)
    end
    assertEquals(only(ROLE.MOWER), "mower.xml", "not the self-propelled mower")
    assertEquals(only(ROLE.TEDDER), "tedder.xml")
    assertEquals(only(ROLE.RAKE), "rake.xml")
    assertEquals(only(ROLE.BALER), "baler.xml")
    assertEquals(only(ROLE.PLOUGH), "plough.xml")
    assertEquals(only(ROLE.CULTIVATOR), "cultivator.xml", "not the drill")
    assertEquals(only(ROLE.SEED_DRILL), "drill.xml", "not the planter")
end)

test("a corn header does when there's no grain header", function()
    local world = setup()
    world:addItem("combine.xml", "HARVESTERS", { drivable = true, combine = true }, { "cornHeader.xml" })
    world:addItem("cornHeader.xml", "CORNHEADERS", { cutter = true })
    local catalog = TheContractorFarmerFleet.buildCatalog()
    assertEquals(catalog.attachments["combine.xml"][1].xmlFilename, "cornHeader.xml")
end)

-- The manifest (125) --------------------------------------------------------------------------

test("125: of the base game's telehandler bale tools, only the spike meets the bale fork's manifest", function()
    setup()
    local F = TheContractorFarmerFleet
    local tools = {
        ["data/vehicles/magsi/telehandlerBaleFork/telehandlerBaleFork.xml"] = { dynamicMountAttacher = true },
        ["data/vehicles/magsi/telehandlerBaleGrab/telehandlerBaleGrab.xml"] = { baleGrab = true },
        ["data/vehicles/goeweil/rbg/rbg.xml"] = { baleGrab = true },
        ["data/vehicles/goeweil/btgqu/btgqu.xml"] = { baleGrab = true },
    }
    local spikes = {}
    for xml, specs in pairs(tools) do
        assertEquals(F.getAttachmentRoleForItem(xml, specs), "baleFork", xml .. " is a bale tool")
        if F.meetsManifest("baleFork", xml, specs) then
            table.insert(spikes, xml)
        end
    end
    assertEquals(table.concat(spikes, ","), "data/vehicles/magsi/telehandlerBaleFork/telehandlerBaleFork.xml")
    -- A grab that also mounts what it carries is still a grab.
    assertTrue(not F.meetsManifest("baleFork", "baleGrab.xml", { baleGrab = true, dynamicMountAttacher = true }))
    -- Unknown specs never meet a manifest; a role without one takes anything.
    assertTrue(not F.meetsManifest("baleFork", "telehandlerBaleFork.xml", nil))
    assertTrue(F.meetsManifest("smallTractor", "small.xml", { drivable = true }))
end)

test("125: a farmer is only ever given a spike, and no fork at all when there's no spike", function()
    local world = setup()
    world:addItem("teli.xml", "TELELOADERVEHICLES", DRIVES, { "grab.xml", "telehandlerBaleFork.xml" })
    world:addItem("grab.xml", "TELELOADERTOOLS", { baleGrab = true })
    world:addItem("telehandlerBaleFork.xml", "TELELOADERTOOLS", { dynamicMountAttacher = true })
    local catalog = TheContractorFarmerFleet.buildCatalog()
    assertEquals(#catalog.attachments["teli.xml"], 1)
    for _, roll in ipairs({ 0, 0.5, 0.99 }) do
        local farmer = world:addFarmer(1, 40, 77)
        TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, catalog, always(roll))
        local telehandler = TheContractorFarmerFleet.getMachinesByRole(farmer, "telehandler")[1]
        assertEquals(TheContractorFarmerFleet.getAttachment(farmer, telehandler).xmlFilename,
            "telehandlerBaleFork.xml")
    end

    -- Only grabs on the map's store: the telehandler, but no fork.
    world = setup()
    world:addItem("teli.xml", "TELELOADERVEHICLES", DRIVES, { "grab.xml" })
    world:addItem("grab.xml", "TELELOADERTOOLS", { baleGrab = true })
    local farmer = world:addFarmer(1, 40, 77)
    TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, TheContractorFarmerFleet.buildCatalog(),
        always(0.5))
    local counts = countRoles(farmer)
    assertEquals(counts.telehandler, 1)
    assertEquals(counts.baleFork, nil)
end)

-- A fleet from before 125: a small tractor the player changed (1), a
-- telehandler (2) with a grab (3), and a store with a spike and a grab.
local function addOldYardFleet(world)
    world:addItem("teli.xml", "TELELOADERVEHICLES", DRIVES, { "grab.xml", "telehandlerBaleFork.xml" })
    world:addItem("grab.xml", "TELELOADERTOOLS", { baleGrab = true })
    world:addItem("telehandlerBaleFork.xml", "TELELOADERTOOLS", { dynamicMountAttacher = true })
    world:addItem("small.xml", "TRACTORSS", DRIVES)
    world:addItem("small2.xml", "TRACTORSS", DRIVES)
    return world:addFarmer(1, 40, 77, {
        { id = 1, role = "smallTractor", xmlFilename = "small2.xml", seed = 4, hoursPerMonth = 30, fitted = {} },
        { id = 2, role = "telehandler", xmlFilename = "teli.xml", seed = 5, hours = 900, hoursDay = 2,
            hoursPerMonth = 30, fitted = {} },
        { id = 3, role = "baleFork", attachedTo = 2, xmlFilename = "grab.xml", seed = 6, hours = 900, hoursDay = 2,
            hoursPerMonth = 0, fitted = { hydraulics = 1 } },
    })
end

test("125: a grab from before becomes a spike under the same id; the telehandler and a tractor stay", function()
    local world = setup()
    local farmer = addOldYardFleet(world)
    local catalog = TheContractorFarmerFleet.buildCatalog()
    assertEquals(TheContractorFarmerFleet.enforceManifest(farmer, catalog, always(0.5)), 1)
    local fork = TheContractorFarmerFleet.getMachine(farmer, 3)
    assertEquals(fork.xmlFilename, "telehandlerBaleFork.xml")
    assertEquals(fork.attachedTo, 2)
    assertEquals(fork.role, "baleFork")
    assertTrue(fork.seed ~= 6, "a new seed")
    assertEquals(fork.hours, nil, "no age")
    assertEquals(next(fork.fitted), nil, "nothing fitted")
    local telehandler = TheContractorFarmerFleet.getMachine(farmer, 2)
    assertEquals(telehandler.seed, 5)
    assertEquals(telehandler.hours, 900)
    assertEquals(TheContractorFarmerFleet.getMachine(farmer, 1).xmlFilename, "small2.xml",
        "a tractor has no manifest, so the player's pick stays")
    assertEquals(#farmer.machines, 3, "nothing added or taken away")
    assertEquals(TheContractorFarmerFleet.enforceManifest(farmer, catalog, always(0.5)), 0, "once")
end)

test("125: a machine that's out, or one the store hasn't got, is left until next time", function()
    local world = setup()
    local farmer = addOldYardFleet(world)
    local catalog = TheContractorFarmerFleet.buildCatalog()
    local out = function(_, machine) return machine.id == 3 end
    assertEquals(TheContractorFarmerFleet.enforceManifest(farmer, catalog, always(0.5), out), 0)
    assertEquals(TheContractorFarmerFleet.getMachine(farmer, 3).xmlFilename, "grab.xml")
    assertEquals(TheContractorFarmerFleet.getMachine(farmer, 3).seed, 6)

    TheContractorFarmerFleet.getMachine(farmer, 3).xmlFilename = "modGrab.xml"
    assertEquals(TheContractorFarmerFleet.enforceManifest(farmer, catalog, always(0.5)), 0)
    assertEquals(TheContractorFarmerFleet.getMachine(farmer, 3).xmlFilename, "modGrab.xml")
end)

test("125: a farmer's trailer is one a tractor can tow, never a hooklift container or a semitrailer", function()
    local world = setup()
    world:addItem("tipper.xml", "TRAILERS", { trailer = true })
    world:addItem("lowTipper.xml", "TRAILERS", { trailer = true }, nil, { "trailerLow" })
    world:addItem("container.xml", "TRAILERS", { trailer = true }, nil, { "hookLift" })
    world:addItem("semi.xml", "TRAILERS", { trailer = true }, nil, { "semitrailer" })
    world:addItem("either.xml", "TRAILERS", { trailer = true }, nil, { "hookLift", "trailer" })
    local catalog = TheContractorFarmerFleet.buildCatalog()
    local found = {}
    for _, model in ipairs(catalog.byRole.trailer) do
        table.insert(found, model.xmlFilename)
    end
    assertEquals(table.concat(found, ","), "either.xml,lowTipper.xml,tipper.xml")
    -- A model whose file can't be read never meets it.
    assertTrue(not TheContractorFarmerFleet.meetsManifest("trailer", "missing.xml", { trailer = true }))
end)

test("125: a farmer's container from before becomes a towable trailer under the same id", function()
    local world = setup()
    world:addItem("tipper.xml", "TRAILERS", { trailer = true })
    world:addItem("container.xml", "TRAILERS", { trailer = true }, nil, { "hookLift" })
    local catalog = TheContractorFarmerFleet.buildCatalog()
    local farmer = world:addFarmer(1, 40, 77, {
        { id = 4, role = "trailer", xmlFilename = "container.xml", seed = 9, fitted = {} },
    })
    assertEquals(TheContractorFarmerFleet.enforceManifest(farmer, catalog, always(0.5)), 1)
    assertEquals(TheContractorFarmerFleet.getMachine(farmer, 4).xmlFilename, "tipper.xml")
end)

-- The recipe ---------------------------------------------------------------------------------

test("every farmer: a small and a medium tractor, a combine with its header and a trailer", function()
    local world = setup()
    addStore(world)
    local farmer = world:addFarmer(1, 40)
    local added = TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, TheContractorFarmerFleet.buildCatalog(),
        always(0.9))
    assertEquals(added, 5)
    local counts = countRoles(farmer)
    assertEquals(counts.smallTractor, 1)
    assertEquals(counts.mediumTractor, 1)
    assertEquals(counts.combine, 1)
    assertEquals(counts.header, 1)
    assertEquals(counts.trailer, 1)
    assertEquals(counts.telehandler, nil, "no yard")
    assertEquals(counts.largeTractor, nil, "not over 50 acres")

    local combine = TheContractorFarmerFleet.getMachinesByRole(farmer, "combine")[1]
    local header = TheContractorFarmerFleet.getAttachment(farmer, combine)
    assertEquals(header.role, "header")
    assertEquals(header.xmlFilename, "grainHeader.xml")
    -- 229: every machine, the header too, has hours and an age.
    assertNear(header.hours, 11.2, 0.001, "4-12 h at 0.9")
    assertTrue(header.ageMonths > 0)
    assertNear(combine.hours, 11.2, 0.001)
    assertTrue(combine.seed ~= nil)

    assertEquals(TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, TheContractorFarmerFleet.buildCatalog(),
        always(0.1)), 0, "made once")
end)

test("about half get a second small tractor, rolled with the first", function()
    local world = setup()
    addStore(world)
    local catalog = TheContractorFarmerFleet.buildCatalog()
    local lucky = world:addFarmer(1, 40)
    TheContractorFarmerFleet.ensureFleets({ lucky }, world.land, catalog, always(0.1))
    assertEquals(countRoles(lucky).smallTractor, 2)

    -- One small tractor already (116's): never a second later.
    local old = world:addFarmer(2, 40, nil, { { id = 1, xmlFilename = "small.xml", seed = 5, fitted = {} } })
    TheContractorFarmerFleet.ensureFleets({ old }, world.land, catalog, always(0.1))
    assertEquals(countRoles(old).smallTractor, 1)
end)

test("a farmer with a yard has a telehandler and a bale fork, and gets them when they gain one", function()
    local world = setup()
    addStore(world)
    local catalog = TheContractorFarmerFleet.buildCatalog()
    local farmer = world:addFarmer(1, 40, 77)
    TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, catalog, always(0.9))
    local telehandler = TheContractorFarmerFleet.getMachinesByRole(farmer, "telehandler")[1]
    assertEquals(telehandler.xmlFilename, "teli.xml")
    assertEquals(TheContractorFarmerFleet.getAttachment(farmer, telehandler).xmlFilename, "telehandlerBaleFork.xml")

    local later = world:addFarmer(2, 40)
    TheContractorFarmerFleet.ensureFleets({ later }, world.land, catalog, always(0.9))
    local before = #later.machines
    later.yardFarmlandId = 78
    assertEquals(TheContractorFarmerFleet.ensureFleets({ later }, world.land, catalog, always(0.9)), 2)
    assertEquals(#later.machines, before + 2)

    -- Losing the yard takes nothing away.
    later.yardFarmlandId = nil
    assertEquals(TheContractorFarmerFleet.ensureFleets({ later }, world.land, catalog, always(0.9)), 0)
    assertEquals(#later.machines, before + 2)
end)

test("a large tractor only over 50 acres and in the top 10% of farmers by land", function()
    local world = setup()
    local farmers = {}
    for id, acres in ipairs({ 60, 55, 45, 40 }) do
        table.insert(farmers, world:addFarmer(id, acres))
    end
    local ids = TheContractorFarmerFleet.getLargeTractorFarmerIds(farmers, world.land)
    assertTrue(ids[1] == true)
    assertTrue(ids[2] == nil, "over 50 but not in the top 10%")

    -- Eleven farmers: the top two.
    for id = 5, 11 do
        table.insert(farmers, world:addFarmer(id, 30))
    end
    ids = TheContractorFarmerFleet.getLargeTractorFarmerIds(farmers, world.land)
    assertTrue(ids[1] and ids[2])
    assertTrue(ids[3] == nil)

    -- Nobody over 50: nobody.
    world.land[1].acres, world.land[2].acres = 50, 48
    ids = TheContractorFarmerFleet.getLargeTractorFarmerIds(farmers, world.land)
    assertEquals(next(ids), nil)

    -- As well as the medium one.
    addStore(world)
    world.land[1].acres = 70
    TheContractorFarmerFleet.ensureFleets(farmers, world.land, TheContractorFarmerFleet.buildCatalog(), always(0.9))
    local counts = countRoles(farmers[1])
    assertEquals(counts.largeTractor, 1)
    assertEquals(counts.mediumTractor, 1)
    assertEquals(countRoles(farmers[2]).largeTractor, nil)
end)

test("116's machines get a role from their category, keep everything, and new ones never reuse an id", function()
    local world = setup()
    addStore(world)
    local farmer = world:addFarmer(1, 40, nil, {
        { id = 1, xmlFilename = "small.xml", seed = 5, hours = 20, fitted = { battery = 4 } },
        { id = 5, xmlFilename = "large.xml", seed = 6, fitted = {} },
        { id = 3, xmlFilename = "gone.xml", seed = 7, fitted = {} },
    })
    TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, TheContractorFarmerFleet.buildCatalog(), always(0.9))
    local small = TheContractorFarmerFleet.getMachine(farmer, 1)
    assertEquals(small.role, "smallTractor")
    assertEquals(small.hours, 20, "229: ADS's hours under its point kept")
    assertEquals(small.fitted.battery, 4)
    assertEquals(TheContractorFarmerFleet.getMachine(farmer, 5).role, "largeTractor", "kept though not top 10%")
    assertEquals(TheContractorFarmerFleet.getMachine(farmer, 3).role, "mediumTractor", "a model that's gone")
    -- So the medium's there already: a combine, its header and a trailer.
    assertEquals(#farmer.machines, 6)
    local seen = {}
    for _, machine in ipairs(farmer.machines) do
        assertTrue(not seen[machine.id], "ids are unique")
        seen[machine.id] = true
        if machine.role == "combine" or machine.role == "header" or machine.role == "trailer" then
            assertTrue(machine.id > 5, "after the highest")
        end
    end
end)

test("nothing in the store for a role: left out, and a combine with nothing that fits has no header", function()
    local world = setup()
    world:addItem("small.xml", "TRACTORSS", DRIVES)
    world:addItem("bareCombine.xml", "HARVESTERS", { drivable = true, combine = true })
    local farmer = world:addFarmer(1, 40)
    TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, TheContractorFarmerFleet.buildCatalog(), always(0.9))
    local counts = countRoles(farmer)
    assertEquals(counts.smallTractor, 1)
    assertEquals(counts.combine, 1)
    assertEquals(counts.header, nil)
    assertEquals(counts.mediumTractor, nil)
end)

test("on the live map, everyone's fleet at once, server only", function()
    local world = setup()
    addStore(world)
    world:load("src/business/FarmerSplit.lua")
    local farmers = TheContractorFarmers.new()
    farmers.officialId = 99
    farmers.people[99] = { id = 99, name = "The Official", isOfficial = true, farmlandIds = {} }
    farmers.people[1] = world:addFarmer(1, 60, 77)
    farmers.people[2] = world:addFarmer(2, 40)
    g_currentMission.TheContractor.Farmers = farmers
    TheContractorFarmerSplit.getFieldFarmlands = function()
        return { world.land[1], world.land[2] }
    end

    g_currentMission.getIsServer = function() return false end
    assertEquals(TheContractorFarmerFleet.ensureAll(), 0)
    g_currentMission.getIsServer = function() return true end
    assertTrue(TheContractorFarmerFleet.ensureAll() > 0)
    assertEquals(countRoles(farmers.people[1]).largeTractor, 1, "the biggest of two, over 50")
    assertEquals(countRoles(farmers.people[1]).telehandler, 1)
    assertEquals(farmers.people[99].machines, nil, "never the official")
end)

-- Hours and footprint ---------------------------------------------------------------------

test("a machine's hours are its record's", function()
    setup()
    assertEquals(TheContractorFarmerFleet.getHours({}), nil)
    assertEquals(TheContractorFarmerFleet.getHours({ hours = 7.5 }), 7.5)
end)

test("a machine and its attachment take the ground of both, its centre moved forward", function()
    setup()
    local model = { xmlFilename = "combine.xml", width = 4, length = 9, height = 4, widthOffset = 0, lengthOffset = 0.5 }
    assertEquals(TheContractorFarmerFleet.getFootprint(model, nil), model)
    local footprint = TheContractorFarmerFleet.getFootprint(model, { width = 9, length = 2, height = 2 })
    assertEquals(footprint.width, 9)
    assertEquals(footprint.length, 11)
    assertEquals(footprint.height, 4)
    assertNear(footprint.lengthOffset, 1.5, 0.001)
    assertEquals(footprint.xmlFilename, "combine.xml")
    assertEquals(model.length, 9, "the model's untouched")
end)

-- Editing (122) ------------------------------------------------------------------------------

-- A store to edit in: two combines a grain header fits, one that only takes
-- its own header, one with none, two small tractors of other brands, and a
-- telehandler that takes a spike or a grab.
local function addEditStore(world)
    world:addItem("small.xml", "TRACTORSS", DRIVES).brandIndex = 2
    world:addItem("small2.xml", "TRACTORSS", DRIVES).brandIndex = 1
    world:addItem("medium.xml", "TRACTORSM", DRIVES)
    world:addItem("tipper.xml", "TRAILERS", { trailer = true })
    world:addItem("combine.xml", "HARVESTERS", { drivable = true, combine = true }, { "grainHeader.xml" })
    world:addItem("combine2.xml", "HARVESTERS", { drivable = true, combine = true },
        { "grainHeader.xml", "wideHeader.xml" })
    world:addItem("combine3.xml", "HARVESTERS", { drivable = true, combine = true }, { "ownHeader.xml" })
    world:addItem("bareCombine.xml", "HARVESTERS", { drivable = true, combine = true })
    world:addItem("grainHeader.xml", "CUTTERS", { cutter = true })
    world:addItem("wideHeader.xml", "CUTTERS", { cutter = true })
    world:addItem("ownHeader.xml", "CUTTERS", { cutter = true })
    world:addItem("teli.xml", "TELELOADERVEHICLES", DRIVES, { "baleGrab.xml", "telehandlerBaleFork.xml" })
    world:addItem("baleGrab.xml", "TELELOADERTOOLS", { baleGrab = true })
    world:addItem("telehandlerBaleFork.xml", "TELELOADERTOOLS", { dynamicMountAttacher = true })
    g_brandManager = {
        getBrandByIndex = function(_, index) return ({ { title = "Alpha" }, { title = "Zulu" } })[index] end,
    }
end

-- Farmer 1 with a fleet (always the first model of each), the official,
-- a company for farm 1 and nothing out. The real events.
local function setupEdit()
    local world = setup()
    addEditStore(world)
    local tc = g_currentMission.TheContractor
    local farmers = TheContractorFarmers.new()
    farmers.officialId = 99
    farmers.people[99] = { id = 99, name = "The Official", gender = "female", isOfficial = true, farmlandIds = {},
        targetAcres = 0 }
    local farmer = world:addFarmer(1, 40)
    farmer.gender, farmer.targetAcres = "male", 40
    farmers.people[1] = farmer
    Enterable = {}
    world:load("src/util/TCWorkerAppearance.lua")
    TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, TheContractorFarmerFleet.buildCatalog(), always(0))
    tc.Farmers = farmers
    world.companies = { [1] = true }
    tc.Company = { hasCompany = function(_, farmId) return world.companies[farmId] == true end }
    tc.RepairContracts = { arrivals = {}, removals = {} }
    world.fleetChanges, world.results = {}, {}
    TheContractorFarmers.onFleetChanged = function(_, personId) table.insert(world.fleetChanges, personId) end
    tc.MenuContractor = {
        onFarmerMachineEdited = function(_, personId, machineId, problem, repickedId)
            table.insert(world.results, { personId = personId, machineId = machineId, problem = problem,
                repickedId = repickedId })
        end,
    }
    world.events = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.events, event) end }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    world:load("src/events/TCFarmerFleetEvent.lua")
    world:load("src/events/TCEditFarmerMachineEvent.lua")
    world.farmer = farmer
    world.combine = TheContractorFarmerFleet.getMachinesByRole(farmer, "combine")[1]
    world.header = TheContractorFarmerFleet.getAttachment(farmer, world.combine)
    world.small = TheContractorFarmerFleet.getMachinesByRole(farmer, "smallTractor")[1]
    return world
end

local function xmlList(models)
    local list = {}
    for _, model in ipairs(models) do
        table.insert(list, model.xmlFilename)
    end
    return table.concat(list, ",")
end

test("122: the models a machine may be: its role's by brand then name, an attachment only what fits", function()
    local world = setupEdit()
    local catalog = TheContractorFarmerFleet.buildCatalog()
    assertEquals(world.combine.xmlFilename, "combine.xml")
    assertEquals(xmlList(TheContractorFarmerFleet.getModelChoices(catalog, world.farmer, world.small)),
        "small2.xml,small.xml", "Alpha before Zulu")
    assertEquals(xmlList(TheContractorFarmerFleet.getModelChoices(catalog, world.farmer, world.combine)),
        "combine.xml,combine2.xml,combine3.xml", "not the combine nothing fits")
    assertEquals(xmlList(TheContractorFarmerFleet.getModelChoices(catalog, world.farmer, world.header)),
        "grainHeader.xml")
    world.combine.xmlFilename = "combine2.xml"
    assertEquals(xmlList(TheContractorFarmerFleet.getModelChoices(catalog, world.farmer, world.header)),
        "grainHeader.xml,wideHeader.xml")
end)

test("122: the server refuses an edit without a company, for the official, of no machine, a wrong model, or out", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local P = F.EDIT_PROBLEM
    local catalog = F.buildCatalog()
    local official = g_currentMission.TheContractor.Farmers:getOfficial()
    assertEquals(F.getEditProblem(2, world.farmer, world.small.id, "small2.xml", catalog), P.NO_COMPANY)
    assertEquals(F.getEditProblem(1, official, world.small.id, "small2.xml", catalog), P.NOT_FARMER)
    assertEquals(F.getEditProblem(1, nil, world.small.id, "small2.xml", catalog), P.NOT_FARMER)
    assertEquals(F.getEditProblem(1, world.farmer, 99, "small2.xml", catalog), P.NO_MACHINE)
    assertEquals(F.getEditProblem(1, world.farmer, world.small.id, "medium.xml", catalog), P.BAD_MODEL,
        "another role's model")
    assertEquals(F.getEditProblem(1, world.farmer, world.combine.id, "bareCombine.xml", catalog), P.BAD_MODEL,
        "nothing fits it")
    assertEquals(F.getEditProblem(1, world.farmer, world.header.id, "ownHeader.xml", catalog), P.BAD_MODEL,
        "doesn't fit the combine")
    assertEquals(F.getEditProblem(1, world.farmer, world.small.id, "small2.xml", catalog), nil)

    -- Out: the machine itself, or the combine its header goes on.
    local repairContracts = g_currentMission.TheContractor.RepairContracts
    table.insert(repairContracts.arrivals, { farmerId = 1, machineId = world.combine.id })
    assertEquals(F.getEditProblem(1, world.farmer, world.combine.id, "combine2.xml", catalog), P.OUT)
    assertEquals(F.getEditProblem(1, world.farmer, world.header.id, "grainHeader.xml", catalog), P.OUT)
    assertEquals(F.getEditProblem(1, world.farmer, world.small.id, "small2.xml", catalog), nil)
    -- Arrived and collected: allowed again.
    table.remove(repairContracts.arrivals)
    assertEquals(F.getEditProblem(1, world.farmer, world.combine.id, "combine2.xml", catalog), nil)

    -- On a live workshop job; then done, but its header still to collect.
    local job = { workshop = { farmerId = 1, machineId = world.combine.id }, isTerminal = function() return false end }
    g_currentMission.TheContractor.Jobs = { jobsByFarm = { [1] = { job } } }
    assertEquals(F.getEditProblem(1, world.farmer, world.combine.id, "combine2.xml", catalog), P.OUT)
    job.isTerminal = function() return true end
    table.insert(repairContracts.removals, { farmerId = 1, machineId = world.header.id })
    assertEquals(F.getEditProblem(1, world.farmer, world.combine.id, "combine2.xml", catalog), P.OUT)
    table.remove(repairContracts.removals)
    assertEquals(F.getEditProblem(1, world.farmer, world.combine.id, "combine2.xml", catalog), nil)
end)

test("122: a changed machine is a new one under the same id; a header that still fits is kept", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local small = world.small
    small.hours, small.ageMonths, small.fitted = 20, 15, { battery = 3 }
    local id, seed = small.id, small.seed
    local count = #world.farmer.machines
    math.randomseed(7)

    assertEquals(F.editMachine(1, 1, id, "small2.xml"), nil)
    assertEquals(small.xmlFilename, "small2.xml")
    assertEquals(small.id, id)
    assertTrue(small.seed ~= seed, "a new seed")
    -- 229: a fresh start age, and the player's choice kept.
    assertTrue(small.hours >= 4 and small.hours <= 12, "a fresh 4-12 h")
    assertTrue(small.ageMonths ~= 15)
    assertTrue(small.edited)
    assertEquals(next(small.fitted), nil, "nothing fitted")
    assertEquals(#world.farmer.machines, count, "nothing added or taken away")
    assertEquals(table.concat(world.fleetChanges, ","), "1")
    assertEquals(#world.results, 1)
    assertEquals(world.results[1].problem, nil)
    assertEquals(world.results[1].repickedId, nil)
    -- Everyone's told: the fleet, then how it went.
    assertEquals(#world.events, 2)
    assertEquals(world.events[1].personId, 1)
    assertEquals(world.events[2].isResult, true)

    -- A combine the grain header still fits keeps it as it was.
    local header = world.header
    header.seed, header.hours, header.ageMonths = 77, 20, 30
    assertEquals(F.editMachine(1, 1, world.combine.id, "combine2.xml"), nil)
    assertEquals(world.combine.xmlFilename, "combine2.xml")
    assertEquals(header.xmlFilename, "grainHeader.xml")
    assertEquals(header.seed, 77)
    assertEquals(header.hours, 20)
    assertEquals(header.ageMonths, 30)
    assertEquals(world.results[2].repickedId, nil)

    -- The same model again changes nothing.
    world.events = {}
    seed = small.seed
    assertEquals(F.editMachine(1, 1, id, "small2.xml"), nil)
    assertEquals(small.seed, seed)
    assertEquals(#world.events, 0)
end)

test("122: a combine its header doesn't fit gets a new header, and the player's told", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local header = world.header
    header.seed, header.hours, header.ageMonths, header.fitted = 77, 20, 30, { knife = 2 }
    local headerId = header.id

    assertEquals(F.editMachine(1, 1, world.combine.id, "combine3.xml"), nil)
    assertEquals(header.id, headerId)
    assertEquals(header.attachedTo, world.combine.id)
    assertEquals(header.xmlFilename, "ownHeader.xml")
    assertTrue(header.seed ~= 77)
    assertTrue(header.hours >= 4 and header.hours <= 12, "229: a fresh start age")
    assertTrue(header.ageMonths ~= 30)
    assertEquals(next(header.fitted), nil)
    assertEquals(world.results[1].repickedId, headerId)
    assertEquals(world.events[2].repickedId, headerId)
end)

test("122: a refused edit changes nothing and tells the farm why", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local before = world.small.xmlFilename
    assertEquals(F.editMachine(1, 1, world.small.id, "medium.xml"), F.EDIT_PROBLEM.BAD_MODEL)
    assertEquals(world.small.xmlFilename, before)
    assertEquals(#world.fleetChanges, 0)
    assertEquals(world.results[1].problem, F.EDIT_PROBLEM.BAD_MODEL)
    assertEquals(#world.events, 1, "only the result")
    assertEquals(world.events[1].problem, F.EDIT_PROBLEM.BAD_MODEL)

    -- Another farm's result isn't this player's to hear.
    assertEquals(F.editMachine(2, 1, world.small.id, "small2.xml"), F.EDIT_PROBLEM.NO_COMPANY)
    assertEquals(#world.results, 1)
end)

test("122: a client's request, the fleet and the result over the wire", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local toServer = { getIsServer = function() return false end }
    local fromServer = { getIsServer = function() return true end }

    -- The request runs the server's edit.
    local stream = world:newStream()
    TCEditFarmerMachineEvent.new(1, 1, world.combine.id, "combine3.xml"):writeStream(stream, toServer)
    TCEditFarmerMachineEvent.emptyNew():readStream(stream, toServer)
    assertEquals(world.combine.xmlFilename, "combine3.xml")
    assertEquals(#world.events, 2)

    -- A client applying what the server sent: only id, role, model and
    -- attachedTo.
    local server = g_currentMission.TheContractor.Farmers
    local client = TheContractorFarmers.new()
    client.people[1] = { id = 1, name = "Farmer 1", farmlandIds = { 1 } }
    g_currentMission.TheContractor.Farmers = client
    g_currentMission.getIsServer = function() return false end
    world.results = {}
    for _, event in ipairs(world.events) do
        stream = world:newStream()
        event:writeStream(stream, fromServer)
        getmetatable(event).emptyNew():readStream(stream, fromServer)
    end
    local person = client:getPerson(1)
    assertEquals(#person.machines, #server:getPerson(1).machines)
    local combine = F.getMachine(person, world.combine.id)
    assertEquals(combine.xmlFilename, "combine3.xml")
    assertEquals(combine.role, "combine")
    assertEquals(combine.seed, nil, "the seed stays on the server")
    assertEquals(combine.fitted, nil)
    local header = F.getAttachment(person, combine)
    assertEquals(header.id, world.header.id)
    assertEquals(header.xmlFilename, "ownHeader.xml")
    assertEquals(table.concat(world.fleetChanges, ","), "1,1", "the server's, then the client's")
    assertEquals(#world.results, 1)
    assertEquals(world.results[1].repickedId, world.header.id)
end)

test("122: an edited machine survives a save, and a joining client gets the fleet", function()
    local world = setupEdit()
    TheContractorFarmerFleet.editMachine(1, 1, world.small.id, "small2.xml")
    local farmers = g_currentMission.TheContractor.Farmers

    local xmlFile = {}
    farmers:saveToXmlFile(xmlFile)
    local loaded = TheContractorFarmers.new()
    loaded:loadFromXMLFile(xmlFile)
    local small = TheContractorFarmerFleet.getMachine(loaded:getPerson(1), world.small.id)
    assertEquals(small.xmlFilename, "small2.xml")
    assertEquals(small.seed, world.small.seed)
    assertNear(small.hours, world.small.hours, 0.001)
    assertEquals(small.ageMonths, world.small.ageMonths)
    assertEquals(small.edited, true, "229: the player's choice")

    local stream = world:newStream()
    farmers:writeInitialClientState(stream)
    local client = TheContractorFarmers.new()
    client:readInitialClientState(stream)
    local person = client:getPerson(1)
    assertEquals(#person.machines, #world.farmer.machines)
    assertEquals(TheContractorFarmerFleet.getMachine(person, world.small.id).xmlFilename, "small2.xml")
    assertEquals(TheContractorFarmerFleet.getMachine(person, world.header.id).attachedTo, world.combine.id)
    assertEquals(client:getOfficial().machines, nil)
end)

test("122: a fleet that grows on the live map goes to the clients", function()
    local world = setupEdit()
    world:load("src/business/FarmerSplit.lua")
    TheContractorFarmerSplit.getFieldFarmlands = function()
        return { world.land[1] }
    end
    world.farmer.yardFarmlandId = 77
    assertEquals(TheContractorFarmerFleet.ensureAll(), 2, "a telehandler and its fork")
    assertEquals(#world.events, 1)
    assertEquals(world.events[1].personId, 1)
    assertEquals(#world.events[1].machines, #world.farmer.machines)
end)

test("125: the fork's edit list only offers spikes, and the server refuses a grab", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    world:load("src/business/FarmerSplit.lua")
    TheContractorFarmerSplit.getFieldFarmlands = function()
        return { world.land[1] }
    end
    world.farmer.yardFarmlandId = 77
    F.ensureAll()
    local telehandler = F.getMachinesByRole(world.farmer, "telehandler")[1]
    local fork = F.getAttachment(world.farmer, telehandler)
    local catalog = F.buildCatalog()
    assertEquals(xmlList(F.getModelChoices(catalog, world.farmer, fork)), "telehandlerBaleFork.xml")
    assertEquals(F.editMachine(1, 1, fork.id, "baleGrab.xml"), F.EDIT_PROBLEM.BAD_MODEL)
    assertEquals(fork.xmlFilename, "telehandlerBaleFork.xml")
end)

test("125: on the live map, a grab out on a job is left, then changed once it's back, and clients are told", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    world:load("src/business/FarmerSplit.lua")
    TheContractorFarmerSplit.getFieldFarmlands = function()
        return { world.land[1] }
    end
    world.farmer.yardFarmlandId = 77
    F.ensureAll()
    local telehandler = F.getMachinesByRole(world.farmer, "telehandler")[1]
    local fork = F.getAttachment(world.farmer, telehandler)
    fork.xmlFilename = "baleGrab.xml"

    -- The telehandler's out, so its fork is too.
    local repairContracts = g_currentMission.TheContractor.RepairContracts
    table.insert(repairContracts.arrivals, { farmerId = 1, machineId = telehandler.id })
    world.events = {}
    assertEquals(F.ensureAll(), 0)
    assertEquals(fork.xmlFilename, "baleGrab.xml")
    assertEquals(#world.events, 0)

    table.remove(repairContracts.arrivals)
    assertEquals(F.ensureAll(), 1)
    assertEquals(fork.xmlFilename, "telehandlerBaleFork.xml")
    assertEquals(#world.events, 1)
    assertEquals(world.events[1].personId, 1)
end)

-- 226: implements in the fleets -------------------------------------------------------------

-- addStore's, a medium tractor of 150 hp, and one of each implement that it
-- can pull (needing power) and a second, too heavy for it, of some.
local function addImplements(world)
    local function needs(item, hp)
        item.specs.neededPower = { base = hp, config = {} }
        return item
    end
    for _, item in ipairs(world.items) do
        if item.xmlFilename == "medium.xml" then
            item.specs.power = 150
        end
    end
    needs(world:addItem("cultivator.xml", "CULTIVATORS", { cultivator = true }, nil, { "implement" }), 120)
    needs(world:addItem("bigCultivator.xml", "CULTIVATORS", { cultivator = true }, nil, { "implement" }), 300)
    needs(world:addDrill("drill.xml", "implement", 3000), 140)
    needs(world:addItem("plough.xml", "PLOWS", { plow = true }, nil, { "implement" }), 100)
    world:addItem("mower.xml", "MOWERS", { mower = true }, nil, { "implement" })
    world:addItem("tedder.xml", "TEDDERS", { tedder = true }, nil, { "implement" })
    world:addItem("rake.xml", "WINDROWERS", { windrower = true }, nil, { "implement" })
    needs(world:addItem("baler.xml", "BALERS", { baler = true }, nil, { "trailer" }), 90)
end

local function addImplementStore(world)
    addStore(world)
    addImplements(world)
end

local TILLAGE = { "cultivator", "seedDrill", "plough" }
local GRASS = { "mower", "tedder", "rake", "baler" }

test("226: every farmer a cultivator and a drill, and about half a plough, rolled once", function()
    local world = setup()
    addImplementStore(world)
    local catalog = TheContractorFarmerFleet.buildCatalog()
    local lucky, unlucky = world:addFarmer(1, 40), world:addFarmer(2, 40)
    TheContractorFarmerFleet.ensureFleets({ lucky }, world.land, catalog, always(0.1))
    TheContractorFarmerFleet.ensureFleets({ unlucky }, world.land, catalog, always(0.9))
    assertEquals(countRoles(lucky).cultivator, 1)
    assertEquals(countRoles(lucky).seedDrill, 1)
    assertEquals(countRoles(lucky).plough, 1)
    assertEquals(countRoles(unlucky).cultivator, 1)
    assertEquals(countRoles(unlucky).seedDrill, 1)
    assertEquals(countRoles(unlucky).plough, nil)
    for _, role in ipairs(GRASS) do
        assertEquals(countRoles(lucky)[role], nil, "no grass: " .. role)
    end

    -- Rolled once: a farmer without one never gets one later.
    assertEquals(TheContractorFarmerFleet.ensureFleets({ unlucky }, world.land, catalog, always(0.1)), 0)
    assertEquals(countRoles(unlucky).plough, nil)
end)

test("226: the grass kit for a farmer with grass, gained when they sow it and kept after", function()
    local world = setup()
    addImplementStore(world)
    local catalog = TheContractorFarmerFleet.buildCatalog()
    local farmer = world:addFarmer(1, 40)
    TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, catalog, always(0.9), nil, {})
    assertEquals(countRoles(farmer).mower, nil)

    assertEquals(TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, catalog, always(0.9), nil,
        { [1] = true }), 4)
    for _, role in ipairs(GRASS) do
        assertEquals(countRoles(farmer)[role], 1, role)
    end

    assertEquals(TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, catalog, always(0.9), nil, {}), 0,
        "kept once the grass is gone")
    assertEquals(countRoles(farmer).baler, 1)
end)

test("226: the farmers with grass on a field of theirs, a map's own grasses too", function()
    local world = setup()
    local GRASS_INDEX, CLOVER_INDEX, WHEAT_INDEX = 1, 2, 3
    TheContractorJobGeneration = {
        isGrass = function(index) return index == GRASS_INDEX or index == CLOVER_INDEX end,
    }
    local function field(farmlandId, fruitTypeIndex)
        return {
            getFarmland = function() return { getId = function() return farmlandId end } end,
            getFieldState = function() return { fruitTypeIndex = fruitTypeIndex } end,
        }
    end
    g_fieldManager = {
        getFields = function()
            return { field(10, WHEAT_INDEX), field(11, CLOVER_INDEX), field(20, WHEAT_INDEX), field(30, GRASS_INDEX) }
        end,
    }
    local farmers = {
        { id = 1, farmlandIds = { 10, 11 } },
        { id = 2, farmlandIds = { 20 } },
    }
    local ids = TheContractorFarmerFleet.getGrassFarmerIds(farmers)
    assertEquals(ids[1], true, "clover counts")
    assertEquals(ids[2], nil, "wheat only")
    assertEquals(ids[3], nil, "farmland 30 is nobody's")
end)

test("226: a drill works alone: hitched to a tractor, with seed of its own", function()
    local world = setup()
    addStore(world)
    world:addDrill("drill.xml", "implement", 3000)
    world:addDrill("trailedDrill.xml", "trailerLow", 5800)
    world:addDrill("hopperFed.xml", "implement", 0)
    world:addDrill("harrowMounted.xml", "seederOnHarrow", 1500)
    local catalog = TheContractorFarmerFleet.buildCatalog()
    assertEquals(xmlList(catalog.byRole.seedDrill), "drill.xml,trailedDrill.xml")
end)

test("226: nothing needs more power than the medium tractor; an auction's lots are any", function()
    local world = setup()
    addImplementStore(world)
    local catalog = TheContractorFarmerFleet.buildCatalog()
    local farmer = world:addFarmer(1, 40)
    TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, catalog, always(0))
    local cultivator = TheContractorFarmerFleet.getMachinesByRole(farmer, "cultivator")[1]
    assertEquals(cultivator.xmlFilename, "cultivator.xml", "never the 300 hp one, the first on the list")
    assertEquals(xmlList(TheContractorFarmerFleet.getModelChoices(catalog, farmer, cultivator)), "cultivator.xml",
        "nor offered in an edit")
    assertEquals(xmlList(TheContractorFarmerFleet.getRoleModels(catalog, "cultivator")),
        "bigCultivator.xml,cultivator.xml", "135's lots")

    -- A weaker medium tractor: what it can't pull becomes what it can.
    local weak = world:addItem("weakMedium.xml", "TRACTORSM", DRIVES)
    weak.specs.power = 110
    local mediums = TheContractorFarmerFleet.getMachinesByRole(farmer, "mediumTractor")
    assertEquals(#mediums, 2)
    mediums[1].xmlFilename = "weakMedium.xml"
    assertEquals(TheContractorFarmerFleet.getPowerLimit(farmer), 150, "249: the stronger of the two pulls them")
    mediums[2].xmlFilename = "weakMedium.xml"
    TheContractorFarmerFleet.clearCatalog()
    catalog = TheContractorFarmerFleet.buildCatalog()
    local drill = TheContractorFarmerFleet.getMachinesByRole(farmer, "seedDrill")[1]
    local drillId = drill.id
    assertEquals(TheContractorFarmerFleet.enforceManifest(farmer, catalog, always(0)), 0,
        "nothing it can pull instead: left as it is")
    world:addDrill("smallDrill.xml", "implement", 1000).specs.neededPower = { base = 80, config = {} }
    TheContractorFarmerFleet.clearCatalog()
    catalog = TheContractorFarmerFleet.buildCatalog()
    assertEquals(TheContractorFarmerFleet.enforceManifest(farmer, catalog, always(0)), 1, "the drill, not the rest")
    assertEquals(drill.xmlFilename, "smallDrill.xml")
    assertEquals(drill.id, drillId, "under the same id")
    assertEquals(cultivator.xmlFilename, "cultivator.xml", "120 hp: still pullable")
end)

test("226: an older fleet gains the new kit under new ids, and nothing it had changes", function()
    local world = setup()
    addStore(world)
    local farmer = world:addFarmer(1, 40)
    TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, TheContractorFarmerFleet.buildCatalog(), always(0.1))
    local before = {}
    local maxId = 0
    for _, machine in ipairs(farmer.machines) do
        before[machine.id] = machine.xmlFilename .. "/" .. machine.seed
        maxId = math.max(maxId, machine.id)
    end

    addImplements(world)
    TheContractorFarmerFleet.clearCatalog()
    local added = TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, TheContractorFarmerFleet.buildCatalog(),
        always(0.1), nil, { [1] = true })
    assertEquals(added, 7, "cultivator, drill, plough and the grass kit")
    for _, machine in ipairs(farmer.machines) do
        if before[machine.id] ~= nil then
            assertEquals(machine.xmlFilename .. "/" .. machine.seed, before[machine.id])
        else
            assertTrue(machine.id > maxId, "a new id")
        end
    end
    for _, role in ipairs(TILLAGE) do
        assertEquals(countRoles(farmer)[role], 1, role)
    end
end)

test("226: a farm swapping a medium tractor for a weaker one changes the implements it can't pull", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local function needs(item, hp)
        item.specs.neededPower = { base = hp, config = {} }
        return item
    end
    for _, item in ipairs(world.items) do
        if item.xmlFilename == "medium.xml" then
            item.specs.power = 200
        end
    end
    needs(world:addItem("bigCultivator.xml", "CULTIVATORS", { cultivator = true }, nil, { "implement" }), 180)
    needs(world:addItem("smallCultivator.xml", "CULTIVATORS", { cultivator = true }, nil, { "implement" }), 90)
    world:addItem("weakMedium.xml", "TRACTORSM", DRIVES).specs.power = 100
    F.clearCatalog()
    F.ensureFleets({ world.farmer }, world.land, F.buildCatalog(), always(0))
    local cultivator = F.getMachinesByRole(world.farmer, "cultivator")[1]
    assertEquals(cultivator.xmlFilename, "bigCultivator.xml")

    local mediums = F.getMachinesByRole(world.farmer, "mediumTractor")
    assertEquals(#mediums, 2)
    assertEquals(F.editMachine(1, 1, mediums[1].id, "weakMedium.xml"), nil)
    assertEquals(cultivator.xmlFilename, "bigCultivator.xml", "249: the stronger one still pulls it")
    world.events = {}
    assertEquals(F.editMachine(1, 1, mediums[2].id, "weakMedium.xml"), nil)
    assertEquals(cultivator.xmlFilename, "smallCultivator.xml", "changed with it")
    assertEquals(world.events[1].personId, 1, "the clients are sent the fleet")
end)

-- 228: the fleet dialog -----------------------------------------------------------------------

test("228: the dialog's cards: each machine in fleet order, its attachment straight after", function()
    setup()
    local machines = {
        { id = 5, role = "baleFork", attachedTo = 4 },
        { id = 3, role = "header", attachedTo = 2 },
        { id = 4, role = "telehandler" },
        { id = 2, role = "combine" },
        { id = 1, role = "smallTractor" },
        { id = 7, role = "plough" },
        { id = 6, role = "header", attachedTo = 99 },
    }
    local order = {}
    for _, card in ipairs(TheContractorFarmerFleet.getCardOrder(machines)) do
        table.insert(order, card.machine.id .. (card.isAttachment and "a" or ""))
    end
    assertEquals(table.concat(order, ","), "1,2,3a,4,5a,7,6a", "an attachment whose machine's gone goes last")
end)

test("228: the server answers the asking client alone with the machines out, attachments with them", function()
    local world = setupEdit()
    local tc = g_currentMission.TheContractor
    world:load("src/events/TCFarmerFleetStatusEvent.lua")
    tc.RepairContracts.arrivals = { { farmerId = 1, machineId = world.combine.id } }
    tc.Jobs = { jobsByFarm = {} }

    local sent = {}
    local toServer = { getIsServer = function() return false end,
        sendEvent = function(_, event) table.insert(sent, event) end }
    local stream = world:newStream()
    TCFarmerFleetStatusEvent.newRequest(1):writeStream(stream, toServer)
    TCFarmerFleetStatusEvent.emptyNew():readStream(stream, toServer)
    assertEquals(#sent, 1, "to that connection")
    assertEquals(#world.events, 0, "never broadcast")
    local expected = { world.combine.id, world.header.id }
    table.sort(expected)
    assertEquals(table.concat(sent[1].outIds, ","), table.concat(expected, ","), "the combine and its header")

    -- The official has none.
    sent = {}
    TCFarmerFleetStatusEvent.newRequest(99):run(toServer)
    assertEquals(#sent[1].outIds, 0)
end)

test("228: the answer reaches the open dialog for that farmer only", function()
    local world = setupEdit()
    world:load("src/events/TCFarmerFleetStatusEvent.lua")
    -- Vanilla's MessageDialog.getIsOpen is static, answering for its own
    -- instance: never open as far as our dialog's concerned.
    MessageDialog = { new = function(_, mt) return setmetatable({}, mt) end, getIsOpen = function() return false end }
    world:load("src/gui/TCFarmerFleetDialog.lua")
    local dialog = TCFarmerFleetDialog.new()
    TCFarmerFleetDialog.INSTANCE = dialog
    local reloads = 0
    dialog.fleetList = { reloadData = function() reloads = reloads + 1 end }
    dialog.showDetails = function() end
    dialog.isOpen = true
    dialog.personId = 1

    local fromServer = { getIsServer = function() return true end }
    local stream = world:newStream()
    TCFarmerFleetStatusEvent.newResult(2, { world.combine.id }):writeStream(stream, fromServer)
    TCFarmerFleetStatusEvent.emptyNew():readStream(stream, fromServer)
    assertEquals(dialog.outIds, nil, "another farmer's answer is dropped")

    stream = world:newStream()
    TCFarmerFleetStatusEvent.newResult(1, { world.combine.id }):writeStream(stream, fromServer)
    TCFarmerFleetStatusEvent.emptyNew():readStream(stream, fromServer)
    assertEquals(dialog:isOut(world.combine), true)
    assertEquals(dialog:isOut(world.small), false)
    assertEquals(reloads, 1)

    dialog.isOpen = false
    dialog.outIds = nil
    TCFarmerFleetStatusEvent.onResult(1, { world.small.id })
    assertEquals(dialog.outIds, nil, "nor once it's closed")
end)

test("228: a card's link row: the machine an attachment's on, or what's on a machine", function()
    local world = setupEdit()
    MessageDialog = { new = function(_, mt) return setmetatable({}, mt) end }
    world:load("src/gui/TCFarmerFleetDialog.lua")
    local onRow = TCFarmerFleetDialog.getLinkRow(world.farmer, world.header)
    assertEquals(onRow.labelKey, "tc_fleetDialog_on")
    assertEquals(onRow.value, TheContractorFarmerFleet.getModelName(world.combine.xmlFilename))
    local withRow = TCFarmerFleetDialog.getLinkRow(world.farmer, world.combine)
    assertEquals(withRow.labelKey, "tc_fleetDialog_with")
    assertEquals(withRow.value, TheContractorFarmerFleet.getModelName(world.header.xmlFilename))
    assertEquals(TCFarmerFleetDialog.getLinkRow(world.farmer, world.small), nil)
end)

test("228: the list redraws when a machine's model, attachment, hours or age changes, not otherwise", function()
    local world = setupEdit()
    MessageDialog = { new = function(_, mt) return setmetatable({}, mt) end }
    world:load("src/gui/TCFarmerFleetDialog.lua")
    local before = TCFarmerFleetDialog.getFleetKey(world.farmer.machines)
    world.small.seed = 12345
    world.small.fitted = { battery = 3 }
    assertEquals(TCFarmerFleetDialog.getFleetKey(world.farmer.machines), before, "nothing it shows")
    world.small.xmlFilename = "small2.xml"
    local changed = TCFarmerFleetDialog.getFleetKey(world.farmer.machines)
    assertTrue(changed ~= before)
    -- 229: its hours and age are on the card's details.
    world.small.hours = world.small.hours + 1
    local hoursChanged = TCFarmerFleetDialog.getFleetKey(world.farmer.machines)
    assertTrue(hoursChanged ~= changed)
    world.small.ageMonths = world.small.ageMonths + 1
    assertTrue(TCFarmerFleetDialog.getFleetKey(world.farmer.machines) ~= hoursChanged)
end)

-- Ageing (229) ---------------------------------------------------------------------------------

local function fakeVehicle(hours)
    local vehicle = { operatingTime = (hours or 0) * 3600000, age = 0 }
    function vehicle:setOperatingTime(ms, isLoading)
        self.operatingTime = ms
        self.writtenAsLoading = isLoading
    end
    function vehicle:getOperatingTime()
        return self.operatingTime
    end
    return vehicle
end

local function noneOut()
    return false
end

test("229: a new fleet starts at 4-12 h with an age from its hours", function()
    local world = setup()
    addStore(world)
    local farmer = world:addFarmer(1, 50)
    TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, TheContractorFarmerFleet.buildCatalog(), always(0.5))
    for _, machine in ipairs(farmer.machines) do
        assertNear(machine.hours, 8, 0.001, machine.role)
        assertEquals(machine.ageMonths, TheContractorFarmerFleet.deriveAgeMonths(machine.role, 8, 50), machine.role)
    end
    local combine = TheContractorFarmerFleet.getMachinesByRole(farmer, "combine")[1]
    local small = TheContractorFarmerFleet.getMachinesByRole(farmer, "smallTractor")[1]
    assertEquals(small.ageMonths, 8, "1 h every month at the target acres")
    assertEquals(combine.ageMonths, 12, "2 h in 4 months of the 12")
end)

test("229: an older record is given hours when it has none, 0 or more than its point; ours are kept", function()
    setup()
    local F = TheContractorFarmerFleet
    local function aged(machine)
        F.ensureAge(machine, 50, always(0.25))
        return machine
    end
    assertNear(aged({ role = "smallTractor" }).hours, 6, 0.001, "none")
    assertNear(aged({ role = "smallTractor", hours = 0 }).hours, 6, 0.001, "0")
    assertNear(aged({ role = "combine", hours = 26 }).hours, 6, 0.001, "ADS's, past a combine's 25")
    assertNear(aged({ role = "combine", hours = 24 }).hours, 24, 0.001, "ADS's, under it")
    assertEquals(aged({ role = "combine", hours = 24 }).ageMonths, 36)
    local new = { role = "smallTractor", hours = 0, ageMonths = 0 }
    assertEquals(F.ensureAge(new, 50, always(0.25)), false, "a new replacement is ours")
    assertEquals(new.hours, 0)
    local worn = { role = "smallTractor", hours = 45, ageMonths = 60 }
    assertEquals(F.ensureAge(worn, 50, always(0.25)), false, "past its point but out: replaced, not re-rolled")
    assertEquals(worn.hours, 45)
end)

test("229: the months each role works, and its hours in one", function()
    setup()
    local F = TheContractorFarmerFleet
    for period = 1, 12 do
        assertTrue(F.worksIn("mediumTractor", period), "tractors every month")
        assertTrue(F.worksIn("telehandler", period))
        assertEquals(F.worksIn("combine", period), period >= 5 and period <= 8, "harvest: July to October")
        assertEquals(F.worksIn("header", period), F.worksIn("combine", period))
        assertEquals(F.worksIn("trailer", period), F.worksIn("combine", period))
        assertEquals(F.worksIn("seedDrill", period), period == 1 or period == 2 or period == 7 or period == 8)
        assertEquals(F.worksIn("baler", period), period >= 3 and period <= 6)
    end
    assertNear(F.getMonthlyHours("mediumTractor", 50), 1, 0.001, "the target acres")
    assertNear(F.getMonthlyHours("mediumTractor", 40), 0.8, 0.001)
    assertNear(F.getMonthlyHours("mediumTractor", 10), 0.5, 0.001, "held to half")
    assertNear(F.getMonthlyHours("largeTractor", 200), 2.25, 0.001, "held to half as much again")
    assertNear(F.getMonthlyHours("combine", 10), 2, 0.001, "only tractors go by acres")
    assertNear(F.getMonthlyHours("telehandler", 200), 1.5, 0.001)
    assertNear(F.getMonthlyHours("plough", 50), 1, 0.001)
    assertEquals(F.getEndedPeriod(1), 12)
    assertEquals(F.getEndedPeriod(6), 5)
end)

test("229: a month: everything a month older, hours only on what works then and isn't out", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local small, combine, header = world.small, world.combine, world.header
    local medium = F.getMachinesByRole(world.farmer, "mediumTractor")[1]
    local before = {}
    for _, machine in ipairs(world.farmer.machines) do
        before[machine.id] = { hours = machine.hours, age = machine.ageMonths }
    end
    local isOut = function(_, machine) return machine == medium end
    local replaced = F.ageFleet(world.farmer, 3, 40, F.buildCatalog(), always(0.5), isOut)
    assertEquals(#replaced, 0)
    for _, machine in ipairs(world.farmer.machines) do
        assertEquals(machine.ageMonths, before[machine.id].age + 1, machine.role)
    end
    assertNear(small.hours, before[small.id].hours + 0.8, 0.001, "40 acres, a middling month")
    assertNear(medium.hours, before[medium.id].hours, 0.001, "out: its vehicle's hours come home with it")
    assertNear(combine.hours, before[combine.id].hours, 0.001, "May: no harvest")
    assertNear(header.hours, before[header.id].hours, 0.001)

    F.ageFleet(world.farmer, 6, 40, F.buildCatalog(), always(0), noneOut)
    assertNear(combine.hours, before[combine.id].hours + 1, 0.001, "August, the quietest: half of 2 h")
    F.ageFleet(world.farmer, 6, 40, F.buildCatalog(), always(1), noneOut)
    assertNear(combine.hours, before[combine.id].hours + 4, 0.001, "the busiest: half as much again")
end)

test("229: worn out, a machine is replaced under the same id, new or used", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local small = world.small
    local id, count = small.id, #world.farmer.machines
    small.hours, small.seed, small.fitted = 40, 5, { battery = 3 }
    local oldXmlFilename, oldAge = small.xmlFilename, small.ageMonths
    local replaced = F.ageFleet(world.farmer, 3, 40, F.buildCatalog(), always(0.1), noneOut)
    -- 272: and what it was is kept, for the job to take it back.
    assertEquals(replaced[1].old.xmlFilename, oldXmlFilename)
    assertTrue(replaced[1].old.hours >= 40)
    assertEquals(replaced[1].old.ageMonths, oldAge + 1)
    assertEquals(small.id, id)
    assertEquals(small.role, "smallTractor")
    assertTrue(small.seed ~= 5, "a new seed")
    assertEquals(next(small.fitted), nil, "nothing fitted")
    assertEquals(small.hours, 0, "new")
    assertEquals(small.ageMonths, 0)
    assertEquals(#world.farmer.machines, count, "nothing added or taken away")

    local catalog = F.buildCatalog()
    local isNew = F.replaceMachine(world.farmer, small, catalog, 40, always(0.5), noneOut)
    assertEquals(isNew, false)
    assertNear(small.hours, 40 * 0.35, 0.001, "used: 20-50% of its point")
    assertEquals(small.ageMonths, F.deriveAgeMonths("smallTractor", small.hours, 40))
end)

test("229: a model a player chose is replaced like for like; another is a fresh pick", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local catalog = F.buildCatalog()
    local small = world.small
    small.xmlFilename, small.edited = "small2.xml", true
    F.replaceMachine(world.farmer, small, catalog, 40, always(0), noneOut)
    assertEquals(small.xmlFilename, "small2.xml")
    assertTrue(small.edited, "still the player's choice")
    small.edited = nil
    F.replaceMachine(world.farmer, small, catalog, 40, always(0), noneOut)
    assertEquals(small.xmlFilename, "small.xml", "the pick (the first, here)")
end)

test("229: a worn machine that's out waits until it's home", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local small = world.small
    small.hours, small.seed = 45, 5
    local out = function(_, machine) return machine == small end
    assertEquals(#F.ageFleet(world.farmer, 3, 40, F.buildCatalog(), always(0.1), out), 0)
    assertEquals(small.seed, 5)
    assertNear(small.hours, 45, 0.001)
    local replaced = F.ageFleet(world.farmer, 4, 40, F.buildCatalog(), always(0.1), noneOut)
    assertEquals(#replaced, 1)
    assertEquals(replaced[1].machine, small)
    assertEquals(replaced[1].isNew, true)
end)

test("229: a replaced combine its header doesn't fit gets one that does, new or used too", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local combine, header = world.combine, world.header
    combine.xmlFilename, combine.edited, combine.hours = "combine3.xml", true, 25
    header.hours, header.ageMonths, header.seed = 10, 12, 77
    F.ageFleet(world.farmer, 1, 40, F.buildCatalog(), always(0.5), noneOut)
    assertEquals(combine.xmlFilename, "combine3.xml")
    assertEquals(header.xmlFilename, "ownHeader.xml", "the one that fits")
    assertTrue(header.seed ~= 77)
    assertNear(header.hours, 25 * 0.35, 0.001, "used, as its combine")
    assertEquals(header.attachedTo, combine.id)
end)

test("229: the hours and age go onto the vehicle, and a loan's hours come home with it", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local small = world.small
    small.hours, small.ageMonths = 9.5, 14
    local vehicle = fakeVehicle()
    F.applyToVehicle(vehicle, 1, small.id, false)
    assertEquals(vehicle.operatingTime, 9.5 * 3600000)
    assertEquals(vehicle.writtenAsLoading, true, "past ADS's block")
    assertEquals(vehicle.age, 14)
    assertEquals(vehicle.tcFleetMachine, nil, "not a loan")
    assertEquals(F.onVehicleGone(vehicle), 0)

    local loan = fakeVehicle()
    F.applyToVehicle(loan, 1, small.id, true)
    loan.operatingTime = loan.operatingTime + 1.5 * 3600000
    assertNear(F.onVehicleGone(loan), 1.5, 0.001)
    assertNear(small.hours, 11, 0.001)
    assertEquals(F.onVehicleGone(loan), 0, "once")

    local stranger = fakeVehicle(3)
    F.applyToVehicle(stranger, 1, 999, true)
    assertEquals(stranger.operatingTime, 3 * 3600000, "not a machine of theirs: left alone")
end)

test("229: a month's end ages every fleet and sends them all", function()
    local world = setupEdit()
    local F = TheContractorFarmerFleet
    local farmers = g_currentMission.TheContractor.Farmers
    farmers.getFarmers = function() return { world.farmer } end
    g_currentMission.getIsServer = function() return true end
    g_currentMission.environment = g_currentMission.environment or {}
    g_currentMission.environment.currentPeriod = 4
    local age = world.small.ageMonths
    F.onMonthPassed()
    assertEquals(world.small.ageMonths, age + 1)
    assertEquals(#world.events, 1)
    assertEquals(world.events[1].personId, 1)
    assertEquals(table.concat(world.fleetChanges, ","), "1")
end)

-- The farming scale (249) -------------------------------------------------------------------

-- addStore's, with two large tractors: a sensible one and a giant.
local function setupScale(scale)
    local world = setup()
    addStore(world)
    for _, item in ipairs(world.items) do
        if item.xmlFilename == "large.xml" then
            item.specs.power = 350
        end
    end
    world:addItem("giant.xml", "TRACTORSL", DRIVES).specs.power = 484
    world.scale = scale
    TheContractorStaff = { getFarmingScale = function() return world.scale end }
    return world, TheContractorFarmerFleet, TheContractorFarmerFleet.buildCatalog()
end

local function addFarmers(world, count, acres)
    local farmers = {}
    for id = 1, count do
        table.insert(farmers, world:addFarmer(id, acres))
    end
    return farmers
end

local function countLarge(farmers)
    local count = 0
    for _, farmer in ipairs(farmers) do
        count = count + (countRoles(farmer).largeTractor or 0)
    end
    return count
end

test("249: each scale's tractors", function()
    -- A roll of 0 meets every share over 0.
    for scale, expected in pairs({
        small = { small = 2, medium = 1, large = 0 },
        mixed = { small = 2, medium = 2, large = 1 },
        large = { small = 1, medium = 2, large = 4 },
    }) do
        local world, F, catalog = setupScale(scale)
        local farmers = addFarmers(world, 10, 60)
        F.ensureFleets(farmers, world.land, catalog, always(0))
        local counts = countRoles(farmers[10])
        assertEquals(counts.smallTractor, expected.small, scale)
        assertEquals(counts.mediumTractor, expected.medium, scale)
        assertEquals(countLarge(farmers), expected.large, scale)
        assertEquals(F.ensureFleets(farmers, world.land, catalog, always(0)), 0, "made once")
    end
end)

test("249: large scale has no minimum acres, standard has", function()
    local world, F = setupScale("mixed")
    local farmers = addFarmers(world, 10, 30)
    assertEquals(next(F.getLargeTractorFarmerIds(farmers, world.land)), nil)
    world.scale = "large"
    assertTrue(F.getLargeTractorFarmerIds(farmers, world.land)[4])
end)

test("249: our own pick is held to the scale's power, a player's isn't", function()
    local world, F, catalog = setupScale("mixed")
    local farmer = addFarmers(world, 1, 60)[1]
    -- giant.xml sorts first, so an even pick at 0 would take it.
    assertEquals(F.pickModel(catalog, "largeTractor", always(0), farmer).xmlFilename, "large.xml")
    assertEquals(xmlList(F.getRoleModels(catalog, "largeTractor", farmer)), "giant.xml,large.xml", "offered in an edit")
    world.scale = "large"
    assertEquals(F.pickModel(catalog, "largeTractor", always(0), farmer).xmlFilename, "giant.xml")
end)

test("249: with only giants in the store, the least of them", function()
    local world, F = setupScale("mixed")
    world:addItem("monster.xml", "TRACTORSL", DRIVES).specs.power = 800
    local models = F.limitPower({ { xmlFilename = "monster.xml" }, { xmlFilename = "giant.xml" } }, 400)
    assertEquals(xmlList(models), "giant.xml")
end)

test("249: a tractor too big for the scale is changed under its id, unless it's out or a player's choice", function()
    local world, F, catalog = setupScale("mixed")
    local function giant(id, edited)
        return { id = id, role = "largeTractor", xmlFilename = "giant.xml", seed = 5, hours = 9, ageMonths = 10,
            edited = edited, fitted = { battery = 3 } }
    end
    local farmer = world:addFarmer(1, 40, nil, { giant(1), giant(2, true), giant(3) })
    local function isOut(_, machine) return machine.id == 3 end

    F.ensureFleets({ farmer }, world.land, catalog, always(0.9), isOut)
    assertEquals(F.getMachine(farmer, 1).xmlFilename, "large.xml")
    assertEquals(F.getMachine(farmer, 1).role, "largeTractor")
    assertEquals(next(F.getMachine(farmer, 1).fitted), nil, "a new machine")
    assertTrue(F.getMachine(farmer, 1).ageMonths ~= nil)
    assertEquals(F.getMachine(farmer, 2).xmlFilename, "giant.xml", "a player chose it")
    assertEquals(F.getMachine(farmer, 3).xmlFilename, "giant.xml", "it's out")

    -- Small-scale: a medium tractor, once it's home.
    world.scale = "small"
    F.ensureFleets({ farmer }, world.land, catalog, always(0.9))
    assertEquals(F.getMachine(farmer, 1).role, "mediumTractor")
    assertEquals(F.getMachine(farmer, 1).xmlFilename, "medium.xml")
    assertEquals(F.getMachine(farmer, 3).role, "mediumTractor")
    assertEquals(F.getMachine(farmer, 2).role, "largeTractor", "still the player's")
    assertEquals(F.ensureFleets({ farmer }, world.land, catalog, always(0.9)), 0, "settled")
end)

test("249: a second medium tractor goes by one roll, so only a move up brings it", function()
    local world, F, catalog = setupScale("mixed")
    local farmer = world:addFarmer(1, 40)
    F.ensureFleets({ farmer }, world.land, catalog, always(0.4))
    assertEquals(countRoles(farmer).mediumTractor, 1, "0.4 is over 25%")
    F.ensureFleets({ farmer }, world.land, catalog, always(0))
    assertEquals(countRoles(farmer).mediumTractor, 1, "never rolled again")
    world.scale = "large"
    F.ensureFleets({ farmer }, world.land, catalog, always(0.9))
    assertEquals(countRoles(farmer).mediumTractor, 2, "0.4 is under 50%")
    world.scale = "mixed"
    F.ensureFleets({ farmer }, world.land, catalog, always(0.9))
    assertEquals(countRoles(farmer).mediumTractor, 2, "and it isn't taken away")
end)

test("249: arrivals go by the scale's weights, and a filter wins", function()
    local world, F = setupScale("small")
    local small = { xmlFilename = "small.xml", categoryName = "TRACTORSS" }
    local medium = { xmlFilename = "medium.xml", categoryName = "TRACTORSM" }
    local large = { xmlFilename = "large.xml", categoryName = "TRACTORSL" }
    local giant = { xmlFilename = "giant.xml", categoryName = "TRACTORSL" }
    local all = { giant, large, medium, small }
    local function pick(models, roll) return F.pickArrivalTractor(models, always(roll)) end

    assertEquals(pick(all, 0.59), small)
    assertEquals(pick(all, 0.61), medium)
    assertEquals(pick(all, 0.999), medium, "never a large one")
    assertEquals(pick({ giant, large }, 0), large, "a large-only bay, still held to the power")
    assertEquals(pick({ giant }, 0), giant, "nothing else fits")

    world.scale = "mixed"
    assertEquals(pick(all, 0.39), small)
    assertEquals(pick(all, 0.84), medium)
    assertEquals(pick(all, 0.86), large)
    assertEquals(pick({ medium, large }, 0.74), medium, "45 to 15 without the small ones")
    assertEquals(pick({ medium, large }, 0.76), large)

    world.scale = "large"
    assertEquals(pick(all, 0.14), small)
    assertEquals(pick(all, 0.56), large)
    assertEquals(pick({ giant }, 0.56), giant)

    local harvesters = { { categoryName = "HARVESTERS" }, { categoryName = "HARVESTERS" } }
    assertEquals(pick(harvesters, 0.6), harvesters[2], "evenly")
    assertEquals(pick({}, 0.5), nil)
end)

test("249: the fleets follow a changed setting once it's left alone, server only", function()
    local world, F = setupScale("mixed")
    local farmers = { getFarmers = function() return {} end, hasGenerated = function() return true end,
        onFleetChanged = function() world.notified = true end }
    g_currentMission.TheContractor.Farmers = farmers
    g_currentMission.getIsServer = function() return true end
    TheContractorFarmers.getLand = function() return world.land end

    world.scale = "large"
    F.onSettingsChanged()
    F.update(60000)
    assertEquals(farmers.fleetScale, nil, "no fleets yet: nothing to change")

    F.ensureAll()
    assertEquals(farmers.fleetScale, "large")
    world.scale = "mixed"
    F.onSettingsChanged()
    F.update(F.SCALE_DELAY - 1)
    assertEquals(farmers.fleetScale, "large", "not yet")
    world.scale = "small"
    F.onSettingsChanged()
    F.update(F.SCALE_DELAY - 1)
    assertEquals(farmers.fleetScale, "large", "the wait starts again")
    F.update(1)
    assertEquals(farmers.fleetScale, "small", "past the one stepped over")
    assertTrue(world.notified)

    -- Changed and changed back: nothing happens.
    world.scale = "large"
    F.onSettingsChanged()
    world.scale = "small"
    F.onSettingsChanged()
    assertEquals(F.scaleTimer, nil)
end)

test("249: the medium tractor's roll is saved", function()
    local world = setupScale("mixed")
    TCWorkerAppearance = { writeXML = function() end, readXML = function() end }
    local farmers = TheContractorFarmers.new()
    farmers.officialId = 99
    farmers.people[99] = { id = 99, name = "Official", gender = "male", isOfficial = true, farmlandIds = {} }
    local farmer = world:addFarmer(1, 40)
    farmer.gender, farmer.targetAcres, farmer.mediumRoll = "male", 50, 0.375
    farmer.weederRoll, farmer.rollerRoll = 0.25, 0.625
    farmers.people[1] = farmer
    local xmlFile = {}
    farmers:saveToXmlFile(xmlFile)
    local loaded = TheContractorFarmers.new()
    loaded:loadFromXMLFile(xmlFile)
    assertNear(loaded.people[1].mediumRoll, 0.375, 0.0001)
    assertNear(loaded.people[1].weederRoll, 0.25, 0.0001)
    assertNear(loaded.people[1].rollerRoll, 0.625, 0.0001)
end)

-- 251 -------------------------------------------------------------------------------------------

local function addCropCare(world)
    local function unit(i, key)
        return string.format("vehicle.fillUnit.fillUnitConfigurations.fillUnitConfiguration(0).fillUnits.fillUnit(%d)#%s",
            i, key)
    end
    local function addSprayer(xml, fillTypes, specs)
        world:addItem(xml, "SPRAYERS", specs or { sprayer = true }, nil, { "implement" },
            { [unit(0, "fillTypes")] = fillTypes, [unit(0, "capacity")] = 1000 })
    end
    addSprayer("sprayer.xml", "liquidFertilizer herbicide")
    addSprayer("selfPropelled.xml", "liquidFertilizer herbicide", { sprayer = true, drivable = true })
    addSprayer("spreader.xml", "fertilizer lime")
    addSprayer("fertilizerOnly.xml", "fertilizer")
    addSprayer("slurry.xml", "liquidManure digestate")
    world:addItem("weeder.xml", "WEEDERS", { weeder = true }, nil, { "implement" })
    world:addItem("grassWeeder.xml", "WEEDERS", { weeder = true }, nil, { "implement" },
        { ["vehicle.weeder#isGrasslandWeeder"] = true })
    world:addItem("roller.xml", "ROLLERS", { roller = true }, nil, { "trailerLow" })
    world:addItem("grassRoller.xml", "ROLLERS", { roller = true }, nil, { "implement" },
        { ["vehicle.roller#isGrassRoller"] = true })
end

test("251: sprayers, spreaders, weeders and rollers told apart by what they take and are", function()
    local world = setup()
    addStore(world)
    addCropCare(world)
    local byRole = TheContractorFarmerFleet.buildCatalog().byRole
    for role, xml in pairs({ sprayer = "sprayer.xml", spreader = "spreader.xml", weeder = "weeder.xml",
        roller = "roller.xml" }) do
        assertEquals(#byRole[role], 1, role)
        assertEquals(byRole[role][1].xmlFilename, xml)
    end
end)

test("251: every farmer gains a sprayer and a spreader once, a weeder and a roller by their rolls", function()
    local world = setup()
    addStore(world)
    local farmer = world:addFarmer(1, 40)
    local function ensure(value)
        TheContractorFarmerFleet.clearCatalog()
        return TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, TheContractorFarmerFleet.buildCatalog(),
            always(value))
    end
    ensure(0.1)
    addCropCare(world)
    farmer.weederRoll, farmer.rollerRoll = 0.2, 0.8
    assertEquals(ensure(0.1), 3)
    local counts = countRoles(farmer)
    assertEquals(counts.sprayer, 1)
    assertEquals(counts.spreader, 1)
    assertEquals(counts.weeder, 1)
    assertEquals(counts.roller, nil)
    assertEquals(ensure(0.9), 0, "nothing more on a later load")
end)

test("251: a rebadged model is read with what its parent file gives it", function()
    local world = setup()
    world:addItem("parent.xml", "CUTTERS", { cutter = true }, nil, { "cutter" },
        { ["vehicle.cutter#fruitTypeCategories"] = "grainHeader" })
    world:addItem("rebadged.xml", "CUTTERS", { cutter = true })
    local deleted = 0
    Vehicle = { xmlSchema = {} }
    -- As vanilla's: the parent's handle in place of the file's own.
    XMLFile = { load = function(_, filename)
        return { handle = world.xmlFiles[filename == "rebadged.xml" and "parent.xml" or filename],
            delete = function() deleted = deleted + 1 end }
    end }
    TheContractorFarmerFleet.clearCatalog()
    local info = TheContractorFarmerFleet.getModelFileInfo("rebadged.xml")
    assertEquals(info.cutFruitCategories, "grainHeader")
    assertTrue(info.jointTypes.cutter)
    assertEquals(deleted, 1)
end)

-- 253: livestock trailers. herds: farmland id -> a set of animal types, as
-- YardHerds.getAnimalTypes gives them.
local function addLivestockTrailers(world, herds)
    local function add(xml, jointType, animals)
        local keys = {}
        for i, animal in ipairs(animals) do
            local key = string.format("vehicle.livestockTrailer.animal(%d)", i - 1)
            keys[key .. "#type"] = animal[1]
            keys[key .. "#numSlots"] = animal[2]
        end
        world:addItem(xml, "ANIMALTRANSPORT", { livestockTrailer = true }, nil, { jointType }, keys)
    end
    add("noah.xml", "trailer", { { "sheep", 13 }, { "cow", 6 } })
    add("semi.xml", "semitrailer", { { "sheep", 38 }, { "cow", 12 }, { "horse", 2 } })
    add("horsebox.xml", "semitrailerCar", { { "horse", 2 } })
    TheContractorYardHerds = { getAnimalTypes = function(farmlandId) return herds[farmlandId] or {} end }
end

local function ensureOne(world, farmer)
    TheContractorFarmerFleet.clearCatalog()
    return TheContractorFarmerFleet.ensureFleets({ farmer }, world.land, TheContractorFarmerFleet.buildCatalog(),
        always(0.9))
end

test("253: a farmer with animals gains one livestock trailer a tractor can tow, once", function()
    local world = setup()
    addStore(world)
    local herds = {}
    addLivestockTrailers(world, herds)
    local farmer = world:addFarmer(1, 40, 1)
    ensureOne(world, farmer)
    assertEquals(countRoles(farmer).livestockTrailer, nil, "no animals")
    herds[1] = { COW = true }
    assertEquals(ensureOne(world, farmer), 1)
    local trailer = TheContractorFarmerFleet.getMachinesByRole(farmer, "livestockTrailer")[1]
    assertEquals(trailer.xmlFilename, "noah.xml")
    assertTrue(trailer.hours ~= nil, "aged as the rest")
    assertEquals(ensureOne(world, farmer), 0, "once")
    herds[1] = nil
    assertEquals(ensureOne(world, farmer), 0)
    assertEquals(countRoles(farmer).livestockTrailer, 1, "kept without animals")
end)

test("253: none when nothing a tractor tows takes their animals, or with no yard", function()
    local world = setup()
    addStore(world)
    addLivestockTrailers(world, { [1] = { HORSE = true, CHICKEN = true }, [2] = { COW = true } })
    local horses, noYard = world:addFarmer(1, 40, 1), world:addFarmer(2, 40)
    ensureOne(world, horses)
    ensureOne(world, noYard)
    assertEquals(countRoles(horses).livestockTrailer, nil)
    assertEquals(countRoles(noYard).livestockTrailer, nil)
end)

test("253: the trailer changes under its id when their animals do", function()
    local world = setup()
    addStore(world)
    local herds = { [1] = { SHEEP = true } }
    addLivestockTrailers(world, herds)
    local farmer = world:addFarmer(1, 40, 1)
    ensureOne(world, farmer)
    local trailer = TheContractorFarmerFleet.getMachinesByRole(farmer, "livestockTrailer")[1]
    local id = trailer.id
    world:addItem("poultry.xml", "ANIMALTRANSPORT", { livestockTrailer = true }, nil, { "trailer" }, {
        ["vehicle.livestockTrailer.animal(0)#type"] = "chicken",
        ["vehicle.livestockTrailer.animal(0)#numSlots"] = 100,
    })
    herds[1] = { CHICKEN = true }
    assertEquals(ensureOne(world, farmer), 1)
    assertEquals(trailer.id, id)
    assertEquals(trailer.xmlFilename, "poultry.xml")
    assertEquals(TheContractorFarmerFleet.getAnimalSlots("poultry.xml").CHICKEN, 100)
end)
