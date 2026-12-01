-- The show's livestock classes (167, 193): which class an animal shows in,
-- and what each class is called. Pure, apart from reading the animal system
-- (every machine has the same one) and the texts.
--
-- 193: a class is a group of animals (its type, or a species the game keeps
-- inside a type: SPECIES, so goats aren't taken for sheep; EXCLUDED_GROUPS'
-- never shown), a sex and an age band, every breed of the group in it
-- together (the user's call: a Holstein
-- against an Angus, each judged on its own breed's measure, so a class is
-- contested). Its key is "<GROUP>:<sex>:<band>", e.g. "COW:female:adult".
-- A subtype's sex is RL's (`gender`), else by RL's own rule from its name
-- (MALE_MARKERS); its breed RL's (`breed`), else its name past the first
-- word (COW_HOLSTEIN's HOLSTEIN). A class with no show name of its own
-- (below) is called by its group (tc_showGroup_<GROUP>, else the type's own
-- group title), its sex and its ages in months. Cattle, sheep and
-- pigs have bands of their own; any other group a
-- trailer can carry (horses, a map's own) is young until its breeding age
-- (the youngest of its subtypes'), then adult. Chickens can't go in a
-- livestock trailer, so they have no classes. 193: a class has its show
-- name where there is one (getNameKey: heifers, shearling rams, gilts,
-- fillies; the user's call), with its ages. A 167 key ("<SUBTYPE>:<band>",
-- in a save from before 193) is read through migrateKey.
--
-- Best Kept Herd (HERD_KEY) is judged on a husbandry, not on an animal.
-- The supreme champion of each group is "champion:<GROUP>".
-- Tested in tests/test_showLivestock.lua.

TCShowClasses = {}

TCShowClasses.HERD_KEY = "herd"
TCShowClasses.CHAMPION_PREFIX = "champion:"

-- Types never shown (no livestock trailer takes them).
TCShowClasses.EXCLUDED_TYPES = { CHICKEN = true }
-- 193: groups never shown (the user's call: water buffalo and goats aren't
-- farm show animals here), players' entries and breeders alike.
TCShowClasses.EXCLUDED_GROUPS = { WATER_BUFFALO = true, GOAT = true }

-- 193: breeds that are a species of their own inside their type: a group
-- of their own (breed -> group).
TCShowClasses.SPECIES = {
    GOAT = "GOAT",
    WATER_BUFFALO = "WATER_BUFFALO",
    WATERBUFFALO = "WATER_BUFFALO",
}
-- 193: RL's rule for a subtype's sex where it has none (in its name).
TCShowClasses.MALE_MARKERS = { "_MALE", "BULL_", "BOAR_", "RAM_", "BUCK_", "STALLION_", "ROOSTER_" }
TCShowClasses.SEXES = { "female", "male" }

-- Months. Each band: { key, from (inclusive), to (exclusive, nil: no end),
-- primeFrom, primeTo (the ages a judge likes best) }, youngest first; an
-- animal younger than the first band's `from` isn't shown. By group, then
-- by type.
TCShowClasses.BANDS = {
    COW = {
        { key = "young", from = 6, to = 24, primeFrom = 12, primeTo = 22 },
        { key = "adult", from = 24, primeFrom = 30, primeTo = 96 },
    },
    SHEEP = {
        { key = "young", from = 3, to = 12, primeFrom = 5, primeTo = 11 },
        { key = "yearling", from = 12, to = 24, primeFrom = 13, primeTo = 22 },
        { key = "adult", from = 24, primeFrom = 24, primeTo = 72 },
    },
    PIG = {
        { key = "young", from = 3, to = 12, primeFrom = 6, primeTo = 11 },
        { key = "adult", from = 12, primeFrom = 14, primeTo = 48 },
    },
}

-- Any other type: young until it can breed, then adult.
TCShowClasses.GENERIC_MIN_AGE = 3
TCShowClasses.GENERIC_ADULT_AGE = 12
TCShowClasses.GENERIC_PRIME_YEARS = 4

-- Where a judge counts a female's pregnancy (or, grown, her lactation) in
-- her favour, by band.
TCShowClasses.BREEDING_BANDS = { adult = "adult", yearling = "young", young = "young" }

-- The bands for a type (pure). adultAge: the subtype's breeding age, for a
-- type with no bands of its own.
function TCShowClasses.getBands(typeName, adultAge)
    if typeName == nil or TCShowClasses.EXCLUDED_TYPES[typeName] then
        return {}
    end
    local bands = TCShowClasses.BANDS[typeName]
    if bands ~= nil then
        return bands
    end
    local adult = math.max(TCShowClasses.GENERIC_MIN_AGE + 1, adultAge or TCShowClasses.GENERIC_ADULT_AGE)
    return {
        { key = "young", from = TCShowClasses.GENERIC_MIN_AGE, to = adult, primeFrom = TCShowClasses.GENERIC_MIN_AGE,
            primeTo = adult },
        { key = "adult", from = adult, primeFrom = adult, primeTo = adult + 12 * TCShowClasses.GENERIC_PRIME_YEARS },
    }
end

-- The band an age falls in, or nil (too young, or no bands). tolerance:
-- months past a band's end still taken as in it (a vanilla entry, which
-- may have had a birthday since it was entered).
function TCShowClasses.findBand(bands, age, bandKey, tolerance)
    if age == nil then
        return nil
    end
    for _, band in ipairs(bands) do
        if bandKey == nil or band.key == bandKey then
            local to = band.to ~= nil and band.to + (tolerance or 0) or nil
            if age >= band.from and (to == nil or age < to) then
                return band
            end
        end
    end
    return nil
end

-- A class's key (193).
function TCShowClasses.makeKey(group, sex, bandKey)
    return string.format("%s:%s:%s", group, sex, bandKey)
end

function TCShowClasses.isChampionKey(key)
    return type(key) == "string" and string.sub(key, 1, #TCShowClasses.CHAMPION_PREFIX) == TCShowClasses.CHAMPION_PREFIX
end

function TCShowClasses.getChampionKey(group)
    return TCShowClasses.CHAMPION_PREFIX .. group
end

-- group, sex, bandKey of a class key (nil for Best Kept Herd, a champion
-- or a 167 key).
function TCShowClasses.parseKey(classKey)
    if type(classKey) ~= "string" or classKey == TCShowClasses.HERD_KEY or TCShowClasses.isChampionKey(classKey) then
        return nil, nil, nil
    end
    return string.match(classKey, "^([^:]+):([^:]+):([^:]+)$")
end

-- 193: a subtype's sex (pure): RL's, else from its name as RL has it.
function TCShowClasses.getSex(subType)
    if subType == nil then
        return nil
    end
    if subType.gender == "male" or subType.gender == "female" then
        return subType.gender
    end
    local name = subType.name or ""
    for _, marker in ipairs(TCShowClasses.MALE_MARKERS) do
        if string.find(name, marker, 1, true) ~= nil then
            return "male"
        end
    end
    return "female"
end

-- 193: a subtype's breed (pure): RL's, else its name past the first word
-- (the whole name if it's one word).
function TCShowClasses.getBreed(subType)
    if subType == nil then
        return nil
    end
    if type(subType.breed) == "string" and subType.breed ~= "" then
        return subType.breed
    end
    local name = subType.name or ""
    return string.match(name, "^[^_]+_(.+)$") or name
end

-- 193: a subtype's group (pure): its species', or its type's.
function TCShowClasses.getGroup(subType, typeName)
    local breed = TCShowClasses.getBreed(subType)
    return breed ~= nil and TCShowClasses.SPECIES[breed] or typeName
end

-- Reading the animal system (every machine) ----------------------------------------------------

-- The subtype and its type's name, or nil.
local function getSubType(animalSystem, subTypeName)
    if animalSystem == nil or subTypeName == nil then
        return nil, nil
    end
    local subType = animalSystem:getSubTypeByName(subTypeName)
    if subType == nil then
        return nil, nil
    end
    local animalType = animalSystem:getTypeByIndex(subType.typeIndex)
    return subType, animalType ~= nil and animalType.name or nil
end

-- 193: the map's groups (chickens, EXCLUDED_TYPES, left out): a list in the
-- map's order, each { name, typeName, typeTitle (the type's group title),
-- adultAge (the youngest breeding age of its subtypes), bySex = { female =
-- { subTypeName, ... }, male = { ... } }, breeds = { { breed, female =
-- subTypeName, male = subTypeName } } }, and the same by name.
function TCShowClasses.listGroups(animalSystem)
    local list, byName = {}, {}
    if animalSystem == nil or animalSystem.getTypes == nil then
        return list, byName
    end
    local breedIndex = {}
    for _, animalType in ipairs(animalSystem:getTypes() or {}) do
        if not TCShowClasses.EXCLUDED_TYPES[animalType.name] then
            for _, subTypeIndex in ipairs(animalType.subTypes or {}) do
                local subType = animalSystem:getSubTypeByIndex(subTypeIndex)
                local name = subType ~= nil and TCShowClasses.getGroup(subType, animalType.name) or nil
                if name ~= nil and not TCShowClasses.EXCLUDED_GROUPS[name] then
                    local group = byName[name]
                    if group == nil then
                        group = { name = name, typeName = animalType.name, typeTitle = animalType.groupTitle,
                            bySex = { female = {}, male = {} }, breeds = {} }
                        byName[name] = group
                        breedIndex[name] = {}
                        table.insert(list, group)
                    end
                    local adult = subType.reproductionMinAgeMonth
                    if adult ~= nil and (group.adultAge == nil or adult < group.adultAge) then
                        group.adultAge = adult
                    end
                    local sex = TCShowClasses.getSex(subType)
                    table.insert(group.bySex[sex], subType.name)
                    local breedName = TCShowClasses.getBreed(subType)
                    local breed = breedIndex[name][breedName]
                    if breed == nil then
                        breed = { breed = breedName }
                        breedIndex[name][breedName] = breed
                        table.insert(group.breeds, breed)
                    end
                    breed[sex] = breed[sex] or subType.name
                end
            end
        end
    end
    return list, byName
end

-- A group's bands (193): its own, its type's, or young and adult by its
-- breeding age.
function TCShowClasses.getGroupBands(group)
    if group == nil then
        return {}
    end
    if TCShowClasses.BANDS[group.name] ~= nil then
        return TCShowClasses.BANDS[group.name]
    end
    return TCShowClasses.getBands(group.typeName, group.adultAge)
end

local function newClass(group, sex, band)
    return { key = TCShowClasses.makeKey(group.name, sex, band.key), group = group.name, typeName = group.typeName,
        sex = sex, band = band, subTypeNames = group.bySex[sex] }
end

-- A class from its key: { key, group, typeName, sex, band, subTypeNames
-- (the map's of its group and sex) } or nil when the map hasn't the group
-- and sex (or it's not a class).
function TCShowClasses.getClass(animalSystem, classKey)
    local groupName, sex, bandKey = TCShowClasses.parseKey(classKey)
    if groupName == nil then
        return nil
    end
    local _, byName = TCShowClasses.listGroups(animalSystem)
    local group = byName[groupName]
    if group == nil or group.bySex[sex] == nil or #group.bySex[sex] == 0 then
        return nil
    end
    for _, band in ipairs(TCShowClasses.getGroupBands(group)) do
        if band.key == bandKey then
            return newClass(group, sex, band)
        end
    end
    return nil
end

-- The class an animal shows in (an entry read from a husbandry or a
-- trailer: subTypeName, age, and RL's `animal`), or nil. A castrated male
-- isn't shown.
function TCShowClasses.getClassFor(animalSystem, read)
    if read == nil or read.subTypeName == nil then
        return nil
    end
    if read.animal ~= nil and read.animal.isCastrated then
        return nil
    end
    local subType, typeName = getSubType(animalSystem, read.subTypeName)
    if subType == nil or typeName == nil or TCShowClasses.EXCLUDED_TYPES[typeName] then
        return nil
    end
    local _, byName = TCShowClasses.listGroups(animalSystem)
    local group = byName[TCShowClasses.getGroup(subType, typeName)]
    local band = TCShowClasses.findBand(TCShowClasses.getGroupBands(group), read.age)
    if band == nil then
        return nil
    end
    return newClass(group, TCShowClasses.getSex(subType), band)
end

-- Whether a subtype shows in a class (193): one of its group and sex.
function TCShowClasses.isInClass(class, subTypeName)
    for _, name in ipairs(class ~= nil and class.subTypeNames or {}) do
        if name == subTypeName then
            return true
        end
    end
    return false
end

-- Every class the map's animals can show in, by group, then sex (female
-- first), then age.
function TCShowClasses.listClasses(animalSystem)
    local classes = {}
    for _, group in ipairs((TCShowClasses.listGroups(animalSystem))) do
        for _, sex in ipairs(TCShowClasses.SEXES) do
            if #group.bySex[sex] > 0 then
                for _, band in ipairs(TCShowClasses.getGroupBands(group)) do
                    table.insert(classes, newClass(group, sex, band))
                end
            end
        end
    end
    return classes
end

-- 193: a class key as it is now: a 167 key ("<SUBTYPE>:<band>") as its
-- subtype's group and sex in that band, nil when the map hasn't it; any
-- other key as it is.
function TCShowClasses.migrateKey(animalSystem, classKey)
    if type(classKey) ~= "string" or classKey == TCShowClasses.HERD_KEY or TCShowClasses.isChampionKey(classKey) or
            TCShowClasses.parseKey(classKey) ~= nil then
        return classKey
    end
    local subTypeName, bandKey = string.match(classKey, "^(.+):([^:]+)$")
    local subType, typeName = getSubType(animalSystem, subTypeName)
    if subType == nil then
        return nil
    end
    local key = TCShowClasses.makeKey(TCShowClasses.getGroup(subType, typeName), TCShowClasses.getSex(subType),
        bandKey)
    return TCShowClasses.getClass(animalSystem, key) ~= nil and key or nil
end

-- The group a class or champion key's for (193), or nil.
function TCShowClasses.getKeyGroup(animalSystem, classKey)
    if TCShowClasses.isChampionKey(classKey) then
        return string.sub(classKey, #TCShowClasses.CHAMPION_PREFIX + 1)
    end
    local groupName = TCShowClasses.parseKey(classKey)
    return groupName
end

-- How well an age sits in a band (0.3-1): 1 in its prime, less a
-- twenty-fourth for each month either side.
function TCShowClasses.getAgeFactor(band, age)
    if band == nil or age == nil then
        return nil
    end
    local off = 0
    if age < band.primeFrom then
        off = band.primeFrom - age
    elseif band.primeTo ~= nil and age > band.primeTo then
        off = age - band.primeTo
    end
    return math.max(0.3, 1 - off / 24)
end

-- Texts (every machine) ------------------------------------------------------------------------

-- A subtype's name: its fill type's title, the game's or RL's own
-- ("Holstein Bull").
function TCShowClasses.getSubTypeTitle(animalSystem, subTypeName)
    local subType = getSubType(animalSystem, subTypeName)
    if subType ~= nil and g_fillTypeManager ~= nil then
        local title = g_fillTypeManager:getFillTypeTitleByIndex(subType.fillTypeIndex)
        if title ~= nil and title ~= "" then
            return title
        end
    end
    return subTypeName or "-"
end

-- A band's ages, in months.
function TCShowClasses.getAgeText(band)
    if band.to == nil then
        return string.format(g_i18n:getText("tc_showClass_agesFrom"), band.from)
    end
    return string.format(g_i18n:getText("tc_showClass_ages"), band.from, band.to)
end

-- 193: a group's name: ours (tc_showGroup_<GROUP>), else its type's own
-- group title, else its name.
function TCShowClasses.getGroupTitle(animalSystem, groupName)
    local key = "tc_showGroup_" .. tostring(groupName)
    if g_i18n:hasText(key) then
        return g_i18n:getText(key)
    end
    local _, byName = TCShowClasses.listGroups(animalSystem)
    local group = byName[groupName]
    if group ~= nil and group.typeTitle ~= nil and group.typeTitle ~= "" then
        return group.typeTitle
    end
    return groupName or "-"
end

-- 193: a class's own show name's key (tc_showClass_<GROUP>_<sex>_<band>:
-- heifers, shearling rams, gilts, ...; the user's call), or nil when it has
-- none (a map's own group).
function TCShowClasses.getNameKey(class)
    if class == nil or class.group == nil or class.sex == nil or class.band == nil then
        return nil
    end
    local key = string.format("tc_showClass_%s_%s_%s", class.group, class.sex, class.band.key)
    return g_i18n:hasText(key) and key or nil
end

-- What a class (or the herd, or a champion) is called on this machine.
function TCShowClasses.getTitle(classKey)
    local animalSystem = g_currentMission ~= nil and g_currentMission.animalSystem or nil
    if classKey == TCShowClasses.HERD_KEY then
        return g_i18n:getText("tc_showClass_herd")
    end
    if TCShowClasses.isChampionKey(classKey) then
        local groupName = string.sub(classKey, #TCShowClasses.CHAMPION_PREFIX + 1)
        return string.format(g_i18n:getText("tc_showClass_champion"),
            TCShowClasses.getGroupTitle(animalSystem, groupName))
    end
    local class = TCShowClasses.getClass(animalSystem, classKey)
    if class == nil then
        return classKey or "-"
    end
    local nameKey = TCShowClasses.getNameKey(class)
    if nameKey ~= nil then
        return string.format(g_i18n:getText("tc_showClass_named"), g_i18n:getText(nameKey),
            TCShowClasses.getAgeText(class.band))
    end
    return string.format(g_i18n:getText("tc_showClass_title"), TCShowClasses.getGroupTitle(animalSystem, class.group),
        g_i18n:getText("tc_showClass_" .. class.sex), TCShowClasses.getAgeText(class.band))
end
