-- A settings toggle (a cloned vanilla BinaryOption) whose state is set from
-- code: its slider goes where the state says. Vanilla moves the slider a
-- step a frame from sliderState, only while the page updates, so a state set
-- with the menu closed (Right Ctrl+G, Right Ctrl+P) left it stepping off the
-- end and then stuck on the wrong side.

local function setup()
    local world = stubs.install()
    BinaryOptionElement = { STATE_LEFT = 1, STATE_RIGHT = 2, NUM_SLIDER_STATES = 6 }
    world:load("src/gui/TCSettingsMenu.lua")
end

-- vanilla's BinaryOptionElement stepping (setState, updateSelection, update),
-- on a 366-wide option with a 183-wide slider.
local function newOption()
    local option = {
        state = BinaryOptionElement.STATE_RIGHT,
        absSize = { 366, 40 },
        sliderState = 0,
        sliderMovingDirection = 0,
        sliderElement = { absSize = { 183, 40 }, x = 0 },
    }
    option.sliderDelta = (option.absSize[1] - option.sliderElement.absSize[1]) / BinaryOptionElement.NUM_SLIDER_STATES
    function option.sliderElement:setPosition(x) self.x = x end
    function option:setState(state)
        if state ~= self.state then
            self.state = state
            self.sliderMovingDirection = state == BinaryOptionElement.STATE_RIGHT and 1 or -1
        end
    end
    function option:update()
        if self.sliderMovingDirection ~= 0 then
            self.sliderState = self.sliderState + self.sliderMovingDirection
            if self.sliderState <= 0 or BinaryOptionElement.NUM_SLIDER_STATES <= self.sliderState then
                self.sliderMovingDirection = 0
            end
            self.sliderElement:setPosition(self.sliderDelta * self.sliderState)
        end
    end
    return option
end

local function frames(option)
    for _ = 1, 10 do
        option:update()
    end
end

local function assertSliderOn(option, state)
    local x = state == BinaryOptionElement.STATE_RIGHT and option.sliderDelta * BinaryOptionElement.NUM_SLIDER_STATES or 0
    assertNear(x, option.sliderElement.x, 0.001)
end

test("a state set with the menu closed puts the slider on its side", function()
    setup()
    local option = newOption()

    -- The key flips it while no frames run, then the menu opens.
    TCSettingsMenu.setOptionState(option, BinaryOptionElement.STATE_LEFT)
    frames(option)
    assertSliderOn(option, BinaryOptionElement.STATE_LEFT)

    -- A click in the menu then slides it across as vanilla does.
    option:setState(BinaryOptionElement.STATE_RIGHT)
    frames(option)
    assertSliderOn(option, BinaryOptionElement.STATE_RIGHT)
end)

test("two states set before a frame leave the slider on the last one's side", function()
    setup()
    local option = newOption()
    TCSettingsMenu.setOptionState(option, BinaryOptionElement.STATE_LEFT)
    TCSettingsMenu.setOptionState(option, BinaryOptionElement.STATE_RIGHT)
    frames(option)
    assertSliderOn(option, BinaryOptionElement.STATE_RIGHT)
    TCSettingsMenu.setOptionState(option, BinaryOptionElement.STATE_LEFT)
    frames(option)
    assertSliderOn(option, BinaryOptionElement.STATE_LEFT)
end)

test("a multi option, with no slider, just takes the state", function()
    setup()
    local option = { state = 1 }
    function option:setState(state) self.state = state end
    TCSettingsMenu.setOptionState(option, 3)
    assertEquals(3, option.state)
end)
