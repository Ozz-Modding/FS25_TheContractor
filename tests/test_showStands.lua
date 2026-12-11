-- 171: the show's stands and the farmers at it. The stalls and farmers'
-- spots on the showground, who's at the show and where they stand, the
-- once-per-show limits (a farmer's opinion lift, "any work going?", the
-- careers stand), the association's discounted joining, the careers
-- stand's kept candidates, the host's goodwill for turning up, and the
-- visits' sync, save, deleted farm and retired farmer.
--
-- The real Show, EventDay, PublicEvents, show scene, Overheads,
-- Association, Settings and Staff; relationships, job offers, companies and
-- the site faked.

local SHOW_FIELD = 5
local HOST_ID = 7
local SHOW_DAY = 51

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    Environment = { PERIODS_IN_YEAR = 12 }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    MessageType = { DAY_CHANGED = 1, HOUR_CHANGED = 2, FARMLAND_OWNER_CHANGED = 3 }
    g_messageCenter = { subscribe = function() end, unsubscribeAll = function() end }
    world.events = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.events, event) end }
    TCOverheadStateEvent = { new = function() return {} end }
    TCStaffCandidateAddedEvent = { new = function(candidate) return { candidate = candidate } end }
    TCStaffCandidateRemovedEvent = { new = function(id) return { removedCandidate = id } end }
    TCMessagePostedEvent = { new = function(message) return { posted = message } end }
    TCMessageRemovedEvent = { new = function(id) return { removed = id } end }
    TheContractorJob = { STATE = { OFFERED = 1, NEGOTIATING = 2, ACCEPTED = 3 } }
    TheContractorJobGeneration = { JOB_TYPES = {} }
    world.texts.ui_on, world.texts.ui_off = "On", "Off"
    for month = 1, 12 do
        world.texts["ui_month" .. month] = "Month " .. month
    end

    g_currentMission.environment = {
        currentYear = 1, currentPeriod = 1, currentDayInPeriod = 1, daysPerPeriod = 10,
        plannedDaysPerPeriod = 10, currentMonotonicDay = 1, currentHour = 0, dayTime = 0,
    }
    world.balance = 1000000
    g_farmManager.getFarmById = function(_, farmId)
        return { farmId = farmId, getBalance = function() return world.balance end }
    end
    world.money = {}
    g_currentMission.addMoney = function(_, amount, farmId, moneyType)
        world.balance = world.balance + amount
        table.insert(world.money, { amount = amount, farmId = farmId, moneyType = moneyType })
    end

    world:load("src/util/TCCalendar.lua")
    world:load("src/business/Inbox.lua")
    world:load("src/business/Settings.lua")
    world:load("src/business/Overheads.lua")
    world:load("src/business/Association.lua")
    world:load("src/business/Relationships.lua")
    world:load("src/business/Worker.lua")
    world:load("src/business/Staff.lua")
    world:load("src/business/Strikes.lua")
    world:load("src/business/Agency.lua")
    world:load("src/util/TCAuctionAttendance.lua")
    world:load("src/util/TCAuctionLayout.lua")
    world:load("src/util/TCAuctionScene.lua")
    world:load("src/util/TCShowScene.lua")
    world:load("src/util/TCShowStands.lua")
    world:load("src/util/TCShowCandidates.lua")
    world:load("src/business/PublicEvents.lua")
    world:load("src/business/EventDay.lua")
    world:load("src/business/Show.lua")
    world:load("src/business/ShowStands.lua")
    -- 130: "any work going?" rolls through it.
    world:load("src/util/TCYardTalk.lua")
    world:load("src/business/YardTalk.lua")
    world:load("src/events/TCShowStandsEvent.lua")
    world:load("src/events/TCShowTalkEvent.lua")

    local tc = g_currentMission.TheContractor
    tc.Settings = TheContractorSettings.new()
    world.companies = { [1] = true, [2] = true }
    tc.Company = { hasCompany = function(_, farmId) return world.companies[farmId] == true end }
    tc.Inbox = TheContractorInbox.new()
    tc.Notices = { publish = function() end }
    tc.Finances = { recordOverheads = function() end }
    tc.Overheads = TheContractorOverheads.new()
    tc.Association = TheContractorAssociation.new()
    tc.Association:register(tc.Overheads, tc.Inbox)

    -- Staff: the real pool, with what a new candidate needs faked.
    tc.Staff = setmetatable({ workersByFarm = {}, candidatePool = {}, nextWorkerId = 1 }, TheContractorStaff_mt)
    TheContractorStaff.generateName = function() return "Candidate" end
    TCWorkerAppearance = { GENDER = { MALE = "male", FEMALE = "female" }, rollGender = function() return "male" end,
        roll = function() return {} end, writeStream = function() end, readStream = function() return {} end,
        writeXML = function() end, readXML = function() return {} end }
    TCADSWorkshop = { isActive = function() return false end }
    TheContractorWorkshop = { getSalaryPremium = function() return 0 end }
    TheContractorMorale = { rollTemperament = function() return 1 end }
    TheContractorTraining = { rollCandidateCertifications = function() end }

    world.people = {}
    for _, id in ipairs({ 7, 8, 9, 10, 11, 12, 13, 14, 15 }) do
        world.people[id] = { id = id, name = "Farmer " .. id }
    end
    tc.Farmers = {
        getHolder = function() return world.people[HOST_ID] end,
        getPerson = function(_, id) return world.people[id] end,
        getFarmers = function()
            local farmers = {}
            for id = 7, 15 do
                if world.people[id] ~= nil then
                    table.insert(farmers, world.people[id])
                end
            end
            return farmers
        end,
    }
    world.opinions, world.refuses, world.scores = {}, {}, {}
    tc.Relationships = {
        adjust = function(_, farmId, customerId, delta, reason)
            table.insert(world.opinions, { farmId = farmId, customerId = customerId, delta = delta, reason = reason })
        end,
        refuses = function(_, farmId, customerId) return world.refuses[customerId] == true end,
        getScore = function(_, farmId, customerId) return world.scores[customerId] or 0 end,
    }
    world.offers = {}
    tc.JobGeneration = {
        generateForFarm = function(_, farmId, offerSource, customerId)
            table.insert(world.offers, { farmId = farmId, offerSource = offerSource, customerId = customerId })
            if world.noJobs then
                return nil
            end
            return { id = 100 + #world.offers }
        end,
    }

    -- The showground (tests/test_showWorker.lua's).
    local rect = { cx = 100, cz = 50, angle = 0, halfU = 60, halfV = 30 }
    local entrance = { x = rect.cx + rect.halfU + 10, z = rect.cz }
    world.scene = TCAuctionLayout.getScene(TCAuctionLayout.layOutOpenRect(rect, entrance), entrance, 99)
    world.scene.dressing = "show"
    world.siteUp = false
    tc.AuctionSite = { getScene = function() return world.siteUp and world.scene or nil end }

    tc.PublicEvents = TheContractorPublicEvents.new()
    tc.Show = TheContractorShow.new()
    tc.ShowStands = TheContractorShowStands.new()
    tc.ShowStands:register(tc.Show)
    tc.ShowStands.random = function() return world.roll or 0.5 end
    tc.ShowStands.randomInt = function(a) return a end
    world.tc = tc
    world.stands = tc.ShowStands
    return world
end

-- The show on SHOW_DAY, announced and set out, open at hour.
local function openShow(world, hour)
    local event = { id = 3, day = SHOW_DAY, fieldId = SHOW_FIELD, hostFarmerId = HOST_ID }
    world.tc.Show.event = event
    world.stands:reset(event.id)
    world.siteUp = true
    local environment = g_currentMission.environment
    environment.currentMonotonicDay = SHOW_DAY
    environment.currentHour = hour or 10
    environment.dayTime = (hour or 10) * 3600000
    return event
end

local function countOpinions(world, customerId)
    local found = {}
    for _, opinion in ipairs(world.opinions) do
        if opinion.customerId == customerId then
            table.insert(found, opinion)
        end
    end
    return found
end

local R, A = nil, nil

-- The showground ------------------------------------------------------------------------------------

test("the showground has the two stalls at stands, a table at each, and farmers' spots the crowd doesn't use", function()
    local world = setup()
    R, A = TCShowStands.REQUEST, TCShowStands.ANSWER
    local stalls = TCShowScene.getStallStands(5)
    assertEquals(stalls.association, 2)
    assertEquals(stalls.careers, 4)
    local few = TCShowScene.getStallStands(2)
    assertEquals(few.association, 1)
    assertEquals(few.careers, 2)
    assertEquals(TCShowScene.getStallStands(1).careers, nil, "no stand left for it")

    local layout = TCShowScene.layOut(world.scene)
    local stallholders = 0
    for _, stall in ipairs(layout.stalls) do
        if stall.role == "association" or stall.role == "careers" then
            stallholders = stallholders + 1
        end
    end
    assertEquals(stallholders, 2, "two stallholders at stands")
    local tables = 0
    for _, prop in ipairs(layout.props) do
        if prop.kind == "standTable" then
            tables = tables + 1
        end
    end
    assertEquals(tables, #layout.stalls, "a table at each stall (190: the livestock steward's too)")
    assertTrue(#layout.mingles >= TCShowStands.FARMERS_AT_SHOW + 1, "room for the farmers")
    for _, mingle in ipairs(layout.mingles) do
        for _, spot in ipairs(layout.spots) do
            assertTrue(math.abs(mingle.x - spot.x) > 0.5 or math.abs(mingle.z - spot.z) > 0.5,
                "a farmer's spot isn't a spectator's")
        end
    end
    -- The same on every machine.
    local again = TCShowScene.layOut(world.scene)
    assertEquals(again.stalls[1].x, layout.stalls[1].x)
    assertEquals(#again.mingles, #layout.mingles)
    assertEquals(again.candidates[1].x, layout.candidates[1].x)
end)

test("the careers candidates' places: scattered beside and behind the careers gazebo, clear of every gazebo and the visitors", function()
    local world = setup()
    local layout = TCShowScene.layOut(world.scene)
    local areas = TCShowScene.getAreas(world.scene)
    assertEquals(#areas.stands, 5)
    assertEquals(#layout.candidates, #TCShowScene.CANDIDATES.places)
    local stands, careersStand = {}, nil
    for _, prop in ipairs(layout.props) do
        if prop.kind == "stand" then
            table.insert(stands, prop)
            if prop.stall == "careers" then
                careersStand = prop
            end
        end
    end
    -- In a stand's own frame: out towards the lane it faces, and across.
    local function inFrame(stand, x, z)
        local dx, dz = x - stand.x, z - stand.z
        local fx, fz = math.sin(stand.yaw), math.cos(stand.yaw)
        return dx * fx + dz * fz, dx * fz - dz * fx
    end
    local half = TCShowScene.STANDS.depth * 0.5
    local sides, behind = 0, 0
    for i, place in ipairs(layout.candidates) do
        for _, stand in ipairs(stands) do
            local out, across = inFrame(stand, place.x, place.z)
            assertTrue(math.abs(out) > half + 0.2 or math.abs(across) > half + 0.2, "under no gazebo")
        end
        local out, across = inFrame(careersStand, place.x, place.z)
        assertTrue(out < half, "never in front of the careers gazebo")
        assertTrue(math.abs(across) < TCShowScene.STANDS.spacing * 0.5, "by it, not the next one")
        if out < -half then
            behind = behind + 1
        else
            sides = sides + 1
        end
        for j, other in ipairs(layout.candidates) do
            if j ~= i then
                assertTrue(math.sqrt((place.x - other.x) ^ 2 + (place.z - other.z) ^ 2) > 1, "apart")
            end
        end
        for _, spot in ipairs(layout.spots) do
            if spot.category == TCShowScene.SPOT.STAND then
                assertTrue(math.sqrt((place.x - spot.x) ^ 2 + (place.z - spot.z) ^ 2) > 1.5, "clear of the visitors")
            end
        end
    end
    assertTrue(sides > 0 and behind > 0, "beside it and behind it")
end)

test("who's at the show: the host and five others, never a ploughing farmer, the same on every machine", function()
    setup()
    local farmers = {}
    for id = 7, 15 do
        table.insert(farmers, { id = id })
    end
    local ids = TCShowStands.pickFarmers(3, farmers, HOST_ID, {})
    assertEquals(#ids, TCShowStands.FARMERS_AT_SHOW + 1)
    assertEquals(ids[1], HOST_ID, "the host first")
    assertEquals(table.concat(TCShowStands.pickFarmers(3, farmers, HOST_ID, {}), ","), table.concat(ids, ","),
        "the same pick again")
    local excluded = { [ids[2]] = true }
    for _, id in ipairs(TCShowStands.pickFarmers(3, farmers, HOST_ID, excluded)) do
        assertTrue(id ~= ids[2], "a ploughing farmer's not walking about")
    end
    local otherShow = TCShowStands.pickFarmers(4, farmers, HOST_ID, {})
    assertTrue(table.concat(otherShow, ",") ~= table.concat(ids, ","), "another show, other farmers")
end)

test("each farmer has a spot of their own, a new one some slots, the same on every machine", function()
    setup()
    local ids = { 7, 8, 9, 10, 11, 12 }
    local moved = 0
    local last = nil
    for slot = 0, 4 do
        local spots = TCShowStands.assignSpots(3, slot, ids, 10)
        local used = {}
        for _, id in ipairs(ids) do
            assertTrue(spots[id] ~= nil and spots[id] >= 1 and spots[id] <= 10, "a spot")
            assertTrue(not used[spots[id]], "nobody shares")
            used[spots[id]] = true
        end
        assertEquals(TCShowStands.assignSpots(3, slot, ids, 10)[9], spots[9], "the same again")
        if last ~= nil and last[9] ~= spots[9] then
            moved = moved + 1
        end
        last = spots
    end
    assertTrue(moved >= 1, "they move about")
    local short = TCShowStands.assignSpots(3, 0, ids, 4)
    local placed = 0
    for _ in pairs(short) do
        placed = placed + 1
    end
    assertEquals(placed, 4, "no more than the spots")
    assertEquals(TCShowStands.getSlot(7.9, 8, 18), nil, "before the gates")
    assertEquals(TCShowStands.getSlot(9.5, 8, 18), 0)
    assertEquals(TCShowStands.getSlot(17.9, 8, 18), 4)
    assertEquals(TCShowStands.getSlot(18, 8, 18), nil, "after")
end)

-- Opening ----------------------------------------------------------------------------------------------

test("the stands are open on the show's day in its hours, with the showground out", function()
    local world = setup()
    local stands = world.stands
    assertTrue(not stands:isOpen(), "no show")
    local event = openShow(world, 7)
    assertTrue(not stands:isOpen(), "before the gates")
    assertEquals(stands:handleRequest(1, R.TALK, HOST_ID), A.CLOSED)
    openShow(world, 10)
    assertTrue(stands:isOpen())
    assertTrue(stands:isAtShow(HOST_ID), "the host's there")
    world.siteUp = false
    assertTrue(not stands:isOpen(), "no showground")
    world.siteUp = true
    g_currentMission.environment.currentMonotonicDay = event.day + 1
    assertTrue(not stands:isOpen(), "the day after")
end)

-- Farmers ----------------------------------------------------------------------------------------------

test("talking to a farmer lifts their opinion once a show, never letting word get round", function()
    local world = setup()
    openShow(world, 10)
    local stands = world.stands
    local other = stands:getFarmersAtShow()[2]
    assertEquals(stands:handleRequest(1, R.TALK, other), A.OK)
    assertEquals(stands:handleRequest(1, R.TALK, other), A.OK)
    local lifts = countOpinions(world, other)
    assertEquals(#lifts, 1, "once")
    assertEquals(lifts[1].delta, TCShowStands.TALK_OPINION)
    assertEquals(lifts[1].reason, TheContractorRelationships.WORD_REASON)
    assertTrue(stands:hasTalked(1, other))
    assertTrue(not stands:hasTalked(2, other), "another farm's not")
    stands:handleRequest(2, R.TALK, other)
    assertEquals(#countOpinions(world, other), 2, "each farm once")

    local absent = nil
    for id = 7, 15 do
        local found = false
        for _, at in ipairs(stands:getFarmersAtShow()) do
            found = found or at == id
        end
        if not found then
            absent = id
        end
    end
    assertEquals(stands:handleRequest(1, R.TALK, absent), A.CLOSED, "one who isn't there")
end)

test("any work going: one roll a farm per farmer per show, for that farmer's fields, as an offer from the show", function()
    local world = setup()
    openShow(world, 10)
    local stands = world.stands
    local farmerA = stands:getFarmersAtShow()[2]
    local farmerB = stands:getFarmersAtShow()[3]

    world.roll = 0
    local answer, jobId = stands:handleRequest(1, R.ASK, farmerA)
    assertEquals(answer, A.OFFER)
    assertEquals(jobId, 101)
    assertEquals(world.offers[1].customerId, farmerA, "their fields only")
    assertEquals(world.offers[1].offerSource, TheContractorShowStands.OFFER_SOURCE)
    assertEquals(#countOpinions(world, farmerA), 1, "asking is talking")
    assertEquals(stands:handleRequest(1, R.ASK, farmerA), A.ASKED, "once a show")
    assertEquals(#world.offers, 1)

    world.roll = 0.99
    assertEquals(stands:handleRequest(1, R.ASK, farmerB), A.NO_WORK, "a miss")
    assertEquals(#world.offers, 1, "nothing rolled for")
    world.roll = 0
    assertEquals(stands:handleRequest(2, R.ASK, farmerB), A.OFFER, "another farm asks for itself")

    world.noJobs = true
    assertEquals(stands:handleRequest(2, R.ASK, HOST_ID), A.NO_WORK, "nothing of theirs to offer")
    world.noJobs = false

    world.companies[3] = nil
    assertEquals(stands:handleRequest(3, R.ASK, HOST_ID), A.NO_COMPANY)
    world.refuses[farmerB] = true
    world.roll = 0
    assertEquals(stands:handleRequest(1, R.ASK, farmerB), A.REFUSED, "fallen out")
end)

test("the chance of an offer follows the relationship, and a farmer who's fallen out has none", function()
    setup()
    local C = TCShowStands.OFFER_CHANCE
    assertNear(TCShowStands.getOfferChance(0, false), C.base, 0.0001)
    assertTrue(TCShowStands.getOfferChance(60, false) > TCShowStands.getOfferChance(0, false))
    assertTrue(TCShowStands.getOfferChance(-60, false) < TCShowStands.getOfferChance(0, false))
    assertTrue(TCShowStands.getOfferChance(100, false) <= C.max)
    assertTrue(TCShowStands.getOfferChance(-100, false) >= C.min)
    assertEquals(TCShowStands.getOfferChance(80, true), 0)
end)

test("turning up lifts the host's opinion once, never letting word get round", function()
    local world = setup()
    local event = openShow(world, 10)
    world.tc.Show:onAttended(1, event)
    world.tc.Show:onAttended(1, event)
    local lifts = countOpinions(world, HOST_ID)
    assertEquals(#lifts, 1, "once a show")
    assertEquals(lifts[1].delta, TCShowStands.HOST_OPINION)
    assertEquals(lifts[1].reason, TheContractorRelationships.WORD_REASON)
    assertTrue(world.stands:getVisit(1).attended)

    -- The attend job done tells the show.
    local job = { state = TheContractorJob.STATE.ACCEPTED, auctionId = event.id, farmId = 2, jobType = "attendShow" }
    TCAuctionAttendance.getJob = function(farmId) return farmId == 2 and job or nil end
    world.tc.Jobs = { completeJob = function(_, completed) completed.state = "done" end }
    world.tc.Show.getEvent = function() return event end
    TCAuctionAttendance.markAttended(2, world.tc.Show)
    assertEquals(#countOpinions(world, HOST_ID), 2, "farm 2's")
    TCAuctionAttendance.markAttended(2, world.tc.Show)
    assertEquals(#countOpinions(world, HOST_ID), 2, "the job's done: not again")
end)

-- The association --------------------------------------------------------------------------------------

test("joining the association at its stall: the first term discounted, the renewal in full", function()
    local world = setup()
    openShow(world, 10)
    local stands = world.stands
    local overheads = world.tc.Overheads
    local definition = overheads:getDefinition(TheContractorAssociation.MEMBERSHIP_KEY)
    local full = overheads:getAnnualCost(1, definition)

    local answer, paid = stands:handleRequest(1, R.JOIN_ANNUAL)
    assertEquals(answer, A.JOINED)
    local state = overheads:getState(1, TheContractorAssociation.MEMBERSHIP_KEY)
    assertTrue(state.enabled, "a member")
    assertNear(state.termCost, full * (1 - TCShowStands.JOIN_DISCOUNT), 0.01, "the first term off")
    assertNear(paid, TheContractorOverheads.getChargeAmount(full * (1 - TCShowStands.JOIN_DISCOUNT),
        TheContractorOverheads.BILLING.ANNUAL), 1, "what it cost")
    assertTrue(stands:getVisit(1).joined)
    assertEquals(stands:handleRequest(1, R.JOIN_ANNUAL), A.MEMBER, "once")

    -- The renewal's quoted in full.
    overheads:postRenewalNotice(1, definition, state)
    assertNear(state.quotedCost, full, 0.01, "renewed at the full price")

    -- Monthly: a twelfth of the discounted year.
    assertEquals(stands:handleRequest(2, R.JOIN_MONTHLY), A.JOINED)
    local monthly = overheads:getState(2, TheContractorAssociation.MEMBERSHIP_KEY)
    assertEquals(monthly.billing, TheContractorOverheads.BILLING.MONTHLY)
    assertNear(monthly.termCost, full * (1 - TCShowStands.JOIN_DISCOUNT), 0.01)
end)

test("the association's stall: no company, can't afford, and closed", function()
    local world = setup()
    openShow(world, 10)
    local stands = world.stands
    world.companies[3] = nil
    assertEquals(stands:handleRequest(3, R.JOIN_ANNUAL), A.NO_COMPANY)
    world.balance = 1
    assertEquals(stands:handleRequest(1, R.JOIN_ANNUAL), A.CANT_AFFORD)
    assertTrue(not world.tc.Association:isMember(1))
    world.balance = 1000000
    openShow(world, 19)
    assertEquals(stands:handleRequest(1, R.JOIN_ANNUAL), A.CLOSED, "the gates have shut")
end)

-- The careers stand ---------------------------------------------------------------------------------

-- 195: what hiring needs, faked as 171's kept candidate's test did.
local function fakeHiring(world)
    world.tc.Finances.recordWages = function() end
    TheContractorHolidays = { grantInitialAllowance = function() end }
    TCWorkerHiredEvent = { new = function(worker) return { hired = worker } end }
    world.tc.Staff.registerWorker = function(self, worker)
        self.workersByFarm[worker.farmId] = self.workersByFarm[worker.farmId] or {}
        self.workersByFarm[worker.farmId][worker.id] = worker
    end
    world.tc.Overheads.ensureRequired = function() end
end

-- 195: the show set out (its onSetOut), the showground up.
local function setOutShow(world, hour)
    local event = openShow(world, hour)
    world.tc.Show:callCompetitions("onSetOut", event)
    return event
end

test("the careers candidates come as the show's set out, one a place, young, cheap and only met there", function()
    local world = setup()
    local staff = world.tc.Staff
    -- A full pool doesn't stop them.
    for _ = 1, TheContractorStaff.POOL_MAX_SIZE do
        staff:addCandidateToPool()
    end
    local event = setOutShow(world, 10)
    local _, _, places = TCShowStands.getPlaces(world.scene, event.id, nil, {})
    assertEquals(#places, 4, "two under each gazebo either side of the careers stand")
    local candidates = world.stands:getCandidates()
    assertEquals(#candidates, #places, "one a place")
    for spot, candidate in ipairs(candidates) do
        assertEquals(candidate.showId, event.id)
        assertEquals(candidate.showSpot, spot)
        assertTrue(candidate.age >= TheContractorStaff.MIN_AGE and candidate.age <= TCShowStands.CAREERS.maxAge,
            "young")
        local market = TheContractorStaff.getSalary(candidate.workSpeed, candidate.tierCapability, candidate.skills,
            candidate.adsSkills)
        assertEquals(candidate.salary, math.floor(market * TCShowStands.CAREERS.starterPay + 0.5),
            "asking the starter pay")
        assertTrue(candidate.salary < market, "under their market value")
    end
    assertEquals(staff:getOpenPoolCount(), TheContractorStaff.POOL_MAX_SIZE, "not counted against the pool")
    assertEquals(#staff:getCandidatePool(1), TheContractorStaff.POOL_MAX_SIZE, "never in the Staff tab's pool")
    assertEquals(#world.stands:getCandidatesAtShow(), #places, "each at their place")

    -- Never twice for a show.
    world.tc.Show:callCompetitions("onSetOut", event)
    assertEquals(#world.stands:getCandidates(), #places)

    -- Not hired from the Staff tab.
    fakeHiring(world)
    assertEquals(staff:hireWorker(1, candidates[1].id), nil, "not from the pool")
end)

test("a careers candidate's stats are rolled for their college years too", function()
    local world = setup()
    local staff = world.tc.Staff
    local ages = {}
    local real = TheContractorStaff.getExperience
    TheContractorStaff.getExperience = function(age)
        table.insert(ages, age)
        return real(age)
    end
    world.stands.randomInt = function() return 20 end
    setOutShow(world, 10)
    TheContractorStaff.getExperience = real
    assertEquals(ages[1], 20 + TCShowStands.CAREERS.collegeYears)
    assertEquals(staff:getShowCandidates(3)[1].age, 20, "their own age's their own")
end)

test("hiring a careers candidate: first come, charged their first month, on a starter wage", function()
    local world = setup()
    local staff = world.tc.Staff
    local event = setOutShow(world, 10)
    fakeHiring(world)
    local candidate = world.stands:getCandidates()[1]
    local firstPay = TheContractorStaff.scalePay(candidate.salary)
    local before = world.balance

    local answer, workerId = world.stands:handleRequest(1, R.HIRE, candidate.id)
    assertEquals(answer, A.HIRED)
    assertEquals(workerId, candidate.id)
    assertEquals(before - world.balance, firstPay, "their first month")
    local worker = staff:getWorker(1, candidate.id)
    assertTrue(worker ~= nil, "on the roster")
    assertEquals(worker.showId, nil)
    assertEquals(worker.showSpot, nil)
    assertEquals(worker.salary, candidate.salary, "on the starter pay")
    assertEquals(worker.starterPay, TCShowStands.CAREERS.starterPay, "a starter wage")
    assertEquals(#world.stands:getCandidates(), 3, "gone from the gazebo")

    assertEquals(world.stands:handleRequest(2, R.HIRE, candidate.id), A.CANDIDATE_GONE, "first come")

    -- A menu hire isn't on one.
    local open = staff:addCandidateToPool()
    staff:hireWorker(1, open.id)
    assertEquals(staff:getWorker(1, open.id).starterPay, nil)

    -- The refusals, with nothing charged.
    local other = world.stands:getCandidates()[1]
    world.balance = 0
    assertEquals(world.stands:handleRequest(2, R.HIRE, other.id), A.CANT_AFFORD)
    world.balance = 1000000
    world.companies[2] = nil
    assertEquals(world.stands:handleRequest(2, R.HIRE, other.id), A.NO_COMPANY)
    local open2 = staff:addCandidateToPool()
    assertEquals(world.stands:handleRequest(1, R.HIRE, open2.id), A.CANDIDATE_GONE, "a pool candidate isn't the show's")
    g_currentMission.environment.dayTime = (TheContractorShow.END_HOUR + 1) * 3600000
    assertEquals(world.stands:handleRequest(1, R.HIRE, other.id), A.CLOSED, "the stands shut")
    assertTrue(staff:getCandidate(other.id) ~= nil, "still there")
    assertEquals(event.id, other.showId)
end)

test("a starter wage's discount carries on until the loyalty discount is bigger, and is saved", function()
    local world = setup()
    world:load("src/business/PayReviews.lua")
    local environment = g_currentMission.environment
    local worker = { hiredPeriod = 1, starterPay = 0.85 }
    local loyal = { hiredPeriod = 1 }
    local function factorsAfter(years)
        environment.currentYear = 1 + years
        return TheContractorPayReviews.getLoyaltyFactor(worker), TheContractorPayReviews.getLoyaltyFactor(loyal)
    end
    local starter, plain = factorsAfter(0)
    assertNear(starter, 0.85, 0.0001, "the starter discount at hire")
    assertNear(plain, 1, 0.0001)
    starter, plain = factorsAfter(1)
    assertNear(starter, 0.85, 0.0001, "kept, not lost at the first anniversary")
    assertNear(plain, 0.95, 0.0001)
    starter = factorsAfter(3)
    assertNear(starter, 0.85, 0.0001, "loyalty's caught up")
    starter, plain = factorsAfter(4)
    assertNear(starter, plain, 0.0001, "then it's loyalty's")
    assertNear(starter, TheContractorPayReviews.LOYALTY_FLOOR, 0.0001)

    -- Not short of what they'd expect on the day: no rise asked for till
    -- they're worth more.
    environment.currentYear = 2
    TheContractorMorale = { getBand = function() return "content" end }
    local hired = { hiredPeriod = 1, starterPay = 0.85, workSpeed = 5, tierCapability = { small = 8, medium = 4 },
        skills = { baling = 6 } }
    hired.salary = math.floor(TheContractorPayReviews.getMarketValue(hired) * 0.85 + 0.5)
    assertTrue(not TheContractorPayReviews.isShortOf(hired, TheContractorPayReviews.getIndicativeExpectation(hired)),
        "not untrained")
    hired.workSpeed = 9
    assertTrue(TheContractorPayReviews.isShortOf(hired, TheContractorPayReviews.getIndicativeExpectation(hired)),
        "trained up")

    local xml = {}
    TheContractorPayReviews.writeXML(xml, "w", { farmId = 1, expectedSalary = 2000, salary = 2000, starterPay = 0.85 })
    local loaded = { farmId = 1, salary = 2000 }
    TheContractorPayReviews.readXML(xml, "w", loaded)
    assertNear(loaded.starterPay, 0.85, 0.0001)
end)

test("the careers adviser notes the visit, and the candidates go home when the show's over or called off", function()
    local world = setup()
    local staff = world.tc.Staff
    local event = setOutShow(world, 10)
    local answer, count = world.stands:handleRequest(1, R.CAREERS)
    assertEquals(answer, A.SENT)
    assertEquals(count, 4)
    assertTrue(world.stands:hasVisitedCareers(1))
    world.companies[3] = nil
    assertEquals(world.stands:handleRequest(3, R.CAREERS), A.SENT, "anyone can ask the adviser")

    world.tc.Show:callCompetitions("onFinished", event)
    assertEquals(#staff:getShowCandidates(event.id), 0, "gone home")

    local next = setOutShow(world, 10)
    assertEquals(#staff:getShowCandidates(next.id), 4)
    world.tc.Show:callCompetitions("onCancelled", next)
    assertEquals(#staff:getShowCandidates(next.id), 0, "called off")
end)

test("a careers candidate the show missed goes with the day's pool turnover", function()
    local world = setup()
    local staff = world.tc.Staff
    local event = setOutShow(world, 10)
    math.randomseed(1)
    staff:updateCandidatePool(1000000)
    assertEquals(#staff:getShowCandidates(event.id), 4, "the show's day: they stay")
    g_currentMission.environment.currentMonotonicDay = SHOW_DAY + 1
    staff:updateCandidatePool(1000000)
    assertEquals(#staff:getShowCandidates(event.id), 0, "the day after: gone")
end)

test("a careers candidate is the younger of two rolls up to the stand's age", function()
    setup()
    local rolls = { 30, 22 }
    local i = 0
    local age = TCShowStands.rollCareersAge(18, function(a, b)
        assertEquals(a, 18)
        assertEquals(b, TCShowStands.CAREERS.maxAge)
        i = i + 1
        return math.min(b, rolls[i])
    end)
    assertEquals(age, 22)
end)

test("a kept candidate's farm and day, and a show candidate's show and place, go over the wire and into the save", function()
    local world = setup()
    local staff = world.tc.Staff
    local candidate = staff:addCandidateToPool({ keptForFarmId = 2, keptUntilDay = 60, age = 19 })
    -- 195.
    local atShow = staff:addCandidateToPool({ showId = 3, showSpot = 2, age = 20 })
    -- The other modules' parts of a worker: nothing of theirs here.
    local nothing = function() end
    for _, name in ipairs({ "TheContractorTraining", "TheContractorMorale", "TheContractorPayReviews",
        "TheContractorWorkshop", "TheContractorWorkingHours" }) do
        _G[name] = _G[name] or {}
        for _, fn in ipairs({ "writeState", "writeXML", "readXML", "applyState", "readRoleXML" }) do
            _G[name][fn] = nothing
        end
        _G[name].readState = function() return nil end
        _G[name].readSkillsXML = function() return {} end
    end
    TheContractorWorkshop.getSalaryPremium = function() return 0 end
    TheContractorHolidays = { applyHolidayChanged = nothing }
    assertEquals(candidate.age, 19)
    local stream = world:newStream()
    TheContractorStaff.writeWorker(stream, candidate)
    local read = TheContractorStaff.readWorker(stream)
    assertEquals(read.keptForFarmId, 2)
    assertEquals(read.keptUntilDay, 60)
    assertEquals(read.showId, nil)
    local open = staff:addCandidateToPool()
    local stream2 = world:newStream()
    TheContractorStaff.writeWorker(stream2, open)
    assertEquals(TheContractorStaff.readWorker(stream2).keptForFarmId, nil)
    local stream3 = world:newStream()
    TheContractorStaff.writeWorker(stream3, atShow)
    local readShow = TheContractorStaff.readWorker(stream3)
    assertEquals(readShow.showId, 3)
    assertEquals(readShow.showSpot, 2)

    local xml = {}
    TheContractorStaff.writeWorkerXML(xml, "w", candidate)
    local loaded = TheContractorStaff.readWorkerXML(xml, "w", nil)
    assertEquals(loaded.keptForFarmId, 2)
    assertEquals(loaded.keptUntilDay, 60)
    assertEquals(loaded.showId, nil)
    TheContractorStaff.writeWorkerXML(xml, "s", atShow)
    local loadedShow = TheContractorStaff.readWorkerXML(xml, "s", nil)
    assertEquals(loadedShow.showId, 3)
    assertEquals(loadedShow.showSpot, 2)
end)

-- Sync, save, farms and farmers ------------------------------------------------------------------------

test("the visits go to every machine and into the save, a deleted farm's go and a retired farmer's pass on", function()
    local world = setup()
    local event = openShow(world, 10)
    local stands = world.stands
    local farmer = stands:getFarmersAtShow()[2]
    world.roll = 0.99
    stands:handleRequest(1, R.ASK, farmer)
    stands:handleRequest(2, R.JOIN_ANNUAL)
    world.tc.Show:onAttended(2, event)

    local last = world.events[#world.events]
    assertTrue(last.stands == stands, "sent whole")
    local stream = world:newStream()
    TheContractorShowStands.writeState(stream, stands)
    local client = TheContractorShowStands.new()
    client:applyState(TheContractorShowStands.readState(stream))
    assertEquals(client.showId, event.id)
    assertTrue(client.visits[1].talked[farmer] and client.visits[1].asked[farmer])
    assertTrue(client.visits[2].joined and client.visits[2].attended)

    local xml = {}
    stands:saveToXmlFile(xml)
    local loaded = TheContractorShowStands.new()
    loaded:loadFromXMLFile(xml)
    assertEquals(loaded.showId, event.id)
    assertTrue(loaded.visits[1].asked[farmer])
    assertTrue(loaded.visits[2].joined)

    assertEquals(world.tc.Show:replacePerson(farmer, 99) >= 2, true, "the talk and the ask")
    assertTrue(stands.visits[1].talked[99] and stands.visits[1].asked[99])
    assertEquals(stands.visits[1].talked[farmer], nil)

    stands:forgetFarm(1)
    assertEquals(stands.visits[1], nil)
    assertTrue(stands.visits[2] ~= nil, "the other farm's kept")
end)

test("a new show starts the visits again, and a request goes to the server and its answer back", function()
    local world = setup()
    openShow(world, 10)
    local stands = world.stands
    stands:handleRequest(1, R.CAREERS)
    assertTrue(stands:hasVisitedCareers(1))
    world.tc.Show:callCompetitions("onAnnounced", { id = 4 })
    assertEquals(stands.showId, 4)
    assertEquals(stands.visits[1], nil, "a new show")

    openShow(world, 10)
    local sent = {}
    local connection = {
        getIsServer = function() return false end,
        sendEvent = function(_, event) table.insert(sent, event) end,
    }
    g_currentMission.connectionsToPlayer = { [connection] = { farmId = 1 } }
    TCShowTalkEvent.newRequest(1, R.CAREERS, 0, 9):run(connection)
    assertEquals(#sent, 1)
    assertTrue(sent[1].isAnswer)
    assertEquals(sent[1].token, 9)
    assertEquals(sent[1].answer, A.SENT)
    TCShowTalkEvent.newRequest(2, R.CAREERS, 0, 10):run(connection)
    assertEquals(#sent, 1, "never for another farm")
end)

test("every line and option a conversation can say has its text", function()
    setup()
    for name, count in pairs(TCShowStands.LINES) do
        for n = 1, count do
            local key = string.format("tc_showTalk_%s_%d", name, n)
            assertTrue(g_i18n:hasText(key), key)
        end
    end
    for _, answer in pairs(TCShowStands.ANSWER) do
        for _, request in pairs(TCShowStands.REQUEST) do
            local line = TCShowStands.getAnswerLine(answer, request)
            assertTrue(line == nil or TCShowStands.LINES[line] ~= nil, "a line for every answer")
        end
    end
end)
