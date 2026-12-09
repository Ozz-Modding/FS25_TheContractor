-- The customise key (130): Shift+R on keyboard (TC_CUSTOMIZE, modDesc), no
-- gamepad binding. On foot, it sets up whatever of the farm's the local
-- player is at: a standing spot or seat (120, TCStandingSpotActivatable), a
-- parking slot (086, TCParkingSlotActivatable) or a repair zone (100,
-- TCRepairZoneActivatable), opening 086's TCParkingSlotDialog for it.
--
-- These used to be vanilla activatables on R, where only the nearest prompt
-- of all is offered, so a vehicle or door nearby hid them, and R is now for
-- talking to whoever's on a spot (TCYardTalkWorld). This is its own action,
-- registered with the on-foot player's action events (as TCParking's slot
-- toggle is), its prompt text shown only while there's something to set up:
-- the nearest of the three (getTarget).
--
-- Local only: the dialog sends its own event.

TCCustomizePrompt = {}

TCCustomizePrompt.KIND = { SPOT = "spot", SLOT = "slot", ZONE = "zone" }
local KIND = TCCustomizePrompt.KIND

-- The action event on the on-foot context (nil until the player's events are
-- registered), and what its text was last set to (nil: hidden).
TCCustomizePrompt.eventId = nil
TCCustomizePrompt.shownText = false
-- What the key opens now: { kind, object, distance }, or nil.
TCCustomizePrompt.target = nil

-- The nearest of candidates ({ kind, object, distance }, any of them nil),
-- or nil with none. Ties go to the first given.
function TCCustomizePrompt.pickTarget(candidates)
    local best = nil
    for _, candidate in ipairs(candidates) do
        if candidate ~= nil and candidate.object ~= nil and (best == nil or candidate.distance < best.distance) then
            best = candidate
        end
    end
    return best
end

-- What a local player on foot at x, z can set up: the nearest of their
-- farm's spot within reach and slot and zone they're standing in.
function TCCustomizePrompt.getTarget(x, z)
    local spot = TCStandingSpotActivatable.getOwnSpotNear(x, z)
    local slot = TCParkingSlotActivatable.getOwnSlotAt(x, z)
    local zone = TheContractorRepairContracts ~= nil and TCRepairZoneActivatable.getOwnZoneAt(x, z) or nil
    local candidates = {}
    if spot ~= nil then
        table.insert(candidates, { kind = KIND.SPOT, object = spot,
            distance = TCStandingSpotActivatable.getStandDistance(spot, x, z) })
    end
    if slot ~= nil then
        table.insert(candidates, { kind = KIND.SLOT, object = slot,
            distance = TCParkingSlotActivatable.getMiddleDistance(slot, x, z) })
    end
    if zone ~= nil then
        local area = PlaceableTCRepairZone.getArea(zone)
        local distance = math.huge
        if area ~= nil then
            local middleX, middleZ = PlaceableTCRepairZone.getAreaCentre(area)
            distance = MathUtil.vector2Length(x - middleX, z - middleZ)
        end
        table.insert(candidates, { kind = KIND.ZONE, object = zone, distance = distance })
    end
    return TCCustomizePrompt.pickTarget(candidates)
end

-- The prompt's text for a target.
function TCCustomizePrompt.getText(target)
    if target.kind == KIND.SPOT then
        return g_i18n:getText(TCStandingSpotActivatable.getTextKey(target.object, "activate"))
    elseif target.kind == KIND.ZONE then
        return g_i18n:getText("tc_repairZone_activate")
    end
    return g_i18n:getText("tc_parkingSlot_activate")
end

local function setShownText(text)
    local eventId = TCCustomizePrompt.eventId
    if eventId == nil or text == TCCustomizePrompt.shownText then
        return
    end
    TCCustomizePrompt.shownText = text
    if text then
        g_inputBinding:setActionEventText(eventId, text)
        g_inputBinding:setActionEventTextVisibility(eventId, true)
    else
        g_inputBinding:setActionEventTextVisibility(eventId, false)
    end
end

-- Every frame on a machine with a client: what the key opens, and its
-- prompt.
function TCCustomizePrompt.update(dt)
    local target = nil
    local player = g_localPlayer
    if player ~= nil and player.getCurrentVehicle ~= nil and player:getCurrentVehicle() == nil and
            g_currentMission.placeableSystem ~= nil then
        local x, _, z = player:getPosition()
        target = TCCustomizePrompt.getTarget(x, z)
    end
    TCCustomizePrompt.target = target
    setShownText(target ~= nil and TCCustomizePrompt.getText(target) or false)
end

function TCCustomizePrompt.onCustomizeAction()
    local target = TCCustomizePrompt.target
    if target == nil or g_gui:getIsGuiVisible() then
        return
    end
    if target.kind == KIND.SPOT then
        TCParkingSlotDialog.show(target.object, TCStandingSpotActivatable.SPOT_ADAPTER)
    elseif target.kind == KIND.ZONE then
        TCParkingSlotDialog.show(target.object, TCRepairZoneActivatable.ZONE_ADAPTER)
    else
        TCParkingSlotDialog.show(target.object)
    end
end

-- Registered with the player's own action events on foot only: vanilla
-- registers its global ones from the on-foot registration (no context
-- given, the PLAYER context being registered) and from a vehicle's (its
-- context given), where there's nothing to set up. The event's id changes
-- every time they're registered.
function TCCustomizePrompt.registerAction(inputComponent, context)
    if InputAction.TC_CUSTOMIZE == nil or PlayerInputComponent.INPUT_CONTEXT_NAME == nil then
        return
    end
    local registering = g_inputBinding.registrationContext
    if context ~= nil or registering == nil or registering.name ~= PlayerInputComponent.INPUT_CONTEXT_NAME then
        return
    end
    local _, eventId = g_inputBinding:registerActionEvent(InputAction.TC_CUSTOMIZE, TCCustomizePrompt,
        TCCustomizePrompt.onCustomizeAction, false, true, false, true)
    TCCustomizePrompt.eventId = eventId
    TCCustomizePrompt.shownText = false
    if eventId ~= nil then
        g_inputBinding:setActionEventTextPriority(eventId, GS_PRIO_VERY_HIGH)
        g_inputBinding:setActionEventTextVisibility(eventId, false)
    end
end

-- deleteMap.
function TCCustomizePrompt.reset()
    TCCustomizePrompt.eventId = nil
    TCCustomizePrompt.shownText = false
    TCCustomizePrompt.target = nil
end

-- Installed once: the class outlives a savegame, and the wrapper looks
-- TCCustomizePrompt up by name when it runs.
if PlayerInputComponent ~= nil and not PlayerInputComponent.tcCustomizeHookInstalled then
    PlayerInputComponent.registerGlobalPlayerActionEvents = Utils.overwrittenFunction(
        PlayerInputComponent.registerGlobalPlayerActionEvents, function(inputComponent, superFunc, context, ...)
            superFunc(inputComponent, context, ...)
            if inputComponent.player ~= nil and inputComponent.player.isOwner then
                TCCustomizePrompt.registerAction(inputComponent, context)
            end
        end)
    PlayerInputComponent.tcCustomizeHookInstalled = true
end
