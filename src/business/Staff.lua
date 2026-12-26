-- Shared candidate pool + per-farm worker rosters (016).
--
-- Deliberate exception to this codebase's usual "state is farm-scoped"
-- convention (see CLAUDE.md): the candidate pool is global, not keyed by
-- farmId, by explicit design decision — candidates are meant to be a
-- contested shared resource. New candidates trickle in and randomly leave
-- the pool over time, independent of any player action (a daily tick, same
-- shape as Advertising's/Jobs' own daily ticks), and any farm can hire any
-- candidate currently in the pool. In multiplayer this means farms can race
-- to hire the same top talent — first hire request the server processes for
-- a given candidate wins, the rest see that candidate simply vanish from the
-- pool (same "no browsable-pool-was-in-scope" note from this ticket's first
-- pass no longer applies; see its Outcome for the full history).
--
-- Once hired, a worker leaves the pool (farmId goes from nil to the hiring
-- farm's id) and moves into that farm's own roster — the roster itself
-- *is* farm-scoped, same as everything else in this mod.
--
-- Salary (036, replacing 026's one-off hire fee) is charged per period, on
-- PERIOD_CHANGED, for every hired worker whatever their status. 047
-- re-baselined it to real UK monthly pay (a period is a month): ~2.1k for
-- the weakest possible worker (about the National Living Wage full time),
-- ~3k for an average one (~36k a year), up to ~4.55k for the best, with
-- the gap widened by paying ratings on a curve (SALARY_RATING_EXPONENT). The
-- first period is paid up front at hire, so hiring just
-- after a period change and releasing just before the next isn't free. No
-- refund on release, no proration. Pool sizing and the daily add/remove odds
-- were reviewed in 026 and kept. 058: those figures are a worker's market
-- value (getSalary). A hired worker's pay is fixed at what they were hired
-- for and only moves with an agreed rise - see PayReviews.lua. All of these
-- are full-month figures, paid less in short months (SHORT_MONTH_PAY).

TheContractorStaff = {}
TheContractorStaff_mt = Class(TheContractorStaff)

TheContractorStaff.BASE_SALARY = 1950

-- Short months: a month of fewer days is fewer working days, so pay
-- (salaries, the administrator, notice and redundancy) is scaled by the
-- save's days per period, read live at every charge and display so changing
-- the setting takes effect at once. SHORT_MONTH_PAY at 1 day, rising evenly
-- to full pay at FULL_PAY_DAYS and over. Stored salaries (worker.salary,
-- expectedSalary, market value) stay full-month figures; scalePay turns
-- them into what's paid.
TheContractorStaff.SHORT_MONTH_PAY = 0.6
TheContractorStaff.FULL_PAY_DAYS = 5

-- Workplace pension (051): auto-enrolment's employer minimum, a share of
-- the salary bill, paid with each salary run under TC_WAGES.
TheContractorStaff.PENSION_RATE = 0.03
-- Each rating is paid as rating ^ SALARY_RATING_EXPONENT x its weight, so
-- the top of the scale costs far more per point than the bottom: a 10 is
-- paid 4x a 5, not 2x. Simulated over the candidate rolls: ~2k for the
-- weakest, ~2.15k at the 10th percentile, ~2.7k median, ~3.45k at the 90th
-- and ~4.55k for the best possible worker (157: an experienced candidate's
-- are ~2.55k, ~3.05k and ~3.65k; an under-25's ~2.05k, ~2.2k and ~2.6k).
TheContractorStaff.SALARY_RATING_EXPONENT = 2
TheContractorStaff.SALARY_PER_WORK_SPEED = 8
TheContractorStaff.SALARY_PER_TIER_POINT = 4
-- 044: only a worker's SALARIED_SKILL_COUNT best operation skills are paid
-- for - you pay for their specialisms, not for being average at everything.
TheContractorStaff.SALARY_PER_SKILL_POINT = 4.5
TheContractorStaff.SALARIED_SKILL_COUNT = 2

-- Tractor experience is a ladder (small -> medium -> large), rolled the way
-- growth would have built it (see rollTierCapability): the worker's biggest
-- size comes from TOP_TIER_WEIGHTS, and every size below it is at
-- HEAD_START_THRESHOLD or more. Every candidate is rated on every size
-- (213: a size never blocks, a low rating only costs quality and wear), at
-- getTierFloor or better: small at MIN_SMALL_RATING (the user's call: no
-- one is hired who can't drive one), the others at
-- TheContractorWorker.TIER_FLOOR, or HEAD_START_RATING over a size at
-- HEAD_START_THRESHOLD.
TheContractorStaff.MIN_SMALL_RATING = 3
TheContractorStaff.TOP_TIER_WEIGHTS = {
    { tier = "small", weight = 0.3 },
    { tier = "medium", weight = 0.35 },
    { tier = "large", weight = 0.35 },
}

-- 175: the farmingScale setting (TheContractorSettings.FARMING_SCALES) picks
-- the local labour market. MIXED uses TOP_TIER_WEIGHTS and
-- YOUNG_TOP_TIER_WEIGHTS (below); the others swap in their own pair, so
-- large-scale arable country (the US) has more large-tractor drivers, young
-- ones included, and small-scale country fewer. largeRatingRolls: a large
-- rating is the best of that many rolls (still no better than the medium
-- one), so large-scale drivers are better on them too. Pay needs nothing
-- more: getSalary already pays for tractor ratings, so a better market
-- costs more. Simulated over the candidate rolls (candidates with a large
-- rating / one of 5 or more / median salary): mixed 22% / 12% / ~2.68k,
-- large-scale 39% / 30% / ~2.85k, small-scale 10% / 5% / ~2.61k.
TheContractorStaff.FARMING_SCALE_TIERS = {
    small = {
        full = { 0.45, 0.4, 0.15 },
        young = { 0.85, 0.15, 0 },
        largeRatingRolls = 1,
    },
    large = {
        full = { 0.15, 0.3, 0.55 },
        young = { 0.6, 0.3, 0.1 },
        largeRatingRolls = 2,
    },
}

-- 044: operation skills. Every skill gets a SKILL_BASE_MIN-SKILL_BASE_MAX
-- base roll, then SPECIALISMS_MIN-SPECIALISMS_MAX of them, picked at random,
-- are re-rolled as specialisms (SPECIALISM_MIN-SPECIALISM_MAX), so each
-- worker has something they're clearly good at.
TheContractorStaff.SKILL_BASE_MIN = 1
TheContractorStaff.SKILL_BASE_MAX = 4
TheContractorStaff.SPECIALISM_MIN = 5
TheContractorStaff.SPECIALISM_MAX = 10
TheContractorStaff.SPECIALISMS_MIN = 1
TheContractorStaff.SPECIALISMS_MAX = 2

-- 157: experience. A candidate's starting stats follow their age: the
-- figures above are for someone with full experience (EXPERIENCE_FULL_AGE
-- and over), the YOUNG_ ones for a MIN_AGE school leaver, and every
-- limit in between is a straight blend (getExperience, blend). So the young
-- are mostly cheap and unskilled with room to grow (growthPotential), and
-- the older the candidate the likelier they're good now.
TheContractorStaff.EXPERIENCE_FULL_AGE = 35
TheContractorStaff.YOUNG_WORK_SPEED_MAX = 4
TheContractorStaff.YOUNG_TOP_TIER_WEIGHTS = {
    { tier = "small", weight = 0.8 },
    { tier = "medium", weight = 0.2 },
    { tier = "large", weight = 0 },
}
TheContractorStaff.YOUNG_SKILL_BASE_MAX = 2
TheContractorStaff.YOUNG_SPECIALISM_MIN = 4
TheContractorStaff.YOUNG_SPECIALISM_MAX = 6
TheContractorStaff.YOUNG_SPECIALISMS_MIN = 0
TheContractorStaff.YOUNG_SPECIALISMS_MAX = 1
-- 157: ages lean young: the younger of AGE_ROLLS uniform MIN_AGE-MAX_AGE
-- rolls (two: about 30% under 25, half under 31, 5% over 50).
TheContractorStaff.AGE_ROLLS = 2

-- Pool lifecycle: seeded up to INITIAL_POOL_SIZE candidates on first ever
-- load (or if an existing save's pool is found empty, e.g. upgrading a save
-- from before this existed — see ensureInitialPool). After that it turns
-- over by the month, not the day (174), so a short month sees as many new
-- faces as a long one: POOL_ARRIVALS_PER_MONTH new candidates on average,
-- spread over the month's days (a 1-day month gets them all at once), while
-- POOL_MAX_SIZE allows. Each candidate leaves at POOL_LEAVE_RATE per month,
-- a continuous rate split evenly over the days (getDailyPoolOdds), so they
-- stay about 1 / POOL_LEAVE_RATE months on average at any month length.
-- Simulated, the pool holds ~4.7 at 28 days a month, ~5 at 7 and ~7 at 1,
-- with ~3.8 newcomers a month at any length (before 174 it held ~3.3, with
-- ~3.5 newcomers in a 7-day month and ~0.5 in a 1-day one).
TheContractorStaff.INITIAL_POOL_SIZE = 6
TheContractorStaff.POOL_MAX_SIZE = 8
TheContractorStaff.POOL_ARRIVALS_PER_MONTH = 4
TheContractorStaff.POOL_LEAVE_RATE = 0.8

-- Age and growth (030). Every worker gets a visible age and a hidden pool of
-- growthPotential points, rolled together at creation: the younger the
-- worker, the bigger the pool can be (MAX_GROWTH_POTENTIAL at MIN_AGE,
-- nothing from GROWTH_POTENTIAL_ZERO_AGE on), times a random
-- GROWTH_POTENTIAL_MIN_ROLL-1 so two workers of the same age still differ.
-- Market value ignores both - it follows current ability (user's call).
TheContractorStaff.MIN_AGE = 18
TheContractorStaff.MAX_AGE = 60
TheContractorStaff.MAX_GROWTH_POTENTIAL = 12
TheContractorStaff.GROWTH_POTENTIAL_ZERO_AGE = 55
TheContractorStaff.GROWTH_POTENTIAL_MIN_ROLL = 0.4

-- Each completed job gives every worker on it one growth step, worth
-- GROWTH_BASE_CHANCE x the job's quality (029, getGrowthQualityMultiplier)
-- x how much the job stretched them. At or under the job's requiredSkillLevel on their weaker
-- rating for the job (tractor or operation skill, 044) is a stretch; more
-- than GROWTH_EASY_MARGIN above it is easy work. The stats a step can move
-- are workSpeed, the operation skill used (044) and the tractor tier
-- driven. 215: a step no longer rolls for a point; each of those stats
-- builds up progress (0-1) by its GROWTH_WEIGHTS share of the step, times
-- GROWTH_LEVEL_MULTIPLIERS for its current value (capped at
-- GROWTH_MAX_CHANCE): what used to be its chance of growing, so the
-- average pace is the old one, without the luck. At 1 the stat goes up a
-- point, spending one growthPotential point, and the rest carries over.
-- A tier reaching HEAD_START_THRESHOLD also lifts the next tier up to
-- HEAD_START_RATING if it's under that, as part of the same growth (it's
-- the same kind of machine, only bigger: 213's head start).
-- So the basics come quickly and the top of the scale is slow: on a
-- stretching job, a skill at 1-2 moves up in ~3 jobs, one at 5 in ~5-6,
-- one at 8 in ~12 and one at 9 in ~18 (several times that on easy work).
-- Growing a stat that's still under GROWTH_FREE_BELOW doesn't spend
-- growthPotential, so even an older worker with none left picks the basics
-- up; the rest of their stats stop building up.
TheContractorStaff.GROWTH_BASE_CHANCE = 0.3
TheContractorStaff.GROWTH_MAX_CHANCE = 0.9
-- Indexed by the stat's current value (growing from 1 is [1]).
TheContractorStaff.GROWTH_LEVEL_MULTIPLIERS = { 3, 2.5, 1.8, 1.3, 1, 0.8, 0.6, 0.45, 0.3 }
TheContractorStaff.GROWTH_FREE_BELOW = 3
TheContractorStaff.GROWTH_QUALITY_REFERENCE = 0.85
TheContractorStaff.GROWTH_QUALITY_MAX = 1.15
TheContractorStaff.GROWTH_STRETCH_MULTIPLIER = 1.5
TheContractorStaff.GROWTH_EASY_MULTIPLIER = 0.5
TheContractorStaff.GROWTH_EASY_MARGIN = 2
TheContractorStaff.HEAD_START_THRESHOLD = 7
TheContractorStaff.HEAD_START_RATING = 2
TheContractorStaff.GROWTH_WEIGHTS = {
    skill = 0.35,
    tier = 0.3,
    workSpeed = 0.2,
}

-- Sickness (031). Every worker gets a hidden 0-1 sicknessPropensity at
-- creation, rolled as random()^2 so most are fairly healthy and a few are
-- sickly. At the start of each day, every hired worker who isn't already
-- off sick has SICK_MAX_DAILY_CHANCE x propensity chance to fall sick,
-- tuned so the sickliest fifth average one bout every 7 days. A bout is 1
-- day, with SICK_EXTRA_DAY_CHANCE of each further day up to SICK_MAX_DAYS
-- (so 80% one day, 16% two, ~4% three or more). A worker who's out on a job
-- or in its cooldown when they fall ill finishes it first and goes off sick
-- once they're back (pendingSickDays) - sickness never pulls anyone off a
-- job or causes a missed one (024) by itself. 055: a health and safety
-- programme lowers the daily chance and shortens bouts
-- (TheContractorHealthSafety), and without one a worker falling sick can
-- bring a workplace inspection.
TheContractorStaff.SICK_MAX_DAILY_CHANCE = 0.21
TheContractorStaff.SICK_EXTRA_DAY_CHANCE = 0.2
TheContractorStaff.SICK_MAX_DAYS = 5

-- Retirement (039). On each birthday from RETIREMENT_MIN_AGE, a hired worker
-- who hasn't already handed in their notice rolls to retire: the chance
-- climbs from RETIREMENT_MIN_CHANCE at RETIREMENT_MIN_AGE to certain at
-- RETIREMENT_CERTAIN_AGE, along a cubic so most of it comes late. Simulated,
-- that's ~2% retired by 51, ~17% by 55, ~71% by 60 and ~97% by 63; the median
-- worker goes at 59. A successful roll gives RETIREMENT_NOTICE_MONTHS of
-- notice: they keep working until the start of that period, then leave the
-- roster (or, if they're out on a job then, as soon as they're back - see
-- setWorkerStatus). Pool candidates never retire; they don't stay long
-- enough. 056: a worker who quits from low morale (Morale.lua) leaves the
-- same way, after a month's notice; low morale also makes the birthday roll
-- more likely.
TheContractorStaff.RETIREMENT_MIN_AGE = 50
TheContractorStaff.RETIREMENT_CERTAIN_AGE = 65
TheContractorStaff.RETIREMENT_MIN_CHANCE = 0.02
TheContractorStaff.RETIREMENT_CURVE_EXPONENT = 3
TheContractorStaff.RETIREMENT_NOTICE_MONTHS = 6

-- tcHiring is unused since 036 (salaries replaced the hire fee) but stays
-- registered: old saves' finance history may reference it, and dropping it
-- would shift every later stat's index.
table.insert(FinanceStats.statNames, "tcHiring")
FinanceStats.statNameToIndex["tcHiring"] = #FinanceStats.statNames
table.insert(FinanceStats.statNames, "tcWages")
FinanceStats.statNameToIndex["tcWages"] = #FinanceStats.statNames

function TheContractorStaff.new()
    local self = {}
    setmetatable(self, TheContractorStaff_mt)

    -- workersByFarm[farmId][workerId] = TheContractorWorker (hired, farmId set)
    self.workersByFarm = {}
    -- candidatePool[id] = TheContractorWorker (unhired, farmId nil). Global,
    -- not farm-scoped — see file header.
    self.candidatePool = {}
    -- Single counter shared by both spaces: a candidate keeps its id when it
    -- gets hired and moves into a farm's roster, so there's only ever one id
    -- space to track, not two.
    self.nextWorkerId = 1

    MoneyType.TC_HIRING = MoneyType.register("tcHiring", "tc_moneyType_hiring")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1
    MoneyType.TC_WAGES = MoneyType.register("tcWages", "tc_moneyType_wages")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1

    return self
end

-- Query API -------------------------------------------------------------

function TheContractorStaff:getWorker(farmId, workerId)
    local farmWorkers = self.workersByFarm[farmId]
    if farmWorkers == nil then
        return nil
    end
    return farmWorkers[workerId]
end

-- 090: a fresh id from the worker counter. Office staff take theirs from
-- it too, so no id is ever both a worker's and an office member's.
function TheContractorStaff:takeWorkerId()
    local id = self.nextWorkerId
    self.nextWorkerId = self.nextWorkerId + 1
    return id
end

-- A loaded id that's already in use: the counter moves past it.
function TheContractorStaff:reserveWorkerId(id)
    if id >= self.nextWorkerId then
        self.nextWorkerId = id + 1
    end
end

function TheContractorStaff:getRoster(farmId)
    local result = {}
    local farmWorkers = self.workersByFarm[farmId]
    if farmWorkers ~= nil then
        for _, worker in pairs(farmWorkers) do
            table.insert(result, worker)
        end
    end
    return result
end

-- 201: a temp booked from the agency (TheContractorAgency).
function TheContractorStaff.isTemp(worker)
    return TheContractorAgency ~= nil and TheContractorAgency.isTemp(worker)
end

-- 201: a worker's name where the menu lists or labels them: "Isla
-- Marshall (T)" for an agency temp, else just the name. Never a sentence in
-- a data field: the details say until when.
function TheContractorStaff.getListName(worker)
    if TheContractorStaff.isTemp(worker) then
        return string.format(g_i18n:getText("tc_agency_tempName"), worker.name)
    end
    return worker.name
end

-- 201: the roster without the agency's temps: the farm's own employees,
-- for everything only they have (pay, morale, holidays, the headcount).
function TheContractorStaff:getPermanentRoster(farmId)
    local result = {}
    for _, worker in ipairs(self:getRoster(farmId)) do
        if not TheContractorStaff.isTemp(worker) then
            table.insert(result, worker)
        end
    end
    return result
end

-- The share of a full month's pay a month of daysPerPeriod days pays (see
-- SHORT_MONTH_PAY).
function TheContractorStaff.getPayFactor(daysPerPeriod)
    daysPerPeriod = daysPerPeriod or g_currentMission.environment.daysPerPeriod
    local minPay, fullDays = TheContractorStaff.SHORT_MONTH_PAY, TheContractorStaff.FULL_PAY_DAYS
    local progress = math.max(0, math.min(1, (daysPerPeriod - 1) / (fullDays - 1)))
    return minPay + (1 - minPay) * progress
end

-- A full-month amount as it's paid this month, in whole money, at
-- FS25_EconomyScale's price level (TCEconomyScale). Salaries are stored
-- unscaled, so changing that mod's setting moves them straight away.
function TheContractorStaff.scalePay(amount)
    return math.floor(amount * TheContractorStaff.getPayFactor() * TCEconomyScale.getFactor() + 0.5)
end

-- The farm's salary bill per period (036): every hired worker, whatever
-- their status, at this month's pay (scalePay). 201: not the temps, whose
-- booking was paid up front.
function TheContractorStaff:getTotalSalary(farmId)
    local total = 0
    for _, worker in ipairs(self:getPermanentRoster(farmId)) do
        total = total + worker.salary
    end
    return TheContractorStaff.scalePay(total)
end

-- Everyone paid in the salary run: the roster plus the office staff (057,
-- 090), who aren't on it.
function TheContractorStaff:getPayroll(farmId)
    return self:getTotalSalary(farmId) + g_currentMission.TheContractor.Office:getSalary(farmId)
end

-- Employees, for employer's liability (051): the roster plus the office
-- staff (057, 090). 201: the agency employs its temps.
function TheContractorStaff:getHeadcount(farmId)
    return #self:getPermanentRoster(farmId) + g_currentMission.TheContractor.Office:getHeadcount(farmId)
end

-- The employer's pension contribution on the payroll (051).
function TheContractorStaff:getPensionCost(farmId)
    return self:getPayroll(farmId) * TheContractorStaff.PENSION_RATE
end

-- What each salary run actually costs: salaries plus pension.
function TheContractorStaff:getWageBill(farmId)
    return self:getPayroll(farmId) + self:getPensionCost(farmId)
end

function TheContractorStaff:getIdleWorkers(farmId)
    local result = {}
    for _, worker in ipairs(self:getRoster(farmId)) do
        if worker:isIdle() then
            table.insert(result, worker)
        end
    end
    return result
end

-- 097: idle and at work (not gone home): who can be given a job or a
-- vehicle to drive.
function TheContractorStaff:getAvailableWorkers(farmId)
    local result = {}
    local now = TheContractorWorkingHours.getNow()
    for _, worker in ipairs(self:getRoster(farmId)) do
        if TheContractorWorkingHours.isAvailable(worker, now) then
            table.insert(result, worker)
        end
    end
    return result
end

-- The pool any farm can currently hire from (017's Staff UI browse list).
-- 171: farmId (optional) leaves out the candidates kept for another farm
-- (the show's careers stand); without it, every candidate. 201: never the
-- agency's people (TheContractorAgency:getPool).
function TheContractorStaff:getCandidatePool(farmId)
    local result = {}
    for _, candidate in pairs(self.candidatePool) do
        if candidate.agency == nil and (farmId == nil or TheContractorStaff.isCandidateFor(candidate, farmId)) then
            table.insert(result, candidate)
        end
    end
    return result
end

-- 171: whether a farm can see and hire a candidate: one kept for a farm
-- (keptForFarmId, from before 195) is that farm's alone. 195: one at the
-- show (showId) is met there and hired only by talking to them
-- (hireWorker's atShow), so they're nobody's to see in the pool. 201: the
-- agency's people are booked, never hired.
function TheContractorStaff.isCandidateFor(candidate, farmId)
    if candidate.showId ~= nil or candidate.agency ~= nil then
        return false
    end
    return candidate.keptForFarmId == nil or candidate.keptForFarmId == farmId
end

-- 195: the candidates at a show (every machine), in their spots' order.
function TheContractorStaff:getShowCandidates(showId)
    local result = {}
    for _, candidate in pairs(self.candidatePool) do
        if showId ~= nil and candidate.showId == showId then
            table.insert(result, candidate)
        end
    end
    table.sort(result, function(a, b)
        if (a.showSpot or 0) ~= (b.showSpot or 0) then
            return (a.showSpot or 0) < (b.showSpot or 0)
        end
        return a.id < b.id
    end)
    return result
end

function TheContractorStaff:getCandidate(candidateId)
    return self.candidatePool[candidateId]
end

-- Stat rolling ------------------------------------------------------------

-- 157: 0 for a MIN_AGE candidate, 1 from EXPERIENCE_FULL_AGE on. No age
-- (a worker from an old save rolled before their age is known) is full.
function TheContractorStaff.getExperience(age)
    if age == nil then
        return 1
    end
    local minAge, fullAge = TheContractorStaff.MIN_AGE, TheContractorStaff.EXPERIENCE_FULL_AGE
    return math.max(0, math.min(1, (age - minAge) / (fullAge - minAge)))
end

-- 157: a limit between its YOUNG_ value (experience 0) and its full one.
local function blend(young, full, experience)
    return math.floor(young + (full - young) * experience + 0.5)
end

function TheContractorStaff.rollWorkSpeed(experience)
    experience = experience or 1
    return math.random(1, blend(TheContractorStaff.YOUNG_WORK_SPEED_MAX, TheContractorWorker.MAX_SKILL, experience))
end

-- 175: the farmingScale setting's key, MIXED without settings (tests, or
-- before they've loaded).
function TheContractorStaff.getFarmingScale()
    local tc = g_currentMission.TheContractor
    if tc ~= nil and tc.Settings ~= nil and tc.Settings.getFarmingScale ~= nil then
        return tc.Settings:getFarmingScale()
    end
    return "mixed"
end

local function rollTopTier(experience, scaleTiers)
    local weights = {}
    local totalWeight = 0
    for i, entry in ipairs(TheContractorStaff.TOP_TIER_WEIGHTS) do
        local full = scaleTiers ~= nil and scaleTiers.full[i] or entry.weight
        local young = scaleTiers ~= nil and scaleTiers.young[i] or TheContractorStaff.YOUNG_TOP_TIER_WEIGHTS[i].weight
        weights[i] = young + (full - young) * experience
        totalWeight = totalWeight + weights[i]
    end
    local roll = math.random() * totalWeight
    for i, entry in ipairs(TheContractorStaff.TOP_TIER_WEIGHTS) do
        roll = roll - weights[i]
        if roll < 0 then
            return entry.tier
        end
    end
    return TheContractorStaff.TOP_TIER_WEIGHTS[1].tier
end

-- See TOP_TIER_WEIGHTS. Sizes below the top one are HEAD_START_THRESHOLD-10
-- (reaching the threshold is what gave them a start on the next). The top
-- one is no better than the size below it, and under the threshold unless
-- it's the biggest there is. Sizes above the top one are at their floor
-- (213, getTierFloor). 175: scale is a farmingScale key (the setting's if
-- nil).
function TheContractorStaff.rollTierCapability(experience, scale)
    local tierCapability = {}
    local scaleTiers = TheContractorStaff.FARMING_SCALE_TIERS[scale or TheContractorStaff.getFarmingScale()]
    local topTier = rollTopTier(experience or 1, scaleTiers)
    local largeRatingRolls = scaleTiers ~= nil and scaleTiers.largeRatingRolls or 1

    local threshold, maxRating = TheContractorStaff.HEAD_START_THRESHOLD, TheContractorWorker.MAX_SKILL
    local below = nil
    local aboveTop = false
    for _, tier in ipairs(TheContractorWorker.TIERS) do
        if aboveTop then
            tierCapability[tier] = TheContractorStaff.getTierFloor(tierCapability, tier)
        elseif tier == topTier then
            local cap = below or maxRating
            if TheContractorStaff.getNextTier(tier) ~= nil then
                cap = math.min(cap, threshold - 1)
            end
            local rolls = tier == "large" and largeRatingRolls or 1
            local floor = TheContractorStaff.getTierFloor(tierCapability, tier)
            local rating = floor
            for _ = 1, rolls do
                rating = math.max(rating, math.random(floor, cap))
            end
            tierCapability[tier] = rating
            aboveTop = true
        else
            tierCapability[tier] = math.random(threshold, maxRating)
            below = tierCapability[tier]
        end
    end
    return tierCapability
end

-- 213: the least a worker can be rated on `tier`, given their ratings on
-- the sizes below it: MIN_SMALL_RATING for small, HEAD_START_RATING over a
-- size at HEAD_START_THRESHOLD or more, else TheContractorWorker.TIER_FLOOR.
function TheContractorStaff.getTierFloor(tierCapability, tier)
    local tiers = TheContractorWorker.TIERS
    if tier == tiers[1] then
        return TheContractorStaff.MIN_SMALL_RATING
    end
    for i, t in ipairs(tiers) do
        if t == tier then
            local below = tierCapability[tiers[i - 1]]
            if below ~= nil and below >= TheContractorStaff.HEAD_START_THRESHOLD then
                return TheContractorStaff.HEAD_START_RATING
            end
            break
        end
    end
    return TheContractorWorker.TIER_FLOOR
end

-- 213: raises every size under its floor (getTierFloor, smallest first so
-- a raised size's head start counts), or with no rating at all, to it -
-- for a save from before the floors. Whether it changed anything.
function TheContractorStaff.applyTierFloors(tierCapability)
    local changed = false
    for _, tier in ipairs(TheContractorWorker.TIERS) do
        local floor = TheContractorStaff.getTierFloor(tierCapability, tier)
        local rating = tierCapability[tier]
        if rating == nil or rating < floor then
            tierCapability[tier] = floor
            changed = true
        end
    end
    return changed
end

-- 044: see SKILL_BASE_MIN/SPECIALISM_MIN above, and 157's YOUNG_ limits.
function TheContractorStaff.rollSkills(experience)
    experience = experience or 1
    local S = TheContractorStaff
    local baseMax = blend(S.YOUNG_SKILL_BASE_MAX, S.SKILL_BASE_MAX, experience)
    local skills = {}
    for _, skill in ipairs(TheContractorWorker.SKILLS) do
        skills[skill] = math.random(S.SKILL_BASE_MIN, baseMax)
    end

    local remaining = table.clone(TheContractorWorker.SKILLS)
    local specialisms = math.random(blend(S.YOUNG_SPECIALISMS_MIN, S.SPECIALISMS_MIN, experience),
        blend(S.YOUNG_SPECIALISMS_MAX, S.SPECIALISMS_MAX, experience))
    local specialismMin = blend(S.YOUNG_SPECIALISM_MIN, S.SPECIALISM_MIN, experience)
    local specialismMax = blend(S.YOUNG_SPECIALISM_MAX, S.SPECIALISM_MAX, experience)
    for _ = 1, specialisms do
        local skill = table.remove(remaining, math.random(#remaining))
        skills[skill] = math.max(skills[skill], math.random(specialismMin, specialismMax))
    end
    return skills
end

-- 045: uniform - a trait, not a skill.
function TheContractorStaff.rollCleanliness()
    return math.random(TheContractorWorker.MIN_CLEANLINESS, TheContractorWorker.MAX_CLEANLINESS)
end

-- 157: see AGE_ROLLS.
function TheContractorStaff.rollAge()
    local age = TheContractorStaff.MAX_AGE
    for _ = 1, TheContractorStaff.AGE_ROLLS do
        age = math.min(age, math.random(TheContractorStaff.MIN_AGE, TheContractorStaff.MAX_AGE))
    end
    return age
end

function TheContractorStaff.rollBirthPeriod()
    return math.random(1, Environment.PERIODS_IN_YEAR)
end

function TheContractorStaff.rollGrowthPotential(age)
    local zeroAge, minAge = TheContractorStaff.GROWTH_POTENTIAL_ZERO_AGE, TheContractorStaff.MIN_AGE
    local ageFactor = math.max(0, math.min(1, (zeroAge - age) / (zeroAge - minAge)))
    local minRoll = TheContractorStaff.GROWTH_POTENTIAL_MIN_ROLL
    local roll = minRoll + (1 - minRoll) * math.random()
    return math.floor(TheContractorStaff.MAX_GROWTH_POTENTIAL * ageFactor * roll + 0.5)
end

function TheContractorStaff.rollSicknessPropensity()
    return math.random() ^ 2
end

-- Per period (036): the market value for these stats, what a candidate asks
-- for. 058: a hired worker's pay starts here and stays put when they grow -
-- growth raises their market value (TheContractorPayReviews.getMarketValue)
-- instead.
function TheContractorStaff.getSalary(workSpeed, tierCapability, skills, adsSkills)
    local exponent = TheContractorStaff.SALARY_RATING_EXPONENT
    local salary = TheContractorStaff.BASE_SALARY + workSpeed ^ exponent * TheContractorStaff.SALARY_PER_WORK_SPEED

    -- 213: a size at the floor everyone has is worth nothing.
    for _, tier in ipairs(TheContractorWorker.TIERS) do
        local rating = tierCapability[tier]
        if rating ~= nil and rating > TheContractorWorker.TIER_FLOOR then
            salary = salary + rating ^ exponent * TheContractorStaff.SALARY_PER_TIER_POINT
        end
    end

    -- 044: the best SALARIED_SKILL_COUNT operation skills only.
    local ratings = {}
    for _, skill in ipairs(TheContractorWorker.SKILLS) do
        table.insert(ratings, (skills or {})[skill] or TheContractorWorker.MIN_SKILL)
    end
    table.sort(ratings, function(a, b) return a > b end)
    for i = 1, math.min(TheContractorStaff.SALARIED_SKILL_COUNT, #ratings) do
        salary = salary + ratings[i] ^ exponent * TheContractorStaff.SALARY_PER_SKILL_POINT
    end

    -- 091: ADS workshop skills. A skilled worker is worth more whether or
    -- not the workshop is using them right now.
    if adsSkills ~= nil then
        salary = salary + TheContractorWorkshop.getSalaryPremium(adsSkills)
    end

    return math.floor(salary + 0.5)
end

-- A new name in the nameStyle setting's style (TCNames). Server only, as
-- with everything else rolled for a candidate.
function TheContractorStaff.generateName(gender)
    local tc = g_currentMission.TheContractor
    local styleKey = tc ~= nil and tc.Settings ~= nil and tc.Settings:getNameStyle() or TCNames.DEFAULT_STYLE
    return TCNames.generate(gender, styleKey)
end

-- A worker saved before 041 has a name but no gender: go by their first
-- name, or roll one if it's not in any style.
function TheContractorStaff.guessGender(name)
    local firstName = string.match(name or "", "^(%S+)")
    return TCNames.findGender(firstName) or TCWorkerAppearance.rollGender()
end

function TheContractorStaff.formatTierCapability(tierCapability)
    local parts = {}
    for _, tier in ipairs(TheContractorWorker.TIERS) do
        table.insert(parts, tier .. "=" .. tostring(tierCapability[tier] or TheContractorWorker.TIER_FLOOR))
    end
    return table.concat(parts, ", ")
end

-- 044, console/log only: "harvesting=3, baling=8, ...".
function TheContractorStaff.formatSkills(skills)
    local parts = {}
    for _, skill in ipairs(TheContractorWorker.SKILLS) do
        table.insert(parts, skill .. "=" .. tostring(skills[skill]))
    end
    return table.concat(parts, ", ")
end

-- Candidate pool lifecycle (server-authoritative) ------------------------

-- Rolls a brand new candidate and adds it to the pool, applying locally and
-- broadcasting to all clients (see file header — every client needs to see
-- the same shared pool, not just the farm that happens to be looking at it).
-- No-ops (returns nil) if the pool is already at POOL_MAX_SIZE.
--
-- 171: options (optional): age (instead of rollAge), and keptForFarmId and
-- keptUntilDay for a candidate kept for one farm until that day (the show's
-- careers stand before 195). A kept candidate isn't counted against
-- POOL_MAX_SIZE, nor stopped by it. 195: showId and showSpot for one met
-- at the show (not counted either), experienceAge (their stats rolled for
-- that age's experience, not their own) and payFactor (what they ask, of
-- their market value). 201: agency (the agency's terms, TheContractorAgency:
-- one on its books, not counted either), experienced (a full career's
-- experience at any age) and statRolls (the best of that many sets of
-- stats, by market value).
function TheContractorStaff:addCandidateToPool(options)
    if not g_currentMission:getIsServer() then
        return nil
    end
    options = options or {}

    if options.keptForFarmId == nil and options.showId == nil and options.agency == nil and
            self:getOpenPoolCount() >= TheContractorStaff.POOL_MAX_SIZE then
        return nil
    end

    local id = self:takeWorkerId()

    -- 157: age first - the stats follow it.
    local age = options.age or TheContractorStaff.rollAge()
    local experienceAge = options.experienceAge or age
    if options.experienced then
        experienceAge = math.max(experienceAge, TheContractorStaff.EXPERIENCE_FULL_AGE)
    end
    local experience = TheContractorStaff.getExperience(experienceAge)
    local workSpeed, tierCapability, skills, adsSkills, salary
    for _ = 1, math.max(1, options.statRolls or 1) do
        local rolledSpeed = TheContractorStaff.rollWorkSpeed(experience)
        local rolledTiers = TheContractorStaff.rollTierCapability(experience)
        local rolledSkills = TheContractorStaff.rollSkills(experience)
        -- 091: only while ADS takes our staff, where they're worth something.
        local rolledADS = TCADSWorkshop.isActive() and TheContractorWorkshop.rollSkills() or {}
        local rolledSalary = TheContractorStaff.getSalary(rolledSpeed, rolledTiers, rolledSkills, rolledADS)
        if salary == nil or rolledSalary > salary then
            workSpeed, tierCapability, skills, adsSkills, salary = rolledSpeed, rolledTiers, rolledSkills, rolledADS,
                rolledSalary
        end
    end
    if options.payFactor ~= nil then
        salary = math.floor(salary * options.payFactor + 0.5)
    end
    local gender = TCWorkerAppearance.rollGender()
    local name = TheContractorStaff.generateName(gender)
    local growthPotential = TheContractorStaff.rollGrowthPotential(age)
    local birthPeriod = TheContractorStaff.rollBirthPeriod()
    local sicknessPropensity = TheContractorStaff.rollSicknessPropensity()
    local cleanliness = TheContractorStaff.rollCleanliness()

    local candidate = TheContractorWorker.new(id, nil, name, workSpeed, tierCapability, salary, age,
        growthPotential, birthPeriod, sicknessPropensity, skills, cleanliness)
    candidate.gender = gender
    candidate.appearance = TCWorkerAppearance.roll(gender, age)
    candidate.adsSkills = adsSkills
    -- 118: hidden, server-only.
    candidate.temperament = TheContractorMorale.rollTemperament()
    -- 054: some arrive already certified.
    TheContractorTraining.rollCandidateCertifications(candidate)
    -- 171.
    candidate.keptForFarmId = options.keptForFarmId
    candidate.keptUntilDay = options.keptForFarmId ~= nil and options.keptUntilDay or nil
    -- 195.
    candidate.showId = options.showId
    candidate.showSpot = options.showId ~= nil and options.showSpot or nil
    -- 201.
    candidate.agency = options.agency
    self:applyCandidateAdded(candidate)

    if g_server ~= nil then
        g_server:broadcastEvent(TCStaffCandidateAddedEvent.new(candidate))
    end

    TCLog.info("TheContractor: staff pool gained %s %d (%s, age %d, speed %d, potential %d, salary %.0f)",
        candidate.agency ~= nil and "agency candidate" or "candidate", candidate.id, candidate.name, candidate.age,
        candidate.workSpeed, candidate.growthPotential, candidate.salary)

    return candidate
end

-- The actual state flip, run on whichever machine (server, or a client
-- receiving TCStaffCandidateAddedEvent/initial client state) is applying it.
function TheContractorStaff:applyCandidateAdded(candidate)
    self.candidatePool[candidate.id] = candidate

    if candidate.id >= self.nextWorkerId then
        self.nextWorkerId = candidate.id + 1
    end
end

-- 171: how many candidates any farm can hire (not kept for one, nor 195's
-- at the show).
function TheContractorStaff:getOpenPoolCount()
    local count = 0
    for _, candidate in pairs(self.candidatePool) do
        if candidate.keptForFarmId == nil and candidate.showId == nil and candidate.agency == nil then
            count = count + 1
        end
    end
    return count
end

-- Removes a candidate from the pool without hiring them (poached elsewhere/
-- lost interest, per the daily tick) and broadcasts the removal. A no-op if
-- the candidate is already gone (e.g. another farm just hired them).
function TheContractorStaff:removeCandidateFromPool(candidateId)
    if not g_currentMission:getIsServer() then
        return
    end

    if self.candidatePool[candidateId] == nil then
        return
    end

    self:applyCandidateRemoved(candidateId)

    if g_server ~= nil then
        g_server:broadcastEvent(TCStaffCandidateRemovedEvent.new(candidateId))
    end
end

function TheContractorStaff:applyCandidateRemoved(candidateId)
    self.candidatePool[candidateId] = nil
end

-- Server-only daily tick (same shape as Advertising's/Jobs' own daily
-- ticks): rolls departure for every candidate currently in the pool, then
-- maybe adds one new candidate if there's room. Order matters only in that a
-- candidate could depart and be replaced within the same day — that's fine,
-- there's no reason a leaver and a newcomer can't both happen on the same
-- day.
function TheContractorStaff:startDailyTick()
    if not g_currentMission:getIsServer() then
        return
    end

    g_messageCenter:subscribe(MessageType.DAY_CHANGED, self.onDayChanged, self)
    g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, self.onPeriodChanged, self)
end

function TheContractorStaff:stopDailyTick()
    g_messageCenter:unsubscribe(MessageType.DAY_CHANGED, self)
    g_messageCenter:unsubscribe(MessageType.PERIOD_CHANGED, self)
end

-- 174: today's share of the month's pool turnover - the expected number of
-- new candidates and each candidate's chance to leave. Read live, so a
-- change to the save's days per month applies from the next day.
function TheContractorStaff.getDailyPoolOdds(daysPerPeriod)
    daysPerPeriod = math.max(1, daysPerPeriod or 1)
    local arrivals = TheContractorStaff.POOL_ARRIVALS_PER_MONTH / daysPerPeriod
    local leaveChance = 1 - math.exp(-TheContractorStaff.POOL_LEAVE_RATE / daysPerPeriod)
    return arrivals, leaveChance
end

-- 174: the pool's daily turnover (see POOL_ARRIVALS_PER_MONTH). Leavers go
-- first, then arrivals: the whole part of today's expected arrivals always
-- come, the fraction is a roll. addCandidateToPool stops at POOL_MAX_SIZE.
function TheContractorStaff:updateCandidatePool(daysPerPeriod)
    local arrivals, leaveChance = TheContractorStaff.getDailyPoolOdds(daysPerPeriod)

    -- 171: a candidate kept for a farm stays until their day, then goes.
    -- 195: one at the show stays till it's over (the show sends them off
    -- itself; this is for any it missed).
    local departingIds = {}
    for id, candidate in pairs(self.candidatePool) do
        if candidate.agency ~= nil then
            -- 201: the agency's own turnover (TheContractorAgency:updatePool).
        elseif candidate.showId ~= nil then
            if TheContractorStaff.isShowOver(candidate.showId) then
                table.insert(departingIds, id)
            end
        elseif candidate.keptForFarmId ~= nil then
            if g_currentMission.environment.currentMonotonicDay >= (candidate.keptUntilDay or 0) then
                table.insert(departingIds, id)
            end
        elseif math.random() < leaveChance then
            table.insert(departingIds, id)
        end
    end
    for _, id in ipairs(departingIds) do
        self:removeCandidateFromPool(id)
    end

    local count = math.floor(arrivals)
    if math.random() < arrivals - count then
        count = count + 1
    end
    for _ = 1, count do
        if self:addCandidateToPool() == nil then
            break
        end
    end
end

-- 195: whether a show's over for its candidates: not the show on now, or
-- its day gone.
function TheContractorStaff.isShowOver(showId)
    local tc = g_currentMission.TheContractor
    local event = tc ~= nil and tc.Show ~= nil and tc.Show:getEvent() or nil
    return event == nil or event.id ~= showId or g_currentMission.environment.currentMonotonicDay > event.day
end

function TheContractorStaff:onDayChanged()
    self:updateCandidatePool(g_currentMission.environment.daysPerPeriod)

    -- 201: the agency's people come and go, and temps whose booking's over
    -- join or leave, before anything else looks at the roster.
    local agency = g_currentMission.TheContractor.Agency
    if agency ~= nil then
        agency:updatePool(g_currentMission.environment.daysPerPeriod)
        agency:onDayChanged()
    end

    self:updateSickness()

    -- 040: holidays start, end and get booked after sickness, so a worker
    -- who's just recovered can go straight onto a holiday.
    g_currentMission.TheContractor.Holidays:onDayChanged()

    -- 054: training last, so anyone off sick or on holiday today is
    -- already marked as such, and misses their training day.
    g_currentMission.TheContractor.Training:onDayChanged()
    -- 090: office staff's courses.
    g_currentMission.TheContractor.Office:onDayChanged()

    -- 056: then today counts toward the month's workload, with every
    -- status settled.
    g_currentMission.TheContractor.Morale:onDayChanged()
end

-- Sickness (031, server-only, from the daily tick): sick workers count down
-- a day and come back idle when it runs out, then every other hired worker
-- rolls to fall sick (see the SICK_* tunables). Idle ones go off sick
-- straight away; busy ones get pendingSickDays, applied in setWorkerStatus
-- when they're next set idle. toRoll is gathered before anyone recovers, so
-- someone who only just got better doesn't roll the same day, and anyone
-- with sickness already pending doesn't roll again. Neither does anyone on
-- holiday (040), or at the show for the day (170). 201: temps never fall
-- sick.
function TheContractorStaff:updateSickness()
    local sickStatus = TheContractorWorker.STATUS.SICK

    for farmId, farmWorkers in pairs(self.workersByFarm) do
        local toRecover, toRoll = {}, {}
        for workerId, worker in pairs(farmWorkers) do
            if worker.status == sickStatus then
                worker.sickDaysRemaining = worker.sickDaysRemaining - 1
                if worker.sickDaysRemaining <= 0 then
                    table.insert(toRecover, workerId)
                end
            elseif worker.pendingSickDays == 0 and worker.status ~= TheContractorWorker.STATUS.HOLIDAY and
                    worker.status ~= TheContractorWorker.STATUS.SHOW and not TheContractorStaff.isTemp(worker) then
                table.insert(toRoll, worker)
            end
        end

        for _, workerId in ipairs(toRecover) do
            self:setWorkerStatus(farmId, workerId, TheContractorWorker.STATUS.IDLE)
        end

        local chance = TheContractorStaff.SICK_MAX_DAILY_CHANCE *
            g_currentMission.TheContractor.HealthSafety:getSicknessMultiplier(farmId)
        for _, worker in ipairs(toRoll) do
            if math.random() < chance * worker.sicknessPropensity then
                self:makeWorkerSick(farmId, worker)
            end
        end
    end
end

-- A worker falls sick (server-only): off sick now if idle, else once
-- they're back. Also used by tcDebug sick, whose forceInspection makes 055's
-- inspection certain if the farm has no H&S programme, and by 104's
-- workplace injuries, whose days are set by the injury rather than rolled
-- and whose isInjury changes the notification ("hurt at work", not "called
-- in sick"). 201: never a temp.
function TheContractorStaff:makeWorkerSick(farmId, worker, forceInspection, days, isInjury)
    if TheContractorStaff.isTemp(worker) then
        return
    end
    days = days or
        TheContractorStaff.rollSickDays(g_currentMission.TheContractor.HealthSafety:getExtraDayChance(farmId))
    worker.isInjured = isInjury == true

    if worker:isIdle() then
        TCLog.info("TheContractor: farm %d worker %d (%s) off sick for %d day(s)", farmId, worker.id,
            worker.name, days)
        worker.sickDaysRemaining = days
        self:setWorkerStatus(farmId, worker.id, TheContractorWorker.STATUS.SICK)
    else
        TCLog.info("TheContractor: farm %d worker %d (%s) fell ill on a job, off sick for %d day(s) once back",
            farmId, worker.id, worker.name, days)
        worker.pendingSickDays = days
    end

    g_currentMission.TheContractor.HealthSafety:onWorkerFellSick(farmId, worker, forceInspection)
end

-- 1 day, plus extraDayChance (SICK_EXTRA_DAY_CHANCE, lower with 055's H&S
-- programme) of each further day up to SICK_MAX_DAYS.
function TheContractorStaff.rollSickDays(extraDayChance)
    extraDayChance = extraDayChance or TheContractorStaff.SICK_EXTRA_DAY_CHANCE
    local days = 1
    while days < TheContractorStaff.SICK_MAX_DAYS and math.random() < extraDayChance do
        days = days + 1
    end
    return days
end

-- Leavers go first, so nobody is paid for a period they've already
-- retired (or quit) at the start of.
function TheContractorStaff:onPeriodChanged()
    self:retireDueWorkers()
    self:paySalaries()
    self:ageWorkers()
    -- 056: morale drifts, the unhappy may quit, and in August everyone asks
    -- about a harvest bonus. After the birthday roll, so a worker who's
    -- just decided to retire doesn't quit as well.
    g_currentMission.TheContractor.Morale:onPeriodChanged()
    -- 058: anniversary pay reviews, after the drift (which ran on last
    -- month's pay) and the quit rolls, so nobody leaving asks.
    g_currentMission.TheContractor.PayReviews:onPeriodChanged()
    -- 211: strikes a year old lapse.
    g_currentMission.TheContractor.Strikes:onPeriodChanged()
    -- 054: ready workers may ask for training.
    g_currentMission.TheContractor.Training:onPeriodChanged()
end

-- Salaries (036, server-only, from the period tick): one charge per farm for
-- its whole roster and office staff (057, 090), plus the workplace
-- pension on top (051). Charged even if the farm can't afford it - it just
-- goes negative, like any vanilla expense. Money syncs through vanilla, so
-- no event of our own.
function TheContractorStaff:paySalaries()
    local farmIds = {}
    for farmId in pairs(self.workersByFarm) do
        farmIds[farmId] = true
    end
    for _, farmId in ipairs(g_currentMission.TheContractor.Office:getFarmIds()) do
        farmIds[farmId] = true
    end

    for farmId in pairs(farmIds) do
        local salary = self:getPayroll(farmId)
        -- 097: and last month's overtime.
        local overtime = g_currentMission.TheContractor.WorkingHours:takeOvertime(farmId)
        local pension = self:getWageBill(farmId) - salary
        local total = salary + pension + overtime
        if total > 0 and g_farmManager:getFarmById(farmId) ~= nil then
            g_currentMission:addMoney(-total, farmId, MoneyType.TC_WAGES, true, true)
            g_currentMission.TheContractor.Finances:recordWages(farmId, total)
            TCLog.info("TheContractor: farm %d paid %.0f in staff salaries, %.0f in overtime and %.0f in pension contributions",
                farmId, salary, overtime, pension)
        end
    end
end

-- Birthdays (030 follow-up): everyone whose birthPeriod is the period just
-- starting - pool candidates and hired workers alike - turns a year older.
-- growthPotential is left alone; it's rolled from age once, at creation.
-- One broadcast for the whole batch. Hired workers then roll to retire
-- (039), more likely when their morale is low (056).
function TheContractorStaff:ageWorkers()
    local period = g_currentMission.environment.currentPeriod
    local aged = {}
    local hiredBirthdays = {}

    local function ageIfBirthday(worker)
        if worker.birthPeriod == period then
            worker.age = worker.age + 1
            table.insert(aged, { id = worker.id, age = worker.age })
            return true
        end
        return false
    end

    for _, candidate in pairs(self.candidatePool) do
        ageIfBirthday(candidate)
    end
    for _, farmWorkers in pairs(self.workersByFarm) do
        for _, worker in pairs(farmWorkers) do
            if ageIfBirthday(worker) then
                table.insert(hiredBirthdays, worker)
            end
        end
    end

    if #aged == 0 then
        return
    end

    TCLog.info("TheContractor: %d staff/candidates had a birthday in period %d", #aged, period)

    if g_server ~= nil then
        g_server:broadcastEvent(TCWorkersAgedEvent.new(aged))
    end

    for _, worker in ipairs(hiredBirthdays) do
        local chance = TheContractorStaff.getRetirementChance(worker.age) *
            TheContractorMorale.getRetirementMultiplier(worker)
        -- 201: a temp just goes back to the agency.
        if not worker:isLeaving() and not TheContractorStaff.isTemp(worker) and math.random() < chance then
            self:announceLeaving(worker.farmId, worker.id, TheContractorStaff.RETIREMENT_NOTICE_MONTHS, false)
        end
    end
end

-- Retirement (039, server-authoritative) ----------------------------------

-- The birthday roll's chance at `age` - see the RETIREMENT_* tunables.
function TheContractorStaff.getRetirementChance(age)
    local minAge, certainAge = TheContractorStaff.RETIREMENT_MIN_AGE, TheContractorStaff.RETIREMENT_CERTAIN_AGE
    if age < minAge then
        return 0
    end

    local t = math.min(1, (age - minAge) / (certainAge - minAge))
    local minChance = TheContractorStaff.RETIREMENT_MIN_CHANCE
    return minChance + (1 - minChance) * t ^ TheContractorStaff.RETIREMENT_CURVE_EXPONENT
end

-- The worker hands in their notice: they leave at the start of the period
-- noticeMonths from now (0 = due now, for the tcWorker retire/quit console
-- commands) - retiring, or quitting (056) if isQuitting. The farm gets a
-- notification and an Overview notice (038), which stays up until they
-- actually leave.
function TheContractorStaff:announceLeaving(farmId, workerId, noticeMonths, isQuitting)
    if not g_currentMission:getIsServer() then
        return
    end

    local worker = self:getWorker(farmId, workerId)
    -- 201: a temp has no notice to hand in; their booking ends.
    if worker == nil or worker:isLeaving() or TheContractorStaff.isTemp(worker) then
        return
    end

    local leavesAtPeriod = TCCalendar.getPeriodIndex() + noticeMonths
    self:applyLeavingAnnounced(farmId, workerId, leavesAtPeriod, isQuitting)

    worker.leavingNoticeId = g_currentMission.TheContractor.Notices:publish(farmId,
        string.format(g_i18n:getText(isQuitting and "tc_morale_quitNotice" or "tc_retirement_notice"), worker.name,
            TCCalendar.formatPeriodIndex(leavesAtPeriod)))

    TCLog.info("TheContractor: farm %d worker %d (%s, age %d, morale %.1f) %s at period %d", farmId, workerId,
        worker.name, worker.age, worker.morale, isQuitting and "quits" or "retires", leavesAtPeriod)

    -- The host's own notification - the broadcast below doesn't loop back
    -- to it (see src/events/README.md).
    TCWorkerRetirementAnnouncedEvent.showNotification(worker)

    if g_server ~= nil then
        g_server:broadcastEvent(TCWorkerRetirementAnnouncedEvent.new(farmId, workerId, leavesAtPeriod, isQuitting))
    end

    -- Already due (noticeMonths 0) and free to go.
    if TheContractorStaff.canLeaveNow(worker) then
        self:retireDueWorkers()
    end
end

function TheContractorStaff:applyLeavingAnnounced(farmId, workerId, leavesAtPeriod, isQuitting)
    local worker = self:getWorker(farmId, workerId)
    if worker ~= nil then
        worker.leavesAtPeriod = leavesAtPeriod
        worker.isQuitting = isQuitting
    end
end

-- Idle, off sick, on holiday (040) or training (054) - not out on a job or
-- driving.
function TheContractorStaff.canLeaveNow(worker)
    local status = worker.status
    return status == TheContractorWorker.STATUS.IDLE or status == TheContractorWorker.STATUS.SICK or
        status == TheContractorWorker.STATUS.HOLIDAY or status == TheContractorWorker.STATUS.TRAINING
end

-- From the period tick: everyone past their date who's idle, off sick or on
-- holiday leaves now. Anyone out on a job or driving goes once they're set
-- idle (setWorkerStatus).
function TheContractorStaff:retireDueWorkers()
    local due = {}
    for farmId, farmWorkers in pairs(self.workersByFarm) do
        for workerId, worker in pairs(farmWorkers) do
            if worker:isLeaveDue() and TheContractorStaff.canLeaveNow(worker) then
                table.insert(due, { farmId = farmId, workerId = workerId })
            end
        end
    end

    for _, entry in ipairs(due) do
        self:retireWorker(entry.farmId, entry.workerId)
    end
end

-- Leaves the roster like a released worker, and takes their notice down.
-- Also how a worker who's quit (056) goes: no notice or redundancy pay, and
-- no knock to anyone else's morale.
function TheContractorStaff:retireWorker(farmId, workerId)
    if not g_currentMission:getIsServer() then
        return
    end

    local worker = self:getWorker(farmId, workerId)
    if worker == nil then
        return
    end

    g_currentMission.TheContractor.Notices:remove(worker.leavingNoticeId)
    -- 097: any overtime they've done this month.
    g_currentMission.TheContractor.WorkingHours:payLeaver(farmId, worker)

    TCLog.info("TheContractor: farm %d worker %d (%s) %s at %d", farmId, workerId, worker.name,
        worker.isQuitting and "quit" or "retired", worker.age)

    -- The host's own notification, while the worker's still on the roster.
    TCWorkerRetiredEvent.showNotification(worker)
    self:applyWorkerReleased(farmId, workerId)

    if g_server ~= nil then
        g_server:broadcastEvent(TCWorkerRetiredEvent.new(farmId, workerId))
    end

    self:onWorkerGone(farmId, workerId)
end

-- Server, once a worker's off the roster (released, retired or quit, or
-- 201's temp back to the agency): everything about them elsewhere goes.
function TheContractorStaff:onWorkerGone(farmId, workerId)
    local tc = g_currentMission.TheContractor
    -- 040: any holiday they'd booked comes off the Overview.
    tc.Holidays:refreshNotices(farmId)
    -- 089: and any holiday request leaves the inbox.
    tc.Holidays:removeMessagesFor(farmId, workerId)
    -- 054: and any training message about them leaves the inbox.
    tc.Training:removeMessagesFor(farmId, workerId)
    -- 058: and any pay review.
    tc.PayReviews:removeMessagesFor(farmId, workerId)
    -- 211: and any strike question.
    tc.Strikes:removeMessagesFor(farmId, workerId)
    -- 083: and any rival's offer.
    tc.Poaching:onWorkerGone(farmId, workerId)
    -- 170: and any entry in the show's ploughing match.
    if tc.ShowWorker ~= nil then
        tc.ShowWorker:onWorkerGone(farmId, workerId)
    end
    -- 216: and off any job they were observing on.
    if TheContractorObservers ~= nil then
        TheContractorObservers.onWorkerGone(farmId, workerId)
    end
end

-- Worker ids are unique across the pool and every roster (one shared
-- nextWorkerId), so an id alone finds them wherever they are.
function TheContractorStaff:findWorkerById(workerId)
    local candidate = self.candidatePool[workerId]
    if candidate ~= nil then
        return candidate
    end
    for _, farmWorkers in pairs(self.workersByFarm) do
        if farmWorkers[workerId] ~= nil then
            return farmWorkers[workerId]
        end
    end
    return nil
end

-- Run on clients receiving TCWorkersAgedEvent (the server already applied
-- it in onPeriodChanged).
function TheContractorStaff:applyWorkerAged(workerId, age)
    local worker = self:findWorkerById(workerId)
    if worker ~= nil then
        worker.age = age
    end
end

-- Called once from TheContractor:loadMap, after persisted state has been
-- loaded — covers both a brand new save (empty pool, .new()'s default) and
-- an existing save from before the candidate pool existed (also an empty
-- pool, since loadFromXMLFile finds no <pool> entries to populate it with).
-- Tops the pool up to INITIAL_POOL_SIZE rather than leaving it to the daily
-- tick to slowly fill in on its own.
function TheContractorStaff:ensureInitialPool()
    if not g_currentMission:getIsServer() then
        return
    end

    -- 171: candidates kept for a farm don't count.
    local poolCount = self:getOpenPoolCount()

    while poolCount < TheContractorStaff.INITIAL_POOL_SIZE do
        if self:addCandidateToPool() == nil then
            break
        end
        poolCount = poolCount + 1
    end
end

-- Hiring (server-authoritative) -------------------------------------------

-- Hiring pays the first period's salary up front (036), so that's what has
-- to be affordable.
function TheContractorStaff:canAffordHire(farmId, salary)
    local farm = g_farmManager:getFarmById(farmId)
    if farm == nil then
        return false
    end

    return farm:getBalance() >= salary
end

-- Hires a candidate currently in the pool for farmId: checks the candidate
-- is still there (the MP race — first request the server processes wins,
-- see file header) and the farm can afford their first period's salary
-- (036), charges it, moves
-- them out of the pool and into the farm's roster, then broadcasts the
-- result. Only the server may hire — see TCHireWorkerEvent for the client-
-- request side. Returns the hired TheContractorWorker, or nil if the
-- candidate was already gone or the farm couldn't afford them.
-- 195: atShow (optional) { starterPay } hires one of the show's candidates
-- (talked to there, and only that way), on a starter wage that share of
-- their market value: 058's pay reviews keep that discount until loyalty's
-- is bigger (PayReviews.getLoyaltyFactor).
function TheContractorStaff:hireWorker(farmId, candidateId, atShow)
    if not g_currentMission:getIsServer() then
        return nil
    end

    local candidate = self.candidatePool[candidateId]
    if candidate == nil then
        return nil
    end
    if atShow then
        if candidate.showId == nil then
            return nil
        end
    elseif not TheContractorStaff.isCandidateFor(candidate, farmId) then
        return nil
    end

    local firstPay = TheContractorStaff.scalePay(candidate.salary)
    if not self:canAffordHire(farmId, firstPay) then
        return nil
    end

    g_currentMission:addMoney(-firstPay, farmId, MoneyType.TC_WAGES, true, true)
    g_currentMission.TheContractor.Finances:recordWages(farmId, firstPay)

    candidate.farmId = farmId
    -- 171: hired, they're nobody's candidate.
    candidate.keptForFarmId = nil
    candidate.keptUntilDay = nil
    self:startEmployment(candidate)
    -- 195: the show's starter wage (server-only, saved with their pay).
    candidate.starterPay = atShow ~= nil and atShow.starterPay or nil
    candidate.showId = nil
    candidate.showSpot = nil
    self:applyWorkerHired(candidate)

    if g_server ~= nil then
        g_server:broadcastEvent(TCWorkerHiredEvent.new(candidate))
    end

    -- 051: employing anyone needs employer's liability insurance.
    g_currentMission.TheContractor.Overheads:ensureRequired(farmId)

    return candidate
end

-- Server: what starting with the farm sets up, before it's broadcast (a
-- hire, or 201's temp joining the staff at the end of their booking).
function TheContractorStaff:startEmployment(worker)
    -- 040: before the broadcast, so the allowance goes out with them.
    TheContractorHolidays.grantInitialAllowance(worker)
    -- 056: likewise their starting morale and hire date.
    worker.morale = TheContractorWorker.MORALE_START
    worker.hiredPeriod = TCCalendar.getPeriodIndex()
    worker.busyDays = 0
    worker.idleDays = 0
    -- 058: paid what they asked for, and happy with it.
    worker.expectedSalary = worker.salary
    worker.lastReviewPeriod = nil
end

-- The actual state flip (pool -> roster), run on whichever machine (server,
-- or a client receiving TCWorkerHiredEvent) is applying the hire.
function TheContractorStaff:applyWorkerHired(worker)
    self.candidatePool[worker.id] = nil
    self:registerWorker(worker)
end

-- Registers an already-constructed, already-hired worker (farmId set) —
-- used by applyWorkerHired and by initial-client-state replay.
function TheContractorStaff:registerWorker(worker)
    self.workersByFarm[worker.farmId] = self.workersByFarm[worker.farmId] or {}
    self.workersByFarm[worker.farmId][worker.id] = worker

    if worker.id >= self.nextWorkerId then
        self.nextWorkerId = worker.id + 1
    end

    TCLog.info("TheContractor: farm %d hired worker %d (%s, speed %d, salary %.0f)", worker.farmId, worker.id,
        worker.name, worker.workSpeed, worker.salary)
end

-- Releasing (server-authoritative) ----------------------------------------

-- Letting someone go (056) costs UK statutory pay, at 1x UK like the
-- salaries:
-- - Notice pay, paid in lieu as a lump sum: a week's pay per full year of
--   service, NOTICE_MIN_WEEKS-NOTICE_MAX_WEEKS.
-- - Redundancy pay from REDUNDANCY_MIN_YEARS of service: for each full year
--   (the most recent REDUNDANCY_MAX_YEARS), half a week's pay for a year
--   worked under REDUNDANCY_YOUNG_AGE, one week up to REDUNDANCY_OLDER_AGE,
--   one and a half from then on. A week's pay is capped at
--   REDUNDANCY_WEEKLY_PAY_CAP (the statutory cap, 2025) for this part only.
-- A worker who's already leaving (retiring or quitting) is paid only for
-- the notice they have left, and no redundancy.
TheContractorStaff.WEEKS_PER_YEAR = 52
TheContractorStaff.NOTICE_MIN_WEEKS = 1
TheContractorStaff.NOTICE_MAX_WEEKS = 12
TheContractorStaff.REDUNDANCY_MIN_YEARS = 2
TheContractorStaff.REDUNDANCY_MAX_YEARS = 20
TheContractorStaff.REDUNDANCY_YOUNG_AGE = 22
TheContractorStaff.REDUNDANCY_OLDER_AGE = 41
TheContractorStaff.REDUNDANCY_WEEKLY_PAY_CAP = 719

-- Full years since they were hired (0 until an old save's worker gets a
-- hire date - see TheContractorMorale:onDayChanged).
function TheContractorStaff.getYearsOfService(worker)
    if worker.hiredPeriod == nil then
        return 0
    end
    return math.max(0, math.floor((TCCalendar.getPeriodIndex() - worker.hiredPeriod) / Environment.PERIODS_IN_YEAR))
end

-- From this month's pay (scalePay), unrounded.
function TheContractorStaff.getWeeklyPay(worker)
    return worker.salary * TheContractorStaff.getPayFactor() * TCEconomyScale.getFactor() *
        Environment.PERIODS_IN_YEAR / TheContractorStaff.WEEKS_PER_YEAR
end

-- 056: weeks of notice for the player, "4" or "4.3".
function TheContractorStaff.formatWeeks(weeks)
    if math.abs(weeks - math.floor(weeks + 0.5)) < 0.05 then
        return string.format("%d", math.floor(weeks + 0.5))
    end
    return string.format("%.1f", weeks)
end

-- Years of service for the player, singular or plural (0: "less than a
-- year"), for the release texts' "after ..." slot. getServiceKey picks the
-- text.
function TheContractorStaff.getServiceKey(years)
    if years < 1 then
        return "tc_staff_serviceUnderYear"
    elseif years == 1 then
        return "tc_staff_serviceYear"
    end
    return "tc_staff_serviceYears"
end

function TheContractorStaff.formatService(years)
    return string.format(g_i18n:getText(TheContractorStaff.getServiceKey(years)), years)
end

-- Weeks of notice for the player, singular or plural: "1 week's notice",
-- "4.3 weeks' notice". getNoticeKey picks the text.
function TheContractorStaff.getNoticeKey(weeks)
    return TheContractorStaff.formatWeeks(weeks) == "1" and "tc_staff_noticeWeek" or "tc_staff_noticeWeeks"
end

function TheContractorStaff.formatNotice(weeks)
    return string.format(g_i18n:getText(TheContractorStaff.getNoticeKey(weeks)), TheContractorStaff.formatWeeks(weeks))
end

-- What releasing the worker today costs. Every machine works it out the
-- same way, so the confirm dialog shows what the server will charge.
-- Returns { years, noticeWeeks, noticePay, redundancyWeeks, redundancyPay,
-- total, dismissed }, pay in whole money. 211: a worker on their last
-- strike (TheContractorStrikes.isDismissable) is dismissed for nothing.
function TheContractorStaff.getReleaseCost(worker)
    local years = TheContractorStaff.getYearsOfService(worker)
    if TheContractorStrikes.isDismissable(worker) then
        return { years = years, noticeWeeks = 0, noticePay = 0, redundancyWeeks = 0, redundancyPay = 0, total = 0,
            dismissed = true }
    end
    local weeklyPay = TheContractorStaff.getWeeklyPay(worker)
    local noticeWeeks = math.max(TheContractorStaff.NOTICE_MIN_WEEKS, math.min(TheContractorStaff.NOTICE_MAX_WEEKS,
        years))
    local redundancyWeeks = 0

    if worker:isLeaving() then
        local monthsLeft = math.max(0, worker.leavesAtPeriod - TCCalendar.getPeriodIndex())
        noticeWeeks = math.min(noticeWeeks,
            monthsLeft * TheContractorStaff.WEEKS_PER_YEAR / Environment.PERIODS_IN_YEAR)
    elseif years >= TheContractorStaff.REDUNDANCY_MIN_YEARS then
        for i = 1, math.min(years, TheContractorStaff.REDUNDANCY_MAX_YEARS) do
            local ageThatYear = worker.age - i
            if ageThatYear < TheContractorStaff.REDUNDANCY_YOUNG_AGE then
                redundancyWeeks = redundancyWeeks + 0.5
            elseif ageThatYear < TheContractorStaff.REDUNDANCY_OLDER_AGE then
                redundancyWeeks = redundancyWeeks + 1
            else
                redundancyWeeks = redundancyWeeks + 1.5
            end
        end
    end

    local noticePay = math.floor(noticeWeeks * weeklyPay + 0.5)
    local redundancyPay = math.floor(redundancyWeeks *
        math.min(weeklyPay, TheContractorStaff.REDUNDANCY_WEEKLY_PAY_CAP) + 0.5)
    return {
        years = years,
        noticeWeeks = noticeWeeks,
        noticePay = noticePay,
        redundancyWeeks = redundancyWeeks,
        redundancyPay = redundancyPay,
        total = noticePay + redundancyPay,
    }
end

-- Fires a hired worker from farmId's roster (017's Staff UI roster
-- management action) — no move back into the candidate pool (a released
-- worker is just gone, not recycled). 056: charges notice and redundancy
-- pay (getReleaseCost) under TC_WAGES, even into the red, since it's owed,
-- and everyone left on the roster takes a morale knock. Returns true if a
-- worker was actually removed. Unlike hiring there's no race to arbitrate:
-- only the owning farm can ever reference a workerId that's in its own
-- roster, so no re-check-then-act window exists for another farm to
-- interfere with.
function TheContractorStaff:releaseWorker(farmId, workerId)
    if not g_currentMission:getIsServer() then
        return false
    end

    local farmWorkers = self.workersByFarm[farmId]
    if farmWorkers == nil or farmWorkers[workerId] == nil then
        return false
    end

    local worker = farmWorkers[workerId]

    -- 037: their vehicle has to stop first (see TheContractorDrivers).
    if worker.status == TheContractorWorker.STATUS.DRIVING then
        return false
    end
    -- 201: a temp's booking runs its length.
    if TheContractorStaff.isTemp(worker) then
        return false
    end

    -- 056: what they're owed.
    local cost = TheContractorStaff.getReleaseCost(worker)
    if cost.total > 0 then
        g_currentMission:addMoney(-cost.total, farmId, MoneyType.TC_WAGES, true, true)
        g_currentMission.TheContractor.Finances:recordWages(farmId, cost.total)
    end

    -- 039: their retirement (or 056 quitting) notice goes with them.
    g_currentMission.TheContractor.Notices:remove(worker.leavingNoticeId)
    -- 097: any overtime they've done this month.
    g_currentMission.TheContractor.WorkingHours:payLeaver(farmId, worker)

    self:applyWorkerReleased(farmId, workerId)

    if g_server ~= nil then
        g_server:broadcastEvent(TCWorkerReleasedEvent.new(farmId, workerId))
    end

    self:onWorkerGone(farmId, workerId)

    TCLog.info("TheContractor: farm %d released worker %d (%s) after %d year(s): %.1f weeks' notice pay (%.0f), %.1f weeks' redundancy pay (%.0f)",
        farmId, workerId, worker.name, cost.years, cost.noticeWeeks, cost.noticePay, cost.redundancyWeeks,
        cost.redundancyPay)

    -- 056: the rest of the staff don't like seeing it, unless it was a
    -- third strike (211).
    if not cost.dismissed then
        g_currentMission.TheContractor.Morale:onColleagueReleased(farmId)
    end

    return true
end

-- The actual state flip, run on whichever machine (server, or a client
-- receiving TCWorkerReleasedEvent) is applying it.
function TheContractorStaff:applyWorkerReleased(farmId, workerId)
    local farmWorkers = self.workersByFarm[farmId]
    if farmWorkers == nil then
        return
    end

    farmWorkers[workerId] = nil
end

-- Worker status (server-authoritative) -------------------------------------

-- Flips a hired worker's status (idle/assigned/cooldown/sick/driving/holiday/training) and broadcasts it —
-- first driven by allocation (018, idle -> assigned on a successful
-- allocateJob), later tickets (022/023) will flip it back on
-- completion/cooldown. Broadcasts just the changed field
-- (TCWorkerStatusChangedEvent) rather than a full worker snapshot, since
-- status is the only thing this ever moves on its own.
function TheContractorStaff:setWorkerStatus(farmId, workerId, status)
    if not g_currentMission:getIsServer() then
        return
    end

    -- 039: someone whose retirement date came while they were out on a job
    -- (or driving) leaves the moment they're back, rather than going idle.
    local worker = self:getWorker(farmId, workerId)
    if worker ~= nil and status == TheContractorWorker.STATUS.IDLE and worker:isLeaveDue() then
        self:retireWorker(farmId, workerId)
        return
    end
    -- 201: a temp back after their booking's over goes back to the agency
    -- (or, agreed to stay on, joins the staff and carries on).
    local agency = g_currentMission.TheContractor.Agency
    if worker ~= nil and status == TheContractorWorker.STATUS.IDLE and agency ~= nil and
            TheContractorStaff.isTemp(worker) and agency:onBackIdle(worker) then
        return
    end

    -- 040: someone back from a job (or driving) during their booked holiday
    -- goes straight on it, for whatever's left. The holiday takes over from
    -- any sickness they picked up on the job.
    if worker ~= nil and status == TheContractorWorker.STATUS.IDLE and
            worker:isHolidayOn(g_currentMission.environment.currentMonotonicDay) then
        TCLog.info("TheContractor: farm %d worker %d (%s) back during their holiday, now on holiday", farmId,
            workerId, worker.name)
        worker.pendingSickDays = 0
        status = TheContractorWorker.STATUS.HOLIDAY
    end

    -- 031: someone who fell ill while out on a job goes off sick, not idle,
    -- when they get back.
    if worker ~= nil and status == TheContractorWorker.STATUS.IDLE and worker.pendingSickDays > 0 then
        TCLog.info("TheContractor: farm %d worker %d (%s) back from their job, now off sick for %d day(s)", farmId,
            workerId, worker.name, worker.pendingSickDays)
        worker.sickDaysRemaining = worker.pendingSickDays
        worker.pendingSickDays = 0
        status = TheContractorWorker.STATUS.SICK
    end

    -- 170: someone back from a job on the day they're entered in the show's
    -- ploughing match goes straight there. Sickness comes first.
    local showWorker = g_currentMission.TheContractor.ShowWorker
    if worker ~= nil and status == TheContractorWorker.STATUS.IDLE and showWorker ~= nil and
            showWorker:isDueToday(worker) then
        TCLog.info("TheContractor: farm %d worker %d (%s) back on the show's day, now at the show", farmId, workerId,
            worker.name)
        status = TheContractorWorker.STATUS.SHOW
    end

    -- 054: someone back on a day they're due in for training goes straight
    -- there. Sickness comes first: they miss the day, and it slides.
    if worker ~= nil and status == TheContractorWorker.STATUS.IDLE and TheContractorTraining.isDueToday(worker) then
        TCLog.info("TheContractor: farm %d worker %d (%s) back on a training day, now training", farmId, workerId,
            worker.name)
        status = TheContractorWorker.STATUS.TRAINING
    end

    -- 172: someone back from a job on the day their farm's given the staff
    -- off for the show goes there. Training comes first.
    local dayOff = g_currentMission.TheContractor.ShowDayOff
    if worker ~= nil and status == TheContractorWorker.STATUS.IDLE and dayOff ~= nil and dayOff:isDueToday(worker) then
        TCLog.info("TheContractor: farm %d worker %d (%s) back on the show's day off, now at the show", farmId,
            workerId, worker.name)
        status = TheContractorWorker.STATUS.SHOW
    end

    local oldStatus = self:applyWorkerStatusChanged(farmId, workerId, status)

    -- The host's own notification - the broadcast below doesn't loop back
    -- to it (see src/events/README.md).
    -- Going off sick: how long for, and whether it's an injury (104), for
    -- the notification. Clients don't hold either.
    local sickDays, isInjury = 0, false
    if worker ~= nil and status == TheContractorWorker.STATUS.SICK then
        sickDays, isInjury = worker.sickDaysRemaining, worker.isInjured
    end
    TCWorkerStatusChangedEvent.showNotification(self:getWorker(farmId, workerId), oldStatus, status, sickDays,
        isInjury)

    if g_server ~= nil then
        g_server:broadcastEvent(TCWorkerStatusChangedEvent.new(farmId, workerId, status, sickDays, isInjury))
    end
end

-- The actual field flip, run on whichever machine (server, or a client
-- receiving TCWorkerStatusChangedEvent) is applying it. Returns the status
-- the worker had before (nil if there's no such worker).
function TheContractorStaff:applyWorkerStatusChanged(farmId, workerId, status)
    local worker = self:getWorker(farmId, workerId)
    if worker == nil then
        return nil
    end

    local oldStatus = worker.status
    worker.status = status
    return oldStatus
end

-- Growth (030, server-authoritative) ----------------------------------------

-- Called from TheContractorJobs:completeJob once the job's qualityScore is
-- set. Each hired worker on the job (operator, and hauler on a haulage job,
-- 035) gets one growth roll against their ratings for it (044: the tractor
-- tier they drove and the operation skill the job used). A player-driven
-- job has no crew to grow. 216: the observers first, while the
-- operator's ratings are still the ones they worked the job on.
function TheContractorStaff:applyGrowthFromJob(job)
    if not g_currentMission:getIsServer() then
        return
    end

    for _, observerId in ipairs(job:getObserverIds()) do
        self:applyObserverGrowth(job, observerId)
    end
    if job.assignedWorkerId ~= nil then
        self:rollWorkerGrowth(job, job.assignedWorkerId, job.assignedEquipmentIds, false)
    end
    if job.haulerWorkerId ~= nil then
        self:rollWorkerGrowth(job, job.haulerWorkerId, job.haulageEquipmentIds, true)
    end
end

function TheContractorStaff:rollWorkerGrowth(job, workerId, equipmentIds, isHauler)
    local worker = self:getWorker(job.farmId, workerId)
    if worker == nil then
        return
    end

    local ratings = g_currentMission.TheContractor.Allocation:getWorkerJobRatings(worker, job, equipmentIds,
        isHauler)
    local rating = TheContractorAllocation.getWeakestRating(ratings)

    -- 203: work on the farm's own field has no skill asked for and no
    -- quality score, so it grows a worker at the base rate.
    local isOwnField = job.ownField == true
    local stretch = 1
    if rating ~= nil and not isOwnField then
        if rating <= job.requiredSkillLevel then
            stretch = TheContractorStaff.GROWTH_STRETCH_MULTIPLIER
        elseif rating > job.requiredSkillLevel + TheContractorStaff.GROWTH_EASY_MARGIN then
            stretch = TheContractorStaff.GROWTH_EASY_MULTIPLIER
        end
    end

    local quality = isOwnField and 1 or TheContractorStaff.getGrowthQualityMultiplier(job.qualityScore)
    -- 056: happy staff learn a little faster.
    local morale = TheContractorMorale.getGrowthMultiplier(worker)
    self:growWorker(job.farmId, workerId, ratings.tractorTier, ratings.operationSkill,
        TheContractorStaff.GROWTH_BASE_CHANCE * stretch * quality * morale, job.id)
end

-- 216: an observer learns OBSERVER_SHARE of the step they'd get as crew at
-- the base rate (the job's quality and their own morale, but no stretch:
-- they weren't the one doing it), on the stats the operator was rated on
-- for the job (044: its operation skill and tractor size, never work speed,
-- which isn't learnt by watching). Only where the operator's better: a stat
-- moves only while its next point stays at or under the operator's rating
-- less OBSERVER_CEILING_GAP. Each point of gap past the first adds
-- OBSERVER_GAP_BONUS, up to OBSERVER_GAP_BONUS_MAX. Then the level curve
-- (getGrowthChance) and potential as any growth (215).
TheContractorStaff.OBSERVER_SHARE = 0.35
TheContractorStaff.OBSERVER_CEILING_GAP = 1
TheContractorStaff.OBSERVER_GAP_BONUS = 0.1
TheContractorStaff.OBSERVER_GAP_BONUS_MAX = 0.5

-- 216: the gap bonus's multiplier for an operator `gap` points better.
function TheContractorStaff.getObserverGapMultiplier(gap)
    return 1 + math.min(TheContractorStaff.OBSERVER_GAP_BONUS_MAX,
        math.max(0, gap - 1) * TheContractorStaff.OBSERVER_GAP_BONUS)
end

-- 216: what one observation step adds to each of the observer's stats, as
-- { { option, gain } } for addGrowthProgress. `operatorRatings` is
-- Allocation:getWorkerJobRatings' for the operator; `chance` the step
-- before the gap bonus (GROWTH_BASE_CHANCE x quality x morale).
-- `ignorePotential`: as if they had potential to spend (221's preview:
-- potential is hidden, and clients don't hold it).
function TheContractorStaff.getObserverGains(observer, operatorRatings, chance, ignorePotential)
    local tier, skill = operatorRatings.tractorTier, operatorRatings.operationSkill
    local rating = tier ~= nil and observer:getTierCapability(tier) or nil
    local freeOnly = not ignorePotential and observer.growthPotential <= 0
    -- The shares a crew step would split between these stats.
    local options = TheContractorStaff.getGrowthOptions(observer, tier, rating, skill, freeOnly)
    local totalWeight = 0
    for _, option in ipairs(options) do
        totalWeight = totalWeight + option.weight
    end
    local operatorValues = {}
    if tier ~= nil then
        operatorValues[tier] = operatorRatings.tractorRating
    end
    if skill ~= nil then
        operatorValues[skill] = operatorRatings.operationRating
    end

    local gains = {}
    if totalWeight <= 0 then
        return gains
    end
    for _, option in ipairs(options) do
        local operatorValue = operatorValues[option.stat]
        local value = observer:getStat(option.stat)
        if operatorValue ~= nil and value ~= nil and
                option.value <= operatorValue - TheContractorStaff.OBSERVER_CEILING_GAP then
            local stepChance = TheContractorStaff.OBSERVER_SHARE * chance *
                TheContractorStaff.getObserverGapMultiplier(operatorValue - value)
            table.insert(gains, { option = option,
                gain = option.weight / totalWeight * TheContractorStaff.getGrowthChance(stepChance, value) })
        end
    end
    return gains
end

-- 221: what watching an operator rated `operatorRatings` (Allocation:
-- getWorkerJobRatings') would add to the observer's progress on a job of
-- ordinary quality, as { { stat, percent } } in whole percent of a point
-- (the staff details' "Progress: 27%"), at least 1 for anything learnt.
-- Their morale counts (it's on show); their potential doesn't (hidden), so
-- it's what they'd learn while they have some. Empty: nothing to learn.
function TheContractorStaff.getObserverPreview(observer, operatorRatings)
    local chance = TheContractorStaff.GROWTH_BASE_CHANCE * TheContractorMorale.getGrowthMultiplier(observer)
    local preview = {}
    for _, entry in ipairs(TheContractorStaff.getObserverGains(observer, operatorRatings, chance, true)) do
        if entry.gain > 0 then
            table.insert(preview, { stat = entry.option.stat,
                percent = math.max(1, math.floor(entry.gain * 100 + 0.5)) })
        end
    end
    return preview
end

-- 256: a player has no ratings, so to an observer they're this many points
-- better than the observer is, on both of the job's stats (MAX_SKILL at
-- most, so OBSERVER_CEILING_GAP stops anyone short of it).
TheContractorStaff.OBSERVER_PLAYER_LEAD = 4

-- 256: the player's ratings as `observer` sees them, in the shape of
-- Allocation:getWorkerJobRatings'.
function TheContractorStaff.getPlayerOperatorRatings(observer, job, equipmentIds)
    local own = g_currentMission.TheContractor.Allocation:getWorkerJobRatings(observer, job, equipmentIds, false)
    local function lead(rating)
        return rating ~= nil and
            math.min(TheContractorWorker.MAX_SKILL, rating + TheContractorStaff.OBSERVER_PLAYER_LEAD) or nil
    end
    return {
        tractorTier = own.tractorTier,
        tractorRating = lead(own.tractorRating),
        operationSkill = own.operationSkill,
        operationRating = lead(own.operationRating),
    }
end

-- 216: one observer's learning from a completed job. Nothing if the
-- operator's gone (their ratings are what's learnt) or the observer has.
-- 256: watching the player, by how much of the job they saw them do.
function TheContractorStaff:applyObserverGrowth(job, observerId)
    local observer = self:getWorker(job.farmId, observerId)
    if observer == nil or TheContractorStaff.isTemp(observer) then
        return
    end
    local ratings, share = nil, 1
    if job:isPlayerDriven() then
        ratings = TheContractorStaff.getPlayerOperatorRatings(observer, job, job.assignedEquipmentIds)
        share = TheContractorObservers.getObservedShare(job)
    else
        local operator = self:getWorker(job.farmId, job.assignedWorkerId)
        if operator == nil then
            return
        end
        ratings = g_currentMission.TheContractor.Allocation:getWorkerJobRatings(operator, job,
            job.assignedEquipmentIds, false)
    end
    if share <= 0 then
        return
    end
    local quality = job.ownField == true and 1 or TheContractorStaff.getGrowthQualityMultiplier(job.qualityScore)
    local chance = TheContractorStaff.GROWTH_BASE_CHANCE * quality * share *
        TheContractorMorale.getGrowthMultiplier(observer)
    local gains = TheContractorStaff.getObserverGains(observer, ratings, chance)
    if #gains == 0 then
        return
    end
    self:addGrowthProgress(job.farmId, observer, gains, job.id)
end

-- The job's quality score (029) as a growth multiplier (080): against
-- GROWTH_QUALITY_REFERENCE, an ordinary qualified crew's score, so a job
-- like that grows workers at the base rate, capped at GROWTH_QUALITY_MAX.
function TheContractorStaff.getGrowthQualityMultiplier(qualityScore)
    return math.min(TheContractorStaff.GROWTH_QUALITY_MAX,
        (qualityScore or 100) / 100 / TheContractorStaff.GROWTH_QUALITY_REFERENCE)
end

-- 215: progress a stat stops at when it reaches 1 with no potential left
-- to spend (two stats completing on the same step with one point left):
-- it shows as 99% and builds up no further.
TheContractorStaff.GROWTH_PROGRESS_HELD = 0.999

-- A growth step, wherever it came from (a completed job above, or driving
-- under AutoDrive/Courseplay - 037's TheContractorDrivers), for `tier`
-- (nil if the equipment had no tier) and operation `skill` (044, nil if
-- the work didn't map to one). 215: each stat getGrowthOptions offers
-- builds up its weight's share of getGrowthChance(`chance`, its value) as
-- progress; one reaching 1 goes up a point (spending growthPotential,
-- none under GROWTH_FREE_BELOW) and keeps the rest. With no potential
-- left, only the free stats build up. No `chance`: one stat, picked by
-- pickGrowth, grows a whole point at once, its progress left alone.
-- `jobId`: the job it came from, if any, for that job's logbook entry
-- (issue #16).
function TheContractorStaff:growWorker(farmId, workerId, tier, skill, chance, jobId)
    local worker = self:getWorker(farmId, workerId)
    -- 201: temps don't learn on the job.
    if worker == nil or TheContractorStaff.isTemp(worker) then
        return
    end

    local freeOnly = worker.growthPotential <= 0
    local rating = tier ~= nil and worker:getTierCapability(tier) or nil

    if chance == nil then
        local stat, value = TheContractorStaff.pickGrowth(worker, tier, rating, skill, freeOnly)
        if stat == nil then
            return
        end
        if not TheContractorStaff.isFreeGrowth(worker:getStat(stat)) then
            worker.growthPotential = worker.growthPotential - 1
        end
        self:raiseWorkerStat(farmId, worker, stat, value, jobId)
        return
    end

    -- Nothing left that can move (everything maxed, or no potential and
    -- nothing basic left): any leftover potential goes unused.
    local options = TheContractorStaff.getGrowthOptions(worker, tier, rating, skill, freeOnly)
    local totalWeight = 0
    for _, option in ipairs(options) do
        totalWeight = totalWeight + option.weight
    end
    if totalWeight <= 0 then
        return
    end

    local gains = {}
    for _, option in ipairs(options) do
        table.insert(gains, { option = option,
            gain = option.weight / totalWeight * TheContractorStaff.getGrowthChance(chance, worker:getStat(option.stat)) })
    end
    self:addGrowthProgress(farmId, worker, gains, jobId)
end

-- 215: adds each { option (getGrowthOptions'), gain } to its stat's
-- progress. A stat reaching 1 goes up a point (spending growthPotential,
-- none under GROWTH_FREE_BELOW) and keeps the rest; the last point of
-- potential goes to the most overflow, and a stat with none to spend is
-- held at GROWTH_PROGRESS_HELD. Everyone's told.
function TheContractorStaff:addGrowthProgress(farmId, worker, gains, jobId)
    local completed = {}
    for _, entry in ipairs(gains) do
        local option = entry.option
        local progress = worker:getGrowthProgress(option.stat) + entry.gain
        if progress >= 1 then
            table.insert(completed, { option = option, progress = progress })
        else
            worker:setGrowthProgress(option.stat, progress)
        end
    end

    -- Most overflow first, for the last point of potential.
    table.sort(completed, function(a, b)
        return a.progress > b.progress
    end)
    for _, entry in ipairs(completed) do
        local stat = entry.option.stat
        local isFree = TheContractorStaff.isFreeGrowth(worker:getStat(stat))
        if isFree or worker.growthPotential > 0 then
            if not isFree then
                worker.growthPotential = worker.growthPotential - 1
            end
            worker:setGrowthProgress(stat, math.min(entry.progress - 1, TheContractorStaff.GROWTH_PROGRESS_HELD))
            self:raiseWorkerStat(farmId, worker, stat, entry.option.value, jobId)
        else
            worker:setGrowthProgress(stat, TheContractorStaff.GROWTH_PROGRESS_HELD)
        end
    end

    -- raiseWorkerStat sent the progress as each point went up; this sends
    -- the rest (and any stat held at the end).
    self:sendGrowthProgress(farmId, worker)
end

-- 215: a stat's progress as the whole percent players see ("Progress:
-- 27%"), rounded down so it never reads 100, or nil for a maxed stat.
function TheContractorStaff.getProgressPercent(worker, stat)
    local value = worker:getStat(stat)
    if value ~= nil and value >= TheContractorWorker.getStatMax(stat) then
        return nil
    end
    -- The epsilon keeps 0.29 from reading 28.
    return math.max(0, math.min(99, math.floor(worker:getGrowthProgress(stat) * 100 + 1e-6)))
end

-- 215: every growable stat's percent (getGrowthStats' order; 0 for a maxed
-- one), as clients hold it.
function TheContractorStaff.writeGrowthProgress(streamId, worker)
    for _, stat in ipairs(TheContractorWorker.getGrowthStats()) do
        streamWriteUInt8(streamId, TheContractorStaff.getProgressPercent(worker, stat) or 0)
    end
end

-- Returns { [stat] = 0-1 } for applyGrowthProgress.
function TheContractorStaff.readGrowthProgress(streamId)
    local progress = {}
    for _, stat in ipairs(TheContractorWorker.getGrowthStats()) do
        progress[stat] = streamReadUInt8(streamId) / 100
    end
    return progress
end

function TheContractorStaff.applyGrowthProgress(worker, progress)
    worker.growthProgress = {}
    for stat, value in pairs(progress) do
        worker:setGrowthProgress(stat, value)
    end
end

-- 215: a worker's progress has changed on the server; tell everyone.
function TheContractorStaff:sendGrowthProgress(farmId, worker)
    if g_server ~= nil then
        g_server:broadcastEvent(TCWorkerProgressEvent.new(farmId, worker))
    end
end

-- A growth roll's chance for a stat currently at `currentValue` (nil for a
-- new certification).
function TheContractorStaff.getGrowthChance(chance, currentValue)
    local multipliers = TheContractorStaff.GROWTH_LEVEL_MULTIPLIERS
    local multiplier = currentValue ~= nil and multipliers[math.max(1, math.min(#multipliers, currentValue))] or 1
    return math.min(TheContractorStaff.GROWTH_MAX_CHANCE, chance * multiplier)
end

-- Growing from `currentValue` costs no growthPotential (a new
-- certification always costs one).
function TheContractorStaff.isFreeGrowth(currentValue)
    return currentValue ~= nil and currentValue < TheContractorStaff.GROWTH_FREE_BELOW
end

-- 074: one point on a stat (a tier rating or operation skill) that doesn't
-- come out of growthPotential - a worker stepping up. Returns the new value,
-- or nil if the stat's already at its maximum. `jobId` as growWorker's.
function TheContractorStaff:boostWorker(farmId, workerId, stat, jobId)
    local worker = self:getWorker(farmId, workerId)
    if TheContractorStaff.isTemp(worker) then
        return nil
    end
    local oldValue = worker ~= nil and worker:getStat(stat) or nil
    if oldValue == nil or oldValue >= TheContractorWorker.MAX_SKILL then
        return nil
    end
    self:raiseWorkerStat(farmId, worker, stat, oldValue + 1, jobId)
    return oldValue + 1
end

-- Sets a grown stat and tells everyone. A tier reaching the threshold
-- lifts the next one up to its head start too, for the same point (see
-- GROWTH_WEIGHTS above), starting it again from no progress (215). A stat
-- at its maximum has none. `jobId` as growWorker's.
function TheContractorStaff:raiseWorkerStat(farmId, worker, stat, value, jobId)
    self:announceGrowth(farmId, worker, stat, value, jobId)
    if value >= TheContractorWorker.getStatMax(stat) then
        worker:setGrowthProgress(stat, nil)
    end

    local nextTier = TheContractorStaff.getNextTier(stat)
    if nextTier ~= nil then
        local floor = TheContractorStaff.getTierFloor(worker.tierCapability, nextTier)
        if worker:getTierCapability(nextTier) < floor then
            self:announceGrowth(farmId, worker, nextTier, floor, jobId)
            worker:setGrowthProgress(nextTier, nil)
        end
    end
    self:sendGrowthProgress(farmId, worker)
end

-- Applies one stat change on the server and tells everyone. A growth from
-- a job (`jobId`) goes on that job's logbook entry too (issue #16), here
-- and on each client as the event lands.
function TheContractorStaff:announceGrowth(farmId, worker, stat, value, jobId)
    local oldValue = worker:getStat(stat)
    self:applyWorkerGrowth(farmId, worker.id, stat, value)
    if jobId ~= nil then
        g_currentMission.TheContractor.Logbook:applyGrowth(farmId, jobId, worker.id, stat, oldValue, value)
    end

    TCLog.info("TheContractor: farm %d worker %d (%s) grew %s %s -> %d, %d potential left", farmId,
        worker.id, worker.name, stat, tostring(oldValue), value, worker.growthPotential)

    -- The host's own notification - the broadcast below doesn't loop back
    -- to it (see src/events/README.md).
    TCWorkerGrewEvent.showNotification(worker, stat, oldValue, value)

    if g_server ~= nil then
        g_server:broadcastEvent(TCWorkerGrewEvent.new(farmId, worker.id, stat, value, jobId))
    end
end

-- The growths still possible for this worker after a job on `tier` (nil
-- if the equipment had no tier, `rating` their rating on it) using
-- operation `skill` (nil if none), each { stat, value (the stat's next
-- point), weight (GROWTH_WEIGHTS) }. `freeOnly`: only stats that would grow
-- for free (isFreeGrowth).
function TheContractorStaff.getGrowthOptions(worker, tier, rating, skill, freeOnly)
    local weights = TheContractorStaff.GROWTH_WEIGHTS
    local options = {}

    if worker.workSpeed < TheContractorWorker.MAX_WORK_SPEED then
        table.insert(options, { stat = "workSpeed", value = worker.workSpeed + 1, weight = weights.workSpeed })
    end

    if skill ~= nil and worker:getSkill(skill) < TheContractorWorker.MAX_SKILL then
        table.insert(options, { stat = skill, value = worker:getSkill(skill) + 1, weight = weights.skill })
    end

    if rating ~= nil and rating < TheContractorWorker.MAX_SKILL then
        table.insert(options, { stat = tier, value = rating + 1, weight = weights.tier })
    end

    if freeOnly then
        local free = {}
        for _, option in ipairs(options) do
            if TheContractorStaff.isFreeGrowth(worker:getStat(option.stat)) then
                table.insert(free, option)
            end
        end
        options = free
    end
    return options
end

-- Weighted pick (GROWTH_WEIGHTS) among getGrowthOptions'. Returns stat,
-- newValue - or nil if none are possible.
function TheContractorStaff.pickGrowth(worker, tier, rating, skill, freeOnly)
    local options = TheContractorStaff.getGrowthOptions(worker, tier, rating, skill, freeOnly)

    local totalWeight = 0
    for _, option in ipairs(options) do
        totalWeight = totalWeight + option.weight
    end
    if totalWeight <= 0 then
        return nil
    end

    local roll = math.random() * totalWeight
    for _, option in ipairs(options) do
        roll = roll - option.weight
        if roll < 0 then
            return option.stat, option.value
        end
    end
    local last = options[#options]
    return last.stat, last.value
end

-- small -> medium -> large -> nil.
function TheContractorStaff.getNextTier(tier)
    local tiers = TheContractorWorker.TIERS
    for i, t in ipairs(tiers) do
        if t == tier then
            return tiers[i + 1]
        end
    end
    return nil
end

-- The actual stat change, run on whichever machine (server, or a client
-- receiving TCWorkerGrewEvent) is applying it. growthPotential is only
-- tracked on the server, so it isn't touched here. 058: pay stays put -
-- the new stats only raise their market value, worked out live.
function TheContractorStaff:applyWorkerGrowth(farmId, workerId, stat, value)
    local worker = self:getWorker(farmId, workerId)
    if worker == nil then
        return
    end

    worker:setStat(stat, value)
end

-- Editing (066) ------------------------------------------------------------
-- The player can rename a hired worker, change their gender and re-roll
-- their look (TCEditPersonDialog, or tcWorker rename). Cosmetic and free.
-- Changing gender never touches the name.

-- Characters, like the Create Company prompt.
TheContractorStaff.NAME_MAX_LENGTH = 30

-- The name trimmed, or nil if that leaves nothing or it's too long.
function TheContractorStaff.cleanName(name)
    if name == nil then
        return nil
    end
    name = string.match(name, "^%s*(.-)%s*$")
    local length = utf8Strlen ~= nil and utf8Strlen(name) or string.len(name)
    if length == 0 or length > TheContractorStaff.NAME_MAX_LENGTH then
        return nil
    end
    return name
end

-- Why an edit can't be applied, or nil. For the log and the console.
function TheContractorStaff.getEditProblem(name, gender, appearance)
    if TheContractorStaff.cleanName(name) == nil then
        return string.format("the name must be 1-%d characters", TheContractorStaff.NAME_MAX_LENGTH)
    end
    if gender ~= TCWorkerAppearance.GENDER.MALE and gender ~= TCWorkerAppearance.GENDER.FEMALE then
        return "unknown gender " .. tostring(gender)
    end
    if not TCWorkerAppearance.isValidLook(appearance, gender) then
        return "that look can't be built for a " .. gender .. " worker"
    end
    return nil
end

-- 090: a hired worker, or one of the farm's office staff (they're edited
-- the same way, through the same events), or nil.
function TheContractorStaff:getEditablePerson(farmId, workerId)
    local worker = self:getWorker(farmId, workerId)
    if worker ~= nil then
        return worker, false
    end
    local office = g_currentMission.TheContractor.Office
    if office ~= nil then
        local member = office:getMemberById(farmId, workerId)
        if member ~= nil then
            return member, true
        end
    end
    return nil, false
end

-- Server. Returns nil once applied, or why it wasn't.
function TheContractorStaff:editWorker(farmId, workerId, name, gender, appearance)
    local worker = self:getEditablePerson(farmId, workerId)
    if worker == nil then
        return string.format("farm %d has no worker %d", farmId, workerId)
    end
    local problem = TheContractorStaff.getEditProblem(name, gender, appearance)
    if problem ~= nil then
        TCLog.warning("TheContractor: edit of worker %d (%s) refused: %s", workerId, worker.name, problem)
        return problem
    end

    name = TheContractorStaff.cleanName(name)
    TCLog.info("TheContractor: farm %d worker %d edited: %s -> %s, %s -> %s", farmId, workerId, worker.name, name,
        worker.gender, gender)
    self:applyWorkerEdited(farmId, workerId, name, gender, appearance)

    if g_server ~= nil then
        g_server:broadcastEvent(TCWorkerEditedEvent.new(farmId, workerId, name, gender, appearance))
    end
    return nil
end

-- At mission start (FSBaseMission.onStartMission), once every mod's loadMap
-- has run. Wardrobe mods (FS25_WardrobeClothingAddon_BMP) add their clothes
-- to the player models in their own loadMap, and ours runs before theirs, so
-- a look built while the save loads can't find those items: it quietly
-- falls back to the model's defaults, or fails and is rerolled for good.
-- So nothing is built until now. Any style built early goes, and on the
-- server a worker with no look (a save from before 041) or one that can't
-- be rebuilt any more (its model or mod has gone) gets a new one.
function TheContractorStaff:restoreLooks()
    local isServer = g_currentMission:getIsServer()
    local function restore(worker)
        worker.playerStyle = nil
        if isServer and TCWorkerAppearance.needsReroll(worker) then
            -- An office member's age is worked out (ageAtHire plus service).
            local age = worker.age
            if age == nil and worker.ageAtHire ~= nil then
                age = worker.ageAtHire + TheContractorStaff.getYearsOfService(worker)
            end
            worker.appearance = TCWorkerAppearance.roll(worker.gender, age)
            worker.playerStyle = nil
        end
    end

    for _, candidate in pairs(self.candidatePool) do
        restore(candidate)
    end
    for _, farmWorkers in pairs(self.workersByFarm) do
        for _, worker in pairs(farmWorkers) do
            restore(worker)
        end
    end
    -- 090: office staff have looks too.
    local office = g_currentMission.TheContractor ~= nil and g_currentMission.TheContractor.Office or nil
    if office ~= nil then
        for _, members in pairs(office.membersByFarm) do
            for _, member in pairs(members) do
                restore(member)
            end
        end
    end
end

-- Every machine. The cached PlayerStyle goes, so the next look-up builds
-- the new one; the portrait, standing spot and passenger seat (217) reload
-- theirs. A worker driving keeps the old look until their next trip.
function TheContractorStaff:applyWorkerEdited(farmId, workerId, name, gender, appearance)
    local worker, isOffice = self:getEditablePerson(farmId, workerId)
    if worker == nil then
        return
    end

    if isOffice then
        g_currentMission.TheContractor.Office:applyEdited(worker, name, gender, appearance)
    else
        worker.name = name
        worker.gender = gender
        worker.appearance = appearance
        worker.playerStyle = nil
    end

    TCIdleStaff.reloadLook(worker)
    if TCObserverSeats ~= nil then
        TCObserverSeats.reloadLook(worker)
    end
    if TCObserverEdge ~= nil then
        TCObserverEdge.reloadLook(worker)
    end
    local menu = g_currentMission.TheContractor.MenuContractor
    if menu ~= nil then
        menu:onWorkerEdited(workerId)
    end
end

-- Wire serialization, shared by the pool/hire events and initial client
-- state. Self-contained (carries its own farmId) so callers don't need to
-- track it separately. farmId 0 is used as the "no farm" sentinel for a
-- pool candidate — streamWriteInt32 can't write nil, and 0 is never a real
-- company-owning farm id (see main.lua's own farmId == 0 checks).

function TheContractorStaff.writeWorker(streamId, worker)
    streamWriteInt32(streamId, worker.farmId or 0)
    streamWriteInt32(streamId, worker.id)
    streamWriteString(streamId, worker.name)
    streamWriteInt32(streamId, worker.workSpeed)
    streamWriteFloat32(streamId, worker.salary)
    streamWriteString(streamId, worker.status)
    -- 030: age only - growthPotential stays server-side (it's hidden), as
    -- do 031's sicknessPropensity/sickDaysRemaining/pendingSickDays.
    streamWriteInt32(streamId, worker.age)
    -- 039: 0 = not leaving (period indexes start at 1). 056: or quitting.
    streamWriteInt32(streamId, worker.leavesAtPeriod or 0)
    streamWriteBool(streamId, worker.isQuitting)
    -- 040: holidayStartDay 0 = nothing booked (monotonic days start at 1).
    -- holidayYear/holidayDaysPerPeriod stay server-side.
    streamWriteFloat32(streamId, worker.holidayAllowance)
    streamWriteInt32(streamId, worker.holidayStartDay or 0)
    streamWriteInt32(streamId, worker.holidayDays)
    -- 041: every machine builds the cab look itself (TCWorkerAppearance).
    streamWriteString(streamId, worker.gender)
    TCWorkerAppearance.writeStream(streamId, worker.appearance)

    -- 213: every worker has every size.
    for _, tier in ipairs(TheContractorWorker.TIERS) do
        streamWriteUInt8(streamId, worker:getTierCapability(tier))
    end

    -- 044: every worker has every skill.
    for _, skill in ipairs(TheContractorWorker.SKILLS) do
        streamWriteUInt8(streamId, worker:getSkill(skill))
    end
    -- 045.
    streamWriteUInt8(streamId, worker.cleanliness)
    -- 215.
    TheContractorStaff.writeGrowthProgress(streamId, worker)
    -- 054.
    TheContractorTraining.writeState(streamId, worker)
    -- 056.
    TheContractorMorale.writeState(streamId, worker)
    -- 058.
    TheContractorPayReviews.writeState(streamId, worker)
    -- 211.
    TheContractorStrikes.writeState(streamId, worker)
    -- 091.
    TheContractorWorkshop.writeState(streamId, worker)
    -- 097.
    TheContractorWorkingHours.writeState(streamId, worker)
    -- 171: a candidate kept for a farm (0: none).
    streamWriteInt32(streamId, worker.keptForFarmId or 0)
    streamWriteInt32(streamId, worker.keptUntilDay or 0)
    -- 195: a candidate at the show (0: none).
    streamWriteInt32(streamId, worker.showId or 0)
    streamWriteUInt8(streamId, worker.showSpot or 0)
    -- 201.
    TheContractorAgency.writeState(streamId, worker)
end

function TheContractorStaff.readWorker(streamId)
    local farmId = streamReadInt32(streamId)
    if farmId == 0 then
        farmId = nil
    end
    local id = streamReadInt32(streamId)
    local name = streamReadString(streamId)
    local workSpeed = streamReadInt32(streamId)
    local salary = streamReadFloat32(streamId)
    local status = streamReadString(streamId)
    local age = streamReadInt32(streamId)
    local leavesAtPeriod = streamReadInt32(streamId)
    local isQuitting = streamReadBool(streamId)
    local holidayAllowance = streamReadFloat32(streamId)
    local holidayStartDay = streamReadInt32(streamId)
    local holidayDays = streamReadInt32(streamId)
    local gender = streamReadString(streamId)
    local appearance = TCWorkerAppearance.readStream(streamId)

    local tierCapability = {}
    for _, tier in ipairs(TheContractorWorker.TIERS) do
        tierCapability[tier] = streamReadUInt8(streamId)
    end

    local skills = {}
    for _, skill in ipairs(TheContractorWorker.SKILLS) do
        skills[skill] = streamReadUInt8(streamId)
    end
    local cleanliness = streamReadUInt8(streamId)
    local growthProgress = TheContractorStaff.readGrowthProgress(streamId)
    local trainingState = TheContractorTraining.readState(streamId)
    local morale, hiredPeriod = TheContractorMorale.readState(streamId)
    local expectedSalary = TheContractorPayReviews.readState(streamId)
    local strikes = TheContractorStrikes.readState(streamId)
    local adsSkills, workshopRole = TheContractorWorkshop.readState(streamId)
    local dutyFrom, dutyArrive, dutyUntil, overtimeMinutes, overtimeOwed, breakUntil =
        TheContractorWorkingHours.readState(streamId)
    local keptForFarmId = streamReadInt32(streamId)
    local keptUntilDay = streamReadInt32(streamId)
    local showId = streamReadInt32(streamId)
    local showSpot = streamReadUInt8(streamId)
    local agency = TheContractorAgency.readState(streamId)

    local worker = TheContractorWorker.new(id, farmId, name, workSpeed, tierCapability, salary, age, nil, nil, nil,
        skills, cleanliness)
    worker.status = status
    worker.gender = gender
    worker.appearance = appearance
    TheContractorStaff.applyGrowthProgress(worker, growthProgress)
    if leavesAtPeriod > 0 then
        worker.leavesAtPeriod = leavesAtPeriod
    end
    worker.isQuitting = isQuitting
    worker.morale = morale
    worker.hiredPeriod = hiredPeriod
    worker.expectedSalary = expectedSalary
    worker.strikes = strikes
    worker.adsSkills = adsSkills
    worker.workshopRole = workshopRole
    worker.dutyFrom, worker.dutyArrive, worker.dutyUntil = dutyFrom, dutyArrive, dutyUntil
    worker.overtimeMinutes, worker.overtimeOwed = overtimeMinutes, overtimeOwed
    -- 131.
    worker.breakUntil = breakUntil
    TheContractorHolidays.applyHolidayChanged(worker, holidayAllowance,
        holidayStartDay > 0 and holidayStartDay or nil, holidayDays)
    TheContractorTraining.applyState(worker, trainingState)
    if keptForFarmId > 0 then
        worker.keptForFarmId = keptForFarmId
        worker.keptUntilDay = keptUntilDay
    end
    if showId > 0 then
        worker.showId = showId
        worker.showSpot = showSpot
    end
    worker.agency = agency

    return worker
end

-- Persistence -------------------------------------------------------------

function TheContractorStaff.writeWorkerXML(xmlFile, key, worker)
    setXMLInt(xmlFile, key .. "#id", worker.id)
    setXMLString(xmlFile, key .. "#name", worker.name)
    setXMLInt(xmlFile, key .. "#workSpeed", worker.workSpeed)
    -- 058: a hired worker's pay. A candidate's is recomputed on load.
    setXMLFloat(xmlFile, key .. "#salary", worker.salary)
    setXMLString(xmlFile, key .. "#status", worker.status)
    setXMLInt(xmlFile, key .. "#age", worker.age)
    setXMLInt(xmlFile, key .. "#growthPotential", worker.growthPotential)
    -- 215: only the stats with some.
    for _, stat in ipairs(TheContractorWorker.getGrowthStats()) do
        local progress = worker:getGrowthProgress(stat)
        if progress > 0 then
            setXMLFloat(xmlFile, key .. "#progress_" .. stat, progress)
        end
    end
    setXMLInt(xmlFile, key .. "#birthPeriod", worker.birthPeriod)
    setXMLFloat(xmlFile, key .. "#sicknessPropensity", worker.sicknessPropensity)
    setXMLString(xmlFile, key .. "#gender", worker.gender)
    TCWorkerAppearance.writeXML(xmlFile, key .. ".appearance", worker.appearance)
    if worker.status == TheContractorWorker.STATUS.SICK then
        setXMLInt(xmlFile, key .. "#sickDaysRemaining", worker.sickDaysRemaining)
    end
    if worker.pendingSickDays > 0 then
        setXMLInt(xmlFile, key .. "#pendingSickDays", worker.pendingSickDays)
    end
    if worker.isInjured and (worker.status == TheContractorWorker.STATUS.SICK or worker.pendingSickDays > 0) then
        setXMLBool(xmlFile, key .. "#injured", true)
    end
    if worker.leavesAtPeriod ~= nil then
        setXMLInt(xmlFile, key .. "#leavesAtPeriod", worker.leavesAtPeriod)
        if worker.isQuitting then
            setXMLBool(xmlFile, key .. "#isQuitting", true)
        end
    end
    if worker.leavingNoticeId ~= nil then
        setXMLInt(xmlFile, key .. "#leavingNoticeId", worker.leavingNoticeId)
    end
    -- 040: hired workers only - a candidate has no allowance yet.
    if worker.holidayYear ~= nil then
        setXMLFloat(xmlFile, key .. "#holidayAllowance", worker.holidayAllowance)
        setXMLInt(xmlFile, key .. "#holidayYear", worker.holidayYear)
    end
    if worker:hasHolidayBooked() then
        setXMLInt(xmlFile, key .. "#holidayStartDay", worker.holidayStartDay)
        setXMLInt(xmlFile, key .. "#holidayDays", worker.holidayDays)
        setXMLInt(xmlFile, key .. "#holidayDaysPerPeriod", worker.holidayDaysPerPeriod)
    end
    -- 089.
    if worker.holidayDeclines > 0 then
        setXMLInt(xmlFile, key .. "#holidayDeclines", worker.holidayDeclines)
    end

    for _, tier in ipairs(TheContractorWorker.TIERS) do
        setXMLInt(xmlFile, key .. "#tier" .. tier, worker:getTierCapability(tier))
    end

    for _, skill in ipairs(TheContractorWorker.SKILLS) do
        setXMLInt(xmlFile, key .. "#skill_" .. skill, worker:getSkill(skill))
    end
    setXMLInt(xmlFile, key .. "#cleanliness", worker.cleanliness)
    -- 054.
    TheContractorTraining.writeXML(xmlFile, key, worker)
    -- 056.
    TheContractorMorale.writeXML(xmlFile, key, worker)
    -- 058.
    TheContractorPayReviews.writeXML(xmlFile, key, worker)
    -- 211.
    TheContractorStrikes.writeXML(xmlFile, key, worker)
    -- 091.
    TheContractorWorkshop.writeXML(xmlFile, key, worker)
    -- 097.
    TheContractorWorkingHours.writeXML(xmlFile, key, worker)
    -- 171.
    if worker.keptForFarmId ~= nil then
        setXMLInt(xmlFile, key .. "#keptForFarmId", worker.keptForFarmId)
        setXMLInt(xmlFile, key .. "#keptUntilDay", worker.keptUntilDay or 0)
    end
    -- 195.
    if worker.showId ~= nil then
        setXMLInt(xmlFile, key .. "#showId", worker.showId)
        setXMLInt(xmlFile, key .. "#showSpot", worker.showSpot or 0)
    end
    -- 201.
    TheContractorAgency.writeXML(xmlFile, key, worker)
end

-- farmId is passed in explicitly (nil for a pool candidate) rather than read
-- from the XML node, since farm ownership is expressed structurally there
-- (which section the node lives under), not as its own attribute.
function TheContractorStaff.readWorkerXML(xmlFile, key, farmId)
    local id = getXMLInt(xmlFile, key .. "#id")
    local name = getXMLString(xmlFile, key .. "#name")
    local workSpeed = getXMLInt(xmlFile, key .. "#workSpeed")

    local tierCapability = {}
    for _, tier in ipairs(TheContractorWorker.TIERS) do
        tierCapability[tier] = getXMLInt(xmlFile, key .. "#tier" .. tier)
    end
    if TheContractorStaff.applyTierFloors(tierCapability) then
        TCLog.info("TheContractor: worker %s raised to the tractor size floors on load (%s)", tostring(id),
            TheContractorStaff.formatTierCapability(tierCapability))
    end

    -- 044: a worker saved before 044 has no skills - roll them now, as if
    -- they'd just joined the pool (and a skill added later gets a base roll).
    local skills = {}
    local hasSkills = false
    for _, skill in ipairs(TheContractorWorker.SKILLS) do
        skills[skill] = getXMLInt(xmlFile, key .. "#skill_" .. skill)
        hasSkills = hasSkills or skills[skill] ~= nil
    end
    if not hasSkills then
        skills = TheContractorStaff.rollSkills()
    end
    for _, skill in ipairs(TheContractorWorker.SKILLS) do
        if skills[skill] == nil then
            skills[skill] = math.random(TheContractorStaff.SKILL_BASE_MIN, TheContractorStaff.SKILL_BASE_MAX)
        end
        skills[skill] = math.max(TheContractorWorker.MIN_SKILL, math.min(TheContractorWorker.MAX_SKILL, skills[skill]))
    end

    -- 045: likewise a worker saved before 045.
    local cleanliness = getXMLInt(xmlFile, key .. "#cleanliness") or TheContractorStaff.rollCleanliness()
    cleanliness = math.max(TheContractorWorker.MIN_CLEANLINESS,
        math.min(TheContractorWorker.MAX_CLEANLINESS, cleanliness))

    -- A candidate's is always recomputed (036), so a retuned formula
    -- applies to the pool too. 058: a hired worker's is their saved pay (a
    -- pre-036 save's #hireCost is simply ignored). Saves from before 058
    -- are migrated in loadFromXMLFile.
    -- 091: before the salary, which counts them.
    local adsSkills = TheContractorWorkshop.readSkillsXML(xmlFile, key)
    local salary = TheContractorStaff.getSalary(workSpeed, tierCapability, skills, adsSkills)
    if farmId ~= nil then
        salary = getXMLFloat(xmlFile, key .. "#salary") or salary
    end

    -- A worker saved before 030 has neither: roll them now, as if they'd
    -- just joined the pool.
    local age = getXMLInt(xmlFile, key .. "#age")
    local growthPotential = getXMLInt(xmlFile, key .. "#growthPotential")
    if age == nil then
        age = TheContractorStaff.rollAge()
        growthPotential = TheContractorStaff.rollGrowthPotential(age)
    end
    local birthPeriod = getXMLInt(xmlFile, key .. "#birthPeriod") or TheContractorStaff.rollBirthPeriod()
    -- Likewise a worker saved before 031.
    local sicknessPropensity = getXMLFloat(xmlFile, key .. "#sicknessPropensity") or
        TheContractorStaff.rollSicknessPropensity()

    local worker = TheContractorWorker.new(id, farmId, name, workSpeed, tierCapability, salary, age,
        growthPotential, birthPeriod, sicknessPropensity, skills, cleanliness)
    worker.status = Utils.getNoNil(getXMLString(xmlFile, key .. "#status"), worker.status)
    worker.adsSkills = adsSkills
    -- 215: a worker saved before 215 starts every stat at none. A maxed
    -- stat has none.
    for _, stat in ipairs(TheContractorWorker.getGrowthStats()) do
        local progress = getXMLFloat(xmlFile, key .. "#progress_" .. stat)
        if progress ~= nil and worker:getStat(stat) < TheContractorWorker.getStatMax(stat) then
            worker:setGrowthProgress(stat, math.min(progress, TheContractorStaff.GROWTH_PROGRESS_HELD))
        end
    end
    if farmId ~= nil then
        worker.workshopRole = TheContractorWorkshop.readRoleXML(xmlFile, key, adsSkills)
    end
    -- 041: a worker saved before 041 gets a gender from their name. Whether
    -- their look still builds is left to restoreLooks, at mission start.
    worker.gender = getXMLString(xmlFile, key .. "#gender") or TheContractorStaff.guessGender(name)
    worker.appearance = TCWorkerAppearance.readXML(xmlFile, key .. ".appearance")
    if worker.status == TheContractorWorker.STATUS.SICK then
        worker.sickDaysRemaining = math.max(1, getXMLInt(xmlFile, key .. "#sickDaysRemaining") or 1)
    end
    worker.pendingSickDays = getXMLInt(xmlFile, key .. "#pendingSickDays") or 0
    worker.isInjured = getXMLBool(xmlFile, key .. "#injured") or false
    -- 056 renamed these from retiresAtPeriod/retirementNoticeId.
    worker.leavesAtPeriod = getXMLInt(xmlFile, key .. "#leavesAtPeriod") or
        getXMLInt(xmlFile, key .. "#retiresAtPeriod")
    worker.isQuitting = worker.leavesAtPeriod ~= nil and (getXMLBool(xmlFile, key .. "#isQuitting") or false)
    worker.leavingNoticeId = getXMLInt(xmlFile, key .. "#leavingNoticeId") or
        getXMLInt(xmlFile, key .. "#retirementNoticeId")
    -- 040: a worker from a save made before 040 has no holidayYear, and
    -- gets their allowance at the next day change (Holidays:onDayChanged).
    worker.holidayYear = getXMLInt(xmlFile, key .. "#holidayYear")
    worker.holidayAllowance = getXMLFloat(xmlFile, key .. "#holidayAllowance") or 0
    local holidayStartDay = getXMLInt(xmlFile, key .. "#holidayStartDay")
    local holidayDays = getXMLInt(xmlFile, key .. "#holidayDays")
    local holidayDaysPerPeriod = getXMLInt(xmlFile, key .. "#holidayDaysPerPeriod")
    if holidayStartDay ~= nil and holidayDays ~= nil and holidayDays > 0 and holidayDaysPerPeriod ~= nil then
        worker.holidayStartDay = holidayStartDay
        worker.holidayDays = holidayDays
        worker.holidayDaysPerPeriod = holidayDaysPerPeriod
    end
    -- 089.
    worker.holidayDeclines = getXMLInt(xmlFile, key .. "#holidayDeclines") or 0
    -- 054.
    TheContractorTraining.readXML(xmlFile, key, worker)
    -- 056: a worker from a save made before 056 starts at MORALE_START and
    -- gets their hire date at the next day change (Morale:onDayChanged).
    TheContractorMorale.readXML(xmlFile, key, worker)
    -- 058.
    TheContractorPayReviews.readXML(xmlFile, key, worker)
    -- 211.
    TheContractorStrikes.readXML(xmlFile, key, worker)
    -- 097.
    TheContractorWorkingHours.readXML(xmlFile, key, worker)
    -- 171: a candidate kept for a farm.
    if farmId == nil then
        worker.keptForFarmId = getXMLInt(xmlFile, key .. "#keptForFarmId")
        if worker.keptForFarmId ~= nil then
            worker.keptUntilDay = getXMLInt(xmlFile, key .. "#keptUntilDay") or 0
        end
        -- 195: a candidate at the show.
        worker.showId = getXMLInt(xmlFile, key .. "#showId")
        if worker.showId ~= nil then
            worker.showSpot = getXMLInt(xmlFile, key .. "#showSpot") or 0
        end
    end
    -- 201: on the agency's books, or a temp.
    TheContractorAgency.readXML(xmlFile, key, worker)

    return worker
end

-- A farm deleted in multiplayer (TCFarmDeletion), on every machine. 171:
-- with the candidates kept for it.
function TheContractorStaff:forgetFarm(farmId)
    self.workersByFarm[farmId] = nil
    for id, candidate in pairs(self.candidatePool) do
        if candidate.keptForFarmId == farmId then
            self.candidatePool[id] = nil
        end
    end
end

function TheContractorStaff:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then return end

    self.workersByFarm = {}
    self.candidatePool = {}
    self.nextWorkerId = 1

    local rootKey = string.format("%s.staff", TheContractor.SaveKey)
    self.nextWorkerId = Utils.getNoNil(getXMLInt(xmlFile, rootKey .. "#nextWorkerId"), 1)

    -- 054: a save from before certificates existed has no marker. Its
    -- workers are grandfathered once (TheContractorTraining.grandfather).
    local isPreCertification = getXMLInt(xmlFile, rootKey .. "#certificationVersion") == nil
    -- 058: likewise from before pay was fixed at hire. Its workers are paid
    -- their market value once (TheContractorPayReviews.migrate).
    local isPrePayReviews = getXMLInt(xmlFile, rootKey .. "#payVersion") == nil

    local poolIndex = 0
    while true do
        local candidateKey = string.format("%s.pool.candidate(%d)", rootKey, poolIndex)
        if not hasXMLProperty(xmlFile, candidateKey) then
            break
        end

        local candidate = TheContractorStaff.readWorkerXML(xmlFile, candidateKey, nil)
        if isPreCertification then
            TheContractorTraining.grandfather(candidate)
        end
        self.candidatePool[candidate.id] = candidate

        if candidate.id >= self.nextWorkerId then
            self.nextWorkerId = candidate.id + 1
        end

        poolIndex = poolIndex + 1
    end

    local farmIndex = 0
    while true do
        local farmKey = string.format("%s.farm(%d)", rootKey, farmIndex)
        if not hasXMLProperty(xmlFile, farmKey) then
            break
        end

        local farmId = getXMLInt(xmlFile, farmKey .. "#farmId")

        local workerIndex = 0
        while true do
            local workerKey = string.format("%s.worker(%d)", farmKey, workerIndex)
            if not hasXMLProperty(xmlFile, workerKey) then
                break
            end

            local worker = TheContractorStaff.readWorkerXML(xmlFile, workerKey, farmId)
            if isPreCertification then
                TheContractorTraining.grandfather(worker)
            end
            if isPrePayReviews then
                TheContractorPayReviews.migrate(worker)
            end

            self.workersByFarm[farmId] = self.workersByFarm[farmId] or {}
            self.workersByFarm[farmId][worker.id] = worker

            if worker.id >= self.nextWorkerId then
                self.nextWorkerId = worker.id + 1
            end

            workerIndex = workerIndex + 1
        end

        farmIndex = farmIndex + 1
    end
end

function TheContractorStaff:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then return end

    local rootKey = string.format("%s.staff", TheContractor.SaveKey)
    setXMLInt(xmlFile, rootKey .. "#nextWorkerId", self.nextWorkerId)
    setXMLInt(xmlFile, rootKey .. "#certificationVersion", 1)
    setXMLInt(xmlFile, rootKey .. "#payVersion", 1)

    local poolIndex = 0
    for _, candidate in pairs(self.candidatePool) do
        local candidateKey = string.format("%s.pool.candidate(%d)", rootKey, poolIndex)
        TheContractorStaff.writeWorkerXML(xmlFile, candidateKey, candidate)
        poolIndex = poolIndex + 1
    end

    local farmIndex = 0
    for farmId, farmWorkers in pairs(self.workersByFarm) do
        local farmKey = string.format("%s.farm(%d)", rootKey, farmIndex)
        setXMLInt(xmlFile, farmKey .. "#farmId", farmId)

        local workerIndex = 0
        for _, worker in pairs(farmWorkers) do
            local workerKey = string.format("%s.worker(%d)", farmKey, workerIndex)
            TheContractorStaff.writeWorkerXML(xmlFile, workerKey, worker)
            workerIndex = workerIndex + 1
        end

        farmIndex = farmIndex + 1
    end
end

function TheContractorStaff:writeInitialClientState(streamId, connection)
    -- Every candidate, the agency's (201) and those kept for a farm too.
    local candidates = {}
    for _, candidate in pairs(self.candidatePool) do
        table.insert(candidates, candidate)
    end
    streamWriteInt32(streamId, #candidates)
    for _, candidate in ipairs(candidates) do
        TheContractorStaff.writeWorker(streamId, candidate)
    end

    local allWorkers = {}
    for farmId, farmWorkers in pairs(self.workersByFarm) do
        for _, worker in pairs(farmWorkers) do
            table.insert(allWorkers, worker)
        end
    end

    streamWriteInt32(streamId, #allWorkers)
    for _, worker in ipairs(allWorkers) do
        TheContractorStaff.writeWorker(streamId, worker)
    end
end

function TheContractorStaff:readInitialClientState(streamId, connection)
    local candidateCount = streamReadInt32(streamId)
    for _ = 1, candidateCount do
        self:applyCandidateAdded(TheContractorStaff.readWorker(streamId))
    end

    local workerCount = streamReadInt32(streamId)
    for _ = 1, workerCount do
        self:registerWorker(TheContractorStaff.readWorker(streamId))
    end
end

-- Console commands (tcWorker - see TCConsole) ------------------------------------------

function TheContractorStaff.registerConsoleCommands()
    TCConsole.registerHint("worker", "a hired worker's id, or the start of their first or last name (tcWorker list)")
    TCConsole.registerHint("candidate", "a candidate's id, or the start of their name (tcWorker pool)")

    -- The ids the other worker commands take - the Staff tab doesn't show
    -- them. Read-only, so it works on any machine.
    TCConsole.register("worker", "list", {
        description = "Your hired workers: id, status, age, morale, crop care, spraying, holiday, leaving, agency booking",
        serverOnly = false,
        run = function(farmId, args)
            local roster = g_currentMission.TheContractor.Staff:getRoster(farmId)
            if #roster == 0 then
                return string.format("Farm %d has no hired workers.", farmId)
            end
            table.sort(roster, function(a, b)
                return a.id < b.id
            end)

            local cert = "spraying"
            local lines = { string.format("Farm %d workers (today is day %d):", farmId,
                g_currentMission.environment.currentMonotonicDay) }
            for _, worker in ipairs(roster) do
                local spraying
                if worker:hasCertification(cert) then
                    spraying = "certified"
                elseif worker.trainingCert == cert then
                    spraying = string.format("booked (%d course day(s) left%s, assessment day %d)",
                        worker.courseDaysLeft, worker.trainingDay ~= nil and (", next day " .. worker.trainingDay) or "",
                        worker.assessmentDay)
                elseif TheContractorTraining.isRetake(worker, cert) then
                    spraying = "failed, retake due"
                else
                    spraying = TheContractorTraining.isReady(worker, cert) and "not certified, ready" or
                        "not certified, not ready"
                end

                local extras = {}
                if worker.declinedRequests > 0 then
                    table.insert(extras, string.format("%d declined request(s)", worker.declinedRequests))
                end
                if worker:hasHolidayBooked() then
                    table.insert(extras, string.format("holiday days %d-%d", worker.holidayStartDay,
                        worker:getHolidayEndDay()))
                end
                -- 089.
                local holidayRequest = TheContractorHolidays.findRequest(farmId, worker.id)
                if holidayRequest ~= nil then
                    table.insert(extras, string.format("holiday asked for days %d-%d", holidayRequest.payload.startDay,
                        TheContractorHolidays.getRequestEndDay(holidayRequest)))
                end
                if worker.holidayDeclines > 0 then
                    table.insert(extras, string.format("%d holiday refusal(s) this year", worker.holidayDeclines))
                end
                if worker:isLeaving() then
                    table.insert(extras, (worker.isQuitting and "quitting " or "retiring ") ..
                        TCCalendar.formatPeriodIndex(worker.leavesAtPeriod))
                end
                -- 201.
                if TheContractorStaff.isTemp(worker) then
                    table.insert(extras, string.format("agency temp until %s%s",
                        TCCalendar.formatDay(worker.agency.lastDay or 0), worker.agency.permanentSalary ~= nil and
                        string.format(", then staying on at %.0f", worker.agency.permanentSalary) or ""))
                end

                table.insert(lines, string.format("#%d %s - %s, age %d, morale %.0f (%s), crop care %d, spraying: %s%s",
                    worker.id, worker.name, worker.status, worker.age, worker.morale,
                    TheContractorMorale.getBand(worker.morale), worker:getSkill("cropCare"), spraying,
                    #extras > 0 and ("; " .. table.concat(extras, "; ")) or ""))
            end
            return table.concat(lines, "\n")
        end,
    })

    TCConsole.register("worker", "pool", {
        description = "Candidates you can hire: id, speed, salary, tractors, skills (and how long one kept for you stays)",
        serverOnly = false,
        run = function(farmId, args)
            local pool = g_currentMission.TheContractor.Staff:getCandidatePool(farmId)
            if #pool == 0 then
                return "Staff pool is empty."
            end
            table.sort(pool, function(a, b)
                return a.id < b.id
            end)

            local lines = {}
            for _, candidate in ipairs(pool) do
                local line = string.format("#%d %s - speed %d, salary %.0f, tractors: %s, skills: %s",
                    candidate.id, candidate.name, candidate.workSpeed, candidate.salary,
                    TheContractorStaff.formatTierCapability(candidate.tierCapability),
                    TheContractorStaff.formatSkills(candidate.skills))
                -- 171: kept for this farm by the show's careers stand.
                if candidate.keptForFarmId ~= nil then
                    line = line .. string.format(" (from the show's careers stand, until %s)",
                        TCCalendar.formatDay(candidate.keptUntilDay or 0))
                end
                table.insert(lines, line)
            end
            return table.concat(lines, "\n")
        end,
    })

    TCConsole.register("worker", "hire", {
        args = "<candidate>",
        description = "Hire a candidate from the pool",
        run = function(farmId, args)
            local candidate, problem = TCConsole.findPerson(
                g_currentMission.TheContractor.Staff:getCandidatePool(farmId), args[1], "candidate")
            if candidate == nil then
                return problem or false
            end

            g_currentMission.TheContractor.Staff:hireWorker(farmId, candidate.id)
            return string.format("Hiring %s (#%d) for farm %d", candidate.name, candidate.id, farmId)
        end,
    })

    TCConsole.register("worker", "retire", {
        args = "<worker> [noticeMonths=6, 0=now]",
        description = "Make a worker hand in their retirement notice",
        run = function(farmId, args)
            local worker, problem = TCConsole.findWorker(farmId, args[1])
            if worker == nil then
                return problem or false
            end
            local noticeMonths = TCConsole.toCount(args[2], TheContractorStaff.RETIREMENT_NOTICE_MONTHS)
            if noticeMonths == nil then
                return false
            end
            if worker:isLeaving() then
                return string.format("%s is already leaving (%s)", worker.name,
                    TCCalendar.formatPeriodIndex(worker.leavesAtPeriod))
            end
            -- 201.
            if TheContractorStaff.isTemp(worker) then
                return string.format("%s is a temp: they go back to the agency after %s", worker.name,
                    TCCalendar.formatDay(worker.agency.lastDay or 0))
            end

            g_currentMission.TheContractor.Staff:announceLeaving(farmId, worker.id, noticeMonths, false)
            return string.format("%s handed in their notice (%d month(s))", worker.name, noticeMonths)
        end,
    })

    -- 066: the Staff tab's Edit, name only. Everything after the worker is
    -- the new name, so it can have spaces.
    TCConsole.register("worker", "rename", {
        args = "<worker> <new name>",
        description = "Rename a hired worker (look and gender are on the Staff tab's Edit)",
        run = function(farmId, args)
            local worker, problem = TCConsole.findWorker(farmId, args[1])
            if worker == nil then
                return problem or false
            end
            local words = {}
            for i = 2, #args do
                table.insert(words, args[i])
            end
            if #words == 0 then
                return false
            end

            local oldName = worker.name
            problem = g_currentMission.TheContractor.Staff:editWorker(farmId, worker.id, table.concat(words, " "),
                worker.gender, worker.appearance)
            if problem ~= nil then
                return "Error: " .. problem
            end
            return string.format("%s (#%d) is now %s", oldName, worker.id, worker.name)
        end,
    })

    -- 055: through the normal path, so the H&S programme's shorter spells
    -- and the no-programme inspection roll both apply.
    TCConsole.register("debug", "sick", {
        args = "<worker> [inspect]",
        description = "Make a worker fall sick now; inspect forces an H&S inspection if you have no programme",
        run = function(farmId, args)
            local worker, problem = TCConsole.findWorker(farmId, args[1])
            if worker == nil then
                return problem or false
            end
            if args[2] ~= nil and string.lower(args[2]) ~= "inspect" then
                return false
            end
            if worker.status == TheContractorWorker.STATUS.SICK or worker.pendingSickDays > 0 then
                return string.format("%s is already sick", worker.name)
            end
            if worker.status == TheContractorWorker.STATUS.HOLIDAY then
                return string.format("%s is on holiday", worker.name)
            end
            if TheContractorStaff.isTemp(worker) then
                return string.format("%s is an agency temp: temps don't fall sick", worker.name)
            end

            local tc = g_currentMission.TheContractor
            tc.Staff:makeWorkerSick(farmId, worker, args[2] ~= nil)

            local days = worker.pendingSickDays > 0 and worker.pendingSickDays or worker.sickDaysRemaining
            return string.format("%s is off sick for %d day(s)%s (H&S programme %s)", worker.name, days,
                worker.pendingSickDays > 0 and " once back from their job" or "",
                tc.HealthSafety:isActive(farmId) and "active" or "not active - see the log for the inspection roll")
        end,
    })

    -- 215: a worker's progress towards each next point, and setting one.
    TCConsole.registerHint("stat", "workSpeed, a tractor size (" .. table.concat(TheContractorWorker.TIERS, ", ") ..
        ") or a skill (" .. table.concat(TheContractorWorker.SKILLS, ", ") .. ")")
    TCConsole.register("debug", "progress", {
        args = "<worker> [stat] [percent]",
        description = "Show a worker's progress towards each stat's next point, or set one stat's (0-99)",
        run = function(farmId, args)
            local worker, problem = TCConsole.findWorker(farmId, args[1])
            if worker == nil then
                return problem or false
            end
            local stats = TheContractorWorker.getGrowthStats()
            if args[2] == nil then
                local parts = {}
                for _, stat in ipairs(stats) do
                    local percent = TheContractorStaff.getProgressPercent(worker, stat)
                    table.insert(parts, string.format("%s %d (%s)", stat, worker:getStat(stat),
                        percent ~= nil and percent .. "%" or "max"))
                end
                return string.format("%s, %d potential left: %s", worker.name, worker.growthPotential,
                    table.concat(parts, ", "))
            end

            local stat = nil
            for _, name in ipairs(stats) do
                if string.lower(name) == string.lower(args[2]) then
                    stat = name
                end
            end
            if stat == nil then
                return string.format("Unknown stat %s: use %s", args[2], table.concat(stats, ", "))
            end
            local percent = tonumber(args[3])
            if percent == nil or percent < 0 or percent > 99 then
                return false
            end
            if TheContractorStaff.isTemp(worker) then
                return string.format("%s is an agency temp: temps don't build up progress", worker.name)
            end
            if TheContractorStaff.getProgressPercent(worker, stat) == nil then
                return string.format("%s's %s is at its maximum", worker.name, stat)
            end
            local tc = g_currentMission.TheContractor
            worker:setGrowthProgress(stat, percent / 100)
            tc.Staff:sendGrowthProgress(farmId, worker)
            return string.format("%s's %s progress set to %d%%", worker.name, stat, percent)
        end,
    })
end
