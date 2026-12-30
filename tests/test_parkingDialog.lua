-- The Parking dialog (267): the farm's machines with auto park on or off,
-- turned on and off by the server's answer, and Park all behind a yes.

local function element()
    return { setText = function() end, setDisabled = function(self, disabled) self.disabled = disabled end,
        reloadData = function() end, setSelectedIndex = function(self, index) self.index = index end }
end

local function setup()
    local world = stubs.install()
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    MessageDialog = { new = function(_, mt) return setmetatable({}, mt) end, onOpen = function() end,
        onClose = function() end, update = function() end }
    MessageType = { TC_DATA_UPDATED = 1 }
    g_messageCenter = { subscribe = function() end, unsubscribe = function() end }
    FocusManager = { setFocus = function() end }
    TheContractorRepairContracts = { isContractVehicle = function(vehicle) return vehicle.isCustomers == true end }
    dofile("src/events/TCNeverParkEvent.lua")
    dofile("src/events/TCParkAllEvent.lua")
    dofile("src/business/Logbook.lua")
    dofile("src/gui/TCParkingDialog.lua")
    TCParkingDialog.superClass = function() return MessageDialog end

    world.marked = {}
    g_currentMission.TheContractor.Parking = {
        isNeverPark = function(_, _, vehicleId) return world.marked[vehicleId] == true end,
    }
    g_currentMission.getFarmId = function() return 1 end
    world.sent = {}
    g_client = { getServerConnection = function()
        return { sendEvent = function(_, event) table.insert(world.sent, event) end }
    end }
    return world
end

local function addMachine(world, name, farmId)
    local vehicle = world:addVehicle({ name = name, farmId = farmId or 1 })
    vehicle.spec_wearable = {}
    function vehicle:getFullName() return self.name end
    return vehicle
end

local function open(vehicleId)
    local dialog = TCParkingDialog.new()
    dialog.machineList, dialog.toggleButton, dialog.parkAllButton = element(), element(), element()
    dialog.close = function(self) self.isClosed = true end
    dialog.selectedVehicleId = vehicleId
    dialog:onOpen()
    return dialog
end

test("lists the farm's own machines by name, on until they're marked", function()
    local world = setup()
    local tractor = addMachine(world, "Tractor")
    local fork = addMachine(world, "Bale fork")
    addMachine(world, "Neighbour's", 2)
    addMachine(world, "Customer's").isCustomers = true
    world.marked[fork.id] = true

    local rows = TCParkingDialog.getRows(1)
    assertEquals(#rows, 2)
    assertEquals(rows[1].id, fork.id)
    assertEquals(rows[1].isAutoPark, false)
    assertEquals(rows[2].id, tractor.id)
    assertEquals(rows[2].isAutoPark, true)
end)

test("accept asks for the highlighted machine to change, and the chip follows the server", function()
    local world = setup()
    addMachine(world, "Bale fork")
    local tractor = addMachine(world, "Tractor")
    local dialog = open(tractor.id)
    assertEquals(dialog.machineList.index, 2, "starts on the Logbook's machine")

    dialog:onClickOk()
    assertEquals(world.sent[1].vehicleId, tractor.id)
    assertEquals(world.sent[1].isNeverPark, true)
    assertEquals(dialog:getSelectedRow().isAutoPark, true, "not till the server says")

    world.marked[tractor.id] = true
    dialog:onDataUpdated()
    dialog:update(16)
    assertEquals(dialog:getSelectedRow().id, tractor.id, "still highlighted")
    assertEquals(dialog:getSelectedRow().isAutoPark, false)
    dialog:onClickOk()
    assertEquals(world.sent[2].isNeverPark, false)
end)

test("park all is sent and the dialog closed only on a yes", function()
    local world = setup()
    local dialog = open()
    assertTrue(dialog.toggleButton.disabled, "nothing to change")
    local answer = false
    -- As vanilla's: with no target, the answer comes first.
    YesNoDialog = { show = function(callback, target)
        if target ~= nil then
            callback(target, answer)
        else
            callback(answer)
        end
    end }
    dialog:onClickParkAll()
    assertEquals(#world.sent, 0)
    answer = true
    dialog:onClickParkAll()
    assertEquals(world.sent[1].farmId, 1)
    assertTrue(dialog.isClosed)
end)
