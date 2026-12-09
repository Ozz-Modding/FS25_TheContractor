-- The show's stands and the farmers about the showground (171): the pure
-- half, every machine. TheContractorShowStands (src/business/ShowStands.lua)
-- holds who's been where and does what a visit does; TCShowStandsWorld puts
-- the people on the showground and runs the conversations.
--
--   Open: on the show's day, from the gates opening to their closing
--     (isOpen), on a showground laid out with the show's dressing.
--   The stalls: TCShowScene's stands with a table and a stallholder, the
--     trade association's (an offer to join on the day at a discount on the
--     first term, JOIN_DISCOUNT; a member gets a cup of tea) and the careers
--     stand, whose adviser points a visitor to the young candidates under
--     the gazebos either side (195, CAREERS: TCShowCandidates).
--   Farmers at the show: the host and up to FARMERS_AT_SHOW others, picked
--     from the show's id (pickFarmers), never one ploughing a plot (169).
--     Each stands at one of the scene's farmers' spots (TCShowScene's
--     mingles), a new one every SLOT_HOURS (assignSpots), from synced state
--     only, so every machine has them in the same place.
--   Talking to one: a line about the show; "any work going?" rolls once a
--     farm per farmer per show (getOfferChance, on the relationship), and
--     a hit is an offer from them as any other.
--   Showing your face: the attend job done is a small lift with the host
--     (HOST_OPINION), and the first talk with each farmer a smaller one
--     (TALK_OPINION), neither letting word get round (129).
--   190: the livestock steward, a stall of its own by the drop-off zone
--     (TCShowScene.layOutLivestockDesk): enter an animal from one of the
--     farm's trailers parked there (167's ShowLivestock:enter).
--   205: the ball-throwing stall, on the first stand: a go of three balls
--     at its buckets (TCShowThrow, TheContractorShowThrow).
--   189: the ploughing match secretary, a stall of its own by the plots
--     (TCShowScene.layOutPloughDesk): take a free plot (169's takePlot), or
--     until TCShowWorker.LATE_ENTRY_HOUR enter a worker free to go now
--     (170's ShowWorker:enterLate).
--
-- Tested in tests/test_showStands.lua.

TCShowStands = {}

-- Farmers at the show besides the host.
TCShowStands.FARMERS_AT_SHOW = 5
-- Farmers move to another spot every this many hours of the open day.
TCShowStands.SLOT_HOURS = 2
-- Metres from a stallholder or a farmer a player can talk to them.
TCShowStands.STALL_DISTANCE = 3
TCShowStands.TALK_DISTANCE = 2.5

-- "Any work going?": the chance of an offer, BASE at a neutral
-- relationship, SWING more (or less) at the best (or worst), between MIN
-- and MAX. A farmer who's fallen out (113's refuses) never has any.
TCShowStands.OFFER_CHANCE = { base = 0.4, swing = 0.3, min = 0.1, max = 0.7 }

-- Opinion (113's points): the host, for the attend job done; a farmer, the
-- first time a farm talks to them at a show.
TCShowStands.HOST_OPINION = 2
TCShowStands.TALK_OPINION = 1

-- Off the association's first term (053's membership), joined at the show.
TCShowStands.JOIN_DISCOUNT = 0.25

-- 195: the careers stand's candidates, at the show for the day (one for
-- each of TCShowScene's candidate places): each the younger of ageRolls
-- rolls between Staff's MIN_AGE and maxAge, their stats rolled for
-- collegeYears more experience than their age gives (157's: a 20-year-old
-- as able as a 28-year-old: simulated, about the whole pool's average,
-- where the pool's under-25s are well below it), and asking starterPay of
-- their market value, a discount they keep until 058's loyalty discount
-- is bigger.
TCShowStands.CAREERS = { maxAge = 25, ageRolls = 2, collegeYears = 8, starterPay = 0.85 }

-- What a player asks (TCShowTalkEvent).
TCShowStands.REQUEST = {
    TALK = 1,           -- spoke to a farmer (the first time: the opinion lift)
    ASK = 2,            -- "any work going?"
    JOIN_ANNUAL = 3,    -- join the association, paying for the year
    JOIN_MONTHLY = 4,   -- or by the month
    CAREERS = 5,        -- talked to the careers adviser (195: the visit's only noted)
    -- 189: at the ploughing match secretary's table.
    TAKE_PLOT = 6,      -- take a plot (the request's person: its number)
    ENTER_WORKER = 7,   -- enter a worker on the day (the request's person: their id)
    -- 190: at the livestock steward's table.
    ENTER_ANIMAL = 8,   -- enter an animal from a trailer in the drop-off zone (the person: the trailer's id)
    -- 195: a careers candidate under a gazebo by the careers stand.
    HIRE = 9,           -- hire them (the person: the candidate's id)
    -- 205: the ball-throwing stall.
    THROW = 10,         -- a go (TheContractorShowThrow:startGo)
}

-- The server's answer.
TCShowStands.ANSWER = {
    OK = 1,             -- TALK done
    OFFER = 2,          -- an offer's on its way (value: the job's id)
    NO_WORK = 3,
    ASKED = 4,          -- this farm's asked them already this show
    REFUSED = 5,        -- fallen out
    NO_COMPANY = 6,
    CLOSED = 7,         -- not open now, or they're not at the show
    JOINED = 8,         -- value: what was paid
    MEMBER = 9,         -- a member already
    CANT_AFFORD = 10,
    SENT = 11,          -- CAREERS noted (195; value: the candidates at the show)
    -- 189: the ploughing match secretary's.
    PLOT_TAKEN = 13,    -- value: the plot's number
    WORKER_ENTERED = 14, -- value: the worker's plot's number
    PLOT_GONE = 15,     -- someone took it first
    HAS_PLOT = 16,      -- the farm's on a plot already
    MATCH_OVER = 17,    -- no plots to take now
    WORKER_REFUSED = 18, -- value: the problem (TCShowWorker.getProblemIndex)
    -- 190: the livestock steward's.
    ANIMAL_ENTERED = 19, -- value: the entry's id
    ANIMAL_REFUSED = 20, -- value: the problem (TheContractorShowLivestock.getProblemIndex)
    NOT_IN_ZONE = 21,   -- the trailer isn't in the drop-off zone
    -- 195: a careers candidate's.
    HIRED = 22,         -- value: the new worker's id
    CANDIDATE_GONE = 23, -- hired by someone else, or gone home
    -- 205: the ball-throwing stall's.
    THROW_STARTED = 24, -- value: the balls put on the table
    THROW_BUSY = 25,    -- someone else is having a go
    THROW_YOURS = 26,   -- the asker's go is on already
}

-- How many variants each line has (tc_showTalk_<line>_<n>). Text only: a
-- client picks one as it likes.
TCShowStands.LINES = {
    greet = 4,          -- a farmer about the show
    greetHost = 3,      -- the host
    curt = 2,           -- fallen out
    thinking = 2,       -- after "any work going?", before the answer
    offer = 3,
    noWork = 3,
    asked = 2,
    associationOffer = 1,
    associationMember = 2,
    associationJoined = 2,
    associationLater = 2,
    associationCantAfford = 1,
    associationNoCompany = 1,
    -- 195: the careers adviser, and the candidates by the stand.
    careersPoint = 3,
    careersNone = 2,
    candidateGreet = 3,     -- %s: their name, %d: their age
    candidateNoTractors = 1,
    candidateNoSkills = 1,
    candidateCerts = 1,     -- %s: the certificates
    candidateNoCerts = 2,
    candidatePay = 2,       -- %s: the pay a month
    candidateHired = 2,
    candidateGone = 1,
    candidateCantAfford = 1,
    candidateNoCompany = 1,
    candidateLater = 2,
    closed = 1,
    -- 189: the ploughing match secretary.
    ploughGreet = 3,
    ploughNoCompany = 1,
    ploughOver = 1,
    ploughFull = 1,
    ploughHasPlot = 1,      -- %d: the farm's plot
    ploughHasPlotAlready = 1, -- the farm took one meanwhile
    ploughHasPlotNow = 1,   -- %d: the farm's plot, the match on
    ploughDone = 1,         -- %d: the farm's plot, its run over
    ploughHasWorker = 1,    -- %s: the worker, %d: their plot
    ploughPickPlot = 1,
    ploughPickWorker = 1,
    ploughNoWorkers = 1,    -- %d: the tillage needed
    ploughChecking = 2,
    ploughTaken = 2,        -- %d: the plot, %d: the hour the kit unlocks
    ploughTakenNow = 1,     -- %d: the plot
    ploughWorkerEntered = 2, -- %s: the worker, %d: their plot
    ploughGone = 1,
    ploughLater = 2,
    ploughRefused = 1,      -- %s: the problem
    -- 190: the livestock steward.
    stewardGreet = 3,
    stewardNoCompany = 1,
    stewardClosed = 1,
    stewardNoTrailer = 2,
    stewardNothing = 1,
    stewardChecking = 2,
    stewardEntered = 2,     -- %s: the class, %s: when it's called into the ring
    stewardNotInZone = 1,
    stewardRefused = 1,     -- %s: the problem
    stewardLater = 2,
    -- 205: the ball-throwing stall's stallholder.
    throwGreet = 3,         -- %s: the price
    throwBest = 1,          -- %d: the day's best score, %s: who holds it
    throwNoBest = 1,
    throwHowTo = 1,
    throwStarted = 2,
    throwBusy = 2,          -- %s: who's having a go
    throwYours = 1,
    throwClosed = 1,
    throwCantAfford = 1,
    throwLater = 2,
    throwResultNone = 2,
    throwResult = 2,        -- %d: the score
    throwResultPrize = 2,   -- %d: the score, %s: what's won back
    throwResultFoul = 1,    -- %d: how many were over the line
    throwResultBest = 2,
    throwResultBehind = 1,  -- %d: the day's best score, %s: who holds it
}

-- Queries (pure) ---------------------------------------------------------------------------------

-- Whether the stands are open: the show's day, in its hours (the hour with
-- minutes as a fraction).
function TCShowStands.isOpen(event, today, hour, fromHour, toHour)
    return event ~= nil and event.day == today and hour >= fromHour and hour < toHour
end

-- Which slot of the open day an hour's in (0 from fromHour), or nil.
function TCShowStands.getSlot(hour, fromHour, toHour)
    if hour < fromHour or hour >= toHour then
        return nil
    end
    return math.floor((hour - fromHour) / TCShowStands.SLOT_HOURS)
end

-- Who's at the show: the host first (if they're a farmer here), then up to
-- count of the others in an order from the show's id, never one in
-- excluded (personId -> true). farmers: { { id } }. Returns their ids.
function TCShowStands.pickFarmers(showId, farmers, hostId, excluded, count)
    excluded = excluded or {}
    count = count or TCShowStands.FARMERS_AT_SHOW
    local ids, others = {}, {}
    for _, person in ipairs(farmers) do
        if person.id == hostId then
            table.insert(ids, 1, person.id)
        elseif not excluded[person.id] then
            table.insert(others, { id = person.id, order = TCAuctionScene.hash(showId or 0, 171, person.id) })
        end
    end
    table.sort(others, function(a, b)
        if a.order ~= b.order then
            return a.order < b.order
        end
        return a.id < b.id
    end)
    for i = 1, math.min(count, #others) do
        table.insert(ids, others[i].id)
    end
    return ids
end

-- Each farmer's spot (1 to spotCount) in a slot: farmerIds in turn, each
-- from the show, the slot and their id, stepping on past a spot already
-- taken. A farmer past the spots there are gets none. Returns personId ->
-- spot index.
function TCShowStands.assignSpots(showId, slot, farmerIds, spotCount)
    local spots, taken = {}, {}
    if spotCount <= 0 then
        return spots
    end
    for _, id in ipairs(farmerIds) do
        local start = math.floor(TCAuctionScene.hash(showId or 0, 1710 + slot, id) * spotCount)
        for step = 0, spotCount - 1 do
            local index = (start + step) % spotCount + 1
            if not taken[index] then
                taken[index] = true
                spots[id] = index
                break
            end
        end
    end
    return spots
end

-- Where everyone stands on a scene in a slot (pure): personId -> a mingle
-- spot { x, z, yaw } (TCShowScene's; none for a farmer past the spots),
-- the stalls { role, x, z, yaw }, and (195) the careers candidates' places
-- { x, z, yaw }, by showSpot.
function TCShowStands.getPlaces(scene, showId, slot, farmerIds)
    local layout = TCShowScene.layOut(scene)
    local places = {}
    if slot ~= nil then
        for id, index in pairs(TCShowStands.assignSpots(showId, slot, farmerIds, #layout.mingles)) do
            places[id] = layout.mingles[index]
        end
    end
    return places, layout.stalls, layout.candidates
end

-- "Any work going?" (score: the farm's relationship with them, -100 to
-- 100): the chance of an offer, 0 for one who refuses.
function TCShowStands.getOfferChance(score, refuses)
    if refuses then
        return 0
    end
    local C = TCShowStands.OFFER_CHANCE
    return math.max(C.min, math.min(C.max, C.base + C.swing * (score or 0) / 100))
end

-- A careers candidate's age: the younger of ageRolls rolls between minAge
-- and CAREERS.maxAge. random(a, b) as math.random's.
function TCShowStands.rollCareersAge(minAge, random)
    random = random or math.random
    local C = TCShowStands.CAREERS
    local maxAge = math.max(minAge, C.maxAge)
    local age = maxAge
    for _ = 1, C.ageRolls do
        age = math.min(age, random(minAge, maxAge))
    end
    return age
end

-- The line key for a variant: tc_showTalk_<line>_<n>.
function TCShowStands.getLineKey(line, variant)
    local count = TCShowStands.LINES[line] or 1
    return string.format("tc_showTalk_%s_%d", line, math.max(1, math.min(count, variant or 1)))
end

-- The line to say after an answer, by answer (nil: none of its own).
TCShowStands.ANSWER_LINES = {
    [TCShowStands.ANSWER.OFFER] = "offer",
    [TCShowStands.ANSWER.NO_WORK] = "noWork",
    [TCShowStands.ANSWER.ASKED] = "asked",
    [TCShowStands.ANSWER.REFUSED] = "curt",
    [TCShowStands.ANSWER.CLOSED] = "closed",
    [TCShowStands.ANSWER.JOINED] = "associationJoined",
    [TCShowStands.ANSWER.MEMBER] = "associationMember",
    [TCShowStands.ANSWER.CANT_AFFORD] = "associationCantAfford",
    [TCShowStands.ANSWER.PLOT_GONE] = "ploughGone",
    [TCShowStands.ANSWER.HAS_PLOT] = "ploughHasPlotAlready",
    [TCShowStands.ANSWER.MATCH_OVER] = "ploughOver",
    [TCShowStands.ANSWER.NOT_IN_ZONE] = "stewardNotInZone",
}

-- 195: a careers candidate's, after "you're hired".
TCShowStands.HIRE_LINES = {
    [TCShowStands.ANSWER.HIRED] = "candidateHired",
    [TCShowStands.ANSWER.CANDIDATE_GONE] = "candidateGone",
    [TCShowStands.ANSWER.CANT_AFFORD] = "candidateCantAfford",
    [TCShowStands.ANSWER.NO_COMPANY] = "candidateNoCompany",
    [TCShowStands.ANSWER.CLOSED] = "closed",
}

function TCShowStands.getAnswerLine(answer, request)
    if request == TCShowStands.REQUEST.HIRE then
        return TCShowStands.HIRE_LINES[answer]
    end
    if answer == TCShowStands.ANSWER.NO_COMPANY then
        if request == TCShowStands.REQUEST.TAKE_PLOT or request == TCShowStands.REQUEST.ENTER_WORKER then
            return "ploughNoCompany"
        end
        if request == TCShowStands.REQUEST.ENTER_ANIMAL then
            return "stewardNoCompany"
        end
        if request == TCShowStands.REQUEST.ASK then
            return "noWork"
        end
        return "associationNoCompany"
    end
    return TCShowStands.ANSWER_LINES[answer]
end
