-- 260: the landlord's side of a lease (259). Rent by relationship, renewing
-- and being refused, each month of arrears and paying up, what a term paid
-- well earns, a farmer's offer of a field (answered, lapsed, or its field gone
-- or in use), first refusal when leased land is sold, and a landlord retiring
-- with any of it open. On the lease tests' world, with the real random events
-- framework, FarmerLandChanges and LandOffers.

local makeWorld = dofile("tests/leaseWorld.lua")
local LEASED, ANN, BOB = 2, 2, 3

local function setup()
    local world = makeWorld()
    local tc = g_currentMission.TheContractor
    world:load("src/business/RandomEvents.lua")
    world:load("src/business/FarmerLandChanges.lua")
    world:load("src/business/LandOffers.lua")
    TCRandomEventIncidentEvent = { new = function() return { incident = true } end }
    TCFarmerFleetEvent = { new = function() return { fleet = true } end }
    TheContractorGoodwill = { EARN_BANDS = { good = true, excellent = true } }
    TCLeaseMapAction = { hasOtherMod = function() return world.hasOtherMod == true end, refresh = function() end }
    -- A month a day, as the world's calendar has it.
    TCCalendar.addMonths = function(day, months) return day + months end

    world.earned = {}
    tc.Goodwill = {
        earn = function(_, farmId, farmer, amount) table.insert(world.earned, { farmId = farmId, id = farmer.id }) end,
        inheritBalances = function() end,
        replacePerson = function() end,
    }
    tc.Company.companyNames = { [1] = "One Ltd", [2] = "Two Ltd" }
    tc.Company.getCompanyName = function(self, farmId) return self.companyNames[farmId] end
    tc.RandomEvents = TheContractorRandomEvents.new()
    tc.FarmerLandChanges = TheContractorFarmerLandChanges.new()
    tc.FarmerLandChanges:register(tc.RandomEvents, tc.Inbox)
    tc.LandOffers = TheContractorLandOffers.new()
    tc.LandOffers:register(tc.RandomEvents, tc.Inbox)

    function world:setScore(farmerId, score, farmId)
        tc.Relationships:applyScore(farmId or 1, farmerId, score)
    end
    function world:score(farmerId)
        return tc.Relationships:getScore(1, farmerId)
    end
    -- A farm's messages of a kind.
    function world:messages(kind, farmId)
        local list = {}
        for _, message in ipairs(tc.Inbox:getMessages(farmId or 1)) do
            if message.kind == kind then
                table.insert(list, message)
            end
        end
        return list
    end
    -- As the inbox does it on the server.
    function world:answer(message, actionKey)
        tc.Inbox.kinds[message.kind].onAction(message.farmId, message, actionKey)
        tc.Inbox:removeMessage(message.id)
    end
    function world:monthPasses()
        g_currentMission.environment.currentMonotonicDay = g_currentMission.environment.currentMonotonicDay + 1
        tc.RandomEvents:advanceDueIncidents()
        self:monthsPass(1)
    end
    function world:hourPasses()
        g_messageCenter:publish(MessageType.HOUR_CHANGED)
    end
    function world:trigger(eventType, details)
        local console = tc.RandomEvents:getEventType(eventType).console
        assertEquals(console.prepareTrigger(1, details or {}), nil)
        local incident = tc.RandomEvents:triggerEvent(1, eventType)
        console.clearTrigger()
        return incident
    end
    function world:retire(oldId, newId)
        tc.Farmers:applyRetirement(oldId, { id = newId, name = "Amy", targetAcres = 1,
            farmlandIds = tc.Farmers.people[oldId].farmlandIds }, newId + 1)
    end
    return world, tc
end

-- Rent and renewing ------------------------------------------------------------------

test("a farmer who likes the farm asks less, fixed as it's signed", function()
    for _, case in ipairs({ { 0, 200 }, { 20, 190 }, { 60, 180 } }) do
        local world = setup()
        world:setScore(ANN, case[1])
        local lease = world:lease(1)
        assertNear(lease.rent, case[2], 0.001)
        world:setScore(ANN, 0)
        world:monthsPass(1)
        assertEquals(world:paid("tcLandRent"), 2 * case[2])
    end
end)

test("a renewal is offered for the same term, at the rent as it's become", function()
    local world, tc = setup()
    local lease = world:lease(3)
    world:monthsPass(34)
    local message = world:messages("landLease")[1]
    assertEquals(message.bodyKey, "tc_lease_renewBody")
    assertEquals(message.payload.years, 3)
    world:setScore(ANN, 60)
    local args = tc.Inbox.kinds.landLease.getArgs(message)
    assertEquals(args[#args], "$money_180")

    assertEquals(world.leases:handleRequest(1, "renew", LEASED, message.payload.years), nil)
    assertNear(lease.nextRent, 180, 0.001)
    assertEquals(#world:messages("landLease"), 0)
end)

test("letting it go or not answering ends the lease", function()
    for _, answers in ipairs({ true, false }) do
        local world = setup()
        world:lease(1)
        world:monthsPass(10)
        if answers then
            world:answer(world:messages("landLease")[1], "letGo")
        end
        world:monthsPass(2)
        assertEquals(world.leases:getLease(LEASED), nil)
        assertEquals(world:holderId(LEASED), ANN)
        assertEquals(#world:messages("landLease"), 0)
    end
end)

test("below neutral they won't renew, until it's put right", function()
    local world = setup()
    world:lease(1)
    world:setScore(ANN, -20)
    world:monthsPass(10)
    local message = world:messages("landLease")[1]
    assertEquals(message.bodyKey, "tc_lease_refusedBody")
    assertEquals(#message.actions, 0)
    assertEquals(world.leases:handleRequest(1, "renew", LEASED, 1), "relationship")
    world:setScore(ANN, 0)
    assertEquals(world.leases:handleRequest(1, "renew", LEASED, 1), nil)
end)

-- Arrears --------------------------------------------------------------------------

test("one month missed is owed, and taken as soon as there's money", function()
    local world = setup()
    local lease = world:lease(1)
    world.balances[1] = 199
    world:monthsPass(1)
    assertEquals(world.balances[1], 199, "nothing taken")
    assertNear(lease.owed, 200, 0.001)
    assertEquals(lease.missedMonths, 1)
    assertEquals(world:score(ANN), 0)
    assertEquals(world:messages("landLease")[1].bodyKey, "tc_lease_arrearsBody")
    assertEquals(world.leases:handleRequest(1, "pay", LEASED), "cantAfford")
    world:hourPasses()
    assertEquals(lease.missedMonths, 1)

    world.balances[1] = 500
    world:hourPasses()
    assertEquals(world.balances[1], 300)
    assertEquals(lease.owed, 0)
    assertEquals(lease.missedMonths, 0)
    assertEquals(#world:messages("landLease"), 0)
end)

test("Pay now does it there and then", function()
    local world = setup()
    local lease = world:lease(1)
    world.balances[1] = 0
    world:monthsPass(1)
    world.balances[1] = 250
    assertEquals(world.leases:handleRequest(1, "pay", LEASED), nil)
    assertEquals(world.balances[1], 50)
    assertEquals(lease.owed, 0)
    assertEquals(#world:messages("landLease"), 0)
end)

test("what's owed comes before the new month's rent, which is then the first missed", function()
    local world = setup()
    local lease = world:lease(1)
    world.balances[1] = 0
    world:monthsPass(1)
    world.balances[1] = 300
    world:monthsPass(1)
    assertEquals(world.balances[1], 100)
    assertNear(lease.owed, 200, 0.001)
    assertEquals(lease.missedMonths, 1)
    assertEquals(#world:messages("landLease"), 1)
end)

test("the second month costs some trust, the third the land and what's owed", function()
    local world = setup()
    local lease = world:lease(1)
    world.balances[1] = 0
    world:monthsPass(2)
    assertEquals(lease.missedMonths, 2)
    local warned = world:score(ANN)
    assertTrue(warned < 0)
    local messages = world:messages("landLease")
    assertEquals(#messages, 1, "in place of the first")
    assertEquals(messages[1].bodyKey, "tc_lease_arrearsBodyWarning")

    world:monthsPass(1)
    assertEquals(world.leases:getLease(LEASED), nil)
    assertEquals(world.owners[LEASED], 0)
    assertEquals(world:holderId(LEASED), ANN)
    assertEquals(world.balances[1], -600)
    assertTrue(world:score(ANN) - warned < warned, "a bigger knock")
    messages = world:messages("landLease")
    assertEquals(#messages, 1)
    assertEquals(messages[1].bodyKey, "tc_lease_takenBackBody")
end)

test("rent owed stops a renewal, and is charged however the lease ends", function()
    local world = setup()
    world:lease(1)
    world:monthsPass(9)
    world.balances[1] = 0
    world:monthsPass(1)
    assertEquals(world.leases:handleRequest(1, "renew", LEASED, 1), "owing")
    world:monthsPass(1)
    world:monthsPass(1)
    assertEquals(world.leases:getLease(LEASED), nil)
    assertEquals(world.balances[1], -400, "the term's end")

    world = setup()
    world:lease(1)
    world.balances[1] = 0
    world:monthsPass(1)
    world.leases:handleRequest(1, "end", LEASED)
    assertEquals(world.balances[1], -800, "ended early")

    world = setup()
    world:lease(1)
    world.balances[1] = 0
    world:monthsPass(1)
    world.balances[1] = 120000
    assertEquals(world.leases:handleRequest(1, "buy", LEASED), "cantAfford")
    world.balances[1] = 120200
    assertEquals(world.leases:handleRequest(1, "buy", LEASED), nil)
    assertEquals(world.balances[1], 0, "bought")
end)

test("the forecast has what's owed with next month's rent", function()
    local world = setup()
    world:lease(1)
    world.balances[1] = 0
    world:monthsPass(1)
    assertEquals(world.leases:getForecastForPeriod(1, 12), 400)
    assertEquals(world.leases:getForecastForPeriod(1, 13), 200)
end)

test("a term with no rent missed pleases the landlord, a renewed one too; one missed doesn't", function()
    local world = setup()
    world:lease(1)
    world:monthsPass(10)
    world.leases:handleRequest(1, "renew", LEASED, 1)
    world:monthsPass(2)
    local first = world:score(ANN)
    assertTrue(first > 0)
    assertEquals(#world.earned, 1)
    world:monthsPass(12)
    assertTrue(world:score(ANN) > first)
    assertEquals(#world.earned, 2)

    world = setup()
    world:lease(1)
    world.balances[1] = 0
    world:monthsPass(1)
    world.balances[1] = 50000
    world:monthsPass(11)
    assertEquals(world.leases:getLease(LEASED), nil)
    assertEquals(world:score(ANN), 0)
    assertEquals(#world.earned, 0)
end)

-- A farmer's offer -------------------------------------------------------------------

test("only a farmer on good terms offers, one 259 would lease and never their last", function()
    local world, tc = setup()
    assertEquals(#tc.LandOffers:getCandidates(1), 0)
    world:setScore(ANN, 20)
    world.yardOn = 1
    world:addJob(5, 7, TheContractorJob.STATE.ACCEPTED)
    local candidates = tc.LandOffers:getCandidates(1)
    assertEquals(#candidates, 1, "not the yard's, nor the one with a job on")
    assertEquals(candidates[1].farmlandId, 2)

    tc.Farmers.people[ANN].farmlandIds = { 2 }
    assertEquals(#tc.LandOffers:getCandidates(1), 0, "her last")
    tc.Farmers.people[ANN].farmlandIds = { 1, 2 }
    world.hasOtherMod = true
    assertEquals(#tc.LandOffers:getCandidates(1), 0, "FS25_FieldLeasing's in")
    world.hasOtherMod = false
    tc.Settings:set("landRentPerAcre", 0)
    assertEquals(#tc.LandOffers:getCandidates(1), 0, "leasing's off")
end)

test("a field near the farm's own land is offered first", function()
    local world, tc = setup()
    world:setScore(ANN, 20)
    TheContractorFarmers.NEAR_MARGIN = 150
    world.owners[4] = 1
    for _ = 1, 20 do
        assertEquals(tc.LandOffers:pickOffer(1).farmlandId, 3)
    end
end)

test("the offer's 10% less, only for its farm, and goes once it's signed", function()
    local world, tc = setup()
    world:setScore(ANN, 20)
    world:setScore(ANN, 20, 2)
    local incident = world:trigger("landOffer", { "unwell", "Ann" })
    local farmlandId = incident.data.farmlandId
    local message = world:messages("landOffer")[1]
    assertEquals(message.bodyKey, "tc_landOffer_body_unwell")
    assertEquals(message.payload.farmerId, ANN)
    assertEquals(tc.Inbox.kinds.landOffer.getArgs(message)[2], "$money_171")
    assertNear(world.leases:getMonthlyRent(2, farmlandId), 190, 0.001)
    for _, candidate in ipairs(tc.LandOffers:getCandidates(2)) do
        assertTrue(candidate.farmlandId ~= farmlandId, "held from other offers")
    end

    local lease = world:lease(1, farmlandId)
    assertNear(lease.rent, 171, 0.001)
    assertEquals(#world:messages("landOffer"), 0)
    assertEquals(next(tc.RandomEvents.incidents), nil)
end)

test("an offer goes when it's declined, left a month, or another farm gets the field", function()
    local world, tc = setup()
    world:setScore(ANN, 20)
    world:trigger("landOffer")
    world:answer(world:messages("landOffer")[1], "decline")
    assertEquals(next(tc.RandomEvents.incidents), nil)
    assertEquals(world:score(ANN), 20, "at no cost")

    world:trigger("landOffer")
    world:monthPasses()
    assertEquals(next(tc.RandomEvents.incidents), nil)
    assertEquals(#world:messages("landOffer"), 0)

    local incident = world:trigger("landOffer")
    assertEquals(world.leases:handleRequest(2, "lease", incident.data.farmlandId, 1), nil)
    assertEquals(next(tc.RandomEvents.incidents), nil)
    assertEquals(#world:messages("landOffer"), 0)
end)

test("accepted too late, the offer goes; short of money, it stands", function()
    local world, tc = setup()
    world:setScore(ANN, 20)
    local incident = world:trigger("landOffer")
    world.balances[1] = 0
    assertEquals(world.leases:handleRequest(1, "lease", incident.data.farmlandId, 1), "cantAfford")
    assertEquals(#world:messages("landOffer"), 1)
    world.balances[1] = 50000
    world.isMissionRunning = true
    assertEquals(world.leases:handleRequest(1, "lease", incident.data.farmlandId, 1), "inUse")
    assertEquals(#world:messages("landOffer"), 0)
    assertEquals(next(tc.RandomEvents.incidents), nil)
end)

-- First refusal ---------------------------------------------------------------------

test("leased land is only sold on its tenant's roll, and they're asked first", function()
    local world, tc = setup()
    world:lease(1)
    tc.FarmerLandChanges:prepareTrigger({ "leased" }, true)
    assertEquals(tc.FarmerLandChanges:pickSale(2), nil)
    tc.FarmerLandChanges:clearTrigger()

    local incident = world:trigger("fieldSold", { "leased" })
    assertEquals(incident.data.farmlandId, LEASED)
    assertEquals(incident.data.buyerId, BOB)
    local message = world:messages("firstRefusal")[1]
    assertEquals(message.payload.farmerId, ANN)
    local args = tc.Inbox.kinds.firstRefusal.getArgs(message)
    assertEquals(args[2], "$money_120000")
    assertEquals(args[3], "Bob")
    assertEquals(#world:messages("firstRefusal", 2), 0)
    assertEquals(#world:messages("fieldSold"), 0, "no notice till it's settled")
end)

test("turned down or left, the buyer's the landlord on the same terms", function()
    for _, declines in ipairs({ true, false }) do
        local world, tc = setup()
        local lease = world:lease(1)
        local rent, endPeriod = lease.rent, lease.endPeriod
        world:trigger("fieldSold", { "leased" })
        if declines then
            world:answer(world:messages("firstRefusal")[1], "decline")
        else
            world:monthPasses()
        end
        assertEquals(world.leases:getLandlord(LEASED).id, BOB)
        assertEquals(lease.rent, rent)
        assertEquals(lease.endPeriod, endPeriod)
        assertEquals(world.owners[LEASED], 1)
        assertEquals(#world:messages("firstRefusal"), 0)
        assertEquals(next(tc.RandomEvents.incidents), nil)
        for farmId = 1, 2 do
            assertEquals(world:messages("fieldSold", farmId)[1].bodyKey, "tc_fieldSold_body_leased")
        end
        world.leases:handleRequest(1, "end", LEASED)
        assertEquals(world:holderId(LEASED), BOB)
    end
end)

test("the tenant buys it, and the sale to the other farmer's off", function()
    local world, tc = setup()
    world:lease(1)
    world:trigger("fieldSold", { "leased" })
    world.balances[1] = 120000
    assertEquals(world.leases:handleRequest(1, "buy", LEASED), nil)
    assertEquals(world.owners[LEASED], 1)
    assertEquals(world.leases:getLease(LEASED), nil)
    assertEquals(#world:messages("firstRefusal"), 0)
    assertEquals(next(tc.RandomEvents.incidents), nil)
    local notice = world:messages("fieldSold", 2)[1]
    assertEquals(notice.bodyKey, "tc_fieldSold_body_tenant")
    assertEquals(notice.args[2], "One Ltd")
end)

test("the lease ending meanwhile takes the message, and the land's sold at the month's end", function()
    local world = setup()
    world:lease(1)
    world:trigger("fieldSold", { "leased" })
    world.leases:handleRequest(1, "end", LEASED)
    assertEquals(#world:messages("firstRefusal"), 0)
    assertEquals(world:holderId(LEASED), ANN)
    world:monthPasses()
    assertEquals(world:holderId(LEASED), BOB)
end)

-- Retirements, and a new split -------------------------------------------------------

test("a landlord retiring with it all open is followed by their successor", function()
    local world = setup()
    local lease = world:lease(1)
    world.balances[1] = 0
    world:monthsPass(1)
    local incident = world:trigger("fieldSold", { "leased" })
    world:retire(ANN, 9)
    assertEquals(lease.landlordId, 9)
    assertEquals(incident.data.sellerId, 9)
    assertEquals(world:messages("landLease")[1].payload.farmerId, 9)
    assertEquals(world:messages("firstRefusal")[1].payload.farmerId, 9)
    world:retire(BOB, 10)
    world:answer(world:messages("firstRefusal")[1], "decline")
    assertEquals(lease.landlordId, 10)
    assertEquals(world:messages("landLease")[1].payload.farmerId, 10, "what's owed is owed to them")
end)

test("a retirement keeps an offer standing, a new split ends it", function()
    local world, tc = setup()
    world:setScore(ANN, 60)
    world:trigger("landOffer")
    world:retire(ANN, 9)
    tc.LandOffers:check()
    assertEquals(world:messages("landOffer")[1].payload.farmerId, 9)
    tc.Farmers.people[9] = nil
    tc.Farmers.people[11] = { id = 11, name = "New", farmlandIds = { 1, 2, 3 }, targetAcres = 10 }
    tc.LandOffers:check()
    assertEquals(#world:messages("landOffer"), 0)
end)
