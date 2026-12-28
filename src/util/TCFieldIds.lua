-- 266: the ids and names of a farmland's fields. Vanilla has one field per
-- farmland and uses the farmland's id for both. A farmland whose field's been
-- split (TheContractorFields) has extra ones: the main field keeps the
-- farmland's id and name ("12"), the others are "12b", "12c"...
--
-- An extra field's id is clear of any farmland's, and says which farmland and
-- letter it is, so a finished job or a logbook entry can still name a field
-- that's gone. Anything showing a field to the player uses getName, and
-- anything that needs a field's farmland from its id alone getFarmlandId.

TCFieldIds = {}

-- Far more than any map's farmland ids (they're a density map's values).
TCFieldIds.LETTER_STEP = 100000

-- The extra fields there are now: [farmlandId] = { [fieldId] = field }.
-- TheContractorFields keeps it, on every machine.
TCFieldIds.extras = {}

function TCFieldIds.reset()
    TCFieldIds.extras = {}
end

-- letterIndex: 1 is "b".
function TCFieldIds.getExtraId(farmlandId, letterIndex)
    return farmlandId + letterIndex * TCFieldIds.LETTER_STEP
end

function TCFieldIds.getFarmlandId(fieldId)
    return fieldId % TCFieldIds.LETTER_STEP
end

-- 0 for a farmland's main field.
function TCFieldIds.getLetterIndex(fieldId)
    return math.floor(fieldId / TCFieldIds.LETTER_STEP)
end

function TCFieldIds.isExtra(fieldId)
    return fieldId ~= nil and fieldId >= TCFieldIds.LETTER_STEP
end

-- "b" to "z", then "aa", "ab"...
function TCFieldIds.getLetters(letterIndex)
    local letters, number = "", letterIndex + 1
    while number > 0 do
        letters = string.char(97 + (number - 1) % 26) .. letters
        number = math.floor((number - 1) / 26)
    end
    return letters
end

-- An extra field's name: its farmland's, with the letter ("12b", "Mill b").
local function getExtraName(fieldId)
    local farmlandId = TCFieldIds.getFarmlandId(fieldId)
    local farmland = g_farmlandManager ~= nil and g_farmlandManager.getFarmlandById ~= nil and
        g_farmlandManager:getFarmlandById(farmlandId) or nil
    local name = farmland ~= nil and farmland.getName ~= nil and farmland:getName() or tostring(farmlandId)
    return name .. (string.match(name, "%d$") ~= nil and "" or " ") ..
        TCFieldIds.getLetters(TCFieldIds.getLetterIndex(fieldId))
end

-- A field's name for the player, whether or not there's still such a field.
function TCFieldIds.getName(fieldId)
    if fieldId == nil then
        return "?"
    end
    if TCFieldIds.isExtra(fieldId) then
        return getExtraName(fieldId)
    end
    local field = g_fieldManager ~= nil and g_fieldManager.getFieldById ~= nil and
        g_fieldManager:getFieldById(fieldId) or nil
    return field ~= nil and field.getName ~= nil and field:getName() or tostring(fieldId)
end

-- What a console command's field argument means: "12" or "12b". An id, or nil.
function TCFieldIds.parse(text)
    if text == nil then
        return nil
    end
    local number, letters = string.match(string.lower(text), "^(%d+)(%a+)$")
    if number == nil then
        return tonumber(text)
    end
    local index = 0
    for i = 1, #letters do
        index = index * 26 + string.byte(letters, i) - 96
    end
    return index >= 2 and TCFieldIds.getExtraId(tonumber(number), index - 1) or nil
end

-- For lists: 12, 12b, 13.
function TCFieldIds.isBefore(a, b)
    local farmlandA, farmlandB = TCFieldIds.getFarmlandId(a), TCFieldIds.getFarmlandId(b)
    if farmlandA ~= farmlandB then
        return farmlandA < farmlandB
    end
    return a < b
end

function TCFieldIds.countExtras(farmlandId)
    local count = 0
    for _ in pairs(TCFieldIds.extras[farmlandId] or {}) do
        count = count + 1
    end
    return count
end

-- A farmland's fields: the main one (if it has one), then the extras.
function TCFieldIds.getFields(farmlandId)
    local fields = {}
    local main = g_fieldManager:getFieldById(farmlandId)
    if main ~= nil then
        table.insert(fields, main)
    end
    local extraIds = {}
    for fieldId in pairs(TCFieldIds.extras[farmlandId] or {}) do
        table.insert(extraIds, fieldId)
    end
    table.sort(extraIds)
    for _, fieldId in ipairs(extraIds) do
        table.insert(fields, TCFieldIds.extras[farmlandId][fieldId])
    end
    return fields
end

-- Whether a spot is on a field's land: its farmland, or the part of it nearer
-- to this field than to the farmland's others.
function TCFieldIds.isOnFieldsLand(field, x, z)
    local farmland = field ~= nil and field:getFarmland() or nil
    if farmland == nil or g_farmlandManager:getFarmlandIdAtWorldPosition(x, z) ~= farmland.id then
        return false
    end
    if TCFieldIds.extras[farmland.id] == nil then
        return true
    end
    local nearest, nearestDistance = nil, math.huge
    for _, candidate in ipairs(TCFieldIds.getFields(farmland.id)) do
        local boundary = TCJoyriderRuts.getFieldBoundary(candidate)
        local distance = TCJoyriderRuts.isPointInside(x, z, boundary) and 0 or
            TCJoyriderRuts.getDistanceToBoundary(x, z, boundary)
        if distance < nearestDistance then
            nearest, nearestDistance = candidate, distance
        end
    end
    return nearest == field
end
