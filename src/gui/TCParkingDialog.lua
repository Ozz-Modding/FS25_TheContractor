-- Which of the farm's machines Park all and Park now take (267), opened
-- from the Logbook's Parking button. Every machine the Logbook lists, by
-- name, with an Auto park chip: Yes unless it's been marked never to be
-- parked (TheContractorParking:isNeverPark). Accept turns the highlighted
-- one on or off there and then (TCNeverParkEvent), and Park all parks the
-- lot after a yes (159).
--
-- The chips are always the server's answer: the list's redrawn as our events
-- land (TC_DATA_UPDATED), keeping the highlighted machine.

TCParkingDialog = {}
local TCParkingDialog_mt = Class(TCParkingDialog, MessageDialog)

function TCParkingDialog.register()
    local dialog = TCParkingDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCParkingDialog.xml", "TCParkingDialog", dialog)
    TCParkingDialog.INSTANCE = dialog
end

-- vehicleId: the machine highlighted to start with, if it's listed.
function TCParkingDialog.show(vehicleId)
    local dialog = TCParkingDialog.INSTANCE
    if dialog == nil then
        return
    end
    dialog.selectedVehicleId = vehicleId
    g_gui:showDialog("TCParkingDialog")
end

function TCParkingDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCParkingDialog_mt)
    self.farmId = nil
    -- { id, name, isAutoPark }, see getRows.
    self.rows = {}
    self.selectedVehicleId = nil
    self.isDirty = false
    return self
end

function TCParkingDialog:onGuiSetupFinished()
    TCParkingDialog:superClass().onGuiSetupFinished(self)
    for _, id in ipairs({ "machineList", "toggleButton", "parkAllButton" }) do
        self[id] = self:getDescendantById(id)
    end
    self.machineList:setDataSource(self)
    self.machineList:setDelegate(self)
end

function TCParkingDialog:onOpen()
    TCParkingDialog:superClass().onOpen(self)
    self.farmId = g_currentMission:getFarmId()
    self.isDirty = false
    g_messageCenter:subscribe(MessageType.TC_DATA_UPDATED, self.onDataUpdated, self)
    FocusManager:setFocus(self.machineList)
    self:reload()
end

function TCParkingDialog:onClose()
    TCParkingDialog:superClass().onClose(self)
    g_messageCenter:unsubscribe(MessageType.TC_DATA_UPDATED, self)
    self.rows = {}
end

function TCParkingDialog:onDataUpdated()
    self.isDirty = true
end

-- On the next frame, not in the middle of an event's readStream.
function TCParkingDialog:update(dt)
    TCParkingDialog:superClass().update(self, dt)
    if self.isDirty then
        self.isDirty = false
        self:reload()
    end
end

function TCParkingDialog.getRows(farmId)
    local parking = g_currentMission.TheContractor.Parking
    local rows = {}
    for _, vehicle in ipairs(g_currentMission.vehicleSystem.vehicles) do
        if TheContractorLogbook.isListedVehicle(vehicle, farmId) then
            local vehicleId = NetworkUtil.getObjectId(vehicle)
            table.insert(rows, { id = vehicleId, name = vehicle:getFullName(),
                isAutoPark = not parking:isNeverPark(farmId, vehicleId) })
        end
    end
    table.sort(rows, function(a, b)
        if a.name ~= b.name then
            return a.name < b.name
        end
        return a.id < b.id
    end)
    return rows
end

function TCParkingDialog:reload()
    -- reloadData raises the selection callback with the old index.
    local wantedId = self.selectedVehicleId
    self.rows = TCParkingDialog.getRows(self.farmId)
    self.machineList:reloadData()

    local index = 1
    for i, row in ipairs(self.rows) do
        if row.id == wantedId then
            index = i
        end
    end
    self.selectedVehicleId = self.rows[index] ~= nil and self.rows[index].id or nil
    if self.selectedVehicleId ~= nil then
        self.machineList:setSelectedIndex(index)
    end
    self:refreshToggle()
end

function TCParkingDialog:getSelectedRow()
    for _, row in ipairs(self.rows) do
        if row.id == self.selectedVehicleId then
            return row
        end
    end
    return nil
end

function TCParkingDialog:refreshToggle()
    local row = self:getSelectedRow()
    self.toggleButton:setDisabled(row == nil)
    self.toggleButton:setText(g_i18n:getText((row == nil or row.isAutoPark) and "tc_parking_autoParkOff" or
        "tc_parking_autoParkOn"))
end

function TCParkingDialog:getNumberOfItemsInSection(list, section)
    return #self.rows
end

function TCParkingDialog:populateCellForItemInSection(list, section, index, cell)
    local row = self.rows[index]
    if row == nil then
        return
    end
    cell:getAttribute("name"):setText(row.name)
    cell:getAttribute("chip").color = MenuContractor.CHIP_COLORS[row.isAutoPark and "good" or "bad"]
    cell:getAttribute("chipText"):setText(g_i18n:getText(row.isAutoPark and "tc_logbook_yes" or "tc_logbook_no"))
end

function TCParkingDialog:onListSelectionChanged(list, section, index)
    local row = self.rows[index]
    if row ~= nil then
        self.selectedVehicleId = row.id
        self:refreshToggle()
    end
end

-- The OK button, so accept on a gamepad.
function TCParkingDialog:onClickOk()
    local row = self:getSelectedRow()
    if row ~= nil then
        g_client:getServerConnection():sendEvent(TCNeverParkEvent.new(self.farmId, row.id, row.isAutoPark))
    end
    FocusManager:setFocus(self.machineList)
    return false
end

-- 159: after a yes, the server parks them one by one and says how it went.
function TCParkingDialog:onClickParkAll()
    YesNoDialog.show(function(_, yes)
        if yes then
            g_client:getServerConnection():sendEvent(TCParkAllEvent.new(self.farmId))
            self:close()
        end
    end, self, g_i18n:getText("tc_parking_parkAllConfirm"))
end

function TCParkingDialog:onClickBack()
    self:close()
    return false
end
