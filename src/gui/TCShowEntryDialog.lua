-- The show's entry form: one of the farm's barns or livestock trailers,
-- its animals in a table with what the judge reads of them
-- (ShowLivestock:getEntryRows), several entered at once. Opened from the
-- Show tab's Enter (MenuContractor:enterShowAnimals), the source picked
-- first when the farm has more than one.
--
-- Two tables, one shown: with RealisticLivestock every animal is a row
-- (age, health, weight against its breed's target, its genetics, and
-- whether its pregnancy or lactation counts in its class: the judge's
-- card); without, a class is a row (vanilla's animals are entered by class,
-- the judge taking the best of them on the day), with that best one's age
-- and health and the barn's productivity. A barn has Best Kept Herd first,
-- its readings across the stat columns.
--
-- Gamepad-first, as TCParkingSlotDialog: the button bar acts on the
-- highlighted row. Select picks it (a class row once more each time, up to
-- the class's limit, then back to none); a row that can't be entered says
-- why instead. Enter checks each entry as the server will
-- (getEntryProblem) and sends one TCShowEntryEvent each; the Show tab
-- catches up as the answers land.

TCShowEntryDialog = {}
local TCShowEntryDialog_mt = Class(TCShowEntryDialog, MessageDialog)

local CHECKBOX_ON_COLOR = { 0.30, 0.62, 0.06, 1 }
local CHECKBOX_OFF_COLOR = { 0.22, 0.22, 0.23, 1 }
local TEXT_COLOR = { 1, 1, 1, 1 }
local MUTED_COLOR = { 1, 1, 1, 0.45 }

-- The chip for a row that can't be entered, by problem; anything else is
-- "Closed".
local PROBLEM_CHIPS = {
    sick = { key = "tc_showEntryDialog_chipSick", tone = "bad" },
    alreadyEntered = { key = "tc_showEntryDialog_chipEntered", tone = "info" },
    limit = { key = "tc_showEntryDialog_chipFull", tone = "neutral" },
    noAnimal = { key = "tc_showEntryDialog_chipNone", tone = "neutral" },
}

-- The stat cells each table fills (the XML's cell names).
local RL_CELLS = { "age", "health", "weight", "quality", "geneticHealth", "geneticProductivity" }
local VANILLA_CELLS = { "count", "age", "health", "productivity" }

function TCShowEntryDialog.register()
    local dialog = TCShowEntryDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCShowEntryDialog.xml", "TCShowEntryDialog", dialog)
    TCShowEntryDialog.INSTANCE = dialog
end

-- source: one of the farm's husbandries or livestock trailers
-- (TCShowAnimals.getFarmSources); onSent(target) runs once entries are
-- sent.
function TCShowEntryDialog.show(farmId, source, onSent, target)
    local dialog = TCShowEntryDialog.INSTANCE
    if dialog == nil then
        return
    end
    dialog.farmId = farmId
    dialog.source = source
    dialog.onSent = onSent
    dialog.onSentTarget = target
    g_gui:showDialog("TCShowEntryDialog")
end

function TCShowEntryDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCShowEntryDialog_mt)

    self.farmId = nil
    self.source = nil
    self.onSent = nil
    self.onSentTarget = nil
    self.rows = {}
    self.picks = {}
    self.individual = false
    self.productivity = nil
    self.selectedIndex = 1

    return self
end

function TCShowEntryDialog:onGuiSetupFinished()
    TCShowEntryDialog:superClass().onGuiSetupFinished(self)

    self.headingText = self:getDescendantById("headingText")
    self.hintText = self:getDescendantById("hintText")
    self.emptyText = self:getDescendantById("emptyText")
    self.rlTable = self:getDescendantById("rlTable")
    self.vanillaTable = self:getDescendantById("vanillaTable")
    self.rlList = self:getDescendantById("rlList")
    self.vanillaList = self:getDescendantById("vanillaList")
    self.selectButton = self:getDescendantById("selectButton")
    self.enterButton = self:getDescendantById("enterButton")
    for _, list in ipairs({ self.rlList, self.vanillaList }) do
        list:setDataSource(self)
        list:setDelegate(self)
    end
end

function TCShowEntryDialog:getList()
    return self.individual and self.rlList or self.vanillaList
end

function TCShowEntryDialog:onOpen()
    TCShowEntryDialog:superClass().onOpen(self)

    local livestock = g_currentMission.TheContractor.ShowLivestock
    local show = g_currentMission.TheContractor.Show
    self.rows, self.individual = livestock:getEntryRows(self.farmId, self.source,
        show ~= nil and show:getEvent() or nil)
    self.picks = {}
    self.productivity = TCShowAnimals.isHusbandry(self.source) and TCShowAnimals.getProductivity(self.source) or nil

    self.headingText:setText(TCShowAnimals.getSourceName(self.source))
    self.hintText:setText(g_i18n:getText(self.individual and "tc_showEntryDialog_hintRL" or
        "tc_showEntryDialog_hintVanilla"))
    self.rlTable:setVisible(self.individual)
    self.vanillaTable:setVisible(not self.individual)
    self.emptyText:setVisible(#self.rows == 0)

    local list = self:getList()
    self.selectedIndex = 1
    list:reloadData()
    list:setSelectedIndex(1)
    self:refresh()

    FocusManager:setFocus(list)
end

function TCShowEntryDialog:onClose()
    TCShowEntryDialog:superClass().onClose(self)

    self.source = nil
    self.onSent = nil
    self.onSentTarget = nil
    self.rows = {}
    self.picks = {}
end

function TCShowEntryDialog:getPickCount()
    local count = 0
    for _, picks in pairs(self.picks) do
        count = count + picks
    end
    return count
end

function TCShowEntryDialog:refresh()
    local row = self.rows[self.selectedIndex]
    local picks = self.picks[self.selectedIndex] or 0
    local key = "tc_showEntryDialog_select"
    if row ~= nil and picks > 0 then
        local livestock = g_currentMission.TheContractor.ShowLivestock
        local canAdd = livestock:getPickProblem(self.farmId, self.rows, self.picks, self.selectedIndex) == nil
        key = canAdd and "tc_showEntryDialog_addAnother" or "tc_showEntryDialog_deselect"
    end
    self.selectButton:setText(g_i18n:getText(key))
    self.selectButton:setDisabled(row == nil)
    local count = self:getPickCount()
    self.enterButton:setText(string.format(g_i18n:getText("tc_showEntryDialog_enter"), count))
    self.enterButton:setDisabled(count == 0)
end

-- Cell texts ---------------------------------------------------------------------------------------

local function formatNumber(value, pattern)
    if value == nil then
        return "-"
    end
    return string.format(pattern, value)
end

-- The stat columns' texts for an animal (RL) or a class's best (vanilla),
-- as the judge's card has them (MenuContractor.formatShowStat).
local function getStatTexts(row, productivity)
    local read = row.read or {}
    local texts = {
        age = formatNumber(read.age, "%d"),
        health = read.health ~= nil and string.format(g_i18n:getText("tc_showStatValue_percent"),
            math.floor(read.health + 0.5)) or "-",
        count = tostring(row.count or 0),
        productivity = productivity ~= nil and string.format(g_i18n:getText("tc_showStatValue_percent"),
            math.floor(productivity * 100 + 0.5)) or "-",
    }
    local animal = read.animal
    if animal ~= nil then
        local genetics = animal.genetics or {}
        texts.quality = formatNumber(genetics.quality, "%.2f")
        texts.geneticHealth = formatNumber(genetics.health, "%.2f")
        texts.geneticProductivity = formatNumber(genetics.productivity, "%.2f")
        if animal.weight ~= nil and animal.targetWeight ~= nil then
            texts.weight = string.format(g_i18n:getText("tc_showEntryDialog_weightOf"), math.floor(animal.weight + 0.5),
                math.floor(animal.targetWeight + 0.5))
        else
            texts.weight = formatNumber(animal.weight, "%d")
        end
    end
    return texts
end

-- Best Kept Herd's readings in one line, the judge's order.
local function getHerdText(readings)
    local parts = {}
    for _, item in ipairs(TCShowJudging.WEIGHTS.herd) do
        local value = readings ~= nil and readings[item.key] or nil
        if value ~= nil then
            table.insert(parts, string.format(g_i18n:getText("tc_showEntryDialog_herdStat"),
                g_i18n:getText("tc_showStat_" .. item.key), MenuContractor.formatShowStat({ key = item.key,
                    value = value * 100 })))
        end
    end
    return #parts > 0 and table.concat(parts, ", ") or "-"
end

-- An RL row's name: the animal's, or the barn's for its herd.
local function getRowName(row, source)
    if row.kind == "herd" then
        return TCShowAnimals.getSourceName(source)
    end
    local animal = row.read ~= nil and row.read.animal or nil
    return animal ~= nil and (animal.name or animal.key) or "-"
end

-- The row's chip: why it can't be entered, else (RL) a pregnancy or
-- lactation that counts, else none. Returns the text and tone, or nil.
local function getRowChip(row)
    if row.problem ~= nil then
        local chip = nil
        for name, problem in pairs(TheContractorShowLivestock.PROBLEMS) do
            if problem == row.problem then
                chip = PROBLEM_CHIPS[name]
            end
        end
        chip = chip or { key = "tc_showEntryDialog_chipClosed", tone = "warn" }
        return g_i18n:getText(chip.key), chip.tone
    end
    if row.breeding then
        local animal = row.read.animal
        return g_i18n:getText(animal.isPregnant and "tc_showEntryDialog_chipPregnant" or
            "tc_showEntryDialog_chipInMilk"), "good"
    end
    return nil
end

-- List -----------------------------------------------------------------------------------------------

function TCShowEntryDialog:getNumberOfItemsInSection(list, section)
    if list ~= self:getList() then
        return 0
    end
    return #self.rows
end

function TCShowEntryDialog:populateCellForItemInSection(list, section, index, cell)
    local row = self.rows[index]
    if row == nil then
        return
    end
    local picks = self.picks[index] or 0
    local color = row.problem ~= nil and MUTED_COLOR or TEXT_COLOR

    cell:getAttribute("checkBox").color = picks > 0 and CHECKBOX_ON_COLOR or CHECKBOX_OFF_COLOR
    -- RL's table only: a vanilla row's class names its breed.
    local name = cell:getAttribute("name")
    if name ~= nil then
        name:setText(getRowName(row, self.source))
        name:setTextColor(unpack(color))
    end
    local class = cell:getAttribute("class")
    class:setText(TCShowClasses.getTitle(row.classKey))
    class:setTextColor(unpack(color))

    local isHerd = row.kind == "herd"
    local texts = isHerd and {} or getStatTexts(row, self.productivity)
    for _, cellName in ipairs(self.individual and RL_CELLS or VANILLA_CELLS) do
        local element = cell:getAttribute(cellName)
        element:setVisible(not isHerd)
        element:setText(texts[cellName] or "-")
        element:setTextColor(unpack(color))
    end
    local herdText = cell:getAttribute("herd")
    herdText:setVisible(isHerd)
    herdText:setText(isHerd and getHerdText(row.readings) or "")
    herdText:setTextColor(unpack(color))

    local pickedText = cell:getAttribute("picked")
    if pickedText ~= nil then
        pickedText:setText(picks > 0 and string.format(g_i18n:getText("tc_showEntryDialog_times"), picks) or "")
    end

    local chipText, tone = getRowChip(row)
    local chip, chipLabel = cell:getAttribute("chip"), cell:getAttribute("chipText")
    chip:setVisible(chipText ~= nil)
    chipLabel:setVisible(chipText ~= nil)
    if chipText ~= nil then
        chip.color = MenuContractor.CHIP_COLORS[tone]
        chipLabel:setText(chipText)
    end
end

-- Side-effect free - SmoothList's reloadData re-fires it.
function TCShowEntryDialog:onListSelectionChanged(list, section, index)
    if list ~= self:getList() then
        return
    end
    self.selectedIndex = index
    if self.selectButton ~= nil and self.source ~= nil then
        self:refresh()
    end
end

-- Select (the OK button, so accept on a gamepad): one more of the row if
-- it can take it, else none of it; a row that can't be entered says why.
function TCShowEntryDialog:onClickOk()
    local index = self.selectedIndex
    local row = self.rows[index]
    if row == nil then
        return false
    end
    local livestock = g_currentMission.TheContractor.ShowLivestock
    local problem = livestock:getPickProblem(self.farmId, self.rows, self.picks, index)
    if problem == nil then
        self.picks[index] = (self.picks[index] or 0) + 1
    elseif (self.picks[index] or 0) > 0 then
        self.picks[index] = nil
    else
        InfoDialog.show(g_i18n:getText(problem))
        return false
    end
    self:getList():reloadData()
    self:refresh()
    return false
end

-- Enter: every pick checked first as the server will, then sent.
function TCShowEntryDialog:onClickEnter()
    if self.source == nil then
        return
    end
    local entries = TheContractorShowLivestock.getPickedEntries(self.rows, self.picks)
    if #entries == 0 then
        return
    end
    local livestock = g_currentMission.TheContractor.ShowLivestock
    for _, entry in ipairs(entries) do
        local problem = livestock:getEntryProblem(self.farmId, { classKey = entry.classKey, husbandry = self.source,
            animalKey = entry.animalKey })
        if problem ~= nil then
            InfoDialog.show(g_i18n:getText(problem))
            return
        end
    end
    local sourceId = NetworkUtil.getObjectId(self.source)
    for _, entry in ipairs(entries) do
        g_client:getServerConnection():sendEvent(TCShowEntryEvent.newEnter(self.farmId, entry.classKey, sourceId,
            entry.animalKey))
    end
    local onSent, target = self.onSent, self.onSentTarget
    self:close()
    if onSent ~= nil then
        onSent(target)
    end
end

function TCShowEntryDialog:onClickBack()
    self:close()
    return false
end
