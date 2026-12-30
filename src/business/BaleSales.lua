-- Buying bales from farmers (279): farmers with straw, hay or silage bales
-- to spare put them up for sale in the Supplies tab's Bales view, cheaper
-- than the shop's. The farm picks a lot, pays, and the bales are put out in
-- the farmer's yard for it to fetch.
--
-- The lots (server, refreshLots): one list for every farm, a lot being what
-- one farmer (with any land, canSell) has of one fill type, in one of
-- the shop's own round bales (124's getShopBales), so there's always a shop
-- price to go by and a bale vanilla knows. Each month every farmer uses or
-- sells some (USE_SHARE) and makes some (MADE, by the game's periods, 1 being
-- early spring, so a southern map follows its own summer), up to MAX_STOCK.
-- One purchase is only what the area takes (lot.maxPurchase).
-- The month the stock is for is stockedPeriodIndex, checked in update, so a
-- new save, a load and a new month all come through the same way. The list is
-- all of it: a farmer who won't sell to a farm is listed all the same, and
-- getBuyProblem says why it can't buy.
--
-- The price (getPricePerLiter): SHOP_SHARE of the shop's, moved by up to
-- SEASON_SWING for how scarce they are and RELATIONSHIP_SWING for what the
-- farmer thinks of the farm. Never under what farmers pay for bales that
-- day (124's rate) times RESALE_MARGIN, so buying from one farmer to sell
-- to another doesn't pay, and never over SHOP_CAP of the shop's. The shop's
-- price is vanilla's, EconomyScale's already: it's never scaled here.
--
-- Buying (requestBuy, from TCBaleSalesEvent): refused, with nothing charged,
-- for any PROBLEM. The bales are spawned standing in rows on a clear area of
-- the yard, the farm's own from then on, whatever happens next.
--
-- A farmer with no yard to use (none, or a player's bought it) puts them at
-- the edge of one of their grass fields (234's pickFieldDrop, yard.fieldDrop,
-- and the collection's fieldId, else 0), with no telehandler and the grass
-- left as it is. That field's protected until the last has gone
-- (isFieldInUse), job or no job. With no grass field free they keep their
-- stock but aren't listed (lot.isListed, updateListed: the server's to say).
--
-- The collection job (JOB_TYPES' collectBales): made already accepted, for
-- nothing, due the end of the day, or of the next from LATE_HOUR. It's 124's
-- job.yardDelivery with yard.collect set, so the farmer's telehandler comes
-- out, is held and goes home as 124's does (yard.noKit when it's away or
-- there's only room for the bales). It's noConsequences (141):
--   done     none of the bales are left in the area
--   missed   MISSED_LOSS with the farmer, once, and a message asking for
--            them to be fetched. The bales stay where they are.
--
-- A collection: { id, farmId, farmerId, jobId, fillTypeName, baleSize,
-- baleCount, fieldId, x, z, rotY, width, length, and on the server baleIds, those
-- still to fetch by uniqueId }. It holds the marking and the map's circle
-- until the last bale's gone, so it outlives a missed job, and keeps
-- anything else from being put down on them (getAreas). A bale's gone once
-- it's CLEAR_DISTANCE past the area's edge, so the job isn't done (and the
-- telehandler sent home) while the last one's being loaded beside it.
--
-- State: lots and collections, server-authoritative: TCBaleSalesEvent sends
-- both whole (they're short), and they're saved and in the initial client
-- state. The bales' own model filenames and uniqueIds are the server's.

TheContractorBaleSales = {}
TheContractorBaleSales_mt = Class(TheContractorBaleSales)

table.insert(FinanceStats.statNames, "tcBalePurchase")
FinanceStats.statNameToIndex["tcBalePurchase"] = #FinanceStats.statNames

TheContractorBaleSales.JOB_TYPE = "collectBales"
TheContractorBaleSales.MESSAGE_KIND = "baleCollection"
TheContractorBaleSales.SHOW_ON_MAP_ACTION = { key = "showOnMap", textKey = "tc_auction_showOnMap" }

-- A farmer's bales made each month, by the game's period, give or take
-- MADE_SPREAD: hay from the summer's cuts, straw after harvest, and silage
-- cut several times from spring to autumn.
TheContractorBaleSales.MADE = {
    STRAW = { 0, 0, 0, 0, 20, 50, 25, 5, 0, 0, 0, 0 },
    DRYGRASS_WINDROW = { 0, 0, 10, 25, 50, 25, 10, 0, 0, 0, 0, 0 },
    SILAGE = { 0, 0, 25, 15, 20, 15, 20, 10, 0, 0, 0, 0 },
}
TheContractorBaleSales.MADE_SPREAD = 0.5
-- The share of what they have that they use, or sell elsewhere, each month,
-- by the game's period: little while it's being made, then more and more as
-- the animals are housed, till there's none to spare by the end of winter
-- (hay and silage till the first cuts, straw till harvest). A farmer with a
-- yard but no animals uses LIGHT_USE of that, so has a few left by then.
TheContractorBaleSales.USE_SHARE = {
    STRAW = { 0.8, 1, 1, 1, 0.12, 0.12, 0.12, 0.15, 0.25, 0.35, 0.45, 0.6 },
    DRYGRASS_WINDROW = { 1, 1, 0.12, 0.12, 0.12, 0.12, 0.12, 0.2, 0.3, 0.45, 0.6, 1 },
    SILAGE = { 1, 1, 0.3, 0.3, 0.3, 0.3, 0.3, 0.3, 0.4, 0.5, 0.7, 1 },
}
TheContractorBaleSales.LIGHT_USE = 0.5
-- Stock made from nothing is run on this many months, so it's a usual one.
TheContractorBaleSales.WARM_UP_MONTHS = 12
-- The most of each a farmer keeps.
TheContractorBaleSales.MAX_STOCK = 75

-- How plentiful each is by the game's period, for its price: 1 is an ordinary month.
TheContractorBaleSales.SEASON = {
    STRAW = { 0.4, 0.3, 0.3, 0.3, 1, 2, 2, 1.5, 1, 0.8, 0.6, 0.5 },
    DRYGRASS_WINDROW = { 0.5, 0.4, 0.4, 1, 2, 2, 1.5, 1.2, 1, 0.8, 0.6, 0.5 },
    SILAGE = { 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1 },
}

TheContractorBaleSales.SHOP_SHARE = { STRAW = 0.75, DRYGRASS_WINDROW = 0.75, SILAGE = 0.65 }
TheContractorBaleSales.SEASON_SWING = 0.05
TheContractorBaleSales.RELATIONSHIP_SWING = 0.05
TheContractorBaleSales.RESALE_MARGIN = 1.05
TheContractorBaleSales.SHOP_CAP = 0.95

-- Bought from this hour on, the bales have till the end of the next day.
TheContractorBaleSales.LATE_HOUR = 14
TheContractorBaleSales.MISSED_LOSS = 2
TheContractorBaleSales.MISSED_REASON = "balesNotCollected"

-- Laying them out (metres): between bales, and in from the area's edge.
TheContractorBaleSales.BALE_GAP = 0.4
TheContractorBaleSales.EDGE_GAP = 0.5
TheContractorBaleSales.DROP_HEIGHT = 0.05
-- Silage bales' wrap: black (vanilla's own is white).
TheContractorBaleSales.WRAP_COLOR = { 0.02, 0.02, 0.02 }

TheContractorBaleSales.CLEAR_DISTANCE = 5
TheContractorBaleSales.CHECK_MS = 1000
-- How often the farmers with only fields are looked at for a free one.
TheContractorBaleSales.LISTED_CHECK_MS = 10000

-- Why a purchase is refused (the end of its tc_baleSales_problem_ key).
TheContractorBaleSales.PROBLEM = {
    GONE = "gone",
    COUNT = "count",
    REFUSES = "refuses",
    BUSY = "busy",
    FUNDS = "funds",
    NO_ROOM = "noRoom",
    NO_FIELD = "noField",
    PERMISSION = "permission",
    FAILED = "failed",
}

function TheContractorBaleSales.new()
    local self = {}
    setmetatable(self, TheContractorBaleSales_mt)

    -- id -> { id, farmerId, fillTypeName, baleSize (litres), isRoundbale,
    -- baleCount, maxPurchase (the most bought at once), isListed (false: a
    -- farmer with nowhere to put them now), and on the server baleFilename,
    -- isWrapped, variationId }.
    self.lots = {}
    self.nextLotId = 1
    -- id -> collection (see the header).
    self.collections = {}
    self.nextCollectionId = 1
    -- Server: the month the list was last changed for (nil: never).
    self.stockedPeriodIndex = nil
    self.checkMs = 0
    -- Due at once.
    self.listedCheckMs = TheContractorBaleSales.LISTED_CHECK_MS

    MoneyType.TC_BALE_PURCHASE = MoneyType.register("tcBalePurchase", "tc_moneyType_balePurchase")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1

    return self
end

-- Every machine, at load.
function TheContractorBaleSales:register(inbox)
    inbox:registerMessageKind(TheContractorBaleSales.MESSAGE_KIND, {
        category = "job",
        chipTone = "warn",
        fromFarmer = true,
        getArgs = function(message)
            return TheContractorBaleSales.getMessageArgs(message)
        end,
        onClientAction = function(message, actionKey)
            if actionKey ~= TheContractorBaleSales.SHOW_ON_MAP_ACTION.key then
                return false
            end
            self:showOnMap(message.payload ~= nil and message.payload.collectionId or nil)
            return true
        end,
    })
end

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

local function isCollectJob(job)
    return job ~= nil and job.yardDelivery ~= nil and job.yardDelivery.collect == true
end

local function getPersonName(farmerId)
    local farmers = g_currentMission.TheContractor.Farmers
    local person = farmers ~= nil and farmers:getPerson(farmerId) or nil
    return person ~= nil and person.name or g_i18n:getText("tc_inbox_customerUnknown")
end

-- Reading (every machine) ---------------------------------------------------------

function TheContractorBaleSales.isCollectJob(job)
    return isCollectJob(job)
end

function TheContractorBaleSales:getLot(lotId)
    return self.lots[lotId]
end

-- Whether a farmer has nowhere but a field to put bales out.
function TheContractorBaleSales.isFieldSeller(farmer)
    return TheContractorFieldBreakdowns.getUsableYard(farmer) == nil
end

-- Whether a farmer has anywhere at all to: a yard, or a field.
function TheContractorBaleSales.canSell(farmer)
    return farmer ~= nil and not farmer.isOfficial and (not TheContractorBaleSales.isFieldSeller(farmer) or
        TheContractorYardBales.getNearestField(farmer, 0, 0) ~= nil)
end

-- Whether a lot still has its farmer, with somewhere to put the bales.
function TheContractorBaleSales.isLotValid(lot)
    local farmer = g_currentMission.TheContractor.Farmers:getPerson(lot.farmerId)
    return TheContractorBaleSales.canSell(farmer)
end

-- Everything there is for sale, in FILL_TYPE_NAMES order, whether or not the
-- farm can buy it (getBuyProblem). Not a farmer's with nowhere to put them.
function TheContractorBaleSales:getLots(farmId)
    local order = {}
    for i, fillTypeName in ipairs(TheContractorYardBales.FILL_TYPE_NAMES) do
        order[fillTypeName] = i
    end
    local lots = {}
    for _, lot in pairs(self.lots) do
        if lot.isListed ~= false and TheContractorBaleSales.isLotValid(lot) and
                self:getPricePerBale(farmId, lot) ~= nil then
            table.insert(lots, lot)
        end
    end
    table.sort(lots, function(a, b)
        if a.fillTypeName ~= b.fillTypeName then
            return order[a.fillTypeName] < order[b.fillTypeName]
        end
        return a.id < b.id
    end)
    return lots
end

-- How plentiful a fill type is this month (SEASON).
function TheContractorBaleSales.getSeason(fillTypeName)
    local period = (TCCalendar.getPeriodIndex() - 1) % Environment.PERIODS_IN_YEAR + 1
    local season = TheContractorBaleSales.SEASON[fillTypeName]
    return season ~= nil and season[period] or 0
end

-- What a farmer asks the farm for a litre, or nil when the shop doesn't sell
-- the fill type's bales.
function TheContractorBaleSales:getPricePerLiter(farmId, lot)
    local B = TheContractorBaleSales
    local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(lot.fillTypeName)
    local shopPrice = fillTypeIndex ~= nil and TheContractorYardBales.getShopPricePerLiter(fillTypeIndex) or nil
    if shopPrice == nil then
        return nil
    end
    local scarcity = clamp(1 - B.getSeason(lot.fillTypeName), -1, 1)
    local score = g_currentMission.TheContractor.Relationships:getScore(farmId, lot.farmerId) or 0
    local liking = clamp(score / TheContractorRelationships.MAX_SCORE, -1, 1)
    local price = shopPrice * B.SHOP_SHARE[lot.fillTypeName] *
        (1 + scarcity * B.SEASON_SWING - liking * B.RELATIONSHIP_SWING)
    -- Not TCEconomyScale.scale, which rounds to whole money.
    local resale = TheContractorYardBales.getBasePricePerLiter(fillTypeIndex) * TCEconomyScale.getFactor()
    return math.min(math.max(price, resale * B.RESALE_MARGIN), shopPrice * B.SHOP_CAP)
end

-- A bale's price, whole, or nil.
function TheContractorBaleSales:getPricePerBale(farmId, lot)
    local perLiter = self:getPricePerLiter(farmId, lot)
    return perLiter ~= nil and math.floor(perLiter * lot.baleSize + 0.5) or nil
end

-- The shop's price for as many litres as one of the lot's bales, or nil.
function TheContractorBaleSales.getShopPricePerBale(lot)
    local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(lot.fillTypeName)
    local perLiter = fillTypeIndex ~= nil and TheContractorYardBales.getShopPricePerLiter(fillTypeIndex) or nil
    return perLiter ~= nil and math.floor(perLiter * lot.baleSize + 0.5) or nil
end

-- The most of a lot that can be bought at once.
function TheContractorBaleSales.getMaxPurchase(lot)
    return math.min(lot.baleCount, lot.maxPurchase or lot.baleCount)
end

-- Why the farm can't buy so many of a lot now (PROBLEM), or nil. Whether the
-- yard has room is only known on the server, as they're bought.
function TheContractorBaleSales:getBuyProblem(farmId, lotId, baleCount)
    local B = TheContractorBaleSales
    local tc = g_currentMission.TheContractor
    local lot = self:getLot(lotId)
    local perBale = lot ~= nil and B.isLotValid(lot) and self:getPricePerBale(farmId, lot) or nil
    if perBale == nil or lot.isListed == false or tc.Company == nil or not tc.Company:hasCompany(farmId) then
        return B.PROBLEM.GONE
    end
    if type(baleCount) ~= "number" or baleCount < 1 or baleCount ~= math.floor(baleCount) or
            baleCount > (lot.maxPurchase or baleCount) then
        return B.PROBLEM.COUNT
    end
    if baleCount > lot.baleCount then
        return B.PROBLEM.GONE
    end
    if tc.Relationships:refuses(farmId, lot.farmerId) then
        return B.PROBLEM.REFUSES
    end
    local _, busyFarmers = TheContractorYardBales.getOpenJobs()
    if busyFarmers[lot.farmerId] then
        return B.PROBLEM.BUSY
    end
    local farm = g_farmManager:getFarmById(farmId)
    if farm == nil or farm:getBalance() < perBale * baleCount then
        return B.PROBLEM.FUNDS
    end
    return nil
end

-- Whether a lot's bales would go at the edge of a field, not in a yard.
function TheContractorBaleSales.isFieldLot(lot)
    return TheContractorBaleSales.isFieldSeller(g_currentMission.TheContractor.Farmers:getPerson(lot.farmerId))
end

-- Whether the farmer's telehandler and fork are free to come out. Never to a
-- field.
function TheContractorBaleSales.isKitFree(lot)
    local farmer = g_currentMission.TheContractor.Farmers:getPerson(lot.farmerId)
    return farmer ~= nil and not TheContractorBaleSales.isFieldSeller(farmer) and
        TheContractorYardBales.getKit(farmer) ~= nil
end

-- The day bales bought now are to be collected by.
function TheContractorBaleSales.getDeadlineDay()
    local environment = g_currentMission.environment
    local isLate = (environment.currentHour or 0) >= TheContractorBaleSales.LATE_HOUR
    return environment.currentMonotonicDay + (isLate and 1 or 0)
end

-- Where bought bales still lie, as areas (TCYardBays), for whatever else is
-- put down in a yard to keep off.
function TheContractorBaleSales:getAreas()
    local areas = {}
    for _, collection in pairs(self.collections) do
        table.insert(areas, TCYardBays.makeArea(collection.x, collection.z, collection.rotY, collection.width,
            collection.length))
    end
    return areas
end

-- Whether bought bales are still lying at a field's edge (Jobs:isFieldProtected).
function TheContractorBaleSales:isFieldInUse(fieldId)
    for _, collection in pairs(self.collections) do
        if fieldId ~= 0 and collection.fieldId == fieldId then
            return true
        end
    end
    return false
end

-- A farm's collections by the key of their marking and circle, "bales_<id>".
function TheContractorBaleSales:getMarkedCollections(farmId)
    local marked = {}
    for id, collection in pairs(self.collections) do
        if collection.farmId == farmId then
            marked["bales_" .. id] = collection
        end
    end
    return marked
end

-- The message's text: which bales, how many were left, and the farmer.
function TheContractorBaleSales.getMessageArgs(message)
    local payload = message.payload or {}
    return { g_i18n:getText("tc_yardBales_fill_" .. tostring(payload.fillTypeName)), payload.baleCount or 0,
        getPersonName(payload.farmerId) }
end

-- Client: the in-game map, on a collection's circle. Nothing once they've gone.
function TheContractorBaleSales:showOnMap(collectionId)
    local hotspot = collectionId ~= nil and TCJobHotspots.machineHotspotsByJobId["bales_" .. collectionId] or nil
    local menu = g_inGameMenu
    if hotspot == nil or menu == nil or menu.openMapOverview == nil then
        return
    end
    menu:openMapOverview()
    local map = menu.pageMapOverview ~= nil and menu.pageMapOverview.ingameMap or nil
    if map ~= nil and map.panToHotspot ~= nil then
        map:panToHotspot(hotspot)
    end
end

-- Every machine, from Jobs:registerJob as the job's made: the farm's players
-- are told the bales are there, and by when they're wanted out.
function TheContractorBaleSales.showBoughtNotification(job)
    if g_currentMission:getFarmId() ~= job.farmId or g_currentMission.addIngameNotification == nil then
        return
    end
    local yard = job.yardDelivery
    g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_OK,
        string.format(g_i18n:getText("tc_baleSales_boughtNotification"), yard.baleCount or 0,
            g_i18n:getText("tc_yardBales_fill_" .. tostring(yard.fillTypeName)), job:getLocationText(),
            TCCalendar.formatDay(job.deadlineDay)))
end

-- Client: the server's answer to this player's purchase (nil: it's done, and
-- the job's notification says so).
function TheContractorBaleSales.onAnswer(problem)
    if problem ~= nil then
        InfoDialog.show(g_i18n:getText("tc_baleSales_problem_" .. problem))
    end
end

-- The lots (server) -----------------------------------------------------------------

-- The shop's bales a fill type can be sold as: { baleFilename, liters,
-- isRoundbale, isWrapped, variationId }, only ones vanilla's manager knows
-- (or they'd never load), and only round ones (the user's call).
function TheContractorBaleSales.getBaleModels(fillTypeName)
    local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(fillTypeName)
    local models = {}
    for _, bale in ipairs(TheContractorYardBales.getShopBales()) do
        local baleIndex = bale.fillTypeIndex == fillTypeIndex and bale.baleFilename ~= nil and
            g_baleManager:getBaleTypeIndexByXMLFilename(bale.baleFilename) or nil
        if baleIndex ~= nil and g_baleManager:getIsRoundBale(baleIndex) then
            table.insert(models, { baleFilename = bale.baleFilename, liters = bale.liters,
                isRoundbale = true, isWrapped = bale.isWrapped == true,
                variationId = bale.variationId })
        end
    end
    return models
end

local function pick(list, random)
    return list[math.min(#list, math.floor(random() * #list) + 1)]
end

-- A new lot, with no bales in it yet: one of the bales the shop has of the
-- fill type. Nil when there's nothing to sell it as.
function TheContractorBaleSales.makeLot(farmer, fillTypeName, random)
    local models = TheContractorBaleSales.getBaleModels(fillTypeName)
    if #models == 0 then
        return nil
    end
    local model = pick(models, random)
    local maxPurchase = #TheContractorBaleSales.getLayout(model.baleFilename)
    -- Another mod's bales, too big for the area.
    if maxPurchase < 1 then
        return nil
    end
    return {
        farmerId = farmer.id,
        fillTypeName = fillTypeName,
        baleSize = model.liters,
        isRoundbale = model.isRoundbale,
        baleCount = 0,
        maxPurchase = maxPurchase,
        baleFilename = model.baleFilename,
        isWrapped = model.isWrapped,
        variationId = model.variationId,
    }
end

-- How much of USE_SHARE a farmer uses: all of it with animals to feed on
-- their land, or no yard (sold on, with nowhere to keep them), else
-- LIGHT_USE of it.
function TheContractorBaleSales.getUseRate(farmer)
    if TheContractorBaleSales.isFieldSeller(farmer) then
        return 1
    end
    local yards = g_currentMission.TheContractor.Yards
    if yards:getYardUses(farmer.yardFarmlandId).husbandryCount > 0 then
        return 1
    end
    for _, farmlandId in ipairs(farmer.farmlandIds or {}) do
        if yards:getYardUses(farmlandId).husbandryCount > 0 then
            return 1
        end
    end
    return TheContractorBaleSales.LIGHT_USE
end

-- What a farmer has of a fill type a month on: some used, some made.
function TheContractorBaleSales.getNextStock(fillTypeName, baleCount, periodIndex, useRate, random)
    local B = TheContractorBaleSales
    local period = (periodIndex - 1) % Environment.PERIODS_IN_YEAR + 1
    local made = B.MADE[fillTypeName][period]
    local used = B.USE_SHARE[fillTypeName][period] * useRate
    local spread = 1 + (random() * 2 - 1) * B.MADE_SPREAD
    -- The last random() rounds it to whole bales, fair either way.
    return clamp(math.floor(baleCount * (1 - used) + made * spread + random()), 0, B.MAX_STOCK)
end

-- Server: whether each lot's farmer has somewhere to put bales now: a yard,
-- or a free grass field. Returns whether any changed.
function TheContractorBaleSales:updateListed()
    local B = TheContractorBaleSales
    local farmers = g_currentMission.TheContractor.Farmers
    local listed, changed = {}, false
    for _, lot in pairs(self.lots) do
        if listed[lot.farmerId] == nil then
            local farmer = farmers:getPerson(lot.farmerId)
            listed[lot.farmerId] = farmer ~= nil and (not B.isFieldSeller(farmer) or
                #TheContractorYardBales.getDropFields(farmer, false, true) > 0)
        end
        if (lot.isListed ~= false) ~= listed[lot.farmerId] then
            changed = true
        end
        lot.isListed = listed[lot.farmerId]
    end
    return changed
end

-- Server: lots whose farmer (or their yard) has gone. Returns whether any did.
function TheContractorBaleSales:dropInvalidLots()
    local dropped = false
    for id, lot in pairs(self.lots) do
        if not TheContractorBaleSales.isLotValid(lot) then
            self.lots[id] = nil
            dropped = true
        end
    end
    return dropped
end

-- Server: every farmer's stock brought up to this month. all (new farmers,
-- tcDebug), or a list never made before: from nothing, as a usual farmer's
-- would be by now. fullFillTypeName (tcDebug): as many of that as they keep.
function TheContractorBaleSales:refreshLots(random, all, fullFillTypeName)
    local B = TheContractorBaleSales
    local periodIndex = TCCalendar.getPeriodIndex()
    local months = B.WARM_UP_MONTHS
    if all or self.stockedPeriodIndex == nil then
        self.lots = {}
    else
        months = clamp(periodIndex - self.stockedPeriodIndex, 1, B.WARM_UP_MONTHS)
    end
    self.stockedPeriodIndex = periodIndex
    self:dropInvalidLots()
    local lotsByFarmer = {}
    for _, lot in pairs(self.lots) do
        lotsByFarmer[lot.farmerId] = lotsByFarmer[lot.farmerId] or {}
        lotsByFarmer[lot.farmerId][lot.fillTypeName] = lot
    end
    for _, farmer in ipairs(g_currentMission.TheContractor.Farmers:getFarmers()) do
        if B.canSell(farmer) then
            local held = lotsByFarmer[farmer.id] or {}
            for _, fillTypeName in ipairs(TheContractorYardBales.FILL_TYPE_NAMES) do
                local lot = held[fillTypeName] or B.makeLot(farmer, fillTypeName, random)
                if lot ~= nil then
                    self:restockLot(lot, periodIndex, months, B.getUseRate(farmer), random,
                        fillTypeName == fullFillTypeName)
                end
            end
        end
    end
    self:updateListed()
    self:broadcast()
end

-- Server: one lot run on so many months, up to this one. A lot with nothing
-- left isn't kept.
function TheContractorBaleSales:restockLot(lot, periodIndex, months, useRate, random, isFull)
    local B = TheContractorBaleSales
    local before = lot.baleCount
    for month = periodIndex - months + 1, periodIndex do
        lot.baleCount = B.getNextStock(lot.fillTypeName, lot.baleCount, month, useRate, random)
    end
    if isFull then
        lot.baleCount = B.MAX_STOCK
    end
    if lot.baleCount <= 0 then
        if lot.id ~= nil then
            self.lots[lot.id] = nil
        end
        return
    end
    if lot.id == nil then
        lot.id = self.nextLotId
        self.nextLotId = self.nextLotId + 1
        self.lots[lot.id] = lot
    end
    TCLog.info("TheContractor: bale lot %d: farmer #%d has %d %s bales of %.0f l (%d last month)", lot.id, lot.farmerId,
        lot.baleCount, lot.fillTypeName, lot.baleSize, before)
end

-- Server, once the farmers have been made again (268): their lots went with
-- them, so there's a new list.
function TheContractorBaleSales:onFarmersRegenerated()
    self:refreshLots(math.random, true)
end

function TheContractorBaleSales:broadcast()
    if g_server ~= nil then
        g_server:broadcastEvent(TCBaleSalesEvent.newState())
    end
end

-- Buying (server) ----------------------------------------------------------------------

-- Where bales stand in an area DROP_WIDTH x DROP_LENGTH, from its middle:
-- { { across, along } }, in rows from one end, as many as it takes. Round
-- ones stand on end, so they can't roll away.
function TheContractorBaleSales.getLayout(baleFilename)
    local B = TheContractorBaleSales
    local baleIndex = g_baleManager:getBaleTypeIndexByXMLFilename(baleFilename)
    local desc = baleIndex ~= nil and g_baleManager:getBaleDescByIndex(baleIndex) or nil
    if desc == nil then
        return {}
    end
    local isRound = g_baleManager:getIsRoundBale(baleIndex)
    local across = isRound and desc.diameter or desc.width
    local along = isRound and desc.diameter or desc.length
    if (across or 0) <= 0 or (along or 0) <= 0 then
        return {}
    end
    local width = TheContractorYardBales.DROP_WIDTH - B.EDGE_GAP * 2
    local length = TheContractorYardBales.DROP_LENGTH - B.EDGE_GAP * 2
    local columns = math.floor((width + B.BALE_GAP) / (across + B.BALE_GAP))
    local rows = math.floor((length + B.BALE_GAP) / (along + B.BALE_GAP))
    local spots = {}
    for row = 1, rows do
        for column = 1, columns do
            table.insert(spots, {
                across = (column - (columns + 1) * 0.5) * (across + B.BALE_GAP),
                along = (row - (rows + 1) * 0.5) * (along + B.BALE_GAP),
            })
        end
    end
    return spots
end

-- Puts so many of a lot's bales down in an area, the farm's own. Returns
-- their uniqueIds.
function TheContractorBaleSales.spawnBales(farmId, lot, area, baleCount)
    local B = TheContractorBaleSales
    local ids = {}
    local spots = B.getLayout(lot.baleFilename)
    if #spots == 0 then
        return ids
    end
    local baleIndex = g_baleManager:getBaleTypeIndexByXMLFilename(lot.baleFilename)
    local desc = g_baleManager:getBaleDescByIndex(baleIndex)
    local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(lot.fillTypeName)
    local isRound = g_baleManager:getIsRoundBale(baleIndex)
    -- A quarter turn about X stands a round bale up (TCFieldPreparation's
    -- spawnBales); its heading doesn't matter.
    local rotX, rotY = isRound and math.pi * 0.5 or 0, isRound and 0 or area.rotY
    local height = isRound and desc.width or desc.height
    local sinY, cosY = math.sin(area.rotY), math.cos(area.rotY)
    for i = 1, math.min(baleCount, #spots) do
        local spot = spots[i]
        local x = area.x + cosY * spot.across + sinY * spot.along
        local z = area.z - sinY * spot.across + cosY * spot.along
        -- On a yard's paving, not in it.
        local groundY = TCZoneOutlines.getFloorY(x, z, getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z), false)
        local bale = Bale.new(true, g_client ~= nil)
        if bale:loadFromConfigXML(lot.baleFilename, x, groundY + height * 0.5 + B.DROP_HEIGHT, z, rotX, rotY, 0) then
            bale:setFillType(fillTypeIndex)
            bale:setFillLevel(lot.baleSize)
            bale:setOwnerFarmId(farmId, true)
            if lot.variationId ~= nil then
                bale:setVariationId(lot.variationId)
            end
            bale:register()
            -- As vanilla's shop does its wrapped silage: silage doesn't
            -- ferment, so it's ready as it is.
            if lot.isWrapped then
                bale:setWrappingState(1)
                bale:setColor(unpack(B.WRAP_COLOR))
            end
            table.insert(ids, bale:getUniqueId())
        end
    end
    return ids
end

-- Where in a farmer's yard bales go: the area, the field nearest it (or nil
-- for no room), and the farmer's kit: beside them if there's room for both,
-- else nil.
function TheContractorBaleSales.pickYardArea(farmer, yardFarmlandId)
    local kit = TheContractorYardBales.getKit(farmer)
    local area = nil
    if kit ~= nil then
        area = TheContractorYardBales.pickDropArea(yardFarmlandId,
            TheContractorFarmerFleet.getFootprint(kit.model, kit.attachment), math.random)
    end
    if area == nil then
        kit = nil
        area = TheContractorYardBales.pickDropArea(yardFarmlandId, nil, math.random)
    end
    local field = area ~= nil and TheContractorYardBales.getNearestField(farmer, area.x, area.z) or nil
    return area, field, kit
end

-- Server (TCBaleSalesEvent): the farm buys so many of a lot. Returns why not
-- (PROBLEM), with nothing charged, or nil and the collection.
function TheContractorBaleSales:requestBuy(farmId, lotId, baleCount)
    local B = TheContractorBaleSales
    if not g_currentMission:getIsServer() then
        return B.PROBLEM.FAILED
    end
    local problem = self:getBuyProblem(farmId, lotId, baleCount)
    if problem ~= nil then
        TCLog.info("TheContractor: farm %d can't buy %s bales of lot %s: %s", farmId, tostring(baleCount),
            tostring(lotId), problem)
        return problem
    end
    local tc = g_currentMission.TheContractor
    local lot = self:getLot(lotId)
    local farmer = tc.Farmers:getPerson(lot.farmerId)
    local yardFarmlandId = TheContractorFieldBreakdowns.getUsableYard(farmer)
    local area, field, kit = nil, nil, nil
    if yardFarmlandId ~= nil then
        area, field, kit = B.pickYardArea(farmer, yardFarmlandId)
    else
        area = TheContractorYardBales.pickFieldDrop(farmer, math.random, false, true)
        field = area ~= nil and area.field or nil
    end
    if field == nil then
        TCLog.info("TheContractor: farm %d can't buy lot %d: farmer #%d has no %s", farmId, lotId, farmer.id,
            yardFarmlandId ~= nil and "room in yard " .. yardFarmlandId or "grass field free to put them on")
        return yardFarmlandId ~= nil and B.PROBLEM.NO_ROOM or B.PROBLEM.NO_FIELD
    end

    local perBale = self:getPricePerBale(farmId, lot)
    local baleIds = B.spawnBales(farmId, lot, area, baleCount)
    if #baleIds == 0 then
        TCLog.warning("TheContractor: farm %d's bales from lot %d (%s) wouldn't load", farmId, lotId,
            tostring(lot.baleFilename))
        return B.PROBLEM.FAILED
    end
    -- Only what's there is paid for.
    local cost = perBale * #baleIds
    g_currentMission:addMoney(-cost, farmId, MoneyType.TC_BALE_PURCHASE, true, true)
    lot.baleCount = lot.baleCount - #baleIds
    if lot.baleCount <= 0 then
        self.lots[lotId] = nil
    end

    local collection = {
        id = self.nextCollectionId, farmId = farmId, farmerId = farmer.id, fillTypeName = lot.fillTypeName,
        baleSize = lot.baleSize, baleCount = #baleIds, x = area.x, z = area.z, rotY = area.rotY, width = area.width,
        length = area.length, baleIds = baleIds, fieldId = yardFarmlandId == nil and field:getId() or 0,
    }
    self.nextCollectionId = self.nextCollectionId + 1
    self.collections[collection.id] = collection
    local job = self:createJob(collection, yardFarmlandId, field:getId(), kit, area)
    collection.jobId = job ~= nil and job.id or nil
    self:updateListed()
    self:broadcast()
    TCLog.info("TheContractor: farm %d buys %d %s bales of %.0f l from farmer #%d for %.0f, %s at %.0f, %.0f (job %s, %s telehandler)",
        farmId, #baleIds, lot.fillTypeName, lot.baleSize, farmer.id, cost,
        yardFarmlandId ~= nil and "in yard " .. yardFarmlandId or "on field " .. field:getId(), area.x, area.z,
        tostring(collection.jobId), kit ~= nil and "with their" or "no")
    return nil, collection
end

-- Server: the job of collecting them, already taken on (so the telehandler
-- comes out, YardBales:onJobAccepted).
function TheContractorBaleSales:createJob(collection, yardFarmlandId, fieldId, kit, area)
    local yard = {
        collect = true, farmerId = collection.farmerId, yardFarmlandId = yardFarmlandId,
        fillTypeName = collection.fillTypeName, baleSize = collection.baleSize, baleCount = collection.baleCount,
        liters = collection.baleCount * collection.baleSize, x = area.x, z = area.z, rotY = area.rotY,
        width = area.width, length = area.length,
    }
    if yardFarmlandId == nil then
        yard.fieldDrop = true
    elseif kit ~= nil then
        yard.kitX, yard.kitZ, yard.kitRotY = area.kitX, area.kitZ, area.kitRotY
        yard.machineId, yard.attachmentMachineId = kit.machine.id, kit.attachment.machineId
    else
        yard.noKit = true
    end
    local jobs = g_currentMission.TheContractor.Jobs
    local deadlineDay = TheContractorBaleSales.getDeadlineDay()
    local job = jobs:createJob(collection.farmId, TheContractorBaleSales.JOB_TYPE, fieldId, 1,
        TCCalendar.getPeriodFromDay(deadlineDay), TCCalendar.getDayInPeriodFromDay(deadlineDay), 0, true, nil,
        deadlineDay, false, nil, nil, nil, nil, yard)
    if job ~= nil then
        jobs:transitionJobState(collection.farmId, job.id, TheContractorJob.STATE.ACCEPTED)
    end
    return job
end

-- Collecting (server) ----------------------------------------------------------------------

-- Whether a bale's still to be fetched: there, and not CLEAR_DISTANCE out of
-- the area. In a store, sold, fed or opened, it's no longer a bale lying about.
function TheContractorBaleSales.isWaiting(collection, uniqueId)
    local bale = g_currentMission.itemSystem:getItemByUniqueId(uniqueId)
    if bale == nil or bale.nodeId == nil or bale.nodeId == 0 then
        return false
    end
    local x, _, z = getWorldTranslation(bale.nodeId)
    local margin = TheContractorBaleSales.CLEAR_DISTANCE * 2
    return TheContractorYardBales.isInArea({ x = collection.x, z = collection.z, rotY = collection.rotY,
        width = collection.width + margin, length = collection.length + margin }, x, z)
end

-- Server: what's been fetched of each collection since the last look. A bale
-- once fetched stays fetched, wherever it's put down after.
function TheContractorBaleSales:checkCollections()
    local jobs = g_currentMission.TheContractor.Jobs
    local done = {}
    for _, collection in pairs(self.collections) do
        local waiting = {}
        for _, uniqueId in ipairs(collection.baleIds or {}) do
            if TheContractorBaleSales.isWaiting(collection, uniqueId) then
                table.insert(waiting, uniqueId)
            end
        end
        local job = collection.jobId ~= nil and jobs:getJob(collection.farmId, collection.jobId) or nil
        if job ~= nil and job:isTerminal() then
            job = nil
        end
        if job ~= nil and #waiting < #collection.baleIds then
            local fetched = (collection.baleCount - #waiting) * collection.baleSize
            jobs:applyJobDelivery(job.farmId, job.id, fetched, job.requiredLiters)
            if g_server ~= nil then
                g_server:broadcastEvent(TCJobDeliveryEvent.new(job.farmId, job.id, fetched, job.requiredLiters))
            end
        end
        collection.baleIds = waiting
        if #waiting == 0 then
            table.insert(done, { collection = collection, job = job })
        end
    end
    for _, entry in ipairs(done) do
        self.collections[entry.collection.id] = nil
        TCLog.info("TheContractor: farm %d has fetched all of its bales from farmer #%s", entry.collection.farmId,
            tostring(entry.collection.farmerId))
        if entry.job ~= nil then
            jobs:completeJob(entry.job, true)
        end
        self:removeMessages(entry.collection)
    end
    if #done > 0 then
        self:broadcast()
    end
end

-- Server: the farmer's message about bales that have all gone now.
function TheContractorBaleSales:removeMessages(collection)
    local inbox = g_currentMission.TheContractor.Inbox
    local ids = {}
    for _, message in ipairs(inbox:getMessages(collection.farmId)) do
        if message.kind == TheContractorBaleSales.MESSAGE_KIND and message.payload ~= nil and
                message.payload.collectionId == collection.id then
            table.insert(ids, message.id)
        end
    end
    for _, messageId in ipairs(ids) do
        inbox:removeMessage(messageId)
    end
end

-- Server, from Jobs:missJob: the day's over with bales still there. The
-- farmer isn't pleased, and says so.
function TheContractorBaleSales:onCollectionMissed(job)
    local B = TheContractorBaleSales
    local tc = g_currentMission.TheContractor
    local collection = nil
    for _, candidate in pairs(self.collections) do
        if candidate.jobId == job.id and candidate.farmId == job.farmId then
            collection = candidate
        end
    end
    if collection == nil then
        return
    end
    tc.Relationships:adjust(job.farmId, collection.farmerId, -B.MISSED_LOSS, B.MISSED_REASON)
    tc.Inbox:postMessage(job.farmId, B.MESSAGE_KIND, "tc_baleSales_leftTitle",
        collection.fieldId ~= 0 and "tc_baleSales_leftFieldBody" or "tc_baleSales_leftBody", {},
        { B.SHOW_ON_MAP_ACTION, TheContractorInbox.DISMISS_ACTION }, { farmerId = collection.farmerId,
            fillTypeName = collection.fillTypeName, baleCount = #collection.baleIds, collectionId = collection.id })
end

function TheContractorBaleSales:update(dt)
    if not g_currentMission:getIsServer() then
        return
    end
    self.checkMs = self.checkMs + dt
    if self.checkMs < TheContractorBaleSales.CHECK_MS then
        return
    end
    self.checkMs = 0
    if self.stockedPeriodIndex ~= TCCalendar.getPeriodIndex() and g_currentMission.TheContractor.Farmers.isSetUp then
        self:refreshLots(math.random)
    end
    if next(self.collections) ~= nil then
        self:checkCollections()
    end
    self.listedCheckMs = self.listedCheckMs + TheContractorBaleSales.CHECK_MS
    if self.listedCheckMs >= TheContractorBaleSales.LISTED_CHECK_MS then
        self.listedCheckMs = 0
        if self:updateListed() then
            self:broadcast()
        end
    end
end

-- Keeping it straight (every machine) ---------------------------------------------------

-- 128: a retired farmer's successor sells what they had.
function TheContractorBaleSales:replacePerson(oldId, newId)
    for _, list in ipairs({ self.lots, self.collections }) do
        for _, entry in pairs(list) do
            if entry.farmerId == oldId then
                entry.farmerId = newId
            end
        end
    end
end

-- A farm deleted in multiplayer (TCFarmDeletion).
function TheContractorBaleSales:forgetFarm(farmId)
    for id, collection in pairs(self.collections) do
        if collection.farmId == farmId then
            self.collections[id] = nil
        end
    end
end

-- Save and stream ---------------------------------------------------------------------

local AREA_FIELDS = { "x", "z", "rotY", "width", "length", "baleSize" }
local COLLECTION_INTS = { "farmId", "farmerId", "baleCount", "fieldId" }

function TheContractorBaleSales:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local base = TheContractor.SaveKey .. ".baleSales"
    self.lots, self.collections = {}, {}
    self.nextLotId = getXMLInt(xmlFile, base .. "#nextLotId") or 1
    self.nextCollectionId = getXMLInt(xmlFile, base .. "#nextCollectionId") or 1
    -- Not under its old name, stockedPeriodIndex: a save with that has a list
    -- from before every farmer kept stock, so it's made again.
    self.stockedPeriodIndex = getXMLInt(xmlFile, base .. "#stockMonth")
    local i = 0
    while hasXMLProperty(xmlFile, string.format("%s.lot(%d)", base, i)) do
        local key = string.format("%s.lot(%d)", base, i)
        local lot = {
            id = getXMLInt(xmlFile, key .. "#id"),
            farmerId = getXMLInt(xmlFile, key .. "#farmerId"),
            fillTypeName = getXMLString(xmlFile, key .. "#fillType"),
            baleSize = getXMLFloat(xmlFile, key .. "#baleSize"),
            isRoundbale = getXMLBool(xmlFile, key .. "#isRoundbale") == true,
            baleCount = getXMLInt(xmlFile, key .. "#bales") or 0,
            isWrapped = getXMLBool(xmlFile, key .. "#isWrapped") == true,
            variationId = getXMLString(xmlFile, key .. "#variationId"),
        }
        local filename = getXMLString(xmlFile, key .. "#baleFilename")
        lot.baleFilename = filename ~= nil and NetworkUtil.convertFromNetworkFilename(filename) or nil
        -- One of a bale mod that's gone isn't for sale any more, nor a square
        -- one (sold until only round ones were, so an older save can have them).
        local baleIndex = lot.baleFilename ~= nil and
            g_baleManager:getBaleTypeIndexByXMLFilename(lot.baleFilename) or nil
        if lot.id ~= nil and lot.farmerId ~= nil and lot.baleSize ~= nil and lot.baleCount > 0 and
                TheContractorBaleSales.SHOP_SHARE[lot.fillTypeName or ""] ~= nil and baleIndex ~= nil and
                g_baleManager:getIsRoundBale(baleIndex) then
            lot.maxPurchase = #TheContractorBaleSales.getLayout(lot.baleFilename)
            self.lots[lot.id] = lot
        end
        i = i + 1
    end
    i = 0
    while hasXMLProperty(xmlFile, string.format("%s.collection(%d)", base, i)) do
        local key = string.format("%s.collection(%d)", base, i)
        local collection = { id = getXMLInt(xmlFile, key .. "#id"), jobId = getXMLInt(xmlFile, key .. "#jobId"),
            fillTypeName = getXMLString(xmlFile, key .. "#fillType"), baleIds = {} }
        for _, name in ipairs(AREA_FIELDS) do
            collection[name] = getXMLFloat(xmlFile, key .. "#" .. name) or 0
        end
        for _, name in ipairs(COLLECTION_INTS) do
            collection[name] = getXMLInt(xmlFile, key .. "#" .. name) or 0
        end
        local j = 0
        while hasXMLProperty(xmlFile, string.format("%s.bale(%d)", key, j)) do
            table.insert(collection.baleIds, getXMLString(xmlFile, string.format("%s.bale(%d)#uniqueId", key, j)))
            j = j + 1
        end
        if collection.id ~= nil then
            self.collections[collection.id] = collection
        end
        i = i + 1
    end
end

local function getSorted(list)
    local sorted = {}
    for _, entry in pairs(list) do
        table.insert(sorted, entry)
    end
    table.sort(sorted, function(a, b) return a.id < b.id end)
    return sorted
end

function TheContractorBaleSales:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local base = TheContractor.SaveKey .. ".baleSales"
    setXMLInt(xmlFile, base .. "#nextLotId", self.nextLotId)
    setXMLInt(xmlFile, base .. "#nextCollectionId", self.nextCollectionId)
    if self.stockedPeriodIndex ~= nil then
        setXMLInt(xmlFile, base .. "#stockMonth", self.stockedPeriodIndex)
    end
    for i, lot in ipairs(getSorted(self.lots)) do
        local key = string.format("%s.lot(%d)", base, i - 1)
        setXMLInt(xmlFile, key .. "#id", lot.id)
        setXMLInt(xmlFile, key .. "#farmerId", lot.farmerId)
        setXMLString(xmlFile, key .. "#fillType", lot.fillTypeName)
        setXMLFloat(xmlFile, key .. "#baleSize", lot.baleSize)
        setXMLBool(xmlFile, key .. "#isRoundbale", lot.isRoundbale)
        setXMLInt(xmlFile, key .. "#bales", lot.baleCount)
        setXMLBool(xmlFile, key .. "#isWrapped", lot.isWrapped)
        setXMLString(xmlFile, key .. "#baleFilename", NetworkUtil.convertToNetworkFilename(lot.baleFilename))
        if lot.variationId ~= nil then
            setXMLString(xmlFile, key .. "#variationId", lot.variationId)
        end
    end
    for i, collection in ipairs(getSorted(self.collections)) do
        local key = string.format("%s.collection(%d)", base, i - 1)
        setXMLInt(xmlFile, key .. "#id", collection.id)
        if collection.jobId ~= nil then
            setXMLInt(xmlFile, key .. "#jobId", collection.jobId)
        end
        setXMLString(xmlFile, key .. "#fillType", collection.fillTypeName)
        for _, name in ipairs(AREA_FIELDS) do
            setXMLFloat(xmlFile, key .. "#" .. name, collection[name])
        end
        for _, name in ipairs(COLLECTION_INTS) do
            setXMLInt(xmlFile, key .. "#" .. name, collection[name])
        end
        for j, uniqueId in ipairs(collection.baleIds) do
            setXMLString(xmlFile, string.format("%s.bale(%d)#uniqueId", key, j - 1), uniqueId)
        end
    end
end

-- What clients hold: no model filenames, no bales by id.
function TheContractorBaleSales:writeStream(streamId)
    local lots, collections = getSorted(self.lots), getSorted(self.collections)
    streamWriteInt32(streamId, #lots)
    for _, lot in ipairs(lots) do
        streamWriteInt32(streamId, lot.id)
        streamWriteInt32(streamId, lot.farmerId)
        streamWriteString(streamId, lot.fillTypeName)
        streamWriteFloat32(streamId, lot.baleSize)
        streamWriteBool(streamId, lot.isRoundbale)
        streamWriteInt32(streamId, lot.baleCount)
        streamWriteInt32(streamId, lot.maxPurchase or lot.baleCount)
        streamWriteBool(streamId, lot.isListed ~= false)
    end
    streamWriteInt32(streamId, #collections)
    for _, collection in ipairs(collections) do
        streamWriteInt32(streamId, collection.id)
        streamWriteInt32(streamId, collection.jobId or 0)
        streamWriteString(streamId, collection.fillTypeName)
        for _, name in ipairs(AREA_FIELDS) do
            streamWriteFloat32(streamId, collection[name])
        end
        for _, name in ipairs(COLLECTION_INTS) do
            streamWriteInt32(streamId, collection[name])
        end
    end
end

function TheContractorBaleSales:readStream(streamId)
    self.lots, self.collections = {}, {}
    for _ = 1, streamReadInt32(streamId) do
        local lot = { id = streamReadInt32(streamId), farmerId = streamReadInt32(streamId),
            fillTypeName = streamReadString(streamId), baleSize = streamReadFloat32(streamId),
            isRoundbale = streamReadBool(streamId), baleCount = streamReadInt32(streamId),
            maxPurchase = streamReadInt32(streamId), isListed = streamReadBool(streamId) }
        self.lots[lot.id] = lot
    end
    for _ = 1, streamReadInt32(streamId) do
        local collection = { id = streamReadInt32(streamId) }
        local jobId = streamReadInt32(streamId)
        collection.jobId = jobId ~= 0 and jobId or nil
        collection.fillTypeName = streamReadString(streamId)
        for _, name in ipairs(AREA_FIELDS) do
            collection[name] = streamReadFloat32(streamId)
        end
        for _, name in ipairs(COLLECTION_INTS) do
            collection[name] = streamReadInt32(streamId)
        end
        self.collections[collection.id] = collection
    end
end

function TheContractorBaleSales:writeInitialClientState(streamId, connection)
    self:writeStream(streamId)
end

function TheContractorBaleSales:readInitialClientState(streamId, connection)
    self:readStream(streamId)
end

-- Console --------------------------------------------------------------------------------

function TheContractorBaleSales.registerConsoleCommands()
    TCConsole.register("debug", "baleLots", {
        args = "[straw|hay|silage]",
        description = "Make the farmers' bales for sale again, with all they can keep of one kind if you name it",
        run = function(farmId, args)
            local fillTypeName = nil
            if args[1] ~= nil then
                fillTypeName = TheContractorYardBales.CONSOLE_FILL_TYPES[string.lower(args[1])]
                if fillTypeName == nil then
                    return false
                end
            end
            local sales = g_currentMission.TheContractor.BaleSales
            sales:refreshLots(math.random, true, fillTypeName)
            local lines = {}
            for _, lot in ipairs(getSorted(sales.lots)) do
                table.insert(lines, string.format("#%d farmer %d: %d %s bales of %.0f l, %.0f each (shop %.0f)", lot.id,
                    lot.farmerId, lot.baleCount, lot.fillTypeName, lot.baleSize, sales:getPricePerBale(farmId, lot) or 0,
                    TheContractorBaleSales.getShopPricePerBale(lot) or 0))
            end
            return #lines > 0 and table.concat(lines, "\n") or
                "Nothing for sale: no farmer has a yard or a field, or the shop sells no such bales."
        end,
    })
end
