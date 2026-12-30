-- 259: leasing a farmer's land. Rent (with and without EconomyScale), what's
-- charged and when, every refusal, what happens to jobs on the land, handing
-- back to the same landlord (or their successor, or a new split's farmer),
-- ending early, renewing and buying, a farm deleted either way round, what
-- owning leased land doesn't allow, and the save and stream. The real
-- LandLeases, Farmers, Jobs, Relationships and Settings and the real event
-- and vanilla hooks; the map, money and inbox are faked, the message centre
-- delivering at once as vanilla's publish does.

-- The world is tests/leaseWorld.lua's, shared with test_landlords.lua (260: the
-- landlord's side of a lease).

local LEASED, OTHER_FIELD_FARMLAND = 2, 3

local setup = dofile("tests/leaseWorld.lua")

test("signing pays the first month, gives the farm the land and takes it off its farmer", function()
    local world = setup()
    local lease = world:lease(3)

    -- 2.4 acres at 1000 a year.
    assertEquals(world:paid("tcLandRent"), 200)
    assertEquals(world.recorded, 200)
    assertEquals(lease.landlordId, 2)
    assertEquals(lease.endPeriod, 10 + 36)
    assertEquals(world.owners[LEASED], 1)
    assertEquals(world:holderId(LEASED), nil, "no farmer's work goes there")
    assertEquals(world.leases:getLandlord(LEASED).id, 2)
end)

test("rent goes by the fields' area, whatever the land costs", function()
    local world = setup()
    world.farmlands[LEASED].price = 5
    assertNear(TheContractorLandLeases.getGoingRent(LEASED), 200, 0.001)
    assertNear(TheContractorLandLeases.getGoingRent(OTHER_FIELD_FARMLAND), 200, 0.001, "both its fields")
    world.fields[LEASED].areaHa = world.fields[LEASED].areaHa * 2
    assertNear(TheContractorLandLeases.getGoingRent(LEASED), 400, 0.001)
    -- No field: the farmland's own 5 ha.
    table.remove(world.fields, LEASED)
    assertNear(TheContractorLandLeases.getGoingRent(LEASED), 5 * 2.471 * 1000 / 12, 0.001)
end)

test("a save's old rent percentage becomes a rent an acre, and off stays off", function()
    for _, case in ipairs({ { 0, 0 }, { 2, 500 }, { 6, 1500 }, { 10, 2500 } }) do
        setup()
        local settings = TheContractorSettings.new()
        local xmlFile = {}
        setXMLFloat(xmlFile, "TheContractor.settings.landRent#value", case[1])
        settings:loadFromXMLFile(xmlFile)
        assertEquals(settings:get("landRentPerAcre"), case[2])

        -- Once it's been saved the new way, the old one's never read.
        settings:set("landRentPerAcre", 3000)
        settings:saveToXmlFile(xmlFile)
        settings:loadFromXMLFile(xmlFile)
        assertEquals(settings:get("landRentPerAcre"), 3000)
    end
end)

test("EconomyScale is in the rent once, not twice", function()
    local world = setup()
    g_currentMission.EconomyScale = { factor = 2 }
    local lease = world:lease(1)
    assertNear(lease.rent, 200, 0.001, "stored as it is without the mod")
    assertEquals(world:paid("tcLandRent"), 400)

    -- The factor changed since: the rent follows, unlike the stored one.
    g_currentMission.EconomyScale.factor = 0.5
    world:monthsPass(1)
    assertEquals(world:paid("tcLandRent"), 500)
end)

test("each month's rent is charged once, every month skipped too", function()
    local world = setup()
    world:lease(1)
    world:monthsPass(1)
    assertEquals(world:paid("tcLandRent"), 400)
    g_messageCenter:publish(MessageType.PERIOD_CHANGED)
    assertEquals(world:paid("tcLandRent"), 400, "not twice in a month")
    world:monthsPass(4)
    assertEquals(world:paid("tcLandRent"), 1200)
end)

test("a term is paid for exactly, however far time jumps", function()
    local world = setup()
    world:lease(1)
    world:monthsPass(50)
    assertEquals(world:paid("tcLandRent"), 12 * 200)
    assertEquals(world.leases:getLease(LEASED), nil)
end)

test("the forecast has the rent of the months still to pay, a renewal's at its own rent", function()
    local world = setup()
    local lease = world:lease(1)
    assertEquals(world.leases:getForecastForPeriod(1, 10), 0, "paid")
    assertEquals(world.leases:getForecastForPeriod(1, 11), 200)
    assertEquals(world.leases:getForecastForPeriod(1, 22), 0, "over")
    assertEquals(world.leases:getForecastForPeriod(2, 11), 0, "another farm's")
    lease.nextEnd, lease.nextRent = 34, 300
    assertEquals(world.leases:getForecastForPeriod(1, 21), 200)
    assertEquals(world.leases:getForecastForPeriod(1, 22), 300)
    assertEquals(world.leases:getForecastForPeriod(1, 34), 0)
end)

test("what stops a lease, and nothing's paid or handed over", function()
    local function refused(expected, prepare, farmlandId, years)
        local world = setup()
        prepare(world, g_currentMission.TheContractor)
        assertEquals(world.leases:handleRequest(1, "lease", farmlandId or LEASED, years or 1), expected)
        assertEquals(#world.payments, 0, expected)
        assertEquals(world.leases:getLease(farmlandId or LEASED), nil, expected)
    end
    refused("noCompany", function(world) world.noCompany = true end)
    refused("off", function(_, tc) tc.Settings:set("landRentPerAcre", 0) end)
    refused("owned", function(world) world.owners[LEASED] = 2 end)
    refused("noLandlord", function() end, 6)
    refused("relationship", function(_, tc) tc.Relationships:applyScore(1, 2, -20) end)
    refused("buildings", function(world) world.yardOn = LEASED end)
    refused("buildings", function(world) world.buildingsOn = LEASED end)
    refused("inUse", function(world) world.isMissionRunning = true end)
    refused("cantAfford", function(world) world.balances[1] = 199 end)
    refused("badTerm", function() end, LEASED, 2)
    refused("badTerm", function() end, LEASED, 0)
end)

test("a job taken on refuses the lease, on any of the farmland's fields; an offer's withdrawn", function()
    local world = setup()
    world:addJob(5, 7, TheContractorJob.STATE.ACCEPTED)
    assertEquals(world.leases:handleRequest(1, "lease", OTHER_FIELD_FARMLAND, 1), "inUse")

    world = setup()
    world:addJob(5, 7, TheContractorJob.STATE.OFFERED)
    assertTrue(g_currentMission.TheContractor.Jobs:isFieldProtected(7), "an offer still keeps other work off")
    world:lease(1, OTHER_FIELD_FARMLAND)
    assertEquals(#world.ended, 1)
    assertEquals(world.ended[1].jobId, 5)
    assertEquals(world.ended[1].state, TheContractorJob.STATE.DECLINED)
    assertEquals(world.ended[1].reason, TheContractorRelationships.DECLINE_REASON.LAND_SOLD)
end)

test("the record's there before the land changes hands, and gone before it goes back", function()
    local world = setup()
    local seen = {}
    g_messageCenter:subscribe(MessageType.FARMLAND_OWNER_CHANGED, function(_, farmlandId)
        table.insert(seen, world.leases:getLease(farmlandId) ~= nil)
    end, {})
    world:lease(1)
    world.leases:handleRequest(1, "end", LEASED)
    assertEquals(seen[1], true)
    assertEquals(seen[2], false)
end)

test("at the end it goes back to the same farmer, not the one 110's rule would pick", function()
    local world = setup()
    world:lease(1)
    -- Bob's far under his target acres, so free land here is his by the rule.
    world:monthsPass(12)
    assertEquals(world.owners[LEASED], 0)
    assertEquals(world:holderId(LEASED), 2)
    assertEquals(world.notices, 1)
    -- The clients hear who has it before it's free.
    local landAt, removedAt
    for i, event in ipairs(world.events) do
        if event.landOf == 2 then
            landAt = i
        elseif event.kind == TCLandLeaseEvent.KIND.REMOVED then
            removedAt = i
        end
    end
    assertTrue(landAt < removedAt)
end)

test("the landlord writes once, two months before, and the message goes with the lease", function()
    local world = setup()
    world:lease(1)
    local inbox = g_currentMission.TheContractor.Inbox
    world:monthsPass(9)
    assertEquals(#inbox:getMessages(1), 0)
    world:monthsPass(1)
    world:monthsPass(1)
    local messages = inbox:getMessages(1)
    assertEquals(#messages, 1)
    assertEquals(messages[1].payload.farmerId, 2)
    world:monthsPass(1)
    assertEquals(#inbox:getMessages(1), 0)
end)

test("renewing opens two months before the end and starts its rent with its term", function()
    local world = setup()
    local lease = world:lease(1)
    world:monthsPass(9)
    assertEquals(world.leases:handleRequest(1, "renew", LEASED, 3), "cantRenew", "too early")
    world:monthsPass(1)
    world.fields[LEASED].areaHa = world.fields[LEASED].areaHa * 2
    assertEquals(world.leases:handleRequest(1, "renew", LEASED, 3), nil)
    assertEquals(#g_currentMission.TheContractor.Inbox:getMessages(1), 0, "its message has gone")
    assertEquals(world.leases:handleRequest(1, "renew", LEASED, 1), "cantRenew", "once only")

    local before = world:paid("tcLandRent")
    world:monthsPass(1)
    assertEquals(world:paid("tcLandRent") - before, 200, "the old term's last month")
    world:monthsPass(1)
    assertEquals(world:paid("tcLandRent") - before, 600, "the new term's first")
    assertEquals(lease.endPeriod, 10 + 12 + 36)
    assertEquals(lease.nextEnd, nil)
    assertEquals(world.owners[LEASED], 1, "it never changed hands")
end)

test("with the setting off a lease carries on but can't be renewed", function()
    local world = setup()
    world:lease(1)
    g_currentMission.TheContractor.Settings:set("landRentPerAcre", 0)
    world:monthsPass(10)
    assertEquals(world:paid("tcLandRent"), 11 * 200)
    assertEquals(world.leases:handleRequest(1, "renew", LEASED, 1), "off")
end)

test("ending early costs three months, or what's left", function()
    local world = setup()
    world:lease(1)
    world.leases:handleRequest(1, "end", LEASED)
    assertEquals(world:paid("tcLandRent"), 200 + 600)
    assertEquals(world:holderId(LEASED), 2)

    world = setup()
    world:lease(1)
    world:monthsPass(10)
    world.leases:handleRequest(1, "end", LEASED)
    assertEquals(world:paid("tcLandRent"), 12 * 200, "only the last month was left")
end)

test("buying it costs its price and the land never changes hands", function()
    local world = setup()
    world:lease(1)
    assertEquals(world.leases:handleRequest(1, "buy", LEASED), "cantAfford")
    world.balances[1] = 120000
    local changes = 0
    g_messageCenter:subscribe(MessageType.FARMLAND_OWNER_CHANGED, function() changes = changes + 1 end, {})
    assertEquals(world.leases:handleRequest(1, "buy", LEASED), nil)
    assertEquals(world:paid("fieldBuy"), 120000)
    assertEquals(changes, 0)
    assertEquals(world.owners[LEASED], 1)
    assertEquals(world.leases:getLease(LEASED), nil)
    assertEquals(Farm.getEquity(world.farmObjects[1]), 120000, "and counts towards a loan now")
end)

test("only the farm leasing it can do anything with a lease", function()
    local world = setup()
    world:lease(1)
    world.balances[2] = 1000000
    for _, action in ipairs({ "renew", "buy", "end" }) do
        assertEquals(world.leases:handleRequest(2, action, LEASED, 1), "notLeased")
    end
    assertEquals(world.leases:getLease(LEASED).farmId, 1)
end)

test("the server goes by the player's own farm and permission", function()
    local world = setup()
    local allowed = true
    g_currentMission.getPlayerByConnection = function() return { farmId = 2 } end
    g_currentMission.getHasPlayerPermission = function(_, permission, _, farmId)
        return allowed and permission == "farmManager" and farmId == 2
    end
    local answers = {}
    local connection = { getIsServer = function() return false end,
        sendEvent = function(_, event) table.insert(answers, event) end }
    local function request()
        local stream = world:newStream()
        TCLandLeaseEvent.newRequest("lease", LEASED, 1):writeStream(stream)
        TCLandLeaseEvent.emptyNew():readStream(stream, connection)
    end
    allowed = false
    request()
    assertEquals(answers[1].problem, "noPermission")
    assertEquals(world.leases:getLease(LEASED), nil)
    allowed = true
    request()
    assertEquals(answers[2].problem, nil)
    assertEquals(world.leases:getLease(LEASED).farmId, 2)
end)

test("a landlord who retires is followed by their successor", function()
    local world = setup()
    world:lease(1)
    local farmers = g_currentMission.TheContractor.Farmers
    farmers:applyRetirement(2, { id = 9, name = "Amy", farmlandIds = farmers.people[2].farmlandIds,
        targetAcres = 1 }, 10)
    assertEquals(world.leases:getLandlord(LEASED).id, 9)
    world.leases:handleRequest(1, "end", LEASED)
    assertEquals(world:holderId(LEASED), 9)
end)

test("a new land split gives every lease a landlord from it", function()
    local world = setup()
    world:lease(1)
    local farmers = g_currentMission.TheContractor.Farmers
    farmers.people[2], farmers.people[3] = nil, nil
    farmers.people[11] = { id = 11, name = "New", farmlandIds = { 1, 3 }, targetAcres = 10 }
    farmers.people[12] = { id = 12, name = "Far", farmlandIds = { 5 }, targetAcres = 10 }
    world.leases:repickLandlords()
    assertTrue(world.leases:getLandlord(LEASED) ~= nil)
    local landlordId = world.leases:getLease(LEASED).landlordId
    world.leases:handleRequest(1, "end", LEASED)
    assertEquals(world:holderId(LEASED), landlordId)
end)

test("a deleted farm's land goes back to its landlord, whichever of us or vanilla frees it first", function()
    local world = setup()
    world:lease(1)
    g_farmlandManager:setLandOwnership(LEASED, 0)
    assertEquals(world:holderId(LEASED), 2, "vanilla first")
    assertEquals(world.leases:getLease(LEASED), nil)
    world.leases:forgetFarm(1)
    assertEquals(world:holderId(LEASED), 2)

    world = setup()
    world:lease(1)
    world.leases:forgetFarm(1)
    g_farmlandManager:setLandOwnership(LEASED, 0)
    assertEquals(world:holderId(LEASED), 2, "ours first")
    assertEquals(world.leases:getLease(LEASED), nil)
end)

test("a landlord is the farm's neighbour, wherever their land is", function()
    local world = setup()
    world:lease(1)
    local ann = g_currentMission.TheContractor.Farmers:getPerson(2)
    assertTrue(TheContractorFarmers.isFarmNeighbour(ann, {}, 1))
    assertTrue(not TheContractorFarmers.isFarmNeighbour(ann, {}, 2))
end)

test("leased land can't be sold, and land that's owned still can", function()
    local world = setup()
    world:lease(1)
    local toServer = { getIsServer = function() return false end }
    FarmlandStateEvent.run({ id = LEASED, farmId = 0 }, toServer)
    assertEquals(#world.soldFarmlands, 0)
    FarmlandStateEvent.run({ id = 5, farmId = 0 }, toServer)
    assertEquals(world.soldFarmlands[1], 5)
end)

test("leased land isn't borrowed against", function()
    local world = setup()
    world.owners[6] = 1
    world:lease(1)
    assertEquals(Farm.getEquity(world.farmObjects[1]), 120000)
end)

test("nothing's built on leased land, but work there goes on", function()
    local world = setup()
    world:lease(1)
    -- Farmland 2 is x 200 to 300.
    assertTrue(not FarmlandManager.getIsOwnedByFarmAlongLine({}, 1, 150, 0, 350, 0), "right across it")
    assertTrue(not FarmlandManager.getIsOwnedByFarmAlongLine({}, 1, 250, 0, 250, 0), "a point on it")
    assertTrue(FarmlandManager.getIsOwnedByFarmAlongLine({}, 1, 110, 0, 190, 0), "beside it")
    assertTrue(not Landscaping.isModificationAreaOnOwnedLand(195, 0, 10, 1), "a brush over its edge")
    assertTrue(Landscaping.isModificationAreaOnOwnedLand(150, 0, 10, 1))
    assertTrue(not AccessHandler.canFarmAccessLand({}, 1, 250, 0, true), "construction's own check")
    assertTrue(AccessHandler.canFarmAccessLand({}, 1, 250, 0), "anyone else's")
end)

local function assertSameLease(actual, expected)
    for _, key in ipairs({ "farmlandId", "farmId", "landlordId", "rent", "startPeriod", "endPeriod", "paidUntil",
        "nextEnd", "nextRent", "owed", "missedMonths" }) do
        assertEquals(actual[key], expected[key], key)
    end
end

test("a lease comes back from the save, and one whose land has gone doesn't", function()
    local world = setup()
    local lease = world:lease(1)
    lease.nextEnd, lease.nextRent, lease.noticed = 34, 250, true
    lease.owed, lease.missedMonths, lease.hasMissed = 400.5, 2, true
    world:lease(5, 4)
    local xmlFile = {}
    world.leases:saveToXmlFile(xmlFile)

    local loaded = TheContractorLandLeases.new()
    loaded:loadFromXMLFile(xmlFile)
    world.owners[4] = 0
    loaded:checkLoaded()
    assertSameLease(loaded:getLease(LEASED), lease)
    assertEquals(loaded:getLease(LEASED).noticed, true)
    assertEquals(loaded:getLease(LEASED).hasMissed, true)
    assertEquals(loaded:getLease(LEASED).years, 1)
    assertEquals(loaded:getLease(4), nil)
    assertEquals(world.farmObjects[1].loanUpdates, 1)
end)

test("a client joining gets the leases, before or after who owns what", function()
    local world = setup()
    local lease = world:lease(1)
    lease.nextEnd, lease.nextRent = 34, 250
    lease.owed, lease.missedMonths = 400.5, 2
    local stream = world:newStream()
    world.leases:writeInitialClientState(stream)
    world.leases:writeInitialClientState(stream)

    local tc = g_currentMission.TheContractor
    g_currentMission.getIsServer = function() return false end
    for _, ownersFirst in ipairs({ true, false }) do
        world.owners = {}
        tc.LandLeases = TheContractorLandLeases.new()
        if ownersFirst then
            g_farmlandManager:setLandOwnership(LEASED, 1, true)
        end
        tc.LandLeases:readInitialClientState(stream)
        if not ownersFirst then
            g_farmlandManager:setLandOwnership(LEASED, 1, true)
        end
        assertSameLease(tc.LandLeases:getLease(LEASED), lease)
        assertEquals(world.owners[LEASED], 1)
        assertEquals(Farm.getEquity(world.farmObjects[1]), 0)
    end
end)

test("the server's events do the same on a client", function()
    local world = setup()
    local lease = world:lease(1)
    local fromServer = { getIsServer = function() return true end }
    local function send(event)
        local stream = world:newStream()
        event:writeStream(stream)
        TCLandLeaseEvent.emptyNew():readStream(stream, fromServer)
    end
    world.owners = {}
    world.leases.leases = {}
    send(TCLandLeaseEvent.newState(lease))
    assertSameLease(world.leases:getLease(LEASED), lease)
    assertEquals(world.owners[LEASED], 1)
    send(TCLandLeaseEvent.newRemoved(LEASED, true))
    assertEquals(world.leases:getLease(LEASED), nil)
    assertEquals(world.owners[LEASED], 0)
end)
