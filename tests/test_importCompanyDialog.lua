-- The Import Company dialog (245): the menu's button, which machines start
-- ticked and can be, what the picks add up to, and what's asked and done.

local function element(state)
    return {
        state = state,
        getState = function(self) return self.state end,
        setState = function(self, value) self.state = value end,
        setTexts = function() end,
        setText = function(self, text) self.text = text end,
        setDisabled = function(self, disabled) self.disabled = disabled end,
        setVisible = function() end,
        reloadData = function() end,
        setSelectedIndex = function() end,
    }
end

local function machine(id, status, extra)
    local entry = { uniqueId = id, name = id, status = status, canCome = TCCompanyImport.CAN_COME[status] == true,
        waitsFor = {}, mods = {}, losesConditionData = false }
    for key, value in pairs(extra or {}) do
        entry[key] = value
    end
    return entry
end

local MOD_A, ADS = { name = "a", title = "Mod A" }, { name = "ads", title = "ADS" }

local function setup()
    local world = stubs.install()
    MessageDialog = { new = function(_, mt) return setmetatable({}, mt) end }
    TheContractor = { SaveKey = "TheContractor" }
    world.texts.ui_on, world.texts.ui_off = "On", "Off"
    g_currentMission.missionDynamicInfo = { isMultiplayer = false }
    TCNameReroll = { isSinglePlayer = function() return not g_currentMission.missionDynamicInfo.isMultiplayer end }
    g_savegameController = {}
    world.companies = { { slot = 1, companyName = "Old Co", money = 9000, loan = 2000 } }
    TCSaveReader = { getCompanies = function()
        world.numLookups = (world.numLookups or 0) + 1
        return world.companies
    end }
    world:load("src/util/TCCompanyImport.lua")
    world:load("src/gui/TCImportCompanyDialog.lua")
    g_farmManager.getFarmById = function() return { getBalance = function() return world.balance or 1000 end } end

    world.infos = {}
    InfoDialog = { show = function(text) table.insert(world.infos, text) end }
    -- As vanilla's: the target comes first only if there is one.
    YesNoDialog = { show = function(callback, target)
        world.answer = function(yes)
            if target ~= nil then callback(target, yes) else callback(yes) end
        end
    end }
    TCCompanyImport.import = function(farmId, source, choices)
        world.imported = { farmId = farmId, source = source, choices = choices }
        return world.problem == nil, world.problem
    end
    TheContractorPendingImports = { getMissingMods = function(item) return item.mods end }
    world.waiting = {}
    g_currentMission.TheContractor.PendingImports = { getWaiting = function() return world.waiting end }
    return world
end

local function openDialog(world, machines, suppliesValue, invoicesValue)
    local dialog = TCImportCompanyDialog.new()
    dialog.farmId = 1
    dialog.sources = world.companies
    dialog.balanceOption, dialog.reputationOption, dialog.movingOption = element(2), element(1), element(2)
    for _, id in ipairs({ "machineList", "selectButton", "importButton", "machinesValue", "dealsValue",
        "suppliesValue", "invoicesValue", "movingValue", "afterValue" }) do
        dialog[id] = element()
    end
    dialog.close = function() world.isClosed = true end
    TCCompanyImport.getPreview = function(source)
        world.numPreviews = (world.numPreviews or 0) + 1
        return { source = source, machines = machines, suppliesValue = suppliesValue or 0,
            invoicesValue = invoicesValue or 0 }
    end
    return dialog
end

test("the button needs single player and another save's company, looked up once", function()
    local world = setup()
    assertTrue(TCCompanyImport.hasSources())
    assertTrue(TCCompanyImport.hasSources())
    assertEquals(world.numLookups, 1)
    g_currentMission.missionDynamicInfo.isMultiplayer = true
    assertEquals(TCCompanyImport.hasSources(), false)

    world = setup()
    world.companies = {}
    assertEquals(TCCompanyImport.hasSources(), false)
end)

test("every machine that can come starts ticked, those needing something first", function()
    setup()
    local S = TCCompanyImport.STATUS
    local entry = TCImportCompanyDialog.makeEntry({ machines = {
        machine("ready1", S.READY), machine("stolen", S.STOLEN), machine("ready2", S.READY),
        machine("loads", S.LOADS_MOD), machine("loses", S.READY, { losesConditionData = true }),
        machine("reload", S.NEEDS_RELOAD), machine("finance", S.HIRE_PURCHASE), machine("missing", S.NOT_INSTALLED),
    } })
    local order = {}
    for i, row in ipairs(entry.rows) do order[i] = row.machine.name end
    assertEquals(table.concat(order, " "), "missing finance reload loses loads stolen ready1 ready2")
    for _, id in ipairs({ "ready1", "ready2", "loads", "loses", "reload" }) do
        assertTrue(entry.picks[id])
    end
    for _, id in ipairs({ "stolen", "finance", "missing" }) do
        assertEquals(entry.picks[id], nil)
    end
end)

test("the summary splits mods loaded now from those waited for, picked machines only", function()
    setup()
    local S = TCCompanyImport.STATUS
    local entry = TCImportCompanyDialog.makeEntry({ machines = {
        machine("both", S.NEEDS_RELOAD, { waitsFor = { "ads" }, mods = { MOD_A, ADS } }),
        machine("again", S.LOADS_MOD, { mods = { MOD_A }, deal = {} }),
        machine("left", S.LOADS_MOD, { mods = { { name = "b", title = "Mod B" } }, deal = {} }),
    } })
    entry.picks.left = nil
    local summary = TCImportCompanyDialog.getSummary(entry)
    assertEquals(summary.numPicked, 2)
    assertEquals(summary.numWaiting, 1)
    assertEquals(summary.numDeals, 1)
    assertEquals(table.concat(summary.loads, ","), "Mod A")
    assertEquals(table.concat(summary.waits, ","), "ADS")
end)

test("Select ticks and unticks, and a machine that can't come says why", function()
    local world = setup()
    local dialog = openDialog(world, { machine("ready", TCCompanyImport.STATUS.READY),
        machine("missing", TCCompanyImport.STATUS.NOT_INSTALLED, { mods = { MOD_A } }) })
    dialog:onClickOk()
    assertEquals(dialog:getEntry().picks.missing, nil)
    assertEquals(#world.infos, 1)
    dialog.rowIndex = 2
    dialog:onClickOk()
    assertEquals(dialog:getEntry().picks.ready, nil)
    dialog:onClickOk()
    assertTrue(dialog:getEntry().picks.ready)
    assertEquals(world.numPreviews, 1)
end)

test("the balance after follows the choices", function()
    local world = setup()
    local dialog = openDialog(world, {}, 300, 700)
    assertEquals(dialog:getBalanceAfter(dialog:getChoices()), 1000 + 300 - 500)
    dialog.balanceOption.state, dialog.movingOption.state = 1, 5
    assertEquals(dialog:getBalanceAfter(dialog:getChoices()), 9000 + 700 + 300 - 2000)
end)

test("Import asks first, then passes on what was picked", function()
    local world = setup()
    local dialog = openDialog(world, { machine("one", TCCompanyImport.STATUS.READY),
        machine("two", TCCompanyImport.STATUS.READY) })
    dialog.rowIndex = 2
    dialog:onClickOk()
    dialog:onClickImport()
    assertEquals(world.imported, nil)
    world.answer(false)
    assertEquals(world.imported, nil)
    world.answer(true)
    assertTrue(world.isClosed)
    local choices = world.imported.choices
    assertTrue(choices.machines.one)
    assertEquals(choices.machines.two, nil)
    assertEquals(choices.bringBalance, false)
    assertEquals(choices.bringReputation, true)
    assertEquals(choices.movingCosts, 500)
    assertEquals(#world.infos, 0)
end)

test("moving costs the farm can't cover are refused before asking, but not none", function()
    local world = setup()
    world.balance = 100
    local dialog = openDialog(world, {})
    dialog:onClickImport()
    assertEquals(world.answer, nil)
    assertEquals(#world.infos, 1)
    dialog.movingOption.state = 1
    dialog:onClickImport()
    assertTrue(world.answer ~= nil)
end)

test("after the import the player's told of machines still waiting, or that it failed", function()
    local world = setup()
    world.waiting = { { mods = { ADS } } }
    openDialog(world, {}):doImport(world.companies[1], {})
    assertEquals(#world.infos, 1)

    world = setup()
    world.problem = TCCompanyImport.PROBLEM.NOT_FOUND
    openDialog(world, {}):doImport(world.companies[1], {})
    assertEquals(#world.infos, 1)
end)

test("a save that can't be read can't be imported", function()
    local world = setup()
    local dialog = openDialog(world, {})
    TCCompanyImport.getPreview = function() return nil end
    dialog:refreshChoices()
    assertTrue(dialog.importButton.disabled)
    dialog:onClickImport()
    assertEquals(world.answer, nil)
end)
