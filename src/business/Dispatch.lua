-- AI dispatch integration (020): when an `accepted` job is allocated (018)
-- to a hired worker (not the player), programmatically starts and tracks
-- the base game's real AI Helper job on the assigned vehicle — the exact
-- same server-side API the `gsAIStart` console command and the AI Helper
-- map UI both call
-- (g_currentMission.aiJobTypeManager:createJob(AIJobType.FIELDWORK) +
-- g_currentMission.aiSystem:startJob), not any faked UI interaction. Player
-- self-allocated jobs (assignedWorkerId == nil) never go through this
-- system at all — the player just drives normally, and 019's density-map
-- progress tracking picks up their work the same way it does a hired
-- worker's.
--
-- AISystem:startJob already asserts server-only (see AISystem:startJob in
-- Reference/FS25_Lua/ai/AISystem.lua), and this is always triggered from
-- TheContractorAllocation:allocateJob, itself already server-authoritative
-- (018) — no additional TCFooEvent wrapper needed, per the ticket's own
-- design note.
--
-- No state of its own to persist: the id<->AIJob lookup tables below only
-- ever hold currently-running AIJob object/id references (not serializable,
-- meaningless across a save/load boundary) — same "live cache, not
-- persisted state" reasoning TCJobProgress's scan-state cache uses. A job's
-- real, persisted state (allocated/in_progress/...) stays Job.lua's own
-- field, moved via TheContractorJobs:transitionJobState like everything
-- else does.

TheContractorDispatch = {}
TheContractorDispatch_mt = Class(TheContractorDispatch)

-- Dispatch staging (see startJobForWorker): how long equipment stays hidden
-- before it's rigged and moved, then how long after that before it's
-- revealed on the field and the AI started - lets hitch joints and physics
-- settle out of sight.
TheContractorDispatch.HIDDEN_MS = 500
TheContractorDispatch.SETTLE_MS = 1000

-- With Manual Attach (TCManualAttach), how long (real time) after a job's
-- AI starts its rig's PTO and hoses are checked again: connected once more
-- if anything has come off, and logged either way, so a bug report shows
-- what the worker set off with.
TheContractorDispatch.RIG_CHECK_MS = 5000

-- 150: once a job held for a service (needsService) would be taken again,
-- the worker waits this long (real time) before carrying on, so the player
-- servicing it has time to finish (ADS's "fixed" is a threshold, not full)
-- and put their tools away before the machine's taken back to work. Any
-- refusal in the meantime starts the wait over.
TheContractorDispatch.SERVICE_GRACE_MS = 60000

-- The autoRefill setting off: once a job held for an empty tank
-- (needsFill) has something in every tank, the worker waits this long
-- (real time) before carrying on, so the player can finish filling and get
-- their trailer clear. A tank found empty again starts the wait over.
TheContractorDispatch.FILL_GRACE_MS = 60000

-- Transport wait: how long the worker and equipment are "on the road"
-- between leaving the yard and turning up on the field, in in-game minutes
-- (counted down against the effective time scale, so it speeds up with
-- it). Runs before HIDDEN_MS, so the equipment stays hidden for the whole
-- trip. Made up of
-- TRANSPORT_WAIT_FACTORS - each entry is a function(job, worker) returning
-- that factor's contribution in minutes, summed by getTransportWaitMs. Add
-- new factors (distance, equipment count, ...) by appending to the list.
-- `worker` is the job's slowest worker (TheContractorJobs.getSlowestWorker)
-- - a two-worker haulage job (035) travels at its slower half's pace.
-- 026: 30 in-game minutes for the slowest worker down to 10 for the
-- fastest, a bit under Cooldown's buffer since that also covers unloading
-- and cleaning down. Trimmed since (19 down to 8).
TheContractorDispatch.TRANSPORT_MAX_MINUTES = 19
TheContractorDispatch.TRANSPORT_MIN_MINUTES = 8

-- A factor with `road = true` is time on the road, which a trip to the
-- farm's own field (203) takes less of (TheContractorJobs.getTravelFactor).
TheContractorDispatch.TRANSPORT_WAIT_FACTORS = {
    -- Worker speed (016): linear between a slowest worker's
    -- TRANSPORT_MAX_MINUTES and a fastest worker's TRANSPORT_MIN_MINUTES.
    {
        name = "workerSpeed",
        road = true,
        getMinutes = function(job, worker)
            return TheContractorWorker.scaleBySpeed(worker, TheContractorDispatch.TRANSPORT_MAX_MINUTES,
                TheContractorDispatch.TRANSPORT_MIN_MINUTES)
        end,
    },
    -- Supplies (032): loading the seed/fertilizer/... the job needs from the
    -- farm's stock before setting off, plus a flat few minutes if it
    -- refuelled (TCJobSupplies.getLoadingMinutes) - job.suppliesLoaded and
    -- job.fuelLoaded are what startJobForWorker just loaded.
    {
        name = "supplies",
        getMinutes = function(job, worker)
            return TCJobSupplies.getLoadingMinutes(job.suppliesLoaded, job.fuelLoaded)
        end,
    },
    -- 151: a protest out on the farm's roads slows the trip.
    {
        name = "protest",
        road = true,
        getMinutes = function(job, worker)
            return TheContractorProtest.getTravelDelayMinutes(job)
        end,
    },
}

function TheContractorDispatch.getTransportWaitMs(job)
    local worker = TheContractorJobs.getSlowestWorker(job)
    local roadFactor = TheContractorJobs.getTravelFactor ~= nil and TheContractorJobs.getTravelFactor(job) or 1
    local minutes = 0
    for _, factor in ipairs(TheContractorDispatch.TRANSPORT_WAIT_FACTORS) do
        minutes = minutes + factor.getMinutes(job, worker) * (factor.road and roadFactor or 1)
    end
    return math.max(0, minutes) * 60000
end

TheContractorDispatch.STAGE = {
    HIDDEN = "hidden",
    RIGGED = "rigged",
}

-- How a job already out on its field starts again (startJobForWorker's
-- skipTransport):
--   CARRY_ON     where it stands, its course carried on (a load, a
--                supplies or ADS restart): the field centre only if the
--                rig needs hitching again or isn't on the field any more
--   FROM_CENTRE  moved to the field centre, its course carried on (021's
--                stuck retry, to get it off whatever it's wedged on)
--   NEW_COURSE   moved to the field centre on a new course (184's second
--                time round: the last course is all worked)
TheContractorDispatch.RESTART = {
    CARRY_ON = "carryOn",
    FROM_CENTRE = "fromCentre",
    NEW_COURSE = "newCourse",
}

function TheContractorDispatch.new()
    local self = {}
    setmetatable(self, TheContractorDispatch_mt)

    -- ourJobId -> AIJob instance, populated the moment we hand a job to
    -- AISystem:startJob, cleared once AI_JOB_REMOVED confirms it's gone.
    self.aiJobByOurJobId = {}
    -- AIJob instance -> ourJobId, the reverse lookup AI_JOB_STARTED/
    -- AI_JOB_STOPPED hand back (they carry the AIJob object itself, not any
    -- id of ours) needs to work from.
    self.ourJobIdByAIJob = {}
    -- AISystem's own numeric jobId (assigned inside AISystem:startJob, only
    -- known once AI_JOB_STARTED fires) -> ourJobId, since AI_JOB_REMOVED
    -- only ever hands back that numeric id, not the AIJob object.
    self.ourJobIdByAISystemJobId = {}
    -- ourJobId -> { stage, elapsedMs }, for jobs part-way through
    -- startJobForWorker's hide -> rig/move -> reveal+start staging. Live
    -- only, like the tables above: a save mid-staging is picked back up by
    -- resumeJobsAfterLoad. The trip's own countdown lives on the job
    -- (job.transportRemainingMs) instead, so it's saved with it.
    self.pendingByJobId = {}
    self.hasResumedAfterLoad = false
    -- ourJobId -> true for jobs whose AI stopped itself on an empty tank
    -- (032) - TCJobSupplies' poll picks them up (takeRanOutOfFill) to refill
    -- and restart, or put them on hold. Live only, like the tables above.
    self.ranOutOfFillJobIds = {}
    -- ourJobId -> g_time a job held for a service was first found serviced
    -- (SERVICE_GRACE_MS). Live only: the hold itself isn't saved.
    self.serviceClearedAtByJobId = {}
    -- ourJobId -> g_time a job held for an empty tank (needsFill) was first
    -- found filled (FILL_GRACE_MS). Live only, like the one above.
    self.filledAtByJobId = {}
    -- ourJobId -> { vehicleId, remainingMs } for a started job's rig still
    -- to be checked (RIG_CHECK_MS). Live only, like the tables above.
    self.rigChecksByJobId = {}

    return self
end

-- Server-only, same as every other subsystem's *Tick subscription — an AI
-- job can only ever be started/tracked server-side (AISystem's own
-- restriction), so there's nothing for a client to listen for here.
function TheContractorDispatch:startListening()
    if not g_currentMission:getIsServer() then
        return
    end

    g_messageCenter:subscribe(MessageType.AI_JOB_STARTED, self.onAIJobStarted, self)
    g_messageCenter:subscribe(MessageType.AI_JOB_STOPPED, self.onAIJobStopped, self)
    g_messageCenter:subscribe(MessageType.AI_JOB_REMOVED, self.onAIJobRemoved, self)
end

function TheContractorDispatch:stopListening()
    g_messageCenter:unsubscribe(MessageType.AI_JOB_STARTED, self)
    g_messageCenter:unsubscribe(MessageType.AI_JOB_STOPPED, self)
    g_messageCenter:unsubscribe(MessageType.AI_JOB_REMOVED, self)
end

-- Picks the one piece of allocated equipment (018) actually capable of
-- being handed to AIJobFieldWork as its driving vehicle — the tractor, or,
-- for a self-propelled job type like harvest, the combine itself.
-- getIsAvailableForVehicle folds in vehicle:getCanStartFieldWork() (false
-- for an implement with no engine of its own, or a tractor with nothing
-- attached) and vehicle:getIsAIJobSupported() - by the time this runs,
-- TCJobSiteSetup has already hitched the job's implements on. Returns nil if
-- nothing in the job's equipment currently qualifies.
function TheContractorDispatch:findOperatingVehicle(aiJob, equipmentIds)
    for _, vehicleId in ipairs(equipmentIds) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        if vehicle ~= nil and aiJob:getIsAvailableForVehicle(vehicle) then
            return vehicle
        end
    end
    return nil
end

-- Called from TheContractorAllocation:allocateJob right after a job is
-- successfully allocated to a hired worker (workerId ~= nil never reaches
-- here for a player self-allocation, see Allocation.lua), from 021's
-- watchdog retry, and from resumeJobsAfterLoad. Workers don't drive to the
-- field: the equipment is hidden straight away (it's "left the yard"), then
-- staged through update() -
--   HIDDEN  after the transport wait (game time) then HIDDEN_MS (real
--           time): TCJobSiteSetup hitches
--           the implements on and teleports the lot to the field's center,
--           still hidden
--   RIGGED  after SETTLE_MS: revealed on the field, AI job started
-- skipTransport: the worker is already out on the field (a watchdog retry,
-- or an in_progress job being resumed after load), so there's no trip to
-- make - only the physics staging runs. Otherwise a trip left over from
-- before a save/load (job.transportRemainingMs loaded with the job - 0 if
-- the save landed after arrival but before the AI started) carries on where
-- it left off rather than starting over.
--
-- A two-worker haulage job's tractor + trailer (035) are hidden here too,
-- but never staged: the hauler is synthetic, so they stay out of sight,
-- untouched, until the job's cooldown ends (or it's missed with no work
-- done - see TheContractorJobs:releaseMissedJobResources), when they go to
-- the parking return queue (062) like the rest.
--
-- restart: how a job already on its field (skipTransport) starts again
-- (RESTART, CARRY_ON if not given).
function TheContractorDispatch:startJobForWorker(job, skipTransport, restart)
    if not g_currentMission:getIsServer() then
        return
    end

    -- A sow job's machines are set to its crop before anything else, so the
    -- worker sows the right thing (vanilla's AI sows whatever was left set).
    TCJobSiteSetup.selectJobSeed(job)

    -- 032: the job's supplies go on first, out of the farm's stock. With a
    -- tank still empty (nothing in stock) or holding the wrong product, the
    -- worker doesn't go anywhere: the job's on hold until TCJobSupplies'
    -- poll finds the farm restocked and calls this again.
    -- 063: diesel is one of them, and a fresh trip out burns a little of
    -- it. Should that empty a tank (the farm's out of diesel), the second
    -- topUp is what puts the job on hold.
    local loaded, supplyStatus, supplyFillTypeName, fuelLoaded = TCJobSupplies.topUp(job)
    -- 150: nor with a machine ADS won't let them drive until it's serviced
    -- or repaired. Before the trip's diesel, which a held job would burn
    -- again each try.
    if supplyStatus == nil then
        local refusedVehicle, holdStatus = TCADSWorkerRefusal.getRefusedVehicle(job.assignedEquipmentIds)
        if refusedVehicle ~= nil then
            self.serviceClearedAtByJobId[job.id] = nil
            supplyStatus, supplyFillTypeName = holdStatus, refusedVehicle:getName()
        elseif TCADSWorkerRefusal.isHoldStatus(job.supplyStatus) and not self:isServiceGraceOver(job) then
            -- Serviced, but the player gets a minute to finish up: still
            -- held, so tried again next poll.
            return
        end
    end
    -- 203: nor with nowhere to cart the crop of the farm's own field (204:
    -- or the posting farm's).
    if supplyStatus == nil and (job.ownField or job.customerFarmId ~= nil) then
        local holdStatus, holdFillTypeName = TCHaulage.getOwnCropHold(job)
        if holdStatus ~= nil then
            supplyStatus, supplyFillTypeName = holdStatus, holdFillTypeName
        end
    end
    -- autoRefill off: filled by the player, but given a minute to finish.
    if supplyStatus == TCJobSupplies.STATUS.NEEDS_FILL then
        self.filledAtByJobId[job.id] = nil
    elseif supplyStatus == nil and job.supplyStatus == TCJobSupplies.STATUS.NEEDS_FILL and
        not self:isFillGraceOver(job) then
        return
    end
    if supplyStatus == nil and not skipTransport and job.transportRemainingMs == nil and
        TCJobFuel.burnTravelFuel(job) then
        local reloaded, refuelled
        reloaded, supplyStatus, supplyFillTypeName, refuelled = TCJobSupplies.topUp(job)
        loaded = loaded + reloaded
        fuelLoaded = fuelLoaded + refuelled
    end
    local jobs = g_currentMission.TheContractor.Jobs
    jobs:setJobSupplyStatus(job, supplyStatus, supplyFillTypeName)
    if supplyStatus ~= nil then
        return
    end
    job.suppliesLoaded = loaded - fuelLoaded
    job.fuelLoaded = fuelLoaded

    -- The job's clock (029) starts as the worker sets off, so a slow
    -- worker's longer trip shows in their time taken. No-op when resuming
    -- after a load or retrying after a watchdog reset.
    g_currentMission.TheContractor.Jobs:markWorkStarted(job)
    -- 045: and the condition it set off in, for the skill-gap wear.
    TCJobConsequences.recordStartCondition(job)

    -- 062: a machine still waiting to be parked goes straight out from the
    -- queue - it's hidden already, and the dispatch moves it to the field.
    g_currentMission.TheContractor.Parking:removeVehicles(job:getAllEquipmentIds())

    -- Leave anything that isn't part of the job behind in the yard (bar a
    -- weight nothing needs the hitch of), parked if there's room.
    local detachedIds = TCJobSiteSetup.detachForeignImplements(job)
    g_currentMission.TheContractor.Parking:parkMachines(job.farmId, detachedIds, true)

    if #job.haulageEquipmentIds > 0 then
        TCEquipmentVisibility.setVisibleEverywhere(job.haulageEquipmentIds, false)
    end

    if skipTransport then
        job.transportRemainingMs = 0
    elseif job.transportRemainingMs == nil then
        job.transportRemainingMs = TheContractorDispatch.getTransportWaitMs(job)
        TheContractorProtest.notifyDelay(job, false)
    end
    if job.transportRemainingMs > 0 then
        TCLog.info("TheContractor: farm %d job %d on the road, arriving in %.1f min", job.farmId, job.id,
            job.transportRemainingMs / 60000)
    end

    restart = skipTransport and (restart or TheContractorDispatch.RESTART.CARRY_ON) or nil
    self.pendingByJobId[job.id] = { stage = TheContractorDispatch.STAGE.HIDDEN, elapsedMs = 0,
        inPlace = restart == TheContractorDispatch.RESTART.CARRY_ON,
        resumeCourse = restart ~= nil and restart ~= TheContractorDispatch.RESTART.NEW_COURSE }
    TCEquipmentVisibility.setVisibleEverywhere(job.assignedEquipmentIds, false)
    TCVehicleLock.refresh()

    -- Shown as "Travelling" in the Jobs tab until the AI starts (or staging
    -- is called off) - cleared in cancelPending.
    if job.transportRemainingMs > 0 then
        g_currentMission.TheContractor.Jobs:setJobTravelling(job.farmId, job.id, true)
    end
end

-- Server-only, called every frame from TheContractor:update.
function TheContractorDispatch:update(dt)
    if not g_currentMission:getIsServer() then
        return
    end

    if not self.hasResumedAfterLoad then
        self.hasResumedAfterLoad = true
        self:resumeJobsAfterLoad()
    end

    self:updateRigChecks(dt)

    local jobs = g_currentMission.TheContractor.Jobs
    for jobId, pending in pairs(self.pendingByJobId) do
        local job = jobs:getJobById(jobId)
        if job == nil or (job.state ~= TheContractorJob.STATE.ALLOCATED and
                job.state ~= TheContractorJob.STATE.IN_PROGRESS) then
            self:cancelPending(jobId, job)
            -- 062: whatever's still hidden goes to be parked.
            if job ~= nil then
                g_currentMission.TheContractor.Parking:returnHiddenVehicles(job.farmId, job:getAllEquipmentIds())
            end
        else
            -- The trip runs on game time (sped up by the time scale); the
            -- physics staging after it runs on real time.
            if job.transportRemainingMs > 0 then
                job.transportRemainingMs = math.max(0,
                    job.transportRemainingMs - dt * g_currentMission:getEffectiveTimeScale())
            else
                pending.elapsedMs = pending.elapsedMs + dt
            end

            if pending.stage == TheContractorDispatch.STAGE.HIDDEN and job.transportRemainingMs <= 0 and
                pending.elapsedMs >= TheContractorDispatch.HIDDEN_MS then
                local operatingVehicle, reasonKey, reasonArgs = TCJobSiteSetup.rigAndPlace(job, pending.inPlace)
                if operatingVehicle == nil then
                    TCLog.warning("TheContractor: farm %d job %d equipment couldn't be rigged: %s", job.farmId,
                        job.id, tostring(reasonKey))
                    self:cancelPending(jobId, job)
                    -- 062: it never got going, so it's parked. The haulage
                    -- rig stays hidden with the job, as it always has.
                    g_currentMission.TheContractor.Parking:returnVehicles(job.farmId, job.assignedEquipmentIds)
                    self:notifyDispatchFailed(job, reasonKey, reasonArgs)
                else
                    pending.stage = TheContractorDispatch.STAGE.RIGGED
                    pending.elapsedMs = 0
                    -- 060: on the field - the end of the trip out.
                    g_currentMission.TheContractor.Logbook:onArrived(job)
                end
            elseif pending.stage == TheContractorDispatch.STAGE.RIGGED and
                pending.elapsedMs >= TheContractorDispatch.SETTLE_MS then
                self:cancelPending(jobId, job)
                TCEquipmentVisibility.setVisibleEverywhere(job.assignedEquipmentIds, true)
                self:startAIJob(job, pending.resumeCourse)
            end
        end
    end
end

-- Drops a job's staging. The equipment stays hidden: the caller reveals it
-- on the field, or sends it to the parking return queue (062), or hands it
-- to a cooldown or a fresh dispatch. Nothing goes back to where it stood.
function TheContractorDispatch:cancelPending(jobId, job)
    self.pendingByJobId[jobId] = nil
    if job ~= nil then
        job.transportRemainingMs = nil
        g_currentMission.TheContractor.Jobs:setJobTravelling(job.farmId, job.id, false)
    end
end

-- Base-game AI jobs don't survive a save/load, and a save can land
-- mid-staging - so on the first update after load, every hired-worker job
-- that should be out working gets dispatched again. An in_progress job was
-- already on its field, so it skips the trip; an allocated one either
-- carries on a saved trip (job.transportRemainingMs) or, with nothing
-- saved (e.g. its dispatch had failed), sets off again from the yard.
function TheContractorDispatch:resumeJobsAfterLoad()
    local tc = g_currentMission.TheContractor
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(tc.Jobs:getAllJobs(farm.farmId)) do
            if job.assignedWorkerId ~= nil and (job.state == TheContractorJob.STATE.ALLOCATED or
                    job.state == TheContractorJob.STATE.IN_PROGRESS) and self.aiJobByOurJobId[job.id] == nil then
                local worker = tc.Staff:getWorker(job.farmId, job.assignedWorkerId)
                if worker ~= nil then
                    TCLog.info("TheContractor: farm %d job %d resuming AI dispatch after load", job.farmId, job.id)
                    self:startJobForWorker(job, job.state == TheContractorJob.STATE.IN_PROGRESS)
                end
            end
        end
    end
end

-- The AI half of dispatch, once the equipment is rigged and on the field.
-- Constructs an AIJobFieldWork against whichever assigned vehicle is
-- actually ready, validates and checks startability exactly the way the
-- base game's own AI Helper UI does, then starts it — surfacing a
-- notification instead on any failure rather than silently leaving the job
-- allocated-but-idle. Started as a direct start (isDirectStart = true), the
-- same as a player switching the AI on from the driver's seat: fieldwork
-- begins right where the vehicle stands, now inside the field
-- (AIJobFieldWork:getStartTaskIndex). A non-direct start would reuse the
-- vehicle's *previous* AI job's target position (AIJobFieldWork:
-- applyCurrentState) and drive off to whatever field that was.
-- resumeCourse: the same job carrying on, so the AI keeps its course's
-- worked segments (TCAICourseResume).
function TheContractorDispatch:startAIJob(job, resumeCourse)
    local worker = g_currentMission.TheContractor.Staff:getWorker(job.farmId, job.assignedWorkerId)

    local aiJob = g_currentMission.aiJobTypeManager:createJob(AIJobType.FIELDWORK)
    -- Our workers are paid staff wages, not the vanilla per-ms helper wage:
    -- AIJob:updateCost (server-only, per active job) only charges - and only
    -- runs its out-of-money stop - when getPricePerMs() > 0. Overridden on
    -- this instance alone, so the player's own vanilla AI helpers still pay.
    aiJob.getPricePerMs = TheContractorDispatch.getNoWagePricePerMs
    -- 046: and drive below the equipment's working speed by the operator's
    -- workSpeed (TCWorkerFieldSpeed). The operator's own, not the slowest
    -- worker's - a haulage job's hauler (035) never drives the field.
    aiJob.tcFieldSpeedFactor = TCWorkerFieldSpeed.getFactor(worker)
    local vehicle = self:findOperatingVehicle(aiJob, job.assignedEquipmentIds)
    if vehicle == nil then
        TCLog.warning(
            "TheContractor: farm %d job %d has no allocated equipment ready for AI dispatch after rigging",
            job.farmId, job.id)
        self:notifyDispatchFailed(job, "tc_dispatch_noVehicleReady")
        return
    end

    -- Manual Attach: whatever's come off since the rigging goes back on
    -- before the AI's asked to lower and turn anything on (it refuses
    -- without them).
    self:checkRig(job, vehicle, "at AI start")

    TCAICourseResume.prepare(vehicle, resumeCourse)
    -- 280: a baler drives along the rows its job was laid in.
    TCBalerAI.matchJob(job, vehicle)

    aiJob:applyCurrentState(vehicle, g_currentMission, job.farmId, true)
    aiJob:setValues()

    local isValid, validationError = aiJob:validate(job.farmId)
    if not isValid then
        TCLog.warning("TheContractor: farm %d job %d AI job failed validation: %s", job.farmId, job.id,
            tostring(validationError))
        -- Vanilla's validation gives the words; sent by key where it's one of
        -- its own, so each machine reads it in its language.
        local text = tostring(validationError)
        local reasonKey = TCDispatchFailedEvent.findReasonKey(text)
        self:notifyDispatchFailed(job, reasonKey, reasonKey == nil and { text } or nil)
        return
    end

    -- nil connection: this call isn't on behalf of any one client's request,
    -- it's the server dispatching on its own initiative. FSBaseMission:
    -- getHasPlayerPermission already treats a nil connection as "the server
    -- itself" (an unconditional pass) when called on the server, so this
    -- still genuinely enforces the two checks that matter here —
    -- vehicle:getIsInUse() and AISystem:getAILimitedReached() — without us
    -- having to fake up a connection for a farm that may not even have a
    -- client attached to it (dedicated server, or the player simply not
    -- looking at this vehicle).
    -- 219: asked with the passenger seats off, so a player riding along
    -- isn't "in use" (vanilla's getIsInUse counts passengers).
    local isStartable, startError = TCRideAlong.withSeatsOff(vehicle, function()
        return aiJob:getIsStartable(nil)
    end)
    if not isStartable then
        local reasonKey = TheContractorDispatch.getStartErrorKey(startError)
        TCLog.warning("TheContractor: farm %d job %d AI job not startable: %s", job.farmId, job.id,
            tostring(reasonKey))
        self:notifyDispatchFailed(job, reasonKey,
            reasonKey == nil and { AIJobFieldWork.getIsStartErrorText(startError) } or nil)
        return
    end

    self.aiJobByOurJobId[job.id] = aiJob
    self.ourJobIdByAIJob[aiJob] = job.id

    g_currentMission.aiSystem:startJob(aiJob, job.farmId)
    self.rigChecksByJobId[job.id] = { vehicleId = NetworkUtil.getObjectId(vehicle),
        remainingMs = TheContractorDispatch.RIG_CHECK_MS }

    TCLog.info("TheContractor: farm %d job %d dispatched to AI Helper on vehicle '%s' (worker %s, %d%% field speed)",
        job.farmId, job.id, vehicle:getName(), worker ~= nil and worker.name or "?", aiJob.tcFieldSpeedFactor * 100)
end

-- Server-only. Connects anything on `vehicle`'s rig whose PTO or hoses are
-- off (TCJobSiteSetup.connectRig), and logs the rig's state (`when` says
-- which check this is). Nothing without Manual Attach.
function TheContractorDispatch:checkRig(job, vehicle, when)
    local _, connections = TCJobSiteSetup.connectRig(vehicle)
    local state = TCJobSiteSetup.describeRig(vehicle)
    if state ~= "" then
        TCLog.info("TheContractor: job %d rig %s (%d reconnected): %s", job.id, when, connections, state)
    end
    return connections
end

-- Server-only, every frame: the rig checks due RIG_CHECK_MS after a job's
-- AI started. Skipped once the job's AI isn't running any more, or its
-- machine's gone (a reset brings it back under a new id).
function TheContractorDispatch:updateRigChecks(dt)
    if next(self.rigChecksByJobId) == nil then
        return
    end
    for jobId, check in pairs(self.rigChecksByJobId) do
        check.remainingMs = check.remainingMs - dt
        if check.remainingMs <= 0 then
            self.rigChecksByJobId[jobId] = nil
            local job = g_currentMission.TheContractor.Jobs:getJobById(jobId)
            local vehicle = check.vehicleId ~= nil and NetworkUtil.getObject(check.vehicleId) or nil
            if job ~= nil and self.aiJobByOurJobId[jobId] ~= nil and vehicle ~= nil and not vehicle.isDeleted then
                self:checkRig(job, vehicle, "after starting")
            end
        end
    end
end

function TheContractorDispatch.getNoWagePricePerMs()
    return 0
end

-- Whether an AIJob is one of ours (a contract job's AI Helper). It's
-- registered before AISystem:startJob is called, so this already holds
-- inside a startJob hook (037's TheContractorDrivers leaves these alone).
function TheContractorDispatch:isOurAIJob(aiJob)
    return self.ourJobIdByAIJob[aiJob] ~= nil
end

-- AI_JOB_STARTED fires synchronously from inside AISystem:startJob (see
-- AISystem:startJobInternal), so this always runs within the same call
-- stack as startJobForWorker's own call above — safe to look the AIJob
-- straight back up in ourJobIdByAIJob. Ignores anything not ours (e.g. the
-- player using the vanilla AI Helper map UI directly on one of their own
-- vehicles, entirely outside our system) — that's the whole reason this
-- tracks AIJob object identity rather than assuming every AI_JOB_STARTED is
-- one of ours.
function TheContractorDispatch:onAIJobStarted(aiJob, startedFarmId)
    local ourJobId = self.ourJobIdByAIJob[aiJob]
    if ourJobId == nil then
        return
    end

    self.ourJobIdByAISystemJobId[aiJob.jobId] = ourJobId

    g_currentMission.TheContractor.Jobs:transitionJobState(startedFarmId, ourJobId, TheContractorJob.STATE.IN_PROGRESS)
end

-- Distinguishes a clean finish (AIMessageType.OK/INFO — e.g.
-- AIMessageSuccessFinishedJob) from a stuck/error condition
-- (AIMessageType.ERROR), per the ticket's own acceptance criterion. A clean
-- finish is 022's AI-worked completion trigger — handed to
-- TheContractorJobs:completeJob, which itself cross-checks against 019's
-- completion percentage (a clean stop that didn't actually finish the
-- field, e.g. the player manually stopping the AI Helper early, is a no-op
-- there rather than a payout). An error stop is 021's stuck-retry concern,
-- not this one's — left untouched here; the job's own state stays
-- `in_progress` until 021, this clean-finish path, or the existing
-- missed-deadline daily tick (Jobs.lua's onDayChanged) moves it on.
function TheContractorDispatch:onAIJobStopped(aiJob, aiMessage)
    local ourJobId = self.ourJobIdByAIJob[aiJob]
    if ourJobId == nil then
        self:onPlayerAIStopped(aiJob, aiMessage)
        return
    end

    local isClean = aiMessage == nil or aiMessage:getType() ~= AIMessageType.ERROR
    TCLog.info("TheContractor: job %d AI job stopped (%s): %s", ourJobId, isClean and "clean" or "error",
        aiMessage ~= nil and aiMessage:getMessage(aiJob) or "no message")

    -- 150: ADS stopped it, at the start or mid-shift, for a machine that
    -- needs a service, or one with a breakdown that stops the AI. On hold
    -- like a supplies problem: the worker waits where they are, and
    -- TCJobSupplies' poll restarts the job once ADS would take the machine
    -- again. Left to the watchdog, it'd be reset and restarted on a machine
    -- that can't work, and given up on.
    local job = g_currentMission.TheContractor.Jobs:getJobById(ourJobId)
    if not isClean and TCADSWorkerRefusal.isRefusalMessage(aiMessage, job ~= nil and job.assignedEquipmentIds or nil) then
        self.ourJobIdByAIJob[aiJob] = nil
        if self.aiJobByOurJobId[ourJobId] == aiJob then
            self.aiJobByOurJobId[ourJobId] = nil
        end
        if job ~= nil then
            local vehicle = TCAINotifications.getVehicle(aiJob)
            self:holdForADS(job, vehicle ~= nil and vehicle:getName() or "?")
        end
        return
    end

    -- 032: an empty tank isn't the watchdog's business - it's a supplies
    -- problem. Forgotten here straight away (like stopJob does) so the job
    -- reads as not working, and left for TCJobSupplies' poll to refill and
    -- restart, or put on hold. An empty diesel tank (063) is the same.
    if not isClean and aiMessage.isa ~= nil and (aiMessage:isa(AIMessageErrorOutOfFill) or
            aiMessage:isa(AIMessageErrorOutOfFuel)) then
        self.ourJobIdByAIJob[aiJob] = nil
        if self.aiJobByOurJobId[ourJobId] == aiJob then
            self.aiJobByOurJobId[ourJobId] = nil
        end
        self.ranOutOfFillJobIds[ourJobId] = true
        return
    end

    if isClean then
        -- Forgotten first: it's already stopping, and completeJob stops
        -- whatever AI job is still tracked for the job (a second
        -- AISystem:stopJob on the same one would stop and broadcast twice).
        self.ourJobIdByAIJob[aiJob] = nil
        if self.aiJobByOurJobId[ourJobId] == aiJob then
            self.aiJobByOurJobId[ourJobId] = nil
        end
        local job = g_currentMission.TheContractor.Jobs:getJobById(ourJobId)
        if job ~= nil then
            -- 184: driven the whole course, which is enough some way short
            -- of 100% (Jobs.getDoneThreshold). Short of even that, a
            -- spreading job's worker is sent round once more by the
            -- watchdog, then the job's held; any other's is left to the
            -- stuck timer.
            local courseFinished = TheContractorDispatch.isCourseFinished(aiMessage)
            g_currentMission.TheContractor.Jobs:completeJob(job, false, courseFinished)
            if courseFinished and job.state == TheContractorJob.STATE.IN_PROGRESS and
                TheContractorJobs.isSpreadingJob(job) and g_currentMission.TheContractor.Watchdog ~= nil then
                g_currentMission.TheContractor.Watchdog:onCourseFinishedShort(job)
            end
        end
    end
end

-- Server: an AI helper the player started themselves has stopped. One that
-- drove its whole course on the field of one of its farm's player-driven
-- jobs has done that job's field as a hired crew's would, so the job's
-- judged by the same bar (Jobs.getDoneThreshold): on a player farm's field
-- with FS25_MoistureSystem, a tedder job's fresh windrow never goes, and
-- this is the only way it ends.
function TheContractorDispatch:onPlayerAIStopped(aiJob, aiMessage)
    if not g_currentMission:getIsServer() or not TheContractorDispatch.isCourseFinished(aiMessage) then
        return
    end
    local vehicle = TCAINotifications.getVehicle(aiJob)
    if vehicle == nil or vehicle.rootNode == nil or vehicle.getOwnerFarmId == nil then
        return
    end
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    local jobs = g_currentMission.TheContractor.Jobs
    local job = jobs:getPlayerDrivenJobAt(vehicle:getOwnerFarmId(), x, z)
    if job == nil then
        return
    end
    TCLog.info("TheContractor: job %d's field driven by the player's AI helper (%d%% done)", job.id,
        job.completionPercentage)
    jobs:completeJob(job, false, true)
end

-- 184: vanilla's stop for an AI that has driven its whole course
-- (AIFieldWorker), not the player switching it off or our own stop.
function TheContractorDispatch.isCourseFinished(aiMessage)
    return aiMessage ~= nil and aiMessage.isa ~= nil and AIMessageSuccessFinishedJob ~= nil and
        aiMessage:isa(AIMessageSuccessFinishedJob)
end

-- AI_JOB_REMOVED only ever hands back AISystem's own numeric jobId (see
-- AISystem:delete/update), not the AIJob object the other two callbacks
-- get — ourJobIdByAISystemJobId (populated in onAIJobStarted, once that id
-- actually exists) is what bridges the two. This is where all three lookup
-- tables actually get cleaned up, since removal is the AI job's genuine
-- end-of-life (it can lag stop by a frame or more, per AISystem:update's own
-- jobsToRemove queue).
--
-- Guarded by aiJob.jobId == aiSystemJobId (021 addition): stopJob below
-- clears aiJobByOurJobId/ourJobIdByAIJob immediately rather than waiting for
-- this lagged removal event, specifically so a caller that stops and
-- immediately retriggers a fresh AI job for the same ourJobId (021's stuck
-- watchdog does exactly this) doesn't have its brand-new aiJob entry
-- clobbered when the old job's removal event finally arrives and looks
-- itself up by ourJobId. Without the guard, this would blindly nil out
-- whatever aiJob currently sits at that ourJobId — which could by then be
-- the new one, not the one actually being removed.
function TheContractorDispatch:onAIJobRemoved(aiSystemJobId)
    local ourJobId = self.ourJobIdByAISystemJobId[aiSystemJobId]
    if ourJobId == nil then
        return
    end

    local aiJob = self.aiJobByOurJobId[ourJobId]
    if aiJob ~= nil and aiJob.jobId == aiSystemJobId then
        self.ourJobIdByAIJob[aiJob] = nil
        self.aiJobByOurJobId[ourJobId] = nil
    end

    self.ourJobIdByAISystemJobId[aiSystemJobId] = nil
end

-- Stops the AI job currently tracked for ourJobId, if any (a no-op if the
-- job already finished/was removed, or was never dispatched at all — e.g. a
-- player self-allocated job, which never enters these lookup tables), or
-- abandons its dispatch staging if it hasn't got that far yet. Used by
-- 021's stuck watchdog ahead of retriggering a fresh dispatch for the same
-- job, and by 024's missed-job release. aiMessage defaults to a generic unknown-
-- error stop if the caller doesn't have anything more specific (AISystem:
-- stopJob requires a non-nil AIMessage — see AISystem:delete's own
-- AIMessageErrorUnknown.new() fallback for the same reason).
--
-- Clears this subsystem's own lookups for the stopped aiJob immediately,
-- rather than waiting for AI_JOB_REMOVED (which can lag a frame or more) —
-- see onAIJobRemoved's guard comment for why an immediate retrigger would
-- otherwise be unsafe.
function TheContractorDispatch:stopJob(jobId, aiMessage)
    if not g_currentMission:getIsServer() then
        return
    end

    -- Still mid-staging: nothing running yet, just drop the staging. The
    -- equipment stays hidden for the caller to deal with (cancelPending).
    if self.pendingByJobId[jobId] ~= nil then
        self:cancelPending(jobId, g_currentMission.TheContractor.Jobs:getJobById(jobId))
    end

    local aiJob = self.aiJobByOurJobId[jobId]
    if aiJob == nil then
        return
    end

    g_currentMission.aiSystem:stopJob(aiJob, aiMessage or AIMessageErrorUnknown.new())

    self.ourJobIdByAIJob[aiJob] = nil
    self.aiJobByOurJobId[jobId] = nil
end

-- Supplies (032) ------------------------------------------------------------

-- Whether a job has a worker out: its equipment on the road/being staged,
-- or its AI Helper running.
-- A farm deleted in multiplayer (TCFarmDeletion), on every machine.
-- Its jobs' AI and staging are dropped, not stopped: vanilla has already
-- deleted the farm's vehicles, and their AI with them.
function TheContractorDispatch:forgetFarm(farmId, jobIds)
    for _, jobId in ipairs(jobIds) do
        self.pendingByJobId[jobId] = nil
        local aiJob = self.aiJobByOurJobId[jobId]
        if aiJob ~= nil then
            self.ourJobIdByAIJob[aiJob] = nil
        end
        self.aiJobByOurJobId[jobId] = nil
        self.ranOutOfFillJobIds[jobId] = nil
        self.serviceClearedAtByJobId[jobId] = nil
        self.filledAtByJobId[jobId] = nil
        self.rigChecksByJobId[jobId] = nil
        for aiSystemJobId, ourJobId in pairs(self.ourJobIdByAISystemJobId) do
            if ourJobId == jobId then
                self.ourJobIdByAISystemJobId[aiSystemJobId] = nil
            end
        end
    end
end

function TheContractorDispatch:isJobActive(job)
    return self.pendingByJobId[job.id] ~= nil or self.aiJobByOurJobId[job.id] ~= nil
end

-- The vehicle driving a job's running AI job, or nil.
function TheContractorDispatch:getAIVehicle(job)
    local aiJob = self.aiJobByOurJobId[job.id]
    if aiJob == nil or aiJob.vehicleParameter == nil or aiJob.vehicleParameter.getVehicle == nil then
        return nil
    end
    return aiJob.vehicleParameter:getVehicle()
end

-- Whether a job's AI Helper is running (past staging, actually working).
function TheContractorDispatch:isJobWorking(job)
    return self.pendingByJobId[job.id] == nil and self.aiJobByOurJobId[job.id] ~= nil
end

-- Server-only: stops a working job's AI Helper for want of supplies - the
-- worker stays on the field, the job in_progress, until TCJobSupplies'
-- poll restarts it (startJobForWorker, skipping the trip).
function TheContractorDispatch:pauseForSupplies(job)
    TCLog.info("TheContractor: farm %d job %d on hold for supplies (%s %s)", job.farmId, job.id,
        tostring(job.supplyStatus), tostring(job.supplyFillTypeName))
    self:stopJob(job.id, AIMessageErrorOutOfFill.new())
    self.ranOutOfFillJobIds[job.id] = nil
end

-- 150: whether a job held for a service, whose machines ADS would now take,
-- has waited out SERVICE_GRACE_MS since it was first found serviced.
function TheContractorDispatch:isServiceGraceOver(job)
    local now = g_time or 0
    local clearedAt = self.serviceClearedAtByJobId[job.id]
    if clearedAt == nil then
        self.serviceClearedAtByJobId[job.id] = now
        TCLog.info("TheContractor: farm %d job %d serviced, back to work in %d s", job.farmId, job.id,
            TheContractorDispatch.SERVICE_GRACE_MS / 1000)
        TCJobServicedEvent.send(job)
        return false
    end
    if now - clearedAt < TheContractorDispatch.SERVICE_GRACE_MS then
        return false
    end
    self.serviceClearedAtByJobId[job.id] = nil
    return true
end

-- autoRefill off: whether a job held for an empty tank (needsFill), now
-- filled, has waited out FILL_GRACE_MS since it was first found filled.
function TheContractorDispatch:isFillGraceOver(job)
    local now = g_time or 0
    local filledAt = self.filledAtByJobId[job.id]
    if filledAt == nil then
        self.filledAtByJobId[job.id] = now
        TCLog.info("TheContractor: farm %d job %d filled, back to work in %d s", job.farmId, job.id,
            TheContractorDispatch.FILL_GRACE_MS / 1000)
        return false
    end
    if now - filledAt < TheContractorDispatch.FILL_GRACE_MS then
        return false
    end
    self.filledAtByJobId[job.id] = nil
    return true
end

-- 150: puts a hired worker's job on hold for a machine ADS won't let them
-- drive (TCADSWorkerRefusal), stopping its AI if it's still running.
-- fallbackName names the machine when ADS has already stopped the job but
-- its state no longer says which (a service refusal judged a moment ago):
-- held for a service. Without one, only held if ADS names a machine.
-- Returns whether it was held.
function TheContractorDispatch:holdForADS(job, fallbackName)
    local vehicle, status = TCADSWorkerRefusal.getRefusedVehicle(job.assignedEquipmentIds)
    if vehicle == nil and fallbackName == nil then
        return false
    end
    self:stopJob(job.id)
    self.serviceClearedAtByJobId[job.id] = nil
    g_currentMission.TheContractor.Jobs:setJobSupplyStatus(job, status or TCJobSupplies.STATUS.NEEDS_SERVICE,
        vehicle ~= nil and vehicle:getName() or fallbackName)
    return true
end

-- Whether a job's AI stopped itself on an empty tank since last asked.
function TheContractorDispatch:takeRanOutOfFill(jobId)
    local ranOut = self.ranOutOfFillJobIds[jobId] == true
    self.ranOutOfFillJobIds[jobId] = nil
    return ranOut
end

-- Notification plumbing --------------------------------------------------

-- Surfaces a dispatch failure to the player (ticket AC: "surface a sensible
-- error ... don't attempt to bypass" the base game's own gating). Applied
-- directly here for the server/host's own local notification, then
-- broadcast via TCDispatchFailedEvent for any other client on the farm —
-- same "no SP loopback" shape TCJobMissedEvent already uses (see
-- src/events/README.md).
-- reasonKey: one of TCDispatchFailedEvent.REASON_KEYS (nil: args[1] is the
-- text as it is), reasonArgs its plain args.
function TheContractorDispatch:notifyDispatchFailed(job, reasonKey, reasonArgs)
    reasonArgs = reasonArgs or {}
    TCDispatchFailedEvent.showNotification(job.farmId, job:getTypeLabel(), job.fieldId, reasonKey, reasonArgs)

    if g_server ~= nil then
        g_server:broadcastEvent(TCDispatchFailedEvent.new(job.farmId, job:getTypeLabel(), job.fieldId, reasonKey,
            reasonArgs))
    end
end

-- AIJob:getIsStartable's error as its TCDispatchFailedEvent.REASON_KEYS key
-- (the ones vanilla's getIsStartErrorText reads), or nil.
function TheContractorDispatch.getStartErrorKey(startError)
    local W = AIJobFieldWork
    if startError == W.START_ERROR_LIMIT_REACHED then
        return "ai_startStateLimitReached"
    elseif startError == W.START_ERROR_VEHICLE_DELETED then
        return "ai_startStateVehicleDeleted"
    elseif startError == W.START_ERROR_NO_PERMISSION then
        return "ai_startStateNoPermission"
    elseif startError == W.START_ERROR_VEHICLE_IN_USE then
        return "ai_startStateVehicleInUse"
    end
    return nil
end
