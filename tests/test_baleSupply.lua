-- 236: bale supply agreements on their own. Each fill type's season (the
-- first window, a year on or a quarter on), the terms a farmer asks, the
-- price fixed when agreed, a window's deadline, the offer's message args, a
-- farmer gone or fallen out, a retirement, a deleted farm, the request and
-- state events, and the save and the initial client state. The real
-- BaleSupply, Relationships and calendar, with YardBales, Jobs, Farmers and
-- the Inbox faked (test_yardBalesFlow.lua runs it with the real ones).

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    Environment = { PERIODS_IN_YEAR = 12 }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    for month = 1, 12 do
        world.texts["ui_month" .. month] = "Month " .. month
    end
    world:addFillType("STRAW", "Straw")
    world:addFillType("DRYGRASS_WINDROW", "Hay")
    world:addFillType("SILAGE", "Silage")
    g_currentMission.environment = { currentYear = 1, currentPeriod = 4, currentDayInPeriod = 1, daysPerPeriod = 3,
        plannedDaysPerPeriod = 3, currentMonotonicDay = 10 }

    world:load("src/util/TCCalendar.lua")
    world:load("src/business/BaleSupply.lua")
    world:load("src/events/TCBaleSupplyEvent.lua")
    world:load("src/events/TCBaleSupplyStateEvent.lua")
    TCRelationshipChangedEvent = { new = function() return {} end }

    local tc = g_currentMission.TheContractor
    world:addRelationships()
    world.people = { [4] = { id = 4, name = "Tom", farmlandIds = { 4 } } }
    tc.Farmers = { getPerson = function(_, id) return world.people[id] end }
    world.messages = {}
    tc.Inbox = {
        registerMessageKind = function(_, kind, definition) world.kind = definition end,
        postMessage = function(_, farmId, kind, titleKey, bodyKey, args, actions, payload, expiresInDays)
            table.insert(world.messages, { id = #world.messages + 1 + (world.removed or 0), farmId = farmId, kind = kind, titleKey = titleKey, bodyKey = bodyKey,
                args = args, actions = actions, payload = payload or {}, expiresInDays = expiresInDays })
        end,
        getMessages = function() return world.messages end,
        getMessage = function(_, id)
            for _, message in ipairs(world.messages) do
                if message.id == id then
                    return message
                end
            end
            return nil
        end,
        removeMessage = function(_, id)
            for i, message in ipairs(world.messages) do
                if message.id == id then
                    table.remove(world.messages, i)
                    return
                end
            end
        end,
    }
    -- 124's: the rate a litre on the day, and a delivery's order made a job.
    world.rate = 0.2
    world.orders = {}
    world.jobs = {}
    TheContractorYardBales = {
        CALL_OUT_FEE = 250,
        CONSOLE_FILL_TYPES = { straw = "STRAW", hay = "DRYGRASS_WINDROW", silage = "SILAGE" },
        getBasePricePerLiter = function() return world.rate end,
        getBasePrice = function(liters, rate) return math.floor(liters * rate + 250 + 0.5) end,
        getOpenJobs = function() return {}, world.busy or {}, {} end,
    }
    TheContractorFieldBreakdowns = { getUsableYard = function() return 50 end }
    tc.YardBales = {
        createOrderJob = function(_, farmId, farmer, data, deadlineDay)
            table.insert(world.orders, { farmId = farmId, farmerId = farmer.id, data = data, deadlineDay = deadlineDay })
            local job = { id = 100 + #world.orders, farmId = farmId, state = "offered", deadlineDay = deadlineDay,
                isTerminal = function(self) return self.state == "completed" or self.state == "missed" end }
            world.jobs[job.id] = job
            return job
        end,
    }
    TheContractorJob = { STATE = { OFFERED = "offered", ACCEPTED = "accepted", COMPLETED = "completed",
        MISSED = "missed" } }
    tc.Jobs = {
        getJob = function(_, farmId, jobId) return world.jobs[jobId] end,
        transitionJobState = function(_, farmId, jobId, state) world.jobs[jobId].state = state end,
    }
    world.earned = {}
    tc.Goodwill = { earn = function(_, farmId, farmer, amount, reason)
        table.insert(world.earned, { amount = amount, reason = reason })
    end }
    world.broadcasts = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.broadcasts, event) end }

    tc.BaleSupply = TheContractorBaleSupply.new()
    tc.BaleSupply:register(tc.Inbox)
    return world, tc, tc.BaleSupply
end

local S = function() return TheContractorBaleSupply end

local function terms(fillTypeName)
    local schedule = S().SCHEDULES[fillTypeName]
    return { fillTypeName = fillTypeName, baleSize = 4000, baleCount = 20, deliveries = 3, pricePerLiter = 0.2,
        windowPeriods = schedule.windowPeriods, cadencePeriods = schedule.cadencePeriods }
end

local function setPeriodIndex(periodIndex)
    local environment = g_currentMission.environment
    environment.currentYear = math.floor((periodIndex - 1) / 12) + 1
    environment.currentPeriod = (periodIndex - 1) % 12 + 1
end

test("seasons: hay and straw's next window after this month, a year on if it's passed; silage a quarter on", function()
    setup()
    local schedules = S().SCHEDULES
    -- Hay's July and August (periods 5-6), straw's August to October (6-8).
    assertEquals(S().getFirstWindow(schedules.DRYGRASS_WINDROW, 4), 5)
    assertEquals(S().getFirstWindow(schedules.DRYGRASS_WINDROW, 5), 17, "agreed in its month: next year's")
    assertEquals(S().getFirstWindow(schedules.STRAW, 7), 18)
    assertEquals(S().getFirstWindow(schedules.STRAW, 12 + 3), 12 + 6)
    assertEquals(S().getFirstWindow(schedules.SILAGE, 4), 7)
    -- Never monthly (the user's call).
    for _, schedule in pairs(schedules) do
        assertTrue(schedule.cadencePeriods >= 3)
        assertTrue(schedule.windowPeriods <= schedule.cadencePeriods)
    end
end)

test("the terms: the delivery's bale size, counts and deliveries in the schedule's ranges, today's rate", function()
    local world = setup()
    for _, fillTypeName in ipairs({ "STRAW", "DRYGRASS_WINDROW", "SILAGE" }) do
        local schedule = S().SCHEDULES[fillTypeName]
        for _, roll in ipairs({ 0, 0.5, 0.9999 }) do
            local picked = S().pickTerms({ fillTypeName = fillTypeName, baleSize = 2400 }, function() return roll end)
            assertEquals(picked.baleSize, 2400)
            assertTrue(picked.baleCount >= schedule.baleCounts[1] and picked.baleCount <= schedule.baleCounts[2])
            assertTrue(picked.deliveries >= schedule.deliveries[1] and picked.deliveries <= schedule.deliveries[2])
            assertEquals(picked.cadencePeriods, schedule.cadencePeriods)
            assertEquals(picked.windowPeriods, schedule.windowPeriods)
        end
        assertEquals(S().pickTerms({ fillTypeName = fillTypeName, baleSize = 2400 }, function() return 0 end).baleCount,
            schedule.baleCounts[1])
        assertEquals(S().pickTerms({ fillTypeName = fillTypeName, baleSize = 2400 },
            function() return 0.9999 end).baleCount, schedule.baleCounts[2])
    end
    world.rate = 0.31
    assertNear(S().pickTerms({ fillTypeName = "STRAW", baleSize = 2400 }, math.random).pricePerLiter, 0.31, 0.0001)
    assertEquals(S().pickTerms({ fillTypeName = "WHEAT", baleSize = 2400 }, math.random), nil)
end)

test("the price is fixed when agreed: the market moving after changes no delivery", function()
    local world, tc, supply = setup()
    local agreement = supply:addAgreement(1, 4, terms("STRAW"))
    local before = S().getDeliveryPrice(agreement)
    assertEquals(before, 20 * 4000 * 0.2 + 250)
    world.rate = 0.5
    assertEquals(S().getDeliveryPrice(agreement), before)
    setPeriodIndex(agreement.nextPeriodIndex)
    supply:onDayChanged()
    assertNear(world.orders[1].data.pricePerLiter, 0.2, 0.0001, "the delivery's at the agreed rate")
end)

test("a delivery's made as its window opens, due at the window's last day, accepted, held", function()
    local world, tc, supply = setup()
    local agreement = supply:addAgreement(1, 4, terms("STRAW"))
    assertEquals(agreement.nextPeriodIndex, 6)
    supply:onDayChanged()
    assertEquals(#world.orders, 0, "month 4: not yet")
    setPeriodIndex(6)
    supply:onDayChanged()
    assertEquals(#world.orders, 1)
    local order = world.orders[1]
    assertEquals(order.data.supplyId, agreement.id)
    assertEquals(order.data.baleCount, 20)
    -- Straw's three months, from today's day 1 of month 6 at 3 days a month:
    -- the last day of month 8.
    assertEquals(order.deadlineDay, 10 + 3 * 3 - 1)
    assertEquals(agreement.jobId, 101)
    assertEquals(world.jobs[101].state, TheContractorJob.STATE.ACCEPTED)
    supply:onDayChanged()
    assertEquals(#world.orders, 1, "one delivery a window")

    -- Made late in the window, it still gets a couple of days.
    local late = supply:addAgreement(1, 5, terms("SILAGE"))
    g_currentMission.environment.currentDayInPeriod = 3
    assertEquals(S().getDeadlineDay(late) - 10 >= S().MIN_DUE_DAYS, true)
end)

test("settled: kept earns goodwill, missed counts, a delivery taken back counts neither; on to the next window", function()
    local world, tc, supply = setup()
    tc.Relationships:applyScore(1, 4, 40)
    local agreement = supply:addAgreement(1, 4, terms("SILAGE"))
    local first = agreement.nextPeriodIndex
    setPeriodIndex(first)
    supply:onDayChanged()
    world.jobs[agreement.jobId].state = TheContractorJob.STATE.COMPLETED
    supply:onDayChanged()
    assertEquals(world.earned[1].reason, "supplyKept")
    assertEquals(agreement.deliveriesLeft, 2)
    assertEquals(agreement.nextPeriodIndex, first + 3)
    assertEquals(agreement.jobId, nil)

    setPeriodIndex(first + 3)
    supply:onDayChanged()
    world.jobs[agreement.jobId] = nil
    supply:onDayChanged()
    assertEquals(agreement.misses, 0, "taken back: not the farm's miss")
    assertEquals(agreement.deliveriesLeft, 1)
    assertEquals(#world.earned, 1)
end)

test("a farmer gone ends it quietly; one who's fallen out ends it with a word", function()
    local world, tc, supply = setup()
    local agreement = supply:addAgreement(1, 4, terms("STRAW"))
    world.people[4] = nil
    supply:onDayChanged()
    assertEquals(supply:getAgreement(agreement.id), nil)
    assertEquals(#world.messages, 0)
    assertTrue(world.broadcasts[#world.broadcasts].removed)

    world.people[4] = { id = 4, name = "Tom" }
    local again = supply:addAgreement(1, 4, terms("STRAW"))
    tc.Relationships:applyScore(1, 4, TheContractorRelationships.REFUSES_BELOW - 1)
    supply:onDayChanged()
    assertEquals(supply:getAgreement(again.id), nil)
    assertEquals(world.messages[1].titleKey, "tc_baleSupply_endedTitle")
    assertEquals(world.messages[1].payload.farmerId, 4)
end)

test("the messages' args: an offer's terms and the farmer, an end's fill type and the farmer", function()
    local world, tc, supply = setup()
    supply:postOffer(1, world.people[4], terms("DRYGRASS_WINDROW"))
    local offer = world.messages[1]
    assertEquals(offer.kind, S().MESSAGE_KIND)
    assertTrue(world.kind.fromFarmer)
    local args = S().getMessageArgs(offer)
    assertEquals(#args, 6)
    assertEquals(args[2], 20)
    assertEquals(args[6], "Tom", "the farmer's name as it is now")
    world.people[4].name = "Tom Hargreaves"
    assertEquals(S().getMessageArgs(offer)[6], "Tom Hargreaves")
    assertEquals(#S().getMessageArgs({ payload = { farmerId = 4, fillTypeName = "STRAW" } }), 2)
end)

test("agreeing makes the agreement once; a second offer agreed with the same farmer makes none", function()
    local world, tc, supply = setup()
    supply:postOffer(1, world.people[4], terms("STRAW"))
    supply:postOffer(1, world.people[4], terms("STRAW"))
    world.kind.onAction(1, world.messages[1], S().ACTION.AGREE)
    world.kind.onAction(1, world.messages[2], S().ACTION.AGREE)
    assertEquals(#supply:getAgreements(1), 1)
    assertTrue(supply:getAgreementWith(1, 4) ~= nil)
    assertEquals(supply:getAgreementWith(2, 4), nil, "farm-scoped")
end)

test("the cancel request: only the farm's own, at a knock to the relationship", function()
    local world, tc, supply = setup()
    tc.Relationships:applyScore(1, 4, 30)
    local agreement = supply:addAgreement(1, 4, terms("STRAW"))
    TCBaleSupplyEvent.new(2, agreement.id):run()
    assertTrue(supply:getAgreement(agreement.id) ~= nil, "another farm's request is refused")
    TCBaleSupplyEvent.new(1, agreement.id):run()
    assertEquals(supply:getAgreement(agreement.id), nil)
    assertEquals(tc.Relationships:getScore(1, 4), 30 - S().CANCEL_LOSS)
    assertEquals(#world.messages, 0, "no message: the farm called it off")
end)

test("a retirement hands the agreement on; a deleted farm's are forgotten", function()
    local world, tc, supply = setup()
    local mine = supply:addAgreement(1, 4, terms("STRAW"))
    local theirs = supply:addAgreement(2, 4, terms("SILAGE"))
    supply:replacePerson(4, 9)
    assertEquals(mine.farmerId, 9)
    assertEquals(theirs.farmerId, 9)
    supply:forgetFarm(1)
    assertEquals(supply:getAgreement(mine.id), nil)
    assertTrue(supply:getAgreement(theirs.id) ~= nil)
end)

test("agreements go through the save, the initial client state and the state event", function()
    local world, tc, supply = setup()
    local agreement = supply:addAgreement(1, 4, terms("STRAW"))
    agreement.jobId, agreement.misses = 77, 1
    supply:addAgreement(2, 4, terms("SILAGE"))

    local xmlFile = {}
    supply:saveToXmlFile(xmlFile)
    local loaded = TheContractorBaleSupply.new()
    loaded:loadFromXMLFile(xmlFile)
    local stream = world:newStream()
    supply:writeInitialClientState(stream)
    local joined = TheContractorBaleSupply.new()
    joined:readInitialClientState(stream)

    for _, copy in ipairs({ loaded, joined }) do
        local got = copy:getAgreement(agreement.id)
        assertEquals(got.farmId, 1)
        assertEquals(got.farmerId, 4)
        assertEquals(got.fillTypeName, "STRAW")
        assertEquals(got.baleCount, 20)
        assertNear(got.pricePerLiter, 0.2, 0.0001)
        assertEquals(got.nextPeriodIndex, agreement.nextPeriodIndex)
        assertEquals(got.windowPeriods, 3)
        assertEquals(got.cadencePeriods, 12)
        assertEquals(got.deliveriesLeft, 3)
        assertEquals(got.misses, 1)
        assertEquals(got.jobId, 77)
        assertEquals(#copy:getAgreements(2), 1)
    end
    assertEquals(loaded.nextId, supply.nextId, "ids carry on")

    local client = TheContractorBaleSupply.new()
    g_currentMission.TheContractor.BaleSupply = client
    local event = world:newStream()
    TCBaleSupplyStateEvent.new(agreement, false):writeStream(event)
    TCBaleSupplyStateEvent.emptyNew():readStream(event)
    assertEquals(client:getAgreement(agreement.id).jobId, 77)
    local gone = world:newStream()
    TCBaleSupplyStateEvent.new(agreement, true):writeStream(gone)
    TCBaleSupplyStateEvent.emptyNew():readStream(gone)
    assertEquals(client:getAgreement(agreement.id), nil)
end)

-- Agreeing in the dialog, and renewals --------------------------------------------------

test("the dialog's bale counts: the schedule's least up to a fifth over the ask, the ask among them", function()
    setup()
    local schedule = S().SCHEDULES.STRAW
    local choices = S().getCountChoices("STRAW", 25)
    assertEquals(choices[1], schedule.baleCounts[1])
    assertEquals(choices[#choices], 30, "25 and a fifth over")
    assertEquals(S().getCountChoices("STRAW", 40)[#S().getCountChoices("STRAW", 40)], 48, "past the schedule's most")
    local hasAsk = false
    for i, count in ipairs(choices) do
        hasAsk = hasAsk or count == 25
        if i > 1 then
            assertTrue(count > choices[i - 1], "ascending, no repeats")
        end
    end
    assertTrue(hasAsk, "an odd ask is offered too")
    assertTrue(S().isValidCount("STRAW", 25, 25))
    assertTrue(S().isValidCount("STRAW", 30, 25))
    assertTrue(not S().isValidCount("STRAW", 31, 25), "more than a fifth over")
    assertTrue(S().isValidCount("STRAW", schedule.baleCounts[1], 25), "fewer's fine")
    assertTrue(not S().isValidCount("STRAW", schedule.baleCounts[1] - 1, 25))
    assertTrue(not S().isValidCount("STRAW", 20.5, 25))
    assertTrue(not S().isValidCount("WHEAT", 20, 20))
    assertEquals(#S().getCountChoices("WHEAT", 20), 0)
end)

test("Agree opens the dialog on this machine (nothing sent); Decline goes to the server", function()
    local world, tc, supply = setup()
    local shown = {}
    TCBaleSupplyDialog = { show = function(message) table.insert(shown, message) end }
    supply:postOffer(1, world.people[4], terms("STRAW"))
    local offer = world.messages[1]
    assertTrue(world.kind.onClientAction(offer, S().ACTION.AGREE))
    assertEquals(shown[1], offer)
    assertTrue(not world.kind.onClientAction(offer, S().ACTION.DECLINE))
    assertTrue(not world.kind.onClientAction({ payload = { farmerId = 4 } }, S().ACTION.AGREE), "not an offer")
    TCBaleSupplyDialog = nil
end)

test("agreed at the dialog's count: checked on the server, the offer taken down, the farmer's rate kept", function()
    local world, tc, supply = setup()
    supply:postOffer(1, world.people[4], terms("STRAW"))
    local offer = world.messages[1]
    assertTrue(not supply:requestAgree(2, offer.id, 30), "another farm's")
    assertTrue(not supply:requestAgree(1, offer.id, 25), "over a fifth more than the 20 asked")
    assertEquals(#supply:getAgreements(1), 0)

    local stream = world:newStream()
    TCBaleSupplyEvent.newAgree(1, offer.id, 24):writeStream(stream)
    TCBaleSupplyEvent.emptyNew():readStream(stream)
    local agreement = supply:getAgreements(1)[1]
    assertTrue(agreement ~= nil)
    assertEquals(agreement.baleCount, 24)
    assertNear(agreement.pricePerLiter, 0.2, 0.0001, "the price is the farmer's")
    assertEquals(#world.messages, 0, "the offer's gone")
    assertEquals(S().getDeliveryPrice(agreement), 24 * 4000 * 0.2 + 250, "more bales pay more")
end)

local function finishAgreement(world, supply)
    local agreement = supply:addAgreement(1, 4, terms("SILAGE"))
    agreement.deliveriesLeft = 1
    setPeriodIndex(agreement.nextPeriodIndex)
    supply:onDayChanged()
    world.jobs[agreement.jobId].state = TheContractorJob.STATE.COMPLETED
    supply:onDayChanged()
    return agreement
end

test("kept to the end: a renewal offer (same bales, today's rate) in place of the thanks", function()
    local world, tc, supply = setup()
    supply.forceRenewal = true
    world.rate = 0.35
    local agreement = finishAgreement(world, supply)
    assertEquals(supply:getAgreement(agreement.id), nil)
    assertEquals(#world.messages, 1)
    local renewal = world.messages[1]
    assertEquals(renewal.titleKey, "tc_baleSupply_renewTitle")
    assertTrue(renewal.payload.renewal)
    assertEquals(renewal.payload.baleCount, 20)
    assertEquals(renewal.payload.fillTypeName, "SILAGE")
    assertNear(renewal.payload.pricePerLiter, 0.35, 0.0001, "a new deal, at today's rate")
    assertEquals(#S().getMessageArgs(renewal), 6)
end)

test("no renewal on the roll, or from a farmer on poor terms: the thanks instead", function()
    local world, tc, supply = setup()
    supply.forceRenewal = false
    finishAgreement(world, supply)
    assertEquals(world.messages[1].titleKey, "tc_baleSupply_finishedTitle")

    local world2, tc2, supply2 = setup()
    supply2.forceRenewal = true
    tc2.Relationships:applyScore(1, 4, -30)
    finishAgreement(world2, supply2)
    assertEquals(world2.messages[1].titleKey, "tc_baleSupply_finishedTitle")
end)
