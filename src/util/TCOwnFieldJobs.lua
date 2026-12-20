-- 203: jobs on the farm's own field. The player picks one of their fields
-- and a job it can take, today or (a harvest of a crop still growing) once
-- it's ripe, and a deadline, and gets a job that's already accepted, for
-- nobody: no price, customer, reputation, relationship, claim, quality
-- score or random event (TheContractorJobs:completeJob/missJob), allocated
-- like any other. It's a property of the job (job.ownField), not a job type
-- of its own: an own-field harvest is a harvest.
--
-- What changes on the farm's own field, and where:
--   - nothing's done to the field at allocation, only a baseline measured
--     (TCFieldPreparation.prepareOwnField), and it isn't finished off after
--     (finishField), nor are its bales taken (clearUpAfterJob)
--   - a hired crew's harvest is carted to the farm's own silos, the one
--     the player picked first (TCCropSilo), held when they're all full
--     (TCHaulage.storeOwnCrop, getOwnCropHold); a player's combine is
--     theirs to empty
--   - the road part of the trip out and back is shorter
--     (TheContractorJobs.getTravelFactor)
--   - Precision Farming and Soil & Fertilizer's sprayer controls work as
--     they always do on the farm's land (TCPrecisionFarming,
--     TCSoilFertilizer; 204's posted jobs too), so a spreading job is done
--     once its crew's driven the field (TheContractorJobs.getDoneThreshold)
--   - no contract treatment (204's posted jobs too): it's not a contract's
--     farmland to other mods (TCFieldAccess, so FS25_MoistureSystem leaves
--     the crop's moisture alone) nor on the mission map (TCJobFieldMask, so
--     it grows and takes the combine's rain penalty)
--   - workers grow at the base rate (Staff:rollWorkerGrowth), and it's in
--     the logbook with no reputation, price or customer
--
-- Which jobs: the generated types (JOB_TYPE_KEYS) with field work and
-- equipment, less any marked noOwnField, each by the same rules a
-- customer's field is offered work by (TheContractorJobGeneration.
-- isFieldEligible) except where those assume something laid out for the
-- job: a sow job needs a bare field and the player picks its crop, from
-- those plantable this month; a tedder or bale job (JOB_TYPES'
-- worksWindrow) needs its windrow already lying there. Work vanilla only
-- contracts for at one stage (plough and cultivate after a harvest, lime
-- once it's run out, fertiliser on a growing crop) is offered whenever it
-- would do something (JOB_TYPES' ownFieldRule, OWN_FIELD_RULES): it's the
-- player's field and crop. Its start and deadline are the player's picks,
-- anywhere in the next MAX_MONTHS (getLastBookableDay), from the first day
-- it's doable (isDoableOnDay: in season, a sow job's crop plantable, a
-- harvest's crop predicted ripe, 010) to the last one before it stops
-- being. A start after today is the job's readyDay: not allocated before.
--
-- Made and cancelled through TCOwnFieldJobEvent (a request with a token,
-- answered to the requester alone, as 201's agency does). Every machine can
-- work out the options from its own field state for the menu; the server
-- checks the request again. 204: the same request posts one to the other
-- companies (POST, or CREATE with a price), or takes a post back
-- (WITHDRAW), and (212) calls off a taken post (CALL_OFF) or hands a
-- contractor's copy back (HAND_BACK): see TCOwnJobPosting.

TCOwnFieldJobs = {}

-- How far ahead a job can be booked: this month and the months after it,
-- up to the end of the one before this comes round again (so no month's
-- name stands for two).
TCOwnFieldJobs.MAX_MONTHS = 12

-- Litres of windrow it takes to be worth a tedder or bale job.
TCOwnFieldJobs.MIN_WINDROW_LITERS = 500

-- What a request asks (TCOwnFieldJobEvent).
TCOwnFieldJobs.KIND = {
    CREATE = 1,
    REMOVE = 2,
    -- 204.
    POST = 3,
    WITHDRAW = 4,
    -- 212: the poster calls off a taken post; the contractor hands its
    -- copy back (its own job, so its own farm's request too).
    CALL_OFF = 5,
    HAND_BACK = 6,
}

-- Client: answers to this machine's requests, by token (takeAnswer).
TCOwnFieldJobs.answers = {}
TCOwnFieldJobs.nextToken = 1

function TCOwnFieldJobs.reset()
    TCOwnFieldJobs.answers = {}
    TCOwnFieldJobs.nextToken = 1
end

local function getJobDef(jobType)
    return TheContractorJobGeneration.JOB_TYPES[jobType]
end

-- The job types the farm's own field can have, in JOB_TYPE_KEYS' order.
function TCOwnFieldJobs.getJobTypes()
    local list = {}
    for _, jobType in ipairs(TheContractorJobGeneration.JOB_TYPE_KEYS) do
        local jobDef = getJobDef(jobType)
        if jobDef ~= nil and not jobDef.deliveryOnly and not jobDef.noEquipment and not jobDef.noOwnField and
            not jobDef.workshopJob then
            table.insert(list, jobType)
        end
    end
    return list
end

function TCOwnFieldJobs.isJobType(jobType)
    for _, candidate in ipairs(TCOwnFieldJobs.getJobTypes()) do
        if candidate == jobType then
            return true
        end
    end
    return false
end

-- Why the farm can't have a job on this field, as an l10n key, or nil: it
-- isn't the farm's, or it has a job on it already (any farm's).
function TCOwnFieldJobs.getFieldProblem(farmId, field)
    if field == nil then
        return "tc_ownJob_problemNoField"
    end
    if field:getOwner() ~= farmId then
        return "tc_ownJob_problemNotOwned"
    end
    if g_currentMission.TheContractor.Jobs:hasLiveJob(field:getId()) then
        return "tc_ownJob_problemLiveJob"
    end
    return nil
end

-- The farm's fields that could have a job, by number.
function TCOwnFieldJobs.getFields(farmId)
    local fields = {}
    for _, field in ipairs(g_fieldManager:getFields()) do
        if TCOwnFieldJobs.getFieldProblem(farmId, field) == nil then
            table.insert(fields, field)
        end
    end
    table.sort(fields, function(a, b)
        return a:getId() < b:getId()
    end)
    return fields
end

-- The crops a sow job could sow: every one a sowing machine can sow
-- (allowsSeeding), by fruit type index. Which months it's plantable in is
-- getDays' (isDoableOnDay).
function TCOwnFieldJobs.getSeedableCrops()
    local crops = {}
    for _, fruitType in ipairs(g_fruitTypeManager:getFruitTypes()) do
        if fruitType.allowsSeeding then
            table.insert(crops, fruitType.index)
        end
    end
    return crops
end

-- The last day a job can be booked for (MAX_MONTHS).
function TCOwnFieldJobs.getLastBookableDay()
    local today = g_currentMission.environment.currentMonotonicDay
    local startOfMonth = today - (TCCalendar.getDayInPeriodFromDay(today) - 1)
    return TCCalendar.addMonths(startOfMonth, TCOwnFieldJobs.MAX_MONTHS) - 1
end

-- The windrow a worksWindrow job would work on this field and how many
-- litres of it lie there, or nil: tedding the crop's fresh grass; baling
-- its hay or straw, else (grass) its fresh grass as silage.
function TCOwnFieldJobs.findWindrow(field, jobDef, fruitTypeIndex)
    local candidates = {}
    local grassWindrows = TheContractorJobGeneration.getGrassWindrows(fruitTypeIndex)
    local isGrass = TheContractorJobGeneration.isGrass(fruitTypeIndex)
    local fresh = isGrass and (grassWindrows ~= nil and grassWindrows.fresh or FillType.GRASS_WINDROW) or nil
    if jobDef.worksWindrow == "fresh" then
        table.insert(candidates, fresh)
    else
        table.insert(candidates, TheContractorJobGeneration.getBaleWindrowFillType(fruitTypeIndex))
        table.insert(candidates, fresh)
    end
    for _, fillTypeIndex in ipairs(candidates) do
        local liters = TCFieldPreparation.measureWindrowLiters(field, fillTypeIndex)
        if liters >= TCOwnFieldJobs.MIN_WINDROW_LITERS then
            return fillTypeIndex, liters
        end
    end
    return nil
end

-- The top of a field density map's levels, or nil.
local function getMaxLevel(densityMap)
    local fieldGroundSystem = g_currentMission.fieldGroundSystem
    if fieldGroundSystem == nil or fieldGroundSystem.getMaxValue == nil or densityMap == nil then
        return nil
    end
    return fieldGroundSystem:getMaxValue(densityMap)
end

-- The JOB_TYPES ownFieldRule checks: whether the work would do something on
-- the field as it is now, whatever vanilla's contracts would ask of it. The
-- player can plough a ripe crop in or lime a field that isn't yet out of it.
TCOwnFieldJobs.OWN_FIELD_RULES = {
    -- Any crop or none, unless the ground's already as the job leaves it.
    tillage = function(fieldState, jobDef)
        for _, name in ipairs(jobDef.doneGroundTypes or {}) do
            if FieldGroundType ~= nil and FieldGroundType[name] ~= nil and fieldState.groundType == FieldGroundType[name] then
                return false
            end
        end
        return true
    end,
    -- Where FSDensityMapUtil.updateFertilizerArea raises the spray level:
    -- below its top, not on a ripe crop, and not where a fertiliser's down
    -- already (vanilla's own FertilizeMission check; lime's spray type
    -- doesn't count).
    fertilize = function(fieldState)
        local maxLevel = getMaxLevel(FieldDensityMap ~= nil and FieldDensityMap.SPRAY_LEVEL or nil)
        if maxLevel == nil or fieldState.sprayLevel == nil or fieldState.sprayLevel >= maxLevel then
            return false
        end
        local sprayType = fieldState.sprayType
        if sprayType ~= nil and FieldSprayType ~= nil and sprayType ~= FieldSprayType.NONE and
            sprayType ~= FieldSprayType.LIME then
            return false
        end
        local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
        return fruitType == nil or fieldState.growthState == nil or not fruitType:getIsHarvestReady(fieldState.growthState)
    end,
    -- Where FSDensityMapUtil.updateLimeArea raises the lime level: below its
    -- top, on bare ground, a crop just sown or one cut (or withered), never
    -- a growing or ripe one. A crop that grows on before the job's done
    -- (cut grass regrowing) stops it being doable: the player's call.
    lime = function(fieldState)
        local maxLevel = getMaxLevel(FieldDensityMap ~= nil and FieldDensityMap.LIME_LEVEL or nil)
        if maxLevel == nil or fieldState.limeLevel == nil or fieldState.limeLevel >= maxLevel then
            return false
        end
        local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
        local growthState = fieldState.growthState
        if fruitType == nil or growthState == nil or growthState <= 1 then
            return true
        end
        return fruitType.maxHarvestingGrowthState ~= nil and growthState > fruitType.maxHarvestingGrowthState
    end,
    -- 209: a crop just sown that the player's seeder marked as needing
    -- rolling (the roller level above 0). Nothing's set up on the farm's own
    -- field, so the level's read here, unlike a customer's.
    roll = function(fieldState)
        return fieldState.rollerLevel ~= nil and fieldState.rollerLevel > 0 and
            TheContractorJobGeneration.needsRolling(fieldState)
    end,
    -- 209: stubble or a catch crop a mulcher would work, not mulched since
    -- the last harvest (the stubble-shred level 0).
    mulch = function(fieldState)
        return fieldState.stubbleShredLevel == 0 and TheContractorJobGeneration.needsMulching(fieldState)
    end,
}

-- Whether the field can have a job of this type now, by the rules above.
-- For a worksWindrow type also the windrow it would work.
local function getEligibility(farmId, field, jobDef)
    if TheContractorJobGeneration.getTypeRejection(farmId, jobDef) ~= nil then
        return false
    end
    local fieldState = field:getFieldState()
    if fieldState == nil or not fieldState.isValid then
        return false
    end
    if jobDef.recordsPlannedCrop then
        return fieldState.fruitTypeIndex == FruitType.UNKNOWN
    end
    if jobDef.worksWindrow ~= nil then
        if fieldState.fruitTypeIndex == FruitType.UNKNOWN then
            return false
        end
        if jobDef.worksWindrow == "fresh" and not TheContractorJobGeneration.isGrass(fieldState.fruitTypeIndex) then
            return false
        end
        local windrow = TCOwnFieldJobs.findWindrow(field, jobDef, fieldState.fruitTypeIndex)
        return windrow ~= nil, windrow
    end
    local rule = jobDef.ownFieldRule ~= nil and TCOwnFieldJobs.OWN_FIELD_RULES[jobDef.ownFieldRule] or nil
    if rule ~= nil then
        return rule(fieldState, jobDef)
    end
    return TheContractorJobGeneration.isFieldEligible(field, jobDef)
end

-- The days a job of this type could be done on: { readyDay (firstDay if
-- it's after today, else nil), firstDay, lastDay, defaultDay (a deadline
-- for a start on firstDay) }, or nil if it's doable on none before
-- getLastBookableDay. Its start and deadline are picked from firstDay to
-- lastDay. fruitTypeIndex: a sow job's crop.
function TCOwnFieldJobs.getDays(field, jobDef, fruitTypeIndex)
    local jobGeneration = g_currentMission.TheContractor.JobGeneration
    local workStart = jobGeneration:getWorkWindowStart(field, jobDef)
    if workStart == nil then
        return nil
    end
    local today = g_currentMission.environment.currentMonotonicDay
    local cap = TCOwnFieldJobs.getLastBookableDay()
    local firstDay = nil
    for day = math.max(today, workStart), cap do
        if jobGeneration:isDoableOnDay(field, jobDef, day, fruitTypeIndex) then
            firstDay = day
            break
        end
    end
    if firstDay == nil then
        return nil
    end
    local lastDay = jobGeneration:getLastDoableDay(field, jobDef, firstDay, cap, fruitTypeIndex)
    return {
        readyDay = firstDay > today and firstDay or nil,
        firstDay = firstDay,
        lastDay = lastDay,
        defaultDay = TCOwnFieldJobs.getDefaultDeadline(firstDay, lastDay),
    }
end

-- The deadline offered first for a start on this day.
function TCOwnFieldJobs.getDefaultDeadline(startDay, lastDay)
    return math.min(lastDay, startDay + TheContractorJobGeneration.MAX_EXTRA_DAYS)
end

-- Vanilla only refreshes an owned field's cached state for its own NPC
-- work, which never comes to it.
local function refreshFieldState(field)
    TCPrecisionFarming.updateFieldState(field)
end

-- Every job this field could have now: { jobType, fruitTypeIndex (the
-- crop it records), windrowFillTypeIndex (worksWindrow), days (getDays) },
-- and for a sow job `crops` instead of days: { fruitTypeIndex, days }...
-- for every crop it could sow. Empty for a field the farm can't have a
-- job on (getFieldProblem).
function TCOwnFieldJobs.getOptions(farmId, field)
    local options = {}
    if TCOwnFieldJobs.getFieldProblem(farmId, field) ~= nil then
        return options
    end
    refreshFieldState(field)
    local today = g_currentMission.environment.currentMonotonicDay
    for _, jobType in ipairs(TCOwnFieldJobs.getJobTypes()) do
        local jobDef = getJobDef(jobType)
        local eligible, windrowFillTypeIndex = getEligibility(farmId, field, jobDef)
        if eligible then
            if jobDef.recordsPlannedCrop then
                local crops = {}
                for _, fruitTypeIndex in ipairs(TCOwnFieldJobs.getSeedableCrops()) do
                    local days = TCOwnFieldJobs.getDays(field, jobDef, fruitTypeIndex)
                    if days ~= nil then
                        table.insert(crops, { fruitTypeIndex = fruitTypeIndex, days = days })
                    end
                end
                if #crops > 0 then
                    table.insert(options, { jobType = jobType, crops = crops })
                end
            else
                local days = TCOwnFieldJobs.getDays(field, jobDef)
                if days ~= nil then
                    table.insert(options, {
                        jobType = jobType,
                        fruitTypeIndex = TheContractorJobGeneration.getFruitTypeIndexByName(
                            TheContractorJobGeneration.getRecordedFruitTypeName(field, jobDef)),
                        windrowFillTypeIndex = windrowFillTypeIndex,
                        days = days,
                    })
                end
            end
        end
    end
    return options
end

-- One job this field could have: the option (as getOptions gives it, a sow
-- job's for its crop: fruitTypeIndex and days) or nil.
function TCOwnFieldJobs.getOption(farmId, field, jobType, fruitTypeIndex)
    for _, option in ipairs(TCOwnFieldJobs.getOptions(farmId, field)) do
        if option.jobType == jobType then
            if option.crops == nil then
                return option
            end
            for _, crop in ipairs(option.crops) do
                if crop.fruitTypeIndex == fruitTypeIndex then
                    return { jobType = jobType, fruitTypeIndex = crop.fruitTypeIndex, days = crop.days }
                end
            end
            return nil
        end
    end
    return nil
end

-- Why a request for this job can't be had, as an l10n key, or nil, the
-- option it's for (getOption) and its start (startDay, or nil for the
-- first day it's doable).
function TCOwnFieldJobs.getRequestProblem(farmId, fieldId, jobType, fruitTypeName, deadlineDay, startDay)
    local tc = g_currentMission.TheContractor
    if not tc.Company:hasCompany(farmId) then
        return "tc_ownJob_problemNoCompany"
    end
    local field = g_fieldManager:getFieldById(fieldId)
    local fieldProblem = TCOwnFieldJobs.getFieldProblem(farmId, field)
    if fieldProblem ~= nil then
        return fieldProblem
    end
    if not TCOwnFieldJobs.isJobType(jobType) then
        return "tc_ownJob_problemNotNow"
    end
    local fruitTypeIndex = TheContractorJobGeneration.getFruitTypeIndexByName(fruitTypeName)
    local option = TCOwnFieldJobs.getOption(farmId, field, jobType, fruitTypeIndex)
    if option == nil then
        return "tc_ownJob_problemNotNow"
    end
    if deadlineDay == nil or deadlineDay < option.days.firstDay or deadlineDay > option.days.lastDay then
        return "tc_ownJob_problemDeadline"
    end
    startDay = startDay or option.days.firstDay
    if startDay < option.days.firstDay or startDay > deadlineDay then
        return "tc_ownJob_problemStart"
    end
    return nil, option, startDay
end

-- Server: makes the job, already accepted. Returns the job, or nil and why
-- not (getRequestProblem's key). fruitTypeName: a sow job's crop.
-- pricePercent (204): posted to the other companies as it's made, at that
-- percentage of the suggested price (TCOwnJobPosting). startDay: the
-- earliest it may be allocated (nil: the first day it's doable).
-- siloObjectId: a harvest's silo, the placeable's network id (TCCropSilo;
-- nil: none picked, so the farm's silos in their usual order).
function TCOwnFieldJobs.create(farmId, fieldId, jobType, fruitTypeName, deadlineDay, pricePercent, startDay,
                               siloObjectId)
    if not g_currentMission:getIsServer() then
        return nil, "tc_ownJob_problemNotNow"
    end
    local problem, option
    problem, option, startDay = TCOwnFieldJobs.getRequestProblem(farmId, fieldId, jobType, fruitTypeName, deadlineDay,
        startDay)
    if problem ~= nil then
        return nil, problem
    end
    local siloProblem, siloUniqueId = TCCropSilo.getRequestProblem(farmId, jobType, option.fruitTypeIndex,
        siloObjectId)
    if siloProblem ~= nil then
        return nil, siloProblem
    end
    local readyDay = startDay > g_currentMission.environment.currentMonotonicDay and startDay or nil
    if pricePercent ~= nil then
        problem = TCOwnJobPosting.getNewPostProblem(farmId, deadlineDay, readyDay)
        if problem == nil and not TCOwnJobPosting.isValidPercent(pricePercent) then
            problem = "tc_postJob_problemPrice"
        end
        if problem ~= nil then
            return nil, problem
        end
    end
    local tc = g_currentMission.TheContractor
    local field = g_fieldManager:getFieldById(fieldId)
    local jobDef = getJobDef(jobType)
    local fruitTypeIndex = option.fruitTypeIndex
    local recordedFruitTypeName = fruitTypeIndex ~= nil and g_fruitTypeManager:getFruitTypeNameByIndex(fruitTypeIndex) or
        nil
    local job = tc.Jobs:createJob(farmId, jobType, fieldId, 1, TCCalendar.getPeriodFromDay(deadlineDay),
        TCCalendar.getDayInPeriodFromDay(deadlineDay), 0, tc.JobGeneration:canFulfill(farmId, jobDef, fruitTypeIndex),
        recordedFruitTypeName, deadlineDay, false, nil, TheContractorJobGeneration.getFieldStartState(field, jobDef),
        nil, nil, nil, nil, nil, readyDay, nil, nil, nil, nil, true, nil, nil, siloUniqueId)
    if job == nil then
        return nil, "tc_ownJob_problemNotNow"
    end
    -- Server-only, read at allocation (TCFieldPreparation.prepareOwnField).
    if option.windrowFillTypeIndex ~= nil then
        job.windrowFillTypeName = g_fillTypeManager:getFillTypeNameByIndex(option.windrowFillTypeIndex)
    end
    TCLog.info("TheContractor: farm %d made its own job %d (%s%s) on field %d, due day %d%s", farmId, job.id, jobType,
        recordedFruitTypeName ~= nil and (", " .. recordedFruitTypeName) or "", fieldId, deadlineDay,
        readyDay ~= nil and string.format(", ready day %d", readyDay) or "")
    if pricePercent ~= nil then
        problem = TCOwnJobPosting.post(farmId, job.id, pricePercent)
        if problem ~= nil then
            g_currentMission.TheContractor.Jobs:removeJob(job)
            return nil, problem
        end
    end
    return job
end

-- Why an own-field job can't be cancelled now, as an l10n key, or nil:
-- only one not yet allocated (one with a crew is unallocated first, 094).
function TCOwnFieldJobs.getRemoveProblem(job)
    if job == nil then
        return "tc_ownJob_problemGone"
    end
    if not job:isOwnField() then
        return "tc_ownJob_problemNotOwnField"
    end
    -- 204: a post's taken back first, and one taken on is the contractor's.
    if job:isPostedOut() then
        return "tc_postJob_problemPosted"
    end
    if job.state ~= TheContractorJob.STATE.ACCEPTED then
        return "tc_ownJob_problemRemoveState"
    end
    return nil
end

-- Server: takes the farm's own-field job back as if it never was. Returns
-- nil, or why not (getRemoveProblem's key).
function TCOwnFieldJobs.remove(farmId, jobId)
    local jobs = g_currentMission.TheContractor.Jobs
    local job = jobs:getJob(farmId, jobId)
    local problem = TCOwnFieldJobs.getRemoveProblem(job)
    if problem ~= nil then
        return problem
    end
    TCLog.info("TheContractor: farm %d took back its own job %d (%s, field %d)", farmId, jobId, job.jobType,
        job.fieldId)
    jobs:removeJob(job)
    return nil
end

-- Requests (every machine) ------------------------------------------------------

-- Server: one request. Returns the problem key (nil: done) and the job id.
function TCOwnFieldJobs.handleRequest(request)
    if request.kind == TCOwnFieldJobs.KIND.CREATE then
        local job, problem = TCOwnFieldJobs.create(request.farmId, request.fieldId, request.jobType,
            request.fruitTypeName, request.deadlineDay, request.pricePercent, request.startDay, request.siloObjectId)
        return problem, job ~= nil and job.id or nil
    elseif request.kind == TCOwnFieldJobs.KIND.REMOVE then
        return TCOwnFieldJobs.remove(request.farmId, request.jobId), request.jobId
    elseif request.kind == TCOwnFieldJobs.KIND.POST then
        return TCOwnJobPosting.post(request.farmId, request.jobId, request.pricePercent), request.jobId
    elseif request.kind == TCOwnFieldJobs.KIND.WITHDRAW then
        return TCOwnJobPosting.withdraw(request.farmId, request.jobId), request.jobId
    elseif request.kind == TCOwnFieldJobs.KIND.CALL_OFF then
        return TCOwnJobPosting.callOff(request.farmId, request.jobId), request.jobId
    elseif request.kind == TCOwnFieldJobs.KIND.HAND_BACK then
        return TCOwnJobPosting.handBack(request.farmId, request.jobId), request.jobId
    end
    return "tc_ownJob_problemNotNow", nil
end

-- Asks the server, and returns the token its answer comes back under
-- (takeAnswer). The host answers itself straight away. request: { kind,
-- farmId, fieldId, jobType, fruitTypeName, startDay, deadlineDay,
-- pricePercent (204: posted as it's made), siloObjectId (a harvest's silo,
-- TCCropSilo) } to make one, { kind, farmId, jobId } to take one
-- back, withdraw its post, call it off or hand it back (212), { kind, farmId, jobId, pricePercent } to post
-- one.
function TCOwnFieldJobs.request(request)
    local token = TCOwnFieldJobs.nextToken
    TCOwnFieldJobs.nextToken = TCOwnFieldJobs.nextToken + 1
    if g_currentMission:getIsServer() then
        local problem, jobId = TCOwnFieldJobs.handleRequest(request)
        TCOwnFieldJobs.onAnswer(token, problem, jobId)
    else
        g_client:getServerConnection():sendEvent(TCOwnFieldJobEvent.newRequest(request, token))
    end
    return token
end

-- Client (or host): the answer to one of this machine's requests.
function TCOwnFieldJobs.onAnswer(token, problem, jobId)
    TCOwnFieldJobs.answers[token] = { problem = problem, jobId = jobId }
end

-- The answer under a token, taken (nil while it's still on its way).
function TCOwnFieldJobs.takeAnswer(token)
    local answer = TCOwnFieldJobs.answers[token]
    TCOwnFieldJobs.answers[token] = nil
    return answer
end

-- Console (tcJob own) -----------------------------------------------------------

local function getCropName(fruitTypeIndex)
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    return fruitType ~= nil and fruitType.name or tostring(fruitTypeIndex)
end

local function formatDays(days)
    local text = string.format("due %s to %s (day %d to %d)", TCCalendar.formatDay(days.firstDay),
        TCCalendar.formatDay(days.lastDay), days.firstDay, days.lastDay)
    if days.readyDay ~= nil then
        text = text .. string.format(", ready from %s", TCCalendar.formatDay(days.readyDay))
    end
    return text
end

-- The field's options, one line each, for the console.
local function getOptionsText(farmId, field)
    local options = TCOwnFieldJobs.getOptions(farmId, field)
    if #options == 0 then
        return string.format("Field %d has no job it can take in the year ahead.", field:getId())
    end
    local lines = { string.format("Field %d can have (tcJob own %d <jobType> [crop] [days to the deadline]):",
        field:getId(), field:getId()) }
    for _, option in ipairs(options) do
        if option.crops ~= nil then
            local names = {}
            for _, crop in ipairs(option.crops) do
                table.insert(names, getCropName(crop.fruitTypeIndex))
            end
            table.insert(lines, string.format("  %s: %s", option.jobType, table.concat(names, ", ")))
        else
            table.insert(lines, string.format("  %s: %s", option.jobType, formatDays(option.days)))
        end
    end
    return table.concat(lines, "\n")
end

function TCOwnFieldJobs.registerConsoleCommands()
    TCConsole.register("job", "own", {
        args = "<fieldId> [jobType] [crop] [days]",
        description = "Work on your own field: what it can have, or make one (a crop for sow, days to the deadline)",
        hints = { crop = "a crop name, as tcJob own <fieldId> lists for sow" },
        run = function(farmId, args)
            local fieldId = tonumber(args[1])
            if fieldId == nil then
                return false
            end
            local field = g_fieldManager:getFieldById(fieldId)
            local fieldProblem = TCOwnFieldJobs.getFieldProblem(farmId, field)
            if fieldProblem ~= nil then
                return string.format("Field %d can't have a job: %s", fieldId, g_i18n:getText(fieldProblem))
            end
            if args[2] == nil then
                return getOptionsText(farmId, field)
            end

            local jobType = TheContractorJobGeneration.findJobType(args[2])
            local option = nil
            for _, candidate in ipairs(TCOwnFieldJobs.getOptions(farmId, field)) do
                if candidate.jobType == jobType then
                    option = candidate
                end
            end
            if option == nil then
                return string.format("Field %d can't have a %s job in the year ahead.\n%s", fieldId, args[2],
                    getOptionsText(farmId, field))
            end

            local fruitTypeName, days, daysArg = nil, option.days, args[3]
            if option.crops ~= nil then
                local wanted = args[3] ~= nil and string.upper(args[3]) or nil
                local names = {}
                for _, crop in ipairs(option.crops) do
                    local name = getCropName(crop.fruitTypeIndex)
                    table.insert(names, name)
                    if name == wanted then
                        fruitTypeName, days = name, crop.days
                    end
                end
                if fruitTypeName == nil then
                    return string.format("Which crop? Field %d can be sown with: %s", fieldId,
                        table.concat(names, ", "))
                end
                daysArg = args[4]
            end

            local deadlineDay = days.defaultDay
            if daysArg ~= nil then
                local count = tonumber(daysArg)
                if count == nil then
                    return false
                end
                deadlineDay = days.firstDay + math.floor(count)
            end
            local job, problem = TCOwnFieldJobs.create(farmId, fieldId, jobType, fruitTypeName, deadlineDay)
            if job == nil then
                return string.format("No job made: %s (it can be %s)", g_i18n:getText(problem), formatDays(days))
            end
            return string.format("Made job %d: %s on field %d, due %s.", job.id, job:getDisplayTitle(), fieldId,
                TCCalendar.formatDay(job.deadlineDay))
        end,
    })
end
