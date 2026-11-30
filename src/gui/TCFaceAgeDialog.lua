-- Face ages dialog (tcDebug faceAges): steps through every face a worker's
-- look can be rolled with (TCWorkerAppearance.getFaces), one at a time, as
-- a portrait framed on the face, with a box under it for the youngest age
-- that face can pass for. Type an age (or leave it blank for none) and
-- press Enter: it's kept and the next face comes up, the box ready again.
-- Log ages writes them all to log.txt as a Lua table (TCFaceAges), and so
-- does finishing the last face or closing with anything new since the
-- last log. The boxes start from the ages in use (TCFaceAges.MIN_AGES),
-- and what's typed is kept for the session (TCFaceAges.ages), so closing
-- and opening again carries on where it left off.
--
-- A testing tool, so its texts are plain English like tcDebug's, not l10n.
-- Local only: nothing is sent, saved or synced. Its portrait is a
-- TCWorkerPortrait of its own; the menu's is closed while the console's
-- open, so there's only ever one in the world.

TCFaceAgeDialog = {}
local TCFaceAgeDialog_mt = Class(TCFaceAgeDialog, MessageDialog)

-- Closer than the People tab's head-and-shoulders: the face fills the box.
TCFaceAgeDialog.CAMERA_POSITION = { 0, 1.62, 0.6 }

function TCFaceAgeDialog.register()
    local dialog = TCFaceAgeDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCFaceAgeDialog.xml", "TCFaceAgeDialog", dialog)
    TCFaceAgeDialog.INSTANCE = dialog
end

function TCFaceAgeDialog.registerConsoleCommands()
    TCConsole.register("debug", "faceAges", {
        description = "Step through every face workers' looks are rolled with and set the youngest age each can pass for; the ages go to the log",
        serverOnly = false,
        run = function()
            if not TCFaceAgeDialog.show() then
                return "The face ages dialog isn't loaded on this machine."
            end
            return "Opened the face ages dialog. Close the console to use it."
        end,
    })
end

function TCFaceAgeDialog.show()
    if TCFaceAgeDialog.INSTANCE == nil or g_gui == nil then
        return false
    end
    g_gui:showDialog("TCFaceAgeDialog")
    return true
end

function TCFaceAgeDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCFaceAgeDialog_mt)

    self.faces = {}
    -- Kept between opens, so it carries on at the same face.
    self.faceIndex = 1
    -- Looks built so far, by face key (false: couldn't be built).
    self.looks = {}
    -- Ages changed since they were last logged.
    self.isDirty = false
    -- Set on Enter: the box starts editing again on the next update, once
    -- the key that ended it has been dealt with.
    self.isEditPending = false
    self.portrait = nil

    return self
end

function TCFaceAgeDialog:onGuiSetupFinished()
    TCFaceAgeDialog:superClass().onGuiSetupFinished(self)

    self.counterText = self:getDescendantById("counterText")
    self.faceText = self:getDescendantById("faceText")
    self.portraitRender = self:getDescendantById("portraitRender")
    self.ageInput = self:getDescendantById("ageInput")
    self.statusText = self:getDescendantById("statusText")
end

function TCFaceAgeDialog:onOpen()
    TCFaceAgeDialog:superClass().onOpen(self)

    if self.portrait == nil then
        self.portrait = TCWorkerPortrait.new(self.portraitRender, TCFaceAgeDialog.CAMERA_POSITION)
    end

    TCFaceAges.startSession()
    self.faces = TCWorkerAppearance.getFaces()
    self.faceIndex = math.max(1, math.min(self.faceIndex, #self.faces))
    self:setStatus("Type the youngest age this face can pass for (blank for none) and press Enter.")
    self:showFace()
    self.isEditPending = #self.faces > 0
end

function TCFaceAgeDialog:onClose()
    -- Whatever's in the box counts, as if Enter had been pressed.
    self:commitInput()
    if self.isDirty then
        self:logAges()
    end
    if self.ageInput.forcePressed then
        self.ageInput:setForcePressed(false)
    end
    self.isEditPending = false

    TCFaceAgeDialog:superClass().onClose(self)

    if self.portrait ~= nil then
        self.portrait:destroy()
    end
end

function TCFaceAgeDialog:update(dt)
    TCFaceAgeDialog:superClass().update(self, dt)

    if self.portrait ~= nil then
        self.portrait:update(dt)
    end
    if self.isEditPending then
        self.isEditPending = false
        self:startEditing()
    end
end

function TCFaceAgeDialog:startEditing()
    if self.ageInput.forcePressed then
        return
    end
    FocusManager:setFocus(self.ageInput)
    self.ageInput.blockTime = 0
    self.ageInput:onFocusActivate()
end

function TCFaceAgeDialog:setStatus(text)
    self.statusText:setText(text)
end

function TCFaceAgeDialog:getFace()
    return self.faces[self.faceIndex]
end

function TCFaceAgeDialog:getLook(face)
    local key = TCFaceAges.getKey(face)
    if self.looks[key] == nil then
        self.looks[key] = TCWorkerAppearance.getFaceLook(face.model, face.faceName) or false
    end
    return self.looks[key] or nil
end

function TCFaceAgeDialog:showFace()
    local face = self:getFace()
    if face == nil then
        self.counterText:setText("No faces found")
        self.faceText:setText("")
        self.ageInput:setText("")
        self.portrait:setWorker(nil)
        return
    end

    self.counterText:setText(string.format("Face %d of %d", self.faceIndex, #self.faces))
    local modelName = face.model:match("([^/\\]+)$") or face.model
    self.faceText:setText(string.format("%s  -  %s  -  %s", tostring(face.gender), modelName, face.faceName))

    local age = TCFaceAges.getAge(face)
    self.ageInput:setText(age ~= nil and tostring(age) or "")

    local key = TCFaceAges.getKey(face)
    local look = self:getLook(face)
    if look == nil then
        self.portrait:setWorker(nil)
        self:setStatus("This face couldn't be made into a look, so there's no portrait. Its age still counts.")
    else
        self.portrait:setWorker({ id = key, name = face.faceName, appearance = look }, key)
    end
end

-- Keeps the box's age for the face shown. False (and says why) if what's
-- typed isn't an age.
function TCFaceAgeDialog:commitInput()
    local face = self:getFace()
    if face == nil then
        return true
    end
    local age, isValid = TCFaceAges.parseAge(self.ageInput:getText())
    if not isValid then
        self:setStatus(string.format("Type a whole number from %d to %d, or leave it blank for none.",
            TCFaceAges.MIN_AGE, TCFaceAges.MAX_AGE))
        return false
    end
    if TCFaceAges.getAge(face) ~= age then
        TCFaceAges.setAge(face, age)
        self.isDirty = true
    end
    return true
end

function TCFaceAgeDialog:moveBy(step)
    if not self:commitInput() then
        return false
    end
    local index = self.faceIndex + step
    if index < 1 then
        self:setStatus("This is the first face.")
        return false
    end
    if index > #self.faces then
        self:logAges()
        if TCLog.enabled then
            self:setStatus("That was the last face, and the ages are in log.txt. Back closes.")
        end
        return false
    end
    self.faceIndex = index
    self:setStatus("")
    self:showFace()
    return true
end

function TCFaceAgeDialog:logAges()
    local lines, count = TCFaceAges.getLogLines(self.faces)
    for _, line in ipairs(lines) do
        TCLog.info("%s", line)
    end
    self.isDirty = false
    if not TCLog.enabled then
        self:setStatus("The detailed log is off, so nothing was written: turn it on with tcLog and log again.")
        return
    end
    self:setStatus(string.format("Logged %d of %d faces with an age to log.txt.", count, #self.faces))
end

-- Enter in the box: keep the age and go to the next face, the box ready
-- for the next one. A wrong age stays in the box to be put right.
function TCFaceAgeDialog:onEnterPressed()
    self:moveBy(1)
    self.isEditPending = true
end

function TCFaceAgeDialog:onEscPressed()
end

function TCFaceAgeDialog:onClickOk()
    self:moveBy(1)
    self.isEditPending = true
    return false
end

function TCFaceAgeDialog:onClickPrevious()
    self:moveBy(-1)
    self.isEditPending = true
    return false
end

function TCFaceAgeDialog:onClickLog()
    if self:commitInput() then
        self:logAges()
    end
    return false
end

function TCFaceAgeDialog:onClickBack()
    self:close()
    return false
end
