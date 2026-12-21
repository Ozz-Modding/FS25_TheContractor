-- 233: bale adverts. What can be advertised (a company, a fill type, a
-- count, a duration, bales held, the fee), placing one (the fee charged,
-- its end month, replacing one), a withdrawal, replies taking bales off it,
-- the month it runs out, a deleted farm, and the save and the initial
-- client state. The real BaleAdverts, with YardBales' fill types and the
-- calendar faked.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    Environment = { PERIODS_IN_YEAR = 12 }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    MoneyType = { TC_ADVERTISING = "advertising" }
    world.straw = world:addFillType("STRAW", "Straw")
    world.hay = world:addFillType("DRYGRASS_WINDROW", "Hay")
    world.silage = world:addFillType("SILAGE", "Silage")

    world.underway = false
    TheContractorAdvertising = { isMonthUnderway = function() return world.underway end }
    -- The farm's bales: fillTypeIndex -> size -> count.
    world.holdings = {}
    TheContractorYardBales = {
        FILL_TYPE_NAMES = { "STRAW", "DRYGRASS_WINDROW", "SILAGE" },
        getHoldings = function() return world.holdings end,
    }
    world:load("src/util/TCCalendar.lua")
    world:load("src/business/BaleAdverts.lua")
    world:load("src/events/TCBaleAdvertEvent.lua")
    world:load("src/events/TCBaleAdvertStateEvent.lua")

    g_currentMission.environment = { currentYear = 1, currentPeriod = 4, currentDayInPeriod = 1, daysPerPeriod = 3 }
    world.balance = 1000
    g_farmManager.getFarmById = function(_, farmId)
        return farmId == 1 and { getBalance = function() return world.balance end } or nil
    end
    world.money = {}
    g_currentMission.addMoney = function(_, amount, farmId, moneyType)
        table.insert(world.money, { amount = amount, farmId = farmId, moneyType = moneyType })
    end
    world.broadcasts = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.broadcasts, event) end }

    local tc = g_currentMission.TheContractor
    tc.Company = { hasCompany = function(_, farmId) return farmId == 1 end }
    tc.Settings = { scaleCost = function(_, amount) return amount * 2 end }
    tc.BaleAdverts = TheContractorBaleAdverts.new()
    return world, tc.BaleAdverts
end

local P = function() return TheContractorBaleAdverts.PROBLEM end

test("what can be advertised: a company's, an advertised fill type, a count and months on offer, bales held, the fee", function()
    local world, adverts = setup()
    world.holdings = { [world.straw] = { [4000] = 20, [2400] = 10 }, [world.hay] = { [2000] = 5 } }

    assertTrue(adverts:canPlace(1, "STRAW", 30, 2), "all 30 straw bales, both sizes")
    local function problem(...)
        local ok, why = adverts:canPlace(...)
        assertTrue(not ok)
        return why
    end
    assertEquals(problem(2, "STRAW", 10, 1), P().NO_COMPANY)
    assertEquals(problem(1, "WHEAT", 10, 1), P().FILL_TYPE)
    assertEquals(problem(1, "STRAW", 5, 1), P().COUNT)
    assertEquals(problem(1, "STRAW", 10, 4), P().DURATION)
    assertEquals(problem(1, "STRAW", 31, 1), P().NOT_HELD)
    assertEquals(problem(1, "DRYGRASS_WINDROW", 6, 1), P().NOT_HELD)
    -- The fee is a flat 20 a month, never scaleCost's (twice here): 120 for 6 months.
    world.balance = 119
    assertEquals(problem(1, "STRAW", 10, 6), P().FUNDS)
    assertTrue(adverts:canPlace(1, "STRAW", 10, 3))
end)

test("the dialog's counts: the steps up to what's held, then all of it; none under the minimum", function()
    local B = TheContractorBaleAdverts
    local choices = B.getCountChoices(23)
    assertEquals(choices[1], B.MIN_BALES)
    assertEquals(choices[#choices], 23)
    for i = 2, #choices do
        assertTrue(choices[i] > choices[i - 1], "ascending")
    end
    assertEquals(#B.getCountChoices(B.MIN_BALES - 1), 0)
    assertEquals(B.getCountChoices(B.MAX_BALES + 100)[#B.getCountChoices(B.MAX_BALES + 100)], B.MAX_BALES)
end)

test("placing: the fee as advertising, the months paid for (after this one once it's underway), and a replacement", function()
    local world, adverts = setup()
    world.holdings = { [world.straw] = { [4000] = 40 } }
    assertTrue(adverts:place(1, "STRAW", 30, 2))
    assertEquals(#world.money, 1)
    assertEquals(world.money[1].amount, -40)
    assertEquals(world.money[1].moneyType, "advertising")
    local advert = adverts:getAdvert(1, "STRAW")
    assertEquals(advert.baleCount, 30)
    assertEquals(advert.endPeriodIndex, 4 + 2, "lapses as month 6 starts")
    assertEquals(#world.broadcasts, 1)
    assertEquals(world.broadcasts[1].baleCount, 30)
    assertTrue(adverts:hasAdvert(1))
    assertTrue(not adverts:hasAdvert(2))

    world.underway = true
    adverts:place(1, "STRAW", 10, 1)
    advert = adverts:getAdvert(1, "STRAW")
    assertEquals(advert.baleCount, 10, "replaced")
    assertEquals(advert.endPeriodIndex, 4 + 1 + 1, "the rest of this month free")
    assertEquals(#adverts:getAdverts(1), 1)
end)

test("the request event: placed when it may be, refused when it mayn't, withdrawn with no bales", function()
    local world, adverts = setup()
    world.holdings = { [world.straw] = { [4000] = 40 } }
    TCBaleAdvertEvent.new(1, "STRAW", 50, 1):run()
    assertEquals(adverts:getAdvert(1, "STRAW"), nil, "more than held: refused")
    assertEquals(#world.money, 0)
    TCBaleAdvertEvent.new(1, "STRAW", 20, 1):run()
    assertEquals(adverts:getAdvert(1, "STRAW").baleCount, 20)
    TCBaleAdvertEvent.new(1, "STRAW", 0, 0):run()
    assertEquals(adverts:getAdvert(1, "STRAW"), nil)
    assertEquals(world.broadcasts[#world.broadcasts].baleCount, 0, "every machine told it's gone")
    assertEquals(#world.money, 1, "no refund")
end)

test("replies take bales off the advert, which ends when nothing's left", function()
    local world, adverts = setup()
    adverts:applyAdvert(1, "DRYGRASS_WINDROW", 20, 8)
    adverts:onReplyAccepted(1, "DRYGRASS_WINDROW", 12)
    assertEquals(adverts:getAdvert(1, "DRYGRASS_WINDROW").baleCount, 8)
    assertEquals(world.broadcasts[1].baleCount, 8)
    adverts:onReplyAccepted(1, "DRYGRASS_WINDROW", 10)
    assertEquals(adverts:getAdvert(1, "DRYGRASS_WINDROW"), nil)
    assertTrue(not adverts:hasAdvert(1))
    adverts:onReplyAccepted(1, "STRAW", 10)
    assertEquals(#world.broadcasts, 2, "no advert, nothing to tell")
end)

test("an advert runs out as its month starts, and goes with a deleted farm", function()
    local world, adverts = setup()
    adverts:applyAdvert(1, "STRAW", 20, 5)
    adverts:applyAdvert(1, "SILAGE", 20, 6)
    adverts:applyAdvert(3, "STRAW", 20, 9)
    adverts:onDayChanged()
    assertEquals(#adverts:getAdverts(1), 2, "month 4: both still run")
    g_currentMission.environment.currentPeriod = 5
    adverts:onDayChanged()
    assertEquals(adverts:getAdvert(1, "STRAW"), nil)
    assertTrue(adverts:getAdvert(1, "SILAGE") ~= nil)
    assertEquals(world.broadcasts[1].fillTypeName, "STRAW")
    assertEquals(world.broadcasts[1].baleCount, 0)

    adverts:forgetFarm(3)
    assertTrue(not adverts:hasAdvert(3))
end)

test("adverts go through the save and the initial client state", function()
    local world, adverts = setup()
    adverts:applyAdvert(1, "STRAW", 20, 5)
    adverts:applyAdvert(1, "SILAGE", 7, 6)
    adverts:applyAdvert(2, "DRYGRASS_WINDROW", 40, 9)

    local xmlFile = {}
    adverts:saveToXmlFile(xmlFile)
    local loaded = TheContractorBaleAdverts.new()
    loaded:loadFromXMLFile(xmlFile)
    local stream = world:newStream()
    adverts:writeInitialClientState(stream)
    local joined = TheContractorBaleAdverts.new()
    joined:readInitialClientState(stream)

    for _, copy in ipairs({ loaded, joined }) do
        assertEquals(copy:getAdvert(1, "STRAW").baleCount, 20)
        assertEquals(copy:getAdvert(1, "STRAW").endPeriodIndex, 5)
        assertEquals(copy:getAdvert(1, "SILAGE").baleCount, 7)
        assertEquals(copy:getAdvert(2, "DRYGRASS_WINDROW").endPeriodIndex, 9)
        assertEquals(copy:getAdvert(2, "STRAW"), nil)
    end
end)

test("every machine applies the server's word on an advert", function()
    local _, adverts = setup()
    TCBaleAdvertStateEvent.new(1, "STRAW", 15, 7):run()
    assertEquals(adverts:getAdvert(1, "STRAW").baleCount, 15)
    TCBaleAdvertStateEvent.new(1, "STRAW", 0, 0):run()
    assertEquals(adverts:getAdvert(1, "STRAW"), nil)
end)

test("a farmer who's bought from an advert answers none for two months, through a save and a retirement", function()
    local world, adverts = setup()
    -- Bought in month 4 (of year 1): stocked through month 5, free in month 6.
    adverts:onFarmerBought(7)
    assertTrue(adverts:isFarmerStocked(7))
    assertTrue(not adverts:isFarmerStocked(8), "nobody else")
    g_currentMission.environment.currentPeriod = 5
    assertTrue(adverts:isFarmerStocked(7))

    local xmlFile = {}
    adverts:saveToXmlFile(xmlFile)
    local loaded = TheContractorBaleAdverts.new()
    loaded:loadFromXMLFile(xmlFile)
    assertTrue(loaded:isFarmerStocked(7))

    loaded:replacePerson(7, 9)
    assertTrue(loaded:isFarmerStocked(9), "the successor's stocked")
    assertTrue(not loaded:isFarmerStocked(7))

    g_currentMission.environment.currentPeriod = 6
    assertTrue(not loaded:isFarmerStocked(9), "free again two months on")
    -- A gap that's over isn't saved.
    local later = {}
    loaded:saveToXmlFile(later)
    local again = TheContractorBaleAdverts.new()
    again:loadFromXMLFile(later)
    assertEquals(next(again.boughtPeriods), nil)
end)
