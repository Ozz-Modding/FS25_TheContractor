-- Single job entity and its state machine. Central data structure that
-- generation (011), inbox (013), quotes (214), calendar (015),
-- allocation (018), progress tracking (019), and completion/missed
-- handling (022/024) all attach to — this file only owns the shape and the
-- legal state transitions, not anything that creates or drives jobs (see
-- TheContractorJobs in Jobs.lua for that).
--
-- targetDate (targetPeriod + targetDayInPeriod) is fixed once the job is
-- created (Q23) — only price can be agreed (214's quote), and that's not
-- enforced here either, just a plain field later tickets read/write through
-- TheContractorJobs. Acceptance and allocation are decoupled (Q25): an
-- `accepted` job has a committed targetDate but assignedWorkerId/
-- assignedEquipmentIds stay nil/empty until allocation (018) happens,
-- separately and possibly same-day.

TheContractorJob = {}
TheContractorJob_mt = Class(TheContractorJob)

TheContractorJob.STATE = {
    OFFERED = "offered",
    ACCEPTED = "accepted",
    ALLOCATED = "allocated",
    IN_PROGRESS = "in_progress",
    COMPLETED = "completed",
    DECLINED = "declined",
    MISSED = "missed",
}

-- Legal transitions, keyed by current state -> set of allowed next states.
-- offered goes to accepted (taken at the going rate, or at a quote the
-- customer agreed, 214) or declined; accepted/allocated/in_progress can
-- all be knocked into missed (hard deadline at end of target day, Q26).
-- completed/declined/missed are terminal — no way out.
TheContractorJob.VALID_TRANSITIONS = {
    [TheContractorJob.STATE.OFFERED] = {
        [TheContractorJob.STATE.ACCEPTED] = true,
        [TheContractorJob.STATE.DECLINED] = true,
    },
    [TheContractorJob.STATE.ACCEPTED] = {
        [TheContractorJob.STATE.ALLOCATED] = true,
        [TheContractorJob.STATE.MISSED] = true,
        -- 100: a workshop job (job.workshop) has no crew to allocate; it's
        -- done when ADS says the customer's machine is.
        [TheContractorJob.STATE.COMPLETED] = true,
    },
    [TheContractorJob.STATE.ALLOCATED] = {
        [TheContractorJob.STATE.IN_PROGRESS] = true,
        -- Allocated -> completed directly (022) covers a player-driven job:
        -- nothing ever flips it to in_progress (that transition is 020's
        -- Dispatch, hired-worker-only), so a player just drives it and 019's
        -- completion percentage crossing the finished threshold is the only
        -- signal that it's done.
        [TheContractorJob.STATE.COMPLETED] = true,
        [TheContractorJob.STATE.MISSED] = true,
        -- 094: unallocated (TheContractorJobs:unallocateJob), to be given
        -- to someone else.
        [TheContractorJob.STATE.ACCEPTED] = true,
    },
    [TheContractorJob.STATE.IN_PROGRESS] = {
        [TheContractorJob.STATE.ACCEPTED] = true,
        -- 200: taken over by a player (TheContractorJobs:takeOverJob), who
        -- drives it on as a player-driven job, which is never in progress.
        [TheContractorJob.STATE.ALLOCATED] = true,
        [TheContractorJob.STATE.COMPLETED] = true,
        [TheContractorJob.STATE.MISSED] = true,
    },
    [TheContractorJob.STATE.COMPLETED] = {},
    [TheContractorJob.STATE.DECLINED] = {},
    [TheContractorJob.STATE.MISSED] = {},
}

function TheContractorJob.new(id, farmId, jobType, fieldId, requiredSkillLevel, targetPeriod, targetDayInPeriod, price)
    local self = {}
    setmetatable(self, TheContractorJob_mt)

    self.id = id
    self.farmId = farmId
    self.jobType = jobType
    self.fieldId = fieldId
    self.requiredSkillLevel = requiredSkillLevel
    self.targetPeriod = targetPeriod
    self.targetDayInPeriod = targetDayInPeriod
    -- Both prices are stored without FS25_EconomyScale's factor and read
    -- through getPrice/getOfferedPrice, which apply it, so a job that
    -- hasn't been paid yet follows that mod's setting the way a vanilla
    -- contract's reward does. paymentAmount fixes it at completion.
    self.basePrice = price
    -- The price as first offered: 214's going rate, which a quote is a
    -- share over (TheContractorQuotes).
    self.baseOfferedPrice = price

    self.state = TheContractorJob.STATE.OFFERED
    self.assignedWorkerId = nil
    -- Vehicle network object ids, like every vehicle list here; saved by
    -- uniqueId (TCVehicleIds).
    self.assignedEquipmentIds = {}
    self.completionPercentage = 0
    self.paymentAmount = nil
    -- 049: the day the job's invoice is expected to be paid (monotonic),
    -- shown in its summary. nil when it was paid on completion (late/unpaid
    -- invoices switched off, or a job from before invoices existed).
    self.invoiceDueDay = nil

    -- 214: a quoted job's customer and price (TheContractorQuotes: what
    -- they expect, their ceiling, the player's read of them, what's making
    -- them urgent, the share agreed). nil for a fixed-price job.
    self.quote = nil

    -- Whether the farm's currently-owned equipment can fulfill this job,
    -- per 009's classification. Set by whoever creates the job (011's
    -- generation engine computes the real answer; debug/test creation just
    -- leaves the default). Flagged, not filtered (011 Q15) — the job is
    -- still generated and shown either way, this is display-only pressure
    -- toward buying better equipment, not a gate on offer creation.
    self.equipmentAvailable = true

    -- Job types that record their crop (JOB_TYPES' recordsCrop - harvest,
    -- mow, bale) only: the crop on the field when the job was generated, by
    -- fruit type name. A sow job (recordsPlannedCrop) records the crop to
    -- sow. nil for everything else, and for harvest and sow jobs saved
    -- before this existed (see getFruitTypeIndex).
    self.fruitTypeName = nil

    -- Absolute (monotonic, never wraps) day the job is due by the end of —
    -- what 024's miss check actually compares against. targetPeriod/
    -- targetDayInPeriod above are the same day in calendar form, for
    -- display and calendar grouping.
    self.deadlineDay = nil

    -- 132: absolute (monotonic) day the job's work can start, never after
    -- deadlineDay - a future harvest's predicted ready day. nil means ready
    -- now. Fixed at creation; allocation (018) is refused before it, so a
    -- crop can't be forced ripe (TCFieldPreparation) ahead of its time.
    self.readyDay = nil

    -- Hired-worker jobs only (020): true while the worker and equipment are
    -- on the road to the field (Dispatch's transport wait), still `allocated`
    -- until the AI starts and flips it to `in_progress`. Display-only, synced
    -- via TCJobTravellingEvent but never saved - Dispatch:resumeJobsAfterLoad
    -- sets it again when it picks the trip back up.
    self.isTravelling = false

    -- Hired-worker jobs only (020): game-time ms left on the trip to the
    -- field, set while Dispatch is staging the job (0 once arrived, nil
    -- otherwise). Server-only, never sent to clients; saved with the job so
    -- a save mid-trip resumes rather than restarting it.
    self.transportRemainingMs = nil

    -- Hired-worker jobs only (032): how much supply the worker just loaded
    -- setting off (TCJobSupplies.topUp), which the trip's loading time is
    -- worked out from. Server-only, transient. fuelLoaded is the diesel,
    -- kept apart since refuelling takes a flat time.
    self.suppliesLoaded = nil
    self.fuelLoaded = nil

    -- Harvest jobs (035): the client wants the crop carted away too, not
    -- just the field combined - a two-person job. Rolled at generation,
    -- priced/rewarded higher (TheContractorJobGeneration.HAULAGE_*).
    -- Allocated either to the player alone, who hauls the crop to
    -- deliveryStation themselves, or to two hired workers, where the
    -- carting is synthetic (TCHaulage). 067: a straw bale job can roll it
    -- too (bale & deliver), and a straw delivery always has it - both the
    -- player's alone (TheContractorJobGeneration.isPlayerOnly).
    self.includesHaulage = false

    -- Two-worker haulage jobs only: the worker doing the carting, alongside
    -- assignedWorkerId on the combine, and the tractor + trailer they took.
    -- Never shown on the field - the haulage equipment stays hidden in the
    -- yard for the whole job and its cooldown, and is never rigged.
    self.haulerWorkerId = nil
    self.haulageEquipmentIds = {}

    -- 216: staff sent along to watch the operator (TheContractorObservers),
    -- by worker id. Busy for the job like the crew, but never driving or
    -- working. Saved and sent to clients; empty for a job without any.
    self.observerWorkerIds = {}

    -- 093: a player-driven job's player, by nickname: whoever allocated it
    -- (TCAllocateJobEvent's connection). In multiplayer any of the farm's
    -- players can drive it; the logbook records who did. Saved and
    -- streamed, nil for a hired crew and for jobs allocated before 093.
    self.allocatedPlayerName = nil

    -- 094, server-only, saved: the job's been unallocated since its field
    -- was prepared, so the next allocation carries on from the work done
    -- (no fresh field, no progress reset). Cleared by that allocation.
    self.wasUnallocated = false

    -- Haulage jobs only: the selling point the crop has to go to, picked at
    -- generation like vanilla's HarvestMission (highest price). Stored the
    -- way vanilla saves it - owning placeable's uniqueId + unloading station
    -- index - and resolved lazily by TCHaulage, server-only. The name is
    -- display-only, and is what clients get.
    self.deliveryStationUniqueId = nil
    self.deliveryStationIndex = nil
    self.deliveryStationName = nil

    -- Player-driven haulage jobs only: litres that have to reach the
    -- delivery station (set at allocation) and litres delivered so far.
    -- Server-authoritative, synced via TCJobDeliveryEvent.
    self.requiredLiters = 0
    self.deliveredLiters = 0
    -- Server-only: what the player's combines have threshed on the job's
    -- land, for a harvest's target (TCHaulage, "Harvested litres"). nil
    -- until its delivery starts.
    self.harvestedLiters = nil

    -- Completion summary (029), all server-authoritative and sent to
    -- clients in the job snapshot. workStartedAt/completedAt are absolute
    -- in-game minutes (TheContractorJobs.getGameMinutes): work starts when
    -- a hired worker sets off (Dispatch) or, for a player-driven job, at
    -- the first field progress seen. Fuel is what the job's own equipment
    -- actually burned once work had started (TCJobFuel), priced as it was
    -- burned. stuckInterventions counts 021's watchdog resets/escalations.
    -- qualityScore (0-100) is set on completion - see
    -- TheContractorJobs:calculateQualityScore.
    self.workStartedAt = nil
    self.completedAt = nil
    self.fuelUsedLiters = 0
    self.fuelCost = 0
    self.stuckInterventions = 0
    self.qualityScore = nil

    -- 032: the field state the job starts from, for job types that record
    -- one (JOB_TYPES' startState - fertilize's spray level, the weed state
    -- for herbicide/weed/hoe). Recorded at generation, put back at
    -- allocation (TCFieldPreparation), and what fertilize/herbicide
    -- progress is measured against, so it's sent to clients too.
    self.startState = nil

    -- 286: a plough job on a player farm's field, whether subsoiled ground
    -- counts as ploughed. Set on the server at allocation, saved, sent to
    -- clients (each measures the progress itself). nil until then, and for
    -- every other job.
    self.countsSubsoiling = nil

    -- 072, server-only, saved: a joyrider plow job leaves its field as it is
    -- at allocation (TCFieldPreparation), ruts and grass and all, and may
    -- lead to a grass sow job when it's done (TheContractorJoyriders:
    -- onJobCompleted).
    self.keepFieldState = false
    self.followOnSow = false

    -- 032, server-only, saved: the baseline a serverMeasured job's progress
    -- is measured against, set once its field has been prepared at
    -- allocation - litres of windrow spawned (tedder/bale), weed area at the
    -- start (weed/hoe), bales spawned (bale wrap, straw delivery). nil
    -- until then. 075: a fly-tipping job's pile size, set at creation.
    self.workTotal = nil
    -- Bale wrap and straw delivery only (server-only, saved): uniqueIds of
    -- the bales spawned for the job, removed again once it's over.
    self.spawnedBaleIds = {}
    -- 075, fly-tipping only (server-only, saved): item uniqueIds of the
    -- pile's pieces still out there (a piece taken to a skip comes off),
    -- and how many have been taken. workTotal is the pile's size.
    self.debrisIds = {}
    self.debrisDisposed = 0
    -- 075: where the pile was dumped, { x, z } (its pieces go back there if
    -- they roll off, and the map's circle is on it). Saved and sent to
    -- clients; nil for every other job, and for a pile from before it was
    -- kept.
    self.dumpSite = nil
    -- 222: roadside verge cutting's verges (TheContractorRoadsideVerges):
    -- { offerId, metres, sections }. Saved and sent to clients (their
    -- geometry and which are done; the cells measured are the server's).
    -- nil for every other job.
    self.verge = nil
    -- 230: a silage job's farmer's bunker (TheContractorSilage): its crop,
    -- yard, placeable and index, target litres and area. Saved and sent to
    -- clients. nil for every other job.
    self.silage = nil

    -- 076: real-time ms left in a completed player-driven job's grace
    -- period (TheContractorJobs.GRACE_PERIOD_MS), while its field can still
    -- be worked to finish it off. nil otherwise. Counted down on every
    -- machine, sent to clients and saved.
    self.graceRemainingMs = nil

    -- 032: why work is on hold for supplies, or nil - "noStock" (the farm
    -- is out of what the job's equipment needs), "wrongFill" (a tank
    -- holds something else) or, with the autoRefill setting off,
    -- "needsFill" (a tank's empty for the player to fill). 150 adds ADS's
    -- holds. supplyFillTypeName is the product concerned.
    -- Server-authoritative, re-derived every TCJobSupplies poll (so not
    -- saved), synced via TCJobSupplyStatusEvent.
    self.supplyStatus = nil
    self.supplyFillTypeName = nil

    -- 044: the worker operation skill the work uses (a
    -- TheContractorWorker.SKILLS key), decided once at creation by
    -- TheContractorJobGeneration.getOperationSkill - a sow job's seeding or
    -- planting depends on the field's planned crop, which could change
    -- later. Sent to clients; see getOperationSkill for older saves.
    self.operationSkill = nil

    -- 045 (see TCJobConsequences): hired-worker jobs only. startCondition
    -- is each piece of equipment's damage/wear when the worker set off -
    -- { [vehicleId] = { damage, wear, adsCondition } }, adsCondition only
    -- for a machine ADS manages (080 reads it for job quality) -
    -- server-only, saved while the job runs. workerReports is what each worker did to the machines (extra
    -- wear, washed or not), set on completion, sent to clients and saved.
    -- washVehicleIds (server-only, saved) is what gets washed when the
    -- cooldown ends; washMinutes (server-only, transient) the washing time
    -- the cooldown adds.
    self.startCondition = nil
    self.workerReports = {}
    self.washVehicleIds = nil
    self.washMinutes = nil

    -- 100: a workshop job's customer machine and contract, nil for every
    -- other job (TheContractorRepairContracts; fieldId is 0). Sent to
    -- clients: vehicleId, vehicleName, kind, severity, offerExpiresDay,
    -- quotePrice (ADS's quote at the price level of the day it was made),
    -- partsCost (the parts and materials in it, which the price is worked
    -- out from; nil on a job from before it was kept), acceptedAt (game
    -- minutes, for the speed reputation; nil until accepted), requiredTools, serviceLevel,
    -- operatingHours and
    -- 101's fieldId (a breakdown's field, nil otherwise; its serviceLevel is
    -- ADS's field service, "player" or "mobile"). Saved too, and
    -- server-only: vehicleUniqueId, zoneUniqueId, and space, its place in the
    -- zone (258).
    self.workshop = nil

    -- 106: a spilt crop's urgent clear-up job's spill (TheContractorCropSpill:
    -- what lies where, and what a miss costs), nil for every other job.
    -- Saved and sent to clients.
    self.spill = nil

    -- 124: a yard bale job's order and drop area (TheContractorYardBales),
    -- nil for every other job. Saved and sent to clients.
    self.yardDelivery = nil

    -- 126: a farmer's load to sell, their trailer and why
    -- (TheContractorYardHaul), nil for every other job. Saved and sent to
    -- clients.
    self.yardHaul = nil

    -- 237: a farmer's pallets to sell, and why (TheContractorYardPallets),
    -- nil for every other job. Saved and sent to clients.
    self.yardPallets = nil

    -- 254: a farmer's animals to sell, their trailer and why
    -- (TheContractorYardAnimals), nil for every other job. Saved and sent to
    -- clients.
    self.yardAnimals = nil

    -- 271: a farmer's new machine to fetch from the shop
    -- (TheContractorTransport), nil for every other job. Saved and sent to
    -- clients.
    self.transport = nil

    -- 127: a farmer's machine run dry on their field, and why
    -- (TheContractorEmergencyRefuel), nil for every other job. Saved and
    -- sent to clients.
    self.refuel = nil

    -- 110: who the job is for, a TheContractorFarmers person id (a farmer
    -- or the local official), set as it's created (TheContractorFarmers:
    -- getCustomerIdForJob). nil for an ADS repair contract. Saved and sent
    -- to clients; read it through getCustomer/getCustomerName.
    self.customerId = nil

    -- 141: the machinery auction (137) an attend job is for, by its id, nil
    -- for every other job. Saved and sent to clients.
    self.auctionId = nil

    -- 152: the auction lot a farmer wants inspected and who's asking
    -- (TCLotInspections), nil for every other job. Saved and sent to
    -- clients (where ADS's log stood, server only).
    self.lotInspection = nil

    -- How an offer from the hourly roll found the company: "reputation"
    -- (it would have come without any advert, or the daily floor's) or the
    -- advert campaign's level key (TheContractorAdvertising.LEVELS) whose
    -- share of the roll it fell in (TheContractorJobGeneration:
    -- getOfferSource). nil for every other job (random events, the console).
    -- Saved and sent to clients.
    self.offerSource = nil

    -- 203: work on the farm's own field (TCOwnFieldJobs), for nobody: no
    -- price, customer, reputation or quality score, made already accepted.
    -- Saved and sent to clients.
    self.ownField = false

    -- 203, server-only, saved: the windrow an own-field bale job bales, by
    -- fill type name, the one lying on the field when it was made (hay or
    -- straw, or fresh grass for silage). nil: the crop's own
    -- (TCFieldPreparation.getJobWindrowFillType).
    self.windrowFillTypeName = nil

    -- 204: an own-field job posted to the other companies (TCOwnJobPosting),
    -- nil for one that never was: { state ("open", "taken" or "returned"),
    -- pricePercent (of the suggestion), price (unscaled), askedFarmIds,
    -- declinedBy = { [farmId] = true }, lapseDay, contractorFarmId,
    -- contractorJobId }. Saved and sent to clients.
    self.posting = nil

    -- 204: the contractor's copy of a posted job: the poster's job,
    -- { farmId, jobId }, and the farm it's for (its customer, a player farm,
    -- so customerId is nil). customerFarmId stays once postedJob is let go
    -- (the poster's deleted); customerFarmGone says its farm's gone. Saved
    -- and sent to clients.
    self.postedJob = nil
    self.customerFarmId = nil
    self.customerFarmGone = false

    -- A hired harvest on a player farm's field (203, 204): the silo picked
    -- for its crop (TCCropSilo), the placeable's uniqueId on the server
    -- (saved; a posted job's contractor copy has its poster's), its network
    -- object id on a client (nil: none, or it's gone). cropSiloNotified,
    -- server-only: the silo its players were last told the crop went in
    -- instead.
    self.cropSiloUniqueId = nil
    self.cropSiloObjectId = nil
    self.cropSiloNotified = nil

    return self
end

-- 203: work on the farm's own field, for nobody.
function TheContractorJob:isOwnField()
    return self.ownField == true
end

-- 204: another farm's own-field job this farm has taken on.
function TheContractorJob:isPostedJob()
    return self.postedJob ~= nil or self.customerFarmId ~= nil or self.customerFarmGone
end

-- 204: the job's field and crop are a player farm's, not a customer's: the
-- farm's own field (203) or a posted job's (204). Nothing's laid out on it
-- or cleared from it, and a hired harvest's crop goes to that farm's silos.
function TheContractorJob:isOnPlayerField()
    return self:isOwnField() or self:isPostedJob()
end

-- 204: the farm whose crop and field it is (isOnPlayerField), or nil.
function TheContractorJob:getFieldFarmId()
    if self:isOwnField() then
        return self.farmId
    end
    return self.customerFarmId
end

-- 204: live and posted to the other companies, not back yet (open or
-- taken): its own farm can't work it.
function TheContractorJob:isPostedOut()
    return self.posting ~= nil and (self.posting.state == "open" or self.posting.state == "taken") and
        not self:isTerminal()
end

-- 100: a workshop job (a customer's machine in a repair zone), not field
-- work.
function TheContractorJob:isWorkshop()
    return self.workshop ~= nil
end

-- 132: whether the job's work can start today (its ready day has come).
function TheContractorJob:isReady()
    return self.readyDay == nil or g_currentMission.environment.currentMonotonicDay >= self.readyDay
end

-- 132: the ready day while it's still to come, else nil.
function TheContractorJob:getFutureReadyDay()
    if self:isReady() then
        return nil
    end
    return self.readyDay
end

-- Where the job is, for lines that would name its field: the field's name,
-- or a workshop job's machine (and a breakdown's field, 101, or a favour's
-- yard or field, 116).
function TheContractorJob:getLocationText()
    if self.workshop ~= nil then
        if self.workshop.fieldId ~= nil then
            return string.format(g_i18n:getText("tc_breakdown_location"), self.workshop.vehicleName or "?",
                TCFieldIds.getName(self.workshop.fieldId))
        end
        -- 116: a favour's machine in its farmer's yard.
        if self.workshop.yardFarmlandId ~= nil then
            return string.format(g_i18n:getText("tc_favour_locationYard"), self.workshop.vehicleName or "?",
                self:getCustomerName() or "?")
        end
        return self.workshop.vehicleName or "?"
    end
    local name = TCFieldIds.getName(self.fieldId)
    -- 234: bales to the edge of a farmer's field: "Tom's field 12".
    if self:isFieldDrop() then
        return string.format(g_i18n:getText("tc_yardBales_fieldLocation"), self:getCustomerName() or "?", name)
    end
    -- 124, 126: "Tom's yard".
    if self:isYardJob() then
        return string.format(g_i18n:getText("tc_yardBales_location"), self:getCustomerName() or "?")
    end
    -- 152: "Lot 12 at the auction on Field 34".
    if self.lotInspection ~= nil then
        return string.format(g_i18n:getText("tc_lotInspection_location"), self.lotInspection.lotNumber, name)
    end
    -- 107: "Roads around Field 12".
    local jobDef = TheContractorJobGeneration ~= nil and TheContractorJobGeneration.JOB_TYPES[self.jobType] or nil
    if jobDef ~= nil and jobDef.locationKey ~= nil then
        return string.format(g_i18n:getText(jobDef.locationKey), name)
    end
    return name
end

-- 044: operationSkill, worked out on first use for a job from before it
-- was recorded.
function TheContractorJob:getOperationSkill()
    if self.operationSkill == nil then
        self.operationSkill = TheContractorJobGeneration.getOperationSkill(self.jobType, self.fieldId)
    end
    return self.operationSkill
end

-- 044: "Planting", "Harvesting", ... or nil if the job type has no skill.
function TheContractorJob:getOperationSkillText()
    local skill = self:getOperationSkill()
    return skill ~= nil and g_i18n:getText("tc_skill_" .. skill) or nil
end

-- Whether work on the job is on hold waiting for supplies (032).
function TheContractorJob:isWaitingForSupplies()
    return self.supplyStatus ~= nil
end

-- "Seeds", "Liquid fertilizer" - the product a supply status is about, or
-- for a machine needing a service or repair (150) the machine's name.
function TheContractorJob:getSupplyFillTypeTitle()
    if TCADSWorkerRefusal ~= nil and TCADSWorkerRefusal.isHoldStatus(self.supplyStatus) then
        return tostring(self.supplyFillTypeName)
    end
    local fillTypeIndex = self.supplyFillTypeName ~= nil and
        g_fillTypeManager:getFillTypeIndexByName(self.supplyFillTypeName) or nil
    return fillTypeIndex ~= nil and g_fillTypeManager:getFillTypeTitleByIndex(fillTypeIndex) or
        tostring(self.supplyFillTypeName)
end

-- Player-facing "Waiting for Seeds" / "Tank holds Herbicide" line.
function TheContractorJob:getSupplyStatusText()
    if self.supplyStatus == nil then
        return nil
    end
    return string.format(g_i18n:getText("tc_supplies_status_" .. self.supplyStatus), self:getSupplyFillTypeTitle())
end

-- In-game minutes from work starting to completion, or nil if either end
-- wasn't recorded (e.g. completed before 029 existed).
function TheContractorJob:getTimeTakenMinutes()
    if self.workStartedAt == nil or self.completedAt == nil then
        return nil
    end
    return math.max(0, self.completedAt - self.workStartedAt)
end

-- "2h 05m" style, or "-" when there's nothing to show.
function TheContractorJob.formatMinutes(minutes)
    if minutes == nil then
        return "-"
    end
    local rounded = math.floor(minutes + 0.5)
    return string.format(g_i18n:getText("tc_summary_duration"), math.floor(rounded / 60), rounded % 60)
end

-- One-line completion summary (029): "<title> on <field>: 2h 05m, fuel
-- €340 (120 l), quality 86%". Shared by the completion notification and
-- the Overview tab's last-job line.
function TheContractorJob:getSummaryText()
    -- 100: no field, fuel or crew time to speak of.
    if self.workshop ~= nil then
        return string.format(g_i18n:getText("tc_repair_summaryLine"), self:getTypeText(),
            self.workshop.vehicleName or "?")
    end
    -- 141: just went along (165: to the auction or the show).
    if self.auctionId ~= nil then
        local key = TCAuctionAttendance.getJobKind(self) == "show" and "tc_attendShow_summaryLine" or
            "tc_attendAuction_summaryLine"
        return string.format(g_i18n:getText(key), self:getLocationText())
    end
    -- 124, 126: to or from a farmer's yard, no field.
    if self:isYardJob() then
        local key = self.yardDelivery == nil and "tc_yardHaul_summaryLine" or
            "tc_yardBales_summaryLine"
        -- 279: or fetched from it.
        if self.yardDelivery ~= nil and self.yardDelivery.collect then
            key = "tc_collectBales_summaryLine"
        end
        return string.format(g_i18n:getText(key), self:getDisplayTitle(), self:getLocationText())
    end
    -- 203: the farm's own field has no quality score.
    if self:isOwnField() then
        return string.format(g_i18n:getText("tc_summary_lineOwnField"), self:getDisplayTitle(),
            TCFieldIds.getName(self.fieldId),
            TheContractorJob.formatMinutes(self:getTimeTakenMinutes()),
            g_i18n:formatMoney(self.fuelCost, 0, true, true), self.fuelUsedLiters)
    end
    return string.format(g_i18n:getText("tc_summary_line"), self:getDisplayTitle(),
        TCFieldIds.getName(self.fieldId),
        TheContractorJob.formatMinutes(self:getTimeTakenMinutes()),
        g_i18n:formatMoney(self.fuelCost, 0, true, true), self.fuelUsedLiters, self.qualityScore or 0)
end

-- The price at FS25_EconomyScale's price level (TCEconomyScale).
function TheContractorJob:getPrice()
    return TCEconomyScale.scale(self.basePrice)
end

function TheContractorJob:getOfferedPrice()
    return TCEconomyScale.scale(self.baseOfferedPrice)
end

-- Sets the price from an amount at the current price level (a price the
-- player typed, say).
function TheContractorJob:setPrice(price)
    self.basePrice = price / TCEconomyScale.getFactor()
end

-- 049: "Invoiced £X, expected around June 10, Year 2", or "Paid £X" for a
-- job paid on completion.
function TheContractorJob:getPaymentText()
    local amount = g_i18n:formatMoney(self.paymentAmount or self:getPrice(), 0, true, true)
    if self.invoiceDueDay ~= nil then
        return string.format(g_i18n:getText("tc_summary_invoiced"), amount, TCCalendar.formatDay(self.invoiceDueDay))
    end
    return string.format(g_i18n:getText("tc_summary_paid"), amount)
end

-- The player's farm is doing the carting itself: a haulage job allocated
-- to the player (no worker) has to have its crop delivered before it can
-- complete (see TCHaulage / TheContractorJobs:completeJob).
function TheContractorJob:needsPlayerDelivery()
    return self.includesHaulage and self.assignedWorkerId == nil
end

-- 124, 126: a job in a farmer's yard (bales taken there, or a load of
-- theirs to sell, 237: or their pallets, 254: or their animals, 271: or their
-- new machine brought there), the farmer its customer.
function TheContractorJob:isYardJob()
    return self:getYardData() ~= nil
end

-- A yard job's own table, whichever kind it is: each has the farmerId and
-- yardFarmlandId.
function TheContractorJob:getYardData()
    return self.yardDelivery or self.yardHaul or self.yardPallets or self.yardAnimals or self.transport
end

-- 234: bales to the edge of a farmer's field (a farmer with no yard
-- answering a bale advert), not their yard: no telehandler there. 254: or
-- a trailer of animals waiting on one, with no room for it in the yard.
function TheContractorJob:isFieldDrop()
    if self.yardAnimals ~= nil then
        return (self.yardAnimals.fieldId or 0) ~= 0
    end
    return self.yardDelivery ~= nil and self.yardDelivery.fieldDrop == true
end

-- 093: no hired crew - the farm's player(s) do it themselves.
function TheContractorJob:isPlayerDriven()
    return self.assignedWorkerId == nil and self.haulerWorkerId == nil
end

-- 093: the player who took a player-driven job on, or "A player" for a job
-- allocated before that was recorded.
function TheContractorJob:getPlayerName()
    if self.allocatedPlayerName ~= nil and self.allocatedPlayerName ~= "" then
        return self.allocatedPlayerName
    end
    return g_i18n:getText("tc_logbook_aPlayer")
end

-- Every hired worker on the job - the operator, plus the hauler on a
-- two-worker haulage job. Empty for a player-driven job.
function TheContractorJob:getWorkerIds()
    local ids = {}
    if self.assignedWorkerId ~= nil then
        table.insert(ids, self.assignedWorkerId)
    end
    if self.haulerWorkerId ~= nil then
        table.insert(ids, self.haulerWorkerId)
    end
    return ids
end

-- 216: the job's observers, a copy.
function TheContractorJob:getObserverIds()
    local ids = {}
    for _, id in ipairs(self.observerWorkerIds or {}) do
        table.insert(ids, id)
    end
    return ids
end

function TheContractorJob:isObserver(workerId)
    for _, id in ipairs(self.observerWorkerIds or {}) do
        if id == workerId then
            return true
        end
    end
    return false
end

-- 216: everyone out with the job, crew first then observers: who goes
-- busy, into the cooldown and back with it.
function TheContractorJob:getCrewAndObserverIds()
    local ids = self:getWorkerIds()
    for _, id in ipairs(self.observerWorkerIds or {}) do
        table.insert(ids, id)
    end
    return ids
end

-- Every vehicle the job holds - the rigged field equipment plus any hidden
-- haulage equipment.
function TheContractorJob:getAllEquipmentIds()
    local ids = {}
    for _, id in ipairs(self.assignedEquipmentIds) do
        table.insert(ids, id)
    end
    for _, id in ipairs(self.haulageEquipmentIds) do
        table.insert(ids, id)
    end
    return ids
end

-- Falls back to the field's current crop for a harvest job that predates
-- fruitTypeName being recorded, and to its planned crop for a sow job that
-- does (on the server only: clients don't have the plan).
function TheContractorJob:getFruitTypeIndex()
    local fruitTypeName = self.fruitTypeName
    local jobDef = TheContractorJobGeneration.JOB_TYPES[self.jobType]
    if fruitTypeName == nil and jobDef ~= nil then
        if jobDef.cropDependent then
            fruitTypeName = TheContractorJobGeneration.getFieldFruitTypeName(g_fieldManager:getFieldById(self.fieldId))
        elseif jobDef.recordsPlannedCrop then
            fruitTypeName = TheContractorJobGeneration.getFieldPlannedFruitTypeName(
                g_fieldManager:getFieldById(self.fieldId))
        end
    end
    return TheContractorJobGeneration.getFruitTypeIndexByName(fruitTypeName)
end

-- Localized crop name ("Spinach"), or nil if the job has no crop. 124: a
-- yard bale job's is its bales' ("Straw", "Hay"). 126: a farmer's load's
-- is what's in it. 254: their animals' is the animals' own name. 271: a
-- machine to deliver's is its model.
function TheContractorJob:getCropTitle()
    if self.transport ~= nil then
        return TheContractorTransport.getTitle(self.transport)
    end
    if self.yardAnimals ~= nil then
        return TheContractorYardAnimals.getTitle(self.yardAnimals.subTypeName)
    end
    local yard = self.yardDelivery or self.yardHaul or self.yardPallets
    if yard ~= nil then
        return TheContractorYardBales.getFillTypeTitle(yard)
    end
    local fruitTypeIndex = self:getFruitTypeIndex()
    if fruitTypeIndex == nil then
        return nil
    end
    local fillType = g_fruitTypeManager:getFillTypeByFruitTypeIndex(fruitTypeIndex)
    return fillType ~= nil and fillType.title or nil
end

-- "Harvest", "Cultivate", "Mow", ... - or "Harvest & Haul"/"Bale &
-- Deliver" for a haulage job. A straw delivery is all haulage, so it's
-- just "Deliver Straw". A sow job for a planted crop is "Plant" (getTypeLabel).
function TheContractorJob:getTypeText()
    local jobDef = TheContractorJobGeneration.JOB_TYPES[self.jobType]
    local isExtraHaulage = self.includesHaulage and not (jobDef ~= nil and jobDef.deliveryOnly)
    return g_i18n:getText("tc_jobType_" .. self:getTypeLabel() .. (isExtraHaulage and "Haul" or ""))
end

-- The suffix of this job's tc_jobType_ key: its type, or "plant" for a sow
-- job whose crop is planted (TheContractorJobGeneration.getTypeLabel). From
-- the recorded crop, so clients get the same answer.
function TheContractorJob:getTypeLabel()
    return TheContractorJobGeneration.getTypeLabel(self.jobType, self:getFruitTypeIndex())
end

-- "Harvest (Spinach)" for crop jobs, plain "Cultivate" otherwise, and
-- "Harvest & Haul (Spinach)" for a haulage job.
function TheContractorJob:getDisplayTitle()
    local typeText = self:getTypeText()
    -- 100: "Workshop repair (Fendt 942 Vario)".
    if self.workshop ~= nil then
        return string.format("%s (%s)", typeText, self.workshop.vehicleName or "?")
    end
    -- 152: "Lot Inspection (Lot 12)".
    if self.lotInspection ~= nil then
        return string.format("%s (%s)", typeText,
            string.format(g_i18n:getText("tc_lotInspection_lot"), self.lotInspection.lotNumber))
    end
    local cropTitle = self:getCropTitle()
    if cropTitle == nil then
        return typeText
    end
    return string.format("%s (%s)", typeText, cropTitle)
end

-- A table row's Type cell: the display title, but a workshop job's is just
-- its type, since a machine name doesn't fit the column (the details
-- panel names the machine).
function TheContractorJob:getListTitle()
    if self.workshop ~= nil then
        return self:getTypeText()
    end
    return self:getDisplayTitle()
end

-- A table row's Field cell: a number or "-", never words. The field's name
-- (a breakdown's field for a workshop job), the yard's farmland id for a
-- job in a farmer's yard (124, 126, and 116/123's machines in one), and "-"
-- for a machine in one of our repair zones or (107) a job whose field only
-- says where it is (offField; 127's refuel and 152's lot are on their
-- field).
function TheContractorJob:getListFieldText()
    local function fieldName(fieldId)
        return TCFieldIds.getName(fieldId)
    end
    local function farmlandText(farmlandId)
        return farmlandId ~= nil and farmlandId ~= 0 and tostring(farmlandId) or "-"
    end
    if self.workshop ~= nil then
        if self.workshop.fieldId ~= nil then
            return fieldName(self.workshop.fieldId)
        end
        return farmlandText(self.workshop.yardFarmlandId)
    end
    -- 234: bales to the edge of a farmer's field: that field.
    if self:isFieldDrop() then
        return fieldName(self.fieldId)
    end
    if self:isYardJob() then
        return farmlandText(self:getYardData().yardFarmlandId)
    end
    local jobDef = TheContractorJobGeneration ~= nil and TheContractorJobGeneration.JOB_TYPES[self.jobType] or nil
    if jobDef ~= nil and jobDef.offField and self.refuel == nil and self.lotInspection == nil then
        return "-"
    end
    -- 230: the field, then the farmland of the farmer's yard its bunker's in.
    if self.silage ~= nil then
        return string.format(g_i18n:getText("tc_silage_listField"), fieldName(self.fieldId),
            farmlandText(self.silage.yardFarmlandId))
    end
    return fieldName(self.fieldId)
end

-- 110: the person the job is for (a farmer or the local official), or nil
-- for none (an ADS repair contract).
function TheContractorJob:getCustomer()
    local tc = g_currentMission.TheContractor
    if self.customerId == nil or tc == nil or tc.Farmers == nil then
        return nil
    end
    return tc.Farmers:getPerson(self.customerId)
end

-- 204: a posted job's is the farm it's for (its company's name).
function TheContractorJob:getCustomerName()
    if self.customerFarmGone then
        return g_i18n:getText("tc_postJob_formerFarm")
    end
    if self.customerFarmId ~= nil then
        return TCOwnJobPosting.getFarmName(self.customerFarmId)
    end
    local customer = self:getCustomer()
    return customer ~= nil and customer.name or nil
end

function TheContractorJob:canTransitionTo(newState)
    local allowed = TheContractorJob.VALID_TRANSITIONS[self.state]
    return allowed ~= nil and allowed[newState] == true
end

-- completed/declined/missed - the states with no way out.
function TheContractorJob:isTerminal()
    local allowed = TheContractorJob.VALID_TRANSITIONS[self.state]
    return allowed == nil or next(allowed) == nil
end

-- Flips state if legal, returns true/false. Callers (TheContractorJobs) own
-- persistence/broadcast — this is just the state-machine guard.
function TheContractorJob:transitionTo(newState)
    if not self:canTransitionTo(newState) then
        TCLog.warning("TheContractor: job %s illegal transition %s -> %s", tostring(self.id), self.state,
            tostring(newState))
        return false
    end

    self.state = newState
    return true
end
