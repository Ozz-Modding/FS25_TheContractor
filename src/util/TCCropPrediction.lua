-- Crop maturity prediction (010). Pure calculation, no farm-scoped state of
-- its own, so it lives here as a stateless util rather than under
-- src/business/ — nothing to persist, nothing to broadcast.
--
-- The base game only ever checks *current* growth state
-- (FruitTypeDesc:getIsHarvestReady(field:getFieldState().growthState)) —
-- there's no vanilla API for "when will this field be ready." Growth under
-- seasonal rules advances once per MessageType.PERIOD_CHANGED, deterministically,
-- via each fruit's per-period growthMapping table (growth/GrowthSystem.lua
-- setMonthEngineState: the period that just ended applies its own
-- growthMapping right as the new period begins) — so walking that table
-- forward from the field's live growth state is a legitimate estimate. But
-- it is only an estimate: player action (mowing, destruction, weeds) can
-- invalidate it. Its days come from TCCalendar, so a days-per-period change
-- already planned is allowed for, and 160 moves a job's dates if one's
-- planned later. Callers (011) must re-validate against live field state at
-- job generation time, and again at allocation time, not just cache this
-- result.

TCCropPrediction = {}

-- Safety cap on the forward walk. If a crop doesn't reach a harvest-ready
-- state within two in-game years of periods, treat it as unpredictable
-- rather than looping (e.g. a fruit type with a growthMapping that never
-- reaches its harvest-ready range from the current state).
TCCropPrediction.MAX_PERIODS_TO_WALK = 24

-- Whether a growth state is ripe for a harvest job: harvest-ready, or (as
-- vanilla's HarvestMission.isAvailableForField takes it) still to have its
-- foliage removed first (sugar beet, potatoes: getIsPreparable). Such a
-- crop never reaches "ready" by growing, only by being topped.
function TCCropPrediction.isHarvestReadyState(fruitType, growthState)
    if fruitType == nil or growthState == nil then
        return false
    end
    if fruitType:getIsHarvestReady(growthState) then
        return true
    end
    return fruitType.getIsPreparable ~= nil and fruitType:getIsPreparable(growthState) == true
end

-- Returns { period, dayInPeriod, absoluteDay } estimating when `field`'s
-- current crop will become harvest ready, or nil if that can't be
-- predicted: no active crop, already harvest ready now, growth isn't
-- running under seasonal rules (GrowthMode.DAILY/DISABLED have no
-- per-period mapping table to walk), or the walk hits
-- MAX_PERIODS_TO_WALK without reaching a harvest-ready state.
function TCCropPrediction.getEstimatedHarvestReadyDate(field)
    if field == nil then
        return nil
    end

    if g_currentMission.missionInfo.growthMode ~= GrowthMode.SEASONAL then
        return nil
    end

    local fieldState = field:getFieldState()
    if fieldState == nil or fieldState.fruitTypeIndex == FruitType.UNKNOWN then
        return nil
    end

    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
    if fruitType == nil then
        return nil
    end

    local growthData = fruitType:getSeasonalGrowthData()
    if growthData == nil then
        return nil
    end

    if TCCropPrediction.isHarvestReadyState(fruitType, fieldState.growthState) then
        return nil
    end

    local environment = g_currentMission.environment
    local periodIndex = TCCalendar.getPeriodIndex()

    local walkPeriod = environment.currentPeriod
    local state = fieldState.growthState

    for periodsWalked = 1, TCCropPrediction.MAX_PERIODS_TO_WALK do
        local periodInfo = growthData.periods[walkPeriod]
        if periodInfo == nil or periodInfo.growthMapping == nil then
            return nil
        end

        local nextState = periodInfo.growthMapping[state]
        if nextState == nil then
            return nil
        end

        state = nextState
        walkPeriod = walkPeriod % Environment.PERIODS_IN_YEAR + 1

        if TCCropPrediction.isHarvestReadyState(fruitType, state) then
            return {
                period = walkPeriod,
                dayInPeriod = 1,
                absoluteDay = TCCalendar.getMonotonicDay(periodIndex + periodsWalked, 1),
            }
        end
    end

    return nil
end

-- Whether the field's current crop will be harvest-ready on a given
-- absolute (monotonic) day — used to check a job's deadline doesn't land
-- after its crop has moved on (withered, or regrown past ready). Same
-- growth-mapping walk as getEstimatedHarvestReadyDate, stepped day by day
-- so period boundaries land exactly where the base game applies them (on
-- the first day of each new period, using the mapping of the period that
-- just ended). Conservative: anything it can't predict comes back false.
-- isReady(fruitType, growthState) is what counts as ready, by default
-- isHarvestReadyState (275: a crop still to be chopped is ready earlier).
function TCCropPrediction.isHarvestReadyOnDay(field, absoluteDay, isReady)
    isReady = isReady or TCCropPrediction.isHarvestReadyState
    local fieldState = field ~= nil and field:getFieldState() or nil
    if fieldState == nil or fieldState.fruitTypeIndex == FruitType.UNKNOWN then
        return false
    end

    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
    if fruitType == nil then
        return false
    end

    local today = g_currentMission.environment.currentMonotonicDay
    local state = fieldState.growthState

    if absoluteDay <= today then
        return isReady(fruitType, state)
    end

    local growthMode = g_currentMission.missionInfo.growthMode
    if growthMode == GrowthMode.DISABLED then
        return isReady(fruitType, state)
    elseif growthMode ~= GrowthMode.SEASONAL then
        return false
    end

    local growthData = fruitType:getSeasonalGrowthData()
    if growthData == nil then
        return false
    end

    -- Each month that ends before the day applies its own mapping, as the
    -- next begins: a walk by month, not by day (204's own jobs ask about
    -- every day of a year ahead).
    local todayPeriodIndex = TCCalendar.getDayInfo(today)
    local targetPeriodIndex = TCCalendar.getDayInfo(absoluteDay)
    for periodIndex = todayPeriodIndex, targetPeriodIndex - 1 do
        local period = (periodIndex - 1) % Environment.PERIODS_IN_YEAR + 1
        local periodInfo = growthData.periods[period]
        local nextState = periodInfo ~= nil and periodInfo.growthMapping ~= nil and periodInfo.growthMapping[state] or nil
        if nextState == nil then
            return false
        end
        state = nextState
    end

    return isReady(fruitType, state)
end
