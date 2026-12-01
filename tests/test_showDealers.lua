-- 194: the dealers' stands at the show. The rules (a tractor for each
-- sponsor brand with a medium tractor that fits a stand, its discount, the
-- sponsor's stand first, the show price), the stands laid out in the
-- entrance space from the synced scene (clear of everything else there, a
-- banner either side of the tractor, as many as fit), and the server's
-- side: picked once for the show, set out on their stands, bought (all or
-- nothing, once), cleared away at the end (a bought one left on its stand
-- delivered), and the stands' sync, save and load.
--
-- The real show scene, layout and dealers; the show, its stands, the
-- store and the world's vehicles faked.

local SHOW_DAY = 51

-- The store's medium tractors, as the engine lists them.
local CANDIDATES = {
    { brand = "FENDT", xmlFilename = "fendt/300.xml", width = 2.5, length = 4.6 },
    { brand = "FENDT", xmlFilename = "fendt/200.xml", width = 2.2, length = 4.0 },
    { brand = "JOHNDEERE", xmlFilename = "jd/6m.xml", width = 2.6, length = 5.2 },
    { brand = "JOHNDEERE", xmlFilename = "jd/huge.xml", width = 3.0, length = 9.0 },
    { brand = "MASSEYFERGUSON", xmlFilename = "mf/5s.xml", width = 2.4, length = 4.5 },
    { brand = "NEWHOLLAND", xmlFilename = "nh/t5.xml", width = 2.5, length = 4.7 },
    { brand = "CLAAS", xmlFilename = "claas/arion.xml", width = 2.5, length = 4.8 },
}

-- A show scene on 164's showground (halfU x halfV), its entrance at +u.
local function makeScene(halfU, halfV, dressing)
    local rect = { cx = 100, cz = 50, angle = 0, halfU = halfU or 80, halfV = halfV or 50 }
    local entrance = { x = rect.cx + rect.halfU + 10, z = rect.cz }
    local scene = TCAuctionLayout.getScene(TCAuctionLayout.layOutOpenRect(rect, entrance), entrance, 99)
    scene.dressing = dressing or "show"
    scene.pens = 0
    return scene, rect
end

local function setup(halfU, halfV)
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    MoneyType = { SHOP_VEHICLE_BUY = "newVehiclesCost" }
    world.events = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.events, event) end }
    world.balance = 500000
    g_farmManager.getFarmById = function(_, farmId)
        if farmId ~= 1 and farmId ~= 2 then
            return nil
        end
        return { farmId = farmId, getBalance = function() return world.balance end }
    end
    world.money = {}
    g_currentMission.addMoney = function(_, amount, farmId, moneyType)
        world.balance = world.balance + amount
        table.insert(world.money, { amount = amount, farmId = farmId, moneyType = moneyType })
    end
    g_currentMission.getHasPlayerPermission = function(_, permission, connection)
        assertEquals(permission, "buyVehicle")
        return not world.noPermission
    end
    g_currentMission.environment = { currentMonotonicDay = SHOW_DAY, currentHour = 10, dayTime = 10 * 3600000 }
    getWorldTranslation = function(node) return node.x, 0, node.z end

    world:load("src/util/TCAuctionLayout.lua")
    world:load("src/util/TCAuctionScene.lua")
    world:load("src/util/TCShowScene.lua")
    world:load("src/util/TCPloughMatch.lua")
    world:load("src/util/TCVehicleIds.lua")
    world:load("src/util/TCShowDealers.lua")
    world:load("src/util/TCHirePurchase.lua")
    world:load("src/business/ShowDealers.lua")
    world:load("src/events/TCShowDealersEvent.lua")
    world:load("src/events/TCShowDealerBuyEvent.lua")
    -- No FS25_HirePurchasing unless a test puts it in (installHirePurchase).
    g_modIsLoaded = {}
    world.storeItems = {}
    for _, candidate in ipairs(CANDIDATES) do
        world.storeItems[candidate.xmlFilename] = { xmlFilename = candidate.xmlFilename }
    end
    g_storeManager = { getItemByXMLFilename = function(_, xml) return world.storeItems[xml] end }
    StoreItemUtil = { getIsLeasable = function(storeItem) return not storeItem.notLeasable end }

    local tc = g_currentMission.TheContractor
    world.scene = makeScene(halfU, halfV)
    world.open = true
    world.event = { id = 3, day = SHOW_DAY }
    world.sponsor = "JOHNDEERE"
    world.competitions = {}
    tc.Show = {
        getEvent = function() return world.event end,
        registerCompetition = function(_, key, def) world.competitions[key] = def end,
        getSponsor = function() return world.sponsor end,
    }
    tc.ShowStands = {
        getScene = function() return world.scene end,
        isOpen = function() return world.open end,
    }

    local dealers = TheContractorShowDealers.new()
    dealers:register(tc.Show)
    world.candidates = CANDIDATES
    world.spawned, world.deleted, world.delivered, world.pendingSpawns = {}, {}, {}, {}
    local nextUnique = 1
    dealers.engine = {
        getCandidates = function() return world.candidates end,
        spawnTractor = function(spawner, index, place, generation)
            local tractor = world:addVehicle({ name = spawner.stands[index].xmlFilename, farmId = 0 })
            tractor.uniqueId = "dealer" .. nextUnique
            nextUnique = nextUnique + 1
            function tractor:getUniqueId() return self.uniqueId end
            tractor.price = 100000 + index * 1000
            tractor.rootNode = { x = place.x, z = place.z }
            tractor.place = place
            table.insert(world.spawned, { tractor = tractor, index = index })
            if world.deferSpawns then
                table.insert(world.pendingSpawns, { tractor = tractor, index = index, generation = generation })
            else
                spawner:onTractorSpawned(tractor, index, generation)
            end
        end,
        getListPrice = function(vehicle) return vehicle.price end,
        handOver = function(vehicle, farmId) vehicle.farmId = farmId end,
        getMoneyType = function() return MoneyType.SHOP_VEHICLE_BUY end,
        deliver = function(farmId, vehicleIds)
            table.insert(world.delivered, { farmId = farmId, vehicleIds = vehicleIds })
            return "parking"
        end,
        deleteVehicle = function(vehicleId) table.insert(world.deleted, vehicleId) end,
        -- Hire purchase through the real wrapper, on installHirePurchase's mod.
        canFinance = TheContractorShowDealers.ENGINE.canFinance,
        newDeal = TheContractorShowDealers.ENGINE.newDeal,
        registerDeal = TheContractorShowDealers.ENGINE.registerDeal,
    }
    -- random(n) -> world.pick or 1, randomInt(a, b) -> world.percent or a.
    world.pick = 1
    dealers.random = function(n) return math.min(world.pick, n) end
    dealers.randomInt = function(a, b) return world.percent or a end
    tc.ShowDealers = dealers
    world.tc = tc
    world.dealers = dealers
    return world
end

-- The show's set-out: the brands on the scene (as Show:setOut passes them
-- to the site), then the stands set out.
local function setOut(world)
    world.scene.dealers = world.competitions.dealers.getDealers(world.event)
    world.competitions.dealers.onSetOut(world.event)
end

local A = nil

-- A point in the showground's frame (angle 0: x along u, z along v).
local function toLocal(x, z)
    return x - 100, z - 50
end

-- The box a footprint takes in the showground's frame (its corners').
local function boxOf(x, z, yaw, width, length)
    local box = { uFrom = math.huge, uTo = -math.huge, vFrom = math.huge, vTo = -math.huge }
    for _, corner in ipairs(TCAuctionLayout.getFootprintCorners(x, z, yaw, width, length)) do
        local u, v = toLocal(corner.x, corner.z)
        box.uFrom, box.uTo = math.min(box.uFrom, u), math.max(box.uTo, u)
        box.vFrom, box.vTo = math.min(box.vFrom, v), math.max(box.vTo, v)
    end
    return box
end

local function overlaps(a, b)
    return a.uFrom < b.uTo and b.uFrom < a.uTo and a.vFrom < b.vTo and b.vFrom < a.vTo
end

-- The rules (pure) ------------------------------------------------------------------------------------

test("a stand for each sponsor brand with a medium tractor that fits, in the sponsors' order; none for another brand", function()
    setup()
    A = TCShowDealers.ANSWER
    local stands = TCShowDealers.pickTractors(CANDIDATES, TCPloughMatch.SPONSORS, function() return 1 end,
        function(a) return a end)
    assertEquals(#stands, 4)
    for i, brand in ipairs(TCPloughMatch.SPONSORS) do
        assertEquals(stands[i].brand, brand)
    end
    local byBrand = {}
    for _, stand in ipairs(stands) do
        byBrand[stand.brand] = stand
    end
    -- The first by file of each brand's that fit (random 1).
    assertEquals(byBrand.FENDT.xmlFilename, "fendt/200.xml")
    assertEquals(byBrand.JOHNDEERE.xmlFilename, "jd/6m.xml", "the one too long for a stand is never picked")
    local last = TCShowDealers.pickTractors(CANDIDATES, TCPloughMatch.SPONSORS, function(n) return n end,
        function(a) return a end)
    assertEquals(last[3].xmlFilename, "fendt/300.xml", "picked at random among the brand's")
    assertEquals(last[4].xmlFilename, "jd/6m.xml", "the oversized one still left out")

    local onlyFendt = TCShowDealers.pickTractors({ CANDIDATES[1], CANDIDATES[7] }, TCPloughMatch.SPONSORS,
        function() return 1 end, function(a) return a end)
    assertEquals(#onlyFendt, 1, "a brand with no medium tractor has no stand")
    assertEquals(onlyFendt[1].brand, "FENDT")
end)

test("the discount's a whole percent from 15 to 20, the show price the list price less it", function()
    setup()
    local asked = {}
    local stands = TCShowDealers.pickTractors(CANDIDATES, TCPloughMatch.SPONSORS, function() return 1 end,
        function(a, b)
            table.insert(asked, { a, b })
            return 18
        end)
    assertEquals(asked[1][1], 15)
    assertEquals(asked[1][2], 20)
    assertNear(stands[1].discount, 0.18, 1e-9)
    assertEquals(TCShowDealers.getPercent(stands[1].discount), 18)
    assertEquals(TCShowDealers.getPrice(100000, 0.18), 82000)
    assertEquals(TCShowDealers.getPrice(99999, 0.15), 84999)
end)

test("the sponsor's stand comes first, the rest as they were", function()
    setup()
    local stands = { { brand = "NEWHOLLAND" }, { brand = "MASSEYFERGUSON" }, { brand = "FENDT" } }
    local ordered = TCShowDealers.orderStands(stands, "FENDT")
    assertEquals(ordered[1].brand, "FENDT")
    assertEquals(ordered[2].brand, "NEWHOLLAND")
    assertEquals(ordered[3].brand, "MASSEYFERGUSON")
    assertEquals(TCShowDealers.orderStands(stands, nil)[1].brand, "NEWHOLLAND", "no sponsor: as they were")
end)

-- The stands on the showground --------------------------------------------------------------------------

test("the stands in the entrance space: each tractor clear of everything there, a banner either side, the dealer in front", function()
    setup()
    local scene = makeScene(80, 50)
    scene.dealers = { "JOHNDEERE", "NEWHOLLAND", "MASSEYFERGUSON", "FENDT" }
    local stands = TCShowScene.getDealerStands(scene)
    assertEquals(#stands, 4, "a roomy showground takes all four")
    local plan = TCAuctionScene.getBlockPlan(scene)
    local reserve = scene.reserve
    local laid = TCAuctionScene.layOut(scene)
    local D = TCShowScene.DEALER
    local boxes = {}
    for i, stand in ipairs(stands) do
        assertEquals(stand.index, i)
        assertEquals(stand.brand, scene.dealers[i])
        local tractor = boxOf(stand.x, stand.z, stand.yaw, TCShowDealers.MAX_SIZE.width, TCShowDealers.MAX_SIZE.length)
        -- In the entrance space, short of the near cross aisle.
        assertTrue(tractor.uFrom >= reserve.uFrom and tractor.uTo <= reserve.uTo, "in the entrance space")
        assertTrue(tractor.vFrom >= -scene.halfV and tractor.vTo <= scene.halfV, "inside the showground")
        assertTrue(tractor.vTo <= plan.lane.vFrom or tractor.vFrom >= plan.lane.vTo, "off the gate's lane")
        -- The near cross aisle is the entrance space's inner aisleWidth.
        local aisleEdge = scene.nearEdge + scene.nearSign * scene.aisleWidth
        assertEquals(scene.nearSign, 1)
        assertTrue(tractor.uFrom >= aisleEdge, "short of the cross aisle")
        -- Facing in, towards the arena (-u).
        assertNear(math.sin(stand.yaw), -1, 1e-6)
        -- Clear of every prop there (its own banners too) and the other stands.
        for _, prop in ipairs(laid.props) do
            local box = boxOf(prop.x, prop.z, prop.yaw, prop.width, prop.length)
            assertTrue(not overlaps(tractor, box), "stand " .. i .. "'s tractor clear of a " .. prop.kind)
        end
        for _, other in ipairs(boxes) do
            assertTrue(not overlaps(tractor, other), "clear of another stand's tractor")
        end
        table.insert(boxes, tractor)
        -- A banner either side of it, facing in.
        assertEquals(#stand.banners, 2)
        local _, sv = toLocal(stand.x, stand.z)
        local sides = {}
        for _, banner in ipairs(stand.banners) do
            local _, bv = toLocal(banner.x, banner.z)
            assertNear(math.abs(bv - sv), D.bannerOut, 1e-6)
            sides[bv > sv and "plus" or "minus"] = true
            assertNear(banner.yaw, stand.yaw, 1e-6)
        end
        assertTrue(sides.plus and sides.minus, "one each side")
        -- The dealer in front of the tractor, off its footprint.
        local hu, hv = toLocal(stand.holder.x, stand.holder.z)
        local su = toLocal(stand.x, stand.z)
        assertTrue(hu < su, "in front (nearer the arena)")
        assertTrue(hu >= aisleEdge, "out of the cross aisle")
        assertTrue(not (hu > tractor.uFrom and hu < tractor.uTo and hv > tractor.vFrom and hv < tractor.vTo),
            "not inside the tractor")
    end
    -- The banners are props with the brand, two a stand.
    local banners = {}
    for _, prop in ipairs(laid.props) do
        if prop.kind == "sponsorBanner" then
            banners[prop.brand] = (banners[prop.brand] or 0) + 1
        end
    end
    for _, brand in ipairs(scene.dealers) do
        assertEquals(banners[brand], 2, brand .. "'s banners")
    end
end)

test("as many stands as fit, the first (the sponsor's) first; the car park has what's left; none on another kind's day", function()
    setup()
    local narrow = makeScene(80, 30)
    narrow.dealers = { "JOHNDEERE", "NEWHOLLAND", "MASSEYFERGUSON", "FENDT" }
    local stands = TCShowScene.getDealerStands(narrow)
    assertEquals(#stands, 1, "a narrow showground has room for one")
    assertEquals(stands[1].brand, "JOHNDEERE")

    local plain = makeScene(80, 50)
    local withDealers = makeScene(80, 50)
    withDealers.dealers = { "JOHNDEERE", "NEWHOLLAND" }
    local before = TCAuctionScene.layOut(plain).carCount
    local after = TCAuctionScene.layOut(withDealers).carCount
    assertTrue(after < before, "fewer cars where the stands went")

    local auction = makeScene(80, 50, "auction")
    auction.dealers = { "JOHNDEERE" }
    assertEquals(#TCShowScene.getDealerStands(auction), 0)
    for _, prop in ipairs(TCAuctionScene.layOut(auction).props) do
        assertTrue(prop.kind ~= "sponsorBanner", "no dealers' banners at an auction")
    end
    assertEquals(#TCShowScene.getDealerStands(plain), 0, "no dealers on the scene, no stands")
end)

test("every machine lays the stands out the same from the scene", function()
    setup()
    local a = makeScene(80, 50)
    a.dealers = { "FENDT", "JOHNDEERE" }
    local b = makeScene(80, 50)
    b.dealers = { "FENDT", "JOHNDEERE" }
    local first, second = TCShowScene.getDealerStands(a), TCShowScene.getDealerStands(b)
    assertEquals(#first, #second)
    for i, stand in ipairs(first) do
        assertEquals(stand.x, second[i].x)
        assertEquals(stand.z, second[i].z)
        assertEquals(stand.holder.x, second[i].holder.x)
    end
end)

-- Picked and set out (server) ------------------------------------------------------------------------------

test("picked once for the show as it's set out, the sponsor's first; each tractor out on its stand, nobody's, and priced", function()
    local world = setup()
    world.percent = 17
    setOut(world)
    local dealers = world.dealers
    assertEquals(dealers.showId, world.event.id)
    assertEquals(#dealers.stands, 4)
    assertEquals(dealers.stands[1].brand, "JOHNDEERE", "the sponsor's first")
    assertEquals(world.scene.dealers[1], "JOHNDEERE")
    assertEquals(#world.spawned, 4)
    local places = TCShowScene.getDealerStands(world.scene)
    for i, stand in ipairs(dealers.stands) do
        local spawned = world.spawned[i]
        assertEquals(spawned.index, i)
        assertEquals(spawned.tractor.farmId, 0, "nobody's")
        assertEquals(spawned.tractor.place.x, places[i].x, "on its stand")
        assertEquals(stand.vehicleId, spawned.tractor.id)
        assertEquals(stand.listPrice, spawned.tractor.price)
        assertEquals(stand.price, TCShowDealers.getPrice(spawned.tractor.price, 0.17))
        assertTrue(dealers:isOnDisplay(spawned.tractor))
    end
    assertEquals(#dealers:getTractorIds(), 4, "all locked")

    -- Asked again (the set-out, or the console's show day): the same.
    local picked = dealers.stands[2].xmlFilename
    world.pick = 2
    world.competitions.dealers.getDealers(world.event)
    world.competitions.dealers.onSetOut(world.event)
    assertEquals(dealers.stands[2].xmlFilename, picked, "picked once")
    assertEquals(#world.spawned, 4, "what's out stays")
end)

test("a stand the entrance hasn't room for stays away; with no medium tractor of theirs, no stands", function()
    local world = setup(80, 30)
    setOut(world)
    local dealers = world.dealers
    assertEquals(#dealers:getStands(), 1)
    assertEquals(dealers:getStands()[1].stand.brand, "JOHNDEERE")
    assertTrue(dealers.stands[2].absent)
    assertEquals(#world.spawned, 1)
    assertEquals(dealers:getStand(2), nil)

    local none = setup()
    none.candidates = { CANDIDATES[7] }
    setOut(none)
    assertEquals(none.scene.dealers, nil, "nothing on the scene")
    assertEquals(#none.spawned, 0)
end)

test("a tractor that loads after the stands are cleared is taken away", function()
    local world = setup()
    world.deferSpawns = true
    setOut(world)
    world.competitions.dealers.onCancelled(world.event)
    for _, pending in ipairs(world.pendingSpawns) do
        world.dealers:onTractorSpawned(pending.tractor, pending.index, pending.generation)
    end
    assertEquals(#world.deleted, 4)
    assertEquals(#world.dealers:getTractorIds(), 0)
end)

test("the dealers stand at their stands once their tractor's out (or sold)", function()
    local world = setup()
    world.deferSpawns = true
    setOut(world)
    assertEquals(#world.dealers:getDealersAtShow(), 0, "nothing out yet")
    local pending = world.pendingSpawns[1]
    world.dealers:onTractorSpawned(pending.tractor, pending.index, pending.generation)
    local at = world.dealers:getDealersAtShow()
    assertEquals(#at, 1)
    assertEquals(at[1].index, 1)
    assertEquals(at[1].holder.x, TCShowScene.getDealerStands(world.scene)[1].holder.x)
end)

-- Buying (server) -------------------------------------------------------------------------------------------

test("bought: the farm's charged the show price as the shop charges, once, and the tractor's theirs, off the lock", function()
    local world = setup()
    setOut(world)
    local dealers = world.dealers
    local stand = dealers.stands[1]
    local tractor = world.spawned[1].tractor
    local version = dealers.version
    local answer, paid = dealers:handleBuy(1, 1, nil)
    assertEquals(answer, A.BOUGHT)
    assertEquals(paid, stand.price)
    assertEquals(#world.money, 1)
    assertEquals(world.money[1].amount, -stand.price)
    assertEquals(world.money[1].farmId, 1)
    assertEquals(world.money[1].moneyType, MoneyType.SHOP_VEHICLE_BUY)
    assertEquals(tractor.farmId, 1, "the farm's own")
    assertEquals(stand.soldTo, 1)
    assertTrue(not dealers:isOnDisplay(tractor), "off the lock")
    assertEquals(#dealers:getTractorIds(), 3)
    assertTrue(dealers.version > version)

    assertEquals(dealers:handleBuy(2, 1, nil), A.SOLD, "a second buyer finds it gone")
    assertEquals(#world.money, 1, "and pays nothing")
    assertEquals(tractor.farmId, 1)
end)

test("refused, nothing charged: closed, no permission, too little money, a stand that's away or never was", function()
    local world = setup(80, 30)
    setOut(world)
    local dealers = world.dealers
    world.open = false
    assertEquals(dealers:handleBuy(1, 1, nil), A.CLOSED)
    world.open = true
    world.noPermission = true
    assertEquals(dealers:handleBuy(1, 1, nil), A.NO_PERMISSION)
    world.noPermission = false
    world.balance = dealers.stands[1].price - 1
    assertEquals(dealers:handleBuy(1, 1, nil), A.CANT_AFFORD)
    world.balance = 500000
    assertEquals(dealers:handleBuy(1, 2, nil), A.SOLD, "no room for that stand")
    assertEquals(dealers:handleBuy(1, 9, nil), A.SOLD, "no such stand")
    assertEquals(#world.money, 0)
    assertEquals(world.spawned[1].tractor.farmId, 0)
    assertEquals(dealers:handleBuy(1, 1, nil), A.BOUGHT, "and then it's fine")
end)

-- Clearing away ----------------------------------------------------------------------------------------------

test("at the show's end the unsold go, a bought one left on its stand's delivered, one driven off isn't", function()
    local world = setup()
    setOut(world)
    local dealers = world.dealers
    dealers:handleBuy(1, 1, nil)
    dealers:handleBuy(2, 2, nil)
    -- Farm 2's driven theirs home.
    local driven = world.spawned[2].tractor
    driven.rootNode = { x = driven.rootNode.x + 500, z = driven.rootNode.z }
    world.competitions.dealers.onFinished(world.event)
    assertEquals(#world.delivered, 1)
    assertEquals(world.delivered[1].farmId, 1)
    assertEquals(world.delivered[1].vehicleIds[1], world.spawned[1].tractor.id)
    assertEquals(#world.deleted, 2, "the two unsold taken away")
    assertEquals(world.deleted[1], world.spawned[3].tractor.id)
    assertEquals(#dealers.stands, 0)
    assertEquals(dealers.showId, nil)
end)

test("called off, nothing's delivered and the unsold go; a new show starts again", function()
    local world = setup()
    setOut(world)
    world.dealers:handleBuy(1, 1, nil)
    world.competitions.dealers.onCancelled(world.event)
    assertEquals(#world.delivered, 0)
    assertEquals(#world.deleted, 3)

    setOut(world)
    world.competitions.dealers.onAnnounced({ id = 4 })
    assertEquals(world.dealers.showId, 4)
    assertEquals(#world.dealers.stands, 0)
end)

-- Sync, save and vehicles -------------------------------------------------------------------------------------

test("the stands go to every machine, and into the save, an unsold tractor kept only while the show's on", function()
    local world = setup(80, 30)
    world.percent = 19
    setOut(world)
    local dealers = world.dealers
    local stream = world:newStream()
    TheContractorShowDealers.writeState(stream, dealers)
    local client = TheContractorShowDealers.new()
    client:applyState(TheContractorShowDealers.readState(stream))
    assertEquals(client.showId, dealers.showId)
    assertEquals(#client.stands, #dealers.stands)
    for i, stand in ipairs(dealers.stands) do
        local copy = client.stands[i]
        for _, field in ipairs({ "brand", "xmlFilename", "listPrice", "price", "vehicleId", "soldTo", "absent" }) do
            assertEquals(copy[field], stand[field], field)
        end
        assertNear(copy.discount, 0.19, 1e-9)
    end
    assertEquals(#client:getTractorIds(), 1, "the lock follows on a client")

    local xml = {}
    dealers:saveToXmlFile(xml)
    local loaded = TheContractorShowDealers.new()
    loaded.engine = dealers.engine
    loaded:loadFromXMLFile(xml)
    loaded:resolveSavedVehicles()
    assertEquals(#loaded.stands, #dealers.stands)
    assertEquals(loaded.stands[1].vehicleId, dealers.stands[1].vehicleId, "the same tractor back on its stand")
    assertEquals(loaded.stands[1].price, dealers.stands[1].price)
    assertNear(loaded.stands[1].discount, 0.19, 1e-9)
    assertTrue(loaded.stands[2].absent)
    assertTrue(loaded.picked)

    g_currentMission.environment.currentMonotonicDay = SHOW_DAY + 1
    local late = TheContractorShowDealers.new()
    late.engine = dealers.engine
    late:loadFromXMLFile(xml)
    late:resolveSavedVehicles()
    assertEquals(#late.stands, 0, "the show's day's past")
    assertEquals(world.deleted[#world.deleted], dealers.stands[1].vehicleId, "its unsold tractor taken away")
end)

test("a bought tractor's never saved as the dealer's: vanilla keeps it as the farm's", function()
    local world = setup(80, 30)
    setOut(world)
    world.dealers:handleBuy(1, 1, nil)
    local xml = {}
    world.dealers:saveToXmlFile(xml)
    local loaded = TheContractorShowDealers.new()
    loaded.engine = world.dealers.engine
    loaded:loadFromXMLFile(xml)
    loaded:resolveSavedVehicles()
    assertEquals(loaded.stands[1].soldTo, 1)
    assertEquals(loaded.stands[1].vehicleId, nil)
    local deleted = #world.deleted
    loaded:reset(nil)
    assertEquals(#world.deleted, deleted, "so it's never taken away")
end)

test("a replaced tractor keeps its stand; a deleted farm's buy leaves the stand sold", function()
    local world = setup()
    setOut(world)
    local dealers = world.dealers
    local oldId = dealers.stands[2].vehicleId
    dealers:remapVehicle(oldId, 77)
    assertEquals(dealers.stands[2].vehicleId, 77)
    assertEquals(dealers.stands[1].vehicleId, world.spawned[1].tractor.id, "another's untouched")
    dealers:handleBuy(1, 1, nil)
    dealers:forgetFarm(1)
    assertEquals(dealers.stands[1].soldTo, 0)
    assertTrue(TheContractorShowDealers.isSold(dealers.stands[1]))
end)

-- Hire purchase (196) -------------------------------------------------------------------------------------------

-- FS25_HirePurchasing as far as we use it: its LeaseDeal (its own rate and
-- payments), its NewLeaseDealEvent and g_currentMission.LeasingOptions.
-- Its classes are reached through LeasingOptions' functions' environment,
-- this file's globals here.
local function installHirePurchase(world)
    g_modIsLoaded["FS25_HirePurchasing"] = true
    world.leaseDeals = {}
    LeaseDeal = { TYPE = { HIRE_PURCHASE = 1 } }
    LeaseDeal.__index = LeaseDeal
    function LeaseDeal.new(dealType, baseCost, deposit, durationMonths, finalFee, monthsPaid)
        return setmetatable({ dealType = dealType, baseCost = baseCost, deposit = deposit,
            durationMonths = durationMonths, finalFee = finalFee, monthsPaid = monthsPaid, farmId = -1,
            objectId = -1, vehicle = "" }, LeaseDeal)
    end
    function LeaseDeal:getInterestRate()
        return self.deposit / self.baseCost <= 0.051 and 0.05 or 0.025
    end
    function LeaseDeal:getMonthlyPayment()
        return (self.baseCost - self.deposit - self.finalFee) * (1 + self:getInterestRate()) / self.durationMonths
    end
    function LeaseDeal:getTotalCost()
        return self:getMonthlyPayment() * self.durationMonths + self.finalFee + self.deposit
    end
    NewLeaseDealEvent = { new = function(deal) return { leaseDeal = deal, isLeaseEvent = true } end }
    g_currentMission.LeasingOptions = {
        registerLeaseDeal = function(_, deal) table.insert(world.leaseDeals, deal) end,
        generateId = function() return "id" end,
        checkObjectIds = function() world.objectIdsChecked = true end,
    }
end

local function leaseEvents(world)
    local list = {}
    for _, event in ipairs(world.events) do
        if event.isLeaseEvent then
            table.insert(list, event)
        end
    end
    return list
end

test("hire purchase terms come from the show price and the indices picked; a deposit's offered only if it can be paid", function()
    setup()
    local terms = TCShowDealers.getFinanceTerms(80000, { deposit = 2, years = 4, plan = 3 })
    assertEquals(terms.deposit, 8000)
    assertEquals(terms.months, 120)
    assertEquals(terms.finalFee, 16000)
    terms = TCShowDealers.getFinanceTerms(80000, { deposit = 1, years = 1, plan = 1 })
    assertEquals(terms.deposit, 4000)
    assertEquals(terms.months, 36)
    assertEquals(terms.finalFee, 0)
    assertEquals(TCShowDealers.getFinanceTerms(80000, { deposit = 7, years = 1, plan = 1 }), nil)
    assertEquals(TCShowDealers.getFinanceTerms(80000, { deposit = 1, years = 0, plan = 1 }), nil)
    assertEquals(TCShowDealers.getFinanceTerms(80000, { deposit = 1, years = 1, plan = 5 }), nil)
    assertEquals(TCShowDealers.getFinanceTerms(80000, nil), nil)

    local options = TCShowDealers.getDepositOptions(80000, 16000)
    assertEquals(#options, 3, "5, 10 and 20% fit the bank; 30% doesn't")
    assertEquals(options[3].index, 3)
    assertEquals(options[3].amount, 16000)
    assertEquals(#TCShowDealers.getDepositOptions(80000, 3999), 0)
end)

test("hire purchase is there only with the mod and everything we use of it; a tractor the shop wouldn't lease isn't offered it", function()
    local world = setup()
    assertTrue(not TCHirePurchase.isAvailable(), "no mod")
    assertEquals(TCHirePurchase.newDeal(1000, 100, 36, 0), nil)
    installHirePurchase(world)
    assertTrue(TCHirePurchase.isAvailable())
    g_modIsLoaded["FS25_HirePurchasing"] = false
    assertTrue(not TCHirePurchase.isAvailable(), "the mod not in this game")
    g_modIsLoaded["FS25_HirePurchasing"] = true
    NewLeaseDealEvent = nil
    assertTrue(not TCHirePurchase.isAvailable(), "a piece of it missing")
    installHirePurchase(world)
    g_currentMission.LeasingOptions = nil
    assertTrue(not TCHirePurchase.isAvailable(), "its game state not there")

    installHirePurchase(world)
    setOut(world)
    local stand = world.dealers.stands[1]
    assertTrue(TCHirePurchase.isLeasable(stand.xmlFilename))
    world.storeItems[stand.xmlFilename].notLeasable = true
    assertTrue(not TCHirePurchase.isLeasable(stand.xmlFilename))

    local quote = TCHirePurchase.getQuote(80000, 4000, 36, 8000)
    local deal = LeaseDeal.new(1, 80000, 4000, 36, 8000, 0)
    assertNear(quote.rate, deal:getInterestRate(), 1e-9)
    assertNear(quote.monthly, deal:getMonthlyPayment(), 1e-9)
    assertNear(quote.total, deal:getTotalCost(), 1e-9)
    assertEquals(quote.finalFee, 8000)
end)

test("bought on hire purchase: only the deposit's charged, as the shop charges, and the show price is financed on the mod's deal on the tractor", function()
    local world = setup()
    installHirePurchase(world)
    setOut(world)
    local dealers = world.dealers
    local stand = dealers.stands[1]
    local tractor = world.spawned[1].tractor
    local answer, paid = dealers:handleBuy(1, 1, nil, { deposit = 2, years = 3, plan = 2 })
    local terms = TCShowDealers.getFinanceTerms(stand.price, { deposit = 2, years = 3, plan = 2 })
    assertEquals(answer, A.BOUGHT)
    assertEquals(paid, terms.deposit)
    assertEquals(#world.money, 1)
    assertEquals(world.money[1].amount, -terms.deposit)
    assertEquals(world.money[1].moneyType, MoneyType.SHOP_VEHICLE_BUY)
    assertEquals(tractor.farmId, 1, "the farm's own")
    assertEquals(stand.soldTo, 1)
    assertTrue(stand.financed)

    assertEquals(#world.leaseDeals, 1, "registered with the mod on the server")
    local deal = world.leaseDeals[1]
    assertEquals(deal.dealType, LeaseDeal.TYPE.HIRE_PURCHASE)
    assertEquals(deal.baseCost, stand.price)
    assertEquals(deal.deposit, terms.deposit)
    assertEquals(deal.durationMonths, 60)
    assertEquals(deal.finalFee, terms.finalFee)
    assertEquals(deal.monthsPaid, 0)
    assertEquals(deal.farmId, 1)
    assertEquals(deal.objectId, tractor.id)
    assertEquals(deal.vehicle, tractor.uniqueId)
    assertTrue(world.objectIdsChecked)
    local sent = leaseEvents(world)
    assertEquals(#sent, 1, "and sent to every client")
    assertEquals(sent[1].leaseDeal, deal)

    assertEquals(dealers:handleBuy(2, 1, nil, { deposit = 1, years = 1, plan = 1 }), A.SOLD)
    assertEquals(#world.leaseDeals, 1)
end)

test("hire purchase needs only the deposit in the bank; refused, nothing charged or financed: no mod, not leasable, terms that aren't ours, too little for the deposit", function()
    local world = setup()
    setOut(world)
    local dealers = world.dealers
    local stand = dealers.stands[1]
    local finance = { deposit = 3, years = 2, plan = 1 }
    assertEquals(dealers:handleBuy(1, 1, nil, finance), A.NO_FINANCE, "no mod")
    installHirePurchase(world)
    world.storeItems[stand.xmlFilename].notLeasable = true
    assertEquals(dealers:handleBuy(1, 1, nil, finance), A.NO_FINANCE, "not leasable")
    world.storeItems[stand.xmlFilename].notLeasable = nil
    assertEquals(dealers:handleBuy(1, 1, nil, { deposit = 9, years = 2, plan = 1 }), A.NO_FINANCE)
    local deposit = TCShowDealers.getFinanceTerms(stand.price, finance).deposit
    world.balance = deposit - 1
    assertEquals(dealers:handleBuy(1, 1, nil, finance), A.CANT_AFFORD)
    world.open = false
    assertEquals(dealers:handleBuy(1, 1, nil, finance), A.CLOSED)
    world.open = true
    world.noPermission = true
    assertEquals(dealers:handleBuy(1, 1, nil, finance), A.NO_PERMISSION)
    world.noPermission = false
    assertEquals(#world.money, 0)
    assertEquals(#world.leaseDeals, 0)
    assertEquals(world.spawned[1].tractor.farmId, 0)
    assertTrue(not stand.financed)

    world.balance = deposit
    assertTrue(deposit < stand.price)
    assertEquals(dealers:handleBuy(1, 1, nil, finance), A.BOUGHT, "the deposit's enough")
    assertEquals(world.balance, 0)
end)

test("a buy request carries its hire purchase terms to the server; one without, none", function()
    local world = setup()
    installHirePurchase(world)
    setOut(world)
    local received
    world.dealers.handleBuy = function(_, farmId, index, connection, finance)
        received = { farmId = farmId, index = index, finance = finance }
        return A.BOUGHT, 0
    end
    local connection = { getIsServer = function() return false end, sendEvent = function() end }
    g_currentMission.connectionsToPlayer = { [connection] = { farmId = 1 } }
    local stream = world:newStream()
    TCShowDealerBuyEvent.newRequest(1, 2, 5, { deposit = 4, years = 3, plan = 2 }):writeStream(stream)
    TCShowDealerBuyEvent.emptyNew():readStream(stream, connection)
    assertEquals(received.index, 2)
    assertEquals(received.finance.deposit, 4)
    assertEquals(received.finance.years, 3)
    assertEquals(received.finance.plan, 2)
    stream = world:newStream()
    TCShowDealerBuyEvent.newRequest(1, 2, 6):writeStream(stream)
    TCShowDealerBuyEvent.emptyNew():readStream(stream, connection)
    assertEquals(received.finance, nil)
end)

-- The dealer's talk on the server's own machine, in a box that behaves as
-- vanilla's ConversationDialog (as tests/test_conversation.lua's).
local function talk(world)
    local dialog = { isOpen = false }
    ConversationDialog = {
        INSTANCE = dialog,
        show = function(name, text, options, duration, callback)
            dialog.options = options
            dialog.callbackFunc = callback
            dialog.isOpen = true
        end,
        hide = function() dialog.isOpen = false end,
    }
    world:load("src/util/TCConversation.lua")
    world:load("src/util/TCShowDealerWorld.lua")
    TCConversation.active = nil
    TCConversation.answering = false
    assertTrue(TCConversation.start({ name = "Dealer", getPosition = function() return 0, 0, 0 end }))
    TCShowDealerWorld.visit(1)
    -- Picks an answer, and the next line comes (held to the next frame).
    function dialog.pick(index)
        local callback = dialog.callbackFunc
        dialog.callbackFunc = nil
        callback(false, index)
        TCConversation.update(16)
    end
    return dialog
end

test("the dealer offers hire purchase only with the mod; deposit, term and plan picked in the talk are what's bought", function()
    local world = setup()
    setOut(world)
    local dialog = talk(world)
    dialog.pick(2)
    assertEquals(#dialog.options, 3, "no mod: take it, about it, just looking")
    TCConversation.finish()

    installHirePurchase(world)
    local stand = world.dealers.stands[1]
    -- The bank covers the 5, 10 and 20% deposits.
    world.balance = TCShowDealers.getDeposit(stand.price, 3)
    dialog = talk(world)
    dialog.pick(2)
    assertEquals(#dialog.options, 4, "take it, hire purchase, about it, just looking")
    dialog.pick(2)
    assertEquals(#dialog.options, 4, "the three deposits the farm can pay, and never mind")
    dialog.pick(3)
    assertEquals(#dialog.options, #TCShowDealers.FINANCE.YEARS + 1)
    dialog.pick(4)
    assertEquals(#dialog.options, #TCShowDealers.FINANCE.FINAL_FEE_PERCENTS + 1)
    dialog.pick(3)
    assertEquals(#dialog.options, 2, "sign, or never mind")
    assertEquals(#world.leaseDeals, 0, "nothing bought before signing")
    dialog.pick(1)
    local terms = TCShowDealers.getFinanceTerms(stand.price, { deposit = 3, years = 4, plan = 3 })
    assertEquals(#world.leaseDeals, 1)
    assertEquals(world.leaseDeals[1].deposit, terms.deposit)
    assertEquals(world.leaseDeals[1].durationMonths, terms.months)
    assertEquals(world.leaseDeals[1].finalFee, terms.finalFee)
    assertEquals(world.money[1].amount, -terms.deposit)
    TCConversation.finish()
end)

test("backing out of hire purchase at the dealer buys nothing; no deposit the farm can pay, no choices", function()
    local world = setup()
    installHirePurchase(world)
    setOut(world)
    local stand = world.dealers.stands[1]
    local dialog = talk(world)
    dialog.pick(2)
    dialog.pick(2)
    dialog.pick(1)
    dialog.pick(#TCShowDealers.FINANCE.YEARS + 1)
    assertEquals(#dialog.options, 0, "never mind: the dealer's last word")
    assertEquals(#world.money, 0)
    assertEquals(#world.leaseDeals, 0)
    assertEquals(stand.soldTo, nil)
    TCConversation.finish()

    world.balance = TCShowDealers.getDeposit(stand.price, 1) - 1
    dialog = talk(world)
    dialog.pick(2)
    dialog.pick(2)
    assertEquals(#dialog.options, 0, "too little for any deposit")
    assertEquals(#world.money, 0)
    TCConversation.finish()
end)

test("a tractor bought on hire purchase is marked so on every machine and in the save", function()
    local world = setup(80, 30)
    installHirePurchase(world)
    setOut(world)
    local dealers = world.dealers
    dealers:handleBuy(1, 1, nil, { deposit = 1, years = 1, plan = 1 })
    local stream = world:newStream()
    TheContractorShowDealers.writeState(stream, dealers)
    local client = TheContractorShowDealers.new()
    client:applyState(TheContractorShowDealers.readState(stream))
    assertTrue(client.stands[1].financed)
    assertEquals(client.stands[2].financed, nil)
    local xml = {}
    dealers:saveToXmlFile(xml)
    local loaded = TheContractorShowDealers.new()
    loaded.engine = dealers.engine
    loaded:loadFromXMLFile(xml)
    assertTrue(loaded.stands[1].financed)
    assertEquals(loaded.stands[2].financed, nil)
end)
