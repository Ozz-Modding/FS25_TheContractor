-- Advertising the farm's land to let (261), from the farmland's box on the
-- map (TCLeaseMapAction): its fields and area, pickers for the term and the
-- rent to ask (a percentage of the going rate), and what that comes to. Place
-- advert asks the server, which checks it all again.

TCLetDialog = {}
local TCLetDialog_mt = Class(TCLetDialog, MessageDialog)

-- The going rate, as the picker opens.
TCLetDialog.DEFAULT_PERCENT_INDEX = 2

function TCLetDialog.register()
    local dialog = TCLetDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCLetDialog.xml", "TCLetDialog", dialog)
    TCLetDialog.INSTANCE = dialog
end

-- onSent runs once the request's gone.
function TCLetDialog.show(farmlandId, onSent)
    local dialog = TCLetDialog.INSTANCE
    if dialog == nil then
        return
    end
    dialog.farmlandId = farmlandId
    dialog.onSent = onSent
    g_gui:showDialog("TCLetDialog")
end

function TCLetDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCLetDialog_mt)
    self.farmlandId = nil
    self.onSent = nil
    self.termIndex = 1
    self.percentIndex = TCLetDialog.DEFAULT_PERCENT_INDEX
    return self
end

function TCLetDialog:onGuiSetupFinished()
    TCLetDialog:superClass().onGuiSetupFinished(self)
    for _, id in ipairs({ "fieldsText", "areaText", "termOption", "percentOption", "rentText", "totalText",
        "precisionFarmingText" }) do
        self[id] = self:getDescendantById(id)
    end
end

function TCLetDialog:onOpen()
    TCLetDialog:superClass().onOpen(self)

    local fieldsText, hectares = TheContractorLandLeases.getFieldsText(self.farmlandId)
    self.fieldsText:setText(fieldsText)
    self.areaText:setText(g_i18n:formatArea(hectares, 2))
    self.precisionFarmingText:setVisible(TheContractorLandLettings.hasPrecisionFarming())

    self.termIndex = 1
    self.termOption:setTexts(TCLeaseDialog.getTermTexts())
    self.termOption:setState(self.termIndex)
    local percents = {}
    for _, percent in ipairs(TheContractorLandLettings.PERCENTS) do
        table.insert(percents, string.format("%d%%", percent))
    end
    self.percentIndex = TCLetDialog.DEFAULT_PERCENT_INDEX
    self.percentOption:setTexts(percents)
    self.percentOption:setState(self.percentIndex)
    self:refresh()
    FocusManager:setFocus(self.termOption)
end

function TCLetDialog:onClickTerm(state)
    self.termIndex = state
    self:refresh()
end

function TCLetDialog:onClickPercent(state)
    self.percentIndex = state
    self:refresh()
end

function TCLetDialog:refresh()
    local rent = TCEconomyScale.scale(TheContractorLandLettings.getRent(self.farmlandId,
        TheContractorLandLettings.PERCENTS[self.percentIndex]))
    local months = TheContractorLandLeases.TERM_YEARS[self.termIndex] * TheContractorLandLeases.MONTHS_IN_YEAR
    self.rentText:setText(string.format(g_i18n:getText("tc_staff_detailSalary"), TCLeaseDialog.formatMoney(rent)))
    self.totalText:setText(TCLeaseDialog.formatMoney(rent * months))
end

function TCLetDialog:onClickOk()
    self:close()
    TheContractorLandLettings.request(TheContractorLandLettings.ACTION.ADVERTISE, self.farmlandId, {
        years = TheContractorLandLeases.TERM_YEARS[self.termIndex],
        percent = TheContractorLandLettings.PERCENTS[self.percentIndex],
    })
    if self.onSent ~= nil then
        self.onSent()
    end
    return false
end

function TCLetDialog:onClickBack()
    self:close()
    return false
end
