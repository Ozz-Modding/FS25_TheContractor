-- Face ages (tcDebug faceAges): which faces are listed, reading the typed
-- age, the ages kept and logged, and which faces a person's age allows.

local function faceConfig(names, possible)
    local items = {}
    for i, name in ipairs(names) do
        items[i] = { name = name }
    end
    return {
        items = items,
        getPossibleItemIndices = function()
            return possible
        end,
    }
end

local function setup()
    local world = stubs.install()
    Enterable = {}
    world:load("src/util/TCWorkerAppearance.lua")
    world:load("src/util/TCFaceAges.lua")
    TCFaceAges.MIN_AGES = {}
    TCFaceAges.ages = nil
    TCFaceAges.startSession()

    -- Two models, the female one with a face roll() can't pick, and a
    -- third whose configuration never loaded.
    PlayerSystem = {
        PLAYER_STYLES = {
            { gender = "male", style = { xmlFilename = "male.xml", isConfigurationLoaded = true,
                configs = { face = faceConfig({ "face01", "face02" }, { 1, 2 }) } } },
            { gender = "female", style = { xmlFilename = "female.xml", isConfigurationLoaded = true,
                configs = { face = faceConfig({ "face01", "hidden", "face03" }, { 1, 3 }) } } },
            { gender = "male", style = { xmlFilename = "broken.xml", isConfigurationLoaded = false,
                configs = { face = faceConfig({ "face01" }, { 1 }) } } },
        },
    }
    return world
end

test("every rollable face of every loaded model is listed, keyed by model and name", function()
    setup()
    local faces = TCWorkerAppearance.getFaces()

    assertEquals(#faces, 4)
    assertEquals(faces[1].model, "male.xml")
    assertEquals(faces[1].faceName, "face01")
    assertEquals(faces[1].gender, "male")
    assertEquals(faces[3].model, "female.xml")
    assertEquals(faces[4].faceName, "face03")
    assertTrue(TCFaceAges.getKey(faces[1]) ~= TCFaceAges.getKey(faces[3]), "same face name, different model")
end)

test("an age is a whole number in range, blank clears it", function()
    setup()
    local age, isValid = TCFaceAges.parseAge(" 35 ")
    assertEquals(age, 35)
    assertTrue(isValid)

    age, isValid = TCFaceAges.parseAge("")
    assertEquals(age, nil)
    assertTrue(isValid, "blank is no minimum")

    for _, text in ipairs({ "abc", "34.5", tostring(TCFaceAges.MIN_AGE - 1), tostring(TCFaceAges.MAX_AGE + 1) }) do
        age, isValid = TCFaceAges.parseAge(text)
        assertEquals(age, nil, text)
        assertTrue(not isValid, text .. " is refused")
    end
end)

test("the log counts only the faces given an age, and clearing one takes it out", function()
    setup()
    local faces = TCWorkerAppearance.getFaces()
    TCFaceAges.setAge(faces[1], 40)
    TCFaceAges.setAge(faces[4], 25)

    local _, count = TCFaceAges.getLogLines(faces)
    assertEquals(count, 2)
    assertEquals(TCFaceAges.getAge(faces[1]), 40)
    assertEquals(TCFaceAges.getAge(faces[3]), nil, "female face01 isn't male face01")

    TCFaceAges.setAge(faces[1], nil)
    _, count = TCFaceAges.getLogLines(faces)
    assertEquals(count, 1)
end)

test("the logged table is Lua that reads back as the ages set", function()
    setup()
    local faces = TCWorkerAppearance.getFaces()
    TCFaceAges.setAge(faces[2], 50)
    TCFaceAges.setAge(faces[3], 30)

    local lines = TCFaceAges.getLogLines(faces)
    -- The first line is the heading; the rest is the table to paste in.
    table.remove(lines, 1)
    local chunk = loadstring("local TCFaceAges = {}\n" .. table.concat(lines, "\n") .. "\nreturn TCFaceAges.MIN_AGES")
    local map = chunk()

    assertEquals(map["male.xml"]["face02"], 50)
    assertEquals(map["male.xml"]["face01"], nil)
    assertEquals(map["female.xml"]["face01"], 30)
    assertEquals(map["female.xml"]["face03"], nil)
end)

test("a face is allowed only from its minimum age, and any face with no age given", function()
    setup()
    TCFaceAges.MIN_AGES = { ["male.xml"] = { face02 = 45 } }

    assertTrue(not TCFaceAges.isFaceAllowed("male.xml", "face02", 44), "too young")
    assertTrue(TCFaceAges.isFaceAllowed("male.xml", "face02", 45), "at the minimum")
    assertTrue(TCFaceAges.isFaceAllowed("male.xml", "face02", nil), "no age (a farmer)")
    assertTrue(TCFaceAges.isFaceAllowed("male.xml", "face01", 18), "face with no minimum")
    assertTrue(TCFaceAges.isFaceAllowed("female.xml", "face02", 18), "same name on another model")
end)

test("the dialog starts from the ages in use, and keeps the session's changes", function()
    setup()
    TCFaceAges.MIN_AGES = { ["male.xml"] = { face02 = 45 } }
    TCFaceAges.ages = nil
    TCFaceAges.startSession()
    local faces = TCWorkerAppearance.getFaces()

    assertEquals(TCFaceAges.getAge(faces[2]), 45)
    assertEquals(TCFaceAges.getAge(faces[1]), nil)

    TCFaceAges.setAge(faces[2], nil)
    TCFaceAges.startSession()
    assertEquals(TCFaceAges.getAge(faces[2]), nil, "a cleared age stays cleared on reopening")
end)
