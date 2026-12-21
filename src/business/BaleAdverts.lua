-- Bale adverts (233, from 231): the farm puts an advert in the paper's
-- classifieds for some of its straw, hay or silage bales, from the Supplies
-- tab's Bales view. While it runs, farmers who'd use them answer it with
-- 124's yard bale offer ("saw your ad"): YardBales' second event type,
-- yardBalesAdvert, rolls only while the farm has an advert, for an
-- advertised fill type, never asking for more than is still advertised.
--
-- Who answers: a farmer whose yard's husbandries take the fill type (232,
-- Yards:getYardUses), or any farmer with a yard when no yard on the map
-- takes it (a map whose barns are decoration). 124's own unprompted calls
-- carry on beside it.
--
-- An advert: one per fill type per farm, { baleCount (still advertised),
-- endPeriodIndex (it lapses at the start of that month) }. It runs for the
-- months paid for, after the rest of this one when it's underway (as 027's
-- campaigns). Kept by month (TCCalendar's period index steps one a month
-- whatever the days per month), so a calendar change moves nothing. The
-- advert shrinks as its replies are accepted (onReplyAccepted), and ends
-- when nothing's left or its month comes. Placing one for a fill type
-- already advertised replaces it. It costs FEE_PER_PERIOD a month, a flat
-- nominal fee (never Settings:scaleCost, the user's call: scaled it read as
-- too dear), charged as advertising (027's money type).
--
-- Only bales the farm holds can be advertised (124's holdings), checked as
-- it's placed: selling some afterwards doesn't end it, but a reply never
-- asks for more than the farm holds.
--
-- So adverts can't buy up the market, a farmer who's bought bales from one
-- (any farm's: they're stocked up) won't answer another for BUY_GAP_PERIODS
-- months: bought in August, not again until October (isFarmerStocked). The
-- server's own (boughtPeriods by farmer, saved, never streamed: nothing a
-- client shows reads it), handed on when a farmer retires (replacePerson).
--
-- State is farm-scoped, server-authoritative: TCBaleAdvertEvent asks,
-- TCBaleAdvertStateEvent tells every machine; saved, in the initial client
-- state, forgotten with a deleted farm.

TheContractorBaleAdverts = {}
TheContractorBaleAdverts_mt = Class(TheContractorBaleAdverts)

-- How many bales an advert can offer: the dialog's choices up to what the
-- farm holds, and what it holds itself.
TheContractorBaleAdverts.BALE_COUNTS = { 6, 10, 15, 20, 30, 40, 50, 75, 100, 150, 200 }
TheContractorBaleAdverts.MIN_BALES = 6
TheContractorBaleAdverts.MAX_BALES = 500

-- How long, in months (the dialog's choices; the server takes only these).
TheContractorBaleAdverts.DURATION_PERIODS = { 1, 2, 3, 6 }

-- A classified in the local paper, a month: flat, only EconomyScale's factor.
TheContractorBaleAdverts.FEE_PER_PERIOD = 20

-- Months after buying from an advert before a farmer answers another.
TheContractorBaleAdverts.BUY_GAP_PERIODS = 2

-- Why an advert can't be placed (canPlace).
TheContractorBaleAdverts.PROBLEM = {
    NO_COMPANY = "noCompany",
    FILL_TYPE = "fillType",
    COUNT = "count",
    DURATION = "duration",
    NOT_HELD = "notHeld",
    FUNDS = "funds",
}

function TheContractorBaleAdverts.new()
    local self = {}
    setmetatable(self, TheContractorBaleAdverts_mt)

    -- adverts[farmId][fillTypeName] = { baleCount, endPeriodIndex }.
    self.adverts = {}
    -- Server: boughtPeriods[farmerId] = the month (period index) they last
    -- bought from an advert.
    self.boughtPeriods = {}

    return self
end

-- Reading (every machine) ---------------------------------------------------------

function TheContractorBaleAdverts.isAdvertisable(fillTypeName)
    for _, name in ipairs(TheContractorYardBales.FILL_TYPE_NAMES) do
        if name == fillTypeName then
            return true
        end
    end
    return false
end

function TheContractorBaleAdverts.isValidDuration(durationPeriods)
    for _, choice in ipairs(TheContractorBaleAdverts.DURATION_PERIODS) do
        if choice == durationPeriods then
            return true
        end
    end
    return false
end

-- The fee for so many months (EconomyScale's factor live, nothing else).
function TheContractorBaleAdverts.getFee(durationPeriods)
    local amount = TheContractorBaleAdverts.FEE_PER_PERIOD * (durationPeriods or 0)
    return TCEconomyScale.scale(amount)
end

-- The month (period index) an advert placed today for so many months lapses
-- at the start of: the months paid for, after the rest of this one when
-- it's underway.
function TheContractorBaleAdverts.getEndPeriodIndex(durationPeriods)
    local endPeriodIndex = TCCalendar.getPeriodIndex() + durationPeriods
    if TheContractorAdvertising.isMonthUnderway() then
        endPeriodIndex = endPeriodIndex + 1
    end
    return endPeriodIndex
end

-- The farm's advert for a fill type: { baleCount, endPeriodIndex }, or nil.
function TheContractorBaleAdverts:getAdvert(farmId, fillTypeName)
    local byFillType = self.adverts[farmId]
    return byFillType ~= nil and byFillType[fillTypeName] or nil
end

-- The farm's adverts in FILL_TYPE_NAMES order: { { fillTypeName, baleCount,
-- endPeriodIndex } }.
function TheContractorBaleAdverts:getAdverts(farmId)
    local adverts = {}
    for _, fillTypeName in ipairs(TheContractorYardBales.FILL_TYPE_NAMES) do
        local advert = self:getAdvert(farmId, fillTypeName)
        if advert ~= nil then
            table.insert(adverts, { fillTypeName = fillTypeName, baleCount = advert.baleCount,
                endPeriodIndex = advert.endPeriodIndex })
        end
    end
    return adverts
end

function TheContractorBaleAdverts:hasAdvert(farmId)
    return self.adverts[farmId] ~= nil and next(self.adverts[farmId]) ~= nil
end

-- How many bales of a fill type the farm holds, every size (124's holdings).
function TheContractorBaleAdverts.getHeldCount(holdings, fillTypeIndex)
    local count = 0
    for _, sizeCount in pairs(holdings[fillTypeIndex] or {}) do
        count = count + sizeCount
    end
    return count
end

-- The bale counts the dialog offers when the farm holds held: BALE_COUNTS
-- up to held, then held itself. Empty under MIN_BALES.
function TheContractorBaleAdverts.getCountChoices(held)
    local B = TheContractorBaleAdverts
    local choices = {}
    held = math.min(held or 0, B.MAX_BALES)
    if held < B.MIN_BALES then
        return choices
    end
    for _, count in ipairs(B.BALE_COUNTS) do
        if count < held then
            table.insert(choices, count)
        end
    end
    table.insert(choices, held)
    return choices
end

-- Whether the farm can place the advert: true, or false and a PROBLEM.
-- holdings (124's) default to the farm's own.
function TheContractorBaleAdverts:canPlace(farmId, fillTypeName, baleCount, durationPeriods, holdings)
    local B = TheContractorBaleAdverts
    local tc = g_currentMission.TheContractor
    if tc.Company == nil or not tc.Company:hasCompany(farmId) then
        return false, B.PROBLEM.NO_COMPANY
    end
    local fillTypeIndex = B.isAdvertisable(fillTypeName) and g_fillTypeManager:getFillTypeIndexByName(fillTypeName) or nil
    if fillTypeIndex == nil then
        return false, B.PROBLEM.FILL_TYPE
    end
    if type(baleCount) ~= "number" or baleCount < B.MIN_BALES or baleCount > B.MAX_BALES then
        return false, B.PROBLEM.COUNT
    end
    if not B.isValidDuration(durationPeriods) then
        return false, B.PROBLEM.DURATION
    end
    holdings = holdings or TheContractorYardBales.getHoldings(farmId)
    if B.getHeldCount(holdings, fillTypeIndex) < baleCount then
        return false, B.PROBLEM.NOT_HELD
    end
    local farm = g_farmManager:getFarmById(farmId)
    if farm == nil or farm:getBalance() < B.getFee(durationPeriods) then
        return false, B.PROBLEM.FUNDS
    end
    return true
end

-- Changing it (server) ---------------------------------------------------------------

local function broadcast(farmId, fillTypeName, advert)
    if g_server ~= nil then
        g_server:broadcastEvent(TCBaleAdvertStateEvent.new(farmId, fillTypeName,
            advert ~= nil and advert.baleCount or 0, advert ~= nil and advert.endPeriodIndex or 0))
    end
end

-- Server, after canPlace: charges the fee and places (or replaces) it.
function TheContractorBaleAdverts:place(farmId, fillTypeName, baleCount, durationPeriods)
    if not g_currentMission:getIsServer() then
        return false
    end
    local fee = TheContractorBaleAdverts.getFee(durationPeriods)
    if fee > 0 then
        g_currentMission:addMoney(-fee, farmId, MoneyType.TC_ADVERTISING, true, true)
    end
    local advert = { baleCount = baleCount, endPeriodIndex = TheContractorBaleAdverts.getEndPeriodIndex(durationPeriods) }
    self:applyAdvert(farmId, fillTypeName, advert.baleCount, advert.endPeriodIndex)
    broadcast(farmId, fillTypeName, advert)
    TCLog.info("TheContractor: farm %d advertises %d %s bales until month %d, for %.0f", farmId, baleCount,
        fillTypeName, advert.endPeriodIndex, fee)
    return true
end

-- Server: takes the farm's advert for a fill type down (no refund).
function TheContractorBaleAdverts:withdraw(farmId, fillTypeName)
    if not g_currentMission:getIsServer() or self:getAdvert(farmId, fillTypeName) == nil then
        return false
    end
    self:applyAdvert(farmId, fillTypeName, 0, 0)
    broadcast(farmId, fillTypeName, nil)
    TCLog.info("TheContractor: farm %d withdraws its %s bale advert", farmId, fillTypeName)
    return true
end

-- Server, 124's onJobAccepted for a job answering an advert: what it asked
-- for comes off the advert, which ends when nothing's left.
function TheContractorBaleAdverts:onReplyAccepted(farmId, fillTypeName, baleCount)
    local advert = self:getAdvert(farmId, fillTypeName)
    if advert == nil then
        return
    end
    local left = math.max(0, advert.baleCount - (baleCount or 0))
    self:applyAdvert(farmId, fillTypeName, left, advert.endPeriodIndex)
    broadcast(farmId, fillTypeName, self:getAdvert(farmId, fillTypeName))
    TCLog.info("TheContractor: farm %d's %s bale advert has %d bales left", farmId, fillTypeName, left)
end

-- Server, 124's finishDelivery for a reply delivered: the farmer's stocked up.
function TheContractorBaleAdverts:onFarmerBought(farmerId)
    if farmerId ~= nil then
        self.boughtPeriods[farmerId] = TCCalendar.getPeriodIndex()
    end
end

-- Server: whether a farmer bought from an advert under BUY_GAP_PERIODS ago.
function TheContractorBaleAdverts:isFarmerStocked(farmerId)
    local bought = self.boughtPeriods[farmerId]
    return bought ~= nil and TCCalendar.getPeriodIndex() < bought + TheContractorBaleAdverts.BUY_GAP_PERIODS
end

-- 128: a retired farmer's successor takes on their stock.
function TheContractorBaleAdverts:replacePerson(oldId, newId)
    if self.boughtPeriods[oldId] ~= nil then
        self.boughtPeriods[newId] = self.boughtPeriods[oldId]
        self.boughtPeriods[oldId] = nil
    end
end

-- Every machine: sets an advert, or with no bales (or no month) clears it.
function TheContractorBaleAdverts:applyAdvert(farmId, fillTypeName, baleCount, endPeriodIndex)
    if (baleCount or 0) > 0 and (endPeriodIndex or 0) > 0 then
        self.adverts[farmId] = self.adverts[farmId] or {}
        self.adverts[farmId][fillTypeName] = { baleCount = baleCount, endPeriodIndex = endPeriodIndex }
        return
    end
    local byFillType = self.adverts[farmId]
    if byFillType ~= nil then
        byFillType[fillTypeName] = nil
        if next(byFillType) == nil then
            self.adverts[farmId] = nil
        end
    end
end

-- Server, each day: an advert whose month has come ends.
function TheContractorBaleAdverts:startDailyTick()
    if g_currentMission:getIsServer() then
        g_messageCenter:subscribe(MessageType.DAY_CHANGED, self.onDayChanged, self)
    end
end

function TheContractorBaleAdverts:stopDailyTick()
    if g_messageCenter ~= nil then
        g_messageCenter:unsubscribeAll(self)
    end
end

function TheContractorBaleAdverts:onDayChanged()
    local periodIndex = TCCalendar.getPeriodIndex()
    local lapsed = {}
    for farmId, byFillType in pairs(self.adverts) do
        for fillTypeName, advert in pairs(byFillType) do
            if periodIndex >= advert.endPeriodIndex then
                table.insert(lapsed, { farmId = farmId, fillTypeName = fillTypeName })
            end
        end
    end
    for _, entry in ipairs(lapsed) do
        self:applyAdvert(entry.farmId, entry.fillTypeName, 0, 0)
        broadcast(entry.farmId, entry.fillTypeName, nil)
        TCLog.info("TheContractor: farm %d's %s bale advert has run its time", entry.farmId, entry.fillTypeName)
    end
end

-- A farm deleted in multiplayer (TCFarmDeletion), on every machine.
function TheContractorBaleAdverts:forgetFarm(farmId)
    self.adverts[farmId] = nil
end

-- Save and stream ---------------------------------------------------------------------

function TheContractorBaleAdverts:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    self.adverts = {}
    local i = 0
    while true do
        local key = string.format("%s.baleAdverts.advert(%d)", TheContractor.SaveKey, i)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local farmId = getXMLInt(xmlFile, key .. "#farmId")
        local fillTypeName = getXMLString(xmlFile, key .. "#fillType")
        if farmId ~= nil and fillTypeName ~= nil and TheContractorBaleAdverts.isAdvertisable(fillTypeName) then
            self:applyAdvert(farmId, fillTypeName, getXMLInt(xmlFile, key .. "#bales") or 0,
                getXMLInt(xmlFile, key .. "#endPeriodIndex") or 0)
        end
        i = i + 1
    end
    self.boughtPeriods = {}
    i = 0
    while true do
        local key = string.format("%s.baleAdverts.bought(%d)", TheContractor.SaveKey, i)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local farmerId = getXMLInt(xmlFile, key .. "#farmerId")
        local periodIndex = getXMLInt(xmlFile, key .. "#periodIndex")
        if farmerId ~= nil and periodIndex ~= nil then
            self.boughtPeriods[farmerId] = periodIndex
        end
        i = i + 1
    end
end

function TheContractorBaleAdverts:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local farmIds = {}
    for farmId in pairs(self.adverts) do
        table.insert(farmIds, farmId)
    end
    table.sort(farmIds)
    local i = 0
    for _, farmId in ipairs(farmIds) do
        for _, advert in ipairs(self:getAdverts(farmId)) do
            local key = string.format("%s.baleAdverts.advert(%d)", TheContractor.SaveKey, i)
            setXMLInt(xmlFile, key .. "#farmId", farmId)
            setXMLString(xmlFile, key .. "#fillType", advert.fillTypeName)
            setXMLInt(xmlFile, key .. "#bales", advert.baleCount)
            setXMLInt(xmlFile, key .. "#endPeriodIndex", advert.endPeriodIndex)
            i = i + 1
        end
    end
    -- Only a gap still running is worth keeping.
    local farmerIds = {}
    for farmerId in pairs(self.boughtPeriods) do
        if self:isFarmerStocked(farmerId) then
            table.insert(farmerIds, farmerId)
        end
    end
    table.sort(farmerIds)
    for index, farmerId in ipairs(farmerIds) do
        local key = string.format("%s.baleAdverts.bought(%d)", TheContractor.SaveKey, index - 1)
        setXMLInt(xmlFile, key .. "#farmerId", farmerId)
        setXMLInt(xmlFile, key .. "#periodIndex", self.boughtPeriods[farmerId])
    end
end

function TheContractorBaleAdverts:writeInitialClientState(streamId, connection)
    local entries = {}
    for farmId in pairs(self.adverts) do
        for _, advert in ipairs(self:getAdverts(farmId)) do
            advert.farmId = farmId
            table.insert(entries, advert)
        end
    end
    streamWriteInt32(streamId, #entries)
    for _, advert in ipairs(entries) do
        streamWriteInt32(streamId, advert.farmId)
        streamWriteString(streamId, advert.fillTypeName)
        streamWriteInt32(streamId, advert.baleCount)
        streamWriteInt32(streamId, advert.endPeriodIndex)
    end
end

function TheContractorBaleAdverts:readInitialClientState(streamId, connection)
    self.adverts = {}
    local count = streamReadInt32(streamId)
    for _ = 1, count do
        local farmId = streamReadInt32(streamId)
        local fillTypeName = streamReadString(streamId)
        local baleCount = streamReadInt32(streamId)
        local endPeriodIndex = streamReadInt32(streamId)
        self:applyAdvert(farmId, fillTypeName, baleCount, endPeriodIndex)
    end
end
