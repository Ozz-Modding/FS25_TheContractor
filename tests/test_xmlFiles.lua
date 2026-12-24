-- Every XML file the mod ships is well formed, as a strict parser sees it.
-- The game's own reader is lenient, so a slip (no space between two
-- attributes, say) can go unnoticed there.

local NAME = "^[%a_:\128-\255][%w_:%.%-\128-\255]*"
local ENTITIES = { amp = true, lt = true, gt = true, quot = true, apos = true }

local function getLine(text, position)
    local _, breaks = text:sub(1, position - 1):gsub("\n", "")
    return breaks + 1
end

-- What's wrong with some text or an attribute's value, or nil.
local function getTextProblem(text)
    for position in text:gmatch("()&") do
        local entity = text:match("^&([^;&<%s]+);", position)
        if entity == nil or not (ENTITIES[entity] or entity:match("^#%d+$") or entity:match("^#x%x+$")) then
            return "a bare & or an unknown entity"
        end
    end
    return nil
end

-- What's wrong with an XML document, as "line N: what", or nil.
local function getProblem(text)
    text = text:gsub("^\239\187\191", "")
    local position, open, hasRoot = 1, {}, false
    local function problem(what, at)
        return string.format("line %d: %s", getLine(text, at or position), what)
    end

    local _, declarationEnd = text:find("^<%?xml%s.-%?>")
    if declarationEnd ~= nil then
        position = declarationEnd + 1
    end

    while position <= #text do
        local tagStart = text:find("<", position, true) or #text + 1
        local between = text:sub(position, tagStart - 1)
        if #open == 0 and between:find("%S") then
            return problem("text outside the root element")
        elseif getTextProblem(between) ~= nil then
            return problem(getTextProblem(between))
        end
        position = tagStart
        if position > #text then
            break
        end

        if text:sub(position, position + 3) == "<!--" then
            local dashes = text:find("--", position + 4, true)
            if dashes == nil then
                return problem("a comment that never ends")
            elseif text:sub(dashes + 2, dashes + 2) ~= ">" then
                return problem("-- inside a comment", dashes)
            end
            position = dashes + 3
        elseif text:sub(position, position + 8) == "<![CDATA[" then
            local _, last = text:find("]]>", position, true)
            if last == nil or #open == 0 then
                return problem("a CDATA section that never ends, or outside the root element")
            end
            position = last + 1
        elseif text:sub(position, position + 1) == "</" then
            local name, last = text:match("^</([^%s>]+)%s*>()", position)
            if name == nil then
                return problem("a broken closing tag")
            elseif open[#open] ~= name then
                return problem(string.format("</%s> closes <%s>", name, tostring(open[#open])))
            end
            table.remove(open)
            position = last
        else
            local _, nameEnd = text:find(NAME, position + 1)
            if nameEnd == nil then
                return problem("a broken tag")
            elseif #open == 0 and hasRoot then
                return problem("a second root element")
            end
            local element = text:sub(position + 1, nameEnd)
            hasRoot = true
            position = nameEnd + 1

            local seen = {}
            while true do
                local afterSpace = text:match("^%s*()", position)
                local ending = text:match("^/?>", afterSpace)
                if ending ~= nil then
                    if ending == ">" then
                        table.insert(open, element)
                    end
                    position = afterSpace + #ending
                    break
                end
                if afterSpace == position then
                    return problem(string.format("no space before the next attribute in <%s>", element))
                end
                position = afterSpace
                local _, attributeEnd = text:find(NAME, position)
                if attributeEnd == nil then
                    return problem(string.format("a broken attribute in <%s>", element))
                end
                local attribute = text:sub(position, attributeEnd)
                local quote, valueStart = text:match("^%s*=%s*([\"'])()", attributeEnd + 1)
                local valueEnd = quote ~= nil and text:find(quote, valueStart, true) or nil
                if valueEnd == nil then
                    return problem(string.format("%s in <%s> has no quoted value", attribute, element))
                elseif seen[attribute] then
                    return problem(string.format("%s is in <%s> twice", attribute, element))
                end
                local value = text:sub(valueStart, valueEnd - 1)
                if value:find("<", 1, true) then
                    return problem(string.format("a < in %s of <%s>", attribute, element))
                elseif getTextProblem(value) ~= nil then
                    return problem(string.format("%s in %s of <%s>", getTextProblem(value), attribute, element))
                end
                seen[attribute] = true
                position = valueEnd + 1
            end
        end
    end

    if #open > 0 then
        return problem(string.format("<%s> is never closed", open[#open]))
    elseif not hasRoot then
        return problem("no root element")
    end
    return nil
end

local function listXmlFiles()
    local files = { "modDesc.xml" }
    local isWindows = package.config:sub(1, 1) == "\\"
    for _, folder in ipairs({ "languages", "src/gui", "xml" }) do
        local command = isWindows and string.format("dir /b %s\\*.xml 2>nul", folder:gsub("/", "\\")) or
            string.format("ls %s 2>/dev/null", folder)
        local pipe = io.popen(command)
        local count = 0
        for line in pipe:lines() do
            local name = line:match("([^/\\]+%.xml)%s*$")
            if name ~= nil then
                table.insert(files, folder .. "/" .. name)
                count = count + 1
            end
        end
        pipe:close()
        assertTrue(count > 0, "no XML files found in " .. folder)
    end
    return files
end

test("the check takes good XML and catches each kind of slip", function()
    for _, good in ipairs({
        "<?xml version=\"1.0\"?>\n<!-- a > b -->\n<a b=\"1\" c='x > \"y\"'>text &amp; &#160;<d/><e f=\"\"\n g=\"2\" /></a>\n",
        "\239\187\191<a><![CDATA[1 < 2 & 3]]></a>",
    }) do
        assertEquals(getProblem(good), nil)
    end
    for _, bad in ipairs({
        "<a b=\"1\"c=\"2\"/>", "<a b=\"1\" b=\"2\"/>", "<a b=1/>", "<a b/>", "<a b=\"1/>", "<a b=\"<\"/>",
        "<a b=\"x & y\"/>", "<a>&nope;</a>", "<a><b></a></b>", "<a>", "<a/></a>", "<a/><b/>", "<a/>text",
        "<a><!-- x -- y --></a>", "<a><!-- x</a>", "<a", "< a/>", "",
    }) do
        assertTrue(getProblem(bad) ~= nil, "missed: " .. bad)
    end
end)

test("every XML file the mod ships is well formed", function()
    local problems = {}
    for _, path in ipairs(listXmlFiles()) do
        local file = assert(io.open(path, "rb"), path)
        local text = file:read("*a")
        file:close()
        local found = getProblem(text)
        if found ~= nil then
            table.insert(problems, path .. " " .. found)
        end
    end
    assertTrue(#problems == 0, table.concat(problems, "\n"))
end)
