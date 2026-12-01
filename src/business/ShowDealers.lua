-- The dealers' stands at the show (194): a stand for each tractor maker
-- that can sponsor the ploughing match, in the showground's entrance
-- space, each with a brand-new medium tractor on it that its dealer sells
-- at a show discount. The rules and numbers are TCShowDealers'
-- (src/util/TCShowDealers.lua); the stands are TCShowScene's
-- (getDealerStands); the talking is TCShowDealerWorld's (and
-- TCShowStandsWorld's, which puts each dealer at their stand).
--
--   Picked (server) as the show's set out, just before the showground's
--     laid out (the show's getDealers): a tractor for each brand
--     (TCShowDealers.pickTractors: one of its medium tractors, at
--     random, and the discount), the sponsor's stand first. The brands go
--     on the showground's scene (scene.dealers), so every machine lays out
--     the same stands and banners.
--   Set out (the show's onSetOut, midnight before): a stand the entrance
--     hadn't room for stays away (absent); each other's tractor out on its
--     stand, brand new (the store's default configurations), owned by
--     nobody (farm 0, as an auction lot), locked for driving
--     (TCVehicleLock) and kept out of our lists (farm 0 is nobody's;
--     isOnDisplay for a list of every vehicle). Its list price is
--     vanilla's own for it (getPrice: already EconomyScale's), and the show
--     price that less the discount.
--   The day: a player at a stand while the stands are open can buy its
--     tractor (handleBuy): the server checks it's still there, the
--     player's allowed to buy vehicles for their farm (vanilla's
--     buyVehicle permission) and the farm can pay, then it's the farm's
--     (setOwnerFarmId, as a won lot: off the lock, driven away from the
--     stand) and the farm's charged, as the shop charges (its finance
--     category, else MoneyType.SHOP_VEHICLE_BUY). One tractor a stand: once
--     sold, the dealer's sold out.
--   On hire purchase (196, only with FS25_HirePurchasing: TCHirePurchase,
--     and a store item the shop would lease): the same, but the farm's
--     charged only the deposit (the same money type) and the show price is
--     financed on the mod's own deal, registered with it on the tractor,
--     the terms worked out here from the indices asked for
--     (TCShowDealers.getFinanceTerms). The mod takes the payments from then.
--   Over (onFinished, midnight after; or called off): an unsold tractor's
--     taken away; a bought one still on its stand is delivered to the
--     farm (AuctionSale.deliver: a parking slot, else the shop). The
--     stands are gone.
--
-- A competition of the show's that places nobody (registerCompetition), for
-- its hooks. Every machine holds the show the stands are for and the
-- stands ({ brand, xmlFilename, discount, listPrice, price, vehicleId,
-- soldTo, financed, absent }); saved in TheContractor.xml (.showDealers, the
-- tractors by uniqueId), in the initial client state and sent whole
-- (TCShowDealersEvent). A buyer's farm is kept (forgetFarm); the
-- tractors are remapped if replaced (TCVehicleReplace). Nothing's a date.
-- Tested in tests/test_showDealers.lua.

TheContractorShowDealers = {}
TheContractorShowDealers_mt = Class(TheContractorShowDealers)

TheContractorShowDealers.KEY = "dealers"
TheContractorShowDealers.SAVE_KEY = "showDealers"
TheContractorShowDealers.TITLE_KEY = "tc_showDealer_title"
-- Metres: a bought tractor this near its stand when the show's over is
-- still on it, and delivered.
TheContractorShowDealers.DELIVER_REACH = 25

local ANSWER = TCShowDealers.ANSWER

-- What the stands do in the world, swapped by the tests.
local ENGINE = {}
TheContractorShowDealers.ENGINE = ENGINE

function TheContractorShowDealers.new()
    local self = setmetatable({}, TheContractorShowDealers_mt)
    -- Every machine: the show the stands are for (nil: none), the stands
    -- (in scene.dealers' order), and a count that goes up whenever any of
    -- it changes.
    self.showId = nil
    self.stands = {}
    self.version = 0
    -- Server: whether the tractors have been picked for showId, and a
    -- count so a tractor that loads after the stands are cleared is
    -- dropped.
    self.picked = false
    self.generation = 0
    self.engine = ENGINE
    -- Server: the rolls (the tests swap them). random(n): 1..n;
    -- randomInt(a, b) as math.random's.
    self.random = math.random
    self.randomInt = math.random
    return self
end

-- Every machine, at load.
function TheContractorShowDealers:register(show)
    show:registerCompetition(TheContractorShowDealers.KEY, {
        titleKey = TheContractorShowDealers.TITLE_KEY,
        onAnnounced = function(event)
            self:reset(event.id)
        end,
        getDealers = function(event)
            return self:getDealers(event)
        end,
        onSetOut = function(event)
            self:open(event)
        end,
        onFinished = function()
            self:close(true)
        end,
        onCancelled = function()
            self:close(false)
        end,
    })
end

local function getTC()
    return g_currentMission ~= nil and g_currentMission.TheContractor or nil
end

local function getShowEvent()
    local tc = getTC()
    return tc ~= nil and tc.Show ~= nil and tc.Show:getEvent() or nil
end

local function getScene()
    local tc = getTC()
    return tc ~= nil and tc.ShowStands ~= nil and tc.ShowStands:getScene() or nil
end

-- Queries (every machine) ------------------------------------------------------------------

-- The stands out for the show announced now (not one left away for want
-- of room): { { index, stand } }.
function TheContractorShowDealers:getStands()
    local list = {}
    local event = getShowEvent()
    if event == nil or self.showId ~= event.id then
        return list
    end
    for index, stand in ipairs(self.stands) do
        if not stand.absent then
            table.insert(list, { index = index, stand = stand })
        end
    end
    return list
end

-- A stand by index (this show's, out), or nil.
function TheContractorShowDealers:getStand(index)
    local event = getShowEvent()
    local stand = self.stands[index or 0]
    if stand == nil or stand.absent or event == nil or self.showId ~= event.id then
        return nil
    end
    return stand
end

-- Whether a stand's tractor's been bought.
function TheContractorShowDealers.isSold(stand)
    return stand ~= nil and stand.soldTo ~= nil
end

-- The stands a dealer stands at now (their tractor out, or sold): {
-- { index, stand, holder = { x, z, yaw } } }, from the synced scene.
function TheContractorShowDealers:getDealersAtShow()
    local list = {}
    local scene = getScene()
    if scene == nil then
        return list
    end
    local places = {}
    for _, place in ipairs(TCShowScene.getDealerStands(scene)) do
        places[place.index] = place
    end
    for _, item in ipairs(self:getStands()) do
        local place = places[item.index]
        if place ~= nil and (item.stand.vehicleId ~= nil or TheContractorShowDealers.isSold(item.stand)) then
            table.insert(list, { index = item.index, stand = item.stand, holder = place.holder })
        end
    end
    return list
end

-- Whether the stands are open now (the show's, ShowStands').
function TheContractorShowDealers:isOpen()
    local tc = getTC()
    return #self:getStands() > 0 and tc.ShowStands ~= nil and tc.ShowStands:isOpen()
end

-- The tractors still on display (not sold): their object ids.
function TheContractorShowDealers:getTractorIds()
    local ids = {}
    for _, stand in ipairs(self.stands) do
        if stand.vehicleId ~= nil and not TheContractorShowDealers.isSold(stand) then
            table.insert(ids, stand.vehicleId)
        end
    end
    return ids
end

-- Whether a vehicle's one of the tractors still on display (a list of
-- every vehicle skips it; a bought one's the farm's own).
function TheContractorShowDealers:isOnDisplay(vehicle)
    local vehicleId = vehicle ~= nil and NetworkUtil.getObjectId(vehicle) or nil
    if vehicleId == nil then
        return false
    end
    for _, id in ipairs(self:getTractorIds()) do
        if id == vehicleId then
            return true
        end
    end
    return false
end

-- A brand's own name (BrandManager's title), or its key.
function TheContractorShowDealers.getBrandTitle(brandName)
    local brand = brandName ~= nil and g_brandManager ~= nil and g_brandManager:getBrandByName(brandName) or nil
    return brand ~= nil and brand.title or tostring(brandName)
end

-- Picking (server) ---------------------------------------------------------------------------

-- Server: the stands start again for a show (or none), any tractors on
-- display taken away.
function TheContractorShowDealers:reset(showId)
    self:removeTractors()
    local changed = self.showId ~= showId or #self.stands > 0
    self.showId = showId
    self.stands = {}
    self.picked = false
    if changed then
        self.version = self.version + 1
        self:sync()
    end
end

-- Server (the show's getDealers, just before the showground's laid out):
-- the stands' brands in the order they're laid out, the tractors picked
-- once for the show. nil with none.
function TheContractorShowDealers:getDealers(event)
    if event == nil or not g_currentMission:getIsServer() then
        return nil
    end
    if self.showId ~= event.id then
        self:reset(event.id)
    end
    if not self.picked then
        self:pick(event)
    end
    if #self.stands == 0 then
        return nil
    end
    local brands = {}
    for _, stand in ipairs(self.stands) do
        table.insert(brands, stand.brand)
    end
    return brands
end

-- Server: a tractor for each brand's stand, and its discount.
function TheContractorShowDealers:pick(event)
    self.picked = true
    local tc = getTC()
    local sponsor = tc.Show ~= nil and tc.Show.getSponsor ~= nil and tc.Show:getSponsor(event) or nil
    local picked = TCShowDealers.pickTractors(self.engine.getCandidates(), TCPloughMatch.SPONSORS, self.random,
        self.randomInt)
    self.stands = {}
    for _, stand in ipairs(TCShowDealers.orderStands(picked, sponsor)) do
        table.insert(self.stands, { brand = stand.brand, xmlFilename = stand.xmlFilename, discount = stand.discount })
    end
    local summary = {}
    for _, stand in ipairs(self.stands) do
        table.insert(summary, string.format("%s %s (%d%% off)", stand.brand, stand.xmlFilename,
            TCShowDealers.getPercent(stand.discount)))
    end
    TCLog.info("TheContractor: show %d: %d dealer stand(s): %s", event.id, #self.stands,
        #summary > 0 and table.concat(summary, ", ") or "the store has no medium tractor of any sponsor's")
    self.version = self.version + 1
    self:sync()
end

-- Setting out and clearing away (server) -------------------------------------------------------

-- Server, as the show's set out: a stand the entrance hasn't room for stays
-- away; each other's tractor out on it.
function TheContractorShowDealers:open(event)
    if not g_currentMission:getIsServer() or self.showId ~= event.id or #self.stands == 0 then
        return
    end
    -- Set out again (the console's show day): what's out stays.
    if #self:getTractorIds() > 0 then
        return
    end
    local places = {}
    for _, place in ipairs(TCShowScene.getDealerStands(getScene())) do
        places[place.index] = place
    end
    self.generation = self.generation + 1
    local spawned, away = 0, 0
    for index, stand in ipairs(self.stands) do
        local place = places[index]
        if place == nil then
            stand.absent = true
            away = away + 1
        elseif not TheContractorShowDealers.isSold(stand) then
            stand.absent = nil
            self.engine.spawnTractor(self, index, place, self.generation)
            spawned = spawned + 1
        end
    end
    TCLog.info("TheContractor: show %d's dealers: %d tractor(s) on their way, %d stand(s) with no room", event.id,
        spawned, away)
    self.version = self.version + 1
    self:sync()
end

-- Server: a tractor's loaded (the engine's spawnTractor, done): on its
-- stand and priced, or dropped if the stands have been cleared since.
function TheContractorShowDealers:onTractorSpawned(vehicle, index, generation)
    if vehicle == nil then
        return
    end
    local stand = self.stands[index]
    if generation ~= self.generation or stand == nil or stand.absent or TheContractorShowDealers.isSold(stand) then
        self.engine.deleteVehicle(NetworkUtil.getObjectId(vehicle), vehicle)
        return
    end
    stand.vehicleId = NetworkUtil.getObjectId(vehicle)
    stand.listPrice = math.floor((self.engine.getListPrice(vehicle) or 0) + 0.5)
    stand.price = TCShowDealers.getPrice(stand.listPrice, stand.discount)
    TCLog.info("TheContractor: dealer stand %d (%s): %s out, %d, %d at the show", index, stand.brand,
        stand.xmlFilename, stand.listPrice, stand.price)
    self.version = self.version + 1
    self:sync()
end

-- Server: the tractors still on display taken away. Returns how many.
function TheContractorShowDealers:removeTractors()
    self.generation = self.generation + 1
    local count = 0
    for _, stand in ipairs(self.stands) do
        if stand.vehicleId ~= nil and not TheContractorShowDealers.isSold(stand) then
            self.engine.deleteVehicle(stand.vehicleId, NetworkUtil.getObject(stand.vehicleId))
            stand.vehicleId = nil
            count = count + 1
        end
    end
    if count > 0 then
        TCLog.info("TheContractor: %d unsold dealer tractor(s) taken away", count)
    end
    return count
end

-- Server, as the show's over (deliver) or called off: a bought tractor
-- still on its stand delivered to its farm, the unsold taken away, and
-- the stands gone.
function TheContractorShowDealers:close(deliver)
    if not g_currentMission:getIsServer() then
        return
    end
    if deliver then
        self:deliverBought()
    end
    self:reset(nil)
end

-- Server: each bought tractor still on its stand (not driven away, nobody
-- in it) delivered to its farm.
function TheContractorShowDealers:deliverBought()
    local places = {}
    for _, place in ipairs(TCShowScene.getDealerStands(getScene())) do
        places[place.index] = place
    end
    for index, stand in ipairs(self.stands) do
        local place = places[index]
        local vehicle = place ~= nil and (stand.soldTo or 0) > 0 and stand.vehicleId ~= nil and
            NetworkUtil.getObject(stand.vehicleId) or nil
        if vehicle ~= nil and not vehicle.isDeleted and vehicle.rootNode ~= nil and
                vehicle:getOwnerFarmId() == stand.soldTo and
                not (vehicle.getIsControlled ~= nil and vehicle:getIsControlled()) then
            local x, _, z = getWorldTranslation(vehicle.rootNode)
            if math.sqrt((x - place.x) ^ 2 + (z - place.z) ^ 2) <= TheContractorShowDealers.DELIVER_REACH then
                local where = self.engine.deliver(stand.soldTo, { stand.vehicleId })
                TCLog.info("TheContractor: dealer stand %d's tractor left at the show, delivered to farm %d (%s)",
                    index, stand.soldTo, tostring(where))
            end
        end
    end
end

-- Buying (server) -------------------------------------------------------------------------------

-- Server: a farm buys a stand's tractor (by its index). connection: the
-- player's, for their permission (nil on the server's own machine).
-- finance: nil to pay in full, else hire purchase's terms by index ({
-- deposit, years, plan }: TCShowDealers.getFinanceTerms). Returns an
-- ANSWER and what was paid (the deposit, on hire purchase).
function TheContractorShowDealers:handleBuy(farmId, index, connection, finance)
    if not g_currentMission:getIsServer() or not self:isOpen() then
        return ANSWER.CLOSED, 0
    end
    local stand = self:getStand(index)
    local vehicle = stand ~= nil and stand.vehicleId ~= nil and NetworkUtil.getObject(stand.vehicleId) or nil
    if stand == nil or TheContractorShowDealers.isSold(stand) or vehicle == nil or vehicle.isDeleted or
            stand.price == nil then
        return ANSWER.SOLD, 0
    end
    if not g_currentMission:getHasPlayerPermission("buyVehicle", connection) then
        return ANSWER.NO_PERMISSION, 0
    end
    local cost = stand.price
    local terms, deal = nil, nil
    if finance ~= nil then
        terms = TCShowDealers.getFinanceTerms(stand.price, finance)
        deal = terms ~= nil and self.engine.canFinance(stand.xmlFilename) and
            self.engine.newDeal(stand.price, terms.deposit, terms.months, terms.finalFee) or nil
        if deal == nil then
            return ANSWER.NO_FINANCE, 0
        end
        cost = terms.deposit
    end
    local farm = g_farmManager:getFarmById(farmId)
    if farm == nil or farm:getBalance() < cost then
        return ANSWER.CANT_AFFORD, 0
    end
    self.engine.handOver(vehicle, farmId)
    g_currentMission:addMoney(-cost, farmId, self.engine.getMoneyType(stand.xmlFilename), true, true)
    stand.soldTo = farmId
    if deal ~= nil then
        stand.financed = self.engine.registerDeal(deal, farmId, vehicle) == true or nil
        TCLog.info("TheContractor: farm %d bought dealer stand %d's %s on hire purchase: %d (%d%% off %d), %d down, " ..
            "%d months, %d at the end (%s)", farmId, index, stand.xmlFilename, stand.price,
            TCShowDealers.getPercent(stand.discount), stand.listPrice or 0, terms.deposit, terms.months,
            terms.finalFee, stand.financed and "registered" or "NOT registered")
        if not stand.financed then
            TCLog.warning("TheContractor: dealer stand %d's hire purchase deal wasn't taken by FS25_HirePurchasing",
                index)
        end
    else
        TCLog.info("TheContractor: farm %d bought dealer stand %d's %s for %d (%d%% off %d)", farmId, index,
            stand.xmlFilename, stand.price, TCShowDealers.getPercent(stand.discount), stand.listPrice or 0)
    end
    self.version = self.version + 1
    self:sync()
    return ANSWER.BOUGHT, cost
end

-- Farms and vehicles -------------------------------------------------------------------------------

-- Every machine (TCFarmDeletion): a deleted farm's no buyer any more (its
-- tractor went with it); the stand stays sold.
function TheContractorShowDealers:forgetFarm(farmId)
    for _, stand in ipairs(self.stands) do
        if stand.soldTo == farmId then
            stand.soldTo = 0
            self.version = self.version + 1
        end
    end
end

-- Every machine (TCVehicleReplace): a tractor swapped for a copy.
function TheContractorShowDealers:remapVehicle(oldId, newId)
    for _, stand in ipairs(self.stands) do
        if stand.vehicleId == oldId then
            stand.vehicleId = newId
            self.version = self.version + 1
        end
    end
end

-- Sync ---------------------------------------------------------------------------------------------

function TheContractorShowDealers:sync()
    if g_server ~= nil then
        g_server:broadcastEvent(TCShowDealersEvent.new(self))
    end
end

function TheContractorShowDealers.writeState(streamId, state)
    streamWriteInt32(streamId, state.showId or -1)
    streamWriteUInt8(streamId, #state.stands)
    for _, stand in ipairs(state.stands) do
        streamWriteString(streamId, stand.brand or "")
        streamWriteString(streamId, stand.xmlFilename or "")
        streamWriteUInt8(streamId, TCShowDealers.getPercent(stand.discount))
        streamWriteInt32(streamId, stand.listPrice or -1)
        streamWriteInt32(streamId, stand.price or -1)
        streamWriteInt32(streamId, stand.vehicleId or 0)
        streamWriteInt32(streamId, stand.soldTo or -1)
        streamWriteBool(streamId, stand.financed == true)
        streamWriteBool(streamId, stand.absent == true)
    end
end

function TheContractorShowDealers.readState(streamId)
    local state = { stands = {} }
    local showId = streamReadInt32(streamId)
    state.showId = showId >= 0 and showId or nil
    for _ = 1, streamReadUInt8(streamId) do
        local stand = { brand = streamReadString(streamId), xmlFilename = streamReadString(streamId) }
        stand.discount = streamReadUInt8(streamId) / 100
        local listPrice = streamReadInt32(streamId)
        local price = streamReadInt32(streamId)
        local vehicleId = streamReadInt32(streamId)
        local soldTo = streamReadInt32(streamId)
        stand.listPrice = listPrice >= 0 and listPrice or nil
        stand.price = price >= 0 and price or nil
        stand.vehicleId = vehicleId > 0 and vehicleId or nil
        stand.soldTo = soldTo >= 0 and soldTo or nil
        stand.financed = streamReadBool(streamId) or nil
        stand.absent = streamReadBool(streamId) or nil
        table.insert(state.stands, stand)
    end
    return state
end

-- A client: the stands as the server sent them.
function TheContractorShowDealers:applyState(state)
    self.showId = state.showId
    self.stands = state.stands
    self.version = self.version + 1
end

function TheContractorShowDealers:writeInitialClientState(streamId, connection)
    TheContractorShowDealers.writeState(streamId, self)
end

function TheContractorShowDealers:readInitialClientState(streamId, connection)
    self:applyState(TheContractorShowDealers.readState(streamId))
end

-- Persistence (server) -------------------------------------------------------------------------------

function TheContractorShowDealers:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() or self.showId == nil then
        return
    end
    local key = TheContractor.SaveKey .. "." .. TheContractorShowDealers.SAVE_KEY
    setXMLInt(xmlFile, key .. "#showId", self.showId)
    setXMLBool(xmlFile, key .. "#picked", self.picked)
    for i, stand in ipairs(self.stands) do
        local standKey = string.format("%s.stand(%d)", key, i - 1)
        setXMLString(xmlFile, standKey .. "#brand", stand.brand)
        setXMLString(xmlFile, standKey .. "#xmlFilename", stand.xmlFilename)
        setXMLInt(xmlFile, standKey .. "#discount", TCShowDealers.getPercent(stand.discount))
        if stand.listPrice ~= nil then
            setXMLInt(xmlFile, standKey .. "#listPrice", stand.listPrice)
            setXMLInt(xmlFile, standKey .. "#price", stand.price)
        end
        if stand.soldTo ~= nil then
            setXMLInt(xmlFile, standKey .. "#soldTo", stand.soldTo)
        end
        if stand.financed then
            setXMLBool(xmlFile, standKey .. "#financed", true)
        end
        setXMLBool(xmlFile, standKey .. "#absent", stand.absent == true)
        -- The farm's own once bought: vanilla saves it as theirs.
        local uniqueId = stand.vehicleId ~= nil and not TheContractorShowDealers.isSold(stand) and
            TCVehicleIds.getUniqueId(stand.vehicleId) or nil
        if uniqueId ~= nil then
            setXMLString(xmlFile, standKey .. "#uniqueId", uniqueId)
        end
    end
end

local function readString(xmlFile, path)
    local value = getXMLString(xmlFile, path)
    return value ~= nil and value ~= "" and value or nil
end

function TheContractorShowDealers:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local key = TheContractor.SaveKey .. "." .. TheContractorShowDealers.SAVE_KEY
    self.showId = getXMLInt(xmlFile, key .. "#showId")
    self.picked = getXMLBool(xmlFile, key .. "#picked") == true
    self.stands = {}
    local i = 0
    while hasXMLProperty(xmlFile, string.format("%s.stand(%d)", key, i)) do
        local standKey = string.format("%s.stand(%d)", key, i)
        local stand = {
            brand = readString(xmlFile, standKey .. "#brand"),
            xmlFilename = readString(xmlFile, standKey .. "#xmlFilename"),
            discount = (getXMLInt(xmlFile, standKey .. "#discount") or 0) / 100,
            listPrice = getXMLInt(xmlFile, standKey .. "#listPrice"),
            price = getXMLInt(xmlFile, standKey .. "#price"),
            soldTo = getXMLInt(xmlFile, standKey .. "#soldTo"),
            financed = getXMLBool(xmlFile, standKey .. "#financed") == true or nil,
            absent = getXMLBool(xmlFile, standKey .. "#absent") == true or nil,
            savedUniqueId = readString(xmlFile, standKey .. "#uniqueId"),
        }
        if stand.brand ~= nil and stand.xmlFilename ~= nil then
            table.insert(self.stands, stand)
        end
        i = i + 1
    end
end

-- Server, once vehicles exist: the tractors' object ids from their
-- uniqueIds. Kept only for the show that's still on, its day not past;
-- otherwise taken away, and the stands with them.
function TheContractorShowDealers:resolveSavedVehicles()
    for _, stand in ipairs(self.stands) do
        if stand.savedUniqueId ~= nil then
            stand.vehicleId = TCVehicleIds.getObjectId(stand.savedUniqueId)
        end
        stand.savedUniqueId = nil
    end
    local event = getShowEvent()
    local today = g_currentMission.environment.currentMonotonicDay
    local showOn = event ~= nil and event.id == self.showId and today <= event.day
    if not showOn then
        if self.showId ~= nil then
            TCLog.info("TheContractor: the dealers' stands from the save are for a show that's over: gone")
        end
        self:reset(nil)
        return
    end
    self.version = self.version + 1
    self:sync()
end

-- The world (server) ----------------------------------------------------------------------------------

local function getBrandName(storeItem)
    local brand = g_brandManager ~= nil and storeItem.brandIndex ~= nil and
        g_brandManager:getBrandByIndex(storeItem.brandIndex) or nil
    return brand ~= nil and brand.name or nil
end

-- The store's medium tractors: { brand, xmlFilename, name, width, length }.
function ENGINE.getCandidates()
    local candidates = {}
    for _, candidate in ipairs(TheContractorCourtesyVehicle.getCandidates({ TCShowDealers.CATEGORY })) do
        local xmlFilename = candidate.storeItem.xmlFilename
        local model = TheContractorFarmerFleet.getSizeModel(xmlFilename)
        if model ~= nil then
            table.insert(candidates, { brand = getBrandName(candidate.storeItem), xmlFilename = xmlFilename,
                name = candidate.name, width = model.width, length = model.length })
        end
    end
    return candidates
end

-- A stand's tractor out on its place (TCShowScene.getDealerStands'), its
-- footprint centred there facing in, owned by nobody, brand new.
function ENGINE.spawnTractor(dealers, index, place, generation)
    local stand = dealers.stands[index]
    local storeItem = stand ~= nil and g_storeManager:getItemByXMLFilename(stand.xmlFilename) or nil
    local model = storeItem ~= nil and TheContractorFarmerFleet.getSizeModel(stand.xmlFilename) or nil
    if model == nil or VehicleLoadingData == nil then
        TCLog.warning("TheContractor: dealer stand %d's %s isn't in the store", index, tostring(stand and stand.xmlFilename))
        return
    end
    if not TCParking.isAreaClear(place.x, place.z, place.yaw, model.width, model.length, model.height) then
        TCLog.info("TheContractor: dealer stand %d: something's in the tractor's way, none put out", index)
        return
    end
    local rootX, rootZ = TCAuctionLayout.getRootPosition(place.x, place.z, place.yaw, model.widthOffset,
        model.lengthOffset)
    local loadingData = VehicleLoadingData.new()
    loadingData:setStoreItem(storeItem)
    TCStoreConfigurations.apply(loadingData, storeItem)
    loadingData:setPosition(rootX, nil, rootZ, TCParking.PLACE_HEIGHT_OFFSET)
    loadingData:setRotation(0, place.yaw, 0)
    loadingData:setPropertyState(VehiclePropertyState.OWNED)
    loadingData:setOwnerFarmId(0)
    loadingData:load(function(_, vehicles, loadingState)
        local vehicle = vehicles ~= nil and vehicles[1] or nil
        if vehicle == nil or loadingState ~= VehicleLoadingState.OK then
            TCLog.warning("TheContractor: dealer stand %d's %s didn't load", index, stand.xmlFilename)
            for _, loaded in ipairs(vehicles or {}) do
                if not loaded.isDeleted then
                    loaded:delete()
                end
            end
            return
        end
        dealers:onTractorSpawned(vehicle, index, generation)
    end, nil, nil)
end

-- Vanilla's own price for the tractor as it came (its configurations):
-- already EconomyScale's.
function ENGINE.getListPrice(vehicle)
    if vehicle.getPrice ~= nil then
        return vehicle:getPrice()
    end
    return 0
end

function ENGINE.handOver(vehicle, farmId)
    vehicle:setOwnerFarmId(farmId)
end

-- The shop's money type for a tractor (its store item's finance category,
-- as BuyVehicleData charges).
function ENGINE.getMoneyType(xmlFilename)
    local storeItem = g_storeManager ~= nil and g_storeManager:getItemByXMLFilename(xmlFilename) or nil
    local moneyType = storeItem ~= nil and storeItem.financeCategory ~= nil and MoneyType.getMoneyTypeByName ~= nil and
        MoneyType.getMoneyTypeByName(storeItem.financeCategory) or nil
    return moneyType or MoneyType.SHOP_VEHICLE_BUY
end

-- Hire purchase (196): whether the tractor can be had on it (the mod's in
-- and the shop would lease it), a deal (not registered) and registering
-- it on the tractor.
function ENGINE.canFinance(xmlFilename)
    return TCHirePurchase.isAvailable() and TCHirePurchase.isLeasable(xmlFilename)
end

function ENGINE.newDeal(baseCost, deposit, months, finalFee)
    return TCHirePurchase.newDeal(baseCost, deposit, months, finalFee)
end

function ENGINE.registerDeal(deal, farmId, vehicle)
    return TCHirePurchase.register(deal, farmId, vehicle)
end

function ENGINE.deliver(farmId, vehicleIds)
    return TheContractorAuctionSale.deliver(farmId, vehicleIds)
end

function ENGINE.deleteVehicle(vehicleId, vehicle)
    vehicle = vehicle or NetworkUtil.getObject(vehicleId)
    if vehicle ~= nil and not vehicle.isDeleted then
        vehicle:delete()
    end
end

-- Console ------------------------------------------------------------------------------------------------

-- What tcShow dealers prints.
function TheContractorShowDealers:describe(farmId, context)
    local event = getShowEvent()
    if event == nil or self.showId ~= event.id or #self.stands == 0 then
        return "No dealers' stands: there's no show, or it's not been set out (the tractors are picked then)."
    end
    local lines = { string.format("The dealers' stands at show %d (%s):", event.id,
        self:isOpen() and "open now" or "closed now") }
    local places = {}
    for _, place in ipairs(TCShowScene.getDealerStands(getScene())) do
        places[place.index] = place
    end
    for index, stand in ipairs(self.stands) do
        local name = TheContractorFarmerFleet.getModelName(stand.xmlFilename)
        local state
        if stand.absent then
            state = "no room for it at the entrance"
        elseif TheContractorShowDealers.isSold(stand) then
            state = stand.soldTo > 0 and string.format("sold to farm %d", stand.soldTo) or "sold"
            if stand.financed then
                state = state .. " on hire purchase"
            end
        elseif stand.vehicleId ~= nil then
            state = "on display"
        else
            state = "not out"
        end
        local price = stand.price ~= nil and string.format("%s, %d%% off %s",
            g_i18n:formatMoney(stand.price, 0, true, true), TCShowDealers.getPercent(stand.discount),
            g_i18n:formatMoney(stand.listPrice or 0, 0, true, true)) or
            string.format("%d%% off", TCShowDealers.getPercent(stand.discount))
        local where = ""
        local place = places[index]
        if place ~= nil and TCConsole.hasPosition(context) then
            where = string.format(", %.0f m away", math.sqrt((context.x - place.x) ^ 2 + (context.z - place.z) ^ 2))
        end
        table.insert(lines, string.format("  %d. %s: %s, %s (%s)%s", index,
            TheContractorShowDealers.getBrandTitle(stand.brand), name, price, state, where))
    end
    return table.concat(lines, "\n")
end

function TheContractorShowDealers.registerConsoleCommands()
    TCConsole.register("show", "dealers", {
        args = "",
        description = "The dealers' stands at the show: each brand's tractor, its show price and whether it's sold",
        serverOnly = false,
        run = function(farmId, args, context)
            return g_currentMission.TheContractor.ShowDealers:describe(farmId, context)
        end,
    })
end
