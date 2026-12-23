-- The machines of an imported company (244) on their way into this game.
-- Every one goes through here: those that can be loaded now are, one at a
-- time, and those whose mod only comes in as the save loads wait for it,
-- however many loads that takes.
--
-- They're kept as copies of their vehicles.xml entries, whole, so another
-- mod's data on a machine survives a wait, and the old save can be played
-- on or deleted. The copies are one XMLFile (self.xmlFile), written beside
-- our own save file as FILE_NAME; self.items says which of them are still
-- to come. An entry isn't taken out of the file once its machine's here:
-- entries are found by their number (IMPORT_ID), and one that's loading is
-- read by its place in the file, which mustn't move.
--
-- An item goes only when its machine is in the parking queue, so a save
-- made at any moment loses nothing: one loaded but not queued yet is found
-- again by its unique id (copyId) rather than loaded twice.
--
-- Single player only, as the import is.
--
-- Tested in tests/test_companyImport.lua.

TheContractorPendingImports = {}
TheContractorPendingImports_mt = Class(TheContractorPendingImports)

TheContractorPendingImports.FILE_NAME = "TheContractorImports.xml"
-- Our own attribute on a copied entry: its item's id.
TheContractorPendingImports.IMPORT_ID = "#tcImportId"

TheContractorPendingImports.WAITING_KIND = "importWaiting"
TheContractorPendingImports.FAILED_KIND = "importFailed"
TheContractorPendingImports.ACTION_GIVE_UP = "giveUp"

-- 244's two money types: what moving the company cost, and what its
-- supplies fetched. The balance brought is neither (TCCompanyImport).
table.insert(FinanceStats.statNames, "tcImportMoving")
FinanceStats.statNameToIndex["tcImportMoving"] = #FinanceStats.statNames
table.insert(FinanceStats.statNames, "tcImportSupplies")
FinanceStats.statNameToIndex["tcImportSupplies"] = #FinanceStats.statNames

function TheContractorPendingImports.new()
    local self = {}
    setmetatable(self, TheContractorPendingImports_mt)

    -- { id, farmId, name, mods = { { name, title } }, deal, copyId }, in
    -- order. mods: what it needs, deal: TCHirePurchase.resume's terms.
    -- While it's loading: machine (TCSaveReader's), vehicleId, hasFailed.
    self.items = {}
    self.nextId = 1
    self.xmlFile = nil
    self.isLoading = false
    -- Whether this save's folder has a file of ours with entries in it.
    self.hasFile = false

    MoneyType.TC_IMPORT_MOVING = MoneyType.register("tcImportMoving", "tc_moneyType_importMoving")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1
    MoneyType.TC_IMPORT_SUPPLIES = MoneyType.register("tcImportSupplies", "tc_moneyType_importSupplies")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1

    return self
end

function TheContractorPendingImports:register(inbox)
    inbox:registerMessageKind(TheContractorPendingImports.WAITING_KIND, {
        onAction = function(farmId, message, actionKey)
            if actionKey == TheContractorPendingImports.ACTION_GIVE_UP then
                self:giveUp(farmId)
            end
        end,
        getConfirmText = function(message, actionKey)
            if actionKey ~= TheContractorPendingImports.ACTION_GIVE_UP then
                return nil
            end
            return g_i18n:getText("tc_import_giveUpConfirm")
        end,
        category = "admin",
        chipTone = "warn",
    })
    inbox:registerMessageKind(TheContractorPendingImports.FAILED_KIND, { category = "admin", chipTone = "warn" })
end

-- Query API -------------------------------------------------------------------

-- The mods an item still needs in this game: { { name, title } }.
function TheContractorPendingImports.getMissingMods(item)
    local missing, hasDealMod = {}, false
    for _, mod in ipairs(item.mods) do
        if not TCModLoader.isLoaded(mod.name) then
            table.insert(missing, mod)
            hasDealMod = hasDealMod or mod.name == TCHirePurchase.MOD_NAME
        end
    end
    if item.deal ~= nil and not hasDealMod and not TCHirePurchase.isAvailable() then
        table.insert(missing, { name = TCHirePurchase.MOD_NAME, title = TCHirePurchase.MOD_NAME })
    end
    return missing
end

-- The farm's items that can't come yet.
function TheContractorPendingImports:getWaiting(farmId)
    local waiting = {}
    for _, item in ipairs(self.items) do
        if item.farmId == farmId and item.vehicleId == nil and
            #TheContractorPendingImports.getMissingMods(item) > 0 then
            table.insert(waiting, item)
        end
    end
    return waiting
end

-- Adding ------------------------------------------------------------------------

-- Takes on machines out of a save's open vehicles.xml, which is ours from
-- here: { index (the entry's place in it, from 0), name, mods, deal }.
-- start() then brings in those that can come.
function TheContractorPendingImports:add(farmId, xmlFile, machines)
    if #self.items > 0 or #machines == 0 then
        -- Only a farm with no company imports, so nothing should be left.
        if #self.items > 0 then
            TCLog.warning("TheContractor: %d machine(s) not imported, as others are still on their way", #machines)
        end
        xmlFile:delete()
        return
    end
    self:closeFile()
    self.xmlFile = xmlFile

    local kept = {}
    for _, machine in ipairs(machines) do
        local item = { id = self.nextId, farmId = farmId, name = machine.name, mods = machine.mods,
            deal = machine.deal }
        self.nextId = self.nextId + 1
        table.insert(self.items, item)
        kept[machine.index] = true
        xmlFile:setInt(string.format("vehicles.vehicle(%d)%s", machine.index,
            TheContractorPendingImports.IMPORT_ID), item.id)
    end
    -- From the end, as removing one renumbers those after it.
    for index = xmlFile:getNumOfElements("vehicles.vehicle") - 1, 0, -1 do
        if not kept[index] then
            xmlFile:removeProperty(string.format("vehicles.vehicle(%d)", index))
        end
    end
end

function TheContractorPendingImports:closeFile()
    if self.xmlFile ~= nil then
        self.xmlFile:delete()
        self.xmlFile = nil
    end
end

-- Bringing them in ----------------------------------------------------------------

-- An item's entry, as TCSaveReader.loadMachine takes it, or nil.
function TheContractorPendingImports:findMachine(item)
    local found = nil
    self.xmlFile:iterate("vehicles.vehicle", function(_, key)
        if found == nil and self.xmlFile:getInt(key .. TheContractorPendingImports.IMPORT_ID) == item.id then
            found = TCSaveReader.readMachine(self.xmlFile, key)
        end
    end)
    return found
end

-- Server: loads every item whose mods are here, then hands them to the
-- parking queue together and tells the player what's still to come.
function TheContractorPendingImports:start()
    if self.isLoading or #self.items == 0 or self.xmlFile == nil then
        return
    end
    self.isLoading = true

    self.queue = {}
    for _, item in ipairs(self.items) do
        -- A save made before it was queued: it's here already.
        local vehicleId = item.copyId ~= nil and TCVehicleIds.getObjectId(item.copyId) or nil
        if vehicleId ~= nil then
            item.vehicleId = vehicleId
            TCEquipmentVisibility.setVisibleEverywhere({ vehicleId }, false)
        elseif #TheContractorPendingImports.getMissingMods(item) == 0 then
            table.insert(self.queue, item)
        end
    end
    self:loadNext()
end

function TheContractorPendingImports:loadNext()
    -- A loop, as one that can't be tried moves straight on.
    while #self.queue > 0 do
        local item = table.remove(self.queue, 1)
        item.machine = self:findMachine(item)
        local isTrying = item.machine ~= nil and
            TCSaveReader.loadMachine(self.xmlFile, item.machine, item.farmId, function(vehicle)
                self:onLoaded(item, vehicle)
            end)
        if isTrying then
            return
        end
        item.hasFailed = true
        TCLog.warning("TheContractor: '%s' from another save can't be loaded", tostring(item.name))
    end
    self:finish()
end

function TheContractorPendingImports:onLoaded(item, vehicle)
    if vehicle ~= nil then
        item.vehicleId = NetworkUtil.getObjectId(vehicle)
        -- Out of sight till they're all here.
        TCEquipmentVisibility.setVisibleEverywhere({ item.vehicleId }, false)
    else
        item.hasFailed = true
    end
    self:loadNext()
end

function TheContractorPendingImports:finish()
    self.isLoading = false

    local kept, farmIds = {}, {}
    local arrived, failed = {}, {}
    for _, item in ipairs(self.items) do
        local farmId = item.farmId
        if arrived[farmId] == nil then
            arrived[farmId], failed[farmId] = {}, {}
            table.insert(farmIds, farmId)
        end
        if item.vehicleId ~= nil then
            table.insert(arrived[farmId], item.vehicleId)
            if item.deal ~= nil then
                TCHirePurchase.resume(item.deal, farmId, NetworkUtil.getObject(item.vehicleId))
            end
        elseif item.hasFailed then
            table.insert(failed[farmId], item.name)
        else
            table.insert(kept, item)
        end
    end
    self.items = kept

    local tc = g_currentMission.TheContractor
    for _, farmId in ipairs(farmIds) do
        if #arrived[farmId] > 0 then
            tc.Parking:returnVehicles(farmId, arrived[farmId])
        end
        if #failed[farmId] > 0 then
            tc.Inbox:postMessage(farmId, TheContractorPendingImports.FAILED_KIND, "tc_import_failedTitle",
                "tc_import_failedBody", { table.concat(failed[farmId], ", ") })
        end
        self:updateMessage(farmId)
        TCLog.info("TheContractor: farm %d has %d imported machine(s) in, %d failed, %d waiting for a mod", farmId,
            #arrived[farmId], #failed[farmId], #self:getWaiting(farmId))
    end
    if #self.items == 0 then
        self:closeFile()
    end
end

-- The message about what's waiting, brought up to date (none: taken down).
function TheContractorPendingImports:updateMessage(farmId)
    local inbox = g_currentMission.TheContractor.Inbox
    for _, message in ipairs(inbox:getMessages(farmId)) do
        if message.kind == TheContractorPendingImports.WAITING_KIND then
            inbox:removeMessage(message.id)
        end
    end

    local waiting = self:getWaiting(farmId)
    if #waiting == 0 then
        return
    end
    local titles, seen = {}, {}
    for _, item in ipairs(waiting) do
        for _, mod in ipairs(TheContractorPendingImports.getMissingMods(item)) do
            if not seen[mod.name] then
                seen[mod.name] = true
                table.insert(titles, mod.title)
            end
        end
    end
    inbox:postMessage(farmId, TheContractorPendingImports.WAITING_KIND, "tc_import_waitingTitle",
        "tc_import_waitingBody", { #waiting, table.concat(titles, ", ") }, {
            { key = TheContractorPendingImports.ACTION_GIVE_UP, textKey = "tc_import_giveUpButton" },
            TheContractorInbox.DISMISS_ACTION,
        })
end

-- The player leaves the waiting ones behind.
function TheContractorPendingImports:giveUp(farmId)
    if self.isLoading then
        return
    end
    local dropped = {}
    for _, item in ipairs(self:getWaiting(farmId)) do
        dropped[item] = true
    end
    local kept = {}
    for _, item in ipairs(self.items) do
        if not dropped[item] then
            table.insert(kept, item)
        end
    end
    TCLog.info("TheContractor: farm %d gave up on %d imported machine(s)", farmId, #self.items - #kept)
    self.items = kept
    if #self.items == 0 then
        self:closeFile()
    end
end

-- Persistence ----------------------------------------------------------------------

-- TCVehicleReplace: one that's in, waiting for the rest.
function TheContractorPendingImports:remapVehicle(oldId, newId)
    for _, item in ipairs(self.items) do
        if item.vehicleId == oldId then
            item.vehicleId = newId
        end
    end
end

function TheContractorPendingImports:forgetFarm(farmId)
    local kept = {}
    for _, item in ipairs(self.items) do
        if item.farmId ~= farmId then
            table.insert(kept, item)
        end
    end
    self.items = kept
end

local DEAL_FIELDS = { "baseCost", "deposit", "durationMonths", "finalFee", "monthsPaid" }

function TheContractorPendingImports:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then return end

    self.items = {}
    local rootKey = string.format("%s.pendingImports", TheContractor.SaveKey)
    self.nextId = getXMLInt(xmlFile, rootKey .. "#nextId") or 1

    local index = 0
    while true do
        local key = string.format("%s.machine(%d)", rootKey, index)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local item = {
            id = getXMLInt(xmlFile, key .. "#id"),
            farmId = getXMLInt(xmlFile, key .. "#farmId"),
            name = getXMLString(xmlFile, key .. "#name") or "?",
            copyId = getXMLString(xmlFile, key .. "#copyId"),
            mods = {},
        }
        local modIndex = 0
        while true do
            local modKey = string.format("%s.mod(%d)", key, modIndex)
            if not hasXMLProperty(xmlFile, modKey) then
                break
            end
            local name = getXMLString(xmlFile, modKey .. "#name")
            if name ~= nil then
                table.insert(item.mods, { name = name, title = getXMLString(xmlFile, modKey .. "#title") or name })
            end
            modIndex = modIndex + 1
        end
        if hasXMLProperty(xmlFile, key .. ".deal") then
            item.deal = {}
            for _, field in ipairs(DEAL_FIELDS) do
                item.deal[field] = getXMLInt(xmlFile, key .. ".deal#" .. field) or 0
            end
        end
        if item.id ~= nil and item.farmId ~= nil then
            table.insert(self.items, item)
        end
        index = index + 1
    end
    self.hasFile = #self.items > 0
end

local function getFilePath()
    return g_currentMission.missionInfo.savegameDirectory .. "/" .. TheContractorPendingImports.FILE_NAME
end

-- Server, once this save's vehicles exist (TheContractor:resolveSavedVehicles).
function TheContractorPendingImports:resolveSavedVehicles()
    if #self.items == 0 then
        return
    end
    self.xmlFile = XMLFile.loadIfExists("tcPendingImports", getFilePath(), Vehicle.xmlSchemaSavegame)
    if self.xmlFile == nil then
        TCLog.warning("TheContractor: '%s' is missing, so %d imported machine(s) are lost",
            TheContractorPendingImports.FILE_NAME, #self.items)
        self.items = {}
        return
    end
    self:start()
end

function TheContractorPendingImports:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then return end

    local rootKey = string.format("%s.pendingImports", TheContractor.SaveKey)
    if #self.items > 0 then
        setXMLInt(xmlFile, rootKey .. "#nextId", self.nextId)
    end
    for i, item in ipairs(self.items) do
        local key = string.format("%s.machine(%d)", rootKey, i - 1)
        setXMLInt(xmlFile, key .. "#id", item.id)
        setXMLInt(xmlFile, key .. "#farmId", item.farmId)
        setXMLString(xmlFile, key .. "#name", item.name)
        local copyId = item.machine ~= nil and item.machine.copyId or item.copyId
        if copyId ~= nil then
            setXMLString(xmlFile, key .. "#copyId", copyId)
        end
        for j, mod in ipairs(item.mods) do
            local modKey = string.format("%s.mod(%d)", key, j - 1)
            setXMLString(xmlFile, modKey .. "#name", mod.name)
            setXMLString(xmlFile, modKey .. "#title", mod.title)
        end
        if item.deal ~= nil then
            for _, field in ipairs(DEAL_FIELDS) do
                setXMLInt(xmlFile, key .. ".deal#" .. field, item.deal[field])
            end
        end
    end
    self:saveFile()
end

-- The copies, beside our save file. We can't delete it once they're all in,
-- so it's written empty.
function TheContractorPendingImports:saveFile()
    if #self.items > 0 and self.xmlFile ~= nil then
        self.xmlFile:saveTo(getFilePath())
        self.hasFile = true
    elseif self.hasFile then
        local empty = XMLFile.create("tcPendingImports", getFilePath(), "vehicles")
        if empty ~= nil then
            empty:save()
            empty:delete()
        end
        self.hasFile = false
    end
end

function TheContractorPendingImports:writeInitialClientState(streamId, connection)
end

function TheContractorPendingImports:readInitialClientState(streamId, connection)
end

-- Console (tcDebug) -------------------------------------------------------------------

function TheContractorPendingImports:describe()
    local lines = {}
    for _, item in ipairs(self.items) do
        local names = {}
        for _, mod in ipairs(TheContractorPendingImports.getMissingMods(item)) do
            table.insert(names, mod.name)
        end
        table.insert(lines, string.format("%d: %s, farm %d, %s%s", item.id, item.name, item.farmId,
            #names > 0 and ("waiting for " .. table.concat(names, ", ")) or "loading",
            item.deal ~= nil and ", on hire purchase" or ""))
    end
    if #lines == 0 then
        return "No imported machines are on their way"
    end
    return table.concat(lines, "\n")
end
