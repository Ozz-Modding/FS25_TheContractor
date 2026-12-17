-- Observers on jobs (216): staff sent along with a hired crew to watch the
-- operator. An observer goes busy with the crew (assigned, then the
-- cooldown, then idle, the way the crew does: TheContractorJob:
-- getCrewAndObserverIds), never drives or works, and has nothing to do with
-- the job's quality or speed. When the job's completed they learn a share of
-- what the operator knows (TheContractorStaff:applyObserverGrowth), only on
-- the stats where the operator's better. Unallocating, a take-over or a miss
-- sends them home with nothing learnt.
--
-- No state of its own: the list is the job's observerWorkerIds (saved and
-- streamed with the job), so a change is sent as the job's snapshot
-- (TCJobAllocatedEvent). Picked at allocation (TCAllocateJobEvent), or
-- changed while the job's allocated but not yet started (TCSetObserversEvent):
-- the client asks, the server checks and applies.
--
-- On a harvest and haul job (035) they're always with the field operator,
-- the combine, never the hauler. 217 and 218 deal with what's seen of them.

TheContractorObservers = {}

TheContractorObservers.MAX_OBSERVERS = 1

-- Whether a job can take observers, with operatorId on it (a hired worker:
-- nil is the player, who has no ratings to learn from). Never a workshop
-- job or one with nobody to put on it (isAllocatable), nor an attend job
-- (141's noConsequences).
function TheContractorObservers.canHaveObservers(job, operatorId)
    if job == nil or operatorId == nil then
        return false
    end
    return TheContractorAllocation.isAllocatable(job) and not TheContractorJobs.hasNoConsequences(job)
end

-- Whether a job's observers can be changed now: allocated to a hired crew,
-- work not started.
function TheContractorObservers.canChangeObservers(job)
    return job ~= nil and job.state == TheContractorJob.STATE.ALLOCATED and
        TheContractorObservers.canHaveObservers(job, job.assignedWorkerId)
end

-- Whether `worker` can observe on `job` alongside crewIds: a permanent
-- worker (201: never a temp) who isn't on the crew and is free now (097),
-- or is already one of currentIds (observing it now, so not free).
function TheContractorObservers.isEligible(job, worker, crewIds, currentIds)
    if job == nil or worker == nil or TheContractorStaff.isTemp(worker) then
        return false
    end
    if table.hasElement(crewIds or {}, worker.id) then
        return false
    end
    if table.hasElement(currentIds or {}, worker.id) then
        return true
    end
    return TheContractorWorkingHours.isAvailable(worker)
end

-- The farm's workers who could observe (isEligible), in roster order.
function TheContractorObservers.getEligibleWorkers(farmId, job, crewIds, currentIds)
    local result = {}
    for _, worker in ipairs(g_currentMission.TheContractor.Staff:getRoster(farmId)) do
        if TheContractorObservers.isEligible(job, worker, crewIds, currentIds) then
            table.insert(result, worker)
        end
    end
    return result
end

-- observerIds cut down to the ones that can go (once each, up to
-- MAX_OBSERVERS). Anyone who can't is left behind rather than refusing the
-- request: an observer never holds a job up.
function TheContractorObservers.filter(farmId, job, observerIds, crewIds, currentIds)
    local staff = g_currentMission.TheContractor.Staff
    local result = {}
    for _, workerId in ipairs(observerIds or {}) do
        if #result >= TheContractorObservers.MAX_OBSERVERS then
            break
        end
        local worker = staff:getWorker(farmId, workerId)
        if not table.hasElement(result, workerId) and
                TheContractorObservers.isEligible(job, worker, crewIds, currentIds) then
            table.insert(result, workerId)
        else
            TCLog.info("TheContractor: farm %d job %d: worker %s can't observe, left behind", farmId, job.id,
                tostring(workerId))
        end
    end
    return result
end

-- Server, from Allocation:allocateJob once the crew's set: the observers
-- picked with it. Their statuses follow with the crew's.
function TheContractorObservers.setAtAllocation(farmId, job, observerIds)
    job.observerWorkerIds = {}
    if not TheContractorObservers.canHaveObservers(job, job.assignedWorkerId) then
        return
    end
    job.observerWorkerIds = TheContractorObservers.filter(farmId, job, observerIds, job:getWorkerIds(), {})
end

-- Server (TCSetObserversEvent, tcDebug observe): the job's observers become
-- observerIds. Someone taken off goes back to idle, someone added goes busy.
-- `anyTime` (the console only) allows it once work's started too. Returns
-- whether it went through.
function TheContractorObservers.setObservers(farmId, jobId, observerIds, anyTime)
    if not g_currentMission:getIsServer() then
        return false
    end
    local tc = g_currentMission.TheContractor
    local job = tc.Jobs:getJob(farmId, jobId)
    local isLive = job ~= nil and (job.state == TheContractorJob.STATE.ALLOCATED or
        anyTime and job.state == TheContractorJob.STATE.IN_PROGRESS)
    if not isLive or not TheContractorObservers.canHaveObservers(job, job.assignedWorkerId) then
        return false
    end

    local old = job:getObserverIds()
    local new = TheContractorObservers.filter(farmId, job, observerIds, job:getWorkerIds(), old)
    job.observerWorkerIds = new

    TCLog.info("TheContractor: farm %d job %d observers now %s", farmId, jobId, TheContractorJobs.encodeIdList(new))
    if g_server ~= nil then
        g_server:broadcastEvent(TCJobAllocatedEvent.new(job))
    end

    for _, workerId in ipairs(old) do
        if not table.hasElement(new, workerId) then
            tc.Staff:setWorkerStatus(farmId, workerId, TheContractorWorker.STATUS.IDLE)
        end
    end
    for _, workerId in ipairs(new) do
        if not table.hasElement(old, workerId) then
            tc.Staff:setWorkerStatus(farmId, workerId, TheContractorWorker.STATUS.ASSIGNED)
        end
    end
    return true
end

-- Server, from Staff:onWorkerGone: someone who's left the roster (retired,
-- quit, poached, released or dismissed) comes off any live job's list. The
-- job carries on without them. A finished job keeps them, as its record.
function TheContractorObservers.onWorkerGone(farmId, workerId)
    local tc = g_currentMission.TheContractor
    if tc == nil or tc.Jobs == nil then
        return
    end
    for _, job in ipairs(tc.Jobs:getAllJobs(farmId)) do
        if not job:isTerminal() and job:isObserver(workerId) then
            table.removeElement(job.observerWorkerIds, workerId)
            TCLog.info("TheContractor: farm %d job %d: observer %d has left, off the job", farmId, job.id, workerId)
            if g_server ~= nil then
                g_server:broadcastEvent(TCJobAllocatedEvent.new(job))
            end
        end
    end
end

-- The live job (allocated or in progress) a worker is observing on, or nil.
-- Every machine, from synced state.
function TheContractorObservers.getObservedJob(farmId, workerId)
    local tc = g_currentMission.TheContractor
    if tc == nil or tc.Jobs == nil then
        return nil
    end
    for _, job in ipairs(tc.Jobs:getAllJobs(farmId)) do
        if (job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS) and
                job:isObserver(workerId) then
            return job
        end
    end
    return nil
end

-- Console ---------------------------------------------------------------------

function TheContractorObservers.registerConsoleCommands()
    local function findJobAndWorker(farmId, args)
        local jobId = tonumber(args[1])
        if jobId == nil or args[2] == nil then
            return nil, nil, false
        end
        local job = g_currentMission.TheContractor.Jobs:getJob(farmId, jobId)
        if job == nil then
            return nil, nil, string.format("No job %d", jobId)
        end
        local worker, problem = TCConsole.findWorker(farmId, args[2])
        if worker == nil then
            return nil, nil, problem or false
        end
        return job, worker, nil
    end

    TCConsole.register("debug", "observe", {
        args = "<jobId> <worker>",
        description = "Send a worker along to observe on an allocated or started job",
        run = function(farmId, args)
            local job, worker, problem = findJobAndWorker(farmId, args)
            if job == nil then
                return problem
            end
            if not TheContractorObservers.canHaveObservers(job, job.assignedWorkerId) or
                    (job.state ~= TheContractorJob.STATE.ALLOCATED and job.state ~= TheContractorJob.STATE.IN_PROGRESS) then
                return string.format("Job %d can't take observers (it needs a hired crew, allocated or started)", job.id)
            end
            if job:isObserver(worker.id) then
                return string.format("%s is already observing on job %d", worker.name, job.id)
            end
            local ids = job:getObserverIds()
            if #ids >= TheContractorObservers.MAX_OBSERVERS then
                return string.format("Job %d already has %d observers", job.id, #ids)
            end
            if not TheContractorObservers.isEligible(job, worker, job:getWorkerIds(), ids) then
                return string.format("%s can't observe (a temp, on the crew, or not free)", worker.name)
            end
            table.insert(ids, worker.id)
            TheContractorObservers.setObservers(farmId, job.id, ids, true)
            return string.format("%s is observing on job %d", worker.name, job.id)
        end,
    })

    TCConsole.register("debug", "unobserve", {
        args = "<jobId> <worker>",
        description = "Take an observer off a job, back to idle",
        run = function(farmId, args)
            local job, worker, problem = findJobAndWorker(farmId, args)
            if job == nil then
                return problem
            end
            if not job:isObserver(worker.id) then
                return string.format("%s isn't observing on job %d", worker.name, job.id)
            end
            local ids = job:getObserverIds()
            table.removeElement(ids, worker.id)
            if not TheContractorObservers.setObservers(farmId, job.id, ids, true) then
                return string.format("Job %d's observers can't be changed now", job.id)
            end
            return string.format("%s is no longer observing on job %d", worker.name, job.id)
        end,
    })
end
