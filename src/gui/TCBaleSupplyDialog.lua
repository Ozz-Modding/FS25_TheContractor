-- Supply agreement dialog (236): opened by Agree on a farmer's offer of a
-- bale supply agreement (or a renewal) in the Inbox, through the message
-- kind's onClientAction. One MultiTextOption, the bales a delivery
-- (TheContractorBaleSupply.getCountChoices, the farmer's ask picked first),
-- with live lines for what they asked and what each delivery pays at the
-- rate they've set: the player chooses how many, never the price. Agree
-- sends TCBaleSupplyEvent.newAgree, and the server checks it again. The
-- shape is TCBaleAdvertDialog's (233).

TCBaleSupplyDialog = {}
local TCBaleSupplyDialog_mt = Class(TCBaleSupplyDialog, MessageDialog)

function TCBaleSupplyDialog.register()
    local dialog = TCBaleSupplyDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCBaleSupplyDialog.xml", "TCBaleSupplyDialog", dialog)
    TCBaleSupplyDialog.INSTANCE = dialog
end

-- message: the offer's inbox message.
function TCBaleSupplyDialog.show(message)
    local dialog = TCBaleSupplyDialog.INSTANCE
    if dialog == nil or message == nil then
        return
    end
    dialog.message = message
    g_gui:showDialog("TCBaleSupplyDialog")
end

function TCBaleSupplyDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCBaleSupplyDialog_mt)
    self.message = nil
    self.counts = {}
    self.countIndex = 1
    return self
end

function TCBaleSupplyDialog:onGuiSetupFinished()
    TCBaleSupplyDialog:superClass().onGuiSetupFinished(self)
    self.countOption = self:getDescendantById("countOption")
    self.askText = self:getDescendantById("askText")
    self.payText = self:getDescendantById("payText")
    self.noteText = self:getDescendantById("noteText")
    self.agreeButton = self:getDescendantById("agreeButton")
end

-- The index of the farmer's ask among the choices (or the nearest under it).
function TCBaleSupplyDialog.getAskIndex(counts, asked)
    local index = 1
    for i, count in ipairs(counts) do
        if count <= (asked or 0) then
            index = i
        end
    end
    return index
end

function TCBaleSupplyDialog:onOpen()
    TCBaleSupplyDialog:superClass().onOpen(self)
    local payload = self.message.payload
    self.counts = TheContractorBaleSupply.getCountChoices(payload.fillTypeName, payload.baleCount)
    local texts = {}
    for _, count in ipairs(self.counts) do
        table.insert(texts, string.format(g_i18n:getText("tc_baleAdvert_bales"), count))
    end
    self.countOption:setTexts(texts)
    self.countIndex = TCBaleSupplyDialog.getAskIndex(self.counts, payload.baleCount)
    self.countOption:setState(self.countIndex)
    self:refresh()
    FocusManager:setFocus(self.countOption)
end

function TCBaleSupplyDialog:onClickCount(state)
    self.countIndex = state
    self:refresh()
end

function TCBaleSupplyDialog:refresh()
    local payload = self.message.payload
    local args = TheContractorBaleSupply.getMessageArgs(self.message)
    -- args: fill type, bale count, when, term, price, the farmer's name.
    self.askText:setText(string.format(g_i18n:getText("tc_baleSupply_dialog_ask"), args[6], payload.baleCount or 0,
        args[1], args[3], args[4]))
    local baleCount = self.counts[self.countIndex]
    local price = TCEconomyScale.scale(TheContractorBaleSupply.getBaseDeliveryPrice(baleCount, payload.baleSize,
        payload.pricePerLiter))
    self.payText:setText(string.format(g_i18n:getText("tc_baleSupply_dialog_pays"),
        g_i18n:formatMoney(price, 0, true, true), g_i18n:formatVolume((baleCount or 0) * (payload.baleSize or 0), 0)))
    self.noteText:setText(string.format(g_i18n:getText("tc_baleSupply_dialog_note"), args[6]))
    self.agreeButton:setDisabled(baleCount == nil)
end

function TCBaleSupplyDialog:onClickOk()
    local baleCount = self.counts[self.countIndex]
    if baleCount == nil then
        return true
    end
    g_client:getServerConnection():sendEvent(TCBaleSupplyEvent.newAgree(self.message.farmId, self.message.id,
        baleCount))
    self:close()
    return false
end

function TCBaleSupplyDialog:onClickBack()
    self:close()
    return false
end
