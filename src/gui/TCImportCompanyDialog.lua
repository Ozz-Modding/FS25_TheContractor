-- Starting the farm's company as a copy of one in another save (245): the
-- companies found on the left with the highlighted one's figures under them,
-- its machines on the right with what each needs, then the player's choices
-- and what the farm's left with. TCCompanyImport (244) does the import, from
-- the same preview this shows. Single player only (the button's hidden).
--
-- Every machine that can come starts ticked. The button bar acts on the
-- highlighted machine, whatever's focused (gamepad-first, as
-- TCShowEntryDialog): Select ticks or unticks it, and one that can't come
-- says why instead. Those needing something are listed first.
--
-- Up and down go from the companies to the machines, then the three
-- choices.
--
-- Tested in tests/test_importCompanyDialog.lua.

TCImportCompanyDialog = {}
local TCImportCompanyDialog_mt = Class(TCImportCompanyDialog, MessageDialog)

local CHECKBOX_ON_COLOR = { 0.30, 0.62, 0.06, 1 }
local CHECKBOX_OFF_COLOR = { 0.22, 0.22, 0.23, 1 }
local TEXT_COLOR = { 1, 1, 1, 1 }
local MUTED_COLOR = { 1, 1, 1, 0.45 }

local S = TCCompanyImport.STATUS

-- A machine that can come, but without its ADS condition.
TCImportCompanyDialog.LOSES_CONDITION = "losesCondition"

-- By a row's state: its chip and place in the list, and for one that can't
-- come, why not (given the mods it needs).
TCImportCompanyDialog.STATES = {
    [S.NOT_INSTALLED] = { order = 1, tone = "bad", whyKey = "tc_import_whyNotInstalled" },
    [S.HIRE_PURCHASE] = { order = 2, tone = "bad", whyKey = "tc_import_whyHirePurchase" },
    [S.NEEDS_RELOAD] = { order = 3, tone = "warn" },
    [TCImportCompanyDialog.LOSES_CONDITION] = { order = 4, tone = "warn" },
    [S.LOADS_MOD] = { order = 5, tone = "info" },
    [S.STOLEN] = { order = 6, tone = "neutral", whyKey = "tc_import_whyStolen" },
    [S.READY] = { order = 7, tone = "good" },
}

function TCImportCompanyDialog.register()
    local dialog = TCImportCompanyDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCImportCompanyDialog.xml", "TCImportCompanyDialog", dialog)
    TCImportCompanyDialog.INSTANCE = dialog
end

function TCImportCompanyDialog.show(farmId)
    local dialog = TCImportCompanyDialog.INSTANCE
    if dialog == nil then
        return
    end
    dialog.farmId = farmId
    g_gui:showDialog("TCImportCompanyDialog")
end

function TCImportCompanyDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCImportCompanyDialog_mt)

    self.farmId = nil
    self:clear()

    return self
end

function TCImportCompanyDialog:clear()
    self.sources = {}
    -- By place in sources, read as each is first highlighted: { preview (nil
    -- if it can't be read), rows, picks }.
    self.entries = {}
    self.sourceIndex = 1
    self.rowIndex = 1
end

-- What it works out -----------------------------------------------------------------

function TCImportCompanyDialog.getState(machine)
    if machine.canCome and machine.losesConditionData then
        return TCImportCompanyDialog.LOSES_CONDITION
    end
    return machine.status
end

-- A preview's machines, those needing something first, and the picks they
-- start with: every one that can come.
function TCImportCompanyDialog.makeEntry(preview)
    local entry = { preview = preview, rows = {}, picks = {} }
    for i, machine in ipairs(preview ~= nil and preview.machines or {}) do
        local state = TCImportCompanyDialog.getState(machine)
        table.insert(entry.rows, { machine = machine, state = state, place = i })
        if machine.canCome then
            entry.picks[machine.uniqueId] = true
        end
    end
    table.sort(entry.rows, function(a, b)
        local orderA = TCImportCompanyDialog.STATES[a.state].order
        local orderB = TCImportCompanyDialog.STATES[b.state].order
        if orderA ~= orderB then
            return orderA < orderB
        end
        return a.place < b.place
    end)
    return entry
end

-- What the picked machines come to: { numPicked, loads and waits (mod
-- titles, each once), numWaiting, numLosing, numDeals }. A machine waiting
-- for one mod can have another loaded now.
function TCImportCompanyDialog.getSummary(entry)
    local summary = { numPicked = 0, loads = {}, waits = {}, numWaiting = 0, numLosing = 0, numDeals = 0 }
    local seen = {}
    for _, row in ipairs(entry.rows) do
        local machine = row.machine
        if entry.picks[machine.uniqueId] then
            summary.numPicked = summary.numPicked + 1
            summary.numWaiting = summary.numWaiting + (#machine.waitsFor > 0 and 1 or 0)
            summary.numLosing = summary.numLosing + (machine.losesConditionData and 1 or 0)
            summary.numDeals = summary.numDeals + (machine.deal ~= nil and 1 or 0)
            for _, mod in ipairs(machine.mods) do
                if not seen[mod.name] then
                    seen[mod.name] = true
                    local waits = table.hasElement(machine.waitsFor, mod.name)
                    table.insert(waits and summary.waits or summary.loads, mod.title)
                end
            end
        end
    end
    return summary
end

function TCImportCompanyDialog:getEntry()
    local source = self.sources[self.sourceIndex]
    if source == nil then
        return nil
    end
    if self.entries[self.sourceIndex] == nil then
        self.entries[self.sourceIndex] = TCImportCompanyDialog.makeEntry(TCCompanyImport.getPreview(source))
    end
    return self.entries[self.sourceIndex]
end

-- TCCompanyImport.import's choices, as the pickers stand.
function TCImportCompanyDialog:getChoices()
    local entry = self:getEntry()
    return {
        machines = entry ~= nil and entry.picks or {},
        bringBalance = self.balanceOption:getState() == 1,
        bringReputation = self.reputationOption:getState() == 1,
        movingCosts = TCCompanyImport.MOVING_COSTS[self.movingOption:getState()],
    }
end

function TCImportCompanyDialog:getBalanceAfter(choices)
    local entry = self:getEntry()
    return TCCompanyImport.getBalanceAfter(g_farmManager:getFarmById(self.farmId):getBalance(),
        entry.preview, choices)
end

-- Opening -----------------------------------------------------------------------------

function TCImportCompanyDialog:onGuiSetupFinished()
    TCImportCompanyDialog:superClass().onGuiSetupFinished(self)

    for _, id in ipairs({ "companyList", "machineList", "machinesEmpty", "balanceOption", "reputationOption",
        "movingOption", "selectButton", "importButton", "saveValue", "mapValue", "machinesValue", "staffValue",
        "overheadsValue", "dealsValue", "reputationValue", "moneyValue", "loanValue", "suppliesValue", "invoicesValue",
        "movingValue", "afterValue" }) do
        self[id] = self:getDescendantById(id)
    end
    for _, list in ipairs({ self.companyList, self.machineList }) do
        list:setDataSource(self)
        list:setDelegate(self)
    end
end

function TCImportCompanyDialog:onOpen()
    TCImportCompanyDialog:superClass().onOpen(self)

    self:clear()
    self.sources = TCSaveReader.getCompanies()

    local yesNo = { g_i18n:getText("tc_people_yes"), g_i18n:getText("tc_people_no") }
    self.balanceOption:setTexts(yesNo)
    self.reputationOption:setTexts(yesNo)
    local costs, default = {}, 1
    for i, cost in ipairs(TCCompanyImport.MOVING_COSTS) do
        costs[i] = g_i18n:formatMoney(cost, 0, true, true)
        default = cost == TCCompanyImport.DEFAULT_MOVING_COSTS and i or default
    end
    self.movingOption:setTexts(costs)
    -- The balance replaces what the farm has, so it's asked for.
    self.balanceOption:setState(2)
    self.reputationOption:setState(1)
    self.movingOption:setState(default)

    self.companyList:reloadData()
    self.companyList:setSelectedIndex(1)
    self:refreshCompany()

    self:linkFocus()
    FocusManager:setFocus(self.companyList)
end

function TCImportCompanyDialog:linkFocus()
    local order = { self.companyList, self.machineList, self.balanceOption, self.reputationOption, self.movingOption }
    for i, element in ipairs(order) do
        local below = order[i % #order + 1]
        FocusManager:linkElements(element, FocusManager.BOTTOM, below)
        FocusManager:linkElements(below, FocusManager.TOP, element)
    end
    FocusManager:linkElements(self.companyList, FocusManager.RIGHT, self.machineList)
    FocusManager:linkElements(self.machineList, FocusManager.LEFT, self.companyList)
end

function TCImportCompanyDialog:onClose()
    TCImportCompanyDialog:superClass().onClose(self)
    self:clear()
end

-- Showing it --------------------------------------------------------------------------

local function formatMoney(amount)
    return g_i18n:formatMoney(amount, 0, true, true)
end

-- The highlighted company: its machines from the top, and its figures.
function TCImportCompanyDialog:refreshCompany()
    local entry = self:getEntry()
    self.rowIndex = 1
    self.machineList:reloadData()
    self.machineList:setSelectedIndex(1)
    self.machinesEmpty:setVisible(entry == nil or #entry.rows == 0)

    local source, preview = self.sources[self.sourceIndex], entry ~= nil and entry.preview or nil
    local function set(element, value)
        element:setText(value ~= nil and value ~= "" and tostring(value) or "-")
    end
    set(self.saveValue, source ~= nil and source.saveName or nil)
    set(self.mapValue, source ~= nil and source.mapTitle or nil)
    set(self.moneyValue, source ~= nil and formatMoney(source.money) or nil)
    set(self.loanValue, source ~= nil and formatMoney(source.loan) or nil)
    set(self.staffValue, preview ~= nil and preview.numWorkers + preview.numOfficeStaff or nil)
    set(self.overheadsValue, preview ~= nil and preview.numOverheads or nil)
    set(self.reputationValue, preview ~= nil and preview.reputation or nil)
    self:refreshChoices()
end

-- What changes with a tick or a choice.
function TCImportCompanyDialog:refreshChoices()
    local entry = self:getEntry()
    local hasPreview = entry ~= nil and entry.preview ~= nil
    self.importButton:setDisabled(not hasPreview)
    self:refreshSelectButton()
    if not hasPreview then
        for _, element in ipairs({ self.machinesValue, self.dealsValue, self.suppliesValue, self.invoicesValue,
            self.movingValue, self.afterValue }) do
            element:setText("-")
        end
        return
    end

    local summary, choices = TCImportCompanyDialog.getSummary(entry), self:getChoices()
    self.machinesValue:setText(string.format(g_i18n:getText("tc_import_count"), summary.numPicked, #entry.rows))
    self.dealsValue:setText(tostring(summary.numDeals))
    self.suppliesValue:setText(formatMoney(entry.preview.suppliesValue))
    self.invoicesValue:setText(formatMoney(TCCompanyImport.getInvoicesPaid(entry.preview, choices)))
    self.movingValue:setText(formatMoney(-choices.movingCosts))
    self.afterValue:setText(formatMoney(self:getBalanceAfter(choices)))
end

function TCImportCompanyDialog:refreshSelectButton()
    local entry = self:getEntry()
    local row = entry ~= nil and entry.rows[self.rowIndex] or nil
    local isPicked = row ~= nil and entry.picks[row.machine.uniqueId] == true
    self.selectButton:setText(g_i18n:getText(isPicked and "tc_showEntryDialog_deselect" or
        "tc_showEntryDialog_select"))
    self.selectButton:setDisabled(row == nil)
end

-- The Mod column: what the machine needs and hasn't got, else its own.
function TCImportCompanyDialog.getModText(machine)
    local titles = {}
    for _, mod in ipairs(machine.mods) do
        table.insert(titles, mod.title)
    end
    if #titles > 0 then
        return table.concat(titles, ", ")
    end
    return machine.modTitle or "-"
end

-- Lists --------------------------------------------------------------------------------

function TCImportCompanyDialog:getNumberOfItemsInSection(list, section)
    if list == self.companyList then
        return #self.sources
    end
    local entry = self:getEntry()
    return entry ~= nil and #entry.rows or 0
end

function TCImportCompanyDialog:populateCellForItemInSection(list, section, index, cell)
    if list == self.companyList then
        cell:getAttribute("title"):setText(self.sources[index].companyName)
        return
    end

    local entry = self:getEntry()
    local row = entry.rows[index]
    local machine = row.machine
    local color = machine.canCome and TEXT_COLOR or MUTED_COLOR
    cell:getAttribute("checkBox").color = entry.picks[machine.uniqueId] and CHECKBOX_ON_COLOR or CHECKBOX_OFF_COLOR
    local name, mod = cell:getAttribute("name"), cell:getAttribute("mod")
    name:setText(machine.name)
    name:setTextColor(unpack(color))
    mod:setText(TCImportCompanyDialog.getModText(machine))
    mod:setTextColor(unpack(color))
    cell:getAttribute("chip").color = MenuContractor.CHIP_COLORS[TCImportCompanyDialog.STATES[row.state].tone]
    cell:getAttribute("chipText"):setText(g_i18n:getText("tc_import_status_" .. row.state))
end

-- Also fires as a list is filled or focused, so only a change counts.
function TCImportCompanyDialog:onListSelectionChanged(list, section, index)
    if #self.sources == 0 then
        return
    end
    if list == self.companyList then
        if index ~= self.sourceIndex then
            self.sourceIndex = index
            self:refreshCompany()
        end
    elseif index ~= self.rowIndex then
        self.rowIndex = index
        self:refreshSelectButton()
    end
end

function TCImportCompanyDialog:onClickChoice()
    self:refreshChoices()
end

-- Buttons ---------------------------------------------------------------------------------

-- Select (the OK button, so accept on a gamepad).
function TCImportCompanyDialog:onClickOk()
    local entry = self:getEntry()
    local row = entry ~= nil and entry.rows[self.rowIndex] or nil
    if row == nil then
        return false
    end
    local machine = row.machine
    if not machine.canCome then
        InfoDialog.show(string.format(g_i18n:getText(TCImportCompanyDialog.STATES[row.state].whyKey),
            TCImportCompanyDialog.getModText(machine)))
        return false
    end
    entry.picks[machine.uniqueId] = not entry.picks[machine.uniqueId] or nil
    self.machineList:reloadData()
    self:refreshChoices()
    return false
end

-- What Import asks: what's coming, then only what applies to it.
function TCImportCompanyDialog:getConfirmText(entry, choices)
    local summary = TCImportCompanyDialog.getSummary(entry)
    local lines = { string.format(g_i18n:getText("tc_import_confirm"), entry.preview.source.companyName,
        summary.numPicked, formatMoney(self:getBalanceAfter(choices))) }
    if #summary.loads > 0 then
        table.insert(lines, string.format(g_i18n:getText("tc_import_confirmLoads"), table.concat(summary.loads, ", ")))
    end
    if summary.numWaiting > 0 then
        table.insert(lines, string.format(g_i18n:getText("tc_import_confirmWaits"), summary.numWaiting,
            table.concat(summary.waits, ", ")))
    end
    if summary.numLosing > 0 then
        table.insert(lines, string.format(g_i18n:getText("tc_import_confirmCondition"), summary.numLosing))
    end
    return table.concat(lines, "\n\n")
end

function TCImportCompanyDialog:onClickImport()
    local entry = self:getEntry()
    if entry == nil or entry.preview == nil then
        return false
    end
    local choices = self:getChoices()
    if choices.movingCosts > 0 and self:getBalanceAfter(choices) < 0 then
        InfoDialog.show(g_i18n:getText("tc_import_cannotAfford"))
        return false
    end
    YesNoDialog.show(function(_, yes)
        if yes then
            self:doImport(entry.preview.source, choices)
        end
    end, self, self:getConfirmText(entry, choices))
    return false
end

function TCImportCompanyDialog:doImport(source, choices)
    local farmId = self.farmId
    self:close()
    local ok, problem = TCCompanyImport.import(farmId, source, choices)
    if not ok then
        InfoDialog.show(g_i18n:getText(problem == TCCompanyImport.PROBLEM.CANT_AFFORD and "tc_import_cannotAfford" or
            "tc_import_failed"))
        return
    end

    -- Asked of the import itself: a mod that wouldn't load now adds to it.
    local waiting = g_currentMission.TheContractor.PendingImports:getWaiting(farmId)
    if #waiting > 0 then
        local titles, seen = {}, {}
        for _, item in ipairs(waiting) do
            for _, mod in ipairs(TheContractorPendingImports.getMissingMods(item)) do
                if not seen[mod.name] then
                    seen[mod.name] = true
                    table.insert(titles, mod.title)
                end
            end
        end
        InfoDialog.show(string.format(g_i18n:getText("tc_import_waitingBody"), #waiting, table.concat(titles, ", ")))
    end
end

function TCImportCompanyDialog:onClickBack()
    self:close()
    return false
end
