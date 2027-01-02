-- Creating a company and re-rolling names (240): who's renamed and what
-- stays, who may ask, single player's style picked as the company's
-- created, and the create dialog's guide (its texts are the help pages').

local SERVER, CLIENT = true, false

local function setup(options)
    options = options or {}
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    world.texts.ui_on = "On"
    world.texts.ui_off = "Off"
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    Environment = { PERIODS_IN_YEAR = 12 }
    Enterable = {}
    MessageDialog = {}
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    world:load("src/util/TCNames.lua")
    world:load("src/util/TCNameReroll.lua")
    world:load("src/util/TCWorkerAppearance.lua")
    world:load("src/business/Settings.lua")
    world:load("src/business/Worker.lua")
    world:load("src/business/Staff.lua")
    world:load("src/events/TCRerollNamesEvent.lua")
    world:load("src/events/TCCreateCompanyEvent.lua")
    world:load("src/gui/TCCreateCompanyDialog.lua")

    local settings = TheContractorSettings.new()
    local function person(id, gender, extra)
        local entry = { id = id, name = "Typed Name", gender = gender, salary = 1000 + id }
        for key, value in pairs(extra or {}) do
            entry[key] = value
        end
        return entry
    end
    world.created = {}
    g_currentMission.TheContractor = {
        Settings = settings,
        Staff = {
            candidatePool = { [1] = person(1, "male"), [2] = person(2, "female", { agency = {} }) },
            workersByFarm = { [1] = { [3] = person(3, "female") }, [2] = { [4] = person(4, "male") } },
        },
        Office = { membersByFarm = { [1] = { admin = person(5, "female") } } },
        -- Their ids are their own: 1 and 3 are staff's too.
        Farmers = { people = { [1] = person(1, "female", { isOfficial = true }), [3] = person(3, "male") } },
        ShowWorker = { entries = { { farmId = 1, workerId = 3, name = "Typed Name" } } },
        Company = {
            canCreateCompany = function() return options.canCreate ~= false end,
            createCompany = function(_, farmId, name)
                table.insert(world.created, { farmId = farmId, name = name,
                    workerName = g_currentMission.TheContractor.Staff.workersByFarm[1][3].name })
            end,
        },
    }
    g_currentMission.missionDynamicInfo = { isMultiplayer = options.isMultiplayer == true }
    g_currentMission.getIsServer = function() return options.isServer ~= CLIENT end
    g_currentMission.userManager = {
        getIsConnectionMasterUser = function(_, connection) return connection.isAdmin == true end,
    }
    world.broadcasts = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.broadcasts, event) end }
    TCSettingsMenu = { refreshControls = function() end }
    world.dialogs = 0
    InfoDialog = { show = function() world.dialogs = world.dialogs + 1 end }
    return world, settings
end

local function connection(isLocal, isAdmin)
    return { isAdmin = isAdmin, getIsLocal = function() return isLocal end }
end

local function isInStyle(name, styleKey, gender)
    local style = TCNames.STYLES[styleKey]
    for _, firstName in ipairs(style[gender]) do
        for _, entry in ipairs(style.surnames) do
            if name == firstName .. " " .. TCNames.getSurname(entry, gender) then
                return true
            end
        end
    end
    return false
end

local function getStyleIndex(styleKey)
    for i, key in ipairs(TheContractorSettings.NAME_STYLES) do
        if key == styleKey then
            return i
        end
    end
end

local function assertEveryoneIn(styleKey)
    local staff, people = TCNameReroll.getEveryone()
    for _, group in ipairs({ staff, people }) do
        for _, person in pairs(group) do
            assertTrue(isInStyle(person.name, styleKey, person.gender), person.name)
        end
    end
end

local function assertNobodyRenamed()
    local staff, people = TCNameReroll.getEveryone()
    for _, group in ipairs({ staff, people }) do
        for _, person in pairs(group) do
            assertEquals(person.name, "Typed Name")
        end
    end
end

test("everyone's renamed in the setting's style, and only their names change", function()
    local world, settings = setup()
    settings:set("nameStyle", getStyleIndex("polish"))
    assertEquals(TCNameReroll.run(), 7)
    assertEveryoneIn("polish")
    local tc = g_currentMission.TheContractor
    assertEquals(tc.Staff.workersByFarm[1][3].salary, 1003)
    assertEquals(tc.Staff.workersByFarm[1][3].gender, "female")
    assertEquals(tc.ShowWorker.entries[1].name, tc.Staff.workersByFarm[1][3].name)
    assertEquals(#world.broadcasts, 1)
end)

test("the names sent land the same on a client, whoever's gone since skipped", function()
    local world = setup()
    TCNameReroll.run()
    local event = world.broadcasts[1]
    local staff, people = TCNameReroll.getEveryone()
    local staffNames, peopleNames = {}, {}
    for id, person in pairs(staff) do staffNames[id] = person.name end
    for id, person in pairs(people) do peopleNames[id] = person.name end

    setup({ isServer = CLIENT, isMultiplayer = true })
    g_currentMission.TheContractor.Staff.candidatePool[1] = nil
    event:run(connection(false))
    staff, people = TCNameReroll.getEveryone()
    for id, person in pairs(staff) do assertEquals(person.name, staffNames[id]) end
    for id, person in pairs(people) do assertEquals(person.name, peopleNames[id]) end
end)

test("only the host or an admin can re-roll", function()
    local world = setup({ isMultiplayer = true })
    TCRerollNamesEvent.newRequest():run(connection(false, false))
    assertNobodyRenamed()
    assertEquals(#world.broadcasts, 0)
    TCRerollNamesEvent.newRequest():run(connection(false, true))
    assertEveryoneIn("british")
    assertEquals(#world.broadcasts, 1)
end)

test("the answer's shown once, to whoever pressed the button", function()
    local world = setup()
    TCNameReroll.run()
    assertEquals(world.dialogs, 0)
    g_client = { getServerConnection = function()
        return { sendEvent = function(_, event) event:run(connection(true)) end }
    end }
    TCNameReroll.onAnswered(false)
    assertEquals(#world.broadcasts, 1)
    TCNameReroll.onAnswered(true)
    assertEquals(#world.broadcasts, 2)
    assertEquals(world.dialogs, 1)
    TCNameReroll.run()
    assertEquals(world.dialogs, 1)
end)

test("single player: the style picked is the setting, and names are re-rolled before the company's made", function()
    local world, settings = setup()
    TCCreateCompanyEvent.new(1, "Us", getStyleIndex("german")):run(connection(true))
    assertEquals(settings:getNameStyle(), "german")
    assertEveryoneIn("german")
    assertEquals(#world.created, 1)
    assertTrue(world.created[1].workerName ~= "Typed Name", "renamed first")
end)

test("single player: a company that can't be created changes nothing", function()
    local world, settings = setup({ canCreate = false })
    TCCreateCompanyEvent.new(1, "Us", getStyleIndex("german")):run(connection(true))
    assertEquals(settings:getNameStyle(), "british")
    assertNobodyRenamed()
    assertEquals(#world.created, 0)
end)

test("multiplayer: creating a company never touches the setting or anyone's name", function()
    local world, settings = setup({ isMultiplayer = true })
    TCCreateCompanyEvent.new(1, "Us", getStyleIndex("german")):run(connection(true))
    assertEquals(settings:getNameStyle(), "british")
    assertNobodyRenamed()
    assertEquals(#world.created, 1)
end)

test("the guide's texts exist and fit their blocks in every language", function()
    setup()
    for _, code in ipairs({ "cz", "da", "de", "en", "es", "fi", "fr", "hu", "it", "nl", "pl", "pt", "ro", "ru",
        "sv" }) do
        local file = io.open("languages/l10n_" .. code .. ".xml", "r")
        local texts = {}
        for name, text in file:read("*a"):gmatch("<text%s+name=\"([^\"]+)\"%s+text=\"([^\"]*)\"") do
            texts[name] = text
        end
        file:close()
        for _, section in ipairs(TCCreateCompanyDialog.SECTIONS) do
            assertTrue(texts[section.titleKey] ~= nil, code .. " " .. section.titleKey)
            assertTrue(#section.blocks <= TCCreateCompanyDialog.NUM_BLOCKS, section.titleKey)
            for _, block in ipairs(section.blocks) do
                local titleKey, textKey = TCCreateCompanyDialog.getBlockKeys(block)
                assertTrue(texts[titleKey] ~= nil, code .. " " .. titleKey)
                assertTrue(texts[textKey] ~= nil, code .. " " .. textKey)
                local _, continuationBytes = texts[textKey]:gsub("[\128-\191]", "")
                assertTrue(#texts[textKey] - continuationBytes <= TCCreateCompanyDialog.GUIDE_MAX_LENGTH,
                    code .. " " .. textKey .. " is too long")
            end
        end
    end
end)

test("the dialog won't create a company without a name, and goes back to the name box", function()
    local world = setup()
    world:load("src/business/Company.lua")
    local sent, closed, typed = {}, 0, "   "
    g_client = { getServerConnection = function()
        return { sendEvent = function(_, event) table.insert(sent, event) end }
    end }
    local onInfoClosed
    InfoDialog.show = function(_, callback, target)
        onInfoClosed = function() callback(target) end
    end
    local dialog = setmetatable({
        farmId = 1,
        isEditPending = false,
        hasStylePicker = false,
        nameInput = { getText = function() return typed end },
        close = function() closed = closed + 1 end,
    }, { __index = TCCreateCompanyDialog })

    dialog:onClickOk()
    assertEquals(#sent, 0)
    assertEquals(closed, 0)
    onInfoClosed()
    assertTrue(dialog.isEditPending)

    typed = " Us "
    dialog:onClickOk()
    assertEquals(#sent, 1)
    assertEquals(sent[1].name, "Us")
    assertEquals(closed, 1)
end)
