-- One of the farm's leases (259), from the farmland's box on the map or the
-- Finances tab: what it costs and when it ends, with Renew (once it's due,
-- when a picker for the new term shows), Buy and End lease on the button bar.
-- Behind with the rent (260) it can't be renewed, so Renew is Pay now.
-- Each asks Yes or No first, then the server, which checks it again.

TCManageLeaseDialog = {}
local TCManageLeaseDialog_mt = Class(TCManageLeaseDialog, MessageDialog)

function TCManageLeaseDialog.register()
    local dialog = TCManageLeaseDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCManageLeaseDialog.xml", "TCManageLeaseDialog", dialog)
    TCManageLeaseDialog.INSTANCE = dialog
end

-- onSent (optional) runs once a request's gone.
function TCManageLeaseDialog.show(farmlandId, onSent)
    local dialog = TCManageLeaseDialog.INSTANCE
    if dialog == nil or g_currentMission.TheContractor.LandLeases:getLease(farmlandId) == nil then
        return
    end
    dialog.farmlandId = farmlandId
    dialog.onSent = onSent
    g_gui:showDialog("TCManageLeaseDialog")
end

function TCManageLeaseDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCManageLeaseDialog_mt)
    self.farmlandId = nil
    self.onSent = nil
    self.termIndex = 1
    return self
end

function TCManageLeaseDialog:onGuiSetupFinished()
    TCManageLeaseDialog:superClass().onGuiSetupFinished(self)
    for _, id in ipairs({ "landlordText", "fieldsText", "rentText", "lastMonthText", "priceText", "owedText", "endFeeText",
        "renewalText", "renewTermRow", "termOption", "renewRentRow", "renewRentText", "renewButton" }) do
        self[id] = self:getDescendantById(id)
    end
end

function TCManageLeaseDialog:getLease()
    return g_currentMission.TheContractor.LandLeases:getLease(self.farmlandId)
end

-- Where a lease's renewal stands: the month it's renewed until, why the
-- landlord won't (260), or the first month it can be renewed in.
function TCManageLeaseDialog.getRenewalText(lease)
    if lease.nextEnd ~= nil then
        return string.format(g_i18n:getText("tc_lease_renewedUntil"), TCCalendar.formatPeriodIndex(lease.nextEnd - 1))
    end
    local problem = g_currentMission.TheContractor.LandLeases:getRenewProblem(lease)
    if problem == TheContractorLandLeases.PROBLEM.OWING then
        return g_i18n:getText("tc_lease_renewOwing")
    elseif problem == TheContractorLandLeases.PROBLEM.RELATIONSHIP then
        return g_i18n:getText("tc_lease_renewRefused")
    end
    return string.format(g_i18n:getText("tc_lease_renewFrom"),
        TCCalendar.formatPeriodIndex(TheContractorLandLeases.getRenewPeriod(lease)))
end

function TCManageLeaseDialog:onOpen()
    TCManageLeaseDialog:superClass().onOpen(self)
    local lease = self:getLease()
    if lease == nil then
        return
    end
    local leases = g_currentMission.TheContractor.LandLeases
    local landlord = leases:getLandlord(self.farmlandId)
    local perMonth = g_i18n:getText("tc_staff_detailSalary")
    self.landlordText:setText(landlord ~= nil and landlord.name or "-")
    self.fieldsText:setText((TheContractorLandLeases.getFieldsText(self.farmlandId)))
    self.rentText:setText(string.format(perMonth, TCLeaseDialog.formatMoney(TCEconomyScale.scale(lease.rent))))
    self.lastMonthText:setText(TCCalendar.formatPeriodIndex(lease.endPeriod - 1))
    self.priceText:setText(TCLeaseDialog.formatMoney(TheContractorLandLeases.getPrice(self.farmlandId)))
    self.owedText:setText(TCLeaseDialog.formatMoney(TheContractorLandLeases.getOwed(lease)))
    self.endFeeText:setText(TCLeaseDialog.formatMoney(TheContractorLandLeases.getEndFee(lease)))
    self.renewalText:setText(TCManageLeaseDialog.getRenewalText(lease))

    local canRenew = leases:getRenewProblem(lease) == nil
    self.renewTermRow:setVisible(canRenew)
    self.renewRentRow:setVisible(canRenew)
    local isOwing = lease.owed > 0
    self.renewButton:setText(g_i18n:getText(isOwing and "tc_lease_payButton" or "tc_lease_renewButton"))
    self.renewButton:setDisabled(not canRenew and not isOwing)
    self.termIndex = 1
    self.termOption:setTexts(TCLeaseDialog.getTermTexts())
    self.termOption:setState(self.termIndex)
    if canRenew then
        self.renewRentText:setText(string.format(perMonth, TCLeaseDialog.formatMoney(
            TCEconomyScale.scale(leases:getMonthlyRent(lease.farmId, self.farmlandId)))))
        FocusManager:setFocus(self.termOption)
    end
end

function TCManageLeaseDialog:onClickTerm(state)
    self.termIndex = state
end

function TCManageLeaseDialog:send(action, years)
    self:close()
    TheContractorLandLeases.request(action, self.farmlandId, years)
    if self.onSent ~= nil then
        self.onSent()
    end
end

-- Yes sends the request and closes the dialog.
function TCManageLeaseDialog:confirm(text, action, years)
    YesNoDialog.show(function(_, yes)
        if yes then
            self:send(action, years)
        end
    end, self, text)
end

function TCManageLeaseDialog:onClickOk()
    local lease = self:getLease()
    local leases = g_currentMission.TheContractor.LandLeases
    if lease ~= nil and lease.owed > 0 then
        self:send(TheContractorLandLeases.ACTION.PAY)
        return false
    end
    if lease == nil or leases:getRenewProblem(lease) ~= nil then
        return true
    end
    local years = TheContractorLandLeases.TERM_YEARS[self.termIndex]
    self:confirm(leases:getRenewConfirmText(lease, years), TheContractorLandLeases.ACTION.RENEW, years)
    return false
end

function TCManageLeaseDialog:onClickBuy()
    local lease = self:getLease()
    if lease ~= nil then
        self:confirm(string.format(g_i18n:getText("tc_lease_buyConfirm"),
            TCLeaseDialog.formatMoney(TheContractorLandLeases.getBuyCost(lease))),
            TheContractorLandLeases.ACTION.BUY)
    end
    return false
end

function TCManageLeaseDialog:onClickEnd()
    local lease = self:getLease()
    if lease ~= nil then
        self:confirm(string.format(g_i18n:getText("tc_lease_endConfirm"),
            TCLeaseDialog.formatMoney(TheContractorLandLeases.getEndFee(lease) +
            TheContractorLandLeases.getOwed(lease))), TheContractorLandLeases.ACTION.END)
    end
    return false
end

function TCManageLeaseDialog:onClickBack()
    self:close()
    return false
end
