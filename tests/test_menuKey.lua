-- TC_OPEN_MENU opens the in-game menu on the Contractor page, unless
-- something's open already or vanilla's own menu key would be refused.

local world

local function setup()
    world = stubs.install()
    InputAction = { TC_OPEN_MENU = "TC_OPEN_MENU" }
    world.actionEvents = {}
    g_inputBinding = {
        registerActionEvent = function(_, action, target, callback)
            table.insert(world.actionEvents, { action = action, target = target, callback = callback })
            return true, #world.actionEvents
        end,
        setActionEventTextVisibility = function() end,
    }
    PlayerInputComponent = { registerGlobalPlayerActionEvents = function() end }
    g_gui = { getIsGuiVisible = function() return world.guiVisible == true end }
    g_sleepManager = { getIsSleeping = function() return world.sleeping == true end }
    world.opened = 0
    g_currentMission.TheContractor.MenuContractor = {
        openPage = function() world.opened = world.opened + 1 end,
    }
    world:load("src/util/TCMenuKey.lua")

    local component = {}
    PlayerInputComponent.registerGlobalPlayerActionEvents(component)
    assertEquals(1, #world.actionEvents)
    local event = world.actionEvents[1]
    assertEquals("TC_OPEN_MENU", event.action)
    return component, function() event.callback(event.target) end
end

test("the key opens the Contractor page", function()
    local _, press = setup()
    press()
    assertEquals(1, world.opened)
end)

test("it does nothing with a menu open, asleep, locked, synchronising or before the menu's loaded", function()
    local component, press = setup()
    world.guiVisible = true
    press()
    world.guiVisible = false
    world.sleeping = true
    press()
    world.sleeping = false
    component.locked = true
    press()
    component.locked = false
    g_currentMission.isSynchronizingWithPlayers = true
    press()
    g_currentMission.isSynchronizingWithPlayers = false
    local menu = g_currentMission.TheContractor.MenuContractor
    g_currentMission.TheContractor.MenuContractor = nil
    press()
    g_currentMission.TheContractor.MenuContractor = menu
    assertEquals(0, world.opened)
    press()
    assertEquals(1, world.opened)
end)
