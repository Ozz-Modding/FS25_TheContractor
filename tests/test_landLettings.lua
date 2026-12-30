-- 261: letting the farm's land to a farmer. Who replies at each rent and
-- relationship, every refusal, buying and leasing let land refused to every
-- farm, the farm's equity, the rent, how it ends (free, held by a job, early,
-- renewed), what keeps it from being taken for the tenant's own (128's sales,
-- 260's offers), a retirement, a new split and a deleted farm, and the save
-- and stream. On the lease tests' world (tests/leaseWorld.lua).

local makeWorld = dofile("tests/leaseWorld.lua")
local ANN, BOB = 2, 3
-- Farm 1's own, between Bob's 4 and 5 and nobody.
local OWN = 6

local function setup()
    local world = makeWorld()
    local tc = g_currentMission.TheContractor
    TheContractorFarmers.getFreeYards = function() return {} end
    TCFarmerRetiredEvent = { new = function() return { retired = true } end }
    world.owners[OWN] = 1

    world.random = 0
    local realRandom = math.random
    world.realRandom = realRandom
    -- The chance rolls are the test's; a pick between two numbers is the first.
    math.random = function(a, b)
        if a == nil then
            return world.random
        end
        return a
    end

    function world:request(action, farmlandId, options, farmId)
        return self.lettings:handleRequest(farmId or 1, action, farmlandId or OWN, options or {})
    end
    function world:advertise(percent, years)
        assertEquals(self:request("advertise", OWN, { years = years or 1, percent = percent or 100 }), nil)
        -- Only the first in line (Bob) replies, to keep the rest simple.
        local advert = self.lettings:getAdvert(OWN)
        advert.pending = { advert.pending[1] }
        return advert
    end
    function world:hoursPass(hours)
        for _ = 1, hours do
            g_messageCenter:publish(MessageType.HOUR_CHANGED)
        end
    end
    function world:messages(topic)
        local list = {}
        for _, message in pairs(tc.Inbox.messagesById) do
            if message.payload ~= nil and message.payload.topic == topic then
                table.insert(list, message)
            end
        end
        table.sort(list, function(a, b) return a.id < b.id end)
        return list
    end
    -- Advertised, answered and let to Bob.
    function world:let(percent, years)
        self:advertise(percent, years)
        self:hoursPass(1)
        assertEquals(self:request("accept", OWN, { farmerId = BOB }), nil)
        return self.lettings:getLetting(OWN)
    end
    function world:setScore(farmerId, score)
        tc.Relationships:applyScore(1, farmerId, score)
    end
    return world, tc
end

test("accepting a reply hands the land to the farmer and pays the first month", function()
    local world, tc = setup()
    world:advertise(120, 3)
    assertEquals(#world:messages("reply"), 0, "not at once")
    world:hoursPass(1)
    local replies = world:messages("reply")
    assertEquals(#replies, 1)
    assertEquals(replies[1].payload.farmerId, BOB)
    assertEquals(world:request("accept", OWN, { farmerId = BOB }), nil)

    -- 2% of 120000 a year, and a fifth more.
    assertNear(-world:paid("tcLettingIncome"), 240, 0.001)
    local letting = world.lettings:getLetting(OWN)
    assertEquals(letting.endPeriod, 10 + 36)
    assertEquals(world.owners[OWN], 0)
    assertEquals(world:holderId(OWN), BOB)
    assertEquals(world.lettings:getTenant(OWN).id, BOB)
    assertEquals(world.lettings:getAdvert(OWN), nil)
    assertEquals(#world:messages("reply"), 0)
end)

test("farmers nearby reply, fewer at a higher rent, more on good terms, none below neutral", function()
    local world, tc = setup()
    local L = TheContractorLandLettings
    assertTrue(L.getInterest(1, BOB, 80) > L.getInterest(1, BOB, 100))
    assertTrue(L.getInterest(1, BOB, 100) > L.getInterest(1, BOB, 120))
    local neutral = L.getInterest(1, BOB, 100)
    world:setScore(BOB, 90)
    assertTrue(L.getInterest(1, BOB, 100) > neutral)

    -- Bob has far fewer acres for his target than Ann.
    local candidates = world.lettings:getCandidates(1, OWN)
    assertEquals(candidates[1].id, BOB)
    world:setScore(BOB, -90)
    for _, farmer in ipairs(world.lettings:getCandidates(1, OWN)) do
        assertTrue(farmer.id ~= BOB, "below neutral")
    end
end)

test("nobody interested: a message says so and the advert ends", function()
    local world, tc = setup()
    world.random = 0.99
    world:advertise()
    world:hoursPass(23)
    assertTrue(world.lettings:getAdvert(OWN) ~= nil)
    world:hoursPass(1)
    assertEquals(world.lettings:getAdvert(OWN), nil)
    local kinds = {}
    for _, message in pairs(tc.Inbox.messagesById) do
        table.insert(kinds, message.kind)
    end
    assertEquals(#kinds, 1)
    assertEquals(kinds[1], TheContractorLandLettings.NO_REPLY_KIND)
end)

test("a reply stands for another month, and turning the last down ends the advert", function()
    local world, tc = setup()
    world:advertise()
    world:hoursPass(24)
    assertTrue(world.lettings:getAdvert(OWN) ~= nil)
    world:hoursPass(24)
    assertEquals(world.lettings:getAdvert(OWN), nil)
    assertEquals(#world:messages("reply"), 0)

    world:advertise()
    world:hoursPass(1)
    local message = world:messages("reply")[1]
    tc.Inbox.kinds[message.kind].onAction(1, message, "decline")
    assertEquals(world.lettings:getAdvert(OWN), nil)
    assertEquals(world.owners[OWN], 1)
end)

test("only a reply that stands can be accepted, and only by its farm", function()
    local world = setup()
    local GONE = TheContractorLandLettings.PROBLEM.GONE
    world:advertise()
    assertEquals(world:request("accept", OWN, { farmerId = BOB }), GONE, "before he's replied")
    world:hoursPass(1)
    assertEquals(world:request("accept", OWN, { farmerId = BOB }, 2), GONE, "another farm")
    assertEquals(world:request("accept", OWN, { farmerId = ANN + 50 }), GONE)
    world:setScore(BOB, -90)
    assertEquals(world:request("accept", OWN, { farmerId = BOB }), GONE, "fallen out since")
    assertEquals(world.owners[OWN], 1)
end)

test("each refusal", function()
    local world, tc = setup()
    local PROBLEM = TheContractorLandLettings.PROBLEM
    local function problem(farmlandId)
        return world.lettings:getLetProblem(1, farmlandId or OWN)
    end
    assertEquals(problem(), nil)
    assertEquals(world:request("advertise", OWN, { years = 2, percent = 100 }), PROBLEM.BAD_TERM)
    assertEquals(world:request("advertise", OWN, { years = 1, percent = 500 }), PROBLEM.BAD_TERM)
    assertEquals(problem(4), PROBLEM.NOT_OWNED)
    world.noCompany = true
    assertEquals(problem(), PROBLEM.NO_COMPANY)
    world.noCompany = false
    world.placeablesOn[OWN] = 1
    assertEquals(problem(), PROBLEM.BUILDINGS)
    world.placeablesOn[OWN] = nil
    world.owners[8] = 1
    assertEquals(problem(8), PROBLEM.NO_FIELD)
    world:lease(1)
    assertEquals(problem(2), PROBLEM.LEASED)
    local job = world:addJob(1, OWN, TheContractorJob.STATE.ACCEPTED)
    assertEquals(problem(), PROBLEM.IN_USE)
    job.state = TheContractorJob.STATE.COMPLETED
    assertEquals(problem(), nil)
end)

test("nobody can buy or lease let land, and it still counts for its farm's loan", function()
    local world = setup()
    local before = Farm.getEquity(world.farmObjects[1])
    world:let()
    assertEquals(Farm.getEquity(world.farmObjects[1]), before)
    assertEquals(Farm.getEquity(world.farmObjects[2]), 0)
    local fromClient = { getIsServer = function() return false end }
    for farmId = 1, 2 do
        FarmlandStateEvent.run({ id = OWN, farmId = farmId }, fromClient)
        assertEquals(#world.soldFarmlands, 0)
        assertEquals(world.leases:getLeaseProblem(farmId, OWN), TheContractorLandLeases.PROBLEM.OWNED)
    end
    FarmlandStateEvent.run({ id = 4, farmId = 1 }, fromClient)
    assertEquals(#world.soldFarmlands, 1, "other land can be")
end)

test("rent comes in each month, and it comes back at the end of the term", function()
    local world = setup()
    world:let()
    world:monthsPass(1)
    assertEquals(select(2, world:paid("tcLettingIncome")), 2)
    assertEquals(world.lettings:getForecastForPeriod(1, world.period + 1), 200)
    world:monthsPass(30)
    assertEquals(select(2, world:paid("tcLettingIncome")), 12, "a term's worth, however far time jumps")
    assertEquals(world.lettings:getLetting(OWN), nil)
    assertEquals(world.owners[OWN], 1)
    assertEquals(world:holderId(OWN), nil)
    assertEquals(world.notices, 1)
end)

test("a job on it holds it, still paying, until it's over", function()
    local world = setup()
    world:let()
    local job = world:addJob(1, OWN, TheContractorJob.STATE.ACCEPTED)
    world:monthsPass(12)
    assertEquals(world.owners[OWN], 0)
    assertEquals(select(2, world:paid("tcLettingIncome")), 13)
    world:hoursPass(3)
    assertEquals(world.notices, 1, "told once")
    world:monthsPass(1)
    assertEquals(select(2, world:paid("tcLettingIncome")), 14)
    job.state = TheContractorJob.STATE.COMPLETED
    world:hoursPass(1)
    assertEquals(world.owners[OWN], 1)
    assertEquals(world.lettings:getLetting(OWN), nil)
end)

test("open offers don't hold it: they're withdrawn", function()
    local world = setup()
    world:let()
    world:addJob(1, OWN, TheContractorJob.STATE.OFFERED)
    world:monthsPass(12)
    assertEquals(world.owners[OWN], 1)
    assertEquals(world.ended[1].jobId, 1)
end)

test("ending early costs three months' rent and some of the tenant's goodwill", function()
    local world, tc = setup()
    world:let(100, 3)
    assertEquals(world:request("end"), nil)
    -- 200 in, 600 back.
    assertNear(world:paid("tcLettingIncome"), 400, 0.001)
    assertEquals(tc.Relationships:getScore(1, BOB), -TheContractorLandLettings.END_RELATIONSHIP)
    assertEquals(world.owners[OWN], 1)
end)

test("ended early with a job on, it's charged once and comes back after", function()
    local world = setup()
    world:let(100, 3)
    local job = world:addJob(1, OWN, TheContractorJob.STATE.ACCEPTED)
    world:request("end")
    world:request("end")
    assertNear(world:paid("tcLettingIncome"), 400, 0.001)
    assertEquals(world.owners[OWN], 0)
    job.state = TheContractorJob.STATE.COMPLETED
    world:hoursPass(1)
    assertEquals(world.owners[OWN], 1)
end)

test("the tenant asks to stay two months before, and a renewal follows on", function()
    local world = setup()
    local letting = world:let(80)
    assertEquals(world:request("renew"), TheContractorLandLettings.PROBLEM.CANT_RENEW)
    world:monthsPass(10)
    assertEquals(#world:messages("renewal"), 1)
    assertEquals(#world:messages("renewal")[1].actions, 2)
    world.fields[OWN].areaHa = world.fields[OWN].areaHa * 2
    assertEquals(world:request("renew"), nil)
    assertEquals(#world:messages("renewal"), 0)
    world:monthsPass(1)
    assertNear(letting.rent, 160, 0.001, "the old rent to the end")
    world:monthsPass(1)
    assertNear(letting.rent, 320, 0.001)
    assertEquals(letting.endPeriod, 10 + 24)
    assertEquals(world.owners[OWN], 0)
end)

test("a tenant below neutral won't stay", function()
    local world = setup()
    world:let()
    world:setScore(BOB, -90)
    world:monthsPass(10)
    assertEquals(#world:messages("renewal")[1].actions, 0)
    assertEquals(world:request("renew"), TheContractorLandLettings.PROBLEM.CANT_RENEW)
end)

test("let land isn't the tenant's to sell, nor one of their own", function()
    local world, tc = setup()
    world:load("src/business/FarmerLandChanges.lua")
    world:let()
    local land = TheContractorFarmers.getLand()
    for _, sale in ipairs(TheContractorFarmerLandChanges.findSales(tc.Farmers:getFarmers(), land, {}, {}, 1,
        world.lettings.lettings)) do
        assertTrue(sale.farmlandId ~= OWN)
    end
    assertEquals(world.lettings:getOwnLandCount(tc.Farmers:getPerson(BOB)), 2)
end)

test("letting land doesn't lose the farm its neighbours", function()
    local world, tc = setup()
    local function isNeighbour()
        return TheContractorFarmers.isFarmNeighbour(tc.Farmers:getPerson(ANN), TheContractorFarmers.getLand(), 1)
    end
    local before = isNeighbour()
    assertEquals(before, true)
    world:let()
    assertEquals(isNeighbour(), before)
end)

test("sold while it's advertised, the advert goes; let land taken some other way, the letting", function()
    local world = setup()
    world:advertise()
    g_farmlandManager:setLandOwnership(OWN, 0)
    assertEquals(world.lettings:getAdvert(OWN), nil)
    g_farmlandManager:setLandOwnership(OWN, 1)
    world:let()
    g_farmlandManager:setLandOwnership(OWN, 2)
    assertEquals(world.lettings:getLetting(OWN), nil)
    assertEquals(world.owners[OWN], 2)
end)

test("a retired farmer's successor has the tenancy, and the reply they were about to send", function()
    local world, tc = setup()
    tc.Goodwill = nil
    local advert = world:advertise()
    world.lettings:replacePerson(BOB, 9)
    assertEquals(advert.pending[1].farmerId, 9)

    world = setup()
    tc = g_currentMission.TheContractor
    world:let()
    local bob = tc.Farmers:getPerson(BOB)
    tc.Farmers.people[BOB] = nil
    tc.Farmers.people[9] = { id = 9, name = "Amy", farmlandIds = bob.farmlandIds, targetAcres = 1 }
    assertEquals(world.lettings:getTenant(OWN).id, 9)
end)

test("a new split's holder is the tenant, or a neighbour if it left the land out", function()
    local world, tc = setup()
    world:let()
    tc.Farmers.people[BOB].farmlandIds = { 4, 5 }
    world.lettings:onNewSplit()
    assertTrue(world.lettings:getTenant(OWN) ~= nil)
    assertEquals(world.owners[OWN], 0)
end)

test("a deleted farm's let land stays with the tenant", function()
    local world = setup()
    world:let()
    world.lettings:forgetFarm(1)
    assertEquals(world.lettings:getLetting(OWN), nil)
    assertEquals(world:holderId(OWN), BOB)
    world:monthsPass(1)
    assertEquals(select(2, world:paid("tcLettingIncome")), 1)
end)

local function assertSame(actual, expected, keys)
    for _, key in ipairs(keys) do
        assertEquals(actual[key], expected[key], key)
    end
end
local LETTING_KEYS = { "farmlandId", "farmId", "rent", "percent", "years", "startPeriod", "endPeriod", "paidUntil",
    "nextEnd", "nextRent" }
local ADVERT_KEYS = { "farmlandId", "farmId", "years", "percent", "rent" }

test("lettings and adverts come back from the save, and ones the land doesn't bear out don't", function()
    local world = setup()
    local letting = world:let()
    letting.nextEnd, letting.nextRent, letting.noticed, letting.isHeld = 34, 250, true, true
    world.lettings.lettings[5] = { farmlandId = 5, farmId = 1, rent = 1, percent = 80, years = 1, startPeriod = 1,
        endPeriod = 2, paidUntil = 2 }
    world.owners[5], world.owners[1] = 2, 1
    local advert = { farmlandId = 1, farmId = 1, years = 3, percent = 80, rent = 160.5, hoursLeft = 7,
        hasReplied = true, pending = { { farmerId = BOB, hours = 4 } } }
    world.lettings.adverts[1] = advert
    local xmlFile = {}
    world.lettings:saveToXmlFile(xmlFile)

    local loaded = TheContractorLandLettings.new()
    loaded:loadFromXMLFile(xmlFile)
    loaded:checkLoaded()
    assertSame(loaded:getLetting(OWN), letting, LETTING_KEYS)
    assertEquals(loaded:getLetting(OWN).noticed, true)
    assertEquals(loaded:getLetting(OWN).isHeld, true)
    assertEquals(loaded:getLetting(5), nil)
    assertSame(loaded:getAdvert(1), advert, ADVERT_KEYS)
    assertEquals(loaded:getAdvert(1).hoursLeft, 7)
    assertEquals(loaded:getAdvert(1).hasReplied, true)
    assertEquals(loaded:getAdvert(1).pending[1].farmerId, BOB)
    assertEquals(loaded:getAdvert(1).pending[1].hours, 4)
end)

test("a joining client gets both, and the server's events do the same on one", function()
    local world, tc = setup()
    local letting = world:let()
    local advert = { farmlandId = 1, farmId = 1, years = 3, percent = 80, rent = 160.5, pending = {} }
    world.lettings.adverts[1] = advert
    local stream = world:newStream()
    world.lettings:writeInitialClientState(stream)

    g_currentMission.getIsServer = function() return false end
    local client = TheContractorLandLettings.new()
    tc.LandLettings = client
    client:readInitialClientState(stream)
    assertSame(client:getLetting(OWN), letting, LETTING_KEYS)
    assertSame(client:getAdvert(1), advert, ADVERT_KEYS)

    local fromServer = { getIsServer = function() return true end }
    local function send(event)
        local eventStream = world:newStream()
        event:writeStream(eventStream)
        TCLandLettingEvent.emptyNew():readStream(eventStream, fromServer)
    end
    send(TCLandLettingEvent.newAdvertRemoved(1))
    assertEquals(client:getAdvert(1), nil)
    send(TCLandLettingEvent.newAdvert(advert))
    assertSame(client:getAdvert(1), advert, ADVERT_KEYS)
    send(TCLandLettingEvent.newLettingRemoved(OWN, true))
    assertEquals(client:getLetting(OWN), nil)
    assertEquals(world.owners[OWN], 1)
    send(TCLandLettingEvent.newLetting(letting))
    assertSame(client:getLetting(OWN), letting, LETTING_KEYS)
    assertEquals(world.owners[OWN], 0)
end)

test("a request is worked out for the asker's own farm, and needs the permission", function()
    local world = setup()
    local answer
    local connection = { getIsServer = function() return false end, sendEvent = function(_, event) answer = event end }
    g_currentMission.getPlayerByConnection = function() return { farmId = 1 } end
    local isManager = false
    g_currentMission.getHasPlayerPermission = function() return isManager end
    local function request()
        local stream = world:newStream()
        TCLandLettingEvent.newRequest("advertise", OWN, { years = 1, percent = 120 }):writeStream(stream)
        TCLandLettingEvent.emptyNew():readStream(stream, connection)
    end
    request()
    assertEquals(answer.problem, TheContractorLandLettings.PROBLEM.NO_PERMISSION)
    isManager = true
    request()
    assertEquals(answer.problem, nil)
    assertEquals(world.lettings:getAdvert(OWN).percent, 120)
end)
