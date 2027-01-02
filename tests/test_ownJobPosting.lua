-- 204: an own-field job posted to the other companies. The suggested
-- price and its steps; who it goes to and when it's refused; accepting
-- (the contractor's own job, the offers gone), declining and lapsing (back
-- with the poster); the contractor finishing it (an invoice due and paid a
-- month on, whatever the poster's balance) or missing it; the field sold
-- and either farm deleted (liquidation); a calendar change; and the post,
-- the contractor's poster and the invoice's payer through a save and a
-- client's copy.

local TODAY = 100

local function setup(settings)
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    TCJobConsequences = {
        saveToXML = function() end,
        loadFromXML = function() end,
        writeReports = function() end,
        readReports = function() return {} end,
        applyOnCompletion = function() end,
    }
    TCVehicleIds = { saveList = function() end, loadList = function() return {} end }
    Season = { SPRING = 1, SUMMER = 2, AUTUMN = 3, WINTER = 4 }
    SeasonPeriod = { EARLY_SPRING = 11, MID_SPRING = 12 }
    FruitType = { UNKNOWN = 0, GRASS = 3 }
    FarmManager.SPECTATOR_FARM_ID = 0
    g_messageCenter = { subscribe = function() end, unsubscribeAll = function() end }

    world.calls = {}
    local function record(name, result)
        return function(...)
            table.insert(world.calls, { name = name, args = { ... } })
            return result
        end
    end
    function world.count(name)
        local count = 0
        for _, call in ipairs(world.calls) do
            if call.name == name then
                count = count + 1
            end
        end
        return count
    end
    function world.find(name)
        for _, call in ipairs(world.calls) do
            if call.name == name then
                return call
            end
        end
        return nil
    end

    world.crops = { { index = 1, name = "WHEAT", fillTypeIndex = FillType.WHEAT } }
    g_fruitTypeManager = {
        getFruitTypes = function() return world.crops end,
        getFruitTypeByIndex = function(_, index) return world.crops[index] end,
        getFruitTypeByName = function(_, name) return name == "WHEAT" and world.crops[1] or nil end,
        getFruitTypeNameByIndex = function(_, index) return world.crops[index] ~= nil and world.crops[index].name end,
        getFillTypeIndexByFruitTypeIndex = function(_, index)
            return world.crops[index] ~= nil and world.crops[index].fillTypeIndex or nil
        end,
        getFillTypeByFruitTypeIndex = function() return nil end,
        getWindrowFillTypeIndexByFruitTypeIndex = function() return nil end,
    }
    g_fillTypeManager.getConverterDataByName = function() return nil end

    world:load("src/business/Job.lua")
    world:load("src/business/Jobs.lua")
    world:load("src/business/YardBales.lua")
    world:load("src/business/YardHaul.lua")
    world:load("src/business/YardPallets.lua")
    world:load("src/business/YardAnimals.lua")
    world:load("src/business/Transport.lua")
    world:load("src/business/EmergencyRefuel.lua")
    world:load("src/util/TCLotInspections.lua")
    world:load("src/business/CropSpill.lua")
    world:load("src/business/JobGeneration.lua")
    world:load("src/business/Relationships.lua")
    TCJobProgress = { POLL_INTERVAL_MS = 3000, clearJob = record("clearProgress") }
    world:load("src/util/TCHaulage.lua")
    world:load("src/util/TCJobSupplies.lua")
    world:load("src/util/TCOwnFieldJobs.lua")
    world:load("src/util/TCOwnJobPosting.lua")
    world:load("src/util/TCCropSilo.lua")
    world:load("src/util/TCVergeScan.lua")
    world:load("src/business/RoadsideVerges.lua")
    world:load("src/business/Finances.lua")
    world:load("src/business/Inbox.lua")
    world:load("src/business/Allocation.lua")

    -- A month is 10 days: day 100 is month 2 (today), 110 month 3.
    TCCalendar.getPeriodFromDay = function(day) return math.floor(day / 10) - 8 end
    TCCalendar.getDayInPeriodFromDay = function(day) return day % 10 + 1 end
    TCCalendar.getSeasonAtDay = function() return Season.SUMMER end
    TCCalendar.addMonths = function(day, months) return day + months * 10 end
    TCCalendar.formatDay = function(day) return "day " .. day end
    g_currentMission.environment = { currentMonotonicDay = TODAY, currentHour = 10, daysPerPeriod = 10, dayTime = 0,
        currentYear = 1, currentPeriod = 2 }
    g_currentMission.missionInfo.growthMode = 1
    g_currentMission.missionInfo.economicDifficulty = 2

    TheContractorJobGeneration.isFieldEligible = function() return true end
    TheContractorJobGeneration.getReputationPerHa = function() return 10 end
    TCFieldPreparation = {
        measureWindrowLiters = function() return 0 end,
        recordSubsoiling = function() end, prepareFieldForJob = record("prepareField"),
        clearUpAfterJob = record("clearUp"),
        clearUpAtCompletion = record("clearUpAtCompletion"),
        finishField = record("finishField"),
    }
    TCCropPrediction = {
        getEstimatedHarvestReadyDate = function() return nil end,
        isHarvestReadyOnDay = function() return true end,
    }

    -- Field 1 is farm 1's, 2 ha.
    world.fields = {}
    local field = { id = 1, owner = 1, state = { isValid = true, fruitTypeIndex = FruitType.UNKNOWN, growthState = 0 } }
    function field:getId() return self.id end
    function field:getName() return tostring(self.id) end
    function field:getOwner() return self.owner end
    function field:getFieldState() return self.state end
    function field:getAreaHa() return 2 end
    function field:getPlannedFruitTypeIndex() return FruitType.UNKNOWN end
    function field:getFarmland() return { id = 10, getId = function() return 10 end } end
    world.fields[1] = field
    g_fieldManager = {
        getFields = function() return { field } end,
        getFieldById = function(_, id) return world.fields[id] end,
    }

    -- Farms 1-3 have companies, farm 4 doesn't. Money moves by addMoney.
    world.farms = { { farmId = 1 }, { farmId = 2 }, { farmId = 3 }, { farmId = 4 } }
    world.companies = { [1] = true, [2] = true, [3] = true }
    world.balances = { [1] = 1000, [2] = 1000, [3] = 1000 }
    world.money = {}
    g_farmManager.getFarmById = function(_, farmId) return { farmId = farmId, name = "Farm " .. farmId } end
    g_currentMission.addMoney = function(_, amount, farmId, moneyType)
        world.balances[farmId] = (world.balances[farmId] or 0) + amount
        table.insert(world.money, { amount = amount, farmId = farmId, moneyType = moneyType })
    end
    world.settings = settings or { lateInvoices = true }

    local tc = g_currentMission.TheContractor
    tc.Company = {
        hasCompany = function(_, farmId) return world.companies[farmId] == true end,
        getCompanyName = function(_, farmId) return world.companies[farmId] and ("Company " .. farmId) or nil end,
    }
    tc.Settings = {
        get = function(_, key) return world.settings[key] end,
        getJobPayMultiplier = function() return 2 end,
    }
    tc.Jobs = TheContractorJobs.new()
    tc.JobGeneration = setmetatable({}, { __index = TheContractorJobGeneration })
    tc.JobGeneration.canFulfill = function() return true end
    tc.JobGeneration.rollRequiredSkillLevel = function() return 3 end
    tc.Finances = TheContractorFinances.new()
    tc.Inbox = TheContractorInbox.new()
    TCOwnJobPosting.registerMessageKinds(tc.Inbox)
    tc.Reputation = { addReputation = record("reputation") }
    tc.Association = { getReputationBonus = function() return 0 end }
    tc.Relationships = { onJobCompleted = record("relationshipCompleted"), onJobMissed = record("relationshipMissed") }
    tc.Claims = { rollForJob = record("claimRoll") }
    tc.RandomEvents = { onJobCompleted = record("randomEvents") }
    tc.Staff = { applyGrowthFromJob = record("growth"), setWorkerStatus = record("workerStatus"),
        getWorker = function() return nil end }
    tc.Cooldown = { startCooldown = record("cooldown") }
    tc.Dispatch = { stopJob = record("stopJob"), takeRanOutOfFill = record("forgetRanOut"),
        isJobActive = function() return false end }
    tc.Parking = { returnVehicles = record("parkVehicles"), returnHiddenVehicles = record("parkHidden") }
    tc.Notices = { publish = record("notice") }
    tc.Logbook = { recordJobCompleted = record("logCompleted"), recordJobMissed = record("logMissed") }
    TCJobCompletedEvent = { showNotification = record("completedNotification") }
    TCJobMissedEvent = { showNotification = record("missedNotification") }
    AIMessageSuccessFinishedJob = { new = function() return {} end }
    AIMessageSuccessStoppedByUser = { new = function() return {} end }
    TheContractorWorker = { STATUS = { IDLE = "idle" } }
    return world, tc
end

-- Farm 1's own cultivate job on field 1, due deadlineDay.
local function makeOwnJob(deadlineDay)
    local job, problem = TCOwnFieldJobs.create(1, 1, "cultivate", nil, deadlineDay or TODAY + 5)
    assertEquals(problem, nil)
    return job
end

local function makePost(percent, deadlineDay)
    local job = makeOwnJob(deadlineDay)
    assertEquals(TCOwnJobPosting.post(1, job.id, percent or 100), nil)
    return job
end

-- The farm's inbox messages of a kind.
local function messagesOf(tc, farmId, kind)
    local list = {}
    for _, message in ipairs(tc.Inbox:getMessages(farmId)) do
        if message.kind == kind then
            table.insert(list, message)
        end
    end
    return list
end

local function setDay(day)
    g_currentMission.environment.currentMonotonicDay = day
end

-- The price --------------------------------------------------------------------------

test("the suggestion is the work's worth at the job pay rate: no reputation, skill or luck", function()
    local _, tc = setup()
    local field = g_fieldManager:getFieldById(1)
    local jobDef = TheContractorJobGeneration.JOB_TYPES.cultivate
    local expected = math.floor(jobDef.rewardPerHa * 2 * 1.1 * 2)
    local realRandom = math.random
    math.random = function() return 0 end
    assertEquals(TCOwnJobPosting.getSuggestedPriceFor(field, "cultivate"), expected)
    math.random = function() return 0.99 end
    assertEquals(TCOwnJobPosting.getSuggestedPriceFor(field, "cultivate"), expected, "no random spread")
    math.random = realRandom
    assertEquals(tc.Reputation.getStanding, nil, "never asks the farm's reputation")

    local job = makePost(120)
    assertEquals(job.posting.price, TCOwnJobPosting.getPriceForPercent(expected, 120))
end)

test("the price moves in 10% steps from 50% to 200% of the suggestion", function()
    setup()
    local percents = TCOwnJobPosting.getPercents()
    assertEquals(percents[1], 50)
    assertEquals(percents[#percents], 200)
    assertEquals(#percents, 16)
    assertEquals(TCOwnJobPosting.stepPercent(50, -1), 50, "no lower")
    assertEquals(TCOwnJobPosting.stepPercent(200, 1), 200, "no higher")
    assertEquals(TCOwnJobPosting.stepPercent(100, 2), 120)
    assertTrue(not TCOwnJobPosting.isValidPercent(45) and not TCOwnJobPosting.isValidPercent(210) and
        not TCOwnJobPosting.isValidPercent(105), "off the steps")
    local job = makeOwnJob()
    assertEquals(TCOwnJobPosting.post(1, job.id, 105), "tc_postJob_problemPrice")
end)

-- Posting ------------------------------------------------------------------------------

test("posted to every other company, not the poster or a farm with no company; it can't be allocated", function()
    local _, tc = setup()
    local job = makePost()
    assertEquals(table.concat(job.posting.askedFarmIds, ","), "2,3")
    assertEquals(job.posting.state, TCOwnJobPosting.STATE.OPEN)
    for _, farmId in ipairs({ 2, 3 }) do
        local offers = messagesOf(tc, farmId, TCOwnJobPosting.OFFER_KIND)
        assertEquals(#offers, 1, "an offer for farm " .. farmId)
        assertEquals(offers[1].payload.jobFarmId, 1)
        assertEquals(offers[1].payload.jobId, job.id)
        assertEquals(tc.Inbox:getMessageJob(offers[1]), job, "the poster's job")
    end
    assertEquals(#messagesOf(tc, 4, TCOwnJobPosting.OFFER_KIND), 0, "no company, no offer")
    assertTrue(job:isPostedOut(), "out")
    assertTrue(not TheContractorAllocation.isAllocatable(job), "not the poster's to allocate")
    assertEquals(TCOwnFieldJobs.getRemoveProblem(job), "tc_postJob_problemPosted", "withdraw it first")
end)

test("refused with no other company, an allocated job or no time left; never for want of money", function()
    local world = setup()
    local job = makeOwnJob()
    world.companies = { [1] = true }
    assertEquals(TCOwnJobPosting.post(1, job.id, 100), "tc_postJob_problemNoCompanies")
    world.companies = { [1] = true, [2] = true }
    job.state = TheContractorJob.STATE.ALLOCATED
    assertEquals(TCOwnJobPosting.post(1, job.id, 100), "tc_postJob_problemAllocated")
    job.state = TheContractorJob.STATE.ACCEPTED
    world.balances[1] = -50000
    assertEquals(TCOwnJobPosting.post(1, job.id, 100), nil, "posted however broke")

    g_currentMission.TheContractor.Jobs:removeJob(job)
    local late = makeOwnJob(TODAY + 1)
    setDay(TODAY + 1)
    g_currentMission.environment.currentHour = TCOwnJobPosting.LAPSE_HOUR
    assertEquals(TCOwnJobPosting.post(1, late.id, 100), "tc_postJob_problemTooLate", "midday on its deadline")
    assertTrue(TCOwnJobPosting.getNewPostProblem(1, TODAY + 1, nil) ~= nil, "nor made and posted")
    g_currentMission.environment.currentHour = TCOwnJobPosting.LAPSE_HOUR - 1
    assertEquals(TCOwnJobPosting.getNewPostProblem(1, TODAY + 1, nil), nil, "the morning it's due")
    assertEquals(TCOwnJobPosting.post(1, late.id, 100), nil, "the morning it's due")
end)

test("made and posted at once, or not made at all", function()
    local world, tc = setup()
    local job = TCOwnFieldJobs.create(1, 1, "cultivate", nil, TODAY + 5, 90)
    assertEquals(job.posting.pricePercent, 90)
    assertEquals(#messagesOf(tc, 2, TCOwnJobPosting.OFFER_KIND), 1)
    world.companies = { [1] = true }
    local before = #tc.Jobs:getAllJobs(1)
    tc.Jobs:removeJob(job)
    local none, problem = TCOwnFieldJobs.create(1, 1, "cultivate", nil, TODAY + 5, 100)
    assertEquals(none, nil)
    assertEquals(problem, "tc_postJob_problemNoCompanies")
    assertEquals(#tc.Jobs:getAllJobs(1), before - 1, "nothing made")
end)

-- Answers ------------------------------------------------------------------------------

test("the first to accept gets its own accepted job; no money moves; the other offers go", function()
    local world, tc = setup()
    local job = makePost(110)
    local problem, contractorJob = TCOwnJobPosting.accept(2, 1, job.id)
    assertEquals(problem, nil)
    assertEquals(contractorJob.farmId, 2)
    assertEquals(contractorJob.state, TheContractorJob.STATE.ACCEPTED)
    assertEquals(contractorJob.jobType, job.jobType)
    assertEquals(contractorJob.fieldId, job.fieldId)
    assertEquals(contractorJob.fruitTypeName, job.fruitTypeName)
    assertEquals(contractorJob.deadlineDay, job.deadlineDay)
    assertEquals(contractorJob.readyDay, job.readyDay)
    assertEquals(contractorJob.requiredSkillLevel, 3, "rolled as for any offer")
    assertEquals(contractorJob.basePrice, job.posting.price)
    assertEquals(contractorJob.customerFarmId, 1)
    assertEquals(contractorJob.customerId, nil, "no farmer")
    assertEquals(contractorJob.postedJob.jobId, job.id)
    assertTrue(contractorJob:isOnPlayerField() and not contractorJob:isOwnField(), "the poster's field")
    assertEquals(TCOwnJobPosting.getPosterJob(contractorJob), job)

    assertEquals(job.posting.state, TCOwnJobPosting.STATE.TAKEN)
    assertEquals(TCOwnJobPosting.getContractorJob(job), contractorJob)
    assertEquals(#world.money, 0, "nothing paid or held")
    assertEquals(#messagesOf(tc, 3, TCOwnJobPosting.OFFER_KIND), 0, "farm 3's offer withdrawn")
    assertEquals(#messagesOf(tc, 1, TCOwnJobPosting.TAKEN_KIND), 1, "the poster told")
    assertEquals(TCOwnJobPosting.accept(3, 1, job.id), "tc_postJob_problemNotOpen", "one taker")
end)

test("a company not asked can't answer, and an offer message's action answers it", function()
    local _, tc = setup()
    local job = makePost()
    assertEquals(TCOwnJobPosting.accept(4, 1, job.id), "tc_postJob_problemNotAsked")
    local offer = messagesOf(tc, 3, TCOwnJobPosting.OFFER_KIND)[1]
    tc.Inbox:requestAction(3, offer.id, TCOwnJobPosting.ACCEPT_ACTION.key)
    assertEquals(job.posting.contractorFarmId, 3)
end)

test("every company declining brings it back, the poster told; it's theirs to allocate again", function()
    local _, tc = setup()
    local job = makePost()
    assertEquals(TCOwnJobPosting.decline(2, 1, job.id), nil)
    assertEquals(job.posting.state, TCOwnJobPosting.STATE.OPEN, "farm 3 still to answer")
    assertEquals(#messagesOf(tc, 2, TCOwnJobPosting.OFFER_KIND), 0, "its own offer gone")
    assertEquals(#messagesOf(tc, 3, TCOwnJobPosting.OFFER_KIND), 1)
    assertEquals(TCOwnJobPosting.decline(2, 1, job.id), "tc_postJob_problemNotAsked", "answered once")
    TCOwnJobPosting.decline(3, 1, job.id)

    assertEquals(job.posting.state, TCOwnJobPosting.STATE.RETURNED)
    local told = messagesOf(tc, 1, TCOwnJobPosting.NOT_TAKEN_KIND)
    assertEquals(#told, 1)
    assertEquals(told[1].bodyKey, "tc_postJob_notTakenBodyDeclined")
    assertTrue(not job:isPostedOut(), "back")
    assertTrue(TheContractorAllocation.isAllocatable(job), "allocatable again")
    assertEquals(TCOwnJobPosting.getPostProblem(1, job), nil, "and can be posted again")
end)

test("offers lapse at midday on the deadline, whenever it starts", function()
    local _, tc = setup()
    local job = makePost(100, TODAY + 5)
    setDay(TODAY + 5)
    g_currentMission.environment.currentHour = TCOwnJobPosting.LAPSE_HOUR - 1
    TCOwnJobPosting.onHourChanged()
    assertEquals(job.posting.state, TCOwnJobPosting.STATE.OPEN, "the morning it's due")
    assertEquals(TCOwnJobPosting.getAnswerProblem(2, job), nil, "still to be answered")
    g_currentMission.environment.currentHour = TCOwnJobPosting.LAPSE_HOUR
    assertEquals(TCOwnJobPosting.getAnswerProblem(2, job), "tc_postJob_problemTooLate")
    TCOwnJobPosting.onHourChanged()
    assertEquals(job.posting.state, TCOwnJobPosting.STATE.RETURNED)
    assertEquals(messagesOf(tc, 1, TCOwnJobPosting.NOT_TAKEN_KIND)[1].bodyKey, "tc_postJob_notTakenBodyLapsed")
    assertEquals(#messagesOf(tc, 2, TCOwnJobPosting.OFFER_KIND), 0, "offers gone")

    local later = { deadlineDay = TODAY + 20, readyDay = TODAY + 8 }
    assertEquals(TCOwnJobPosting.getLapseDay(later, TODAY), TODAY + 20)
    assertTrue(not TCOwnJobPosting.hasLapsed(later, TODAY, TODAY + 8, TCOwnJobPosting.LAPSE_HOUR), "on its start")
    assertTrue(TCOwnJobPosting.hasLapsed(later, TODAY, TODAY + 20, TCOwnJobPosting.LAPSE_HOUR))
end)

test("withdrawn while it's open, not once it's taken", function()
    local _, tc = setup()
    local job = makePost()
    assertEquals(TCOwnJobPosting.withdraw(1, job.id), nil)
    assertEquals(job.posting, nil)
    assertEquals(#messagesOf(tc, 2, TCOwnJobPosting.OFFER_KIND), 0, "offers taken back")
    assertTrue(TheContractorAllocation.isAllocatable(job))

    TCOwnJobPosting.post(1, job.id, 100)
    TCOwnJobPosting.accept(2, 1, job.id)
    assertEquals(TCOwnJobPosting.withdraw(1, job.id), "tc_postJob_problemNotOpen")
end)

-- The contractor's job ends --------------------------------------------------------------

local function takeOn(tc)
    local job = makePost()
    local _, contractorJob = TCOwnJobPosting.accept(2, 1, job.id)
    contractorJob.state = TheContractorJob.STATE.ALLOCATED
    return job, contractorJob
end

for _, lateInvoices in ipairs({ true, false }) do
    test(string.format("done (late invoices %s): invoiced to the poster, due and paid exactly a month on",
        lateInvoices and "on" or "off"), function()
        local world, tc = setup({ lateInvoices = lateInvoices })
        local job, contractorJob = takeOn(tc)
        tc.Jobs:completeJob(contractorJob, true)

        local invoice = tc.Finances:getInvoiceForJob(2, contractorJob.id)
        assertTrue(invoice ~= nil, "an invoice")
        assertEquals(invoice.payerFarmId, 1)
        assertEquals(invoice.amount, contractorJob:getPrice())
        assertEquals(invoice.dueDay, TODAY + 10)
        assertEquals(invoice.paymentDay, TODAY + 10)
        assertEquals(invoice.isLate, false)
        assertEquals(invoice.isBadDebt, false)
        assertEquals(contractorJob.invoiceDueDay, TODAY + 10)
        assertEquals(#world.money, 0, "nothing paid yet")

        assertEquals(world.count("reputation"), 1, "reputation as any job")
        assertEquals(contractorJob.qualityScore, 100)
        assertEquals(world.count("relationshipCompleted"), 0)
        assertEquals(world.count("claimRoll"), 0)
        assertEquals(world.count("randomEvents"), 0)
        assertEquals(job.state, TheContractorJob.STATE.COMPLETED, "the poster's job done with it")
        local told = messagesOf(tc, 1, TCOwnJobPosting.INVOICED_KIND)
        assertEquals(#told, 1, "and the poster told")
        assertEquals(told[1].args[4], "$money_" .. invoice.amount)
        assertEquals(told[1].args[5], string.format("$days_%d_%d", invoice.dueDay, invoice.dueDay))
    end)
end

test("on the due day the poster pays and the contractor's paid, into the red if need be; never overdue", function()
    local world, tc = setup()
    local _, contractorJob = takeOn(tc)
    tc.Jobs:completeJob(contractorJob, true)
    local invoice = tc.Finances:getInvoiceForJob(2, contractorJob.id)
    world.balances[1] = 100

    setDay(TODAY + 9)
    tc.Finances:onDayChanged()
    assertEquals(invoice.status, TheContractorFinances.STATUS.OUTSTANDING)
    setDay(TODAY + 10)
    tc.Finances:onDayChanged()
    assertEquals(invoice.status, TheContractorFinances.STATUS.PAID)
    assertEquals(world.balances[1], 100 - invoice.amount, "below zero")
    assertTrue(world.balances[1] < 0)
    assertEquals(world.balances[2], 1000 + invoice.amount)
    assertEquals(world.money[1].moneyType, MoneyType.TC_CONTRACT_WORK)
    assertEquals(world.money[2].moneyType, MoneyType.TC_JOB_PAYOUT)
    setDay(TODAY + 20)
    tc.Finances:onDayChanged()
    assertEquals(invoice.status, TheContractorFinances.STATUS.PAID, "never overdue")
    assertEquals(#world.money, 2, "paid once")
end)

test("missed: nothing invoiced, the contractor knocked as on any miss, the poster's job missed and told", function()
    local world, tc = setup()
    local job, contractorJob = takeOn(tc)
    contractorJob.completionPercentage = 50
    tc.Jobs:missJob(contractorJob)

    assertEquals(contractorJob.state, TheContractorJob.STATE.MISSED)
    assertEquals(tc.Finances:getInvoiceForJob(2, contractorJob.id), nil)
    local knock = world.find("reputation")
    assertTrue(knock.args[3] < 0, "a penalty")
    assertEquals(world.count("relationshipMissed"), 0, "no farmer to think less of them")
    assertEquals(job.state, TheContractorJob.STATE.MISSED)
    assertEquals(world.find("notice").args[2], 1, "the poster's board")
    assertEquals(#world.money, 0)
end)

test("the deadline passing misses the contractor's job, and the poster's only through it", function()
    local world, tc = setup()
    local job, contractorJob = takeOn(tc)
    setDay(job.deadlineDay + 1)
    tc.Jobs:onDayChanged()
    assertEquals(contractorJob.state, TheContractorJob.STATE.MISSED)
    assertEquals(job.state, TheContractorJob.STATE.MISSED)
    assertTrue(world.find("reputation").args[3] < 0, "the contractor's penalty, not called off")
end)

test("the field sold calls both off: no invoice and nothing lost either side", function()
    local world, tc = setup()
    local job, contractorJob = takeOn(tc)
    tc.Jobs:endOwnFieldJobsOnSoldField(1, FarmlandManager.NO_OWNER_FARM_ID)

    assertEquals(job.state, TheContractorJob.STATE.MISSED)
    assertEquals(contractorJob.state, TheContractorJob.STATE.MISSED)
    assertEquals(world.find("reputation").args[3], 0, "no penalty")
    assertEquals(tc.Finances:getInvoiceForJob(2, contractorJob.id), nil)
    assertEquals(world.find("notice").args[2], 2, "the contractor told why")

    -- An open post's offers just go.
    local world2, tc2 = setup()
    local open = makePost()
    tc2.Jobs:endOwnFieldJobsOnSoldField(1, FarmlandManager.NO_OWNER_FARM_ID)
    assertEquals(open.state, TheContractorJob.STATE.MISSED)
    assertEquals(#messagesOf(tc2, 2, TCOwnJobPosting.OFFER_KIND), 0)
    assertEquals(world2.count("logMissed"), 0, "no logbook entry: never the poster's to work")
end)

-- 212: calling it off --------------------------------------------------------------------

-- The amounts moved between two farms under a money type.
local function moneyOf(world, farmId, moneyType)
    local total = 0
    for _, entry in ipairs(world.money) do
        if entry.farmId == farmId and entry.moneyType == moneyType then
            total = total + entry.amount
        end
    end
    return total
end

test("the poster calls off a taken post: the work done and a quarter of the rest, no penalty, its own again", function()
    local world, tc = setup()
    local job, contractorJob = takeOn(tc)
    contractorJob.completionPercentage = 4
    local price = contractorJob:getPrice()
    local work = math.floor(price * 4 / 100)
    local fee = math.floor((price - work) * 25 / 100)
    assertEquals(TCOwnJobPosting.callOff(1, job.id), nil)

    assertEquals(moneyOf(world, 1, MoneyType.TC_CONTRACT_WORK), -work)
    assertEquals(moneyOf(world, 2, MoneyType.TC_JOB_PAYOUT), work)
    assertEquals(moneyOf(world, 1, MoneyType.TC_CALL_OFF_FEE), -fee)
    assertEquals(moneyOf(world, 2, MoneyType.TC_CALL_OFF_FEE), fee)
    assertEquals(world.balances[1], 1000 - work - fee)
    assertEquals(tc.Finances:getYearStats(2).received, work + fee)

    assertEquals(contractorJob.state, TheContractorJob.STATE.MISSED)
    assertEquals(world.find("reputation").args[3], 0, "no penalty for the contractor")
    assertEquals(world.find("notice").args[2], 2, "the contractor told")
    assertEquals(tc.Finances:getInvoiceForJob(2, contractorJob.id), nil, "no invoice")
    assertEquals(job.state, TheContractorJob.STATE.ACCEPTED, "the poster's job still live")
    assertEquals(job.posting.state, TCOwnJobPosting.STATE.RETURNED)
    assertTrue(TheContractorAllocation.isAllocatable(job), "and its own to do")
    assertEquals(#messagesOf(tc, 1, TCOwnJobPosting.NOT_TAKEN_KIND), 0, "no message: it was the poster's call")
end)

test("calling off: allowed at 5% done, not past it", function()
    local _, tc = setup()
    local job, contractorJob = takeOn(tc)
    contractorJob.completionPercentage = 5
    assertEquals(TCOwnJobPosting.getCallOffProblem(1, job), nil)
    contractorJob.completionPercentage = 6
    assertEquals(TCOwnJobPosting.getCallOffProblem(1, job), "tc_postJob_problemTooFar")
    assertEquals(TCOwnJobPosting.callOff(1, job.id), "tc_postJob_problemTooFar")
    assertEquals(job.posting.state, TCOwnJobPosting.STATE.TAKEN, "still taken")
end)

test("calling off: only the poster, only a taken post with its contractor's job live", function()
    local _, tc = setup()
    local open = makePost()
    assertEquals(TCOwnJobPosting.getCallOffProblem(1, open), "tc_postJob_problemNotTaken")

    local _, tc2 = setup()
    local job, contractorJob = takeOn(tc2)
    assertEquals(TCOwnJobPosting.getCallOffProblem(2, job), "tc_postJob_problemNotTaken", "not the contractor")
    tc2.Jobs:completeJob(contractorJob, true)
    assertEquals(TCOwnJobPosting.getCallOffProblem(1, job), "tc_postJob_problemNotTaken", "not once it's done")
end)

test("the contractor hands it back: reputation as a miss, nothing for the work, 15% to the poster, its own again", function()
    local world, tc = setup()
    local job, contractorJob = takeOn(tc)
    contractorJob.completionPercentage = 50
    local fee = math.floor(contractorJob:getPrice() * 15 / 100)
    assertEquals(TCOwnJobPosting.handBack(2, contractorJob.id), nil)

    assertEquals(moneyOf(world, 2, MoneyType.TC_CALL_OFF_FEE), -fee)
    assertEquals(moneyOf(world, 1, MoneyType.TC_CALL_OFF_FEE), fee)
    assertEquals(#world.money, 2, "nothing for the work done")
    assertTrue(world.find("reputation").args[3] < 0, "a penalty")
    assertEquals(world.count("relationshipMissed"), 0)
    assertEquals(contractorJob.state, TheContractorJob.STATE.MISSED)

    assertEquals(job.state, TheContractorJob.STATE.ACCEPTED, "the poster's job not missed")
    assertEquals(job.posting.state, TCOwnJobPosting.STATE.RETURNED)
    assertTrue(TheContractorAllocation.isAllocatable(job))
    local told = messagesOf(tc, 1, TCOwnJobPosting.NOT_TAKEN_KIND)
    assertEquals(#told, 1)
    assertEquals(told[1].titleKey, "tc_postJob_handedBackTitle")
    assertEquals(told[1].bodyKey, "tc_postJob_handedBackBody")
    assertEquals(told[1].args[4], "$money_" .. fee)
end)

test("handing back: only the contractor's own live copy of a taken post", function()
    local _, tc = setup()
    local job, contractorJob = takeOn(tc)
    assertEquals(TCOwnJobPosting.getHandBackProblem(1, contractorJob), "tc_postJob_problemNotPosted", "not the poster")
    assertEquals(TCOwnJobPosting.getHandBackProblem(2, job), "tc_postJob_problemNotPosted", "not the poster's job")
    assertEquals(TCOwnJobPosting.callOff(1, job.id), nil)
    assertEquals(TCOwnJobPosting.getHandBackProblem(2, contractorJob), "tc_ownJob_problemGone", "not once called off")
end)

test("calling off and handing back go through the own-field request", function()
    local _, tc = setup()
    local job, contractorJob = takeOn(tc)
    local problem = TCOwnFieldJobs.handleRequest({ kind = TCOwnFieldJobs.KIND.HAND_BACK, farmId = 2,
        jobId = contractorJob.id })
    assertEquals(problem, nil)
    assertEquals(job.posting.state, TCOwnJobPosting.STATE.RETURNED)

    local _, tc2 = setup()
    local job2 = takeOn(tc2)
    problem = TCOwnFieldJobs.handleRequest({ kind = TCOwnFieldJobs.KIND.CALL_OFF, farmId = 1, jobId = job2.id })
    assertEquals(problem, nil)
    assertEquals(job2.posting.state, TCOwnJobPosting.STATE.RETURNED)
end)

-- Farms deleted ----------------------------------------------------------------------------

test("the poster deleted owing: its contractor's paid at once, the invoice liquidated", function()
    local world, tc = setup()
    local _, contractorJob = takeOn(tc)
    tc.Jobs:completeJob(contractorJob, true)
    local invoice = tc.Finances:getInvoiceForJob(2, contractorJob.id)

    TCOwnJobPosting.onFarmDeleted(1)
    assertEquals(invoice.status, TheContractorFinances.STATUS.PAID)
    assertEquals(invoice.liquidated, true)
    assertEquals(world.balances[2], 1000 + invoice.amount)
    assertEquals(#world.money, 1, "nothing taken from the farm that's gone")

    TCOwnJobPosting.forgetFarm(1)
    tc.Finances:forgetFarm(1)
    assertEquals(invoice.payerFarmId, nil, "a new farm with its id owes nothing")
    assertTrue(contractorJob.customerFarmGone and contractorJob.customerFarmId == nil, "its customer gone")
    assertTrue(contractorJob:isPostedJob(), "still a posted job")
end)

test("the poster deleted mid-job: the contractor's job is called off", function()
    local world, tc = setup()
    local _, contractorJob = takeOn(tc)
    TCOwnJobPosting.onFarmDeleted(1)
    assertEquals(contractorJob.state, TheContractorJob.STATE.MISSED)
    assertEquals(world.find("reputation").args[3], 0, "no penalty")
end)

test("the contractor deleted: its unfinished job comes back to the poster", function()
    local _, tc = setup()
    local job = takeOn(tc)
    TCOwnJobPosting.onFarmDeleted(2)
    assertEquals(job.posting.state, TCOwnJobPosting.STATE.RETURNED)
    assertEquals(messagesOf(tc, 1, TCOwnJobPosting.NOT_TAKEN_KIND)[1].bodyKey, "tc_postJob_notTakenBodyGone")
    assertTrue(TheContractorAllocation.isAllocatable(job))
end)

test("the contractor deleted with its invoice unpaid: the poster's never charged", function()
    local world, tc = setup()
    local _, contractorJob = takeOn(tc)
    tc.Jobs:completeJob(contractorJob, true)
    TCOwnJobPosting.onFarmDeleted(2)
    tc.Finances:forgetFarm(2)
    assertEquals(tc.Finances:getInvoiceForJob(2, contractorJob.id), nil, "gone with it")
    setDay(TODAY + 10)
    tc.Finances:onDayChanged()
    assertEquals(world.balances[1], 1000)
end)

test("a company asked that's deleted counts as a no", function()
    local _, tc = setup()
    local job = makePost()
    TCOwnJobPosting.onFarmDeleted(3)
    assertEquals(job.posting.state, TCOwnJobPosting.STATE.OPEN)
    TCOwnJobPosting.decline(2, 1, job.id)
    assertEquals(job.posting.state, TCOwnJobPosting.STATE.RETURNED)
end)

-- Calendar, save and the client's copy ---------------------------------------------------------

test("a calendar change moves the invoice's due and payment days together", function()
    local _, tc = setup()
    local _, contractorJob = takeOn(tc)
    tc.Jobs:completeJob(contractorJob, true)
    local invoice = tc.Finances:getInvoiceForJob(2, contractorJob.id)
    TCCalendar.remapDay = function(day) return day ~= nil and day + 3 or nil end
    tc.Finances:remapDates({}, {})
    assertEquals(invoice.dueDay, TODAY + 13)
    assertEquals(invoice.paymentDay, TODAY + 13)
    assertEquals(contractorJob.invoiceDueDay, TODAY + 13)
end)

test("the post, the contractor's poster and the invoice's payer survive a save and reach clients", function()
    local _, tc = setup()
    local job = makePost(130)
    TCOwnJobPosting.decline(3, 1, job.id)
    local _, contractorJob = TCOwnJobPosting.accept(2, 1, job.id)
    contractorJob.state = TheContractorJob.STATE.ALLOCATED
    tc.Jobs:completeJob(contractorJob, true)
    local invoice = tc.Finances:getInvoiceForJob(2, contractorJob.id)
    invoice.liquidated = true

    local function checkPoster(copy)
        assertEquals(copy.posting.state, TCOwnJobPosting.STATE.TAKEN)
        assertEquals(copy.posting.pricePercent, 130)
        assertEquals(copy.posting.price, job.posting.price)
        assertEquals(table.concat(copy.posting.askedFarmIds, ","), "2,3")
        assertEquals(copy.posting.declinedBy[3], true)
        assertEquals(copy.posting.postedDay, TODAY)
        assertEquals(copy.posting.contractorFarmId, 2)
        assertEquals(copy.posting.contractorJobId, contractorJob.id)
    end
    local function checkContractor(copy)
        assertEquals(copy.customerFarmId, 1)
        assertEquals(copy.postedJob.farmId, 1)
        assertEquals(copy.postedJob.jobId, job.id)
        assertEquals(copy.customerFarmGone, false)
    end
    local function checkInvoice(copy)
        assertEquals(copy.payerFarmId, 1)
        assertEquals(copy.liquidated, true)
    end

    local xmlFile = {}
    tc.Jobs:saveToXmlFile(xmlFile)
    tc.Finances:saveToXmlFile(xmlFile)
    local jobs = TheContractorJobs.new()
    jobs:loadFromXMLFile(xmlFile)
    checkPoster(jobs:getJob(1, job.id))
    checkContractor(jobs:getJob(2, contractorJob.id))
    local finances = TheContractorFinances.new()
    finances:loadFromXMLFile(xmlFile)
    checkInvoice(finances:getInvoice(invoice.id))

    local stream = { values = {}, position = 0 }
    TheContractorJobs.writeJob(stream, job)
    TheContractorJobs.writeJob(stream, contractorJob)
    TheContractorFinances.writeInvoice(stream, invoice)
    checkPoster(TheContractorJobs.readJob(stream))
    checkContractor(TheContractorJobs.readJob(stream))
    checkInvoice(TheContractorFinances.readInvoice(stream))
end)

test("both halves are held in the save while the other needs them", function()
    local _, tc = setup()
    tc.Claims.pendingClaims = {}
    tc.RepairContracts = {}
    tc.Cooldown.entriesByFarm = {}
    tc.RandomEvents.incidents = {}
    local job, contractorJob = takeOn(tc)
    local held = TheContractorJobs.getHeldJobIds()
    assertTrue(held[job.id] and held[contractorJob.id], "both live")
    tc.Jobs:completeJob(contractorJob, true)
    held = TheContractorJobs.getHeldJobIds()
    assertTrue(held[job.id], "the poster's, while the invoice is unpaid")
end)

-- The crop -----------------------------------------------------------------------------------

test("a contractor's hired harvest is carted to the poster's silos, and held when they're full", function()
    local world, tc = setup()
    local posterSilo = world:addStorage({ farmId = 1, levels = { [FillType.WHEAT] = 0 }, capacity = 600 })
    world:addPlaceable({ farmId = 1, specs = { spec_silo = { storages = { posterSilo } } } })
    local ownSilo = world:addStorage({ farmId = 2, levels = { [FillType.WHEAT] = 0 }, capacity = 100000 })
    world:addPlaceable({ farmId = 2, specs = { spec_silo = { storages = { ownSilo } } } })
    local job = tc.Jobs:createJob(2, "harvest", 1, 3, 1, 1, 1000, true, "WHEAT", TODAY + 5, false, nil, nil, nil, nil,
        nil, nil, nil, nil, nil, nil, nil, nil, false, { farmId = 1, jobId = 99 })
    job.assignedWorkerId = 4
    local combine = world:addVehicle({ name = "Combine",
        fillUnits = { { capacity = 1000, level = 800, fillType = FillType.WHEAT } } })
    combine.spec_combine = { fillUnitIndex = 1 }
    job.assignedEquipmentIds = { combine.id }

    assertTrue(TCHaulage.isOwnCropJob(job) and not TCHaulage.isCustomerCropJob(job), "the poster's crop")
    TCHaulage.emptyHarvestersAfterJob(job)
    assertEquals(posterSilo:getFillLevel(FillType.WHEAT), 600, "into the poster's silos")
    assertEquals(ownSilo:getFillLevel(FillType.WHEAT), 0, "never the contractor's")
    combine.fillUnits[1].level = 800
    assertEquals(TCHaulage.getOwnCropHold(job), TCJobSupplies.STATUS.NO_CUSTOMER_STORAGE)
end)

test("a contractor's copy keeps the poster's silo for the crop", function()
    local world, tc = setup()
    local storage = world:addStorage({ farmId = 1, levels = { [FillType.WHEAT] = 0 }, capacity = 600 })
    world:addPlaceable({ farmId = 1, uniqueId = "posterSilo", specs = { spec_silo = { storages = { storage } } } })
    local job = makePost()
    job.cropSiloUniqueId = "posterSilo"
    local _, contractorJob = TCOwnJobPosting.accept(2, 1, job.id)
    assertEquals(contractorJob.cropSiloUniqueId, "posterSilo")
end)
