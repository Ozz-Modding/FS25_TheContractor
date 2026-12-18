-- The verge guide (222): the line on the ground for a verge job is drawn
-- only while this machine's showVergeGuide setting is on, off by default
-- and flipped by TC_TOGGLE_VERGE_GUIDE. A local item, as 086's
-- showParkingSlots is.

local world

local function setup()
    world = stubs.install()
    world.texts.ui_on = "On"
    world.texts.ui_off = "Off"

    world.files = {}
    fileExists = function(filename) return world.files[filename] ~= nil end
    createXMLFile = function(_, filename) return { filename = filename } end
    loadXMLFile = function(_, filename) return world.files[filename] end
    saveXMLFile = function(xmlFile) world.files[xmlFile.filename] = xmlFile end
    delete = function() end
    g_currentModSettingsDirectory = "modSettings/FS25_TheContractor/"

    FSBaseMission.INGAME_NOTIFICATION_INFO = "info"
    InputAction = { TC_TOGGLE_VERGE_GUIDE = "TC_TOGGLE_VERGE_GUIDE" }
    world.actionEvents = {}
    g_inputBinding = {
        registerActionEvent = function(_, action, target, callback)
            table.insert(world.actionEvents, { action = action, target = target, callback = callback })
            return true, #world.actionEvents
        end,
        setActionEventTextVisibility = function() end,
    }
    PlayerInputComponent = { registerGlobalPlayerActionEvents = function() end }
    TCSettingsMenu = { refreshControls = function() world.menuRefreshed = true end }

    world.linesDrawn = 0
    drawDebugLine = function() world.linesDrawn = world.linesDrawn + 1 end
    g_terrainNode = 1
    getTerrainHeightAtWorldPos = function() return 0 end

    world:load("src/util/TCVergeGuide.lua")
    world:load("src/business/Settings.lua")
    TheContractor = { SaveKey = "TheContractor" }
    g_currentMission.TheContractor.Settings = TheContractorSettings.new()

    -- A section picked, its lines already worked out.
    TCVergeGuide.sections = { {
        done = false,
        guideLines = { { a = { x = 0, z = 0 }, b = { x = 2, z = 0 } }, { a = { x = 2, z = 0 }, b = { x = 4, z = 0 } } },
    } }
end

test("the guide isn't drawn by default", function()
    setup()
    assertEquals(false, g_currentMission.TheContractor.Settings:get("showVergeGuide"))
    assertTrue(TheContractorSettings.isLocalItem("showVergeGuide"), "a local item")
    TCVergeGuide.draw()
    assertEquals(0, world.linesDrawn)
end)

test("the setting draws the guide", function()
    setup()
    g_currentMission.TheContractor.Settings:setLocal("showVergeGuide", true)
    TCVergeGuide.draw()
    assertEquals(2, world.linesDrawn)
end)

test("the key toggles the setting, refreshes the menu and says so", function()
    setup()
    PlayerInputComponent.registerGlobalPlayerActionEvents({})
    assertEquals(1, #world.actionEvents)
    local event = world.actionEvents[1]
    assertEquals("TC_TOGGLE_VERGE_GUIDE", event.action)

    event.callback(event.target)
    assertEquals(true, g_currentMission.TheContractor.Settings:get("showVergeGuide"))
    assertTrue(world.menuRefreshed, "settings page control updated")
    assertEquals(1, #world.notifications, "told")
    TCVergeGuide.draw()
    assertEquals(2, world.linesDrawn)

    event.callback(event.target)
    assertEquals(false, g_currentMission.TheContractor.Settings:get("showVergeGuide"))
    TCVergeGuide.draw()
    assertEquals(2, world.linesDrawn, "nothing more drawn")
end)
