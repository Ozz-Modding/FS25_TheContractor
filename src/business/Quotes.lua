-- Quotes (214): one way to price every job a customer offers a price for,
-- in place of 014/026's haggling and 102's margin over cost.
--
-- An offer comes at the market rate (job:getOfferedPrice: 011's estimate
-- for field work, cost plus the benchmark margin for a workshop job). The
-- player quotes a price from MIN_PERCENT to MAX_PERCENT of it in STEP steps
-- (0 is the market rate itself), and the customer answers once: at or under
-- their ceiling it's agreed, over it they go elsewhere. A quoted job is
-- never taken as offered (isQuotedJob): the price is the player's offer to
-- the customer, never one decided up front. A workshop job is quoted for
-- once its machine's inspected.
--
-- Each offer carries (job.quote, set up as it's made):
--   expectation  server only: what this customer thinks a fair price is,
--                as a share over the going rate (getExpectation: reputation,
--                the relationship, their frugality, a little chance)
--   ceiling      server only: the expectation plus headroom (HEADROOM_BASE,
--                a random share of HEADROOM_RANDOM, and desperation)
--   read         streamed: the expectation as the player reads it, never
--                above the real one, so the chip can only undersell
--                (READ_OFFSET, less the better the farm knows them)
--   familiarity  streamed: how well the farm knows them (FAMILIARITY)
--   urgency      streamed: the facts that make them desperate (URGENCY),
--                each adding URGENCY_HEADROOM, shown, the amount never
--   agreed       streamed: the share over the going rate agreed (0 for a
--                plain accept), nil until then
--
-- The customer sees a price as one of BANDS by how far it is over their
-- expectation: Bargain and Fair are always under the ceiling (the headroom
-- is at least Fair's width), the gamble starts at Firm. Nobody expects less
-- than EXPECTATION_MIN, Fair's bottom, so the market rate always looks Fair
-- (and always reads Fair: the read has the same floor). The agreed share
-- scales the job's reputation (REPUTATION_POINTS, by the share itself, the
-- trade's view), and its gap over the expectation moves the customer's
-- opinion (getRelationshipChange), on a refusal and on completion.

TheContractorQuotes = {}

TheContractorQuotes.STEP = 0.025
TheContractorQuotes.MIN_PERCENT = -0.15
TheContractorQuotes.MAX_PERCENT = 0.30

-- How a price looks to the customer: the first band whose upTo its share
-- over their expectation doesn't pass.
TheContractorQuotes.BANDS = {
    { key = "bargain", upTo = -0.05, tone = "good" },
    { key = "fair", upTo = 0.05, tone = "good" },
    { key = "firm", upTo = 0.15, tone = "info" },
    { key = "steep", upTo = 0.25, tone = "warn" },
    { key = "ripOff", upTo = math.huge, tone = "bad" },
}

-- Reputation by the agreed share over the going rate: { share, factor },
-- straight lines between, flat past the ends. Below 0 the job costs that
-- share of its base reputation.
TheContractorQuotes.REPUTATION_POINTS = {
    { -0.15, 1.5 }, { -0.05, 1.2 }, { 0, 1.0 }, { 0.05, 1.0 }, { 0.15, 0.8 }, { 0.25, 0.4 }, { 0.30, -0.25 },
}
-- The agreed share past which a workshop job is overcharging (102's fewer
-- arrivals): the top of Steep.
TheContractorQuotes.OVERCHARGE_PERCENT = 0.25

-- The expectation: EXPECTATION_BASE, then reputation's standing (0..1) and
-- the relationship's score (-100..100) each swing it by up to their
-- SWING, the customer's frugality shifts it, and a little chance either way.
TheContractorQuotes.EXPECTATION_BASE = 0.05
TheContractorQuotes.REPUTATION_SWING = 0.05
TheContractorQuotes.RELATIONSHIP_SWING = 0.05
TheContractorQuotes.EXPECTATION_RANDOM = 0.025
-- The least anyone expects: the market rate is never worse than Fair.
TheContractorQuotes.EXPECTATION_MIN = -0.05

-- The ceiling over the expectation: always HEADROOM_BASE (Fair's width, so
-- Fair is never refused), up to HEADROOM_RANDOM more, and URGENCY_HEADROOM
-- for each URGENCY fact, no more than MAX_URGENCY_HEADROOM in all.
TheContractorQuotes.HEADROOM_BASE = 0.05
TheContractorQuotes.HEADROOM_RANDOM = 0.10
TheContractorQuotes.URGENCY_HEADROOM = 0.10
TheContractorQuotes.MAX_URGENCY_HEADROOM = 0.20

-- What makes a customer desperate, in the order they're shown.
TheContractorQuotes.URGENCY = {
    BREAKDOWN = "breakdown",
    DEADLINE = "deadline",
}
-- A field job due within this share of the month's days (at least 1) from
-- its offer is wanted in a hurry. A workshop job's due date is ours, so
-- only a field breakdown (101) is urgent there.
TheContractorQuotes.SHORT_DEADLINE_SHARE = 0.25

-- 113-style frugality: how far a farmer's idea of a fair price sits from
-- everyone's, rolled by weight. Hidden and server only, like pay habit.
TheContractorQuotes.FRUGALITY = {
    { key = "tight", weight = 20, shift = -0.05 },
    { key = "careful", weight = 25, shift = -0.025 },
    { key = "average", weight = 35, shift = 0 },
    { key = "easyGoing", weight = 20, shift = 0.10 },
}
TheContractorQuotes.AVERAGE_FRUGALITY = "average"

-- The read: a stranger's expectation can read up to READ_OFFSET low. Each
-- job finished for them (the logbook's) takes 1 / FAMILIAR_JOBS of that
-- away, and a good relationship takes its share of MAX_SCORE away too.
TheContractorQuotes.READ_OFFSET = 0.075
TheContractorQuotes.FAMILIAR_JOBS = 5
-- How well the farm knows them, by how wide the read still is (a share of
-- READ_OFFSET): the first whose minWidth it reaches.
TheContractorQuotes.FAMILIARITY = {
    { key = "newCustomer", minWidth = 0.75 },
    { key = "known", minWidth = 0.001 },
    { key = "regular", minWidth = -math.huge },
}

-- The customer's opinion: RELATIONSHIP_PER_STEP lost for each
-- RELATIONSHIP_STEP over their expectation, no more than MAX_RELATIONSHIP_LOSS,
-- and RELATIONSHIP_GAIN for a price at least RELATIONSHIP_STEP under it. A
-- price they see as Fair costs nothing.
TheContractorQuotes.RELATIONSHIP_STEP = 0.05
TheContractorQuotes.RELATIONSHIP_PER_STEP = 1
TheContractorQuotes.MAX_RELATIONSHIP_LOSS = 4
TheContractorQuotes.RELATIONSHIP_GAIN = 1

-- tcDebug quoteOutcome's forced answers.
TheContractorQuotes.OUTCOME = { ACCEPTED = "accepted", REFUSED = "refused" }

local EPSILON = 1e-6

-- A relationship score's top (113's MAX_SCORE).
local function getMaxScore()
    return TheContractorRelationships ~= nil and TheContractorRelationships.MAX_SCORE or 100
end

-- Which jobs ----------------------------------------------------------------------

-- Whether a job is priced by quote, and so never taken as offered (whatever
-- its state): not a job
-- type with a fixed price (JOB_TYPES' fixedPrice: council work, favours,
-- yard jobs, a refuel, an inspection, a day out), the farm's own field or
-- another farm's posted job. A type with no definition is priced like most.
function TheContractorQuotes.isQuotedJob(job)
    if job == nil or job.ownField or job.postedJob ~= nil or job.customerFarmId ~= nil then
        return false
    end
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    return jobDef == nil or (not jobDef.fixedPrice and not jobDef.noConsequences)
end

-- Whether an offer can still be quoted for (it has its numbers).
function TheContractorQuotes.isQuotable(job)
    return job ~= nil and job.state == TheContractorJob.STATE.OFFERED and job.quote ~= nil and
        TheContractorQuotes.isQuotedJob(job)
end

-- Prices --------------------------------------------------------------------------

-- The stepper's shares, MIN_PERCENT to MAX_PERCENT.
function TheContractorQuotes.getSteps()
    local steps = {}
    local count = math.floor((TheContractorQuotes.MAX_PERCENT - TheContractorQuotes.MIN_PERCENT) /
        TheContractorQuotes.STEP + 0.5)
    for i = 0, count do
        table.insert(steps, TheContractorQuotes.MIN_PERCENT + i * TheContractorQuotes.STEP)
    end
    return steps
end

-- Whether a share is one of the steps (a request's, checked on the server).
function TheContractorQuotes.isStep(percent)
    if percent == nil or percent < TheContractorQuotes.MIN_PERCENT - EPSILON or
            percent > TheContractorQuotes.MAX_PERCENT + EPSILON then
        return false
    end
    local index = (percent - TheContractorQuotes.MIN_PERCENT) / TheContractorQuotes.STEP
    return math.abs(index - math.floor(index + 0.5)) < 0.001
end

-- The least a job may be priced at (base): 102's minimum charge for a
-- workshop job, nothing for the rest.
function TheContractorQuotes.getMinimumBasePrice(job)
    if job.workshop ~= nil then
        return TheContractorRepairContracts.MIN_PRICE
    end
    return 0
end

-- 248: what a share never touches (base): a workshop job's parts, passed on
-- at cost. An offer from before then (no baseDelivery) keeps its share of
-- the whole price.
function TheContractorQuotes.getFixedBasePrice(job)
    local workshop = job.workshop
    if workshop ~= nil and workshop.baseDelivery ~= nil then
        return workshop.baseParts or 0
    end
    return 0
end

local function getUnroundedBasePrice(job, percent)
    local fixed = TheContractorQuotes.getFixedBasePrice(job)
    return fixed + ((job.baseOfferedPrice or job.basePrice or 0) - fixed) * (1 + percent)
end

-- The job's price (base, without EconomyScale's factor) at a share over
-- its going rate.
function TheContractorQuotes.getBasePriceAt(job, percent)
    return math.max(math.floor(getUnroundedBasePrice(job, percent)), TheContractorQuotes.getMinimumBasePrice(job))
end

-- The same as shown and charged now.
function TheContractorQuotes.getPriceAt(job, percent)
    return TCEconomyScale.scale(TheContractorQuotes.getBasePriceAt(job, percent))
end

-- Whether a share comes to 102's minimum charge anyway: always taken, and
-- never held against the farm.
function TheContractorQuotes.isMinimumCharge(job, percent)
    local minimum = TheContractorQuotes.getMinimumBasePrice(job)
    return minimum > 0 and getUnroundedBasePrice(job, percent) <= minimum + 0.01
end

-- The stepper's options for a job: { percent, isMinimum } each, every share
-- that comes to the minimum charge folded into one (at the highest of them).
function TheContractorQuotes.getOptions(job)
    local options = {}
    for _, percent in ipairs(TheContractorQuotes.getSteps()) do
        if TheContractorQuotes.isMinimumCharge(job, percent) then
            if options[1] == nil then
                options[1] = { percent = percent, isMinimum = true }
            else
                options[1].percent = percent
            end
        else
            table.insert(options, { percent = percent, isMinimum = false })
        end
    end
    return options
end

-- The option for the going rate (0), or the nearest to it.
function TheContractorQuotes.getStartIndex(options)
    local bestIndex, bestGap = 1, nil
    for i, option in ipairs(options) do
        local gap = math.abs(option.percent)
        if bestGap == nil or gap < bestGap - EPSILON then
            bestIndex, bestGap = i, gap
        end
    end
    return bestIndex
end

-- Bands ---------------------------------------------------------------------------

-- The band a price's share over an expectation falls in.
function TheContractorQuotes.getBand(overExpectation)
    for _, band in ipairs(TheContractorQuotes.BANDS) do
        if overExpectation <= band.upTo + EPSILON then
            return band
        end
    end
    return TheContractorQuotes.BANDS[#TheContractorQuotes.BANDS]
end

-- How the player reads the customer will see a share: against the read,
-- and "fair" for a minimum charge (never held against the farm).
function TheContractorQuotes.getReadBand(job, percent)
    if TheContractorQuotes.isMinimumCharge(job, percent) then
        return TheContractorQuotes.getBand(0)
    end
    local read = job.quote ~= nil and job.quote.read or 0
    return TheContractorQuotes.getBand(percent - math.max(read, TheContractorQuotes.EXPECTATION_MIN))
end

-- Reputation ----------------------------------------------------------------------

function TheContractorQuotes.getReputationFactorFor(percent)
    local points = TheContractorQuotes.REPUTATION_POINTS
    if percent <= points[1][1] then
        return points[1][2]
    end
    for i = 2, #points do
        local low, high = points[i - 1], points[i]
        if percent <= high[1] + EPSILON then
            return low[2] + (high[2] - low[2]) * (percent - low[1]) / (high[1] - low[1])
        end
    end
    return points[#points][2]
end

-- A job's reputation factor for its agreed price: 1 without one, never
-- under 1 for a minimum charge.
function TheContractorQuotes.getReputationFactor(job)
    local agreed = job.quote ~= nil and job.quote.agreed or nil
    if agreed == nil then
        return 1
    end
    local factor = TheContractorQuotes.getReputationFactorFor(agreed)
    if TheContractorQuotes.isMinimumCharge(job, agreed) then
        return math.max(factor, 1)
    end
    return factor
end

-- Whether a job was agreed at an overcharge (a minimum charge never is).
function TheContractorQuotes.isOvercharge(job)
    local agreed = job.quote ~= nil and job.quote.agreed or nil
    return agreed ~= nil and agreed > TheContractorQuotes.OVERCHARGE_PERCENT + EPSILON and
        not TheContractorQuotes.isMinimumCharge(job, agreed)
end

-- The customer's opinion -------------------------------------------------------------

-- The change to a relationship for a price a share over the customer's
-- expectation (negative under it).
function TheContractorQuotes.getRelationshipChange(overExpectation)
    local T = TheContractorQuotes
    if overExpectation <= -T.RELATIONSHIP_STEP + EPSILON then
        return T.RELATIONSHIP_GAIN
    end
    if TheContractorQuotes.getBand(overExpectation).key == "fair" then
        return 0
    end
    local steps = math.floor(overExpectation / T.RELATIONSHIP_STEP + EPSILON)
    if steps <= 0 then
        return 0
    end
    return -math.min(T.MAX_RELATIONSHIP_LOSS, steps * T.RELATIONSHIP_PER_STEP)
end

-- Frugality (server) ------------------------------------------------------------------

function TheContractorQuotes.findFrugality(key)
    for _, entry in ipairs(TheContractorQuotes.FRUGALITY) do
        if entry.key == key then
            return entry
        end
    end
    return nil
end

function TheContractorQuotes.rollFrugality(random)
    random = random or math.random
    local total = 0
    for _, entry in ipairs(TheContractorQuotes.FRUGALITY) do
        total = total + entry.weight
    end
    local roll = random() * total
    for _, entry in ipairs(TheContractorQuotes.FRUGALITY) do
        roll = roll - entry.weight
        if roll < 0 then
            return entry.key
        end
    end
    return TheContractorQuotes.FRUGALITY[#TheContractorQuotes.FRUGALITY].key
end

-- A customer's frugality shift: the farmer's own, or a roll for anyone else
-- (a stranger's machine in the workshop, the official).
function TheContractorQuotes.getFrugalityShift(job, random)
    local farmers = g_currentMission.TheContractor.Farmers
    local key = farmers ~= nil and farmers.getFrugality ~= nil and job.customerId ~= nil and
        farmers:getFrugality(job.customerId) or nil
    local entry = TheContractorQuotes.findFrugality(key or TheContractorQuotes.rollFrugality(random))
    return entry ~= nil and entry.shift or 0
end

-- Setting up an offer (server) ---------------------------------------------------------

-- How many days from its offer a field job can be due and still be wanted in
-- a hurry (SHORT_DEADLINE_SHARE). Job generation (283) dates by it too.
function TheContractorQuotes.getShortDeadlineDays(daysPerPeriod)
    return math.max(1, math.floor((daysPerPeriod or 1) * TheContractorQuotes.SHORT_DEADLINE_SHARE))
end

-- The urgency facts for a new offer, in URGENCY's order.
function TheContractorQuotes.getUrgency(job, today, daysPerPeriod)
    local urgency = {}
    if job.workshop ~= nil then
        if TheContractorRepairContracts.isBreakdownJob(job) then
            table.insert(urgency, TheContractorQuotes.URGENCY.BREAKDOWN)
        end
        return urgency
    end
    if job.deadlineDay ~= nil and today ~= nil then
        if job.deadlineDay - today <= TheContractorQuotes.getShortDeadlineDays(daysPerPeriod) then
            table.insert(urgency, TheContractorQuotes.URGENCY.DEADLINE)
        end
    end
    return urgency
end

-- How many jobs the farm has finished for a customer (the logbook's).
function TheContractorQuotes.countFinishedJobs(farmId, customerId)
    local logbook = g_currentMission.TheContractor.Logbook
    if customerId == nil or logbook == nil or logbook.getJobEntries == nil or TheContractorLogbook == nil then
        return 0
    end
    local count = 0
    for _, entry in ipairs(logbook:getJobEntries(farmId)) do
        if entry.customerId == customerId and entry.outcome == TheContractorLogbook.OUTCOME.COMPLETED then
            count = count + 1
        end
    end
    return count
end

-- How wide the read still is, as a share of READ_OFFSET (0..1).
function TheContractorQuotes.getReadWidth(finishedJobs, score)
    local T = TheContractorQuotes
    local width = 1 - (finishedJobs or 0) / T.FAMILIAR_JOBS - math.max(0, score or 0) / getMaxScore()
    return math.max(0, math.min(1, width))
end

function TheContractorQuotes.getFamiliarity(width)
    for _, entry in ipairs(TheContractorQuotes.FAMILIARITY) do
        if width >= entry.minWidth then
            return entry.key
        end
    end
    return TheContractorQuotes.FAMILIARITY[#TheContractorQuotes.FAMILIARITY].key
end

-- The expectation from its parts: standing 0..1, score -100..100. Never
-- under EXPECTATION_MIN.
function TheContractorQuotes.getExpectation(standing, score, frugalityShift, random)
    local T = TheContractorQuotes
    return math.max(T.EXPECTATION_MIN, T.EXPECTATION_BASE + ((standing or 0.5) * 2 - 1) * T.REPUTATION_SWING +
        (score or 0) / getMaxScore() * T.RELATIONSHIP_SWING + (frugalityShift or 0) +
        ((random or math.random)() * 2 - 1) * T.EXPECTATION_RANDOM)
end

function TheContractorQuotes.getUrgencyHeadroom(urgency)
    local T = TheContractorQuotes
    return math.min(T.MAX_URGENCY_HEADROOM, #(urgency or {}) * T.URGENCY_HEADROOM)
end

-- Server: a new offer's numbers (createJob, and an offer loaded without
-- them). random: for tests.
function TheContractorQuotes.setUpOffer(job, random)
    random = random or math.random
    local tc = g_currentMission.TheContractor
    local reputation, relationships = tc.Reputation, tc.Relationships
    local standing = reputation ~= nil and reputation.getStanding ~= nil and reputation:getStanding(job.farmId) or 0.5
    local score = relationships ~= nil and relationships.getScore ~= nil and
        relationships:getScore(job.farmId, job.customerId) or 0
    local environment = g_currentMission.environment
    local urgency = environment ~= nil and
        TheContractorQuotes.getUrgency(job, environment.currentMonotonicDay, environment.daysPerPeriod) or {}

    local expectation = TheContractorQuotes.getExpectation(standing, score,
        TheContractorQuotes.getFrugalityShift(job, random), random)
    local ceiling = expectation + TheContractorQuotes.HEADROOM_BASE +
        random() * TheContractorQuotes.HEADROOM_RANDOM + TheContractorQuotes.getUrgencyHeadroom(urgency)
    local width = TheContractorQuotes.getReadWidth(
        TheContractorQuotes.countFinishedJobs(job.farmId, job.customerId), score)
    job.quote = {
        expectation = expectation,
        ceiling = ceiling,
        read = math.max(TheContractorQuotes.EXPECTATION_MIN,
            expectation - random() * width * TheContractorQuotes.READ_OFFSET),
        familiarity = TheContractorQuotes.getFamiliarity(width),
        urgency = urgency,
    }
    TCLog.info("TheContractor: farm %d job %d: going rate %.0f, expects %+.1f%%, ceiling %+.1f%%, reads %+.1f%% (%s)%s",
        job.farmId, job.id, job:getOfferedPrice(), expectation * 100, ceiling * 100, job.quote.read * 100,
        job.quote.familiarity, #urgency > 0 and ", urgent: " .. table.concat(urgency, " ") or "")
end

-- Answering a quote (server) -------------------------------------------------------------

-- Whether the customer takes a share: a minimum charge always, otherwise at
-- or under the ceiling.
function TheContractorQuotes.isAcceptable(job, percent)
    return TheContractorQuotes.isMinimumCharge(job, percent) or
        percent <= (job.quote.ceiling or job.quote.expectation or 0) + EPSILON
end

-- The share of a price over the customer's expectation, as the opinion
-- reads it (a minimum charge is never over it).
function TheContractorQuotes.getOverExpectation(job, percent)
    if TheContractorQuotes.isMinimumCharge(job, percent) then
        return math.min(0, percent - (job.quote.expectation or 0))
    end
    return percent - (job.quote.expectation or 0)
end

-- Server, from Relationships:onJobCompleted: the agreed price's gap over
-- the customer's expectation. Not word getting round (129).
function TheContractorQuotes.onJobCompleted(job)
    local quote = job.quote
    local relationships = g_currentMission.TheContractor.Relationships
    if quote == nil or quote.agreed == nil or quote.expectation == nil or job.customerId == nil or
            relationships == nil then
        return
    end
    local change = TheContractorQuotes.getRelationshipChange(TheContractorQuotes.getOverExpectation(job, quote.agreed))
    if change ~= 0 then
        relationships:adjust(job.farmId, job.customerId, change, TheContractorRelationships.WORD_REASON)
    end
end

-- Saving and streaming ------------------------------------------------------------------

local function splitWords(text)
    local words = {}
    for word in string.gmatch(text or "", "%S+") do
        table.insert(words, word)
    end
    return words
end

function TheContractorQuotes.writeStream(streamId, quote)
    streamWriteBool(streamId, quote ~= nil)
    if quote == nil then
        return
    end
    streamWriteFloat32(streamId, quote.read or 0)
    streamWriteString(streamId, quote.familiarity or "")
    streamWriteString(streamId, table.concat(quote.urgency or {}, " "))
    streamWriteBool(streamId, quote.agreed ~= nil)
    if quote.agreed ~= nil then
        streamWriteFloat32(streamId, quote.agreed)
    end
end

-- The streamed part only: the expectation and ceiling stay on the server.
function TheContractorQuotes.readStream(streamId)
    if not streamReadBool(streamId) then
        return nil
    end
    local quote = {
        read = streamReadFloat32(streamId),
        familiarity = streamReadString(streamId),
        urgency = splitWords(streamReadString(streamId)),
    }
    if streamReadBool(streamId) then
        quote.agreed = streamReadFloat32(streamId)
    end
    return quote
end

function TheContractorQuotes.saveToXML(xmlFile, key, quote)
    if quote == nil then
        return
    end
    setXMLFloat(xmlFile, key .. "#read", quote.read or 0)
    setXMLString(xmlFile, key .. "#familiarity", quote.familiarity or "")
    if quote.urgency ~= nil and #quote.urgency > 0 then
        setXMLString(xmlFile, key .. "#urgency", table.concat(quote.urgency, " "))
    end
    if quote.expectation ~= nil then
        setXMLFloat(xmlFile, key .. "#expectation", quote.expectation)
    end
    if quote.ceiling ~= nil then
        setXMLFloat(xmlFile, key .. "#ceiling", quote.ceiling)
    end
    if quote.agreed ~= nil then
        setXMLFloat(xmlFile, key .. "#agreed", quote.agreed)
    end
end

function TheContractorQuotes.loadFromXML(xmlFile, key)
    if not hasXMLProperty(xmlFile, key) then
        return nil
    end
    return {
        read = getXMLFloat(xmlFile, key .. "#read") or 0,
        familiarity = getXMLString(xmlFile, key .. "#familiarity"),
        urgency = splitWords(getXMLString(xmlFile, key .. "#urgency")),
        expectation = getXMLFloat(xmlFile, key .. "#expectation"),
        ceiling = getXMLFloat(xmlFile, key .. "#ceiling"),
        agreed = getXMLFloat(xmlFile, key .. "#agreed"),
    }
end
