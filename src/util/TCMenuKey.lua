-- TC_OPEN_MENU (modDesc <actions>, right ctrl + C by default): opens the
-- in-game menu straight on the Contractor page, on the tab last used. A
-- global player action as TCVergeGuide's toggle is, so it works on foot and
-- in a vehicle, and it's held back whenever vanilla's own menu key is
-- (PlayerInputComponent:onInputToggleMenu).

TCMenuKey = {}

function TCMenuKey.canOpen(inputComponent)
    return not inputComponent.locked and not g_gui:getIsGuiVisible() and
        not g_sleepManager:getIsSleeping() and not g_currentMission.isSynchronizingWithPlayers
end

-- inputComponent: the player's PlayerInputComponent, the event's target.
function TCMenuKey.onOpenAction(inputComponent)
    local tc = g_currentMission.TheContractor
    if tc == nil or tc.MenuContractor == nil or not TCMenuKey.canOpen(inputComponent) then
        return
    end
    tc.MenuContractor:openPage()
end

function TCMenuKey.registerOpenAction(inputComponent)
    if InputAction.TC_OPEN_MENU == nil then
        return
    end
    local _, eventId = g_inputBinding:registerActionEvent(InputAction.TC_OPEN_MENU, inputComponent,
        TCMenuKey.onOpenAction, false, true, false, true)
    if eventId ~= nil then
        g_inputBinding:setActionEventTextVisibility(eventId, false)
    end
end

-- Installed once: the class outlives a savegame, and the wrapper looks
-- TCMenuKey up by name when it runs.
if PlayerInputComponent ~= nil and not PlayerInputComponent.tcOpenMenuHookInstalled then
    PlayerInputComponent.registerGlobalPlayerActionEvents = Utils.appendedFunction(
        PlayerInputComponent.registerGlobalPlayerActionEvents, function(inputComponent)
            TCMenuKey.registerOpenAction(inputComponent)
        end)
    PlayerInputComponent.tcOpenMenuHookInstalled = true
end
