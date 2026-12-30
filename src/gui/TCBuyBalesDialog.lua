-- Buy bales dialog (279): from the Supplies tab's Bales view, for the
-- highlighted farmer's bales. One MultiTextOption, how many (one up to as
-- many as can be put out at once, all picked first), with live lines for what they cost, what the
-- shop's would, and how they're collected (whether the farmer's telehandler
-- will be there, or that they'll be at a field's edge) or why they can't be
-- bought. Buy sends TCBaleSalesEvent, and
-- the server checks it all again, and whether the yard has room. The shape is
-- TCBaleAdvertDialog's (233).

TCBuyBalesDialog = {}
local TCBuyBalesDialog_mt = Class(TCBuyBalesDialog, MessageDialog)

function TCBuyBalesDialog.register()
    local dialog = TCBuyBalesDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCBuyBalesDialog.xml", "TCBuyBalesDialog", dialog)
    TCBuyBalesDialog.INSTANCE = dialog
end

function TCBuyBalesDialog.show(farmId, lotId)
    local dialog = TCBuyBalesDialog.INSTANCE
    if dialog == nil or g_currentMission.TheContractor.BaleSales:getLot(lotId) == nil then
        return
    end
    dialog.farmId = farmId
    dialog.lotId = lotId
    g_gui:showDialog("TCBuyBalesDialog")
end

function TCBuyBalesDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCBuyBalesDialog_mt)
    self.farmId = nil
    self.lotId = nil
    self.baleCount = 1
    return self
end

function TCBuyBalesDialog:onGuiSetupFinished()
    TCBuyBalesDialog:superClass().onGuiSetupFinished(self)
    self.lotText = self:getDescendantById("lotText")
    self.countOption = self:getDescendantById("countOption")
    self.costText = self:getDescendantById("costText")
    self.shopText = self:getDescendantById("shopText")
    self.statusText = self:getDescendantById("statusText")
    self.buyButton = self:getDescendantById("buyButton")
end

function TCBuyBalesDialog:onOpen()
    TCBuyBalesDialog:superClass().onOpen(self)
    local tc = g_currentMission.TheContractor
    local lot = tc.BaleSales:getLot(self.lotId)
    local texts = {}
    for count = 1, lot ~= nil and TheContractorBaleSales.getMaxPurchase(lot) or 1 do
        table.insert(texts, string.format(g_i18n:getText("tc_baleAdvert_bales"), count))
    end
    self.baleCount = #texts
    self.countOption:setTexts(texts)
    self.countOption:setState(self.baleCount)
    if lot ~= nil then
        local person = tc.Farmers:getPerson(lot.farmerId)
        self.lotText:setText(string.format(g_i18n:getText("tc_baleSales_dialog_lot"),
            person ~= nil and person.name or g_i18n:getText("tc_inbox_customerUnknown"), lot.baleCount,
            g_i18n:getText("tc_yardBales_fill_" .. lot.fillTypeName), g_i18n:formatVolume(lot.baleSize, 0)))
    end
    self:refresh()
    FocusManager:setFocus(self.countOption)
end

function TCBuyBalesDialog:onClickCount(state)
    self.baleCount = state
    self:refresh()
end

function TCBuyBalesDialog:refresh()
    local sales = g_currentMission.TheContractor.BaleSales
    local lot = sales:getLot(self.lotId)
    local problem = sales:getBuyProblem(self.farmId, self.lotId, self.baleCount)
    self.buyButton:setDisabled(problem ~= nil)
    if lot ~= nil then
        local perBale = sales:getPricePerBale(self.farmId, lot) or 0
        local shopPerBale = TheContractorBaleSales.getShopPricePerBale(lot) or 0
        self.costText:setText(string.format(g_i18n:getText("tc_baleSales_dialog_cost"),
            g_i18n:formatMoney(perBale * self.baleCount, 0, true, true), g_i18n:formatMoney(perBale, 0, true, true)))
        self.shopText:setText(string.format(g_i18n:getText("tc_baleSales_dialog_shop"),
            g_i18n:formatMoney(shopPerBale * self.baleCount, 0, true, true)))
    end
    if problem ~= nil then
        self.statusText:setText(g_i18n:getText("tc_baleSales_problem_" .. problem))
        return
    end
    local kitKey = TheContractorBaleSales.isKitFree(lot) and "tc_baleSales_dialog_kit" or "tc_baleSales_dialog_noKit"
    if TheContractorBaleSales.isFieldLot(lot) then
        kitKey = "tc_baleSales_dialog_field"
    end
    self.statusText:setText(string.format(g_i18n:getText("tc_baleSales_dialog_collect"),
        TCCalendar.formatDay(TheContractorBaleSales.getDeadlineDay())) .. " " .. g_i18n:getText(kitKey))
end

function TCBuyBalesDialog:onClickOk()
    if g_currentMission.TheContractor.BaleSales:getBuyProblem(self.farmId, self.lotId, self.baleCount) ~= nil then
        self:refresh()
        return true
    end
    -- Closed first: on the host the answer's here before sendEvent returns.
    self:close()
    g_client:getServerConnection():sendEvent(TCBaleSalesEvent.newRequest(self.lotId, self.baleCount))
    return false
end

function TCBuyBalesDialog:onClickBack()
    self:close()
    return false
end
