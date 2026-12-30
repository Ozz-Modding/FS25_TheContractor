-- Mod settings (048), shown in the vanilla in-game Settings page under a
-- "The Contractor" header (see TCSettingsMenu). Server-wide, one value per
-- savegame - not farm-scoped, unlike the rest of the mod.
--
-- Adding a setting: a DEFINITIONS entry (values + display strings, or
-- stringKeys for l10n keys, or getTexts() for options that change, + default index), its id in ITEMS, and tc_setting_<id>/tc_toolTip_<id> l10n keys.
-- Save/load, MP sync and the menu control all follow from ITEMS. Values are
-- numbers or booleans.
--
-- Only the server/host or an admin (master user) can change them, as with
-- RedTape's server settings; the server re-checks it (TCSettingsEvent).
-- The exception is LOCAL_ITEMS (086): each machine's own display
-- preferences, kept in modSettings and never synced.

TheContractorSettings = {}
TheContractorSettings_mt = Class(TheContractorSettings)

-- min..max in step-sized percent options, and the index of defaultValue.
local function percentOptions(min, max, step, defaultValue)
    local values, strings, defaultIndex = {}, {}, 1
    for value = min, max, step do
        table.insert(values, value)
        table.insert(strings, string.format("%d%%", value))
        if value == defaultValue then
            defaultIndex = #values
        end
    end
    return values, strings, defaultIndex
end

TheContractorSettings.DEFINITIONS = {}

-- 048: scales every new job offer's price. 100% is
-- TheContractorJobGeneration.JOB_PAY_BASELINE of vanilla's mission pay.
do
    local values, strings, defaultIndex = percentOptions(50, 500, 25, 100)
    TheContractorSettings.DEFINITIONS.jobPayRate = {
        values = values,
        strings = strings,
        default = defaultIndex
    }
end

-- 049: off pays every job in full on completion (the pre-049 behaviour)
-- instead of invoicing it. Invoices already issued still run their course.
TheContractorSettings.DEFINITIONS.lateInvoices = {
    values = { true, false },
    strings = { g_i18n:getText("ui_on"), g_i18n:getText("ui_off") },
    default = 1
}

-- 068: how often random events (theft and the like) happen, as a
-- multiplier on every event type's monthly rate. Its display strings are
-- the mod's own l10n keys (stringKeys), looked up when the menu is built.
TheContractorSettings.DEFINITIONS.randomEvents = {
    values = { 0, 0.5, 1 },
    stringKeys = { "tc_setting_randomEvents_off", "tc_setting_randomEvents_rare", "tc_setting_randomEvents_normal" },
    default = 3
}

-- Where everyone's names come from (TCNames): one style, or a mix. Saved as
-- the option's number, so a new style goes on the end of NAME_STYLES. Names
-- already given change only when they're all re-rolled (240, TCNameReroll).
TheContractorSettings.NAME_STYLES = {
    "british", "irish", "american", "french", "german", "dutch", "scandinavian", "spanish", "italian", "polish",
    "european", "all",
}
TheContractorSettings.NUM_BUILT_IN_NAME_STYLES = #TheContractorSettings.NAME_STYLES
TheContractorSettings.DEFINITIONS.nameStyle = {
    values = {},
    -- Not strings or stringKeys: the player's own styles come and go.
    getTexts = function()
        local texts = {}
        for i, key in ipairs(TheContractorSettings.NAME_STYLES) do
            texts[i] = TheContractorSettings.getNameStyleText(key)
        end
        return texts
    end,
    default = 1
}

-- 241: the player's own styles (TCCustomNames) follow the built-in ones, as
-- this and their folder's name. Saved by that name, not the number.
TheContractorSettings.CUSTOM_NAME_STYLE_PREFIX = "custom:"

-- The folder name in a custom style's key, or nil for a built-in one.
function TheContractorSettings.getCustomNameStyle(styleKey)
    local prefix = TheContractorSettings.CUSTOM_NAME_STYLE_PREFIX
    if styleKey ~= nil and styleKey:sub(1, #prefix) == prefix then
        return styleKey:sub(#prefix + 1)
    end
    return nil
end

function TheContractorSettings.getNameStyleText(styleKey)
    return TheContractorSettings.getCustomNameStyle(styleKey) or g_i18n:getText("tc_nameStyle_" .. styleKey)
end

function TheContractorSettings.getCustomNameStyles()
    local names = {}
    for i = TheContractorSettings.NUM_BUILT_IN_NAME_STYLES + 1, #TheContractorSettings.NAME_STYLES do
        table.insert(names, TheContractorSettings.getCustomNameStyle(TheContractorSettings.NAME_STYLES[i]))
    end
    return names
end

-- Replaces the custom styles on offer with these folder names, in order.
function TheContractorSettings.setCustomNameStyles(names)
    local styles = TheContractorSettings.NAME_STYLES
    for i = #styles, TheContractorSettings.NUM_BUILT_IN_NAME_STYLES + 1, -1 do
        styles[i] = nil
    end
    for _, name in ipairs(names) do
        table.insert(styles, TheContractorSettings.CUSTOM_NAME_STYLE_PREFIX .. name)
    end
    local values = {}
    for i = 1, #styles do
        values[i] = i
    end
    TheContractorSettings.DEFINITIONS.nameStyle.values = values
end
TheContractorSettings.setCustomNameStyles({})

-- 100/102: the benchmark margin over a repair contract's cost (the cheapest
-- fix's parts and labour): one for jobs in a repair zone, one for 101's
-- field breakdowns. With the cost it makes the going rate (214), which a
-- quote is a share over (TheContractorQuotes).
-- isShown keeps them off the menu without ADS; they're still
-- saved and synced like the rest. They replaced 100's adsMargin (a margin
-- over the whole quote, labour included), so an old save's value is ignored.
local function adsMarginDefinition(defaultValue)
    local values, strings, defaultIndex = percentOptions(0, 150, 5, defaultValue)
    return {
        values = values,
        strings = strings,
        default = defaultIndex,
        isShown = function()
            return TCADSRepairContracts.isActive()
        end
    }
end
TheContractorSettings.DEFINITIONS.adsWorkshopMargin = adsMarginDefinition(40)
TheContractorSettings.DEFINITIONS.adsFieldMargin = adsMarginDefinition(50)

-- 128: whether farmers retire and hand their farm to a successor on their
-- own (TheContractorFarmerLandChanges). Off by default: players curate
-- their farmers (111, 122). The console can retire one either way.
TheContractorSettings.DEFINITIONS.farmerRetirements = {
    values = { true, false },
    strings = { g_i18n:getText("ui_on"), g_i18n:getText("ui_off") },
    default = 2
}

-- 268: how much field land a farmer has on average, in acres (shown in the
-- player's own unit), which the split (109) shares the map out by: bigger
-- means fewer farmers. Followed as the farmers are made, so on a save that
-- has them it does nothing until they're re-rolled (TCFarmerReroll). The
-- default is TheContractorFarmerSplit.TARGET_ACRES.
TheContractorSettings.DEFINITIONS.farmerAcres = {
    values = { 25, 30, 35, 40, 45, 50, 55, 60, 70, 80, 90, 100, 120, 140, 160, 180, 200, 250, 300, 400, 500 },
    getTexts = function()
        local texts = {}
        for i, acres in ipairs(TheContractorSettings.DEFINITIONS.farmerAcres.values) do
            texts[i] = g_i18n:formatArea(acres / TheContractorFarmerSplit.ACRES_PER_HA, 0)
        end
        return texts
    end,
    default = 6
}

-- Which of the staff's breaks (131, TheContractorBreaks) they take: all
-- three, lunch only (no 15 minute morning and afternoon ones), or none. A
-- break that's off is neither taken nor missed. Saved as the option's number.
TheContractorSettings.STAFF_BREAKS = { ALL = 1, LUNCH_ONLY = 2, NONE = 3 }
TheContractorSettings.DEFINITIONS.staffBreaks = {
    values = { 1, 2, 3 },
    stringKeys = { "tc_setting_staffBreaks_all", "tc_setting_staffBreaks_lunch", "tc_setting_staffBreaks_none" },
    default = 1
}

-- When field and office staff's working day starts and ends
-- (TheContractorWorkingHours.getStartHour/getEndHour): outside it they're
-- at home, and anyone kept on is on overtime. Values are the hour.
local function hourOptions(hours, defaultHour)
    local strings, defaultIndex = {}, 1
    for i, hour in ipairs(hours) do
        strings[i] = string.format("%02d:00", hour)
        if hour == defaultHour then
            defaultIndex = i
        end
    end
    return { values = hours, strings = strings, default = defaultIndex }
end
TheContractorSettings.DEFINITIONS.workStartHour = hourOptions({ 6, 7, 8, 9 }, 8)
TheContractorSettings.DEFINITIONS.workEndHour = hourOptions({ 17, 18, 19 }, 18)

-- How much of a field a job's field work has to cover to count as done
-- (TCJobProgress): 98% is vanilla's AbstractMission.SUCCESS_FACTOR, the bar
-- before this setting. 100% isn't offered: full coverage pixel for pixel is
-- never reachable. Jobs that count bales, pieces or deliveries ignore it.
do
    local values, strings, defaultIndex = percentOptions(75, 95, 5, nil)
    table.insert(values, 98)
    table.insert(strings, "98%")
    defaultIndex = #values
    TheContractorSettings.DEFINITIONS.fieldWorkDone = {
        values = values,
        strings = strings,
        default = defaultIndex
    }
end

-- 175: the local farming: small-scale, standard ("mixed") or large-scale
-- arable. It's the labour market candidates come from (TheContractorStaff's
-- FARMING_SCALE_TIERS; only new candidates follow a change) and, 249, the
-- tractors farmers have and the ones that come in for repair
-- (TheContractorFarmerFleet.SCALE_TRACTORS). Saved as the option's number,
-- so a new one goes on the end.
TheContractorSettings.FARMING_SCALES = { "small", "mixed", "large" }
TheContractorSettings.DEFINITIONS.farmingScale = {
    values = { 1, 2, 3 },
    stringKeys = { "tc_setting_farmingScale_small", "tc_setting_farmingScale_mixed",
        "tc_setting_farmingScale_large" },
    default = 2
}

-- Whether a job's tanks (seed, fertilizer, herbicide, net/twine/film and a
-- hired worker's diesel) are filled from the farm's stock by themselves
-- (TCJobSupplies.topUp). Off: nothing is ever put in for the player, and a
-- job whose tank runs dry is held ("needsFill") until they fill it.
TheContractorSettings.DEFINITIONS.autoRefill = {
    values = { true, false },
    strings = { g_i18n:getText("ui_on"), g_i18n:getText("ui_off") },
    default = 1
}

-- 076: how long, in minutes, a completed player-driven job's field stays
-- workable before it's finished off (TheContractorJobs.getGracePeriodMs).
-- 0 finishes it off at once, as a hired crew's is. Only jobs completed
-- after a change follow it.
TheContractorSettings.DEFINITIONS.gracePeriod = {
    values = { 0, 5, 10 },
    stringKeys = { "tc_setting_gracePeriod_0", "tc_setting_gracePeriod_5", "tc_setting_gracePeriod_10" },
    default = 3
}

-- 201: what an agency temp costs, as a multiple of their market value
-- (TheContractorAgency). Fixed for a booking when it's made.
TheContractorSettings.DEFINITIONS.tempWageRate = {
    values = { 1, 1.25, 1.5, 1.75, 2, 2.5, 3 },
    strings = { "1x", "1.25x", "1.5x", "1.75x", "2x", "2.5x", "3x" },
    default = 3
}

-- 250: whether the map's farmers are seen out working their own fields
-- (TheContractorFarmersAtWork), one at a time. Off for a slow machine or
-- server: vanilla's own field work goes on the same either way.
TheContractorSettings.DEFINITIONS.farmersWorkFields = {
    values = { true, false },
    strings = { g_i18n:getText("ui_on"), g_i18n:getText("ui_off") },
    default = 1
}

-- 259, 276: a year's rent on an acre of field, before EconomyScale's factor
-- (shown with it, in the player's own unit): a farmer's that a farm leases,
-- and the going rate for the farm's own let to a farmer (261). By area, not
-- the land's price, as maps price land very differently. Off (0) stops new
-- ones of either; ones already signed carry on.
TheContractorSettings.DEFINITIONS.landRentPerAcre = {
    values = { 0, 250, 500, 750, 1000, 1250, 1500, 1750, 2000, 2500, 3000, 4000, 5000 },
    getTexts = function()
        local texts = {}
        for i, rent in ipairs(TheContractorSettings.DEFINITIONS.landRentPerAcre.values) do
            if rent == 0 then
                texts[i] = g_i18n:getText("ui_off")
            else
                local perUnit = rent * TheContractorFarmerSplit.ACRES_PER_HA / g_i18n:getArea(1)
                texts[i] = string.format("%s / %s", g_i18n:formatMoney(TCEconomyScale.scale(perUnit), 0, true, true),
                    g_i18n:getAreaUnit())
            end
        end
        return texts
    end,
    default = 7
}

-- 276: before it, the setting (landRent) was a percentage of the land's
-- price. An old save's becomes what it came to at vanilla's price per
-- hectare, and off stays off.
TheContractorSettings.OLD_LAND_PRICE_PER_HA = 60000

TheContractorSettings.ITEMS = { "jobPayRate", "lateInvoices", "randomEvents", "nameStyle", "adsWorkshopMargin",
    "adsFieldMargin", "farmerAcres", "farmerRetirements", "staffBreaks", "workStartHour", "workEndHour", "fieldWorkDone",
    "farmingScale", "autoRefill", "gracePeriod", "tempWageRate",
    "farmersWorkFields", "landRentPerAcre" }

-- 086: whether parking slots show outside the construction menu too. A
-- display preference, so it's a local item (below). onChanged runs on this
-- machine whenever it changes.
TheContractorSettings.DEFINITIONS.showParkingSlots = {
    values = { true, false },
    strings = { g_i18n:getText("ui_on"), g_i18n:getText("ui_off") },
    default = 2,
    onChanged = function()
        TCParking.updateVisuals()
    end
}

-- Which jobs get a HUD progress bar (TCJobHud): those allocated to a
-- player, every allocated or started job, or none. A display preference,
-- so a local item. Saved as the option's number.
TheContractorSettings.JOB_PROGRESS_BARS = { PLAYER_ONLY = 1, ALL = 2, NONE = 3 }
TheContractorSettings.DEFINITIONS.jobProgressBars = {
    values = { 1, 2, 3 },
    stringKeys = { "tc_setting_jobProgressBars_player", "tc_setting_jobProgressBars_all",
        "tc_setting_jobProgressBars_none" },
    default = 1,
    onChanged = function()
        TCJobHud.refresh()
    end
}

-- Whether a verge job's line to mow along is drawn on the ground
-- (TCVergeGuide). A display preference, so a local item, off by default and
-- switched by TC_TOGGLE_VERGE_GUIDE too.
TheContractorSettings.DEFINITIONS.showVergeGuide = {
    values = { true, false },
    strings = { g_i18n:getText("ui_on"), g_i18n:getText("ui_off") },
    default = 2
}

-- Whether farmers' yards' animals (239, TheContractorYardHerds) are shown
-- on this machine: a display preference for slow machines, so a local item,
-- on by default. Off shows none here; the barns are filled all the same.
TheContractorSettings.DEFINITIONS.showFarmerAnimals = {
    values = { true, false },
    strings = { g_i18n:getText("ui_on"), g_i18n:getText("ui_off") },
    default = 1,
    onChanged = function()
        TheContractorYardHerds.refresh()
    end
}

-- The colour of the job circles on the map (TCJobHotspots). A display
-- preference, so a local item. Saved as the option's number, so a new
-- colour goes on the end (plus a TCJobHotspots.COLOURS entry and a
-- tc_setting_mapCircleColour_<key> key). Red is vanilla's contract circle.
TheContractorSettings.MAP_CIRCLE_COLOURS = { "red", "blue", "green", "yellow", "orange", "purple", "white" }
do
    local values, stringKeys = {}, {}
    for i, key in ipairs(TheContractorSettings.MAP_CIRCLE_COLOURS) do
        values[i] = i
        stringKeys[i] = "tc_setting_mapCircleColour_" .. key
    end
    TheContractorSettings.DEFINITIONS.mapCircleColour = {
        values = values,
        stringKeys = stringKeys,
        default = 1,
        onChanged = function()
            TCJobHotspots.applyColourToAll()
        end
    }
end

-- The mapCircleColour setting's key ("red" before the settings exist).
function TheContractorSettings.getMapCircleColour()
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    local index = tc ~= nil and tc.Settings ~= nil and tc.Settings:get("mapCircleColour") or nil
    return TheContractorSettings.MAP_CIRCLE_COLOURS[index] or TheContractorSettings.MAP_CIRCLE_COLOURS[1]
end

-- Local items: one value per machine (each player's own), not per savegame.
-- Shown in the same menu section and changeable by anyone, never synced,
-- and kept in LOCAL_FILENAME in this machine's modSettings folder rather
-- than the savegame. Adding one: a DEFINITIONS entry, its id here and the
-- same two l10n keys.
TheContractorSettings.LOCAL_ITEMS = { "showParkingSlots", "jobProgressBars", "showVergeGuide", "mapCircleColour",
    "showFarmerAnimals" }
TheContractorSettings.LOCAL_FILENAME = "localSettings.xml"
TheContractorSettings.LOCAL_SAVE_KEY = "TheContractorLocal"

-- modSettings/FS25_TheContractor/; g_currentModSettingsDirectory is only
-- set while the mod's scripts are sourced.
TheContractorSettings.localSettingsDir = g_currentModSettingsDirectory

function TheContractorSettings.new()
    local self = {}
    setmetatable(self, TheContractorSettings_mt)

    self.values = {}
    for _, id in ipairs(TheContractorSettings.ITEMS) do
        self.values[id] = TheContractorSettings.getDefaultValue(id)
    end
    for _, id in ipairs(TheContractorSettings.LOCAL_ITEMS) do
        self.values[id] = TheContractorSettings.getDefaultValue(id)
    end

    return self
end

function TheContractorSettings.isLocalItem(id)
    for _, localId in ipairs(TheContractorSettings.LOCAL_ITEMS) do
        if localId == id then
            return true
        end
    end
    return false
end

-- A local item's new value on this machine: kept, saved to the local file
-- and acted on (its onChanged).
function TheContractorSettings:setLocal(id, value)
    local definition = TheContractorSettings.DEFINITIONS[id]
    if definition == nil or not TheContractorSettings.isLocalItem(id) then
        return
    end
    self:set(id, value)
    self:saveLocalFile()
    if definition.onChanged ~= nil then
        definition.onChanged(self.values[id])
    end
end

function TheContractorSettings.getLocalFilename()
    local dir = TheContractorSettings.localSettingsDir
    return dir ~= nil and dir .. TheContractorSettings.LOCAL_FILENAME or nil
end

-- Every machine at loadMap (after TCCompanyLogo.createSettingsFolder has
-- made the folder).
function TheContractorSettings:loadLocalFile()
    local filename = TheContractorSettings.getLocalFilename()
    if filename == nil or not fileExists(filename) then
        return
    end
    local xmlFile = loadXMLFile(TheContractorSettings.LOCAL_SAVE_KEY, filename)
    if xmlFile == nil or xmlFile == 0 then
        return
    end
    for _, id in ipairs(TheContractorSettings.LOCAL_ITEMS) do
        local key = string.format("%s.%s#value", TheContractorSettings.LOCAL_SAVE_KEY, id)
        if hasXMLProperty(xmlFile, key) then
            if type(TheContractorSettings.getDefaultValue(id)) == "boolean" then
                self:set(id, getXMLBool(xmlFile, key))
            else
                self:set(id, getXMLFloat(xmlFile, key))
            end
        end
    end
    delete(xmlFile)
end

function TheContractorSettings:saveLocalFile()
    local filename = TheContractorSettings.getLocalFilename()
    if filename == nil then
        return
    end
    local xmlFile = createXMLFile(TheContractorSettings.LOCAL_SAVE_KEY, filename, TheContractorSettings.LOCAL_SAVE_KEY)
    if xmlFile == nil or xmlFile == 0 then
        return
    end
    for _, id in ipairs(TheContractorSettings.LOCAL_ITEMS) do
        local key = string.format("%s.%s#value", TheContractorSettings.LOCAL_SAVE_KEY, id)
        local value = self.values[id]
        if type(value) == "boolean" then
            setXMLBool(xmlFile, key, value)
        else
            setXMLFloat(xmlFile, key, value)
        end
    end
    saveXMLFile(xmlFile)
    delete(xmlFile)
end

function TheContractorSettings.getDefaultValue(id)
    local definition = TheContractorSettings.DEFINITIONS[id]
    return definition.values[definition.default]
end

-- The option index for a value: the exact match, or for numbers the
-- nearest one (an old save, or a retuned option list).
function TheContractorSettings.getValueIndex(id, value)
    local definition = TheContractorSettings.DEFINITIONS[id]
    if type(value) == "number" then
        local bestIndex, bestDiff = definition.default, math.huge
        for i, candidate in ipairs(definition.values) do
            local diff = math.abs(candidate - value)
            if diff < bestDiff then
                bestIndex, bestDiff = i, diff
            end
        end
        return bestIndex
    end
    for i, candidate in ipairs(definition.values) do
        if candidate == value then
            return i
        end
    end
    return definition.default
end

function TheContractorSettings:get(id)
    return self.values[id]
end

-- Local only - TCSettingsEvent does the syncing.
function TheContractorSettings:set(id, value)
    local definition = TheContractorSettings.DEFINITIONS[id]
    if definition == nil then
        return
    end
    local newValue = definition.values[TheContractorSettings.getValueIndex(id, value)]
    if id == "nameStyle" and newValue ~= self.values[id] then
        self.missingNameStyle = nil
    end
    self.values[id] = newValue
end

-- The local player may change settings: the host, or an admin client.
function TheContractorSettings.getCanLocalPlayerChange()
    return g_currentMission:getIsServer() or g_currentMission.isMasterUser == true
end

-- A request from this connection may change settings (server side).
function TheContractorSettings.getCanConnectionChange(connection)
    return connection:getIsLocal() or g_currentMission.userManager:getIsConnectionMasterUser(connection)
end

-- The nameStyle setting's style or mix key, for TCNames.generate.
function TheContractorSettings:getNameStyle()
    return TheContractorSettings.NAME_STYLES[self.values.nameStyle] or TheContractorSettings.NAME_STYLES[1]
end

-- 175: "small", "mixed" or "large" (FARMING_SCALES).
function TheContractorSettings:getFarmingScale()
    return TheContractorSettings.FARMING_SCALES[self.values.farmingScale] or "mixed"
end

-- 100/102: the benchmark repair contract margin over the cost as a fraction
-- (0.4 for 40%): a field breakdown's (101) or a repair zone job's.
function TheContractorSettings:getADSMargin(isFieldBreakdown)
    local id = isFieldBreakdown and "adsFieldMargin" or "adsWorkshopMargin"
    return self.values[id] / 100
end

-- Whether job tanks are filled from the farm's stock automatically.
function TheContractorSettings:isAutoRefillOn()
    return self.values.autoRefill ~= false
end

-- 076: a completed player-driven job's grace period, in ms (0 for none).
function TheContractorSettings:getGracePeriodMs()
    return self.values.gracePeriod * 60 * 1000
end

-- The share of a field (0-1) a job's field work counts as done at.
function TheContractorSettings:getFieldWorkDoneFactor()
    return self.values.fieldWorkDone / 100
end

-- 048: the multiplier on a new job's price. FS25_EconomyScale's factor
-- isn't in it: jobs store their price without it and apply it as it's read
-- (TheContractorJob:getPrice), until they're paid.
function TheContractorSettings:getJobPayMultiplier()
    return self.values.jobPayRate / 100 * TheContractorJobGeneration.JOB_PAY_BASELINE
end

-- The business's fixed costs - overheads (051), claims and the excess (052),
-- the solicitor's fee (053), training (054) and fines (055) - are written at
-- 1x UK prices but charged at COST_BASELINE times that, scaled by the job pay
-- rate too, so they keep the same weight against job income whatever the
-- setting. Job pay is far above real UK contractor rates (047), so at 1x UK
-- they'd hardly register. Wages, bonuses and severance stay at UK pay.
-- FS25_EconomyScale's factor (TCEconomyScale) applies on top, as it does
-- to job pay and wages.
TheContractorSettings.COST_BASELINE = 5

function TheContractorSettings:getCostMultiplier()
    return self.values.jobPayRate / 100 * TheContractorSettings.COST_BASELINE * TCEconomyScale.getFactor()
end

-- A 1x UK cost at the current scale, to the nearest whole unit.
function TheContractorSettings:scaleCost(amount)
    return math.floor(amount * self:getCostMultiplier() + 0.5)
end

-- Streaming (TCSettingsEvent and initial client state) -------------------

function TheContractorSettings:copyValues()
    local values = {}
    for id, value in pairs(self.values) do
        values[id] = value
    end
    return values
end

function TheContractorSettings.writeValues(streamId, values)
    for _, id in ipairs(TheContractorSettings.ITEMS) do
        local value = values[id]
        if type(value) == "boolean" then
            streamWriteBool(streamId, value)
        else
            streamWriteFloat32(streamId, value)
        end
    end
end

-- Returns { id = value } rather than applying, so the server can check
-- permission before taking a client's values.
function TheContractorSettings.readValues(streamId)
    local values = {}
    for _, id in ipairs(TheContractorSettings.ITEMS) do
        if type(TheContractorSettings.getDefaultValue(id)) == "boolean" then
            values[id] = streamReadBool(streamId)
        else
            values[id] = streamReadFloat32(streamId)
        end
    end
    return values
end

function TheContractorSettings:applyValues(values)
    for id, value in pairs(values) do
        self:set(id, value)
    end
end

-- Persistence --------------------------------------------------------------

function TheContractorSettings:loadFromXMLFile(xmlFile)
    for _, id in ipairs(TheContractorSettings.ITEMS) do
        local key = string.format("%s.settings.%s#value", TheContractor.SaveKey, id)
        if hasXMLProperty(xmlFile, key) then
            if type(TheContractorSettings.getDefaultValue(id)) == "boolean" then
                self:set(id, getXMLBool(xmlFile, key))
            else
                self:set(id, getXMLFloat(xmlFile, key))
            end
        end
    end
    self:loadOldLandRent(xmlFile)
    self:loadCustomNameStyle(xmlFile)
end

-- A save from before 276 (OLD_LAND_PRICE_PER_HA).
function TheContractorSettings:loadOldLandRent(xmlFile)
    local key = TheContractor.SaveKey .. ".settings.%s#value"
    local oldKey = string.format(key, "landRent")
    if hasXMLProperty(xmlFile, string.format(key, "landRentPerAcre")) or not hasXMLProperty(xmlFile, oldKey) then
        return
    end
    self:set("landRentPerAcre", getXMLFloat(xmlFile, oldKey) / 100 * TheContractorSettings.OLD_LAND_PRICE_PER_HA /
        TheContractorFarmerSplit.ACRES_PER_HA)
end

-- 241: a custom style is found by its folder's name. With the folder gone
-- the names are the default style's, and the name's kept (and saved) until
-- another style's picked, in case the folder comes back.
function TheContractorSettings:loadCustomNameStyle(xmlFile)
    local name = getXMLString(xmlFile, TheContractor.SaveKey .. ".settings.nameStyle#custom")
    if name == nil then
        return
    end
    for i, key in ipairs(TheContractorSettings.NAME_STYLES) do
        local customName = TheContractorSettings.getCustomNameStyle(key)
        if customName ~= nil and customName:lower() == name:lower() then
            self:set("nameStyle", i)
            return
        end
    end
    self:set("nameStyle", TheContractorSettings.getDefaultValue("nameStyle"))
    self.missingNameStyle = name
    TCLog.warning("The Contractor: this save's name style '%s' isn't in the names folder (or can't be used), so new names are British",
        name)
end

function TheContractorSettings:saveToXmlFile(xmlFile)
    for _, id in ipairs(TheContractorSettings.ITEMS) do
        local key = string.format("%s.settings.%s#value", TheContractor.SaveKey, id)
        local value = self.values[id]
        if type(value) == "boolean" then
            setXMLBool(xmlFile, key, value)
        else
            setXMLFloat(xmlFile, key, value)
        end
    end
    local customName = TheContractorSettings.getCustomNameStyle(self:getNameStyle()) or self.missingNameStyle
    if customName ~= nil then
        local key = TheContractor.SaveKey .. ".settings.nameStyle"
        setXMLFloat(xmlFile, key .. "#value", TheContractorSettings.getDefaultValue("nameStyle"))
        setXMLString(xmlFile, key .. "#custom", customName)
    end
end

function TheContractorSettings:writeInitialClientState(streamId, connection)
    -- Before the values: the nameStyle's number can be one of these.
    local customNames = TheContractorSettings.getCustomNameStyles()
    streamWriteInt32(streamId, #customNames)
    for _, name in ipairs(customNames) do
        streamWriteString(streamId, name)
    end
    TheContractorSettings.writeValues(streamId, self.values)
end

function TheContractorSettings:readInitialClientState(streamId, connection)
    local customNames = {}
    for _ = 1, streamReadInt32(streamId) do
        table.insert(customNames, streamReadString(streamId))
    end
    TheContractorSettings.setCustomNameStyles(customNames)
    self:applyValues(TheContractorSettings.readValues(streamId))
end
