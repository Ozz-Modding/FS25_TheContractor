-- Configuring the farm's company (282), from the Overview: its name, and the
-- kinds of job it takes, all ticked to start with. Unticking one stops new
-- offers of it (TheContractorJobGeneration.isTypeWanted).
--
-- Gamepad-first, as TCParkingSlotDialog: the name is a list of one row, and
-- the first button acts on what's highlighted, renaming the company or
-- ticking the job type. Everything's a draft until Save.
--
-- Tested in tests/test_configureCompany.lua.

TCConfigureCompanyDialog = {}
local TCConfigureCompanyDialog_mt = Class(TCConfigureCompanyDialog, MessageDialog)

local CHECKBOX_ON_COLOR = { 0.30, 0.62, 0.06, 1 }
local CHECKBOX_OFF_COLOR = { 0.22, 0.22, 0.23, 1 }

function TCConfigureCompanyDialog.register()
    local dialog = TCConfigureCompanyDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCConfigureCompanyDialog.xml", "TCConfigureCompanyDialog", dialog)
    TCConfigureCompanyDialog.INSTANCE = dialog
end

function TCConfigureCompanyDialog.show(farmId)
    local dialog = TCConfigureCompanyDialog.INSTANCE
    if dialog == nil then
        return
    end
    dialog.farmId = farmId
    g_gui:showDialog("TCConfigureCompanyDialog")
end

function TCConfigureCompanyDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCConfigureCompanyDialog_mt)

    self.farmId = nil
    -- The draft. refused is a set of job types, and can hold ones that aren't
    -- listed (ADS's, without ADS), which are kept as they are.
    self.companyName = ""
    self.refused = {}
    self.jobTypes = {}
    self.isChanged = false
    -- Whether the name's highlighted, rather than the job types.
    self.isOnName = false
    self.selectedIndex = 1

    return self
end

-- The draft ----------------------------------------------------------------------------

function TCConfigureCompanyDialog:loadDraft()
    local company = g_currentMission.TheContractor.Company
    self.companyName = company:getCompanyName(self.farmId) or ""
    self.refused = {}
    for jobType in pairs(company:getRefusedJobTypes(self.farmId)) do
        self.refused[jobType] = true
    end
    self.jobTypes = TheContractorJobGeneration.getChoosableTypes()
    self.isChanged = false
    self.selectedIndex = 1
end

function TCConfigureCompanyDialog:setTaken(jobType, isTaken)
    self.refused[jobType] = not isTaken or nil
    self.isChanged = true
end

function TCConfigureCompanyDialog:setAllTaken(isTaken)
    for _, jobType in ipairs(self.jobTypes) do
        self:setTaken(jobType, isTaken)
    end
end

function TCConfigureCompanyDialog:getNumTaken()
    local count = 0
    for _, jobType in ipairs(self.jobTypes) do
        count = count + (self.refused[jobType] and 0 or 1)
    end
    return count
end

-- Opening ------------------------------------------------------------------------------

function TCConfigureCompanyDialog:onGuiSetupFinished()
    TCConfigureCompanyDialog:superClass().onGuiSetupFinished(self)

    for _, id in ipairs({ "nameList", "jobList", "headingText", "toggleButton", "saveButton", "selectAllButton",
        "clearButton" }) do
        self[id] = self:getDescendantById(id)
    end
    for _, list in ipairs({ self.nameList, self.jobList }) do
        list:setDataSource(self)
        list:setDelegate(self)
    end
end

function TCConfigureCompanyDialog:onOpen()
    TCConfigureCompanyDialog:superClass().onOpen(self)

    self:loadDraft()
    self.nameList:reloadData()
    self.jobList:reloadData()
    self.jobList:setSelectedIndex(1)

    FocusManager:linkElements(self.nameList, FocusManager.BOTTOM, self.jobList)
    FocusManager:linkElements(self.jobList, FocusManager.TOP, self.nameList)
    self.isOnName = true
    FocusManager:setFocus(self.nameList)
    self:refresh()
end

-- Showing it -----------------------------------------------------------------------------

function TCConfigureCompanyDialog:refresh()
    local numTaken = self:getNumTaken()
    self.headingText:setText(string.format(g_i18n:getText("tc_configure_heading"), numTaken, #self.jobTypes))
    self.saveButton:setDisabled(not self.isChanged)
    self.selectAllButton:setDisabled(numTaken == #self.jobTypes)
    self.clearButton:setDisabled(numTaken == 0)
    self:refreshToggle()
end

-- The first button's text, for what's highlighted.
function TCConfigureCompanyDialog:getToggleKey()
    if self.isOnName then
        return "tc_editWorker_rename"
    end
    return self.refused[self.jobTypes[self.selectedIndex]] and "tc_parkingSlot_tick" or "tc_parkingSlot_untick"
end

function TCConfigureCompanyDialog:refreshToggle()
    self.toggleButton:setText(g_i18n:getText(self:getToggleKey()))
end

function TCConfigureCompanyDialog:getNumberOfItemsInSection(list, section)
    return list == self.nameList and 1 or #self.jobTypes
end

function TCConfigureCompanyDialog:populateCellForItemInSection(list, section, index, cell)
    if list == self.nameList then
        cell:getAttribute("name"):setText(self.companyName)
        return
    end
    local jobType = self.jobTypes[index]
    cell:getAttribute("checkBox").color = self.refused[jobType] and CHECKBOX_OFF_COLOR or CHECKBOX_ON_COLOR
    cell:getAttribute("title"):setText(g_i18n:getText("tc_jobType_" .. jobType))
end

-- Side-effect free: SmoothList's reloadData fires it too, and it's how a list
-- says it's been highlighted. A button that's been clicked can have the
-- focus, so isOnName only changes when one of the lists has it.
function TCConfigureCompanyDialog:onListSelectionChanged(list, section, index)
    if list == self.jobList then
        self.selectedIndex = index
    end
    local focused = FocusManager:getFocusedElement()
    if focused == self.nameList or focused == self.jobList then
        self.isOnName = focused == self.nameList
    end
    if self.toggleButton ~= nil and #self.jobTypes > 0 then
        self:refreshToggle()
    end
end

-- Buttons ----------------------------------------------------------------------------------

-- The OK button, so accept on a gamepad.
function TCConfigureCompanyDialog:onClickOk()
    if self.isOnName then
        self:rename()
        return false
    end
    local jobType = self.jobTypes[self.selectedIndex]
    if jobType ~= nil then
        self:setTaken(jobType, self.refused[jobType] == true)
        self:refreshJobs()
    end
    return false
end

function TCConfigureCompanyDialog:refreshJobs()
    self.isOnName = false
    FocusManager:setFocus(self.jobList)
    self.jobList:reloadData()
    self:refresh()
end

function TCConfigureCompanyDialog:rename()
    local prompt = g_i18n:getText("tc_configure_nameLabel")
    TextInputDialog.show(self.onNameTyped, self, self.companyName, prompt, prompt,
        TCCreateCompanyDialog.NAME_MAX_LENGTH, g_i18n:getText("tc_editWorker_rename"))
end

-- Nothing typed keeps the name it has.
function TCConfigureCompanyDialog:onNameTyped(text, clickOk)
    local name = clickOk and TheContractorCompany.cleanName(text) or nil
    if name == nil or name == self.companyName then
        return
    end
    self.companyName = name
    self.isChanged = true
    self.nameList:reloadData()
    self:refresh()
end

function TCConfigureCompanyDialog:onClickSelectAll()
    self:setAllTaken(true)
    self:refreshJobs()
    return false
end

function TCConfigureCompanyDialog:onClickClear()
    self:setAllTaken(false)
    self:refreshJobs()
    return false
end

function TCConfigureCompanyDialog:onClickSave()
    if not self.isChanged then
        return false
    end
    local event = TCConfigureCompanyEvent.new(self.farmId, self.companyName, self.refused)
    self:close()
    g_client:getServerConnection():sendEvent(event)
    return false
end

function TCConfigureCompanyDialog:onClickBack()
    self:close()
    return false
end
