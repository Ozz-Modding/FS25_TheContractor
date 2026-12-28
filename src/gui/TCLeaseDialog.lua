-- Leasing a farmer's land (259), from the farmland's box on the map
-- (TCLeaseMapAction) or a farmer's offer of it (260): whose it is and how they see the farm, its fields and
-- price, and a MultiTextOption for the term with the rent and what it comes
-- to over the term. Sign lease asks the server, which checks it all again.

TCLeaseDialog = {}
local TCLeaseDialog_mt = Class(TCLeaseDialog, MessageDialog)

function TCLeaseDialog.register()
    local dialog = TCLeaseDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCLeaseDialog.xml", "TCLeaseDialog", dialog)
    TCLeaseDialog.INSTANCE = dialog
end

-- onSent runs once the request's gone.
function TCLeaseDialog.show(farmlandId, onSent)
    local dialog = TCLeaseDialog.INSTANCE
    if dialog == nil then
        return
    end
    dialog.farmlandId = farmlandId
    dialog.onSent = onSent
    g_gui:showDialog("TCLeaseDialog")
end

function TCLeaseDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCLeaseDialog_mt)
    self.farmlandId = nil
    self.onSent = nil
    self.termIndex = 1
    return self
end

function TCLeaseDialog:onGuiSetupFinished()
    TCLeaseDialog:superClass().onGuiSetupFinished(self)
    for _, id in ipairs({ "landlordText", "relationshipChip", "relationshipChipText", "fieldsText", "areaText",
        "priceText", "termOption", "rentText", "totalText" }) do
        self[id] = self:getDescendantById(id)
    end
end

function TCLeaseDialog.formatMoney(amount)
    return g_i18n:formatMoney(amount, 0, true, true)
end

-- The terms as a picker shows them.
function TCLeaseDialog.getTermTexts()
    local texts = {}
    for _, years in ipairs(TheContractorLandLeases.TERM_YEARS) do
        table.insert(texts, g_i18n:getText("tc_lease_years_" .. years))
    end
    return texts
end

function TCLeaseDialog:onOpen()
    TCLeaseDialog:superClass().onOpen(self)

    local tc = g_currentMission.TheContractor
    local landlord = tc.Farmers:getHolder(self.farmlandId)
    self.landlordText:setText(landlord ~= nil and landlord.name or "-")
    local text, tone = tc.Relationships:getChip(g_currentMission:getFarmId(), landlord ~= nil and landlord.id or nil)
    MenuContractor.setChip(self.relationshipChip, self.relationshipChipText, text, tone)
    local fieldsText, hectares = TheContractorLandLeases.getFieldsText(self.farmlandId)
    self.fieldsText:setText(fieldsText)
    self.areaText:setText(g_i18n:formatArea(hectares, 2))
    self.priceText:setText(TCLeaseDialog.formatMoney(TheContractorLandLeases.getPrice(self.farmlandId)))

    self.termOption:setTexts(TCLeaseDialog.getTermTexts())
    self.termIndex = 1
    self.termOption:setState(self.termIndex)
    self:refresh()
    FocusManager:setFocus(self.termOption)
end

function TCLeaseDialog:onClickTerm(state)
    self.termIndex = state
    self:refresh()
end

function TCLeaseDialog:refresh()
    local rent = TCEconomyScale.scale(g_currentMission.TheContractor.LandLeases:getMonthlyRent(
        g_currentMission:getFarmId(), self.farmlandId))
    local months = TheContractorLandLeases.TERM_YEARS[self.termIndex] * TheContractorLandLeases.MONTHS_IN_YEAR
    self.rentText:setText(string.format(g_i18n:getText("tc_staff_detailSalary"), TCLeaseDialog.formatMoney(rent)))
    self.totalText:setText(TCLeaseDialog.formatMoney(rent * months))
end

function TCLeaseDialog:onClickOk()
    local years = TheContractorLandLeases.TERM_YEARS[self.termIndex]
    self:close()
    TheContractorLandLeases.request(TheContractorLandLeases.ACTION.LEASE, self.farmlandId, years)
    if self.onSent ~= nil then
        self.onSent()
    end
    return false
end

function TCLeaseDialog:onClickBack()
    self:close()
    return false
end
