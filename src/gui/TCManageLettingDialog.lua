-- Land the farm's let to a farmer (261), from the farmland's box on the map
-- or the Finances tab: who has it, what they pay and when it comes back, with
-- Renew (once it's due, for as long again) and End letting on the button bar.
-- Each asks Yes or No first, then the server, which checks it again.

TCManageLettingDialog = {}
local TCManageLettingDialog_mt = Class(TCManageLettingDialog, MessageDialog)

function TCManageLettingDialog.register()
    local dialog = TCManageLettingDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCManageLettingDialog.xml", "TCManageLettingDialog", dialog)
    TCManageLettingDialog.INSTANCE = dialog
end

-- onSent (optional) runs once a request's gone.
function TCManageLettingDialog.show(farmlandId, onSent)
    local dialog = TCManageLettingDialog.INSTANCE
    if dialog == nil or g_currentMission.TheContractor.LandLettings:getLetting(farmlandId) == nil then
        return
    end
    dialog.farmlandId = farmlandId
    dialog.onSent = onSent
    g_gui:showDialog("TCManageLettingDialog")
end

function TCManageLettingDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCManageLettingDialog_mt)
    self.farmlandId = nil
    self.onSent = nil
    return self
end

function TCManageLettingDialog:onGuiSetupFinished()
    TCManageLettingDialog:superClass().onGuiSetupFinished(self)
    for _, id in ipairs({ "tenantText", "fieldsText", "rentText", "lastMonthText", "endFeeText", "renewalText",
        "renewRentText", "precisionFarmingText", "renewButton", "endButton" }) do
        self[id] = self:getDescendantById(id)
    end
end

function TCManageLettingDialog:getLetting()
    return g_currentMission.TheContractor.LandLettings:getLetting(self.farmlandId)
end

-- Where its renewal stands: over and waiting for the land to be free, the
-- month it's renewed until, that the tenant won't, or the first month it can
-- be renewed in.
function TCManageLettingDialog.getRenewalText(letting)
    local lettings = g_currentMission.TheContractor.LandLettings
    if TheContractorLandLettings.isDue(letting) then
        return g_i18n:getText("tc_letting_returning")
    elseif letting.nextEnd ~= nil then
        return string.format(g_i18n:getText("tc_lease_renewedUntil"), TCCalendar.formatPeriodIndex(letting.nextEnd - 1))
    end
    local tenant = lettings:getTenant(letting.farmlandId)
    if tenant ~= nil and not TheContractorLandLeases.isWilling(letting.farmId, tenant.id) then
        return g_i18n:getText("tc_lease_renewRefused")
    end
    return string.format(g_i18n:getText("tc_lease_renewFrom"),
        TCCalendar.formatPeriodIndex(TheContractorLandLeases.getRenewPeriod(letting)))
end

function TCManageLettingDialog:onOpen()
    TCManageLettingDialog:superClass().onOpen(self)
    local letting = self:getLetting()
    if letting == nil then
        return
    end
    local L = TheContractorLandLettings
    local lettings = g_currentMission.TheContractor.LandLettings
    local tenant = lettings:getTenant(self.farmlandId)
    local perMonth = g_i18n:getText("tc_staff_detailSalary")
    self.tenantText:setText(tenant ~= nil and tenant.name or "-")
    self.fieldsText:setText((TheContractorLandLeases.getFieldsText(self.farmlandId)))
    self.rentText:setText(string.format(perMonth, TCLeaseDialog.formatMoney(TCEconomyScale.scale(letting.rent))))
    self.lastMonthText:setText(TCCalendar.formatPeriodIndex(L.getLastPeriod(letting)))
    self.endFeeText:setText(TCLeaseDialog.formatMoney(L.getEndFee(letting)))
    self.renewalText:setText(TCManageLettingDialog.getRenewalText(letting))
    self.precisionFarmingText:setVisible(L.hasPrecisionFarming())

    local canRenew = lettings:getRenewProblem(letting) == nil
    self.renewRentText:setText(canRenew and string.format(perMonth, TCLeaseDialog.formatMoney(
        TCEconomyScale.scale(L.getRent(self.farmlandId, letting.percent)))) or "-")
    self.renewButton:setDisabled(not canRenew)
    self.endButton:setDisabled(L.isDue(letting))
end

-- The request's gone: this closes, and whoever opened it hears.
function TCManageLettingDialog:onRequested()
    self:close()
    if self.onSent ~= nil then
        self.onSent()
    end
end

function TCManageLettingDialog:onClickOk()
    local letting = self:getLetting()
    local lettings = g_currentMission.TheContractor.LandLettings
    if letting == nil or lettings:getRenewProblem(letting) ~= nil then
        return true
    end
    lettings:askRenew(self.farmlandId, function()
        self:onRequested()
    end)
    return false
end

function TCManageLettingDialog:onClickEnd()
    local letting = self:getLetting()
    if letting == nil or TheContractorLandLettings.isDue(letting) then
        return true
    end
    YesNoDialog.show(function(_, yes)
        if yes then
            TheContractorLandLettings.request(TheContractorLandLettings.ACTION.END, self.farmlandId)
            self:onRequested()
        end
    end, self, string.format(g_i18n:getText("tc_letting_endConfirm"),
        TCLeaseDialog.formatMoney(TheContractorLandLettings.getEndFee(letting))))
    return false
end

function TCManageLettingDialog:onClickBack()
    self:close()
    return false
end
