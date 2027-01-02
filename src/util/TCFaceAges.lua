-- Face ages: the youngest age each face a look can be rolled with
-- (TCWorkerAppearance.getFaces) can pass for, so a young worker isn't
-- given an old face. MIN_AGES is set by hand in the face ages dev dialog
-- (tcDebug faceAges, TCFaceAgeDialog), which writes it to the log as a Lua
-- table to paste in here. A face that isn't in it (or another mod's model)
-- has no minimum. TCWorkerAppearance.roll leaves out the faces too old
-- for the person it's rolling for.
--
-- The dialog's ages are kept here for the session (starting from
-- MIN_AGES), so closing the dialog and opening it again carries on.
-- Nothing is saved or synced: a testing tool on the machine it's opened on.

TCFaceAges = {}

TCFaceAges.MIN_AGE = 16
TCFaceAges.MAX_AGE = 99

-- By player model xml, then face name.
TCFaceAges.MIN_AGES = {
    ["dataS/character/playerM/playerM.xml"] = { -- male
        ["headNPCQG01"] = 50,
        ["head07"] = 45,
        ["headFisherman01"] = 50,
        ["fisherman"] = 50,
        ["QG01"] = 50,
        -- FS25_AdditionalFaces'.
        ["tc_tchead01"] = 35,
        ["tc_tchead05"] = 30,
        ["tc_tchead09"] = 50,
        ["tc_tchead10"] = 50,
    },
}

-- The youngest age a face can be rolled for, or nil for any age.
function TCFaceAges.getMinAge(model, faceName)
    local faces = TCFaceAges.MIN_AGES[model]
    return faces ~= nil and faces[faceName] or nil
end

-- Whether a face may be rolled for someone of `age` (nil: any face).
function TCFaceAges.isFaceAllowed(model, faceName, age)
    local minAge = TCFaceAges.getMinAge(model, faceName)
    return age == nil or minAge == nil or age >= minAge
end

-- The dialog's ages this session, by face key: filled from MIN_AGES the
-- first time the dialog opens (ages is nil until then).
TCFaceAges.ages = nil

-- A face's key: the model it's on and its name (two models can have a face
-- of the same name).
function TCFaceAges.getKey(face)
    return face.model .. "|" .. face.faceName
end

-- The age typed in the box: a whole number from MIN_AGE to MAX_AGE, or
-- nothing (blank, which clears it). Returns the age (nil for blank) and
-- whether the text was valid.
function TCFaceAges.parseAge(text)
    text = text ~= nil and text:match("^%s*(.-)%s*$") or ""
    if text == "" then
        return nil, true
    end
    local age = tonumber(text)
    if age == nil or age ~= math.floor(age) or age < TCFaceAges.MIN_AGE or age > TCFaceAges.MAX_AGE then
        return nil, false
    end
    return age, true
end

-- MIN_AGES into the dialog's ages, the first time it opens this session.
function TCFaceAges.startSession()
    if TCFaceAges.ages ~= nil then
        return
    end
    TCFaceAges.ages = {}
    for model, faces in pairs(TCFaceAges.MIN_AGES) do
        for faceName, age in pairs(faces) do
            TCFaceAges.ages[TCFaceAges.getKey({ model = model, faceName = faceName })] = age
        end
    end
end

function TCFaceAges.getAge(face)
    return TCFaceAges.ages[TCFaceAges.getKey(face)]
end

function TCFaceAges.setAge(face, age)
    TCFaceAges.ages[TCFaceAges.getKey(face)] = age
end

-- The log lines: a Lua table of every face, model by model in the faces'
-- order, a face with no age as a comment so the gaps show. Returns the
-- lines and how many faces have an age.
function TCFaceAges.getLogLines(faces)
    local lines = { "TheContractor face ages:", "TCFaceAges.MIN_AGES = {" }
    local count = 0
    local currentModel = nil
    for _, face in ipairs(faces) do
        if face.model ~= currentModel then
            if currentModel ~= nil then
                table.insert(lines, "    },")
            end
            currentModel = face.model
            table.insert(lines, string.format("    [%q] = { -- %s", face.model, tostring(face.gender)))
        end
        local age = TCFaceAges.getAge(face)
        if age ~= nil then
            count = count + 1
            table.insert(lines, string.format("        [%q] = %d,", face.faceName, age))
        else
            table.insert(lines, string.format("        -- [%q] = nil,", face.faceName))
        end
    end
    if currentModel ~= nil then
        table.insert(lines, "    },")
    end
    table.insert(lines, "}")
    return lines, count
end
