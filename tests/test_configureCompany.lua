-- Configuring a company (282): its name and the job types it doesn't want,
-- through the event, the save and a join; what an unwanted type stops; and
-- the dialog's draft.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    TCADSRepairContracts = { isActive = function() return world.hasADS == true end }
    world:load("src/business/Company.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/business/RandomEvents.lua")
    world:load("src/events/TCConfigureCompanyEvent.lua")
    world.isServer = true
    g_currentMission.getIsServer = function() return world.isServer end
    world.broadcasts = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.broadcasts, event) end }
    local tc = g_currentMission.TheContractor
    tc.Company = TheContractorCompany.new()
    tc.Company.companyNames[1] = "Old Co"
    return world, tc
end

local isTypeWanted = function(...) return TheContractorJobGeneration.isTypeWanted(...) end

test("the server applies a request, for that farm only, and tells every client", function()
    local world, tc = setup()
    tc.Company.companyNames[2] = "Other Co"
    TCConfigureCompanyEvent.new(1, "  New Co ", { plow = true }):run({})
    assertEquals(tc.Company:getCompanyName(1), "New Co")
    assertTrue(not isTypeWanted(1, "plow"))
    assertTrue(isTypeWanted(1, "mow"))
    assertTrue(isTypeWanted(2, "plow"))
    assertEquals(#world.broadcasts, 1)

    local stream = world:newStream()
    world.broadcasts[1]:writeStream(stream)
    world.isServer = false
    tc.Company = TheContractorCompany.new()
    tc.Company.companyNames[1] = "Old Co"
    TCConfigureCompanyEvent.emptyNew():readStream(stream, {})
    assertEquals(tc.Company:getCompanyName(1), "New Co")
    assertTrue(not isTypeWanted(1, "plow"))
end)

test("no name, or no company: nothing changes", function()
    local world, tc = setup()
    TCConfigureCompanyEvent.new(1, "   ", { plow = true }):run({})
    TCConfigureCompanyEvent.new(3, "New Co", { plow = true }):run({})
    assertEquals(tc.Company:getCompanyName(1), "Old Co")
    assertTrue(isTypeWanted(1, "plow"))
    assertTrue(not tc.Company:hasCompany(3))
    assertEquals(#world.broadcasts, 0)
end)

test("kept by the save and sent to a joining client; an old save has everything on", function()
    local world, tc = setup()
    tc.Company:applyConfiguration(1, "New Co", { plow = true, yardHaul = true })
    local xmlFile, stream = {}, world:newStream()
    tc.Company:saveToXmlFile(xmlFile)
    tc.Company:writeInitialClientState(stream)

    tc.Company = TheContractorCompany.new()
    tc.Company:loadFromXMLFile(xmlFile)
    assertEquals(TheContractorCompany.jobTypesToText(tc.Company:getRefusedJobTypes(1)), "plow yardHaul")
    tc.Company = TheContractorCompany.new()
    tc.Company:readInitialClientState(stream)
    assertEquals(TheContractorCompany.jobTypesToText(tc.Company:getRefusedJobTypes(1)), "plow yardHaul")

    tc.Company:loadFromXMLFile({ ["TheContractor.company.farm(0)#farmId"] = 1,
        ["TheContractor.company.farm(0)#name"] = "Old Co" })
    assertEquals(next(tc.Company:getRefusedJobTypes(1)), nil)
end)

test("the generator leaves out an unwanted type, unless it's asked for by name", function()
    local _, tc = setup()
    local G = TheContractorJobGeneration
    G.refreshFieldStates = function() end
    G.getFarmVehicles = function() return {} end
    G.getFulfillableFields = function() return {} end
    local generation = G.new()
    generation.getCandidateFields = function() return { {} } end
    tc.Company:applyConfiguration(1, "Old Co", { plow = true })
    local options = generation:getJobTypeOptions(1)
    assertEquals(#options, #G.JOB_TYPE_KEYS - 1)
    for _, option in ipairs(options) do
        assertTrue(option.jobType ~= "plow")
    end
    assertEquals(#generation:getJobTypeOptions(1, "plow"), 1)
end)

test("an event's wanted while any of its jobs is, and one that offers none always is", function()
    local _, tc = setup()
    local isWanted = TheContractorRandomEvents.isWanted
    local both = { jobTypes = { "flyTipping", "flyTippingRoadside" } }
    tc.Company:applyConfiguration(1, "Old Co", { flyTipping = true })
    assertTrue(isWanted(both, 1))
    tc.Company:applyConfiguration(1, "Old Co", { flyTipping = true, flyTippingRoadside = true })
    assertTrue(not isWanted(both, 1))
    assertTrue(isWanted({}, 1))
end)

test("an event nobody wants isn't rolled, and one rolled already is dropped at its hour", function()
    local world, tc = setup()
    tc.Settings = { get = function() return 1 end }
    TCCalendar = { getDaysPerPeriodOn = function() return 1 end, getPeriodIndex = function() return 1 end }
    g_currentMission.environment = { currentMonotonicDay = 5, currentHour = 12, daysPerPeriod = 1 }
    local events = TheContractorRandomEvents.new()
    local triggered = 0
    events.triggerEvent = function() triggered = triggered + 1 end
    events:registerEventType("haul", { jobTypes = { "yardHaul" }, ratePerPeriod = function() return 100 end })
    events:rollNewEvents()
    assertEquals(triggered, 1)
    events:addPendingTrigger(1, "haul", nil, 5, 9)
    tc.Company:applyConfiguration(1, "Old Co", { yardHaul = true })
    events:rollNewEvents()
    events:firePendingTriggers()
    assertEquals(triggered, 1)
    assertEquals(#events.pendingTriggers, 0)
end)

test("every job type can be turned off, or is left out on purpose", function()
    local world = setup()
    local LEFT_OUT = {
        spillRecovery = true,  -- the farm's own accident
        collectBales = true,   -- bales it bought
        attendAuction = true,  -- a day out, not work
        attendShow = true,
    }
    world.hasADS = true
    local listed = {}
    for _, jobType in ipairs(TheContractorJobGeneration.getChoosableTypes()) do
        assertTrue(not listed[jobType], jobType .. " is listed twice")
        assertTrue(TheContractorJobGeneration.JOB_TYPES[jobType] ~= nil, jobType)
        assertTrue(g_i18n:getText("tc_jobType_" .. jobType) ~= nil)
        listed[jobType] = true
    end
    for jobType in pairs(TheContractorJobGeneration.JOB_TYPES) do
        assertTrue(listed[jobType] ~= LEFT_OUT[jobType], jobType)
    end
end)

-- The dialog -------------------------------------------------------------------------

local function openDialog(world, tc)
    MessageDialog = { new = function(_, mt) return setmetatable({}, mt) end }
    TCCreateCompanyDialog = { NAME_MAX_LENGTH = 30 }
    world:load("src/gui/TCConfigureCompanyDialog.lua")
    local function element()
        return { setText = function() end, reloadData = function() end,
            setDisabled = function(self, disabled) self.disabled = disabled end }
    end
    local dialog = TCConfigureCompanyDialog.new()
    for _, id in ipairs({ "nameList", "jobList", "headingText", "toggleButton", "saveButton", "selectAllButton",
        "clearButton" }) do
        dialog[id] = element()
    end
    FocusManager = { setFocus = function(self, focused) self.focused = focused end,
        getFocusedElement = function(self) return self.focused end }
    TextInputDialog = { show = function(callback, target) world.type = function(...) callback(target, ...) end end }
    g_client = { getServerConnection = function()
        return { sendEvent = function(_, event) event:run({}) end }
    end }
    dialog.close = function() end
    dialog.farmId = 1
    dialog:loadDraft()
    dialog:refresh()
    return dialog
end

test("the dialog: everything starts ticked, and only Save changes the company", function()
    local world, tc = setup()
    local dialog = openDialog(world, tc)
    assertEquals(dialog:getNumTaken(), #dialog.jobTypes)
    assertTrue(dialog.saveButton.disabled)
    dialog:onListSelectionChanged(dialog.jobList, 1, 4)
    dialog:onClickOk()
    assertTrue(isTypeWanted(1, dialog.jobTypes[4]))
    assertTrue(not dialog.saveButton.disabled)
    dialog:onClickSave()
    assertTrue(not isTypeWanted(1, dialog.jobTypes[4]))
    assertEquals(tc.Company:getCompanyName(1), "Old Co")
end)

test("the dialog: the first button renames while the name's highlighted; nothing typed keeps it", function()
    local world, tc = setup()
    local dialog = openDialog(world, tc)
    FocusManager:setFocus(dialog.nameList)
    dialog:onListSelectionChanged(dialog.nameList, 1, 1)
    dialog:onClickOk()
    world.type("  ", true)
    world.type("Never", false)
    assertTrue(not dialog.isChanged)
    world.type(" New Co ", true)
    dialog:onClickSave()
    assertEquals(tc.Company:getCompanyName(1), "New Co")
    assertEquals(next(tc.Company:getRefusedJobTypes(1)), nil)
end)

test("the dialog: clear and select all, leaving alone what isn't listed", function()
    local world, tc = setup()
    tc.Company:applyConfiguration(1, "Old Co", { adsRepair = true })
    local dialog = openDialog(world, tc)
    dialog:onClickClear()
    assertEquals(dialog:getNumTaken(), 0)
    assertTrue(dialog.clearButton.disabled)
    dialog:onClickSelectAll()
    assertEquals(dialog:getNumTaken(), #dialog.jobTypes)
    dialog:onClickSave()
    assertEquals(TheContractorCompany.jobTypesToText(tc.Company:getRefusedJobTypes(1)), "adsRepair")
end)
