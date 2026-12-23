-- TCSaveReader (243): finding other saves' companies, telling machines from
-- pallets, and what's changed in an entry before it's loaded.

local ROOT = "profile/"

-- An XMLFile over the stubs' key -> value tables.
local function installXMLFile(world)
    local FakeXMLFile = {}
    FakeXMLFile.__index = FakeXMLFile
    function FakeXMLFile:getString(key, default) return self.data[key] or default end
    FakeXMLFile.getInt, FakeXMLFile.getFloat = FakeXMLFile.getString, FakeXMLFile.getString
    function FakeXMLFile:setString(key, value) self.data[key] = value end
    FakeXMLFile.setInt = FakeXMLFile.setString
    function FakeXMLFile:hasProperty(key) return hasXMLProperty(self.data, key) end
    function FakeXMLFile:getNumOfElements(key)
        local count = 0
        while hasXMLProperty(self.data, string.format("%s(%d)", key, count)) do
            count = count + 1
        end
        return count
    end
    function FakeXMLFile:removeProperty(key)
        table.insert(self.removed, key)
        for existing in pairs(self.data) do
            if existing:sub(1, #key) == key then
                self.data[existing] = nil
            end
        end
    end
    function FakeXMLFile:iterate(key, closure)
        for i = 0, self:getNumOfElements(key) - 1 do
            closure(i + 1, string.format("%s(%d)", key, i))
        end
    end
    function FakeXMLFile:delete() self.isDeleted = true end
    XMLFile = {
        loadIfExists = function(_, path)
            local data = world.files[path]
            if data == nil then
                return nil
            end
            world.opened = setmetatable({ data = data, removed = {} }, FakeXMLFile)
            return world.opened
        end,
    }
end

local function setup()
    local world = stubs.install()
    world.files, world.saves, world.returned = {}, {}, {}
    fileExists = function(path) return world.files[path] ~= nil end
    loadXMLFile = function(_, path) return world.files[path] or 0 end
    delete = function() end
    getUserProfileAppPath = function() return ROOT end
    getTerrainHeightAtWorldPos = function() return 100 end
    g_terrainNode = 1
    g_savegameController = {
        getMaxNumberOfSavegames = function() return 5 end,
        getSavegame = function(_, slot) return world.saves[slot] or { isValid = false } end,
    }
    g_storeManager = { getItemByXMLFilename = function(_, filename)
        return filename ~= "missing.xml" and { name = filename, price = 10 } or nil
    end }
    NetworkUtil.convertFromNetworkFilename = function(filename) return filename end
    Vehicle = Vehicle or {}
    VehicleSystem = { UNIQUE_ID_PREFIX = "vehicle" }
    Utils.getUniqueId = function() return "fresh" end
    VehicleLoadingState = { OK = 1, ERROR = 2 }
    VehicleLoadingData = { new = function()
        local data = {}
        for _, name in ipairs({ "setStoreItem", "setSavegameData", "setAddToPhysics" }) do
            data[name] = function(self, value) self[name .. "Value"] = value end
        end
        function data:load(callback, target, args)
            world.loading = { data = self, finish = function(vehicles, state) callback(target, vehicles, state, args) end }
        end
        return data
    end }
    TheContractor = TheContractor or {}
    TheContractor.SaveKey = "TheContractor"
    installXMLFile(world)
    world:load("src/util/TCSaveReader.lua")
    TCSaveReader.numLoaded = 0
    g_currentMission.missionInfo = { savegameIndex = 2 }
    g_currentMission.vehicleSystem = { vehicles = {}, vehicleByUniqueId = {} }
    g_currentMission.TheContractor = g_currentMission.TheContractor or {}
    g_currentMission.TheContractor.Parking = { returnVehicles = function(_, farmId, ids)
        table.insert(world.returned, { farmId = farmId, ids = ids })
    end }
    return world
end

local function addSave(world, slot, companies, farms)
    world.saves[slot] = { isValid = true, savegameName = "save" .. slot, mapTitle = "map" .. slot,
        savegameDirectory = ROOT .. "savegame" .. slot }
    local company, farmsFile = {}, {}
    for i, entry in ipairs(companies) do
        local key = string.format("TheContractor.company.farm(%d)", i - 1)
        company[key .. "#farmId"], company[key .. "#name"] = entry[1], entry[2]
    end
    for i, entry in ipairs(farms or {}) do
        local key = string.format("farms.farm(%d)", i - 1)
        farmsFile[key .. "#farmId"], farmsFile[key .. "#money"], farmsFile[key .. "#loan"] = entry[1], entry[2], entry[3]
    end
    world.files[ROOT .. "savegame" .. slot .. "/TheContractor.xml"] = company
    world.files[ROOT .. "savegame" .. slot .. "/farms.xml"] = farmsFile
end

local function addVehicles(world, slot, entries)
    local data = {}
    for i, entry in ipairs(entries) do
        local key = string.format("vehicles.vehicle(%d)", i - 1)
        data[key .. "#filename"] = entry.filename or "tractor.xml"
        data[key .. "#farmId"] = entry.farmId or 1
        data[key .. "#propertyState"] = entry.state or "OWNED"
        data[key .. "#uniqueId"] = "old" .. i
        data[key .. "#operatingTime"] = 7200
        if entry.pallet then data[key .. ".pallet#age"] = 0 end
        if entry.wearable ~= false then data[key .. ".wearable#damage"] = 0 end
        for j = 0, (entry.hitched or 0) - 1 do
            data[string.format("%s.attacherJoints.attachedImplement(%d)#jointIndex", key, j)] = 1
        end
    end
    world.files[ROOT .. "savegame" .. slot .. "/vehicles.xml"] = data
end

test("companies: one row each, with their own farm's money, never this game's slot", function()
    local world = setup()
    addSave(world, 1, { { 3, "C" }, { 1, "A" } }, { { 1, 500, 20 }, { 3, 900, 0 } })
    addSave(world, 2, { { 1, "This game" } }, { { 1, 1, 0 } })
    addSave(world, 3, {}, { { 1, 7, 0 } })
    addSave(world, 4, { { 1, "Gone" } })
    world.saves[4].isValid = false

    local companies = TCSaveReader.getCompanies()
    assertEquals(#companies, 2)
    assertEquals(companies[1].companyName, "A")
    assertEquals(companies[1].money, 500)
    assertEquals(companies[1].loan, 20)
    assertEquals(companies[2].farmId, 3)
    assertEquals(companies[2].money, 900)
    assertEquals(companies[2].slot, 1)
end)

test("a valid save the mod was never in has no company", function()
    local world = setup()
    world.saves[1] = { isValid = true, savegameDirectory = ROOT .. "savegame1" }
    assertEquals(#TCSaveReader.getCompanies(), 0)
end)

test("machines: owned or leased and wearable; no pallets, mission or other farms' vehicles", function()
    local world = setup()
    addVehicles(world, 1, {
        { filename = "a.xml" },
        { filename = "oil.xml", pallet = true, wearable = false },
        { filename = "loan.xml", state = "MISSION" },
        { filename = "other.xml", farmId = 2 },
        { filename = "leased.xml", state = "LEASED" },
        { filename = "missing.xml" },
        { filename = "train.xml", wearable = false },
    })
    local xmlFile = TCSaveReader.openVehicles(ROOT .. "savegame1")
    local machines = TCSaveReader.getMachines(xmlFile, { [1] = true })
    assertEquals(#machines, 3)
    assertEquals(machines[1].filename, "a.xml")
    assertEquals(machines[2].filename, "leased.xml")
    assertEquals(machines[3].storeItem, nil, "its mod isn't here")
    assertNear(machines[1].hours, 2, 0.001)
end)

test("an entry gets our farm, a new id and nothing hitched, removed from the end", function()
    local world = setup()
    addVehicles(world, 1, { { hitched = 2 } })
    local xmlFile = TCSaveReader.openVehicles(ROOT .. "savegame1")
    local key = "vehicles.vehicle(0)"
    assertEquals(TCSaveReader.prepareVehicle(xmlFile, key, 4), "fresh")
    assertEquals(xmlFile:getString(key .. "#uniqueId"), "fresh")
    assertEquals(xmlFile:getInt(key .. "#farmId"), 4)
    assertEquals(xmlFile:getNumOfElements(key .. ".attacherJoints.attachedImplement"), 0)
    assertEquals(xmlFile.removed[1], key .. ".attacherJoints.attachedImplement(1)")
end)

test("holding spots never share a place within the grid", function()
    setup()
    local seen = {}
    for n = 0, TCSaveReader.GRID_COLUMNS ^ 2 - 1 do
        local x, y, z = TCSaveReader.getHoldingSpot(n)
        local spot = x .. "," .. z
        assertEquals(seen[spot], nil)
        seen[spot] = true
        assertNear(y, 100 + TCSaveReader.HEIGHT_OFFSET, 0.001)
    end
end)

test("a loaded copy joins the parking queue, and the file's closed only then", function()
    local world = setup()
    addSave(world, 1, { { 1, "A" } }, { { 1, 5, 0 } })
    addVehicles(world, 1, { {} })
    TCSaveReader.importFromConsole(1, 1, 1)
    assertTrue(world.loading ~= nil)
    assertEquals(world.opened.isDeleted, nil, "still being read")
    assertEquals(world.loading.data.setAddToPhysicsValue, false)

    local vehicle = world:addVehicle({})
    vehicle.getFullName = function() return "Tractor" end
    vehicle.getUniqueId = function() return "fresh" end
    world.loading.finish({ vehicle }, VehicleLoadingState.OK)
    assertEquals(#world.returned, 1)
    assertEquals(world.returned[1].ids[1], NetworkUtil.getObjectId(vehicle))
    assertTrue(world.opened.isDeleted)
end)

test("a copy that fails to load, or whose mod is missing, queues nothing and closes the file", function()
    local world = setup()
    addSave(world, 1, { { 1, "A" } }, { { 1, 5, 0 } })
    addVehicles(world, 1, { {}, { filename = "missing.xml" } })
    TCSaveReader.importFromConsole(1, 1, 1)
    world.loading.finish({}, VehicleLoadingState.ERROR)
    assertTrue(world.opened.isDeleted)
    world.loading = nil
    TCSaveReader.importFromConsole(1, 1, 2)
    assertEquals(world.loading, nil)
    assertTrue(world.opened.isDeleted)
    TCSaveReader.importFromConsole(1, 1, 9)
    assertTrue(world.opened.isDeleted)
    assertEquals(#world.returned, 0)
end)
