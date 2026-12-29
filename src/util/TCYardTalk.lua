-- Talking in the yard (130): the pure half, every machine.
-- TheContractorYardTalk (src/business/YardTalk.lua) keeps who's been talked
-- to today and does what a chat does, on the server; TCYardTalkWorld runs
-- the prompt and the conversations (171's TCConversation).
--
--   Staff on a standing spot or seat (065, 153), the local farm's own: a
--     line for their morale band (056's getBand), or a temp's, an office
--     member's, or one kept on after hours; sometimes some small talk. The
--     first chat of the day lifts a permanent worker's morale STAFF_MORALE.
--     172's staff ringside on the show's day off are talked to the same way,
--     with a show line. A permanent worker in the yard can be let go there
--     (210): they quote what they're owed (056's getReleaseCost, through
--     getLetGoLine) and Yes lets them go on the server (releaseWorker).
--   A farmer in their yard (114) or by their machine (116, 123, 127): curt
--     if fallen out (113's refuses); otherwise a greeting for how they feel
--     about the farm, sometimes small talk, then what they've got: their
--     machine's favour to take on (Yes accepts), a breakdown to price in the
--     Inbox, thanks for one taken on, an offer of theirs to take on (Yes
--     accepts), and "any work going?" (once a farm per farmer per day, the
--     show's roll). The first chat of the day lifts their opinion
--     FARMER_OPINION, but chat alone never past CHAT_CEILING (getChatLift):
--     goodwill past that takes work.
--     One with an overdue invoice can be asked about it (270), fallen out
--     or not: they pay now, promise it for tomorrow or fob the player off
--     (TheContractorFinances:chaseInvoices).
--
-- Tested in tests/test_yardTalk.lua.

TCYardTalk = {}

-- Metres from a person a player can talk to them.
TCYardTalk.TALK_DISTANCE = 2.5
-- A permanent worker's morale (056's points), the first chat of a day.
TCYardTalk.STAFF_MORALE = 1
-- A farmer's opinion (113's points), the first chat of a day, while their
-- score's under CHAT_CEILING.
TCYardTalk.FARMER_OPINION = 1
TCYardTalk.CHAT_CEILING = 20
-- The chance a greeting comes with some small talk.
TCYardTalk.SMALL_TALK_CHANCE = 0.5

-- What a player asks (TCYardTalkEvent).
TCYardTalk.REQUEST = {
    STAFF = 1,          -- chatted to a member of staff (the person: their id)
    FARMER = 2,         -- chatted to a farmer
    ASK = 3,            -- "any work going?"
    ACCEPT = 4,         -- took on their offer or favour (the job: its id)
    RELEASE = 5,        -- let a worker go (210; the person: their id)
    INVOICE = 6,        -- "about that overdue invoice" (270)
}

-- The server's answer.
TCYardTalk.ANSWER = {
    OK = 1,             -- STAFF or FARMER noted
    OFFER = 2,          -- an offer's on its way (value: the job's id)
    NO_WORK = 3,
    ASKED = 4,          -- this farm's asked them already today
    REFUSED = 5,        -- fallen out
    NO_COMPANY = 6,
    ACCEPTED = 7,       -- the job's taken on (value: its id)
    CANT_ACCEPT = 8,    -- it can't be taken on as it stands (the Inbox says why)
    GONE = 9,           -- the offer's over
    NOT_HERE = 10,      -- nobody to talk to (not the farm's, not about)
    RELEASED = 11,      -- RELEASE: they've been let go
    CANT_RELEASE = 12,  -- RELEASE: refused (a temp, or out driving)
    PAID = 13,          -- INVOICE: paid there and then
    PAYS_TOMORROW = 14, -- INVOICE: promised for tomorrow
    FOBBED_OFF = 15,    -- INVOICE: no promises
    CHASED = 16,        -- INVOICE: asked about this month already
    NOTHING_OWED = 17,  -- INVOICE: nothing overdue (paid meanwhile)
}

-- How many variants each line has (tc_yardTalk_<line>_<n>). Text only: a
-- client picks one as it likes.
TCYardTalk.LINES = {
    -- Staff, by morale band (056), and the others.
    staffHappy = 3,
    staffContent = 3,
    staffUnsettled = 3,
    staffUnhappy = 3,
    staffTemp = 2,          -- an agency temp (201)
    staffOffice = 2,        -- office staff (057, 090)
    staffLate = 2,          -- kept on after hours (097)
    staffShow = 3,          -- ringside on the show's day off (172)
    staffThanks = 3,        -- after "keep up the good work"
    -- Letting a worker go (210), what they're owed (getLetGoLine's).
    letGoNotice = 2,        -- %s: service (Staff.formatService), %s: the total, %s: notice (formatNotice)
    letGoRedundancy = 2,    -- %s: years, %s: the total, %s: weeks' notice, %s: redundancy pay
    letGoLeaving = 1,       -- %s: the total, %s: the notice left (formatNotice)
    letGoLeavingNow = 1,    -- nothing to pay
    letGoDismissed = 2,     -- a third strike (211): nothing to pay
    letGoWait = 1,          -- after Yes, until the server answers (a client)
    letGoDone = 3,          -- let go
    letGoCant = 1,          -- refused
    letGoKept = 2,          -- after "forget it"
    -- Farmers.
    farmerCurt = 3,         -- fallen out
    farmerGood = 3,         -- greeting, on good terms or better
    farmerNeutral = 3,
    farmerPoor = 3,
    machineFavour = 2,      -- %s: the machine (116: Yes takes it on)
    machineBreakdown = 2,   -- %s: the machine (101, 123: priced in the Inbox)
    machineThanks = 2,      -- %s: the machine, taken on
    refuelThanks = 2,       -- %s: the machine (127)
    offerAsk = 2,           -- %s: the job's type, %s: where
    accepted = 2,
    cantAccept = 1,
    offerGone = 1,
    thinking = 2,           -- after "any work going?", before the answer
    offer = 3,
    noWork = 3,
    asked = 2,
    noCompany = 1,
    -- Their overdue invoice (270).
    invoicePaid = 2,
    invoiceTomorrow = 2,
    invoiceFobOff = 4,
    invoiceAsked = 2,
    invoiceNone = 1,
    notYet = 2,             -- after "not yet"
    -- Small talk (either).
    talkWet = 3,
    talkSpring = 2,
    talkSummer = 2,
    talkAutumn = 2,
    talkWinter = 2,
    talkAuction = 2,        -- a machinery auction's announced (137)
    talkShow = 2,           -- the county show (165)
    talkOpenDay = 1,        -- the open day (163)
}

-- The line key for a variant: tc_yardTalk_<line>_<n>.
function TCYardTalk.getLineKey(line, variant)
    local count = TCYardTalk.LINES[line] or 1
    return string.format("tc_yardTalk_%s_%d", line, math.max(1, math.min(count, variant or 1)))
end

-- How much a farmer's first chat of the day lifts a score: FARMER_OPINION,
-- never past CHAT_CEILING, none at or over it.
function TCYardTalk.getChatLift(score)
    local ceiling = TCYardTalk.CHAT_CEILING
    if score >= ceiling then
        return 0
    end
    return math.min(TCYardTalk.FARMER_OPINION, ceiling - score)
end

-- A member of staff's greeting line. who: { isOffice, isTemp, isLate,
-- atShow }; band: 056's morale band (nil for office staff).
function TCYardTalk.getStaffGreeting(who, band)
    if who.atShow then
        return "staffShow"
    elseif who.isOffice then
        return "staffOffice"
    elseif who.isTemp then
        return "staffTemp"
    elseif who.isLate then
        return "staffLate"
    end
    local lines = { happy = "staffHappy", content = "staffContent", unsettled = "staffUnsettled",
        unhappy = "staffUnhappy" }
    return lines[band] or "staffContent"
end

-- Whether a member of staff can be let go in a chat (210): a permanent
-- worker in the yard, never a temp (201: their booking runs its length),
-- office staff or one ringside at the show (172). who: getStaffGreeting's.
function TCYardTalk.canLetGo(who)
    return not who.isOffice and not who.isTemp and not who.atShow
end

-- The line a worker quotes what they're owed in (210), as 056's release
-- dialog words it: isLeaving (retiring or quitting already), cost:
-- TheContractorStaff.getReleaseCost's.
function TCYardTalk.getLetGoLine(isLeaving, cost)
    -- 211: on their third strike.
    if cost.dismissed then
        return "letGoDismissed"
    end
    if isLeaving then
        return cost.total <= 0 and "letGoLeavingNow" or "letGoLeaving"
    end
    if cost.redundancyPay > 0 then
        return "letGoRedundancy"
    end
    return "letGoNotice"
end

-- A farmer's greeting line for their score (113's bands: good and
-- excellent, neutral, poor; a farmer who's fallen out is curt instead).
function TCYardTalk.getFarmerGreeting(score)
    local band = TheContractorRelationships.getBand(score).key
    if band == "excellent" or band == "good" then
        return "farmerGood"
    elseif band == "neutral" then
        return "farmerNeutral"
    end
    return "farmerPoor"
end

-- Small talk lines a chat can pick from. context: { isWet, season (a
-- Season value), eventKey (a day out's TC_KEY, announced, or nil) }.
function TCYardTalk.getSmallTalk(context)
    local lines = {}
    if context.isWet then
        table.insert(lines, "talkWet")
    elseif context.season ~= nil and Season ~= nil then
        local seasons = { [Season.SPRING] = "talkSpring", [Season.SUMMER] = "talkSummer",
            [Season.AUTUMN] = "talkAutumn", [Season.WINTER] = "talkWinter" }
        table.insert(lines, seasons[context.season])
    end
    local events = { Auctions = "talkAuction", Show = "talkShow", OpenDay = "talkOpenDay" }
    if context.eventKey ~= nil and events[context.eventKey] ~= nil then
        table.insert(lines, events[context.eventKey])
    end
    return lines
end

-- The line to say after an answer to ASK, ACCEPT, RELEASE or INVOICE (nil: none of its own).
TCYardTalk.ANSWER_LINES = {
    [TCYardTalk.ANSWER.OFFER] = "offer",
    [TCYardTalk.ANSWER.NO_WORK] = "noWork",
    [TCYardTalk.ANSWER.ASKED] = "asked",
    [TCYardTalk.ANSWER.REFUSED] = "farmerCurt",
    [TCYardTalk.ANSWER.NO_COMPANY] = "noCompany",
    [TCYardTalk.ANSWER.ACCEPTED] = "accepted",
    [TCYardTalk.ANSWER.CANT_ACCEPT] = "cantAccept",
    [TCYardTalk.ANSWER.GONE] = "offerGone",
    [TCYardTalk.ANSWER.RELEASED] = "letGoDone",
    [TCYardTalk.ANSWER.CANT_RELEASE] = "letGoCant",
    [TCYardTalk.ANSWER.PAID] = "invoicePaid",
    [TCYardTalk.ANSWER.PAYS_TOMORROW] = "invoiceTomorrow",
    [TCYardTalk.ANSWER.FOBBED_OFF] = "invoiceFobOff",
    [TCYardTalk.ANSWER.CHASED] = "invoiceAsked",
    [TCYardTalk.ANSWER.NOTHING_OWED] = "invoiceNone",
}

function TCYardTalk.getAnswerLine(answer)
    return TCYardTalk.ANSWER_LINES[answer]
end
