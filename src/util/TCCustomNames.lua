-- The player's own name styles (241): one per folder in
-- modSettings/FS25_TheContractor/names/, the folder's name being the
-- style's, with its names in names.xml:
--
--   <names>
--       <male><![CDATA[...]]></male>, and the same for <female> and <surnames>
--   </names>
--
-- One name per line in each. The CDATA matters: without it the engine's
-- XML reading loses the line breaks and a list is one long name (commas
-- between names work either way). XML because the game has no way to read
-- a text file: io.open and createFile only write.
--
-- Names are rolled on the server, so it's the server's folders that count.
-- They're read as the map loads, and a joining client is sent the styles'
-- names only, for the setting's options (TheContractorSettings:
-- writeInitialClientState). A folder we can't use is skipped with a warning.

TCCustomNames = {}

TCCustomNames.FOLDER = "names/"
TCCustomNames.FILENAME = "names.xml"
-- Written on every load to copy from, never a style itself.
TCCustomNames.EXAMPLE_FOLDER = "Example"
TCCustomNames.EXAMPLE_SOURCE = "xml/exampleNames.xml"

-- With the space between, these fit TheContractorStaff.NAME_MAX_LENGTH.
TCCustomNames.FIRST_NAME_MAX_LENGTH = 14
TCCustomNames.SURNAME_MAX_LENGTH = 15

-- g_currentModSettingsDirectory is only set while the mod's scripts are
-- being sourced, so it's captured here rather than read later.
TCCustomNames.settingsDir = g_currentModSettingsDirectory

function TCCustomNames.getFolder()
    if TCCustomNames.settingsDir == nil then
        return nil
    end
    return TCCustomNames.settingsDir .. TCCustomNames.FOLDER
end

-- Makes names/ with the example in it (TCCompanyLogo.createSettingsFolder).
function TCCustomNames.seedExample()
    local folder = TCCustomNames.getFolder()
    if folder == nil then
        return
    end
    createFolder(folder)
    local exampleDir = folder .. TCCustomNames.EXAMPLE_FOLDER .. "/"
    createFolder(exampleDir)
    if copyFile ~= nil then
        copyFile(Utils.getFilename(TCCustomNames.EXAMPLE_SOURCE, TheContractor.dir),
            exampleDir .. TCCustomNames.FILENAME, true)
    end
end

-- The folders in names/ (the example aside) and any loose files, sorted.
function TCCustomNames.listFolder(folder)
    local folders, files = {}, {}
    if getFiles == nil then
        return folders, files
    end
    local target = {
        onFile = function(_, filename, isDirectory)
            if filename:sub(1, 1) == "." then
                return
            end
            if not isDirectory then
                table.insert(files, filename)
            elseif filename:lower() ~= TCCustomNames.EXAMPLE_FOLDER:lower() then
                table.insert(folders, filename)
            end
        end,
    }
    getFiles((folder:gsub("/$", "")), "onFile", target)
    table.sort(folders, function(a, b)
        return a:lower() < b:lower()
    end)
    table.sort(files)
    return folders, files
end

-- Characters, not bytes.
local function getLength(text)
    local _, continuationBytes = text:gsub("[\128-\191]", "")
    return #text - continuationBytes
end

-- The names in a list's text, and any too long to use.
function TCCustomNames.parseNames(text, maxLength)
    local names, tooLong = {}, {}
    for entry in (text or ""):gmatch("[^\r\n,]+") do
        local name = entry:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
        if name ~= "" then
            if getLength(name) <= maxLength then
                table.insert(names, name)
            else
                table.insert(tooLong, name)
            end
        end
    end
    return names, tooLong
end

-- A names.xml's { male, female, surnames }, or nil and why not.
function TCCustomNames.readFile(filename)
    if not fileExists(filename) then
        return nil, string.format("it has no %s", TCCustomNames.FILENAME)
    end
    local xmlFile = loadXMLFile("TheContractorNames", filename)
    if xmlFile == nil or xmlFile == 0 then
        return nil, string.format("its %s isn't valid XML", TCCustomNames.FILENAME)
    end
    local male, longMale = TCCustomNames.parseNames(getXMLString(xmlFile, "names.male"),
        TCCustomNames.FIRST_NAME_MAX_LENGTH)
    local female, longFemale = TCCustomNames.parseNames(getXMLString(xmlFile, "names.female"),
        TCCustomNames.FIRST_NAME_MAX_LENGTH)
    local surnames, longSurnames = TCCustomNames.parseNames(getXMLString(xmlFile, "names.surnames"),
        TCCustomNames.SURNAME_MAX_LENGTH)
    delete(xmlFile)

    for _, tooLong in ipairs({ longMale, longFemale, longSurnames }) do
        -- Most likely the CDATA has gone, so say where: the start is enough.
        for _, name in ipairs(tooLong) do
            TCLog.warning("The Contractor: '%s' in %s is too long and won't be used (first names up to %d characters, surnames up to %d). Is each name on its own line, with <![CDATA[ and ]]> still around the list?",
                #name > 60 and name:sub(1, 60) .. "..." or name, filename, TCCustomNames.FIRST_NAME_MAX_LENGTH,
                TCCustomNames.SURNAME_MAX_LENGTH)
        end
    end
    if #male == 0 and #female == 0 then
        return nil, string.format("its %s has no usable first names (<male> or <female>)", TCCustomNames.FILENAME)
    end
    if #surnames == 0 then
        return nil, string.format("its %s has no usable <surnames>", TCCustomNames.FILENAME)
    end
    -- Only one list filled in: it's for everyone.
    return {
        male = #male > 0 and male or female,
        female = #female > 0 and female or male,
        surnames = surnames,
    }
end

-- Every usable style: { { name, names = { male, female, surnames } } }.
function TCCustomNames.readStyles()
    local styles = {}
    local folder = TCCustomNames.getFolder()
    if folder == nil then
        return styles
    end
    local folders, files = TCCustomNames.listFolder(folder)
    for _, file in ipairs(files) do
        TCLog.warning("The Contractor: %s%s ignored: a name style is a folder with a %s in it", folder, file,
            TCCustomNames.FILENAME)
    end
    for _, name in ipairs(folders) do
        local names, problem = TCCustomNames.readFile(folder .. name .. "/" .. TCCustomNames.FILENAME)
        if names ~= nil then
            table.insert(styles, { name = name, names = names })
            TCLog.info("TheContractor: name style '%s' has %d male and %d female first name(s) and %d surname(s)",
                name, #names.male, #names.female, #names.surnames)
        else
            TCLog.warning("The Contractor: name style folder %s%s ignored: %s", folder, name, problem)
        end
    end
    return styles
end

-- Every machine at loadMap, before the settings are made. A client starts
-- with none and gets the server's as it joins.
function TCCustomNames.load()
    for key in pairs(TCNames.STYLES) do
        if TheContractorSettings.getCustomNameStyle(key) ~= nil then
            TCNames.STYLES[key] = nil
        end
    end
    local styleNames = {}
    if g_currentMission:getIsServer() then
        for _, style in ipairs(TCCustomNames.readStyles()) do
            TCNames.STYLES[TheContractorSettings.CUSTOM_NAME_STYLE_PREFIX .. style.name] = style.names
            table.insert(styleNames, style.name)
        end
    end
    TheContractorSettings.setCustomNameStyles(styleNames)
end
