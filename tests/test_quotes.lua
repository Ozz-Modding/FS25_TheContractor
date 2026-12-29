-- 214: one quote for every priced job (TheContractorQuotes): the stepper's
-- shares, the bands a price falls in, the reputation and relationship it
-- brings, an offer's hidden numbers (what the customer expects, their
-- ceiling, the read of them, frugality, urgency), and the flow through the
-- real Jobs: a quote agreed or refused, a plain accept at the going rate,
-- the stream and save, an old save's haggling, and the console.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    TheContractorJobGeneration = {
        JOB_TYPES = { plow = {}, fallenTree = { fixedPrice = true } },
        getOperationSkill = function() return nil end,
        getFruitTypeIndexByName = function() return nil end,
        getOperationSkillForCrop = function() return nil end,
    }
    TheContractorRepairContracts = {
        isWorkshopJob = function(job) return job.workshop ~= nil end,
        isBreakdownJob = function(job) return job.workshop ~= nil and job.workshop.kind == "breakdown" end,
        isReadyToQuote = function(job) return job.workshop ~= nil and job.workshop.inspected == true end,
        MIN_PRICE = 750,
    }
    TCFieldPreparation = { clearUpAfterJob = function() end }
    TCJobConsequences = {
        writeReports = function() end,
        readReports = function() return {} end,
        saveToXML = function() end,
        loadFromXML = function() end,
    }
    -- The other job kinds' save hooks: none of them here.
    local noSave = { saveToXML = function() end, loadFromXML = function() return nil end,
        saveJobToXML = function() end, loadJobFromXML = function() end }
    TCLotInspections, TCOwnJobPosting, TheContractorCropSpill = noSave, noSave, noSave
    TheContractorEmergencyRefuel, TheContractorYardBales, TheContractorYardHaul = noSave, noSave, noSave
    TheContractorYardPallets = noSave
    TheContractorYardAnimals = noSave
    TheContractorTransport = noSave
    TheContractorRoadsideVerges = noSave
    TCCropSilo = noSave
    world:load("src/util/TCVehicleIds.lua")
    TCJobStateChangedEvent = { new = function() return {} end }
    TCJobCreatedEvent = { new = function() return {} end }
    TCJobNegotiationUpdatedEvent = { new = function(job) return { job = job } end }
    TCRelationshipChangedEvent = { new = function() return {} end }
    world.events = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.events, event) end }
    Environment = { PERIODS_IN_YEAR = 12 }
    g_currentMission.environment = { currentMonotonicDay = 10, daysPerPeriod = 12, plannedDaysPerPeriod = 12,
        currentYear = 1, currentPeriod = 1, currentDayInPeriod = 1 }

    world:load("src/business/Job.lua")
    world:load("src/business/Jobs.lua")

    local tc = g_currentMission.TheContractor
    world.standing = 0.5
    tc.Reputation = { getStanding = function() return world.standing end }
    TCCalendar.getPeriodIndex = function() return 1 end
    g_fieldManager = { getFieldById = function() return nil end }
    tc.Inbox = { removeMessagesForJob = function() end, postMessage = function() end }
    tc.Jobs = TheContractorJobs.new()
    local relationships = world:addRelationships()
    -- Farmers: customer id -> frugality key.
    world.frugality = {}
    tc.Farmers = {
        getFrugality = function(_, customerId) return world.frugality[customerId] end,
        getCustomerIdForJob = function(_, job) return job.testCustomerId end,
    }
    -- The logbook's finished jobs.
    world.logEntries = {}
    TheContractorLogbook = { OUTCOME = { COMPLETED = "completed" } }
    tc.Logbook = { getJobEntries = function() return world.logEntries end }

    -- An offer from customer 5 (or customerId, 0 for nobody), due on day 20,
    -- its numbers fixed: expecting the going rate, paying up to 10% over it.
    function world:addOffer(id, customerId)
        local job = TheContractorJob.new(id, 1, "plow", 4, 1, 1, 1, 1000)
        customerId = customerId or 5
        job.customerId = customerId ~= 0 and customerId or nil
        job.deadlineDay = 20
        job.quote = { expectation = 0, ceiling = 0.10, read = -0.02, familiarity = "known", urgency = {} }
        tc.Jobs.jobsByFarm[1] = tc.Jobs.jobsByFarm[1] or {}
        tc.Jobs.jobsByFarm[1][id] = job
        return job
    end

    return world, tc, relationships
end

-- A random() that hands out the given values in turn, then repeats the last.
local function sequence(...)
    local values, i = { ... }, 0
    return function()
        i = math.min(i + 1, #values)
        return values[i]
    end
end

-- The stepper and the bands --------------------------------------------------------------------

test("the stepper runs from 15% under the going rate to 30% over in 2.5% steps", function()
    setup()
    local steps = TheContractorQuotes.getSteps()
    assertNear(steps[1], TheContractorQuotes.MIN_PERCENT, 0.0001)
    assertNear(steps[#steps], TheContractorQuotes.MAX_PERCENT, 0.0001)
    for i = 2, #steps do
        assertNear(steps[i] - steps[i - 1], TheContractorQuotes.STEP, 0.0001)
    end
    assertTrue(TheContractorQuotes.isStep(0) and TheContractorQuotes.isStep(0.125) and TheContractorQuotes.isStep(-0.15))
    assertTrue(not TheContractorQuotes.isStep(0.01), "between steps")
    assertTrue(not TheContractorQuotes.isStep(0.325), "past the top")
    assertTrue(not TheContractorQuotes.isStep(nil))
end)

test("a price is seen by how far it is over the customer's expectation", function()
    setup()
    local function band(over) return TheContractorQuotes.getBand(over).key end
    assertEquals(band(-0.1), "bargain")
    assertEquals(band(-0.05), "bargain", "Bargain's top")
    assertEquals(band(0), "fair")
    assertEquals(band(0.05), "fair", "Fair's top")
    assertEquals(band(0.075), "firm")
    assertEquals(band(0.175), "steep")
    assertEquals(band(0.25), "steep", "Steep's top")
    assertEquals(band(0.275), "ripOff")

    local world = setup()
    local job = world:addOffer(1)
    job.quote.read = 0.1
    assertEquals(TheContractorQuotes.getReadBand(job, 0.1).key, "fair", "read against the read, not the going rate")
end)

test("reputation by the share agreed: half as much again at the bottom, a loss at the top", function()
    setup()
    local factor = TheContractorQuotes.getReputationFactorFor
    assertNear(factor(-0.15), 1.5, 0.0001)
    assertNear(factor(-0.1), 1.35, 0.0001)
    assertNear(factor(-0.05), 1.2, 0.0001)
    assertNear(factor(0), 1, 0.0001)
    assertNear(factor(0.05), 1, 0.0001)
    assertNear(factor(0.1), 0.9, 0.0001)
    assertNear(factor(0.2), 0.6, 0.0001)
    assertNear(factor(0.3), -0.25, 0.0001)
    assertNear(factor(0.5), -0.25, 0.0001, "flat past the top")
    assertEquals(TheContractorQuotes.getReputationFactor({}), 1, "no quote: no change")
    assertEquals(TheContractorQuotes.getReputationFactor({ quote = {} }), 1, "nothing agreed: no change")
end)

test("the customer's opinion moves by the gap over what they expected, capped, with a little for a bargain", function()
    setup()
    local change = TheContractorQuotes.getRelationshipChange
    assertEquals(change(-0.05), TheContractorQuotes.RELATIONSHIP_GAIN)
    assertEquals(change(-0.04), 0)
    assertEquals(change(0.05), 0, "Fair costs nothing")
    assertEquals(change(0.075), -1)
    assertEquals(change(0.1), -2)
    assertEquals(change(0.5), -TheContractorQuotes.MAX_RELATIONSHIP_LOSS)
end)

-- An offer's numbers ------------------------------------------------------------------------------

test("Fair is always under the ceiling, and the read never flatters", function()
    local world, tc = setup()
    local job = world:addOffer(1)
    for _, roll in ipairs({ 0, 0.25, 0.5, 0.99 }) do
        TheContractorQuotes.setUpOffer(job, function() return roll end)
        local quote = job.quote
        assertTrue(quote.ceiling >= quote.expectation + TheContractorQuotes.HEADROOM_BASE - 1e-6, "Fair's top fits")
        assertTrue(TheContractorQuotes.isAcceptable(job, quote.expectation + 0.05), "a Fair quote is taken")
        assertTrue(quote.read <= quote.expectation + 1e-6, "never above the real one")
        assertTrue(quote.read >= quote.expectation - TheContractorQuotes.READ_OFFSET - 1e-6)
    end
end)

test("reputation, the relationship and frugality all move what a customer expects", function()
    local world, tc, relationships = setup()
    local function expects(customerId)
        local job = world:addOffer(customerId, customerId)
        TheContractorQuotes.setUpOffer(job, function() return 0.5 end)
        return job.quote.expectation
    end
    local base = expects(5)
    world.standing = 1
    assertNear(expects(5) - base, TheContractorQuotes.REPUTATION_SWING, 0.0001, "a prestigious name")
    world.standing = 0.5

    relationships:adjust(1, 6, 100)
    assertNear(expects(6) - base, TheContractorQuotes.RELATIONSHIP_SWING, 0.0001, "a friend")

    world.frugality[7], world.frugality[8] = "tight", "easyGoing"
    local tight, easy = expects(7), expects(8)
    assertNear(easy - tight, TheContractorQuotes.findFrugality("easyGoing").shift -
        TheContractorQuotes.findFrugality("tight").shift, 0.0001, "a farmer's own frugality")
end)

test("a field job due soon is urgent and has more headroom; one due later isn't", function()
    local world = setup()
    -- 12 days a month: a quarter is 3.
    local job = world:addOffer(1)
    job.deadlineDay = 13
    TheContractorQuotes.setUpOffer(job, function() return 0 end)
    assertEquals(table.concat(job.quote.urgency, ","), "deadline")
    assertNear(job.quote.ceiling - job.quote.expectation,
        TheContractorQuotes.HEADROOM_BASE + TheContractorQuotes.URGENCY_HEADROOM, 0.0001)

    job.deadlineDay = 14
    TheContractorQuotes.setUpOffer(job, function() return 0 end)
    assertEquals(#job.quote.urgency, 0)
    assertNear(job.quote.ceiling - job.quote.expectation, TheContractorQuotes.HEADROOM_BASE, 0.0001)

    g_currentMission.environment.daysPerPeriod = 1
    job.deadlineDay = 11
    TheContractorQuotes.setUpOffer(job, function() return 0 end)
    assertEquals(table.concat(job.quote.urgency, ","), "deadline", "at least a day at 1 day a month")
end)

test("a field breakdown is urgent; a workshop job's due date is ours, so it never is", function()
    local world = setup()
    local job = world:addOffer(1)
    job.workshop = { kind = "breakdown" }
    job.deadlineDay = 10
    TheContractorQuotes.setUpOffer(job, function() return 0 end)
    assertEquals(table.concat(job.quote.urgency, ","), "breakdown")

    job.workshop = { kind = "repair" }
    TheContractorQuotes.setUpOffer(job, function() return 0 end)
    assertEquals(#job.quote.urgency, 0)
end)

test("the read sharpens with jobs done for the customer and a good relationship", function()
    local world, tc, relationships = setup()
    local function familiarity(customerId)
        local job = world:addOffer(customerId, customerId)
        TheContractorQuotes.setUpOffer(job, function() return 1 end)
        return job.quote.familiarity, job.quote.expectation - job.quote.read
    end
    local key, gap = familiarity(5)
    assertEquals(key, "newCustomer")
    assertNear(gap, TheContractorQuotes.READ_OFFSET, 0.0001, "the widest read")

    for i = 1, 2 do
        table.insert(world.logEntries, { customerId = 5, outcome = "completed" })
    end
    table.insert(world.logEntries, { customerId = 5, outcome = "missed" })
    table.insert(world.logEntries, { customerId = 6, outcome = "completed" })
    key, gap = familiarity(5)
    assertEquals(key, "known")
    assertNear(gap, TheContractorQuotes.READ_OFFSET * 0.6, 0.0001, "two finished jobs of five")

    for i = 1, 3 do
        table.insert(world.logEntries, { customerId = 5, outcome = "completed" })
    end
    key, gap = familiarity(5)
    assertEquals(key, "regular")
    assertNear(gap, 0, 0.0001, "read true")

    relationships:adjust(1, 9, 100)
    assertEquals((familiarity(9)), "regular", "a close friend is read true too")
end)

test("the market rate always looks Fair, and always reads Fair, however tight the customer", function()
    local world, tc = setup()
    world.standing = 0
    world.frugality[5] = "tight"
    local job = world:addOffer(1)
    TheContractorQuotes.setUpOffer(job, function() return 0 end)
    assertNear(job.quote.expectation, TheContractorQuotes.EXPECTATION_MIN, 0.0001, "floored at Fair's bottom")
    assertTrue(job.quote.read >= TheContractorQuotes.EXPECTATION_MIN - 1e-6, "and so is the read")
    assertEquals(TheContractorQuotes.getReadBand(job, 0).key, "fair")
    assertTrue(TheContractorQuotes.isAcceptable(job, 0))
    assertEquals(TheContractorQuotes.getRelationshipChange(TheContractorQuotes.getOverExpectation(job, 0)), 0)
    job.quote.read = -0.2
    assertEquals(TheContractorQuotes.getReadBand(job, 0).key, "fair", "an older save's read too")
end)

test("a quoted job is never taken as offered, field or workshop; Decline still works", function()
    local world, tc = setup()
    local job = world:addOffer(1)
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    world:load("src/events/TCRespondToJobOfferEvent.lua")
    TheContractorAllocation = nil
    TCRespondToJobOfferEvent.new(1, 1, true):run(nil)
    assertEquals(job.state, TheContractorJob.STATE.OFFERED, "Accept does nothing")
    TCRespondToJobOfferEvent.new(1, 1, false):run(nil)
    assertEquals(job.state, TheContractorJob.STATE.DECLINED, "Decline still works")

    local workshop = world:addOffer(2)
    workshop.workshop = { inspected = true }
    TCRespondToJobOfferEvent.new(1, 2, true):run(nil)
    assertEquals(workshop.state, TheContractorJob.STATE.OFFERED, "an inspected repair is quoted for too")

    local fixed = world:addOffer(3)
    fixed.jobType = "fallenTree"
    g_currentMission.environment.dayTime = 0
    TCRespondToJobOfferEvent.new(1, 3, true):run(nil)
    assertEquals(fixed.state, TheContractorJob.STATE.ACCEPTED, "a fixed price is accepted as it stands")
end)

-- Through Jobs ------------------------------------------------------------------------------------

test("a new offer gets its numbers; a fixed-price one gets none and can't be quoted", function()
    local world, tc = setup()
    local job = tc.Jobs:createJob(1, "plow", 4, 1, 1, 1, 1000, true, nil, 20)
    assertTrue(job.quote ~= nil and job.quote.expectation ~= nil and job.quote.ceiling ~= nil)
    local fixed = tc.Jobs:createJob(1, "fallenTree", 4, 1, 1, 1, 1000, true, nil, 20)
    assertEquals(fixed.quote, nil)
    assertEquals(tc.Jobs:proposeQuote(1, fixed.id, 0), nil)
    local own = tc.Jobs:createJob(1, "plow", 4, 1, 1, 1, 1000, true, nil, 20, nil, nil, nil, nil, nil, nil, nil, nil,
        nil, nil, nil, nil, nil, true)
    assertEquals(own.quote, nil, "the farm's own field")
end)

test("a quote at or under the ceiling is agreed at its price; over it they go elsewhere", function()
    local world, tc, relationships = setup()
    local job = world:addOffer(1)
    assertEquals(tc.Jobs:proposeQuote(1, 1, 0.1), TheContractorQuotes.OUTCOME.ACCEPTED)
    assertEquals(job.state, TheContractorJob.STATE.ACCEPTED)
    assertEquals(job.basePrice, 1100)
    assertEquals(job:getOfferedPrice(), 1000, "the going rate stays")
    assertNear(job.quote.agreed, 0.1, 0.0001)
    assertEquals(world.events[1].job, job, "the price sent to every client")
    assertEquals(tc.Jobs:proposeQuote(1, 1, 0.1), nil, "once")
    assertEquals(relationships:getScore(1, 5), 0, "nothing until it's done")

    local other = world:addOffer(2, 6)
    assertEquals(tc.Jobs:proposeQuote(1, 2, 0.125), TheContractorQuotes.OUTCOME.REFUSED)
    assertEquals(other.state, TheContractorJob.STATE.DECLINED)
    assertEquals(other.basePrice, 1000, "the price unchanged")
    assertEquals(relationships:getScore(1, 6), -2, "12.5 over what they expected")

    local third = world:addOffer(3, 7)
    assertEquals(tc.Jobs:proposeQuote(2, 3, 0), nil, "another farm's")
    assertEquals(tc.Jobs:proposeQuote(1, 3, 0.11), nil, "not a step")
    assertEquals(third.state, TheContractorJob.STATE.OFFERED)
end)

test("a job taken as it stands is agreed at the market rate; completion judges the price against the expectation", function()
    local world, tc, relationships = setup()
    local job = world:addOffer(1)
    tc.Jobs:transitionJobState(1, 1, TheContractorJob.STATE.ACCEPTED)
    assertEquals(job.quote.agreed, 0)
    assertEquals(job.basePrice, 1000)
    TheContractorQuotes.onJobCompleted(job)
    assertEquals(relationships:getScore(1, 5), 0, "what they expected")

    job = world:addOffer(2, 6)
    job.quote.ceiling = 0.3
    tc.Jobs:proposeQuote(1, 2, 0.25)
    TheContractorQuotes.onJobCompleted(job)
    assertEquals(relationships:getScore(1, 6), -4, "a desperate customer paid, and remembers")

    job = world:addOffer(3, 7)
    tc.Jobs:proposeQuote(1, 3, -0.1)
    TheContractorQuotes.onJobCompleted(job)
    assertEquals(relationships:getScore(1, 7), 1, "a bargain pleases them")
end)

test("the console forces the next answer once, and reads out a job's numbers", function()
    local world, tc = setup()
    local registered = {}
    TCConsole = {
        register = function(group, name, def) registered[name] = def end,
        registerHint = function() end,
        listNames = function() return "" end,
    }
    TheContractorJobs.registerConsoleCommands()
    local outcome = registered.quoteOutcome
    assertEquals(outcome.run(1, { "bogus" }), false)
    outcome.run(1, { "refused" })
    local job = world:addOffer(1)
    assertEquals(tc.Jobs:proposeQuote(1, 1, 0), TheContractorQuotes.OUTCOME.REFUSED, "forced")
    assertEquals(tc.Jobs.forcedQuoteOutcome, nil, "used up")
    outcome.run(1, { "accepted" })
    outcome.run(1, { "clear" })
    assertEquals(tc.Jobs.forcedQuoteOutcome, nil)

    local numbers = registered.quoteNumbers
    assertEquals(numbers.run(1, { "77" }), false)
    assertEquals(type(numbers.run(1, { tostring(job.id) })), "string")
end)

-- Kept ------------------------------------------------------------------------------------------

test("a quote streams the read, urgency and share agreed, never the expectation or ceiling; it all saves", function()
    local world, tc = setup()
    local job = world:addOffer(1)
    job.quote.urgency = { "deadline" }
    job.quote.agreed = 0.05
    local stream = world:newStream()
    TheContractorQuotes.writeStream(stream, job.quote)
    local copy = TheContractorQuotes.readStream(stream)
    assertNear(copy.read, -0.02, 0.0001)
    assertEquals(copy.familiarity, "known")
    assertEquals(table.concat(copy.urgency, ","), "deadline")
    assertNear(copy.agreed, 0.05, 0.0001)
    assertEquals(copy.expectation, nil)
    assertEquals(copy.ceiling, nil)

    stream = world:newStream()
    TheContractorQuotes.writeStream(stream, nil)
    assertEquals(TheContractorQuotes.readStream(stream), nil, "a fixed price has none")

    local xmlFile = {}
    TheContractorQuotes.saveToXML(xmlFile, "q", job.quote)
    local saved = TheContractorQuotes.loadFromXML(xmlFile, "q")
    assertNear(saved.expectation, 0, 0.0001)
    assertNear(saved.ceiling, 0.1, 0.0001)
    assertNear(saved.agreed, 0.05, 0.0001)
    assertEquals(table.concat(saved.urgency, ","), "deadline")
    assertEquals(TheContractorQuotes.loadFromXML({}, "q"), nil)
end)

test("an offer saved mid-haggle loads as an offer at its going rate, and gets its numbers", function()
    local world, tc = setup()
    local job = world:addOffer(1)
    job.quote = nil
    job.basePrice = 1200
    local xmlFile = {}
    tc.Jobs:saveToXmlFile(xmlFile)
    -- As 014 left it.
    for key, value in pairs(xmlFile) do
        if type(value) == "string" and value == "offered" then
            xmlFile[key] = "negotiating"
        end
    end
    local jobs = TheContractorJobs.new()
    jobs:loadFromXMLFile(xmlFile)
    local loaded = jobs:getJob(1, 1)
    assertEquals(loaded.state, TheContractorJob.STATE.OFFERED)
    assertEquals(loaded.basePrice, 1000, "back to the going rate")
    assertEquals(loaded.quote, nil)
    jobs:setUpSavedQuotes()
    assertTrue(loaded.quote ~= nil and loaded.quote.ceiling ~= nil)
end)
