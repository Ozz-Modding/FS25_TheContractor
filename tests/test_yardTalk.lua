-- 130: talking to staff on their spots and farmers in their yards. The
-- day's morale lift for a worker (none for temps and office staff), the
-- day's opinion lift for a farmer up to the chat ceiling, a curt farmer,
-- "any work going?" once a day, taking on a favour or offer in a
-- conversation, letting a worker go in one (210), the save, a deleted farm
-- and a retired farmer; the lines a
-- conversation picks (by key) and what it asks the server; the request
-- event; and what Shift+R sets up.
--
-- The real relationships, TCYardTalk, YardTalk, TCYardTalkWorld and
-- TCCustomizePrompt; staff, jobs, farmers and the conversation box faked.

local FARMER_ID = 7
local WORKER_ID = 5
local TEMP_ID = 6
local OFFICE_ID = 9

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    Environment = { PERIODS_IN_YEAR = 12 }
    Season = { SPRING = 0, SUMMER = 1, AUTUMN = 2, WINTER = 3 }
    MathUtil = { vector2Length = function(x, z) return math.sqrt(x * x + z * z) end }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    g_currentMission.environment = {
        currentYear = 1, currentPeriod = 1, currentDayInPeriod = 1, daysPerPeriod = 10,
        plannedDaysPerPeriod = 10, currentMonotonicDay = 20, currentHour = 10, dayTime = 10 * 3600000,
    }

    TheContractorWorker = { STATUS = { IDLE = "idle", ASSIGNED = "assigned", SHOW = "atShow" } }
    TheContractorJob = { STATE = { OFFERED = 1, NEGOTIATING = 2, ACCEPTED = 3, DECLINED = 4 } }
    world.releaseCost = { years = 1, noticeWeeks = 1, noticePay = 300, redundancyWeeks = 0, redundancyPay = 0,
        total = 300 }
    TheContractorStaff = {
        isTemp = function(worker) return worker.agency ~= nil end,
        getListName = function(worker) return worker.name end,
        getReleaseCost = function() return world.releaseCost end,
        formatWeeks = function(weeks) return tostring(weeks) end,
        formatService = function(years) return tostring(years) end,
        formatNotice = function(weeks) return tostring(weeks) end,
    }
    TheContractorWorkingHours = {
        getNow = function() return world.now or 600 end,
        isWorkingTime = function(minutes) return minutes >= 420 and minutes < 1020 end,
    }
    TCIdleStaff = {
        figures = {},
        isAbout = function(worker) return worker.status == "idle" end,
        isFarmStaff = function(_, farmId, id)
            return farmId == 1 and (id == WORKER_ID or id == TEMP_ID or id == OFFICE_ID)
        end,
    }
    TheContractorMorale = {
        getBand = function(morale)
            if morale >= 75 then return "happy" elseif morale >= 50 then return "content"
            elseif morale >= 30 then return "unsettled" end
            return "unhappy"
        end,
    }
    world.acceptProblem = nil
    TheContractorJobs = { getAcceptProblem = function() return world.acceptProblem end }
    TheContractorRepairContracts = {
        isWorkshopJob = function(job) return job.workshop ~= nil end,
        isFavourJob = function(job) return job.workshop ~= nil and job.workshop.favour == true end,
        isReadyToQuote = function(job) return job.workshop ~= nil and job.workshop.inspected == true end,
    }
    -- 214: a favour has a fixed price; field work and repairs are quoted for.
    TheContractorJobGeneration = { JOB_TYPES = { adsFavour = { favour = true, fixedPrice = true } } }

    world:load("src/util/TCShowStands.lua")
    world:load("src/util/TCYardTalk.lua")
    world:load("src/business/YardTalk.lua")
    world:load("src/events/TCYardTalkEvent.lua")

    local tc = g_currentMission.TheContractor
    world.tc = tc
    world:addRelationships()
    world.companies = { [1] = true }
    tc.Company = { hasCompany = function(_, farmId) return world.companies[farmId] == true end }
    local function isLeaving(worker) return worker.leaving == true end
    world.workers = {
        [WORKER_ID] = { id = WORKER_ID, farmId = 1, name = "Worker", status = "idle", morale = 60,
            isLeaving = isLeaving },
        [TEMP_ID] = { id = TEMP_ID, farmId = 1, name = "Temp", status = "idle", morale = 60, agency = {},
            isLeaving = isLeaving },
    }
    -- 210: let go as Staff:releaseWorker does (refusing temps and drivers).
    world.released = {}
    tc.Staff = {
        workersByFarm = { [1] = world.workers },
        releaseWorker = function(_, farmId, workerId)
            local worker = world.workers[workerId]
            if farmId ~= 1 or worker == nil or worker.agency ~= nil or worker.status == "driving" then
                return false
            end
            table.insert(world.released, { farmId = farmId, workerId = workerId })
            world.workers[workerId] = nil
            return true
        end,
    }
    tc.Office = {
        getMemberById = function(_, farmId, id)
            return (farmId == 1 and id == OFFICE_ID) and { id = OFFICE_ID, name = "Office" } or nil
        end,
    }
    world.moraleLifts = {}
    tc.Morale = {
        adjust = function(_, farmId, workers, delta, notify)
            for _, worker in ipairs(workers) do
                table.insert(world.moraleLifts, { farmId = farmId, workerId = worker.id, delta = delta,
                    notify = notify })
            end
        end,
    }
    world.people = { [FARMER_ID] = { id = FARMER_ID, name = "Farmer" }, [8] = { id = 8, name = "Other" } }
    tc.Farmers = { getPerson = function(_, id) return world.people[id] end }
    world.offers = {}
    tc.JobGeneration = {
        generateForFarm = function(_, farmId, offerSource, customerId)
            table.insert(world.offers, { farmId = farmId, offerSource = offerSource, customerId = customerId })
            return { id = 100 + #world.offers }
        end,
    }
    world.jobs = {}
    world.transitions = {}
    tc.Jobs = {
        jobsByFarm = { [1] = world.jobs },
        getJob = function(_, farmId, jobId)
            return farmId == 1 and world.jobs[jobId] or nil
        end,
        transitionJobState = function(_, farmId, jobId, state, playerName)
            table.insert(world.transitions, { farmId = farmId, jobId = jobId, state = state, playerName = playerName })
            world.jobs[jobId].state = state
            return true
        end,
    }
    tc.YardTalk = TheContractorYardTalk.new()
    tc.YardTalk.random = function() return world.roll or 0.5 end
    world.yardTalk = tc.YardTalk
    return world
end

-- A job of the farm's from the farmer: def { id, state, workshop, refuel }.
local function addJob(world, def)
    local job = { id = def.id, farmId = 1, customerId = def.customerId or FARMER_ID,
        state = def.state or TheContractorJob.STATE.OFFERED, workshop = def.workshop, refuel = def.refuel,
        jobType = def.workshop ~= nil and def.workshop.favour and "adsFavour" or "plow" }
    function job:getTypeText() return "type" end
    function job:getLocationText() return "place" end
    world.jobs[job.id] = job
    return job
end

local R, A = nil, nil

-- Staff ------------------------------------------------------------------------------------------------

test("a worker's first chat of the day lifts their morale, quietly; later ones that day don't", function()
    local world = setup()
    R, A = TCYardTalk.REQUEST, TCYardTalk.ANSWER
    local yardTalk = world.yardTalk
    assertEquals(yardTalk:handleRequest(1, R.STAFF, WORKER_ID), A.OK)
    assertEquals(#world.moraleLifts, 1)
    assertEquals(world.moraleLifts[1].workerId, WORKER_ID)
    assertEquals(world.moraleLifts[1].delta, TCYardTalk.STAFF_MORALE)
    assertEquals(world.moraleLifts[1].notify, false, "no notification")
    assertEquals(yardTalk:handleRequest(1, R.STAFF, WORKER_ID), A.OK)
    assertEquals(#world.moraleLifts, 1, "once a day")
    g_currentMission.environment.currentMonotonicDay = 21
    yardTalk:handleRequest(1, R.STAFF, WORKER_ID)
    assertEquals(#world.moraleLifts, 2, "again the next day")
end)

test("temps and office staff chat for nothing; someone not about, or another farm's, isn't there to talk to", function()
    local world = setup()
    local yardTalk = world.yardTalk
    assertEquals(yardTalk:handleRequest(1, R.STAFF, TEMP_ID), A.OK)
    assertEquals(yardTalk:handleRequest(1, R.STAFF, OFFICE_ID), A.OK)
    assertEquals(#world.moraleLifts, 0)
    world.workers[WORKER_ID].status = "assigned"
    assertEquals(yardTalk:handleRequest(1, R.STAFF, WORKER_ID), A.NOT_HERE, "out on a job")
    assertEquals(yardTalk:handleRequest(2, R.STAFF, OFFICE_ID), A.NOT_HERE, "another farm's")
    assertEquals(#world.moraleLifts, 0)
    -- 172: ringside at the show on the day off.
    world.workers[WORKER_ID].status = "atShow"
    assertEquals(yardTalk:handleRequest(1, R.STAFF, WORKER_ID), A.OK)
    assertEquals(#world.moraleLifts, 1)
end)

test("letting a worker go in a chat lets them go on the server; temps, office staff, drivers and other farms' can't be", function()
    local world = setup()
    local yardTalk = world.yardTalk
    assertEquals(yardTalk:handleRequest(1, R.RELEASE, TEMP_ID), A.CANT_RELEASE, "a temp's booking runs its length")
    assertEquals(yardTalk:handleRequest(1, R.RELEASE, OFFICE_ID), A.NOT_HERE, "office staff aren't workers")
    assertEquals(yardTalk:handleRequest(2, R.RELEASE, WORKER_ID), A.NOT_HERE, "another farm's")
    world.workers[WORKER_ID].status = "driving"
    assertEquals(yardTalk:handleRequest(1, R.RELEASE, WORKER_ID), A.CANT_RELEASE, "out driving")
    assertEquals(#world.released, 0)
    world.workers[WORKER_ID].status = "idle"
    assertEquals(yardTalk:handleRequest(1, R.RELEASE, WORKER_ID), A.RELEASED)
    assertEquals(#world.released, 1)
    assertEquals(world.released[1].workerId, WORKER_ID)
    assertEquals(world.released[1].farmId, 1)
    assertEquals(yardTalk:handleRequest(1, R.RELEASE, WORKER_ID), A.NOT_HERE, "gone")
end)

-- Farmers ----------------------------------------------------------------------------------------------

test("a farmer's first chat of the day lifts their opinion, never past the chat ceiling, without word getting round", function()
    local world = setup()
    local relationships = world.tc.Relationships
    local yardTalk = world.yardTalk
    assertEquals(yardTalk:handleRequest(1, R.FARMER, FARMER_ID), A.OK)
    assertEquals(relationships:getScore(1, FARMER_ID), TCYardTalk.FARMER_OPINION)
    yardTalk:handleRequest(1, R.FARMER, FARMER_ID)
    assertEquals(relationships:getScore(1, FARMER_ID), TCYardTalk.FARMER_OPINION, "once a day")

    assertEquals(TCYardTalk.getChatLift(0), TCYardTalk.FARMER_OPINION)
    assertEquals(TCYardTalk.getChatLift(TCYardTalk.CHAT_CEILING - 1), 1)
    assertEquals(TCYardTalk.getChatLift(TCYardTalk.CHAT_CEILING), 0)
    assertEquals(TCYardTalk.getChatLift(60), 0, "work got them there")

    relationships:applyScore(1, 8, TCYardTalk.CHAT_CEILING)
    yardTalk:handleRequest(1, R.FARMER, 8)
    assertEquals(relationships:getScore(1, 8), TCYardTalk.CHAT_CEILING, "chat alone stops at the ceiling")
    -- A chat counts as dealing with them (the drift holds off).
    assertEquals(relationships.lastDealings[1][FARMER_ID] ~= nil, true)
end)

test("a farmer who's fallen out is curt and gives nothing", function()
    local world = setup()
    local relationships = world.tc.Relationships
    local yardTalk = world.yardTalk
    relationships:applyScore(1, FARMER_ID, TheContractorRelationships.REFUSES_BELOW - 5)
    assertEquals(yardTalk:handleRequest(1, R.FARMER, FARMER_ID), A.REFUSED)
    assertEquals(relationships:getScore(1, FARMER_ID), TheContractorRelationships.REFUSES_BELOW - 5)
    assertEquals(yardTalk:handleRequest(1, R.ASK, FARMER_ID), A.REFUSED)
    assertEquals(#world.offers, 0)
    assertEquals(yardTalk:handleRequest(1, R.FARMER, 99), A.NOT_HERE, "nobody")
end)

test("any work going: once a farm per farmer per day, the show's roll, an offer from their fields", function()
    local world = setup()
    local yardTalk = world.yardTalk
    world.roll = 0.01
    local answer, jobId = yardTalk:handleRequest(1, R.ASK, FARMER_ID)
    assertEquals(answer, A.OFFER)
    assertEquals(jobId, 101)
    assertEquals(world.offers[1].offerSource, TheContractorYardTalk.OFFER_SOURCE)
    assertEquals(world.offers[1].customerId, FARMER_ID)
    assertEquals(yardTalk:handleRequest(1, R.ASK, FARMER_ID), A.ASKED, "asked already today")
    assertEquals(#world.offers, 1)

    world.roll = 0.99
    assertEquals(yardTalk:handleRequest(1, R.ASK, 8), A.NO_WORK)
    assertEquals(#world.offers, 1)
    g_currentMission.environment.currentMonotonicDay = 21
    world.roll = 0.01
    assertEquals(yardTalk:handleRequest(1, R.ASK, FARMER_ID), A.OFFER, "a new day")

    world.companies[1] = nil
    assertEquals(yardTalk:handleRequest(1, R.ASK, 8), A.NO_COMPANY)
end)

test("Yes takes on a favour; never a field job or a repair, which are quoted for; a gone offer is gone", function()
    local world = setup()
    local yardTalk = world.yardTalk
    local STATE = TheContractorJob.STATE
    addJob(world, { id = 1, workshop = { favour = true } })
    addJob(world, { id = 2, workshop = {} })
    addJob(world, { id = 3, workshop = { inspected = true } })
    addJob(world, { id = 4, state = STATE.ACCEPTED })
    addJob(world, { id = 5, customerId = 8 })
    addJob(world, { id = 6 })

    local answer, value = yardTalk:handleRequest(1, R.ACCEPT, FARMER_ID, { jobId = 1, playerName = "Me" })
    assertEquals(answer, A.ACCEPTED)
    assertEquals(value, 1)
    assertEquals(world.transitions[1].state, STATE.ACCEPTED)
    assertEquals(world.transitions[1].playerName, "Me")
    assertEquals(yardTalk:handleRequest(1, R.ACCEPT, FARMER_ID, { jobId = 2 }), A.CANT_ACCEPT, "not inspected yet")
    assertEquals(yardTalk:handleRequest(1, R.ACCEPT, FARMER_ID, { jobId = 3 }), A.CANT_ACCEPT, "inspected: still quoted for")
    assertEquals(yardTalk:handleRequest(1, R.ACCEPT, FARMER_ID, { jobId = 4 }), A.GONE, "taken on already")
    assertEquals(yardTalk:handleRequest(1, R.ACCEPT, FARMER_ID, { jobId = 5 }), A.GONE, "another farmer's")
    assertEquals(yardTalk:handleRequest(1, R.ACCEPT, FARMER_ID, { jobId = 77 }), A.GONE)
    assertEquals(yardTalk:handleRequest(1, R.ACCEPT, FARMER_ID, { jobId = 6 }), A.CANT_ACCEPT, "a field job: quote it")
    world.acceptProblem = "no tools"
    assertEquals(yardTalk:handleRequest(1, R.ACCEPT, FARMER_ID, { jobId = 6 }), A.CANT_ACCEPT)
    assertEquals(#world.transitions, 1)
end)

-- Kept ---------------------------------------------------------------------------------------------------

test("today's chats and asks are saved (only today's), a deleted farm's go and a retired farmer's pass on", function()
    local world = setup()
    local yardTalk = world.yardTalk
    yardTalk:handleRequest(1, R.STAFF, WORKER_ID)
    yardTalk:handleRequest(1, R.FARMER, FARMER_ID)
    world.roll = 0.99
    yardTalk:handleRequest(1, R.ASK, FARMER_ID)
    yardTalk.talked[1]["f8"] = 3

    local xml = {}
    yardTalk:saveToXmlFile(xml)
    local loaded = TheContractorYardTalk.new()
    loaded:loadFromXMLFile(xml)
    assertTrue(loaded:hasTalkedToday(1, TheContractorYardTalk.getStaffKey(WORKER_ID)))
    assertTrue(loaded:hasTalkedToday(1, TheContractorYardTalk.getFarmerKey(FARMER_ID)))
    assertTrue(loaded:hasAskedToday(1, FARMER_ID))
    assertEquals(loaded.talked[1]["f8"], nil, "an old day isn't saved")

    assertEquals(yardTalk:replacePerson(FARMER_ID, 12), 2, "the chat and the ask")
    assertTrue(yardTalk:hasTalkedToday(1, TheContractorYardTalk.getFarmerKey(12)))
    assertTrue(yardTalk:hasAskedToday(1, 12))
    assertEquals(yardTalk:hasAskedToday(1, FARMER_ID), false)

    yardTalk:forgetFarm(1)
    assertEquals(yardTalk:hasTalkedToday(1, TheContractorYardTalk.getStaffKey(WORKER_ID)), false)
    assertEquals(yardTalk:hasAskedToday(1, 12), false)
end)

test("a request goes to the server and its answer back to that client", function()
    local world = setup()
    local sent = {}
    g_currentMission.connectionsToPlayer = {}
    local client = { getIsServer = function() return false end, sendEvent = function(_, event) table.insert(sent, event) end }
    g_currentMission.connectionsToPlayer[client] = { farmId = 1 }

    local request = TCYardTalkEvent.newRequest(1, R.ACCEPT, FARMER_ID, 1, 42)
    addJob(world, { id = 1, workshop = { favour = true } })
    local stream = world:newStream()
    request:writeStream(stream)
    local received = TCYardTalkEvent.emptyNew()
    received:readStream(stream, client)
    assertEquals(#sent, 1)
    local answer = sent[1]
    assertEquals(answer.isAnswer, true)
    assertEquals(answer.token, 42)
    assertEquals(answer.answer, A.ACCEPTED)
    assertEquals(answer.value, 1)

    -- Another farm's player can't talk for this one.
    g_currentMission.connectionsToPlayer[client] = { farmId = 2 }
    local stream2 = world:newStream()
    TCYardTalkEvent.newRequest(1, R.STAFF, WORKER_ID, 0, 43):writeStream(stream2)
    TCYardTalkEvent.emptyNew():readStream(stream2, client)
    assertEquals(#sent, 1)
end)

-- Lines (pure) --------------------------------------------------------------------------------------------

test("a greeting for the staff member's mood or place, and a farmer's for how they feel", function()
    setup()
    assertEquals(TCYardTalk.getStaffGreeting({}, "happy"), "staffHappy")
    assertEquals(TCYardTalk.getStaffGreeting({}, "unhappy"), "staffUnhappy")
    assertEquals(TCYardTalk.getStaffGreeting({ isLate = true }, "happy"), "staffLate")
    assertEquals(TCYardTalk.getStaffGreeting({ isTemp = true, isLate = true }, "happy"), "staffTemp")
    assertEquals(TCYardTalk.getStaffGreeting({ isOffice = true }, nil), "staffOffice")
    assertEquals(TCYardTalk.getStaffGreeting({ atShow = true, isOffice = true }, nil), "staffShow")
    assertEquals(TCYardTalk.getFarmerGreeting(60), "farmerGood")
    assertEquals(TCYardTalk.getFarmerGreeting(15), "farmerGood")
    assertEquals(TCYardTalk.getFarmerGreeting(0), "farmerNeutral")
    assertEquals(TCYardTalk.getFarmerGreeting(-30), "farmerPoor")

    local talk = TCYardTalk.getSmallTalk({ isWet = true, season = Season.SUMMER, eventKey = "Show" })
    assertEquals(table.concat(talk, ","), "talkWet,talkShow", "rain over the season")
    assertEquals(table.concat(TCYardTalk.getSmallTalk({ season = Season.WINTER }), ","), "talkWinter")
    assertEquals(table.concat(TCYardTalk.getSmallTalk({ season = Season.AUTUMN, eventKey = "Auctions" }), ","),
        "talkAutumn,talkAuction")
end)

test("a permanent worker in the yard can be let go, quoting what they're owed as the release dialog does", function()
    setup()
    assertEquals(TCYardTalk.canLetGo({}), true)
    assertEquals(TCYardTalk.canLetGo({ isLate = true }), true, "kept on after hours")
    assertEquals(TCYardTalk.canLetGo({ isTemp = true }), false)
    assertEquals(TCYardTalk.canLetGo({ isOffice = true }), false)
    assertEquals(TCYardTalk.canLetGo({ atShow = true }), false)

    assertEquals(TCYardTalk.getLetGoLine(false, { total = 300, redundancyPay = 0 }), "letGoNotice")
    assertEquals(TCYardTalk.getLetGoLine(false, { total = 900, redundancyPay = 600 }), "letGoRedundancy")
    assertEquals(TCYardTalk.getLetGoLine(true, { total = 200, redundancyPay = 0 }), "letGoLeaving")
    assertEquals(TCYardTalk.getLetGoLine(true, { total = 0, redundancyPay = 0 }), "letGoLeavingNow")
    -- 211: on a third strike, whether leaving or not.
    assertEquals(TCYardTalk.getLetGoLine(false, { total = 0, redundancyPay = 0, dismissed = true }), "letGoDismissed")
    assertEquals(TCYardTalk.getLetGoLine(true, { total = 0, redundancyPay = 0, dismissed = true }), "letGoDismissed")
end)

test("every line a conversation can say has its text", function()
    local world = setup()
    for name, count in pairs(TCYardTalk.LINES) do
        for variant = 1, count do
            assertTrue(world.texts[TCYardTalk.getLineKey(name, variant)] ~= nil, name .. " " .. variant)
        end
        assertEquals(world.texts[TCYardTalk.getLineKey(name, count) .. "x"], nil)
    end
    for _, name in pairs(TCYardTalk.ANSWER_LINES) do
        assertTrue(TCYardTalk.LINES[name] ~= nil, name)
    end
    for _, key in ipairs({ "prompt", "optionKeepItUp", "optionSeeYou", "optionAsk", "optionBye", "optionYes",
        "optionNotYet", "optionInvoice", "optionLetGo", "optionLetGoYes", "optionLetGoNo" }) do
        assertTrue(world.texts["tc_yardTalk_" .. key] ~= nil, key)
    end
end)

-- Conversations (the client) ----------------------------------------------------------------------------

-- The world module with the box faked: every line said is recorded by key
-- (g_i18n gives the key back), with its options, and answered by the test.
local function setupConversation()
    local world = setup()
    world.said = {}
    world.finished = 0
    TCConversation = {
        active = false,
        start = function() TCConversation.active = true return true end,
        isActive = function() return TCConversation.active end,
        isAvailable = function() return true end,
        getSession = function() return 1 end,
        say = function(text, options, onAnswer)
            table.insert(world.said, { text = text, options = options, onAnswer = onAnswer })
        end,
        finish = function() world.finished = world.finished + 1 TCConversation.active = false end,
    }
    g_i18n.getText = function(_, key)
        assert(world.texts[key] ~= nil, "missing l10n key " .. key)
        return key
    end
    TCShelter = { isWet = false }
    TCYardFarmers = { figures = {}, getMachineJob = function() return world.machineJob, world.machineVehicle end }
    math.random = function(a, b)
        if a == nil then
            return 0.99
        end
        return a
    end
    world:load("src/util/TCYardTalkWorld.lua")
    world.requests = {}
    local handle = world.yardTalk.handleRequest
    world.yardTalk.handleRequest = function(yardTalk, farmId, request, personId, extra)
        table.insert(world.requests, { request = request, personId = personId, jobId = extra and extra.jobId })
        return handle(yardTalk, farmId, request, personId, extra)
    end
    return world
end

local function last(world)
    return world.said[#world.said]
end

test("a worker's greeting is their mood's and the chat's noted; Keep it up gets a thanks", function()
    local world = setupConversation()
    world.workers[WORKER_ID].morale = 80
    TCYardTalkWorld.talkToStaff(WORKER_ID)
    assertEquals(world.requests[1].request, R.STAFF)
    assertEquals(last(world).text, "tc_yardTalk_staffHappy_1")
    assertEquals(#last(world).options, 3, "and letting them go")
    last(world).onAnswer(1)
    assertEquals(last(world).text, "tc_yardTalk_staffThanks_1")
    assertEquals(#world.moraleLifts, 1)

    TCYardTalkWorld.talkToStaff(OFFICE_ID)
    assertEquals(last(world).text, "tc_yardTalk_staffOffice_1")
    TCYardTalkWorld.talkToStaff(WORKER_ID, { atShow = true })
    assertEquals(last(world).text, "tc_yardTalk_staffShow_1")
end)

test("a permanent worker's chat offers letting them go: they quote what they're owed, Yes lets them go, Forget it doesn't", function()
    local world = setupConversation()
    -- Temps, office staff and the show's ringside: Keep it up and See you only.
    TCYardTalkWorld.talkToStaff(TEMP_ID)
    assertEquals(#last(world).options, 2)
    TCYardTalkWorld.talkToStaff(OFFICE_ID)
    assertEquals(#last(world).options, 2)
    TCYardTalkWorld.talkToStaff(WORKER_ID, { atShow = true })
    assertEquals(#last(world).options, 2)

    TCYardTalkWorld.talkToStaff(WORKER_ID)
    assertEquals(last(world).options[3], "tc_yardTalk_optionLetGo")
    last(world).onAnswer(3)
    assertEquals(last(world).text, "tc_yardTalk_letGoNotice_1")
    assertEquals(last(world).options[1], "tc_yardTalk_optionLetGoYes")
    last(world).onAnswer(2)
    assertEquals(last(world).text, "tc_yardTalk_letGoKept_1")
    assertEquals(#world.released, 0, "Forget it lets nobody go")

    -- Owed redundancy, and already leaving: their own quotes.
    world.releaseCost = { years = 3, noticeWeeks = 3, noticePay = 900, redundancyWeeks = 3, redundancyPay = 900,
        total = 1800 }
    TCYardTalkWorld.talkToStaff(WORKER_ID)
    last(world).onAnswer(3)
    assertEquals(last(world).text, "tc_yardTalk_letGoRedundancy_1")
    world.workers[WORKER_ID].leaving = true
    world.releaseCost = { years = 3, noticeWeeks = 0, noticePay = 0, redundancyWeeks = 0, redundancyPay = 0,
        total = 0 }
    TCYardTalkWorld.talkToStaff(WORKER_ID)
    last(world).onAnswer(3)
    assertEquals(last(world).text, "tc_yardTalk_letGoLeavingNow_1")

    local before = #world.requests
    last(world).onAnswer(1)
    assertEquals(world.requests[before + 1].request, R.RELEASE)
    assertEquals(world.requests[before + 1].personId, WORKER_ID)
    assertEquals(#world.released, 1)
    assertEquals(last(world).text, "tc_yardTalk_letGoDone_1")
end)

test("a fallen-out farmer is curt; one with nothing to raise offers Any work going, which asks the server", function()
    local world = setupConversation()
    world.tc.Relationships:applyScore(1, 8, TheContractorRelationships.REFUSES_BELOW - 1)
    TCYardTalkWorld.talkToFarmer(8)
    assertEquals(last(world).text, "tc_yardTalk_farmerCurt_1")
    assertEquals(#world.requests, 0, "nothing noted")

    TCYardTalkWorld.talkToFarmer(FARMER_ID)
    assertEquals(world.requests[1].request, R.FARMER)
    assertEquals(last(world).text, "tc_yardTalk_farmerNeutral_1")
    assertEquals(last(world).options[1], "tc_yardTalk_optionAsk")
    world.roll = 0.01
    last(world).onAnswer(1)
    assertEquals(world.requests[2].request, R.ASK)
    assertEquals(last(world).text, "tc_yardTalk_offer_1")

    world.companies[1] = nil
    TCYardTalkWorld.talkToFarmer(FARMER_ID)
    assertEquals(#last(world).options, 0, "no company: nothing to ask")
end)

test("a farmer with an overdue invoice can be asked about it, fallen out or not", function()
    local world = setupConversation()
    TheContractorFinances = { CHASE_RESULT = { NOTHING_OWED = 1, ASKED = 2, PAID = 3, TOMORROW = 4, FOBBED_OFF = 5 } }
    local RESULT = TheContractorFinances.CHASE_RESULT
    local owed = { [FARMER_ID] = { {} }, [8] = { {} } }
    local result = RESULT.PAID
    world.tc.Finances = {
        getOverdueInvoicesOf = function(_, farmId, personId) return farmId == 1 and owed[personId] or {} end,
        chaseInvoices = function() return result end,
    }
    local expected = { [RESULT.PAID] = "invoicePaid", [RESULT.TOMORROW] = "invoiceTomorrow",
        [RESULT.FOBBED_OFF] = "invoiceFobOff", [RESULT.ASKED] = "invoiceAsked", [RESULT.NOTHING_OWED] = "invoiceNone" }
    for value, name in pairs(expected) do
        result = value
        TCYardTalkWorld.talkToFarmer(FARMER_ID)
        assertEquals(#last(world).options, 3)
        assertEquals(last(world).options[2], "tc_yardTalk_optionInvoice")
        last(world).onAnswer(2)
        assertEquals(world.requests[#world.requests].request, R.INVOICE)
        assertEquals(last(world).text, TCYardTalk.getLineKey(name, 1))
    end

    -- Fallen out: the invoice and Goodbye only.
    world.tc.Relationships:applyScore(1, 8, TheContractorRelationships.REFUSES_BELOW - 1)
    TCYardTalkWorld.talkToFarmer(8)
    assertEquals(last(world).options[1], "tc_yardTalk_optionInvoice")
    assertEquals(#last(world).options, 2)
    last(world).onAnswer(1)
    assertEquals(world.requests[#world.requests].request, R.INVOICE)
    local requests, finished = #world.requests, world.finished
    TCYardTalkWorld.talkToFarmer(8)
    last(world).onAnswer(2)
    assertEquals(#world.requests, requests, "Goodbye asks nothing")
    assertEquals(world.finished, finished + 1)

    -- Nothing owed: not offered.
    owed = {}
    TCYardTalkWorld.talkToFarmer(FARMER_ID)
    assertEquals(#last(world).options, 2)
end)

test("a farmer raises their favour (Yes takes it on) or their breakdown (priced in the Inbox), never a field offer", function()
    local world = setupConversation()
    local STATE = TheContractorJob.STATE
    local favour = addJob(world, { id = 1, workshop = { favour = true } })
    world.machineJob, world.machineVehicle = favour, { getFullName = function() return "Tractor" end }
    TCYardTalkWorld.talkToFarmer(FARMER_ID)
    assertEquals(last(world).text, "tc_yardTalk_farmerNeutral_1 tc_yardTalk_machineFavour_1")
    assertEquals(last(world).options[1], "tc_yardTalk_optionYes")
    last(world).onAnswer(1)
    assertEquals(world.requests[2].request, R.ACCEPT)
    assertEquals(world.requests[2].jobId, 1)
    assertEquals(favour.state, STATE.ACCEPTED)
    assertEquals(last(world).text, "tc_yardTalk_accepted_1")

    -- Taken on: thanks, then the usual.
    TCYardTalkWorld.talkToFarmer(FARMER_ID)
    assertEquals(last(world).text, "tc_yardTalk_farmerNeutral_1 tc_yardTalk_machineThanks_1")
    assertEquals(last(world).options[1], "tc_yardTalk_optionAsk")

    local breakdown = addJob(world, { id = 2, workshop = {} })
    world.machineJob = breakdown
    TCYardTalkWorld.talkToFarmer(FARMER_ID)
    assertEquals(last(world).text, "tc_yardTalk_farmerNeutral_1 tc_yardTalk_machineBreakdown_1")
    assertEquals(last(world).options[1], "tc_yardTalk_optionAsk", "no Yes: it's priced in the Inbox")

    -- No machine: a field offer is quoted for in the Inbox (214), so it
    -- isn't raised.
    world.machineJob = nil
    breakdown.state = STATE.DECLINED
    local offer = addJob(world, { id = 3 })
    TCYardTalkWorld.talkToFarmer(FARMER_ID)
    assertEquals(last(world).text, "tc_yardTalk_farmerNeutral_1")
    assertEquals(last(world).options[1], "tc_yardTalk_optionAsk")
    assertEquals(offer.state, STATE.OFFERED)

    -- Another farm's machine job isn't raised with this one.
    world.machineJob = { id = 9, farmId = 2, customerId = FARMER_ID, state = STATE.OFFERED }
    assertEquals(TCYardTalkWorld.getMachineTopic(world.people[FARMER_ID], 1, world.tc.Jobs), nil)
end)

test("the nearest of the farm's own shown staff and the farmers within reach is who R talks to", function()
    local world = setupConversation()
    local own = { getOwnerFarmId = function() return 1 end }
    local other = { getOwnerFarmId = function() return 2 end }
    local function figure(x, z, placeable)
        return { spot = { x = x, y = 0, z = z, placeable = placeable }, isReady = true, isVisible = true,
            graphics = {}, person = { name = "P" } }
    end
    TCIdleStaff.figures = { [WORKER_ID] = figure(2, 0, own), [OFFICE_ID] = figure(0.5, 0, other) }
    TCYardFarmers.figures = { [FARMER_ID] = figure(0, 1.5) }
    local target = TCYardTalkWorld.findNearest(0, 0)
    assertEquals(target.kind, "farmer", "another farm's staff aren't talked to")
    TCYardFarmers.figures[FARMER_ID].isVisible = false
    target = TCYardTalkWorld.findNearest(0, 0)
    assertEquals(target.kind, "staff")
    assertEquals(target.personId, WORKER_ID)
    assertEquals(TCYardTalkWorld.findNearest(10, 0), nil, "out of reach")
end)

-- Shift+R (pure) -----------------------------------------------------------------------------------------

test("Shift+R sets up the nearest of the spot, slot and zone the player's at", function()
    local world = setup()
    PlayerInputComponent = nil
    world:load("src/util/TCCustomizePrompt.lua")
    local K = TCCustomizePrompt.KIND
    assertEquals(TCCustomizePrompt.pickTarget({}), nil)
    local picked = TCCustomizePrompt.pickTarget({ { kind = K.ZONE, object = {}, distance = 4 },
        { kind = K.SPOT, object = {}, distance = 1.5 }, { kind = K.ZONE, object = {}, distance = 6 } })
    assertEquals(picked.kind, K.SPOT)

    local spot, zone = {}, {}
    world.found = { spot = spot, zone = zone }
    TCStandingSpotActivatable = {
        getOwnSpotNear = function() return world.found.spot end,
        getStandDistance = function() return 1 end,
    }
    TCZoneSetup = { getOwnZoneAt = function() return world.found.zone, 3 end }
    assertTrue(TCCustomizePrompt.getTarget(0, 0).object == spot, "the spot's nearer than the zone's middle")
    world.found = { zone = zone }
    assertTrue(TCCustomizePrompt.getTarget(0, 0).object == zone, "only the zone")
    world.found = {}
    assertEquals(TCCustomizePrompt.getTarget(0, 0), nil)
end)
