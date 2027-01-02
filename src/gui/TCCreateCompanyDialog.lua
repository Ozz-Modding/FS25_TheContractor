-- Creating the farm's company (240): its name, where people's names come
-- from (single player only), and a short guide to the mod: sections on the
-- left, the highlighted one's texts on the right.
--
-- The guide's texts are the in-game help's own (tc_help_*), so there's one
-- wording to keep right. A block's text has room for GUIDE_MAX_LENGTH
-- characters in any language (tests/test_createCompany.lua checks).
--
-- Picking a style re-rolls everyone's name (TCCreateCompanyEvent). In
-- multiplayer the picker's hidden: other farms may have companies already,
-- and the setting is the admin's.
--
-- The name box is ready to type in as the dialog opens, and a click goes
-- back to it. Accept always creates: the button bar gets it before the
-- focused element, but not without a name: it says so and goes back to the
-- box. Up and down go between the box, the picker and the list.

TCCreateCompanyDialog = {}
local TCCreateCompanyDialog_mt = Class(TCCreateCompanyDialog, MessageDialog)

TCCreateCompanyDialog.NAME_MAX_LENGTH = 30
TCCreateCompanyDialog.GUIDE_MAX_LENGTH = 480
-- Text blocks in the XML (guideTitle<n>, guideText<n>).
TCCreateCompanyDialog.NUM_BLOCKS = 4

-- Each block is a help page's paragraph: { page, paragraph number }.
TCCreateCompanyDialog.SECTIONS = {
    { titleKey = "tc_help_cat_start", blocks = { { "company", 1 }, { "company", 3 }, { "company", 5 },
        { "company", 4 } } },
    { titleKey = "tc_help_menu_title", blocks = { { "menu", 2 }, { "menu", 3 }, { "menu", 4 }, { "menu", 5 } } },
    { titleKey = "tc_help_offers_title", blocks = { { "offers", 1 }, { "offers", 2 }, { "pricing", 2 },
        { "offers", 4 } } },
    { titleKey = "tc_help_allocating_title", blocks = { { "allocating", 3 }, { "allocating", 2 }, { "supplies", 2 },
        { "quality", 1 } } },
    { titleKey = "tc_help_hiring_title", blocks = { { "hiring", 2 }, { "hiring", 3 }, { "hiring", 4 },
        { "hours", 1 } } },
    { titleKey = "tc_header_finances", blocks = { { "invoices", 1 }, { "overheads", 1 }, { "overheads", 2 },
        { "overheads", 3 } } },
    { titleKey = "tc_help_reputation_title", blocks = { { "reputation", 1 }, { "reputation", 2 },
        { "reputation", 3 }, { "reputation", 4 } } },
}

function TCCreateCompanyDialog.register()
    local dialog = TCCreateCompanyDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCCreateCompanyDialog.xml", "TCCreateCompanyDialog", dialog)
    TCCreateCompanyDialog.INSTANCE = dialog
end

-- onCreated(target) runs once the request's been sent.
function TCCreateCompanyDialog.show(farmId, onCreated, target)
    local dialog = TCCreateCompanyDialog.INSTANCE
    if dialog == nil then
        return
    end
    dialog.farmId = farmId
    dialog.onCreated = onCreated
    dialog.onCreatedTarget = target
    g_gui:showDialog("TCCreateCompanyDialog")
end

function TCCreateCompanyDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCCreateCompanyDialog_mt)

    self.farmId = nil
    self.onCreated = nil
    self.onCreatedTarget = nil
    self.hasStylePicker = false
    self.sectionIndex = 1
    -- The name box starts editing on the first update, once the key that
    -- opened the dialog has been dealt with.
    self.isEditPending = false

    return self
end

-- A block's title and text keys. A page's first paragraph has no title of
-- its own, so it goes by the page's.
function TCCreateCompanyDialog.getBlockKeys(block)
    local page, number = block[1], block[2]
    local textKey = string.format("tc_help_%s_%d", page, number)
    if number == 1 then
        return string.format("tc_help_%s_title", page), textKey
    end
    return textKey .. "_title", textKey
end

function TCCreateCompanyDialog:onGuiSetupFinished()
    TCCreateCompanyDialog:superClass().onGuiSetupFinished(self)

    self.promptText = self:getDescendantById("promptText")
    self.nameInput = self:getDescendantById("nameInput")
    self.styleLabel = self:getDescendantById("styleLabel")
    self.styleOption = self:getDescendantById("styleOption")
    self.styleHint = self:getDescendantById("styleHint")
    self.sectionList = self:getDescendantById("sectionList")
    self.guideHeading = self:getDescendantById("guideHeading")
    self.guideTitles, self.guideTexts = {}, {}
    for i = 1, TCCreateCompanyDialog.NUM_BLOCKS do
        self.guideTitles[i] = self:getDescendantById("guideTitle" .. i)
        self.guideTexts[i] = self:getDescendantById("guideText" .. i)
    end
    self.sectionList:setDataSource(self)
    self.sectionList:setDelegate(self)
end

function TCCreateCompanyDialog:onOpen()
    TCCreateCompanyDialog:superClass().onOpen(self)

    local prompt = string.format(g_i18n:getText("tc_actions_createCompanyPrompt"),
        g_i18n:formatMoney(TheContractorCompany.getCreationCost(), 0, true, true))
    self.promptText:setText(prompt)
    self.nameInput.imeTitle = prompt
    self.nameInput:setText("")

    self.hasStylePicker = TCNameReroll.isSinglePlayer()
    self.styleLabel:setVisible(self.hasStylePicker)
    self.styleOption:setVisible(self.hasStylePicker)
    self.styleHint:setVisible(self.hasStylePicker)
    if self.hasStylePicker then
        self.styleOption:setTexts(TheContractorSettings.DEFINITIONS.nameStyle.getTexts())
        self.styleOption:setState(TheContractorSettings.getValueIndex("nameStyle",
            g_currentMission.TheContractor.Settings:get("nameStyle")))
    end

    self.sectionIndex = 1
    self.sectionList:reloadData()
    self.sectionList:setSelectedIndex(1)
    self:refreshGuide()

    self:linkFocus()
    FocusManager:setFocus(self.sectionList)
    self.isEditPending = true
end

function TCCreateCompanyDialog:linkFocus()
    local above = self.hasStylePicker and self.styleOption or self.nameInput
    if self.hasStylePicker then
        FocusManager:linkElements(self.nameInput, FocusManager.BOTTOM, self.styleOption)
        FocusManager:linkElements(self.styleOption, FocusManager.TOP, self.nameInput)
    end
    FocusManager:linkElements(above, FocusManager.BOTTOM, self.sectionList)
    FocusManager:linkElements(self.sectionList, FocusManager.TOP, above)
end

function TCCreateCompanyDialog:onClose()
    if self.nameInput.forcePressed then
        self.nameInput:abortIme()
        self.nameInput:setForcePressed(false)
    end
    self.isEditPending = false

    TCCreateCompanyDialog:superClass().onClose(self)

    self.onCreated = nil
    self.onCreatedTarget = nil
end

function TCCreateCompanyDialog:update(dt)
    TCCreateCompanyDialog:superClass().update(self, dt)

    if self.isEditPending then
        self.isEditPending = false
        if not self.nameInput.forcePressed then
            FocusManager:setFocus(self.nameInput)
            self.nameInput.blockTime = 0
            self.nameInput:onFocusActivate()
        end
    end
end

-- The guide ---------------------------------------------------------------------

function TCCreateCompanyDialog:refreshGuide()
    local section = TCCreateCompanyDialog.SECTIONS[self.sectionIndex]
    if section == nil then
        return
    end
    self.guideHeading:setText(g_i18n:getText(section.titleKey))
    for i = 1, TCCreateCompanyDialog.NUM_BLOCKS do
        local block = section.blocks[i]
        self.guideTitles[i]:setVisible(block ~= nil)
        self.guideTexts[i]:setVisible(block ~= nil)
        if block ~= nil then
            local titleKey, textKey = TCCreateCompanyDialog.getBlockKeys(block)
            self.guideTitles[i]:setText(g_i18n:getText(titleKey))
            self.guideTexts[i]:setText(g_i18n:getText(textKey))
        end
    end
end

function TCCreateCompanyDialog:getNumberOfItemsInSection(list, section)
    return #TCCreateCompanyDialog.SECTIONS
end

function TCCreateCompanyDialog:populateCellForItemInSection(list, section, index, cell)
    cell:getAttribute("title"):setText(g_i18n:getText(TCCreateCompanyDialog.SECTIONS[index].titleKey))
end

-- Side-effect free - SmoothList's reloadData re-fires it.
function TCCreateCompanyDialog:onListSelectionChanged(list, section, index)
    self.sectionIndex = index
    if self.guideHeading ~= nil then
        self:refreshGuide()
    end
end

-- The name and creating ------------------------------------------------------------

-- Enter in the name box: done typing, on to the rest.
function TCCreateCompanyDialog:onEnterPressed()
    FocusManager:setFocus(self.hasStylePicker and self.styleOption or self.sectionList)
end

function TCCreateCompanyDialog:onEscPressed()
end

-- Back to typing, once the message about a missing name is closed.
function TCCreateCompanyDialog:onNameNeededClosed()
    self.isEditPending = true
end

function TCCreateCompanyDialog:onClickOk()
    if not g_currentMission.TheContractor.Company:canCreateCompany(self.farmId) then
        InfoDialog.show(g_i18n:getText("tc_actions_cannotAfford"))
        return false
    end
    local name = TheContractorCompany.cleanName(self.nameInput:getText())
    if name == nil then
        InfoDialog.show(g_i18n:getText("tc_createCompany_nameNeeded"), self.onNameNeededClosed, self)
        return false
    end
    local nameStyle = nil
    if self.hasStylePicker then
        nameStyle = TheContractorSettings.DEFINITIONS.nameStyle.values[self.styleOption:getState()]
    end
    local event = TCCreateCompanyEvent.new(self.farmId, name, nameStyle)
    local onCreated, target = self.onCreated, self.onCreatedTarget
    self:close()
    g_client:getServerConnection():sendEvent(event)
    if onCreated ~= nil then
        onCreated(target)
    end
    return false
end

function TCCreateCompanyDialog:onClickBack()
    self:close()
    return false
end
