-- The dialog that sets up a zone (086, 258) or a standing spot or seat
-- (120), opened from TCCustomizePrompt. One list of what it can take, ticked
-- or not. Gamepad-first: the button bar acts on the highlighted row. Toggle
-- ticks it, Clear unticks everything, Save sends the change, Back throws it
-- away. Same MessageDialog shape as TCDriverPickerDialog.
--
-- What it's setting up comes through an adapter (TCZoneSetup.ADAPTER,
-- TCStandingSpotActivatable's SPOT_ADAPTER): the texts, where the filter
-- lives, the rows and the event. One whose filter isn't categories and
-- machines gives its own getTickedKeys and newFilter too (see the defaults
-- below), and can give its own headingKey and emptyKey.
--
-- 258: an adapter with getRole is for something with a role. That's a block
-- of its own above the list: a list of one item (roleList), so it's
-- highlighted, clicked and left like any row. The first button acts on
-- whichever of the two is highlighted: on the role it goes on to the next
-- one, and the list is what that role can take. What's ticked is kept while
-- going round them, and only what's in the list is saved. Without a role the
-- block's hidden, and the list moves up into its place.
--
-- An adapter with parkNow gets the Park now button, which saves what's
-- ticked and then parks. canParkNow says which roles it's for.

TCParkingSlotDialog = {}
local TCParkingSlotDialog_mt = Class(TCParkingSlotDialog, MessageDialog)

TCParkingSlotDialog.KIND_TONE = {
    category = "info",
    vehicle = "neutral",
    staff = "neutral",
}

-- The space the role's block takes above the list, in pixels.
TCParkingSlotDialog.ROLE_HEIGHT = 104

-- What a row's chip says and its tone, by its status.
TCParkingSlotDialog.STATUS = {
    here = { key = "tc_parkingSlot_here", tone = "good" },
    fits = { key = "tc_zone_fits", tone = "info" },
    tooBig = { key = "tc_zone_tooBig", tone = "bad" },
}

local CHECKBOX_ON_COLOR = { 0.30, 0.62, 0.06, 1 }
local CHECKBOX_OFF_COLOR = { 0.22, 0.22, 0.23, 1 }

function TCParkingSlotDialog.register()
    local dialog = TCParkingSlotDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCParkingSlotDialog.xml", "TCParkingSlotDialog", dialog)
    TCParkingSlotDialog.INSTANCE = dialog
end

function TCParkingSlotDialog.show(slot, adapter)
    local dialog = TCParkingSlotDialog.INSTANCE
    if dialog == nil then
        return
    end
    dialog.slot = slot
    dialog.adapter = adapter
    dialog.farmId = slot:getOwnerFarmId()
    g_gui:showDialog("TCParkingSlotDialog")
end

function TCParkingSlotDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCParkingSlotDialog_mt)

    self.slot = nil
    self.adapter = nil
    self.farmId = nil
    -- The role picked, nil for something without one.
    self.role = nil
    -- Whether the role's highlighted, rather than the list.
    self.isOnRole = false
    -- { kind, key, title, isHere, chipKey }, see the adapters' getRows.
    self.rows = {}
    -- The draft: kind -> { key -> true }.
    self.ticked = {}
    self.isChanged = false
    self.selectedIndex = 1

    return self
end

function TCParkingSlotDialog:onGuiSetupFinished()
    TCParkingSlotDialog:superClass().onGuiSetupFinished(self)

    self.titleText = self:getDescendantById("dialogTitleElement")
    self.headingText = self:getDescendantById("headingText")
    self.hintText = self:getDescendantById("hintText")
    self.emptyText = self:getDescendantById("emptyText")
    self.roleList = self:getDescendantById("roleList")
    self.choiceBox = self:getDescendantById("choiceBox")
    self.choiceList = self:getDescendantById("choiceList")
    self.toggleButton = self:getDescendantById("toggleButton")
    self.saveButton = self:getDescendantById("saveButton")
    self.clearButton = self:getDescendantById("clearButton")
    self.parkButton = self:getDescendantById("parkButton")
    self.parkSeparator = self:getDescendantById("parkSeparator")
    self.buttonBox = self:getDescendantById("buttonBox")
    for _, list in ipairs({ self.roleList, self.choiceList }) do
        list:setDataSource(self)
        list:setDelegate(self)
    end
    self.frame = self:getDescendantById("dialogElement")
    self.fullHeight = self.frame.size[2]
end

function TCParkingSlotDialog:onOpen()
    TCParkingSlotDialog:superClass().onOpen(self)

    local filter = self.adapter.getFilter(self.slot)
    self.ticked = {}
    for kind, keys in pairs((self.adapter.getTickedKeys or TCParkingSlotDialog.getTickedKeys)(filter)) do
        self.ticked[kind] = {}
        for _, key in ipairs(keys) do
            self.ticked[kind][key] = true
        end
    end
    self.isChanged = false
    self.role = self.adapter.getRole ~= nil and self.adapter.getRole(self.slot) or nil
    if self.titleText ~= nil then
        self.titleText:setText(self.adapter.getTitle(self.slot))
    end
    self:layOut()
    self:buildRows()

    self.isOnRole = self.role ~= nil
    FocusManager:setFocus(self:getHighlightedList())
    self:reloadLists()
    self:refresh()
end

-- With the role's block, or closed up without it.
function TCParkingSlotDialog:layOut()
    local hasRole = self.role ~= nil
    local offset = hasRole and 0 or TCParkingSlotDialog.ROLE_HEIGHT * g_pixelSizeScaledY
    self.roleList:setVisible(hasRole)
    self.choiceBox:setPosition(nil, offset)
    self.frame:setSize(nil, self.fullHeight - offset)

    local hasParkNow = self.adapter.parkNow ~= nil
    self.parkButton:setVisible(hasParkNow)
    self.parkSeparator:setVisible(hasParkNow)
    self.buttonBox:invalidateLayout()
end

function TCParkingSlotDialog:getHighlightedList()
    return self.isOnRole and self.roleList or self.choiceList
end

-- Both lists again, the choices from the top.
function TCParkingSlotDialog:reloadLists()
    self.selectedIndex = 1
    self.roleList:reloadData()
    self.choiceList:reloadData()
    self.choiceList:setSelectedIndex(1)
end

function TCParkingSlotDialog:onClose()
    TCParkingSlotDialog:superClass().onClose(self)

    self.slot = nil
    self.rows = {}
end

-- The list for the role picked, and the texts that go with it.
function TCParkingSlotDialog:buildRows()
    local filter = self.adapter.getFilter(self.slot)
    if self.role ~= nil and self.role ~= self.adapter.getRole(self.slot) then
        filter = PlaceableTCParkingSlot.newFilter()
    end
    self.rows = self.adapter.getRows(self.slot, self.farmId, filter, self.role)
    self.hintText:setText(self.adapter.getHint(self.slot, self.role))
    self.emptyText:setText(g_i18n:getText(self.adapter.getEmptyKey ~= nil and self.adapter.getEmptyKey(self.role) or
        self.adapter.emptyKey))
    self.emptyText:setVisible(#self.rows == 0)
end

-- On to the next role there is, back to the first after the last.
function TCParkingSlotDialog:nextRole()
    local roles = self.adapter.getRoles(self.adapter.getRole(self.slot))
    local nextIndex = 1
    for index, role in ipairs(roles) do
        if role == self.role then
            nextIndex = index % #roles + 1
        end
    end
    self.role = roles[nextIndex]
    self:buildRows()
end

-- The default getTickedKeys: kind -> list of the filter's keys.
function TCParkingSlotDialog.getTickedKeys(filter)
    return { category = filter.categories, vehicle = filter.vehicleIds }
end

-- The default newFilter, from the draft (kind -> list of keys).
function TCParkingSlotDialog.newFilter(keys)
    return PlaceableTCParkingSlot.newFilter(keys.category, keys.vehicle)
end

function TCParkingSlotDialog:isTicked(row)
    local set = self.ticked[row.kind]
    return set ~= nil and set[row.key] == true
end

-- Whether any row that can be ticked is.
function TCParkingSlotDialog:hasTicked()
    for _, set in pairs(self.ticked) do
        if next(set) ~= nil then
            return true
        end
    end
    return false
end

-- The first button's text, for what's highlighted.
function TCParkingSlotDialog:getToggleKey()
    if self.isOnRole then
        return "tc_zone_changeRole"
    end
    local row = self.rows[self.selectedIndex]
    return row ~= nil and self:isTicked(row) and "tc_parkingSlot_untick" or "tc_parkingSlot_tick"
end

function TCParkingSlotDialog:getDraftFilter()
    local keys = {}
    for kind, set in pairs(self.ticked) do
        keys[kind] = {}
        if self.role == nil then
            for key in pairs(set) do
                table.insert(keys[kind], key)
            end
        end
    end
    if self.role ~= nil then
        for _, row in ipairs(self.rows) do
            if self:isTicked(row) then
                table.insert(keys[row.kind], row.key)
            end
        end
    end
    return (self.adapter.newFilter or TCParkingSlotDialog.newFilter)(keys)
end

function TCParkingSlotDialog:refresh()
    self.headingText:setText(string.format(g_i18n:getText(self.adapter.headingKey or "tc_parkingSlot_dialogHeading"),
        self.adapter.getSummary(self.slot, self:getDraftFilter(), self.role)))

    self:refreshToggle()
    self.saveButton:setDisabled(not self.isChanged)
    self.clearButton:setDisabled(not self:hasTicked())
    self.parkButton:setDisabled(not self:canParkNow())
end

function TCParkingSlotDialog:canParkNow()
    return self.adapter.parkNow ~= nil and self.adapter.canParkNow(self.role)
end

function TCParkingSlotDialog:refreshToggle()
    self.toggleButton:setDisabled(not self.isOnRole and self.rows[self.selectedIndex] == nil)
    self.toggleButton:setText(g_i18n:getText(self:getToggleKey()))
end

function TCParkingSlotDialog:getNumberOfItemsInSection(list, section)
    if list == self.roleList then
        return self.role ~= nil and 1 or 0
    end
    return #self.rows
end

-- The key's named only with a keyboard: the button bar shows a gamepad's.
function TCParkingSlotDialog:populateRole(cell)
    cell:getAttribute("title"):setText(string.format(g_i18n:getText("tc_zone_currentRole"),
        self.adapter.getRoleText(self.role)))
    cell:getAttribute("description"):setText(self.adapter.getRoleDescription(self.role))
    local keyText = cell:getAttribute("key")
    local key = g_inputBinding:getInputHelpMode() ~= GS_INPUT_HELP_MODE_GAMEPAD and
        g_inputDisplayManager:getKeyboardInputActionKey(InputAction.MENU_ACCEPT) or nil
    keyText:setVisible(key ~= nil)
    if key ~= nil then
        keyText:setText(string.format(g_i18n:getText("tc_zone_changeRoleKey"), key))
    end
end

function TCParkingSlotDialog:populateCellForItemInSection(list, section, index, cell)
    if list == self.roleList then
        if self.role ~= nil then
            self:populateRole(cell)
        end
        return
    end
    local row = self.rows[index]
    if row == nil then
        return
    end

    cell:getAttribute("checkBox").color = self:isTicked(row) and CHECKBOX_ON_COLOR or CHECKBOX_OFF_COLOR
    cell:getAttribute("name"):setText(row.title)

    local kindChip, kindChipText = cell:getAttribute("kindChip"), cell:getAttribute("kindChipText")
    kindChip.color = MenuContractor.CHIP_COLORS[TCParkingSlotDialog.KIND_TONE[row.kind]]
    kindChipText:setText(g_i18n:getText(row.chipKey or "tc_parkingSlot_kind_" .. row.kind))

    local hereChip, hereChipText = cell:getAttribute("hereChip"), cell:getAttribute("hereChipText")
    local status = row.isHere and "here" or nil
    if self.adapter.getRowStatus ~= nil then
        status = self.adapter.getRowStatus(row, self:getDraftFilter())
    end
    local chip = TCParkingSlotDialog.STATUS[status]
    hereChip:setVisible(chip ~= nil)
    hereChipText:setVisible(chip ~= nil)
    if chip ~= nil then
        hereChip.color = MenuContractor.CHIP_COLORS[chip.tone]
        hereChipText:setText(g_i18n:getText(chip.key))
    end
end

-- Side-effect free: SmoothList's reloadData fires it too, and it's how a list
-- says it's been highlighted. A button that's been clicked can have the
-- focus, so isOnRole only changes when one of the lists has it.
function TCParkingSlotDialog:onListSelectionChanged(list, section, index)
    if list == self.choiceList then
        self.selectedIndex = index
    end
    local focused = FocusManager:getFocusedElement()
    if focused == self.roleList or focused == self.choiceList then
        self.isOnRole = self.role ~= nil and focused == self.roleList
    end
    if self.toggleButton ~= nil and self.slot ~= nil then
        self:refreshToggle()
    end
end

-- The OK button, so accept on a gamepad: with the role highlighted, on to
-- the next one, else ticks or unticks the row.
function TCParkingSlotDialog:onClickOk()
    if self.isOnRole then
        self:nextRole()
        self.isChanged = true
        FocusManager:setFocus(self.roleList)
        self:reloadLists()
        self:refresh()
        return false
    end
    local row = self.rows[self.selectedIndex]
    if row == nil then
        return false
    end
    self.ticked[row.kind] = self.ticked[row.kind] or {}
    local set = self.ticked[row.kind]
    if set[row.key] then
        set[row.key] = nil
    else
        set[row.key] = true
    end
    self.isChanged = true
    FocusManager:setFocus(self.choiceList)
    self.choiceList:reloadData()
    self:refresh()
    return false
end

function TCParkingSlotDialog:onClickClear()
    self.ticked = {}
    self.isChanged = true
    FocusManager:setFocus(self:getHighlightedList())
    self.choiceList:reloadData()
    self:refresh()
end

function TCParkingSlotDialog:sendChanges()
    if self.isChanged and self.slot ~= nil then
        self.adapter.send(self.slot, self.farmId, self:getDraftFilter(), self.role)
    end
end

function TCParkingSlotDialog:onClickSave()
    self:sendChanges()
    self:close()
end

-- Saved first, so the server parks by what's on screen.
function TCParkingSlotDialog:onClickPark()
    if self.slot == nil or not self:canParkNow() then
        return
    end
    self:sendChanges()
    self.adapter.parkNow(self.slot, self.farmId)
    self:close()
end

function TCParkingSlotDialog:onClickBack()
    self:close()
    return false
end
