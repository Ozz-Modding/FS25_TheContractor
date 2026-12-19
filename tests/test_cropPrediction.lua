-- 010's harvest-ready walk, stepped month by month (204's own jobs ask
-- about every day of a year ahead): each month that ends before the day
-- applies its own growth mapping, and a crop that moves on past ripe stops
-- being ready.

local TODAY = 100

local function setup(state, preparable)
    local world = stubs.install()
    Environment = { PERIODS_IN_YEAR = 12 }
    GrowthMode = { DAILY = 1, SEASONAL = 2, DISABLED = 3 }
    FruitType = { UNKNOWN = 0 }
    -- Three days a month; today is the 2nd of month 5 (days 100 and 101),
    -- month 6 is days 102-104, month 7 105-107, month 8 from 108.
    g_currentMission.environment = {
        currentYear = 1,
        currentPeriod = 5,
        currentDayInPeriod = 2,
        daysPerPeriod = 3,
        plannedDaysPerPeriod = 3,
        currentMonotonicDay = TODAY,
    }
    g_currentMission.missionInfo.growthMode = GrowthMode.SEASONAL
    -- Ripe at 3: month 5 ripens it, 6 keeps it, 7 cuts it back.
    local crop = {
        index = 1,
        getIsHarvestReady = function(_, growthState) return growthState == 3 end,
        -- Sugar beet's and potatoes' foliage state (vanilla's "Remove
        -- Foliage"), ripe before it's ever "ready": topping makes it so.
        getIsPreparable = function(_, growthState) return preparable == growthState end,
        getSeasonalGrowthData = function()
            return {
                periods = {
                    [5] = { growthMapping = { [1] = 2, [2] = 3, [3] = 3 } },
                    [6] = { growthMapping = { [1] = 1, [2] = 2, [3] = 3 } },
                    [7] = { growthMapping = { [1] = 1, [2] = 2, [3] = 1 } },
                },
            }
        end,
    }
    g_fruitTypeManager = { getFruitTypeByIndex = function(_, index) return index == 1 and crop or nil end }
    world:load("src/util/TCCropPrediction.lua")
    return {
        getFieldState = function() return { fruitTypeIndex = 1, growthState = state } end,
    }
end

test("ripe from the month after the one that ripens it, until a month cuts it back", function()
    local field = setup(2)
    assertTrue(not TCCropPrediction.isHarvestReadyOnDay(field, TODAY), "growing today")
    assertTrue(not TCCropPrediction.isHarvestReadyOnDay(field, TODAY + 1), "still this month")
    assertTrue(TCCropPrediction.isHarvestReadyOnDay(field, 102), "month 6's first day")
    assertTrue(TCCropPrediction.isHarvestReadyOnDay(field, 104), "month 6's last")
    assertTrue(TCCropPrediction.isHarvestReadyOnDay(field, 107), "month 6 kept it")
    assertTrue(not TCCropPrediction.isHarvestReadyOnDay(field, 108), "month 7 cut it back")
end)

test("a month with no mapping for the crop's state can't be predicted", function()
    local field = setup(2)
    assertTrue(not TCCropPrediction.isHarvestReadyOnDay(field, 120), "month 8 has none")
end)

test("today's answer is the field as it is", function()
    local field = setup(3)
    assertTrue(TCCropPrediction.isHarvestReadyOnDay(field, TODAY), "ripe now")
    assertTrue(TCCropPrediction.isHarvestReadyOnDay(field, 102), "month 5 keeps it")
end)

test("a crop still to have its foliage removed is ready for harvest", function()
    local field = setup(2, 2)
    assertTrue(TCCropPrediction.isHarvestReadyOnDay(field, TODAY), "topping state today")
    assertEquals(nil, TCCropPrediction.getEstimatedHarvestReadyDate(field), "no wait to predict")
end)

test("a crop that grows into its foliage state is predicted ready then", function()
    local field = setup(1, 2)
    local prediction = TCCropPrediction.getEstimatedHarvestReadyDate(field)
    assertEquals(102, prediction and prediction.absoluteDay, "month 5 grows it to its foliage state")
end)
