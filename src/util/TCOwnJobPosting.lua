-- 204: an own-field job (203) posted to the other companies in the game (the
-- other player farms with a company) instead of being done by the farm
-- itself. Like 203 it's a property of the job, not a subsystem of its own:
--
--   - the poster's job (TCOwnFieldJobs') gets job.posting, { state, ... }
--     (see Job.lua): "open" while it's offered, "taken" once a company's
--     accepted it, "returned" once nobody has (it's an ordinary own-field
--     job again). Open or taken it can't be allocated (isPostedOut).
--   - each company asked gets an offer in its inbox (OFFER_KIND), Accept or
--     Decline, no quoting. The first to accept gets the job.
--   - the contractor's copy is an ordinary accepted job of the same type,
--     field, crop and dates, at the posted price, whose customer is the
--     posting farm (job.postedJob, job.customerFarmId): reputation and a
--     quality score as on any job, but no relationship, claim or random
--     event (TheContractorJobs:completeJob/missJob). Its field is the
--     poster's, so nothing's laid out on it or cleared from it, and a hired
--     harvest's crop goes to the poster's silos (Job:isOnPlayerField).
--   - done, the contractor invoices the poster (TheContractorFinances:
--     invoicePostedJob), due exactly a month on and paid that day whatever
--     the poster's balance; the poster's job ends with it. Missed, nothing's
--     paid and the poster's job is missed too.
--   - 212: taken, either side can get out of it, never free. The poster
--     calls it off (callOff) up to MAX_CALL_OFF_PERCENT done, paying for
--     the work done and a fee on the rest; the contractor hands it back
--     (handBack) at any point, losing reputation as on a miss and paying
--     the poster a fee. Either way the poster's job is its own again now.
--
-- The price: a suggestion (getSuggestedPrice: vanilla's reward for the
-- work at the job pay rate, none of the contractor's reputation, skill or
-- luck), moved in PERCENT_STEP steps from MIN_PERCENT to MAX_PERCENT of
-- it, stored unscaled (TCEconomyScale applies live, as on any job).
--
-- Posting and withdrawing go through TCOwnFieldJobs' request (its POST and
-- WITHDRAW kinds, and CREATE with a price for a new job posted as it's
-- made); answering an offer is the inbox message's action. The posting
-- state reaches clients in TCJobPostingEvent, and with the job.

TCOwnJobPosting = {}

TCOwnJobPosting.MIN_PERCENT = 50
TCOwnJobPosting.MAX_PERCENT = 200
TCOwnJobPosting.PERCENT_STEP = 10
TCOwnJobPosting.SUGGESTED_PERCENT = 100

TCOwnJobPosting.STATE = {
    OPEN = "open",
    TAKEN = "taken",
    RETURNED = "returned",
}

-- Inbox kinds: the offer to each company asked, and the poster's news.
TCOwnJobPosting.OFFER_KIND = "ownJobOffer"
TCOwnJobPosting.TAKEN_KIND = "ownJobTaken"
TCOwnJobPosting.NOT_TAKEN_KIND = "ownJobNotTaken"
TCOwnJobPosting.INVOICED_KIND = "ownJobInvoiced"

TCOwnJobPosting.ACCEPT_ACTION = { key = "accept", textKey = "tc_postJob_acceptButton" }
TCOwnJobPosting.DECLINE_ACTION = { key = "decline", textKey = "tc_postJob_declineButton" }

-- How long a called-off or missed post's notice stays on the board.
TCOwnJobPosting.NOTICE_MONTHS = 1

-- 212: getting out of a taken post. The poster can call it off until its
-- contractor's done more than MAX_CALL_OFF_PERCENT, paying for the work
-- done and POSTER_FEE_PERCENT of the rest; the contractor can hand it back
-- at any point, losing reputation as on a miss, paid nothing for the work
-- and paying the poster CONTRACTOR_FEE_PERCENT of the price.
TCOwnJobPosting.MAX_CALL_OFF_PERCENT = 5
TCOwnJobPosting.POSTER_FEE_PERCENT = 25
TCOwnJobPosting.CONTRACTOR_FEE_PERCENT = 15

local function getTC()
    return g_currentMission.TheContractor
end

local function isServer()
    return g_currentMission:getIsServer()
end

local function getToday()
    return g_currentMission.environment.currentMonotonicDay
end

local function contains(list, value)
    for _, item in ipairs(list) do
        if item == value then
            return true
        end
    end
    return false
end

-- Who's who --------------------------------------------------------------------------

-- A farm as other players see it: its company's name, else the farm's.
function TCOwnJobPosting.getFarmName(farmId)
    local company = getTC().Company
    local name = company ~= nil and company:getCompanyName(farmId) or nil
    if name ~= nil and name ~= "" then
        return name
    end
    local farm = g_farmManager ~= nil and g_farmManager:getFarmById(farmId) or nil
    return farm ~= nil and farm.name or tostring(farmId)
end

-- Every other farm with a company, by id: the ones a post goes to.
function TCOwnJobPosting.getOtherCompanies(farmId)
    local company = getTC().Company
    local farmIds = {}
    for _, farm in ipairs(g_farmManager:getFarms()) do
        local otherId = farm.farmId
        if otherId ~= farmId and otherId ~= FarmManager.SPECTATOR_FARM_ID and company:hasCompany(otherId) then
            table.insert(farmIds, otherId)
        end
    end
    table.sort(farmIds)
    return farmIds
end

-- Whether the farm has anyone to post to (never in single player).
function TCOwnJobPosting.hasOtherCompanies(farmId)
    return #TCOwnJobPosting.getOtherCompanies(farmId) > 0
end

-- The price ---------------------------------------------------------------------------

-- The suggested price for a job of this type on this field, unscaled: what
-- the work's worth at the job pay rate, none of a contractor's reputation,
-- skill or luck (TheContractorJobGeneration.getBasePrice).
function TCOwnJobPosting.getSuggestedPriceFor(field, jobType)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[jobType]
    if field == nil or jobDef == nil then
        return 0
    end
    return math.floor(TheContractorJobGeneration.getBasePrice(field, jobDef) *
        getTC().Settings:getJobPayMultiplier())
end

function TCOwnJobPosting.getSuggestedPrice(job)
    return TCOwnJobPosting.getSuggestedPriceFor(g_fieldManager:getFieldById(job.fieldId), job.jobType)
end

-- The percentages of the suggestion a post can ask, lowest first.
function TCOwnJobPosting.getPercents()
    local percents = {}
    for percent = TCOwnJobPosting.MIN_PERCENT, TCOwnJobPosting.MAX_PERCENT, TCOwnJobPosting.PERCENT_STEP do
        table.insert(percents, percent)
    end
    return percents
end

function TCOwnJobPosting.isValidPercent(percent)
    return type(percent) == "number" and percent >= TCOwnJobPosting.MIN_PERCENT and
        percent <= TCOwnJobPosting.MAX_PERCENT and
        (percent - TCOwnJobPosting.MIN_PERCENT) % TCOwnJobPosting.PERCENT_STEP == 0
end

-- A percentage one step up or down (steps), kept within MIN-MAX_PERCENT.
function TCOwnJobPosting.stepPercent(percent, steps)
    local stepped = percent + steps * TCOwnJobPosting.PERCENT_STEP
    return math.max(TCOwnJobPosting.MIN_PERCENT, math.min(TCOwnJobPosting.MAX_PERCENT, stepped))
end

-- Unscaled, as every job price is stored.
function TCOwnJobPosting.getPriceForPercent(suggestion, percent)
    return math.floor(suggestion * percent / 100)
end

-- The post's price at FS25_EconomyScale's price level, for showing.
function TCOwnJobPosting.getShownPrice(job)
    return TCEconomyScale.scale(job.posting ~= nil and job.posting.price or 0)
end

-- When the offers lapse ----------------------------------------------------------------

-- The day a post's offers lapse, at LAPSE_HOUR: its deadline day, whatever
-- its start (the user's call: the contractor gets the rest of that day,
-- and a job booked months ahead stays on offer until then). postedDay:
-- the day it was (or would be) posted.
TCOwnJobPosting.LAPSE_HOUR = 12

function TCOwnJobPosting.getLapseDay(job, postedDay)
    return job.deadlineDay
end

-- Whether the offers have lapsed by this day and hour (now if not given).
function TCOwnJobPosting.hasLapsed(job, postedDay, day, hour)
    day = day or getToday()
    hour = hour or g_currentMission.environment.currentHour or 0
    local lapseDay = TCOwnJobPosting.getLapseDay(job, postedDay)
    return lapseDay < day or (lapseDay == day and hour >= TCOwnJobPosting.LAPSE_HOUR)
end

-- Problems (every machine, the server checks again) ----------------------------------------

-- Why the farm can't post this job now, as an l10n key, or nil.
function TCOwnJobPosting.getPostProblem(farmId, job)
    if not getTC().Company:hasCompany(farmId) then
        return "tc_ownJob_problemNoCompany"
    end
    if job == nil then
        return "tc_ownJob_problemGone"
    end
    if job.farmId ~= farmId or not job:isOwnField() then
        return "tc_ownJob_problemNotOwnField"
    end
    if job:isPostedOut() then
        return "tc_postJob_problemPosted"
    end
    if job.state ~= TheContractorJob.STATE.ACCEPTED then
        return "tc_postJob_problemAllocated"
    end
    if job.deadlineDay == nil or TCOwnJobPosting.hasLapsed(job, getToday()) then
        return "tc_postJob_problemTooLate"
    end
    if not TCOwnJobPosting.hasOtherCompanies(farmId) then
        return "tc_postJob_problemNoCompanies"
    end
    return nil
end

-- The same for a job about to be made (TCOwnFieldJobs.create with a
-- price): its deadline and ready day (nil: ready now).
function TCOwnJobPosting.getNewPostProblem(farmId, deadlineDay, readyDay)
    if TCOwnJobPosting.hasLapsed({ deadlineDay = deadlineDay, readyDay = readyDay }, getToday()) then
        return "tc_postJob_problemTooLate"
    end
    if not TCOwnJobPosting.hasOtherCompanies(farmId) then
        return "tc_postJob_problemNoCompanies"
    end
    return nil
end

-- Why the farm can't take its post back, or nil: only one still open.
function TCOwnJobPosting.getWithdrawProblem(farmId, job)
    if job == nil then
        return "tc_ownJob_problemGone"
    end
    if job.farmId ~= farmId or job.posting == nil or job.posting.state ~= TCOwnJobPosting.STATE.OPEN then
        return "tc_postJob_problemNotOpen"
    end
    return nil
end

-- 212: why the poster can't call off its taken post (job: the poster's
-- job), or nil: it's taken, its contractor's job still live and no more
-- than MAX_CALL_OFF_PERCENT done.
function TCOwnJobPosting.getCallOffProblem(farmId, job)
    if job == nil then
        return "tc_ownJob_problemGone"
    end
    if job.farmId ~= farmId or job.posting == nil or job.posting.state ~= TCOwnJobPosting.STATE.TAKEN or
            job:isTerminal() then
        return "tc_postJob_problemNotTaken"
    end
    local contractorJob = TCOwnJobPosting.getContractorJob(job)
    if contractorJob == nil or contractorJob:isTerminal() then
        return "tc_postJob_problemNotTaken"
    end
    if (contractorJob.completionPercentage or 0) > TCOwnJobPosting.MAX_CALL_OFF_PERCENT then
        return "tc_postJob_problemTooFar"
    end
    return nil
end

-- 212: what calling off a taken post costs its poster, at the price level
-- now: the work done, and the fee on the rest.
function TCOwnJobPosting.getCallOffCost(job)
    local contractorJob = TCOwnJobPosting.getContractorJob(job)
    if contractorJob == nil then
        return 0, 0
    end
    local price = contractorJob:getPrice()
    local work = math.floor(price * (contractorJob.completionPercentage or 0) / 100)
    local fee = math.floor((price - work) * TCOwnJobPosting.POSTER_FEE_PERCENT / 100)
    return work, fee
end

-- 212: why the contractor can't hand a posted job back (job: the
-- contractor's job), or nil: it's live and still the poster's taken post.
function TCOwnJobPosting.getHandBackProblem(farmId, job)
    if job == nil or job:isTerminal() then
        return "tc_ownJob_problemGone"
    end
    if job.farmId ~= farmId or job.postedJob == nil then
        return "tc_postJob_problemNotPosted"
    end
    local posterJob = TCOwnJobPosting.getPosterJob(job)
    if posterJob == nil or posterJob:isTerminal() or posterJob.posting == nil or
            posterJob.posting.state ~= TCOwnJobPosting.STATE.TAKEN or posterJob.posting.contractorJobId ~= job.id then
        return "tc_postJob_problemNotPosted"
    end
    return nil
end

-- 212: what handing a posted job back costs its contractor, at the price
-- level now.
function TCOwnJobPosting.getHandBackFee(job)
    return math.floor(job:getPrice() * TCOwnJobPosting.CONTRACTOR_FEE_PERCENT / 100)
end

-- Why a company can't answer a post, or nil: it's open, the company was
-- asked and hasn't answered, and there's still time.
function TCOwnJobPosting.getAnswerProblem(farmId, job)
    if job == nil or job.posting == nil or job.posting.state ~= TCOwnJobPosting.STATE.OPEN then
        return "tc_postJob_problemNotOpen"
    end
    local posting = job.posting
    if not contains(posting.askedFarmIds, farmId) or posting.declinedBy[farmId] then
        return "tc_postJob_problemNotAsked"
    end
    if not getTC().Company:hasCompany(farmId) then
        return "tc_ownJob_problemNoCompany"
    end
    if TCOwnJobPosting.hasLapsed(job, posting.postedDay) then
        return "tc_postJob_problemTooLate"
    end
    return nil
end

-- The asked companies that haven't answered yet.
function TCOwnJobPosting.getUnanswered(posting)
    local farmIds = {}
    for _, farmId in ipairs(posting.askedFarmIds) do
        if not posting.declinedBy[farmId] then
            table.insert(farmIds, farmId)
        end
    end
    return farmIds
end

-- The other half -----------------------------------------------------------------------

-- The contractor's job for a taken post, or nil.
function TCOwnJobPosting.getContractorJob(job)
    local posting = job ~= nil and job.posting or nil
    if posting == nil or posting.contractorFarmId == nil or posting.contractorJobId == nil then
        return nil
    end
    return getTC().Jobs:getJob(posting.contractorFarmId, posting.contractorJobId)
end

-- The poster's job a contractor's job was posted as, or nil.
function TCOwnJobPosting.getPosterJob(job)
    local postedJob = job ~= nil and job.postedJob or nil
    if postedJob == nil then
        return nil
    end
    return getTC().Jobs:getJob(postedJob.farmId, postedJob.jobId)
end

-- The contractor's invoice to the poster for a taken post, or nil.
function TCOwnJobPosting.getInvoice(job)
    local posting = job ~= nil and job.posting or nil
    if posting == nil or posting.contractorFarmId == nil or posting.contractorJobId == nil then
        return nil
    end
    return getTC().Finances:getInvoiceForJob(posting.contractorFarmId, posting.contractorJobId)
end

-- Server: hold(jobId) for each half of a posted job the other half still
-- needs (TheContractorJobs.getHeldJobIds): while either's live, or the
-- contractor's invoice is unpaid (the poster's job reads it).
function TCOwnJobPosting.holdPartnerJobs(hold)
    local tc = getTC()
    for _, farmJobs in pairs(tc.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if job.postedJob ~= nil then
                local invoice = tc.Finances:getInvoiceForJob(job.farmId, job.id)
                if not job:isTerminal() or (invoice ~= nil and invoice.settledDay == nil) then
                    hold(job.postedJob.jobId)
                end
            end
            if job.posting ~= nil and job.posting.contractorJobId ~= nil and not job:isTerminal() then
                hold(job.posting.contractorJobId)
            end
        end
    end
end

-- Changing a post (server) ---------------------------------------------------------------

-- Server: the post as it is now, to everyone.
local function sendPosting(job)
    if g_server ~= nil then
        g_server:broadcastEvent(TCJobPostingEvent.new(job))
    end
end

-- Every machine: a job's post (TCJobPostingEvent on a client).
function TCOwnJobPosting.applyPosting(farmId, jobId, posting)
    local job = getTC().Jobs:getJob(farmId, jobId)
    if job ~= nil then
        job.posting = posting
    end
end

-- The offer message's args: from, the work, the place, the due date, the
-- price (the live args, getOfferArgs, follow a rename or a price level).
local function getOfferArgs(job)
    return {
        TCOwnJobPosting.getFarmName(job.farmId),
        "$l10n_tc_jobType_" .. job:getTypeLabel(),
        job:getLocationText(),
        string.format("$days_%d_%d", job.deadlineDay, job.deadlineDay),
        "$money_" .. TCOwnJobPosting.getShownPrice(job),
    }
end

-- Server: posts the farm's own-field job to every other company at
-- pricePercent of the suggestion. Returns nil, or why not (an l10n key).
function TCOwnJobPosting.post(farmId, jobId, pricePercent)
    if not isServer() then
        return "tc_ownJob_problemNotNow"
    end
    local job = getTC().Jobs:getJob(farmId, jobId)
    local problem = TCOwnJobPosting.getPostProblem(farmId, job)
    if problem ~= nil then
        return problem
    end
    if not TCOwnJobPosting.isValidPercent(pricePercent) then
        return "tc_postJob_problemPrice"
    end

    local suggestion = TCOwnJobPosting.getSuggestedPrice(job)
    job.posting = {
        state = TCOwnJobPosting.STATE.OPEN,
        pricePercent = pricePercent,
        price = TCOwnJobPosting.getPriceForPercent(suggestion, pricePercent),
        askedFarmIds = TCOwnJobPosting.getOtherCompanies(farmId),
        declinedBy = {},
        postedDay = getToday(),
    }
    sendPosting(job)

    local inbox = getTC().Inbox
    for _, askedFarmId in ipairs(job.posting.askedFarmIds) do
        inbox:postMessage(askedFarmId, TCOwnJobPosting.OFFER_KIND, "tc_postJob_offerTitle", "tc_postJob_offerBody",
            getOfferArgs(job), { TCOwnJobPosting.ACCEPT_ACTION, TCOwnJobPosting.DECLINE_ACTION },
            { jobId = job.id, jobFarmId = farmId })
    end

    TCLog.info("TheContractor: farm %d posted its job %d (%s, field %d) to farms %s at %d%% (%.0f of %.0f), lapses day %d",
        farmId, job.id, job.jobType, job.fieldId, table.concat(job.posting.askedFarmIds, ","), pricePercent,
        job.posting.price, suggestion, TCOwnJobPosting.getLapseDay(job, job.posting.postedDay))
    return nil
end

-- Server: the farm takes back a post nobody's accepted. Returns nil, or
-- why not.
function TCOwnJobPosting.withdraw(farmId, jobId)
    if not isServer() then
        return "tc_ownJob_problemNotNow"
    end
    local job = getTC().Jobs:getJob(farmId, jobId)
    local problem = TCOwnJobPosting.getWithdrawProblem(farmId, job)
    if problem ~= nil then
        return problem
    end
    job.posting = nil
    sendPosting(job)
    getTC().Inbox:removeMessagesForJob(farmId, jobId)
    TCLog.info("TheContractor: farm %d withdrew the post of its job %d", farmId, jobId)
    return nil
end

-- Server: nobody's taking it (all declined, the offers lapsed, or the
-- contractor's farm is gone): it's the poster's to do again, and they're
-- told. bodyKey: the message saying why (212: nil for none, the poster's
-- own call-off), titleKey its title if not "nobody took it on".
function TCOwnJobPosting.returnPost(job, bodyKey, args, titleKey)
    local posting = job.posting
    posting.state = TCOwnJobPosting.STATE.RETURNED
    posting.contractorFarmId = nil
    posting.contractorJobId = nil
    sendPosting(job)
    getTC().Inbox:removeMessagesForJob(job.farmId, job.id)
    if bodyKey ~= nil then
        getTC().Inbox:postMessage(job.farmId, TCOwnJobPosting.NOT_TAKEN_KIND, titleKey or "tc_postJob_notTakenTitle",
            bodyKey, args or { "$l10n_tc_jobType_" .. job:getTypeLabel(), job:getLocationText() })
    end
    TCLog.info("TheContractor: farm %d's post of job %d came back (%s)", job.farmId, job.id,
        bodyKey or "called off")
end

-- 212: money between the two farms of a called-off post, whatever either's
-- balance (as 204's invoice).
local function payBetween(fromFarmId, toFarmId, amount, fromMoneyType, toMoneyType)
    if amount <= 0 then
        return
    end
    g_currentMission:addMoney(-amount, fromFarmId, fromMoneyType, true, true)
    g_currentMission:addMoney(amount, toFarmId, toMoneyType, true, true)
end

-- Server (212): the poster calls off its taken post, paying the contractor
-- for the work done and the fee on the rest now. The contractor's job ends
-- without penalty, and the poster's is its own again. Returns nil, or why
-- not.
function TCOwnJobPosting.callOff(farmId, jobId)
    if not isServer() then
        return "tc_ownJob_problemNotNow"
    end
    local tc = getTC()
    local job = tc.Jobs:getJob(farmId, jobId)
    local problem = TCOwnJobPosting.getCallOffProblem(farmId, job)
    if problem ~= nil then
        return problem
    end
    local contractorJob = TCOwnJobPosting.getContractorJob(job)
    local work, fee = TCOwnJobPosting.getCallOffCost(job)
    payBetween(farmId, contractorJob.farmId, work, MoneyType.TC_CONTRACT_WORK, MoneyType.TC_JOB_PAYOUT)
    payBetween(farmId, contractorJob.farmId, fee, MoneyType.TC_CALL_OFF_FEE, MoneyType.TC_CALL_OFF_FEE)
    tc.Finances:addToYearStats(contractorJob.farmId, "received", work + fee)

    -- The post first, so the contractor's job ending finds it no longer
    -- the poster's live one.
    TCOwnJobPosting.returnPost(job, nil)
    tc.Jobs:missJob(contractorJob, true, true)
    tc.Notices:publish(contractorJob.farmId, string.format(g_i18n:getText("tc_postJob_calledOffByPosterNotice"),
        TCOwnJobPosting.getFarmName(farmId), contractorJob:getTypeText(), contractorJob:getLocationText(),
        g_i18n:formatMoney(work + fee, 0, true, true)), TCOwnJobPosting.NOTICE_MONTHS)
    TCLog.info("TheContractor: farm %d called off its posted job %d (farm %d's job %d, %.0f%% done): paid %d + %d",
        farmId, jobId, contractorJob.farmId, contractorJob.id, contractorJob.completionPercentage or 0, work, fee)
    return nil
end

-- Server (212): the contractor hands a posted job back: reputation lost as
-- on a miss, nothing for the work done, and the fee paid to the poster,
-- whose job is its own again now. Returns nil, or why not.
function TCOwnJobPosting.handBack(farmId, jobId)
    if not isServer() then
        return "tc_ownJob_problemNotNow"
    end
    local tc = getTC()
    local job = tc.Jobs:getJob(farmId, jobId)
    local problem = TCOwnJobPosting.getHandBackProblem(farmId, job)
    if problem ~= nil then
        return problem
    end
    local posterJob = TCOwnJobPosting.getPosterJob(job)
    local fee = TCOwnJobPosting.getHandBackFee(job)
    payBetween(farmId, posterJob.farmId, fee, MoneyType.TC_CALL_OFF_FEE, MoneyType.TC_CALL_OFF_FEE)

    TCOwnJobPosting.returnPost(posterJob, "tc_postJob_handedBackBody",
        { TCOwnJobPosting.getFarmName(farmId), "$l10n_tc_jobType_" .. posterJob:getTypeLabel(),
            posterJob:getLocationText(), "$money_" .. fee }, "tc_postJob_handedBackTitle")
    tc.Jobs:missJob(job, false, true)
    TCLog.info("TheContractor: farm %d handed back its job %d (farm %d's posted job %d, %.0f%% done): paid %d",
        farmId, jobId, posterJob.farmId, posterJob.id, job.completionPercentage or 0, fee)
    return nil
end

-- Server: a company takes the post on. Returns nil and the contractor's new
-- job, or why not.
function TCOwnJobPosting.accept(contractorFarmId, posterFarmId, jobId)
    if not isServer() then
        return "tc_ownJob_problemNotNow"
    end
    local tc = getTC()
    local job = tc.Jobs:getJob(posterFarmId, jobId)
    local problem = TCOwnJobPosting.getAnswerProblem(contractorFarmId, job)
    if problem ~= nil then
        return problem
    end

    local posting = job.posting
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    local contractorJob = tc.Jobs:createJob(contractorFarmId, job.jobType, job.fieldId,
        tc.JobGeneration:rollRequiredSkillLevel(contractorFarmId), job.targetPeriod, job.targetDayInPeriod,
        posting.price, tc.JobGeneration:canFulfill(contractorFarmId, jobDef, job:getFruitTypeIndex()),
        job.fruitTypeName, job.deadlineDay, false, nil, job.startState, nil, nil, nil, nil, nil, job.readyDay, nil,
        nil, nil, nil, false, { farmId = posterFarmId, jobId = jobId }, nil, job.cropSiloUniqueId)
    if contractorJob == nil then
        return "tc_ownJob_problemNotNow"
    end
    -- Server-only, read at allocation: the windrow a bale job bales.
    contractorJob.windrowFillTypeName = job.windrowFillTypeName

    posting.state = TCOwnJobPosting.STATE.TAKEN
    posting.contractorFarmId = contractorFarmId
    posting.contractorJobId = contractorJob.id
    sendPosting(job)
    tc.Inbox:removeMessagesForJob(posterFarmId, jobId)
    tc.Inbox:postMessage(posterFarmId, TCOwnJobPosting.TAKEN_KIND, "tc_postJob_takenTitle", "tc_postJob_takenBody",
        { TCOwnJobPosting.getFarmName(contractorFarmId), "$l10n_tc_jobType_" .. job:getTypeLabel(),
            job:getLocationText(), "$money_" .. contractorJob:getPrice() })

    TCLog.info("TheContractor: farm %d took on farm %d's posted job %d as its job %d (%.0f)", contractorFarmId,
        posterFarmId, jobId, contractorJob.id, posting.price)
    return nil, contractorJob
end

-- Server: a company turns the post down. Once every company asked has,
-- it comes back to the poster. Returns nil, or why not.
function TCOwnJobPosting.decline(contractorFarmId, posterFarmId, jobId)
    if not isServer() then
        return "tc_ownJob_problemNotNow"
    end
    local job = getTC().Jobs:getJob(posterFarmId, jobId)
    local problem = TCOwnJobPosting.getAnswerProblem(contractorFarmId, job)
    -- Too late is as good as no.
    if problem ~= nil and problem ~= "tc_postJob_problemTooLate" and problem ~= "tc_ownJob_problemNoCompany" then
        return problem
    end
    TCOwnJobPosting.recordDecline(job, contractorFarmId)
    return nil
end

-- Server: one company's no (or a company that's gone), and the post back
-- to the poster once there's nobody left to ask.
function TCOwnJobPosting.recordDecline(job, farmId)
    local posting = job.posting
    posting.declinedBy[farmId] = true
    TCLog.info("TheContractor: farm %d declined farm %d's posted job %d", farmId, job.farmId, job.id)
    if #TCOwnJobPosting.getUnanswered(posting) == 0 then
        TCOwnJobPosting.returnPost(job, "tc_postJob_notTakenBodyDeclined")
    else
        sendPosting(job)
        -- Its own offer goes (an inbox answer removes it anyway).
        for _, message in ipairs(getTC().Inbox:getMessagesForJob(job.farmId, job.id)) do
            if message.farmId == farmId then
                getTC().Inbox:removeMessage(message.id)
            end
        end
    end
end

-- Ends (server) -------------------------------------------------------------------------------

-- Server: a posted-out job ends (newState COMPLETED with its contractor's,
-- or MISSED). calledOff: it's being taken away from under the post (its
-- field sold, its farm deleted, the console), so an open post's offers go
-- and a contractor's job still under way is called off without penalty.
-- No logbook entry, invoice or reputation of its own: it was never this
-- farm's to work.
function TCOwnJobPosting.endPosterJob(job, newState, calledOff)
    local tc = getTC()
    local contractorJob = TCOwnJobPosting.getContractorJob(job)
    if calledOff and contractorJob ~= nil and not contractorJob:isTerminal() then
        tc.Jobs:missJob(contractorJob, true, true)
        tc.Notices:publish(contractorJob.farmId, string.format(g_i18n:getText("tc_postJob_calledOffNotice"),
            contractorJob:getTypeText(), contractorJob:getLocationText(), TCOwnJobPosting.getFarmName(job.farmId)),
            TCOwnJobPosting.NOTICE_MONTHS)
    end
    if not job:canTransitionTo(newState) then
        return
    end
    if newState == TheContractorJob.STATE.COMPLETED then
        job.completedAt = TheContractorJobs.getGameMinutes()
        job.completionPercentage = 100
    elseif contractorJob ~= nil then
        job.completionPercentage = contractorJob.completionPercentage
    end
    tc.Jobs:applyJobStateChanged(job.farmId, job.id, newState)
    if g_server ~= nil then
        g_server:broadcastEvent(TCJobStateChangedEvent.new(job.farmId, job.id, newState))
    end
    tc.Inbox:removeMessagesForJob(job.farmId, job.id)
    TCLog.info("TheContractor: farm %d's posted job %d (%s, field %d) %s%s", job.farmId, job.id, job.jobType,
        job.fieldId, newState, calledOff and ", called off" or "")
end

-- Server (TheContractorJobs:completeJob): the contractor's done it and
-- invoiced the poster, whose job is done too, and who's told what it owes.
function TCOwnJobPosting.onContractorJobCompleted(contractorJob)
    local posterJob = TCOwnJobPosting.getPosterJob(contractorJob)
    if posterJob == nil or posterJob:isTerminal() then
        return
    end
    TCOwnJobPosting.endPosterJob(posterJob, TheContractorJob.STATE.COMPLETED, false)
    local invoice = getTC().Finances:getInvoiceForJob(contractorJob.farmId, contractorJob.id)
    local dueDay = invoice ~= nil and invoice.dueDay or getToday()
    getTC().Inbox:postMessage(posterJob.farmId, TCOwnJobPosting.INVOICED_KIND, "tc_postJob_invoicedTitle",
        "tc_postJob_invoicedBody", { TCOwnJobPosting.getFarmName(contractorJob.farmId),
            "$l10n_tc_jobType_" .. posterJob:getTypeLabel(), posterJob:getLocationText(),
            "$money_" .. (invoice ~= nil and invoice.amount or contractorJob.paymentAmount or 0),
            string.format("$days_%d_%d", dueDay, dueDay) })
end

-- Server (TheContractorJobs:missJob, with its penalty): the contractor
-- didn't do it in time, so nothing's owed and the poster's job is missed
-- too, its players told on the board.
function TCOwnJobPosting.onContractorJobMissed(contractorJob)
    local posterJob = TCOwnJobPosting.getPosterJob(contractorJob)
    if posterJob == nil or posterJob:isTerminal() then
        return
    end
    -- 212: handed back, the post's already the poster's again.
    if posterJob.posting == nil or posterJob.posting.contractorJobId ~= contractorJob.id then
        return
    end
    TCOwnJobPosting.endPosterJob(posterJob, TheContractorJob.STATE.MISSED, false)
    getTC().Notices:publish(posterJob.farmId, string.format(g_i18n:getText("tc_postJob_missedNotice"),
        TCOwnJobPosting.getFarmName(contractorJob.farmId), posterJob:getTypeText(), posterJob:getLocationText()),
        TCOwnJobPosting.NOTICE_MONTHS)
end

-- Hourly (server): open posts whose offers have lapsed come back.
function TCOwnJobPosting.onHourChanged()
    local lapsed = {}
    for _, farmJobs in pairs(getTC().Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            local posting = job.posting
            if posting ~= nil and posting.state == TCOwnJobPosting.STATE.OPEN and not job:isTerminal() and
                    TCOwnJobPosting.hasLapsed(job, posting.postedDay) then
                table.insert(lapsed, job)
            end
        end
    end
    table.sort(lapsed, function(a, b) return a.id < b.id end)
    for _, job in ipairs(lapsed) do
        TCOwnJobPosting.returnPost(job, "tc_postJob_notTakenBodyLapsed")
    end
end

function TCOwnJobPosting.install()
    if isServer() then
        g_messageCenter:subscribe(MessageType.HOUR_CHANGED, TCOwnJobPosting.onHourChanged, TCOwnJobPosting)
    end
end

function TCOwnJobPosting.uninstall()
    g_messageCenter:unsubscribeAll(TCOwnJobPosting)
end

-- A farm deleted (server, TCFarmDeletion, before it's forgotten): what it
-- owes is paid to its contractors, its posts end (a contractor's job called
-- off), posts it had taken on come back to their posters, and an open post
-- it was asked about counts it as a no.
function TCOwnJobPosting.onFarmDeleted(farmId)
    local tc = getTC()
    tc.Finances:liquidate(farmId)

    local farmJobs = tc.Jobs:getAllJobs(farmId)
    table.sort(farmJobs, function(a, b) return a.id < b.id end)
    for _, job in ipairs(farmJobs) do
        if job.posting ~= nil and job:isPostedOut() then
            TCOwnJobPosting.endPosterJob(job, TheContractorJob.STATE.MISSED, true)
        end
        local posterJob = TCOwnJobPosting.getPosterJob(job)
        if posterJob ~= nil and not job:isTerminal() and posterJob.posting ~= nil and
                posterJob.posting.state == TCOwnJobPosting.STATE.TAKEN and posterJob.posting.contractorJobId == job.id then
            TCOwnJobPosting.returnPost(posterJob, "tc_postJob_notTakenBodyGone",
                { TCOwnJobPosting.getFarmName(farmId), "$l10n_tc_jobType_" .. posterJob:getTypeLabel(),
                    posterJob:getLocationText() })
        end
    end

    local asked = {}
    for otherFarmId, otherJobs in pairs(tc.Jobs.jobsByFarm) do
        if otherFarmId ~= farmId then
            for _, job in pairs(otherJobs) do
                if job.posting ~= nil and job.posting.state == TCOwnJobPosting.STATE.OPEN and
                        contains(job.posting.askedFarmIds, farmId) and not job.posting.declinedBy[farmId] then
                    table.insert(asked, job)
                end
            end
        end
    end
    table.sort(asked, function(a, b) return a.id < b.id end)
    for _, job in ipairs(asked) do
        TCOwnJobPosting.recordDecline(job, farmId)
    end
end

-- Every machine (TCFarmDeletion.forgetFarm): nothing names the farm any
-- more, so the next farm made with its id isn't taken for it.
function TCOwnJobPosting.forgetFarm(farmId)
    for otherFarmId, farmJobs in pairs(getTC().Jobs.jobsByFarm) do
        if otherFarmId ~= farmId then
            for _, job in pairs(farmJobs) do
                local posting = job.posting
                if posting ~= nil then
                    if posting.contractorFarmId == farmId then
                        posting.contractorFarmId = nil
                        posting.contractorJobId = nil
                    end
                    for i = #posting.askedFarmIds, 1, -1 do
                        if posting.askedFarmIds[i] == farmId then
                            table.remove(posting.askedFarmIds, i)
                        end
                    end
                    posting.declinedBy[farmId] = nil
                end
                if job.customerFarmId == farmId then
                    job.customerFarmId = nil
                    job.postedJob = nil
                    job.customerFarmGone = true
                end
            end
        end
    end
end

-- Inbox kinds (every machine) ---------------------------------------------------------------

-- The offer's args as they are now, or as posted once its job's gone.
local function getLiveOfferArgs(message)
    local job = getTC().Inbox:getMessageJob(message)
    if job == nil or job.posting == nil then
        return message.args
    end
    return getOfferArgs(job)
end

function TCOwnJobPosting.registerMessageKinds(inbox)
    inbox:registerMessageKind(TCOwnJobPosting.OFFER_KIND, {
        category = "job",
        endsWithJob = true,
        isOfferLive = function(job)
            return job.posting ~= nil and job.posting.state == TCOwnJobPosting.STATE.OPEN and not job:isTerminal()
        end,
        getArgs = getLiveOfferArgs,
        getConfirmText = function(message, actionKey)
            if actionKey ~= TCOwnJobPosting.ACCEPT_ACTION.key then
                return nil
            end
            local args = getLiveOfferArgs(message)
            local job = getTC().Inbox:getMessageJob(message)
            return string.format(g_i18n:getText("tc_postJob_acceptConfirm"), job ~= nil and job:getDisplayTitle() or
                "?", job ~= nil and job:getLocationText() or "?", g_i18n:formatMoney(job ~= nil and
                    TCOwnJobPosting.getShownPrice(job) or 0, 0, true, true), tostring(args[1]))
        end,
        onAction = function(farmId, message, actionKey)
            local payload = message.payload
            local problem
            if actionKey == TCOwnJobPosting.ACCEPT_ACTION.key then
                problem = TCOwnJobPosting.accept(farmId, payload.jobFarmId, payload.jobId)
            elseif actionKey == TCOwnJobPosting.DECLINE_ACTION.key then
                problem = TCOwnJobPosting.decline(farmId, payload.jobFarmId, payload.jobId)
            end
            if problem ~= nil then
                TCLog.info("TheContractor: farm %d's answer (%s) to a post of job %d not taken: %s", farmId,
                    actionKey, payload.jobId or -1, problem)
            end
        end,
    })
    inbox:registerMessageKind(TCOwnJobPosting.TAKEN_KIND, { category = "job" })
    inbox:registerMessageKind(TCOwnJobPosting.NOT_TAKEN_KIND, { category = "job", chipTone = "warn" })
    inbox:registerMessageKind(TCOwnJobPosting.INVOICED_KIND, { category = "job" })
end

-- Wire and save -------------------------------------------------------------------------

local function writeIdList(streamId, ids)
    streamWriteUInt8(streamId, #ids)
    for _, id in ipairs(ids) do
        streamWriteUInt8(streamId, id)
    end
end

local function readIdList(streamId)
    local ids = {}
    for _ = 1, streamReadUInt8(streamId) do
        table.insert(ids, streamReadUInt8(streamId))
    end
    return ids
end

-- The declined farms as a sorted list.
local function getDeclinedList(posting)
    local list = {}
    for farmId in pairs(posting.declinedBy) do
        table.insert(list, farmId)
    end
    table.sort(list)
    return list
end

local function toSet(ids)
    local set = {}
    for _, id in ipairs(ids) do
        set[id] = true
    end
    return set
end

function TCOwnJobPosting.writePosting(streamId, posting)
    streamWriteBool(streamId, posting ~= nil)
    if posting == nil then
        return
    end
    streamWriteString(streamId, posting.state)
    streamWriteInt32(streamId, posting.pricePercent)
    streamWriteFloat32(streamId, posting.price)
    writeIdList(streamId, posting.askedFarmIds)
    writeIdList(streamId, getDeclinedList(posting))
    streamWriteInt32(streamId, posting.postedDay)
    streamWriteInt32(streamId, posting.contractorFarmId or 0)
    streamWriteInt32(streamId, posting.contractorJobId or 0)
end

function TCOwnJobPosting.readPosting(streamId)
    if not streamReadBool(streamId) then
        return nil
    end
    local posting = {
        state = streamReadString(streamId),
        pricePercent = streamReadInt32(streamId),
        price = streamReadFloat32(streamId),
        askedFarmIds = readIdList(streamId),
        declinedBy = toSet(readIdList(streamId)),
        postedDay = streamReadInt32(streamId),
    }
    local contractorFarmId = streamReadInt32(streamId)
    local contractorJobId = streamReadInt32(streamId)
    posting.contractorFarmId = contractorFarmId ~= 0 and contractorFarmId or nil
    posting.contractorJobId = contractorJobId ~= 0 and contractorJobId or nil
    return posting
end

-- Jobs.writeJob/readJob: the post, and a contractor's job's poster.
function TCOwnJobPosting.writeJobStream(streamId, job)
    TCOwnJobPosting.writePosting(streamId, job.posting)
    streamWriteInt32(streamId, job.customerFarmId or 0)
    streamWriteBool(streamId, job.customerFarmGone == true)
    streamWriteBool(streamId, job.postedJob ~= nil)
    if job.postedJob ~= nil then
        streamWriteInt32(streamId, job.postedJob.farmId)
        streamWriteInt32(streamId, job.postedJob.jobId)
    end
end

function TCOwnJobPosting.readJobStream(streamId, job)
    job.posting = TCOwnJobPosting.readPosting(streamId)
    local customerFarmId = streamReadInt32(streamId)
    job.customerFarmId = customerFarmId ~= 0 and customerFarmId or nil
    job.customerFarmGone = streamReadBool(streamId)
    if streamReadBool(streamId) then
        job.postedJob = { farmId = streamReadInt32(streamId), jobId = streamReadInt32(streamId) }
    end
end

local function joinIds(ids)
    return table.concat(ids, ",")
end

local function splitIds(text)
    local ids = {}
    for token in string.gmatch(text or "", "[^,]+") do
        local id = tonumber(token)
        if id ~= nil then
            table.insert(ids, id)
        end
    end
    return ids
end

function TCOwnJobPosting.saveJobToXML(xmlFile, jobKey, job)
    local posting = job.posting
    if posting ~= nil then
        local key = jobKey .. ".posting"
        setXMLString(xmlFile, key .. "#state", posting.state)
        setXMLInt(xmlFile, key .. "#pricePercent", posting.pricePercent)
        setXMLFloat(xmlFile, key .. "#price", posting.price)
        setXMLString(xmlFile, key .. "#askedFarmIds", joinIds(posting.askedFarmIds))
        setXMLString(xmlFile, key .. "#declinedFarmIds", joinIds(getDeclinedList(posting)))
        setXMLInt(xmlFile, key .. "#postedDay", posting.postedDay)
        if posting.contractorFarmId ~= nil then
            setXMLInt(xmlFile, key .. "#contractorFarmId", posting.contractorFarmId)
            setXMLInt(xmlFile, key .. "#contractorJobId", posting.contractorJobId)
        end
    end
    if job.customerFarmId ~= nil then
        setXMLInt(xmlFile, jobKey .. "#customerFarmId", job.customerFarmId)
    end
    if job.customerFarmGone then
        setXMLBool(xmlFile, jobKey .. "#customerFarmGone", true)
    end
    if job.postedJob ~= nil then
        setXMLInt(xmlFile, jobKey .. ".postedJob#farmId", job.postedJob.farmId)
        setXMLInt(xmlFile, jobKey .. ".postedJob#jobId", job.postedJob.jobId)
    end
end

function TCOwnJobPosting.loadJobFromXML(xmlFile, jobKey, job)
    local key = jobKey .. ".posting"
    local state = getXMLString(xmlFile, key .. "#state")
    if state ~= nil then
        job.posting = {
            state = state,
            pricePercent = Utils.getNoNil(getXMLInt(xmlFile, key .. "#pricePercent"), TCOwnJobPosting.SUGGESTED_PERCENT),
            price = Utils.getNoNil(getXMLFloat(xmlFile, key .. "#price"), 0),
            askedFarmIds = splitIds(getXMLString(xmlFile, key .. "#askedFarmIds")),
            declinedBy = toSet(splitIds(getXMLString(xmlFile, key .. "#declinedFarmIds"))),
            postedDay = Utils.getNoNil(getXMLInt(xmlFile, key .. "#postedDay"), 0),
            contractorFarmId = getXMLInt(xmlFile, key .. "#contractorFarmId"),
            contractorJobId = getXMLInt(xmlFile, key .. "#contractorJobId"),
        }
    end
    job.customerFarmId = getXMLInt(xmlFile, jobKey .. "#customerFarmId")
    job.customerFarmGone = Utils.getNoNil(getXMLBool(xmlFile, jobKey .. "#customerFarmGone"), false)
    local postedFarmId = getXMLInt(xmlFile, jobKey .. ".postedJob#farmId")
    local postedJobId = getXMLInt(xmlFile, jobKey .. ".postedJob#jobId")
    if postedFarmId ~= nil and postedJobId ~= nil then
        job.postedJob = { farmId = postedFarmId, jobId = postedJobId }
    end
end

-- Console (tcJob post, tcDebug post) ------------------------------------------------------

local function describePost(job)
    local posting = job.posting
    if posting == nil then
        return string.format("Job %d isn't posted.", job.id)
    end
    local lines = { string.format("Job %d (%s on %s): %s at %d%% (%s), lapses day %d at %02d:00.", job.id, job.jobType,
        job:getLocationText(), posting.state, posting.pricePercent,
        g_i18n:formatMoney(TCOwnJobPosting.getShownPrice(job), 0, true, true),
        TCOwnJobPosting.getLapseDay(job, posting.postedDay), TCOwnJobPosting.LAPSE_HOUR) }
    for _, farmId in ipairs(posting.askedFarmIds) do
        local answer = posting.declinedBy[farmId] and "declined" or "not answered"
        if posting.contractorFarmId == farmId then
            answer = string.format("took it on (its job %d)", posting.contractorJobId or -1)
        end
        table.insert(lines, string.format("  farm %d (%s): %s", farmId, TCOwnJobPosting.getFarmName(farmId), answer))
    end
    return table.concat(lines, "\n")
end

function TCOwnJobPosting.registerConsoleCommands()
    TCConsole.register("job", "post", {
        args = "<jobId> [percent]",
        description = "Post your own field's job to the other companies, at a percentage of the suggested price",
        run = function(farmId, args)
            local jobId = tonumber(args[1])
            if jobId == nil then
                return false
            end
            local percent = tonumber(args[2] or TCOwnJobPosting.SUGGESTED_PERCENT)
            if not TCOwnJobPosting.isValidPercent(percent) then
                return string.format("The price is %d to %d%% of the suggestion, in steps of %d.",
                    TCOwnJobPosting.MIN_PERCENT, TCOwnJobPosting.MAX_PERCENT, TCOwnJobPosting.PERCENT_STEP)
            end
            local problem = TCOwnJobPosting.post(farmId, jobId, percent)
            if problem ~= nil then
                return string.format("Job %d not posted: %s", jobId, g_i18n:getText(problem))
            end
            return describePost(getTC().Jobs:getJob(farmId, jobId))
        end,
    })

    TCConsole.register("debug", "post", {
        args = "<jobId> [accept|decline|progress|handback] [farmId|percent]",
        description = "A posted job's answers, answer it as another farm (the first not to have, by default), " ..
            "set its contractor's progress, or hand it back as its contractor",
        hints = { farmId = "a farm the post went to (tcDebug post <jobId> lists them)" },
        run = function(farmId, args)
            local jobId = tonumber(args[1])
            if jobId == nil then
                return false
            end
            local job = getTC().Jobs:getJobById(jobId)
            if job == nil then
                return string.format("No job %d.", jobId)
            end
            local answer = args[2]
            if answer == nil then
                return describePost(job)
            end
            -- 212: the contractor's side, for testing calling off.
            if answer == "progress" or answer == "handback" then
                local contractorJob = TCOwnJobPosting.getContractorJob(job)
                if contractorJob == nil or contractorJob:isTerminal() then
                    return string.format("Job %d isn't taken on by anyone.\n%s", job.id, describePost(job))
                end
                if answer == "handback" then
                    local problem = TCOwnJobPosting.handBack(contractorJob.farmId, contractorJob.id)
                    if problem ~= nil then
                        return string.format("Farm %d can't hand it back: %s", contractorJob.farmId,
                            g_i18n:getText(problem))
                    end
                    return describePost(job)
                end
                local percent = tonumber(args[3])
                if percent == nil or percent < 0 or percent > 99 then
                    return false
                end
                contractorJob.completionPercentage = percent
                if g_server ~= nil then
                    g_server:broadcastEvent(TCJobProgressEvent.new(contractorJob.farmId, contractorJob.id, percent))
                end
                return string.format("Farm %d's job %d is %d%% done (it can be called off up to %d%%).",
                    contractorJob.farmId, contractorJob.id, percent, TCOwnJobPosting.MAX_CALL_OFF_PERCENT)
            end
            if answer ~= "accept" and answer ~= "decline" then
                return false
            end
            local answerFarmId = tonumber(args[3])
            if answerFarmId == nil and job.posting ~= nil then
                answerFarmId = TCOwnJobPosting.getUnanswered(job.posting)[1]
            end
            if answerFarmId == nil then
                return string.format("Nobody left to answer.\n%s", describePost(job))
            end
            local problem
            if answer == "accept" then
                problem = TCOwnJobPosting.accept(answerFarmId, job.farmId, job.id)
            else
                problem = TCOwnJobPosting.decline(answerFarmId, job.farmId, job.id)
            end
            if problem ~= nil then
                return string.format("Farm %d can't %s it: %s", answerFarmId, answer, g_i18n:getText(problem))
            end
            return describePost(job)
        end,
    })
end
