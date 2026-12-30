-- 277: customers' tillage stops in a winter that freezes: which months, only
-- with seasonal growth, a winter the player sees and a map that has snow;
-- the farm's own fields and the farmers' outings; the winter rates.

-- One-day months: day 10 is in period 10, the first of winter.
local AUTUMN, EARLY_WINTER, MID_WINTER, LATE_WINTER, SPRING = 9, 10, 11, 12, 13

local function setToday(day)
    local environment = g_currentMission.environment
    environment.currentMonotonicDay = day
    environment.currentPeriod = (day - 1) % 12 + 1
end

local function setup()
    local world = stubs.install()
    Environment = { PERIODS_IN_YEAR = 12 }
    Season = { SPRING = 1, SUMMER = 2, AUTUMN = 3, WINTER = 4 }
    SeasonPeriod = { EARLY_SPRING = 1, MID_SPRING = 2 }
    GrowthMode = { SEASONAL = 1, DAILY = 2, DISABLED = 3 }
    WeatherType = { SNOW = 5 }
    world:load("src/business/JobGeneration.lua")
    g_currentMission.missionInfo.growthMode = GrowthMode.SEASONAL
    g_currentMission.environment = { currentMonotonicDay = AUTUMN, currentYear = 1, currentPeriod = AUTUMN,
        currentDayInPeriod = 1, daysPerPeriod = 1, plannedDaysPerPeriod = 1, currentHour = 8,
        visualPeriodLocked = false, currentVisualSeason = Season.AUTUMN,
        weather = { typeToWeatherObject = { [Season.WINTER] = { [WeatherType.SNOW] = {} } } } }
    return world, g_currentMission.environment
end

local function isDoable(jobType, day)
    return TheContractorJobGeneration:isDoableOnDay({}, TheContractorJobGeneration.JOB_TYPES[jobType], day)
end

test("cultivating's out all winter, plowing after its first month", function()
    setup()
    for day, expected in pairs({ [AUTUMN] = { true, true }, [EARLY_WINTER] = { false, true },
            [MID_WINTER] = { false, false }, [LATE_WINTER] = { false, false }, [SPRING] = { true, true } }) do
        assertEquals(isDoable("cultivate", day), expected[1], "cultivate, day " .. day)
        assertEquals(isDoable("plow", day), expected[2], "plow, day " .. day)
    end
end)

test("an autumn offer's due before the ground freezes, and none's made once it has", function()
    setup()
    local generation, types = TheContractorJobGeneration, TheContractorJobGeneration.JOB_TYPES
    assertEquals(generation:getLastDoableDay({}, types.cultivate, AUTUMN, AUTUMN + 5), AUTUMN)
    assertEquals(generation:getLastDoableDay({}, types.plow, AUTUMN, AUTUMN + 5), EARLY_WINTER)
    setToday(MID_WINTER)
    assertEquals(generation:getDeadlineDay({}, types.cultivate), nil)
    assertEquals(generation:getDeadlineDay({}, types.plow), nil)
end)

test("no frozen winter: tillage goes on, other work's own seasons don't change", function()
    local cases = {
        daily = function() g_currentMission.missionInfo.growthMode = GrowthMode.DAILY end,
        paused = function() g_currentMission.missionInfo.growthMode = GrowthMode.DISABLED end,
        lockedToSummer = function(environment)
            environment.visualPeriodLocked, environment.currentVisualSeason = true, Season.SUMMER
        end,
        noSnowOnMap = function(environment) environment.weather.typeToWeatherObject[Season.WINTER] = {} end,
        noWinterWeather = function(environment) environment.weather.typeToWeatherObject = {} end,
    }
    for name, change in pairs(cases) do
        local _, environment = setup()
        change(environment)
        assertTrue(isDoable("cultivate", MID_WINTER), name)
        assertTrue(isDoable("plow", MID_WINTER), name)
        assertEquals(isDoable("lime", MID_WINTER), false, name)
    end
end)

test("visuals locked to winter: only the calendar's winter is out", function()
    local _, environment = setup()
    environment.visualPeriodLocked, environment.currentVisualSeason = true, Season.WINTER
    assertTrue(isDoable("cultivate", AUTUMN))
    assertEquals(isDoable("cultivate", MID_WINTER), false)
end)

test("the farm's own field can be tilled all winter", function()
    local world = setup()
    world:load("src/util/TCOwnFieldJobs.lua")
    setToday(MID_WINTER)
    TCOwnFieldJobs.getLastBookableDay = function() return MID_WINTER + 5 end
    g_currentMission.TheContractor.JobGeneration = TheContractorJobGeneration
    for _, jobType in ipairs({ "cultivate", "plow" }) do
        local days = TCOwnFieldJobs.getDays({}, TheContractorJobGeneration.JOB_TYPES[jobType])
        assertEquals(days.firstDay, MID_WINTER)
        assertEquals(days.lastDay, MID_WINTER + 5)
    end
end)

test("a farmer keeps tillage that was let go till the ground thaws", function()
    local world = setup()
    world:load("src/business/FarmersAtWork.lua")
    TCShelter = { isWet = false }
    TheContractorJobGeneration.refreshFieldStates = function() end
    TheContractorFarmersAtWork.isRejectedOver = function() return false end
    g_fieldManager = { getFields = function() return {} end, getFieldById = function() return {} end }
    g_currentMission.TheContractor.Jobs = { isFieldProtected = function() return false end }
    local atWork = TheContractorFarmersAtWork.new()
    atWork.rejected = { { fieldId = 1, work = "cultivate", months = 0 }, { fieldId = 2, work = "plow", months = 0 } }
    local function getCount(day)
        setToday(day)
        return #atWork:getChoices(function() return 1 end)
    end
    assertEquals(getCount(AUTUMN), 2)
    assertEquals(getCount(EARLY_WINTER), 1)
    assertEquals(getCount(MID_WINTER), 0)
    assertEquals(#atWork.rejected, 2, "kept, not forgotten")
    assertEquals(getCount(SPRING), 2)
end)

test("favours, pallets and materials come up more often in winter", function()
    local world = setup()
    world:load("src/business/FarmerFavours.lua")
    world:load("src/business/YardPallets.lua")
    world:load("src/business/Materials.lua")
    TCADSRepairContracts = { hasTargets = function() return true end, getStockParts = function() return { {} } end }
    for _, class in ipairs({ TheContractorFarmerFavours, TheContractorYardPallets, TheContractorMaterials }) do
        setToday(AUTUMN)
        assertNear(class.getRate(1), class.RATE_PER_PERIOD, 1e-9)
        setToday(MID_WINTER)
        assertNear(class.getRate(1), class.RATE_PER_PERIOD * class.WINTER_FACTOR, 1e-9)
    end
end)
