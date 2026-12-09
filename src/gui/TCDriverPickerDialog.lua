-- Staff driver picker (037): opened instead of an AutoDrive/Courseplay/Follow Me
-- start while the farm has a company and the vehicle has no driver yet
-- (TheContractorDrivers:gateClientStart). Lists the farm's idle workers;
-- Assign and Back sit in the dialog's button bar and act on the
-- highlighted row, so it's up/down plus accept on a gamepad. Assign sends
-- TCAssignDriverEvent, then runs the start that was held back. Same
-- MessageDialog shape as TCAdvertisingDialog.
--
-- 206: when the player starting it is in the vehicle, "Myself" is the first
-- row: the AI drives with them in the cab. It's offered even with no staff
-- free.

TCDriverPickerDialog = {}
local TCDriverPickerDialog_mt = Class(TCDriverPickerDialog, MessageDialog)

function TCDriverPickerDialog.register()
    local dialog = TCDriverPickerDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCDriverPickerDialog.xml", "TCDriverPickerDialog", dialog)
    TCDriverPickerDialog.INSTANCE = dialog
end

-- The picker's rows: "Myself" first if the local player's in the vehicle
-- (206), then the available workers by name.
function TCDriverPickerDialog.getRows(vehicle, workers)
    local rows = {}
    if TheContractorDrivers.isLocalPlayerIn(vehicle) then
        table.insert(rows, { isSelf = true })
    end
    local sorted = {}
    for _, worker in ipairs(workers) do
        table.insert(sorted, worker)
    end
    table.sort(sorted, function(a, b)
        return a.name < b.name
    end)
    for _, worker in ipairs(sorted) do
        table.insert(rows, { worker = worker })
    end
    return rows
end

-- vehicle is the root vehicle; onPicked() runs the held-back start once the
-- assign request is on its way. With no idle staff, and no "Myself", it's
-- refused outright.
function TCDriverPickerDialog.show(vehicle, onPicked)
    local dialog = TCDriverPickerDialog.INSTANCE
    if dialog == nil then
        return
    end

    local farmId = vehicle:getOwnerFarmId()
    -- 097: not anyone who's gone home.
    local staff = g_currentMission.TheContractor.Staff
    local rows = TCDriverPickerDialog.getRows(vehicle, staff:getAvailableWorkers(farmId))
    if #rows == 0 then
        local idle = staff:getIdleWorkers(farmId)
        local backFirst = TheContractorBreaks.getFirstBack(idle, TheContractorWorkingHours.getNow())
        if backFirst ~= nil then
            -- 131: a break can't be cut short, so say when the first is back.
            InfoDialog.show(string.format(g_i18n:getText("tc_hours_driversAllOnBreak"), backFirst.name,
                TheContractorWorkingHours.formatTime(backFirst.breakUntil)))
        else
            InfoDialog.show(g_i18n:getText(#idle > 0 and "tc_hours_driversAllHome" or "tc_drivers_noIdleStaff"))
        end
        return
    end

    dialog.vehicle = vehicle
    dialog.farmId = farmId
    dialog.rows = rows
    dialog.onPicked = onPicked
    g_gui:showDialog("TCDriverPickerDialog")
end

function TCDriverPickerDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCDriverPickerDialog_mt)

    self.vehicle = nil
    self.farmId = nil
    self.rows = {}
    self.onPicked = nil
    self.selectedIndex = 1

    return self
end

function TCDriverPickerDialog:onGuiSetupFinished()
    TCDriverPickerDialog:superClass().onGuiSetupFinished(self)

    self.headingText = self:getDescendantById("headingText")
    self.workerList = self:getDescendantById("workerList")
    self.workerList:setDataSource(self)
    self.workerList:setDelegate(self)
end

function TCDriverPickerDialog:onOpen()
    TCDriverPickerDialog:superClass().onOpen(self)

    local tier = TheContractorDrivers.getVehicleTier(self.vehicle)
    local tierText = tier ~= nil and g_i18n:getText("tc_drivers_picker_tier_" .. tier) or
        g_i18n:getText("tc_drivers_picker_tier_none")
    -- 044: and the kind of work it does, if any - shown against each worker.
    self.operationSkill = TheContractorDrivers.getVehicleOperationSkill(self.vehicle)
    if self.operationSkill ~= nil then
        tierText = string.format("%s, %s", tierText, g_i18n:getText("tc_skill_" .. self.operationSkill))
    end
    self.headingText:setText(string.format(g_i18n:getText("tc_drivers_picker_heading"), self.vehicle:getFullName(),
        tierText))

    self.selectedIndex = 1
    self.workerList:reloadData()
    self.workerList:setSelectedIndex(1)

    FocusManager:setFocus(self.workerList)
end

function TCDriverPickerDialog:onClose()
    TCDriverPickerDialog:superClass().onClose(self)

    self.vehicle = nil
    self.rows = {}
    self.onPicked = nil
end

function TCDriverPickerDialog:getNumberOfItemsInSection(list, section)
    return #self.rows
end

function TCDriverPickerDialog:populateCellForItemInSection(list, section, index, cell)
    local row = self.rows[index]
    if row == nil then
        return
    end
    if row.isSelf then
        cell:getAttribute("name"):setText(g_i18n:getText("tc_drivers_picker_myself"))
        cell:getAttribute("workSpeed"):setText("-")
        cell:getAttribute("tier"):setText("-")
        return
    end

    local worker = row.worker

    cell:getAttribute("name"):setText(worker.name)
    cell:getAttribute("workSpeed"):setText(tostring(worker.workSpeed))
    local text = MenuContractor.formatTierListCell(worker.tierCapability)
    if self.operationSkill ~= nil then
        text = string.format("%s  %s", text,
            MenuContractor.formatSkill(self.operationSkill, worker:getSkill(self.operationSkill)))
    end
    cell:getAttribute("tier"):setText(text)
end

-- Side-effect free - SmoothList's reloadData re-fires it.
function TCDriverPickerDialog:onListSelectionChanged(list, section, index)
    self.selectedIndex = index
end

function TCDriverPickerDialog:onClickOk()
    local row = self.rows[self.selectedIndex]
    if row == nil or self.vehicle == nil then
        return true
    end

    local vehicleId = TheContractorDrivers.getVehicleKey(self.vehicle)
    local onPicked = self.onPicked

    if row.isSelf then
        g_client:getServerConnection():sendEvent(TCAssignDriverEvent.new(self.farmId, nil, vehicleId, true))
    else
        g_client:getServerConnection():sendEvent(TCAssignDriverEvent.new(self.farmId, row.worker.id, vehicleId))
    end

    self:close()
    if onPicked ~= nil then
        onPicked()
    end
    return false
end

function TCDriverPickerDialog:onClickBack()
    self:close()
    return false
end
