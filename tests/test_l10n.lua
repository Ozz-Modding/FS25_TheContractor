-- languages/l10n_*.xml: each key once, and every translation has exactly
-- the English file's keys. The game quietly keeps one of two texts with
-- the same name, so a reused key shows the wrong text (or breaks a
-- string.format) with no error at load; a key missing from a translation
-- falls back to nothing useful, and one the English file has dropped is
-- dead weight that nobody will ever update.

local isWindows = package.config:sub(1, 1) == "\\"

local function readFile(path)
    local file = io.open(path, "r")
    assert(file ~= nil, "can't open " .. path)
    local content = file:read("*a")
    file:close()
    return content
end

-- name -> text, plus the names in file order (duplicates included).
local function loadTexts(path)
    local texts, names = {}, {}
    for name, text in readFile(path):gmatch("<text%s+name=\"([^\"]+)\"%s+text=\"([^\"]*)\"") do
        texts[name] = text
        table.insert(names, name)
    end
    return texts, names
end

-- Every languages/l10n_<code>.xml but English.
local function getTranslationPaths()
    local command = isWindows and "dir /b languages\\l10n_*.xml" or "ls languages"
    local pipe = io.popen(command)
    assert(pipe ~= nil, "can't list languages/")
    local paths = {}
    for fileName in pipe:lines() do
        fileName = fileName:gsub("%s+$", "")
        if fileName:find("^l10n_%a+%.xml$") ~= nil and fileName ~= "l10n_en.xml" then
            table.insert(paths, "languages/" .. fileName)
        end
    end
    pipe:close()
    table.sort(paths)
    return paths
end

-- The string.format conversions in a text, in order ("%s %d %%"), so a
-- translation that drops, adds or reorders one is caught.
local function getFormatSpecifiers(text)
    local specifiers = {}
    local position = 1
    while true do
        local start = text:find("%", position, true)
        if start == nil then
            break
        end
        if text:sub(start + 1, start + 1) == "%" then
            table.insert(specifiers, "%%")
            position = start + 2
        else
            local spec = text:match("^%-?[%d%.]*[sdifgxq]", start + 1)
            if spec ~= nil then
                table.insert(specifiers, "%" .. spec)
                position = start + 1 + #spec
            else
                position = start + 1
            end
        end
    end
    return table.concat(specifiers, " ")
end

local function findDuplicates(names)
    local seen, duplicates = {}, {}
    for _, name in ipairs(names) do
        if seen[name] then
            table.insert(duplicates, name)
        end
        seen[name] = true
    end
    return table.concat(duplicates, ", ")
end

test("no text key is defined twice", function()
    local _, names = loadTexts("languages/l10n_en.xml")
    assertEquals(findDuplicates(names), "")
end)

test("there are translations to check", function()
    assertTrue(#getTranslationPaths() > 0, "no languages/l10n_*.xml besides English")
end)

test("no translation defines a key twice", function()
    for _, path in ipairs(getTranslationPaths()) do
        local _, names = loadTexts(path)
        assertEquals(findDuplicates(names), "", path)
    end
end)

test("every translation has every English key and no others", function()
    local english, englishNames = loadTexts("languages/l10n_en.xml")
    for _, path in ipairs(getTranslationPaths()) do
        local texts, names = loadTexts(path)
        local missing, extra = {}, {}
        for _, name in ipairs(englishNames) do
            if texts[name] == nil then
                table.insert(missing, name)
            end
        end
        for _, name in ipairs(names) do
            if english[name] == nil then
                table.insert(extra, name)
            end
        end
        assertEquals(table.concat(missing, ", "), "", path .. " is missing")
        assertEquals(table.concat(extra, ", "), "", path .. " has keys English doesn't")
    end
end)

test("every translation keeps the English format specifiers in order", function()
    local english, englishNames = loadTexts("languages/l10n_en.xml")
    for _, path in ipairs(getTranslationPaths()) do
        local texts = loadTexts(path)
        for _, name in ipairs(englishNames) do
            if texts[name] ~= nil then
                assertEquals(getFormatSpecifiers(texts[name]), getFormatSpecifiers(english[name]),
                    path .. " " .. name)
            end
        end
    end
end)
