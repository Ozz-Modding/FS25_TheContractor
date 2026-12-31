-- Other savegames' companies (243), for importing one into this game (244):
-- finding them, and loading a machine out of their vehicles.xml.
--
-- Read only: nothing here ever saves a file in another slot. What a machine
-- needs changed before it's loaded (prepareVehicle) is changed in the
-- XMLFile in memory, which is then deleted.
--
-- Vanilla loads a vehicle from any XMLFile with the savegame schema, so a
-- copy keeps what its entry holds: configurations, hours, wear, fill
-- levels, and other mods' data saved in the entry (ADS's).
--
-- Tested in tests/test_saveReader.lua.

TCSaveReader = {}

-- Where copies are put while they load, hidden, before the parking queue
-- moves them: a grid round the map's centre. They're never seen there, but
-- a save made meanwhile loads them there, all in physics until they're
-- hidden again, so they mustn't be inside each other.
TCSaveReader.GRID_COLUMNS = 10
TCSaveReader.GRID_SPACING = 15
TCSaveReader.HEIGHT_OFFSET = 0.5

TCSaveReader.numLoaded = 0

-- Finding the companies ----------------------------------------------------------

-- A savegame file's path, or nil if it isn't there.
local function getFile(directory, name)
    local path = directory .. "/" .. name
    return fileExists(path) and path or nil
end

-- farmId -> { money, loan } from a save's farms.xml (careerSavegame.xml has
-- one farm's money only).
function TCSaveReader.readFarms(directory)
    local farms = {}
    local path = getFile(directory, "farms.xml")
    local xmlFile = path ~= nil and loadXMLFile("tcImportFarms", path) or 0
    if xmlFile == 0 then
        return farms
    end
    local index = 0
    while true do
        local key = string.format("farms.farm(%d)", index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local farmId = getXMLInt(xmlFile, key .. "#farmId")
        if farmId ~= nil then
            farms[farmId] = {
                money = getXMLFloat(xmlFile, key .. "#money") or 0,
                loan = getXMLFloat(xmlFile, key .. "#loan") or 0,
            }
        end
        index = index + 1
    end
    delete(xmlFile)
    return farms
end

-- { { farmId, name, refusedJobTypes (as saved, 282) } } from a save's
-- TheContractor.xml, by farm.
function TCSaveReader.readCompanyNames(directory)
    local companies = {}
    local path = getFile(directory, TheContractor.SaveKey .. ".xml")
    local xmlFile = path ~= nil and loadXMLFile("tcImportCompany", path) or 0
    if xmlFile == 0 then
        return companies
    end
    local index = 0
    while true do
        local key = string.format("%s.company.farm(%d)", TheContractor.SaveKey, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local farmId = getXMLInt(xmlFile, key .. "#farmId")
        local name = getXMLString(xmlFile, key .. "#name")
        if farmId ~= nil and name ~= nil then
            table.insert(companies, { farmId = farmId, name = name,
                refusedJobTypes = getXMLString(xmlFile, key .. "#refusedJobTypes") })
        end
        index = index + 1
    end
    delete(xmlFile)
    table.sort(companies, function(a, b) return a.farmId < b.farmId end)
    return companies
end

-- The companies in the other slots, by slot then farm: { slot, directory,
-- saveName, mapTitle, farmId, companyName, money, loan }. This game's own
-- slot is left out, even if it hasn't been saved over yet.
function TCSaveReader.getCompanies()
    local companies = {}
    if g_savegameController == nil then
        return companies
    end
    local currentSlot = g_currentMission.missionInfo.savegameIndex
    for slot = 1, g_savegameController:getMaxNumberOfSavegames() do
        local info = g_savegameController:getSavegame(slot)
        if slot ~= currentSlot and info ~= nil and info.isValid then
            local directory = info.savegameDirectory or (getUserProfileAppPath() .. "savegame" .. slot)
            local names = TCSaveReader.readCompanyNames(directory)
            local farms = #names > 0 and TCSaveReader.readFarms(directory) or {}
            for _, company in ipairs(names) do
                local farm = farms[company.farmId] or { money = 0, loan = 0 }
                table.insert(companies, {
                    slot = slot,
                    directory = directory,
                    saveName = info.savegameName or "",
                    mapTitle = info.mapTitle or "",
                    farmId = company.farmId,
                    companyName = company.name,
                    refusedJobTypes = company.refusedJobTypes,
                    money = farm.money,
                    loan = farm.loan,
                })
            end
        end
    end
    return companies
end

-- A slot's companies (more than one from a multiplayer save).
function TCSaveReader.getCompaniesInSlot(slot)
    local companies = {}
    for _, company in ipairs(TCSaveReader.getCompanies()) do
        if company.slot == slot then
            table.insert(companies, company)
        end
    end
    return companies
end

-- Their machines ---------------------------------------------------------------------

-- A save's vehicles.xml as an XMLFile, or nil. The caller deletes it.
function TCSaveReader.openVehicles(directory)
    return XMLFile.loadIfExists("tcImportVehicles", directory .. "/vehicles.xml", Vehicle.xmlSchemaSavegame)
end

-- Whether a vehicle's entry is a machine or workshop equipment: what
-- TheContractorParking.isParkable asks of a live one. Seed, oil, spare
-- parts and small tools are pallets.
function TCSaveReader.isMachine(xmlFile, key)
    local state = xmlFile:getString(key .. "#propertyState")
    return (state == "OWNED" or state == "LEASED") and xmlFile:hasProperty(key .. ".wearable") and
        not xmlFile:hasProperty(key .. ".pallet")
end

-- The farms' machines in an open vehicles.xml, in its order: { key, farmId,
-- filename, modName (nil for the game's own), storeItem (nil when its mod
-- isn't in this game), uniqueId, price, hours, index
-- (its place in the file, from 0) }. farmIds is a set.
function TCSaveReader.getMachines(xmlFile, farmIds)
    local machines = {}
    xmlFile:iterate("vehicles.vehicle", function(index, key)
        local farmId = xmlFile:getInt(key .. "#farmId")
        if farmId ~= nil and farmIds[farmId] and TCSaveReader.isMachine(xmlFile, key) then
            local machine = TCSaveReader.readMachine(xmlFile, key)
            if machine ~= nil then
                machine.index = index - 1
                table.insert(machines, machine)
            end
        end
    end)
    return machines
end

-- One entry as a machine (see getMachines, less its index), or nil.
function TCSaveReader.readMachine(xmlFile, key)
    local filename = xmlFile:getString(key .. "#filename")
    if filename == nil then
        return nil
    end
    return {
        key = key,
        farmId = xmlFile:getInt(key .. "#farmId"),
        filename = filename,
        modName = xmlFile:getString(key .. "#modName"),
        storeItem = g_storeManager:getItemByXMLFilename(NetworkUtil.convertFromNetworkFilename(filename)),
        uniqueId = xmlFile:getString(key .. "#uniqueId"),
        price = xmlFile:getFloat(key .. "#price", 0),
        -- Saved in seconds.
        hours = xmlFile:getFloat(key .. "#operatingTime", 0) / 3600,
    }
end

-- Whether a vehicle's entry is a farm's pallet: supplies, or a small tool.
function TCSaveReader.isSupply(xmlFile, key)
    local state = xmlFile:getString(key .. "#propertyState")
    return (state == "OWNED" or state == "LEASED") and xmlFile:hasProperty(key .. ".pallet")
end

-- Loading one ------------------------------------------------------------------------

-- Makes a vehicle's entry (in memory) ready to load as this farm's: a new
-- unique id, as two vehicles can't share one, and nothing hitched to it.
-- Returns the new id.
function TCSaveReader.prepareVehicle(xmlFile, key, farmId)
    local uniqueId = Utils.getUniqueId({}, g_currentMission.vehicleSystem.vehicleByUniqueId,
        VehicleSystem.UNIQUE_ID_PREFIX)
    xmlFile:setString(key .. "#uniqueId", uniqueId)
    xmlFile:setInt(key .. "#farmId", farmId)
    if xmlFile:hasProperty(key .. "#tourId") then
        xmlFile:removeProperty(key .. "#tourId")
    end
    -- From the end, as removing one renumbers those after it.
    local hitched = key .. ".attacherJoints.attachedImplement"
    for i = xmlFile:getNumOfElements(hitched) - 1, 0, -1 do
        xmlFile:removeProperty(string.format("%s(%d)", hitched, i))
    end
    return uniqueId
end

-- The nth copy's spot on the grid (from 0).
function TCSaveReader.getHoldingSpot(n)
    local columns = TCSaveReader.GRID_COLUMNS
    local half = (columns - 1) / 2
    n = n % (columns * columns)
    local x = (n % columns - half) * TCSaveReader.GRID_SPACING
    local z = (math.floor(n / columns) - half) * TCSaveReader.GRID_SPACING
    return x, getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z) + TCSaveReader.HEIGHT_OFFSET, z
end

-- Server: loads a copy of a machine (getMachines) for the farm. onLoaded
-- (vehicle) once it's done, nil if it failed: parking it is the caller's.
-- The XMLFile must stay open until then, its entries where they are.
-- Returns false if it can't be tried. machine.copyId is the copy's unique id.
--
-- No TCStoreConfigurations.apply here: the configurations are the saved
-- machine's own, and vanilla matches a loaded one to its sets.
function TCSaveReader.loadMachine(xmlFile, machine, farmId, onLoaded)
    if not g_currentMission:getIsServer() or machine.storeItem == nil then
        return false
    end
    machine.copyId = TCSaveReader.prepareVehicle(xmlFile, machine.key, farmId)

    local x, y, z = TCSaveReader.getHoldingSpot(TCSaveReader.numLoaded)
    TCSaveReader.numLoaded = TCSaveReader.numLoaded + 1

    local loadingData = VehicleLoadingData.new()
    loadingData:setStoreItem(machine.storeItem)
    loadingData:setSavegameData({ xmlFile = xmlFile, key = machine.key, ignoreFarmId = false, resetVehicles = false,
        keepPosition = false })
    -- Its saved position is another map's. This is read before that, and
    -- the vehicle's other components are placed round the first.
    loadingData.componentPositionData = { { translation = { x, y, z }, rotation = { 0, 0, 0 } } }
    loadingData:setAddToPhysics(false)
    loadingData:load(TCSaveReader.onMachineLoaded, nil, { machine = machine, farmId = farmId, onLoaded = onLoaded })
    return true
end

function TCSaveReader.onMachineLoaded(_, vehicles, loadingState, args)
    local vehicle = vehicles ~= nil and vehicles[1] or nil
    if vehicle == nil or loadingState ~= VehicleLoadingState.OK then
        TCLog.warning("TheContractor: '%s' from another save failed to load", args.machine.filename)
        vehicle = nil
    else
        TCLog.info("TheContractor: '%s' copied from another save as %s (%.1f h, price %.0f; saved %.1f h, price %.0f)",
            vehicle:getFullName(), tostring(vehicle:getUniqueId()), (vehicle.operatingTime or 0) / 3600000,
            vehicle.price or 0, args.machine.hours, args.machine.price)
    end
    if args.onLoaded ~= nil then
        args.onLoaded(vehicle)
    end
end

-- Console (tcDebug) ---------------------------------------------------------------------

-- A slot's machines, with the open vehicles.xml (the caller deletes it).
-- nil and why when there's nothing to read.
local function openSlot(slot)
    local companies = slot ~= nil and TCSaveReader.getCompaniesInSlot(slot) or {}
    if #companies == 0 then
        return nil, "No company to import in that slot (tcDebug importList)"
    end
    local xmlFile = TCSaveReader.openVehicles(companies[1].directory)
    if xmlFile == nil then
        return nil, "That save's vehicles.xml can't be read"
    end
    local farmIds = {}
    for _, company in ipairs(companies) do
        farmIds[company.farmId] = true
    end
    return xmlFile, TCSaveReader.getMachines(xmlFile, farmIds)
end

-- The mods behind a slot's machines, in the machines' order: { modName,
-- numMachines }. nil and why when there's nothing to read.
function TCSaveReader.getMachineMods(slot)
    local xmlFile, machines = openSlot(slot)
    if xmlFile == nil then
        return nil, machines
    end
    xmlFile:delete()
    local mods, byName = {}, {}
    for _, machine in ipairs(machines) do
        local modName = machine.modName
        if modName ~= nil then
            if byName[modName] == nil then
                byName[modName] = { modName = modName, numMachines = 0 }
                table.insert(mods, byName[modName])
            end
            byName[modName].numMachines = byName[modName].numMachines + 1
        end
    end
    return mods
end

function TCSaveReader.getCompaniesText()
    local lines = {}
    for _, company in ipairs(TCSaveReader.getCompanies()) do
        table.insert(lines, string.format("slot %d: %s, farm %d, save '%s' on %s, money %.0f, loan %.0f", company.slot,
            company.companyName, company.farmId, company.saveName, company.mapTitle, company.money, company.loan))
    end
    if #lines == 0 then
        return "No other save has a company"
    end
    return table.concat(lines, "\n")
end

function TCSaveReader.getMachinesText(slot)
    local xmlFile, machines = openSlot(slot)
    if xmlFile == nil then
        return machines
    end
    xmlFile:delete()
    local lines = {}
    for i, machine in ipairs(machines) do
        local storeItem = machine.storeItem
        table.insert(lines, string.format("%d: %s, farm %d, %.1f h, price %.0f (%s)", i,
            storeItem ~= nil and storeItem.name or machine.filename, machine.farmId, machine.hours, machine.price,
            storeItem ~= nil and string.format("store price here %.0f", storeItem.price or 0) or "its mod isn't loaded"))
    end
    if #lines == 0 then
        return "That company has no machines"
    end
    return table.concat(lines, "\n")
end

function TCSaveReader.importFromConsole(farmId, slot, number)
    local xmlFile, machines = openSlot(slot)
    if xmlFile == nil then
        return machines
    end
    local machine = machines[number]
    local isLoading = machine ~= nil and TCSaveReader.loadMachine(xmlFile, machine, farmId, function(vehicle)
        xmlFile:delete()
        if vehicle ~= nil then
            g_currentMission.TheContractor.Parking:returnVehicles(farmId, { NetworkUtil.getObjectId(vehicle) })
        end
    end)
    if isLoading then
        return string.format("Loading %s: it'll wait hidden for a parking slot", machine.storeItem.name or
            machine.filename)
    end
    xmlFile:delete()
    if machine == nil then
        return string.format("No machine %d in slot %d (tcDebug importList %d)", number, slot, slot)
    end
    return string.format("%s can't be copied: its mod isn't loaded", machine.filename)
end

function TCSaveReader.registerConsoleCommands()
    TCConsole.registerHint("slot", "a savegame slot's number (tcDebug importList)")
    TCConsole.register("debug", "importList", {
        args = "[slot]",
        description = "Companies in your other saves, or one slot's machines",
        run = function(_, args)
            if args[1] == nil then
                return TCSaveReader.getCompaniesText()
            end
            local slot = tonumber(args[1])
            return slot ~= nil and TCSaveReader.getMachinesText(slot) or false
        end,
    })
    TCConsole.register("debug", "importVehicle", {
        args = "<slot> <machine>",
        description = "Copy a machine from another save into your parking queue",
        hints = { machine = "a machine's number in that save (tcDebug importList <slot>)" },
        run = function(farmId, args)
            local slot, number = tonumber(args[1]), tonumber(args[2])
            if slot == nil or number == nil then
                return false
            end
            return TCSaveReader.importFromConsole(farmId, slot, number)
        end,
    })
end
