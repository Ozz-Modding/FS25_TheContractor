-- Bale advert dialog (233): from the Supplies tab's Bales view, for the
-- highlighted fill type. Two MultiTextOptions (how many bales, up to what
-- the farm holds, and how many months) with live lines for what it holds,
-- the fee, how long it runs and what it replaces, and Place advert, off
-- while it can't be placed. The shape is TCAdvertisingDialog's (027): a
-- MessageDialog loaded once, opened through show(). The server checks it
-- all again (TCBaleAdvertEvent).

TCBaleAdvertDialog = {}
local TCBaleAdvertDialog_mt = Class(TCBaleAdvertDialog, MessageDialog)

function TCBaleAdvertDialog.register()
    local dialog = TCBaleAdvertDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCBaleAdvertDialog.xml", "TCBaleAdvertDialog", dialog)
    TCBaleAdvertDialog.INSTANCE = dialog
end

-- callback(target) runs once the request is sent.
function TCBaleAdvertDialog.show(farmId, fillTypeName, callback, target)
    local dialog = TCBaleAdvertDialog.INSTANCE
    if dialog == nil then
        return
    end
    dialog.farmId = farmId
    dialog.fillTypeName = fillTypeName
    dialog.callback = callback
    dialog.callbackTarget = target
    g_gui:showDialog("TCBaleAdvertDialog")
end

function TCBaleAdvertDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCBaleAdvertDialog_mt)
    self.farmId = nil
    self.fillTypeName = nil
    self.callback = nil
    self.callbackTarget = nil
    self.counts = {}
    self.countIndex = 1
    self.durationIndex = 1
    self.held = 0
    return self
end

function TCBaleAdvertDialog:onGuiSetupFinished()
    TCBaleAdvertDialog:superClass().onGuiSetupFinished(self)
    self.countOption = self:getDescendantById("countOption")
    self.durationOption = self:getDescendantById("durationOption")
    self.heldText = self:getDescendantById("heldText")
    self.costText = self:getDescendantById("costText")
    self.statusText = self:getDescendantById("statusText")
    self.placeButton = self:getDescendantById("placeButton")
end

function TCBaleAdvertDialog:getFillText()
    return g_i18n:getText("tc_yardBales_fill_" .. tostring(self.fillTypeName))
end

function TCBaleAdvertDialog:onOpen()
    TCBaleAdvertDialog:superClass().onOpen(self)

    local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(self.fillTypeName)
    local holdings = TheContractorYardBales.getHoldings(self.farmId)
    self.held = fillTypeIndex ~= nil and TheContractorBaleAdverts.getHeldCount(holdings, fillTypeIndex) or 0
    self.counts = TheContractorBaleAdverts.getCountChoices(self.held)

    -- Start at what's advertised now, or about half of what's held.
    local advert = g_currentMission.TheContractor.BaleAdverts:getAdvert(self.farmId, self.fillTypeName)
    local wanted = advert ~= nil and advert.baleCount or math.floor(self.held / 2)
    local countTexts = {}
    self.countIndex = 1
    for i, count in ipairs(self.counts) do
        table.insert(countTexts, string.format(g_i18n:getText("tc_baleAdvert_bales"), count))
        if count <= wanted then
            self.countIndex = i
        end
    end
    if #countTexts == 0 then
        table.insert(countTexts, string.format(g_i18n:getText("tc_baleAdvert_bales"), self.held))
    end
    self.countOption:setTexts(countTexts)
    self.countOption:setState(self.countIndex)

    self.durationIndex = 1
    local durationTexts = {}
    for _, durationPeriods in ipairs(TheContractorBaleAdverts.DURATION_PERIODS) do
        table.insert(durationTexts, TCAdvertisingDialog.formatDuration(durationPeriods))
    end
    self.durationOption:setTexts(durationTexts)
    self.durationOption:setState(self.durationIndex)

    self:refresh()
    FocusManager:setFocus(self.countOption)
end

function TCBaleAdvertDialog:getSelection()
    return self.counts[self.countIndex], TheContractorBaleAdverts.DURATION_PERIODS[self.durationIndex]
end

function TCBaleAdvertDialog:onClickCount(state)
    self.countIndex = state
    self:refresh()
end

function TCBaleAdvertDialog:onClickDuration(state)
    self.durationIndex = state
    self:refresh()
end

function TCBaleAdvertDialog:refresh()
    local adverts = g_currentMission.TheContractor.BaleAdverts
    local baleCount, durationPeriods = self:getSelection()
    local fee = TheContractorBaleAdverts.getFee(durationPeriods)

    self.heldText:setText(string.format(g_i18n:getText("tc_baleAdvert_dialog_held"), self.held, self:getFillText()))
    self.costText:setText(string.format(g_i18n:getText("tc_advertising_dialog_cost"),
        g_i18n:formatMoney(TheContractorBaleAdverts.getFee(1), 0, true, true), g_i18n:formatMoney(fee, 0, true, true)))

    local ok, problem = adverts:canPlace(self.farmId, self.fillTypeName, baleCount, durationPeriods)
    local status
    if baleCount == nil or problem == TheContractorBaleAdverts.PROBLEM.NOT_HELD or
            problem == TheContractorBaleAdverts.PROBLEM.COUNT then
        status = string.format(g_i18n:getText("tc_baleAdvert_dialog_tooFew"), TheContractorBaleAdverts.MIN_BALES,
            self:getFillText())
    elseif problem == TheContractorBaleAdverts.PROBLEM.FUNDS then
        status = g_i18n:getText("tc_advertising_dialog_cannotAfford")
    else
        status = TCAdvertisingDialog.formatRunsFor(durationPeriods)
        local advert = adverts:getAdvert(self.farmId, self.fillTypeName)
        if advert ~= nil then
            status = status .. " " .. string.format(g_i18n:getText("tc_baleAdvert_dialog_replaces"), advert.baleCount)
        else
            status = status .. " " .. g_i18n:getText("tc_baleAdvert_dialog_how")
        end
    end
    self.statusText:setText(status)
    self.placeButton:setDisabled(not ok)
end

function TCBaleAdvertDialog:onClickOk()
    local baleCount, durationPeriods = self:getSelection()
    local adverts = g_currentMission.TheContractor.BaleAdverts
    if not adverts:canPlace(self.farmId, self.fillTypeName, baleCount, durationPeriods) then
        return true
    end
    g_client:getServerConnection():sendEvent(TCBaleAdvertEvent.new(self.farmId, self.fillTypeName, baleCount,
        durationPeriods))
    self:close()
    if self.callback ~= nil then
        self.callback(self.callbackTarget)
    end
    return false
end

function TCBaleAdvertDialog:onClickBack()
    self:close()
    return false
end
