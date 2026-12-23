-- The player's own name styles (241): which folders in modSettings' names/
-- count, what's read from them, and how the setting offers, saves and
-- syncs them.

local SETTINGS = "modSettings/FS25_TheContractor/"
local NAMES = SETTINGS .. "names/"

-- Marks a fake element's text as CDATA.
local CDATA = "<![CDATA["

local GOOD = {
    ["names.male"] = CDATA .. "\n        Zed\n        Bob Lee\n    ",
    ["names.female"] = CDATA .. "\r\nZoe\r\n",
    ["names.surnames"] = "Zapp, Zonk,\nZulu,",
}

-- folders: name -> names.xml's content (false: broken XML, "none": no file).
local function setup(folders, options)
    options = options or {}
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor", dir = "mod/" }
    g_currentModSettingsDirectory = SETTINGS
    world.texts.ui_on = "On"
    world.texts.ui_off = "Off"
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    Environment = { PERIODS_IN_YEAR = 12 }
    Enterable = {}
    g_currentMission.getIsServer = function() return options.isClient ~= true end

    getFiles = function(folder, callbackName, target)
        assertEquals(folder .. "/", NAMES)
        for _, file in ipairs(options.files or {}) do
            target[callbackName](target, file, false)
        end
        for name in pairs(folders) do
            target[callbackName](target, name, true)
        end
    end
    local function getContent(path)
        return folders[path:match("^" .. NAMES .. "(.+)/names%.xml$")]
    end
    fileExists = function(path)
        local content = getContent(path)
        return content ~= nil and content ~= "none"
    end
    loadXMLFile = function(_, path)
        return getContent(path) or 0
    end
    delete = function() end
    -- The engine's XML reading loses line breaks, except in CDATA.
    getXMLString = function(xmlFile, key)
        local text = xmlFile[key]
        if text == nil then
            return nil
        elseif text:sub(1, #CDATA) == CDATA then
            return text:sub(#CDATA + 1)
        end
        return (text:gsub("%s+", " "))
    end

    world:load("src/util/TCNames.lua")
    world:load("src/util/TCCustomNames.lua")
    world:load("src/business/Settings.lua")
    world:load("src/business/Worker.lua")
    world:load("src/business/Staff.lua")
    TCCustomNames.load()
    return world, TheContractorSettings.new()
end

local function getIndex(folderName)
    for i, key in ipairs(TheContractorSettings.NAME_STYLES) do
        if key == "custom:" .. folderName then
            return i
        end
    end
end

local function getOffered()
    return table.concat(TheContractorSettings.getCustomNameStyles(), "|")
end

test("a folder's names are read one per line in CDATA, or between commas, and trimmed", function()
    local world = setup({ Zeds = GOOD })
    local style = TCNames.STYLES["custom:Zeds"]
    assertEquals(table.concat(style.male, "|"), "Zed|Bob Lee")
    assertEquals(table.concat(style.female, "|"), "Zoe")
    assertEquals(table.concat(style.surnames, "|"), "Zapp|Zonk|Zulu")
    assertEquals(#world.warnings, 0)
end)

test("custom styles follow the built-in ones, sorted, without the example", function()
    setup({ beta = GOOD, Alpha = GOOD, Example = GOOD })
    assertEquals(getOffered(), "Alpha|beta")
    assertEquals(TheContractorSettings.NAME_STYLES[TheContractorSettings.NUM_BUILT_IN_NAME_STYLES], "all")
    local definition = TheContractorSettings.DEFINITIONS.nameStyle
    assertEquals(#definition.getTexts(), #definition.values)
    assertEquals(definition.getTexts()[getIndex("beta")], "beta")
end)

test("a folder that can't be used is skipped with a warning, the others kept", function()
    local world = setup({
        Good = GOOD,
        NoFile = "none",
        Broken = false,
        NoFirstNames = { ["names.surnames"] = "Zapp" },
        NoSurnames = { ["names.male"] = "Zed", ["names.surnames"] = " \n " },
    })
    assertEquals(getOffered(), "Good")
    assertEquals(#world.warnings, 4)
end)

test("a loose file in names/ is warned about", function()
    local world = setup({}, { files = { "names.xml" } })
    assertEquals(getOffered(), "")
    assertEquals(#world.warnings, 1)
end)

test("one list of first names is used for everyone", function()
    setup({ Zeds = { ["names.female"] = "Zoe", ["names.surnames"] = "Zapp" } })
    assertEquals(TCNames.generate("male", "custom:Zeds"), "Zoe Zapp")
    assertEquals(TCNames.generate("female", "custom:Zeds"), "Zoe Zapp")
end)

test("names too long to edit are left out, counting characters", function()
    local world = setup({ Zeds = {
        ["names.male"] = string.rep("é", 14) .. "," .. string.rep("z", 15),
        ["names.surnames"] = "Zapp," .. string.rep("z", 16),
    } })
    assertEquals(#TCNames.STYLES["custom:Zeds"].male, 1)
    assertEquals(#TCNames.STYLES["custom:Zeds"].surnames, 1)
    assertEquals(#world.warnings, 2)
    assertTrue(TCCustomNames.FIRST_NAME_MAX_LENGTH + 1 + TCCustomNames.SURNAME_MAX_LENGTH
        <= TheContractorStaff.NAME_MAX_LENGTH)
end)

test("Mixed never picks a custom style", function()
    setup({ Zeds = GOOD })
    for _ = 1, 300 do
        assertTrue(TheContractorSettings.getCustomNameStyle(TCNames.pickStyle("all")) == nil)
    end
end)

test("the style's saved by its folder's name, whatever's added before it", function()
    local _, settings = setup({ Zeds = GOOD })
    settings:set("nameStyle", getIndex("Zeds"))
    local xmlFile = {}
    settings:saveToXmlFile(xmlFile)

    local _, loaded = setup({ Alpha = GOOD, Zeds = GOOD })
    loaded:loadFromXMLFile(xmlFile)
    assertEquals(loaded:getNameStyle(), "custom:Zeds")
end)

test("with its folder gone names are the default's, and it's back when the folder is", function()
    local _, settings = setup({ Zeds = GOOD })
    settings:set("nameStyle", getIndex("Zeds"))
    local xmlFile = {}
    settings:saveToXmlFile(xmlFile)

    local world, loaded = setup({ Alpha = GOOD })
    loaded:loadFromXMLFile(xmlFile)
    assertEquals(loaded:getNameStyle(), "british")
    assertEquals(#world.warnings, 1)
    -- Another setting changed sends them all: that isn't picking a style.
    loaded:applyValues(loaded:copyValues())
    local savedAgain = {}
    loaded:saveToXmlFile(savedAgain)

    local _, restored = setup({ Zeds = GOOD })
    restored:loadFromXMLFile(savedAgain)
    assertEquals(restored:getNameStyle(), "custom:Zeds")
end)

test("picking another style forgets the missing one", function()
    local _, settings = setup({})
    settings:loadFromXMLFile({ ["TheContractor.settings.nameStyle#custom"] = "Zeds" })
    settings:set("nameStyle", 2)
    local xmlFile = {}
    settings:saveToXmlFile(xmlFile)
    assertEquals(xmlFile["TheContractor.settings.nameStyle#custom"], nil)
    assertEquals(xmlFile["TheContractor.settings.nameStyle#value"], 2)
end)

test("a joining client offers the server's styles, not its own", function()
    local world, settings = setup({ Alpha = GOOD, Zeds = GOOD })
    settings:set("nameStyle", getIndex("Zeds"))
    local stream = world:newStream()
    settings:writeInitialClientState(stream)

    local _, client = setup({ Mine = GOOD }, { isClient = true })
    assertEquals(getOffered(), "")
    client:readInitialClientState(stream)
    assertEquals(getOffered(), "Alpha|Zeds")
    assertEquals(client:getNameStyle(), "custom:Zeds")
end)

test("the shipped example has every list, with names that fit", function()
    setup({})
    local file = io.open("xml/exampleNames.xml", "r")
    local content = file:read("*a")
    file:close()
    for list, maxLength in pairs({ male = 14, female = 14, surnames = 15 }) do
        local text = content:match("<" .. list .. "><!%[CDATA%[(.-)%]%]></" .. list .. ">")
        local names, tooLong = TCCustomNames.parseNames(text, maxLength)
        assertTrue(#names > 1, list)
        assertEquals(#tooLong, 0)
    end
end)
