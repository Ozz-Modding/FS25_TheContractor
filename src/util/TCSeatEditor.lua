-- Setting up a vehicle's passenger seat (220), on foot by one of the farm's
-- vehicles: Right Shift + P (TC_SEAT_SETUP) adds a seat to a vehicle with
-- none, or opens its own for moving. A small panel in the bottom-left
-- corner holds the controls, and the local player's own character sits in
-- the seat meanwhile, so it can be seen from outside the cab.
--
-- The panel is drawn on the HUD, not a dialog, so the player can still
-- walk round it. While it's open the mouse is the panel's, as FS25_AutoDrive
-- gives its HUD the mouse: the cursor's shown, the panel's buttons take
-- clicks (TheContractor:mouseEvent), and mouse look is held off (the
-- player's look handlers are wrapped; vanilla still feeds mouse movement
-- to them with the cursor shown). Holding the right mouse button looks
-- round as usual. Each axis has - and + buttons: a click moves the seat a
-- centimetre, holding one moves it steadily.
--
-- Everything here is local until Save, which asks the server
-- (TCSeatSetupEvent) and closes; the server's answer reaches every vehicle
-- of the model through TCPassengerSeats. Cancel (the panel's X, or the key
-- again), the vehicle becoming busy, or the player leaving or getting in
-- anything puts the vehicle back to its saved setting.
--
-- The panel's actions are also action events with no default binding, for
-- a gamepad player to bind in Controls (there's no cursor on a gamepad).
-- Their texts stay out of the input help: the panel says what they do.

TCSeatEditor = {}

-- How near the player has to be (from the vehicle's enter point), how far
-- they can wander with it open, and how often the nearest is looked for.
TCSeatEditor.REACH = 4
TCSeatEditor.LEAVE_DISTANCE = 12
TCSeatEditor.TARGET_INTERVAL = 250
-- A click moves the seat a centimetre; holding it moves it this fast
-- (metres a second) once it's held longer than HOLD_DELAY ms.
TCSeatEditor.STEP = 0.01
TCSeatEditor.HOLD_SPEED = 0.08
TCSeatEditor.HOLD_DELAY = 350

-- The axes: action -> offset index (x left, y up, z forward).
TCSeatEditor.AXES = {
    TC_SEAT_MOVE_X = 1,
    TC_SEAT_MOVE_Y = 2,
    TC_SEAT_MOVE_Z = 3,
}
TCSeatEditor.BUTTONS = {
    TC_SEAT_NEXT = "onNext",
    TC_SEAT_RESET = "onReset",
    TC_SEAT_REMOVE = "onRemove",
    TC_SEAT_SAVE = "onSave",
}
-- The panel's rows of - and + buttons, top to bottom.
TCSeatEditor.AXIS_ROWS = {
    { axis = 1, key = "tc_seatSetup_left" },
    { axis = 2, key = "tc_seatSetup_up" },
    { axis = 3, key = "tc_seatSetup_forward" },
}

-- Panel (reference 1080p pixels, through the speedometer's scaling).
TCSeatEditor.PANEL_WIDTH = 380
TCSeatEditor.PADDING = 12
TCSeatEditor.TITLE_HEIGHT = 28
TCSeatEditor.LINE_HEIGHT = 24
TCSeatEditor.AXIS_ROW_HEIGHT = 34
TCSeatEditor.BUTTON_HEIGHT = 28
TCSeatEditor.STEP_BUTTON_WIDTH = 34
TCSeatEditor.VALUE_WIDTH = 80
TCSeatEditor.GAP = 8
TCSeatEditor.HINT_HEIGHT = 22
TCSeatEditor.TEXT_SIZE = 17
TCSeatEditor.TITLE_SIZE = 19
TCSeatEditor.HINT_SIZE = 14
TCSeatEditor.MARGIN = 16
TCSeatEditor.PANEL_COLOR = { 0.02, 0.02, 0.02, 0.8 }
TCSeatEditor.BUTTON_COLOR = { 0.18, 0.18, 0.18, 1 }
TCSeatEditor.BUTTON_HOVER_COLOR = { 0.32, 0.32, 0.32, 1 }
-- Vanilla's HUD green, for Save and a button being held.
TCSeatEditor.ACTIVE_COLOR = { 0.2384, 0.4621, 0.0015, 1 }

-- The prompt's action event (nil until the on-foot events are registered)
-- and what its text was last set to (false: hidden).
TCSeatEditor.eventId = nil
TCSeatEditor.shownText = false
-- The vehicle the key opens now, or nil.
TCSeatEditor.target = nil
TCSeatEditor.targetTimer = 0
-- The open set-up, or nil: { vehicle, added, offsets = { [seatIndex] =
-- {x, y, z} }, seatIndex, eventIds, axisInputs, holdTimes, layout (the
-- panel as last drawn), mouseX, mouseY, pressedId, mouseHold, looking }.
TCSeatEditor.session = nil

-- Pure (tested) -------------------------------------------------------------------------

-- An offset moved along one axis, within its limit.
function TCSeatEditor.stepOffset(offset, axis, amount, isAdded)
    local moved = { offset[1], offset[2], offset[3] }
    moved[axis] = moved[axis] + amount
    return TCPassengerSeats.clampOffset(moved, isAdded)
end

-- How far an axis held for heldMs (dt this frame) moves: a step on the
-- first frame, then nothing until the hold delay, then steadily.
function TCSeatEditor.getAxisMove(inputValue, heldMs, dt)
    if inputValue == 0 then
        return 0
    end
    local sign = inputValue > 0 and 1 or -1
    if heldMs <= 0 then
        return sign * TCSeatEditor.STEP
    end
    if heldMs < TCSeatEditor.HOLD_DELAY then
        return 0
    end
    return inputValue * TCSeatEditor.HOLD_SPEED * dt / 1000
end

-- An offset in whole centimetres, as the panel shows it.
function TCSeatEditor.toCentimetres(value)
    if value >= 0 then
        return math.floor(value * 100 + 0.5)
    end
    return -math.floor(-value * 100 + 0.5)
end

-- The vehicle the player at x, y, z on farmId can set up: the nearest
-- within reach whose seat's free to set up. getDistance(vehicle) gives
-- how far the player is from it.
function TCSeatEditor.findTarget(vehicles, farmId, getDistance)
    local best, bestDistance = nil, TCSeatEditor.REACH
    for _, vehicle in ipairs(vehicles) do
        if vehicle.spec_enterablePassenger ~= nil and vehicle.spec_enterable ~= nil then
            local distance = getDistance(vehicle)
            if distance ~= nil and distance <= bestDistance and
                    TheContractorSeatSetup.getProblem(vehicle, farmId) == nil then
                best, bestDistance = vehicle, distance
            end
        end
    end
    return best
end

-- Whether the added seat is the one being set up.
local function isAddedSeat(session)
    return session.added and session.seatIndex == TCPassengerSeats.getAddedSeatIndex(session.vehicle)
end

-- The panel, laid out from its bottom-left corner (x, y) in screen units;
-- width(px) and height(px) turn reference pixels into them. Returns
-- { x, y, w, h, texts = { { text, x, y, size, align, color, maxWidth } },
-- buttons = { { id, x, y, w, h, text, action | axis and sign, isPrimary } } },
-- the buttons the panel's clicks are tested against.
function TCSeatEditor.getLayout(session, x, y, width, height)
    local seatCount = TCPassengerSeats.getSeatCount(session.vehicle)
    local panelWidth = width(TCSeatEditor.PANEL_WIDTH)
    local padX, padY = width(TCSeatEditor.PADDING), height(TCSeatEditor.PADDING)
    local gapX = width(TCSeatEditor.GAP)
    local panelHeight = height(TCSeatEditor.PADDING * 2 + TCSeatEditor.TITLE_HEIGHT + TCSeatEditor.LINE_HEIGHT * 2 +
        TCSeatEditor.AXIS_ROW_HEIGHT * #TCSeatEditor.AXIS_ROWS + TCSeatEditor.GAP + TCSeatEditor.BUTTON_HEIGHT +
        TCSeatEditor.HINT_HEIGHT)
    local layout = { x = x, y = y, w = panelWidth, h = panelHeight, texts = {}, buttons = {} }
    local left, right = x + padX, x + panelWidth - padX
    local textSize = height(TCSeatEditor.TEXT_SIZE)
    local white, grey = { 1, 1, 1, 1 }, { 0.75, 0.75, 0.75, 1 }

    local function addText(text, textX, textY, size, align, color, maxWidth)
        table.insert(layout.texts, { text = text, x = textX, y = textY, size = size, align = align, color = color,
            maxWidth = maxWidth })
    end
    local function addButton(button)
        table.insert(layout.buttons, button)
    end

    -- Top down, each row's middle.
    local top = y + panelHeight - padY
    local rowHeight = height(TCSeatEditor.TITLE_HEIGHT)
    local middle = top - rowHeight * 0.5
    local closeSize = height(TCSeatEditor.BUTTON_HEIGHT - 4)
    local closeWidth = width(TCSeatEditor.BUTTON_HEIGHT - 4)
    addText(g_i18n:getText("tc_seatSetup_title"), left, middle, height(TCSeatEditor.TITLE_SIZE), "left", white,
        right - left - closeWidth - gapX)
    addButton({ id = "close", x = right - closeWidth, y = middle - closeSize * 0.5, w = closeWidth, h = closeSize,
        text = "X", action = "onCancel" })
    top = top - rowHeight

    rowHeight = height(TCSeatEditor.LINE_HEIGHT)
    middle = top - rowHeight * 0.5
    addText(session.vehicle:getName(), left, middle, textSize, "left", grey, right - left)
    top = top - rowHeight

    middle = top - rowHeight * 0.5
    local seatText
    if isAddedSeat(session) then
        seatText = g_i18n:getText("tc_seatSetup_addedSeat")
    else
        seatText = string.format(g_i18n:getText("tc_seatSetup_seat"), session.seatIndex, seatCount)
    end
    local nextWidth = width(110)
    if seatCount > 1 then
        local buttonHeight = height(TCSeatEditor.LINE_HEIGHT - 2)
        addButton({ id = "next", x = right - nextWidth, y = middle - buttonHeight * 0.5, w = nextWidth,
            h = buttonHeight, text = g_i18n:getText("tc_seatSetup_next"), action = "onNext" })
        addText(seatText, left, middle, textSize, "left", grey, right - left - nextWidth - gapX)
    else
        addText(seatText, left, middle, textSize, "left", grey, right - left)
    end
    top = top - rowHeight

    -- One row an axis: its label, then - value +.
    local offset = session.offsets[session.seatIndex] or { 0, 0, 0 }
    local stepWidth = width(TCSeatEditor.STEP_BUTTON_WIDTH)
    local valueWidth = width(TCSeatEditor.VALUE_WIDTH)
    rowHeight = height(TCSeatEditor.AXIS_ROW_HEIGHT)
    local buttonHeight = height(TCSeatEditor.BUTTON_HEIGHT)
    for _, row in ipairs(TCSeatEditor.AXIS_ROWS) do
        middle = top - rowHeight * 0.5
        local plusX = right - stepWidth
        local valueX = plusX - valueWidth
        local minusX = valueX - stepWidth
        addText(g_i18n:getText(row.key), left, middle, textSize, "left", white, minusX - left - gapX)
        addButton({ id = "minus" .. row.axis, x = minusX, y = middle - buttonHeight * 0.5, w = stepWidth,
            h = buttonHeight, text = "-", axis = row.axis, sign = -1 })
        addText(string.format("%+d cm", TCSeatEditor.toCentimetres(offset[row.axis])), valueX + valueWidth * 0.5,
            middle, textSize, "center", white, valueWidth)
        addButton({ id = "plus" .. row.axis, x = plusX, y = middle - buttonHeight * 0.5, w = stepWidth,
            h = buttonHeight, text = "+", axis = row.axis, sign = 1 })
        top = top - rowHeight
    end

    -- Reset, Remove seat (an added seat only), Save.
    top = top - height(TCSeatEditor.GAP)
    middle = top - buttonHeight * 0.5
    local actions = { { id = "reset", key = "tc_seatSetup_reset", action = "onReset" } }
    if isAddedSeat(session) then
        table.insert(actions, { id = "remove", key = "tc_seatSetup_remove", action = "onRemove" })
    end
    table.insert(actions, { id = "save", key = "tc_seatSetup_save", action = "onSave", isPrimary = true })
    local buttonWidth = (right - left - gapX * 2) / 3
    for index, action in ipairs(actions) do
        -- Save always sits on the right.
        local slot = action.isPrimary and 3 or index
        addButton({ id = action.id, x = left + (buttonWidth + gapX) * (slot - 1), y = middle - buttonHeight * 0.5,
            w = buttonWidth, h = buttonHeight, text = g_i18n:getText(action.key), action = action.action,
            isPrimary = action.isPrimary })
    end
    top = top - buttonHeight

    rowHeight = height(TCSeatEditor.HINT_HEIGHT)
    middle = top - rowHeight * 0.5
    addText(g_i18n:getText("tc_seatSetup_lookHint"), left, middle, height(TCSeatEditor.HINT_SIZE), "left", grey,
        right - left)
    return layout
end

-- The panel's button at posX, posY, or nil.
function TCSeatEditor.getButtonAt(layout, posX, posY)
    if layout == nil then
        return nil
    end
    for _, button in ipairs(layout.buttons) do
        if posX >= button.x and posX <= button.x + button.w and posY >= button.y and posY <= button.y + button.h then
            return button
        end
    end
    return nil
end

-- Whether posX, posY is on the panel.
function TCSeatEditor.isOnPanel(layout, posX, posY)
    return layout ~= nil and posX >= layout.x and posX <= layout.x + layout.w and posY >= layout.y and
        posY <= layout.y + layout.h
end

-- On this machine ---------------------------------------------------------------------

local function getReferenceNode(vehicle)
    local spec = vehicle.spec_enterable
    if spec ~= nil and spec.enterReferenceNode ~= nil then
        return spec.enterReferenceNode
    end
    return vehicle.rootNode
end

local function getDistanceFrom(x, y, z)
    return function(vehicle)
        if vehicle.isDeleted or vehicle.rootNode == nil then
            return nil
        end
        local vx, vy, vz = getWorldTranslation(getReferenceNode(vehicle))
        return MathUtil.vector3Length(x - vx, y - vy, z - vz)
    end
end

-- The local player if they're on foot, else nil.
local function getPlayerOnFoot()
    local player = g_localPlayer
    if player == nil or player.getCurrentVehicle == nil or player:getCurrentVehicle() ~= nil then
        return nil
    end
    return player
end

local function setShownText(text)
    local eventId = TCSeatEditor.eventId
    if eventId == nil or text == TCSeatEditor.shownText then
        return
    end
    TCSeatEditor.shownText = text
    if text then
        g_inputBinding:setActionEventText(eventId, text)
        g_inputBinding:setActionEventTextVisibility(eventId, true)
    else
        g_inputBinding:setActionEventTextVisibility(eventId, false)
    end
end

local function getSeat(session)
    local spec = session.vehicle.spec_enterablePassenger
    return spec ~= nil and spec.passengerSeats ~= nil and spec.passengerSeats[session.seatIndex] or nil
end

-- The mouse: the panel's while it's open, but for a right-button look.

-- Whether the mouse is the panel's now (no mouse look, cursor shown).
function TCSeatEditor.hasMouse()
    local session = TCSeatEditor.session
    return session ~= nil and not session.looking and not g_gui:getIsGuiVisible()
end

local function showCursor(isShown)
    if g_inputBinding.setShowMouseCursor ~= nil then
        g_inputBinding:setShowMouseCursor(isShown)
    end
end

-- The preview: the local player's look in the seat being set up.

function TCSeatEditor.onPreviewLoaded(_, loadingState, session)
    if session ~= TCSeatEditor.session then
        return
    end
    local seat = getSeat(session)
    if loadingState ~= HumanModelLoadingState.OK or seat == nil or seat.vehicleCharacter == nil then
        return
    end
    session.previewReady = true
    seat.vehicleCharacter:updateVisibility()
    seat.vehicleCharacter:setDirty(true)
    seat.vehicleCharacter:updateIKChains()
end

local function loadPreview(session)
    local seat = getSeat(session)
    local player = g_localPlayer
    local graphics = player ~= nil and player.graphicsComponent or nil
    local style = graphics ~= nil and graphics.getStyle ~= nil and graphics:getStyle() or nil
    session.previewReady = false
    if seat == nil or seat.vehicleCharacter == nil or seat.isUsed or style == nil then
        return
    end
    seat.tcPreview = true
    seat.vehicleCharacter:loadCharacter(style, nil, TCSeatEditor.onPreviewLoaded, session)
    session.previewModel = seat.vehicleCharacter.playerModel
end

local function unloadPreview(session)
    local seat = not session.vehicle.isDeleted and getSeat(session) or nil
    if seat ~= nil then
        seat.tcPreview = nil
        if seat.vehicleCharacter ~= nil and session.previewModel ~= nil and
                seat.vehicleCharacter.playerModel == session.previewModel then
            seat.vehicleCharacter:unloadCharacter()
        end
    end
    session.previewModel = nil
    session.previewReady = false
end

-- The bindable actions while it's open (none bound by default).

local function registerSessionActions(session)
    session.eventIds = {}
    g_inputBinding:beginActionEventsModification(PlayerInputComponent.INPUT_CONTEXT_NAME)
    for actionName in pairs(TCSeatEditor.AXES) do
        if InputAction[actionName] ~= nil then
            local _, eventId = g_inputBinding:registerActionEvent(InputAction[actionName], TCSeatEditor,
                TCSeatEditor.onAxis, false, true, true, true, actionName)
            if eventId ~= nil then
                g_inputBinding:setActionEventTextVisibility(eventId, false)
                table.insert(session.eventIds, eventId)
            end
        end
    end
    for actionName, method in pairs(TCSeatEditor.BUTTONS) do
        if InputAction[actionName] ~= nil then
            local _, eventId = g_inputBinding:registerActionEvent(InputAction[actionName], TCSeatEditor,
                TCSeatEditor[method], false, true, false, true)
            if eventId ~= nil then
                g_inputBinding:setActionEventTextVisibility(eventId, false)
                table.insert(session.eventIds, eventId)
            end
        end
    end
    g_inputBinding:endActionEventsModification()
end

local function removeSessionActions(session)
    if session.eventIds == nil or #session.eventIds == 0 then
        return
    end
    g_inputBinding:beginActionEventsModification(PlayerInputComponent.INPUT_CONTEXT_NAME)
    for _, eventId in ipairs(session.eventIds) do
        g_inputBinding:removeActionEvent(eventId)
    end
    g_inputBinding:endActionEventsModification()
    session.eventIds = {}
end

-- Opening and closing.

function TCSeatEditor.open(vehicle)
    local farmId = g_currentMission:getFarmId()
    if TCSeatEditor.session ~= nil or TheContractorSeatSetup.getProblem(vehicle, farmId) ~= nil then
        return false
    end
    local modelKey = TCPassengerSeats.getModelKey(vehicle)
    if modelKey == nil then
        return false
    end
    TCPassengerSeats.editingVehicle = vehicle

    local session = { vehicle = vehicle, modelKey = modelKey, seatIndex = 1, offsets = {}, axisInputs = {},
        holdTimes = {} }
    session.added = TCPassengerSeats.hasAddedSeat(vehicle)
    if TCPassengerSeats.getSeatCount(vehicle) == 0 then
        -- Added here for the preview; only sent on Save.
        if TCPassengerSeats.addSeat(vehicle) == nil then
            TCPassengerSeats.editingVehicle = nil
            return false
        end
        session.added = true
    end
    for seatIndex = 1, TCPassengerSeats.getSeatCount(vehicle) do
        session.offsets[seatIndex] = TCPassengerSeats.getOffset(vehicle, seatIndex)
    end

    TCSeatEditor.session = session
    registerSessionActions(session)
    loadPreview(session)
    showCursor(true)
    TCLog.info("TheContractor: setting up the passenger seat of '%s'", vehicle:getName())
    return true
end

-- Closes the set-up; the vehicle goes back to its saved setting (or the
-- one just asked for, once the server's answered).
function TCSeatEditor.close()
    local session = TCSeatEditor.session
    if session == nil then
        return
    end
    TCSeatEditor.session = nil
    unloadPreview(session)
    removeSessionActions(session)
    showCursor(false)
    TCPassengerSeats.editingVehicle = nil
    if not session.vehicle.isDeleted then
        TCPassengerSeats.forget(session.vehicle)
    end
    TCSeatEditor.shownText = nil
end

-- Callbacks.

function TCSeatEditor.onSetupAction()
    if TCSeatEditor.session ~= nil then
        TCSeatEditor.close()
        return
    end
    local vehicle = TCSeatEditor.target
    if vehicle == nil or g_gui:getIsGuiVisible() then
        return
    end
    TCSeatEditor.open(vehicle)
end

function TCSeatEditor.onCancel()
    TCSeatEditor.close()
end

function TCSeatEditor.onAxis(_, actionName, inputValue, callbackState)
    local session = TCSeatEditor.session
    if session ~= nil then
        session.axisInputs[callbackState or actionName] = inputValue
    end
end

function TCSeatEditor.onNext()
    local session = TCSeatEditor.session
    if session == nil then
        return
    end
    local count = TCPassengerSeats.getSeatCount(session.vehicle)
    if count <= 1 then
        return
    end
    unloadPreview(session)
    session.seatIndex = session.seatIndex % count + 1
    loadPreview(session)
end

function TCSeatEditor.onReset()
    local session = TCSeatEditor.session
    if session == nil then
        return
    end
    session.offsets[session.seatIndex] = { 0, 0, 0 }
    TCPassengerSeats.applyOffset(session.vehicle, session.seatIndex, session.offsets[session.seatIndex])
end

-- Takes the added seat out and saves that straight away (there's nothing
-- left to set up).
function TCSeatEditor.onRemove()
    local session = TCSeatEditor.session
    if session == nil or not isAddedSeat(session) then
        return
    end
    unloadPreview(session)
    TCSeatEditor.send(session, false)
    TCSeatEditor.close()
end

function TCSeatEditor.onSave()
    local session = TCSeatEditor.session
    if session == nil then
        return
    end
    TCSeatEditor.send(session, session.added)
    TCSeatEditor.close()
    g_currentMission:showBlinkingWarning(g_i18n:getText("tc_seatSetup_saved"), 2000)
end

function TCSeatEditor.send(session, added)
    local offsets = {}
    for seatIndex, offset in pairs(session.offsets) do
        offsets[seatIndex] = offset
    end
    g_client:getServerConnection():sendEvent(TCSeatSetupEvent.newRequest(session.vehicle, added, offsets))
end

-- TheContractor:mouseEvent: clicks on the panel's buttons, and the right
-- button held for looking round.
function TCSeatEditor.mouseEvent(posX, posY, isDown, isUp, button)
    local session = TCSeatEditor.session
    if session == nil or g_gui:getIsGuiVisible() then
        return
    end
    local rightButton = Input ~= nil and Input.MOUSE_BUTTON_RIGHT or 3
    local leftButton = Input ~= nil and Input.MOUSE_BUTTON_LEFT or 1
    if button == rightButton then
        if isDown and not session.looking then
            session.looking = true
            session.mouseHold = nil
            showCursor(false)
        elseif isUp and session.looking then
            session.looking = false
            showCursor(true)
        end
        return
    end
    if session.looking then
        return
    end
    session.mouseX, session.mouseY = posX, posY
    if button ~= leftButton then
        return
    end
    local pressed = TCSeatEditor.getButtonAt(session.layout, posX, posY)
    if isDown then
        session.pressedId = pressed ~= nil and pressed.id or nil
        if pressed ~= nil and pressed.axis ~= nil then
            session.mouseHold = { axis = pressed.axis, sign = pressed.sign, id = pressed.id, heldMs = 0 }
        end
    elseif isUp then
        session.mouseHold = nil
        local pressedId = session.pressedId
        session.pressedId = nil
        if pressed ~= nil and pressed.id == pressedId and pressed.action ~= nil then
            TCSeatEditor[pressed.action]()
        end
    end
end

-- Every frame (a machine with a client) ------------------------------------------------

local function moveAxis(session, axis, amount)
    session.offsets[session.seatIndex] = TCSeatEditor.stepOffset(session.offsets[session.seatIndex] or { 0, 0, 0 },
        axis, amount, isAddedSeat(session))
end

local function moveSeat(session, dt)
    local moved = false
    for actionName, axis in pairs(TCSeatEditor.AXES) do
        local inputValue = session.axisInputs[actionName] or 0
        session.axisInputs[actionName] = 0
        if inputValue == 0 then
            session.holdTimes[actionName] = nil
        else
            local heldMs = session.holdTimes[actionName] or 0
            local amount = TCSeatEditor.getAxisMove(inputValue, heldMs, dt)
            session.holdTimes[actionName] = heldMs + math.max(dt, 1)
            if amount ~= 0 then
                moveAxis(session, axis, amount)
                moved = true
            end
        end
    end
    -- A - or + button held down, while the mouse is still on it.
    local hold = session.mouseHold
    if hold ~= nil then
        local over = TCSeatEditor.getButtonAt(session.layout, session.mouseX or -1, session.mouseY or -1)
        if over ~= nil and over.id == hold.id then
            local amount = TCSeatEditor.getAxisMove(hold.sign, hold.heldMs, dt)
            hold.heldMs = hold.heldMs + math.max(dt, 1)
            if amount ~= 0 then
                moveAxis(session, hold.axis, amount)
                moved = true
            end
        end
    end
    if moved then
        TCPassengerSeats.applyOffset(session.vehicle, session.seatIndex, session.offsets[session.seatIndex])
    end
end

-- Whether the open set-up has to close: the vehicle's busy, gone or out of
-- reach, or the player's in something.
local function shouldClose(session)
    local player = getPlayerOnFoot()
    if player == nil or session.vehicle.isDeleted then
        return true
    end
    if TheContractorSeatSetup.getProblem(session.vehicle, g_currentMission:getFarmId()) ~= nil then
        return true
    end
    local x, y, z = player:getPosition()
    local distance = getDistanceFrom(x, y, z)(session.vehicle)
    return distance == nil or distance > TCSeatEditor.LEAVE_DISTANCE
end

function TCSeatEditor.update(dt)
    local session = TCSeatEditor.session
    if session ~= nil then
        if shouldClose(session) then
            TCSeatEditor.close()
        else
            if not g_gui:getIsGuiVisible() then
                moveSeat(session, dt)
            end
            local seat = getSeat(session)
            if session.previewReady and seat ~= nil and seat.vehicleCharacter ~= nil then
                seat.vehicleCharacter:updateVisibility()
                seat.vehicleCharacter:update(dt)
            end
            setShownText(g_i18n:getText("tc_seatSetup_cancel"))
            return
        end
    end

    TCSeatEditor.targetTimer = TCSeatEditor.targetTimer - dt
    if TCSeatEditor.targetTimer <= 0 then
        TCSeatEditor.targetTimer = TCSeatEditor.TARGET_INTERVAL
        local target = nil
        local player = getPlayerOnFoot()
        if player ~= nil and g_currentMission.vehicleSystem ~= nil then
            local x, y, z = player:getPosition()
            target = TCSeatEditor.findTarget(g_currentMission.vehicleSystem.vehicles, g_currentMission:getFarmId(),
                getDistanceFrom(x, y, z))
        end
        TCSeatEditor.target = target
    end
    local target = TCSeatEditor.target
    if target ~= nil and target.isDeleted then
        TCSeatEditor.target = nil
        target = nil
    end
    if target == nil then
        setShownText(false)
    elseif TCPassengerSeats.getSeatCount(target) == 0 then
        setShownText(g_i18n:getText("tc_seatSetup_promptAdd"))
    else
        setShownText(g_i18n:getText("tc_seatSetup_prompt"))
    end
end

-- The panel ----------------------------------------------------------------------------

local function drawText(text)
    if text.align == "center" then
        setTextAlignment(RenderText.ALIGN_CENTER)
    elseif text.align == "right" then
        setTextAlignment(RenderText.ALIGN_RIGHT)
    else
        setTextAlignment(RenderText.ALIGN_LEFT)
    end
    setTextColor(text.color[1], text.color[2], text.color[3], text.color[4])
    local shown = text.text
    if text.maxWidth ~= nil then
        shown = Utils.limitTextToWidth(shown, text.size, text.maxWidth, false, "...")
    end
    renderText(text.x, text.y, text.size, shown)
end

function TCSeatEditor.draw()
    local session = TCSeatEditor.session
    if session == nil then
        return
    end
    if g_gui:getIsGuiVisible() then
        session.layout = nil
        return
    end
    local hud = g_currentMission.hud
    if hud == nil or hud.speedMeter == nil then
        return
    end
    local scale = hud.speedMeter
    local function width(pixels) return scale:scalePixelToScreenWidth(pixels) end
    local function height(pixels) return scale:scalePixelToScreenHeight(pixels) end

    -- Bottom-left, above the minimap.
    local x = (g_safeFrameOffsetX or 0) + width(TCSeatEditor.MARGIN)
    local y = (g_safeFrameOffsetY or 0) + height(TCSeatEditor.MARGIN)
    if hud.ingameMap ~= nil and hud.ingameMap.getHeight ~= nil then
        y = y + hud.ingameMap:getHeight()
    end
    local layout = TCSeatEditor.getLayout(session, x, y, width, height)
    session.layout = layout

    local color = TCSeatEditor.PANEL_COLOR
    drawFilledRect(layout.x, layout.y, layout.w, layout.h, color[1], color[2], color[3], color[4])

    local hovered = not session.looking and
        TCSeatEditor.getButtonAt(layout, session.mouseX or -1, session.mouseY or -1) or nil
    local heldId = session.mouseHold ~= nil and session.mouseHold.id or nil
    setTextVerticalAlignment(RenderText.VERTICAL_ALIGN_MIDDLE)
    for _, button in ipairs(layout.buttons) do
        local fill = TCSeatEditor.BUTTON_COLOR
        if button.id == heldId or button.isPrimary then
            fill = TCSeatEditor.ACTIVE_COLOR
        elseif hovered ~= nil and hovered.id == button.id then
            fill = TCSeatEditor.BUTTON_HOVER_COLOR
        end
        drawFilledRect(button.x, button.y, button.w, button.h, fill[1], fill[2], fill[3], fill[4])
        if hovered ~= nil and hovered.id == button.id and button.isPrimary then
            -- Save lit a little brighter under the mouse.
            drawFilledRect(button.x, button.y, button.w, button.h, 1, 1, 1, 0.12)
        end
        setTextBold(button.isPrimary == true)
        drawText({ text = button.text, x = button.x + button.w * 0.5, y = button.y + button.h * 0.5,
            size = height(TCSeatEditor.TEXT_SIZE), align = "center", color = { 1, 1, 1, 1 },
            maxWidth = button.w - width(6) })
    end
    for index, text in ipairs(layout.texts) do
        setTextBold(index == 1)
        drawText(text)
    end

    setTextColor(1, 1, 1, 1)
    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextVerticalAlignment(RenderText.VERTICAL_ALIGN_TOP)
    setTextBold(false)
end

-- Registering --------------------------------------------------------------------------

-- Registered with the player's own action events on foot only, as
-- TCCustomizePrompt's. The event's id changes every time they're
-- registered, and an open set-up's actions go with them, so it closes.
function TCSeatEditor.registerAction(inputComponent, context)
    if InputAction.TC_SEAT_SETUP == nil or PlayerInputComponent.INPUT_CONTEXT_NAME == nil then
        return
    end
    local registering = g_inputBinding.registrationContext
    if context ~= nil or registering == nil or registering.name ~= PlayerInputComponent.INPUT_CONTEXT_NAME then
        return
    end
    if TCSeatEditor.session ~= nil then
        TCSeatEditor.session.eventIds = {}
        TCSeatEditor.close()
    end
    local _, eventId = g_inputBinding:registerActionEvent(InputAction.TC_SEAT_SETUP, TCSeatEditor,
        TCSeatEditor.onSetupAction, false, true, false, true)
    TCSeatEditor.eventId = eventId
    TCSeatEditor.shownText = false
    if eventId ~= nil then
        g_inputBinding:setActionEventTextPriority(eventId, GS_PRIO_VERY_HIGH)
        g_inputBinding:setActionEventTextVisibility(eventId, false)
    end
end

-- deleteMap and loadMap.
function TCSeatEditor.reset()
    if TCSeatEditor.session ~= nil then
        TCSeatEditor.session.eventIds = {}
        TCSeatEditor.close()
    end
    TCSeatEditor.eventId = nil
    TCSeatEditor.shownText = false
    TCSeatEditor.target = nil
    TCSeatEditor.targetTimer = 0
end

-- Mouse look held off while the panel has the mouse (a gamepad's look is
-- left alone). Wrapped on the class at source time, before any player
-- registers its look events, which take the handler then.
local function wrapLook(name)
    PlayerInputComponent[name] = Utils.overwrittenFunction(PlayerInputComponent[name],
        function(inputComponent, superFunc, actionName, inputValue, callbackState, isAnalog, isMouse, ...)
            if isMouse and TCSeatEditor.hasMouse() then
                return
            end
            return superFunc(inputComponent, actionName, inputValue, callbackState, isAnalog, isMouse, ...)
        end)
end

if PlayerInputComponent ~= nil and not PlayerInputComponent.tcSeatEditorHookInstalled then
    PlayerInputComponent.registerGlobalPlayerActionEvents = Utils.overwrittenFunction(
        PlayerInputComponent.registerGlobalPlayerActionEvents, function(inputComponent, superFunc, context, ...)
            superFunc(inputComponent, context, ...)
            if inputComponent.player ~= nil and inputComponent.player.isOwner then
                TCSeatEditor.registerAction(inputComponent, context)
            end
        end)
    if PlayerInputComponent.onInputLookLeftRight ~= nil then
        wrapLook("onInputLookLeftRight")
    end
    if PlayerInputComponent.onInputLookUpDown ~= nil then
        wrapLook("onInputLookUpDown")
    end
    PlayerInputComponent.tcSeatEditorHookInstalled = true
end
