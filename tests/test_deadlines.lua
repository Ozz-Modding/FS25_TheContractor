-- 283: how long a customer's field job is given, by the month's length: past
-- what counts as urgent (214) up to about half the month, but for the rush
-- jobs; short months and same-month jobs keep the few days they had.

local TODAY = 40

local function setup(daysPerPeriod)
    local world = stubs.install()
    Environment = { PERIODS_IN_YEAR = 12 }
    Season = { SPRING = 0, SUMMER = 1, AUTUMN = 2, WINTER = 3 }
    world:load("src/business/Quotes.lua")
    world:load("src/business/JobGeneration.lua")
    g_currentMission.environment = { currentMonotonicDay = TODAY, currentYear = 1, currentPeriod = 4,
        currentDayInPeriod = 1, daysPerPeriod = daysPerPeriod, plannedDaysPerPeriod = daysPerPeriod,
        currentHour = 8 }
    -- Doable however far ahead, unless a test says otherwise.
    TheContractorJobGeneration.isDoableOnDay = function(_, _, _, day)
        return world.lastDoable == nil or day <= world.lastDoable
    end
    return world
end

-- math.random with the rush roll fixed and every other roll at its low or
-- high end.
local function withRolls(isRush, isHigh, callback)
    local random = math.random
    math.random = function(low, high)
        if low == 1 and high == 100 then
            return isRush and 1 or 100
        end
        return isHigh and high or low
    end
    local result = callback()
    math.random = random
    return result
end

local function getDaysGiven(isRush, isHigh, sameMonth)
    return withRolls(isRush, isHigh, function()
        return TheContractorJobGeneration:getDeadlineDay({}, TheContractorJobGeneration.JOB_TYPES.plow, sameMonth)
    end) - TODAY
end

local function isUrgent(daysGiven, daysPerPeriod)
    return #TheContractorQuotes.getUrgency({ deadlineDay = TODAY + daysGiven }, TODAY, daysPerPeriod) > 0
end

test("short months keep their few days, whatever the rush roll", function()
    for daysPerPeriod = 1, 2 do
        setup(daysPerPeriod)
        for _, isRush in ipairs({ true, false }) do
            assertEquals(getDaysGiven(isRush, false), 0)
            assertEquals(getDaysGiven(isRush, true), TheContractorJobGeneration.MAX_EXTRA_DAYS)
        end
    end
end)

test("longer months: an ordinary job is never urgent, a rush one always is, whatever the hour", function()
    for daysPerPeriod = 3, 28 do
        setup(daysPerPeriod)
        for _, hour in ipairs({ 8, 22 }) do
            g_currentMission.environment.currentHour = hour
            for _, isHigh in ipairs({ true, false }) do
                local label = daysPerPeriod .. " days, hour " .. hour
                assertEquals(isUrgent(getDaysGiven(false, isHigh), daysPerPeriod), false, label)
                assertEquals(isUrgent(getDaysGiven(true, isHigh), daysPerPeriod), true, label .. ", rush")
            end
        end
    end
end)

test("the time given grows with the month", function()
    setup(5)
    assertEquals(getDaysGiven(false, false), 2)
    assertEquals(getDaysGiven(false, true), 3)
    setup(28)
    assertEquals(getDaysGiven(false, false), 8)
    assertEquals(getDaysGiven(false, true), 15)
end)

test("the crop or season still cuts it short, which makes it urgent", function()
    local world = setup(28)
    world.lastDoable = TODAY + 3
    local daysGiven = getDaysGiven(false, true)
    assertEquals(daysGiven, 3)
    assertTrue(isUrgent(daysGiven, 28))
end)

test("a same-month job stays a hurried one", function()
    setup(28)
    assertEquals(getDaysGiven(false, true, true), TheContractorJobGeneration.MAX_EXTRA_DAYS)
end)
