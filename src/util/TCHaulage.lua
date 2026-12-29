-- Harvest & haul (035): what happens to the crop on a harvest job, since
-- nobody drives a trailer alongside our AI combine.
--
--   Auto-empty   a job's combine is emptied once its tank passes
--                AUTO_EMPTY_FILL_RATIO - the client's (or, on a two-worker
--                haulage job, our unseen hauler's) carts take it away. Left
--                alone it would fill up and sit waiting for a trailer
--                (AIDriveStrategyCombine never stops the AI job for a full
--                tank), which the stuck watchdog (021) would misread as
--                stuck. Applies to every harvest job except a player-driven
--                haulage job, where the player is the one doing the carting.
--                Each load our hauler takes burns its tractor's diesel
--                (TCJobFuel.burnCartingFuel).
--                A player-driven combine is only emptied while it's on the
--                job's farmland and holding the job's crop, so it's never
--                touched working the player's own fields. While the job's
--                under way it can't unload the job's crop anywhere (the
--                unloading lock below), and whatever's left goes when the
--                job ends: the crop is the customer's, not the player's.
--                203: on the farm's own field the crop is the farm's: a
--                hired crew carts it to the farm's own silos instead
--                (storeOwnCrop), held when there's no room (getOwnCropHold),
--                and a player's combine is the player's to empty.
--
--   Delivery     a player-driven haulage job has to get the crop to its
--                selling point (picked at generation, like vanilla's
--                HarvestMission). Same mechanism vanilla uses: a tracker
--                object registered in the station's `missions` table gets
--                the matching deliveries through fillSold instead of them
--                being sold (SellingStation:addFillLevelFromTool). Once
--                requiredLiters is in, the tracker drops out and anything
--                more sells normally - the player keeps the excess.
--                067 delivers straw bales the same way, to a station with
--                a bale trigger (findBaleDeliveryStation): bale & deliver
--                (a bale job with includesHaulage) and straw delivery. A
--                bale tipped into a BaleUnloadTrigger reaches the station's
--                addFillLevelFromTool like any other load. Counted in
--                litres by fill type + farm, like the crop - the farm's own
--                straw sold there counts too. 126 sells a farmer's
--                trailer load the same way, and 237 their pallets, at a
--                station with a pallet trigger (findPalletDeliveryStation).
--
-- Server-only apart from the display state (deliveredLiters/requiredLiters/
-- deliveryStationName), which rides on the job snapshot and
-- TCJobDeliveryEvent. Trackers are live objects, never saved - re-registered
-- on the first update after load (resumeDeliveriesAfterLoad).

TCHaulage = {}

TCHaulage.AUTO_EMPTY_FILL_RATIO = 0.75

-- Share of the litres expected that has to be delivered - vanilla
-- HarvestMission's own success factor, allowing for losses and headlands
-- (a part-bale left in the baler, a bale that rolled off).
TCHaulage.DELIVERY_SUCCESS_FACTOR = 0.93

-- A harvest's crop (getHarvestDeliveryTarget): its target ends up measured
-- from what was actually threshed, so all that's allowed for is what stays
-- behind in the machines and the odd spill.
TCHaulage.HARVEST_SUCCESS_FACTOR = 0.97

-- Auto-empty checks and delivery-progress syncing share TCJobProgress's
-- cadence - nothing to gain checking fill levels more often than that.
TCHaulage.POLL_INTERVAL_MS = TCJobProgress.POLL_INTERVAL_MS

-- jobId -> tracker currently registered in a selling station
local trackersByJobId = {}
-- jobId -> true for jobs whose delivery progress changed since last sync
local dirtyJobIds = {}
-- jobId -> { liters, loggedLiters }: the job's crop sold by its farm while
-- its tracker was waiting for it (issue #8's log, sellFillType below).
local soldWhileDelivering = {}
local accumulatedMs = 0
local hasResumedAfterLoad = false
-- The job whose laid-out bale a BaleUnloadTrigger is selling right now
-- (whose bale below), only while vanilla's update runs.
local routedJobId = nil
-- jobId -> g_time of the last wrong-station warning, so a loader tipping a
-- stack doesn't warn once a bale.
local wrongStationWarnedAt = {}

-- Time between two wrong-station warnings for the same job.
TCHaulage.WRONG_STATION_WARNING_MS = 10000

-- Issue #8: a log line each time a tracker's progress passes another
-- LOG_STEPS'th of the job, and each SOLD_LOG_LITERS of the job's crop sold
-- for its farm instead of being taken while the tracker's waiting. A tip
-- arrives a frame at a time, so neither logs every load.
TCHaulage.LOG_STEPS = 10
TCHaulage.SOLD_LOG_LITERS = 1000

function TCHaulage.reset()
    trackersByJobId = {}
    dirtyJobIds = {}
    soldWhileDelivering = {}
    accumulatedMs = 0
    hasResumedAfterLoad = false
    routedJobId = nil
    wrongStationWarnedAt = {}
end

local function isActiveJob(job)
    return job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS
end

-- Delivery station ------------------------------------------------------------

-- Whether a farm may unload at a station at all: the check a tipping
-- trailer meets (Dischargeable:getCanDischargeToObject, through the unload
-- trigger) and SellingStation:addFillLevelFromTool's storage access. A
-- selling point that stores what it's given (a farm silo some mod has made
-- a selling point, a factory) refuses a farm without access to its storage,
-- and a tip there falls back to the ground, which on land the farm doesn't
-- own is "no access to this land". No check to make: allowed.
local function isFarmAllowed(station, farmId)
    if farmId == nil or station.getIsFillAllowedFromFarm == nil then
        return true
    end
    return station:getIsFillAllowedFromFarm(farmId) == true
end

-- 176: whether a station is a real selling point the farm may use, not
-- scenery. Not one hidden from the Prices menu (hideFromPricesMenu:
-- vanilla's for a production still under construction, a map's for an
-- extension that's not a selling point of its own, such as Geistal's farm
-- biogas plant), since the player couldn't look its price up either. Nor
-- one owned by another farm the job's farm can't use (canFarmAccessOtherId,
-- which allows everyone's (0), its own and a farm it contracts for; any
-- player farm's is now refused below, so this is left for a mod's owner
-- id past the player farms).
-- Issue #10: one owned by nobody (AccessHandler.NOBODY, farm 15) is fine.
-- That's what a placeable that comes with its farmland belongs to while
-- nobody owns the land (Witcombe's bale points), and vanilla sells there all
-- the same.
-- Never one a player farm owns, the job's own included: a customer's crop
-- goes to market, not into a player's production or silo (which would be
-- paid for the job and keep the crop too). Map-owned (0) and nobody's (15)
-- are the only owners left.
local function isPlayerFarmId(farmId)
    local maxFarmId = FarmManager ~= nil and FarmManager.MAX_FARM_ID or 8
    return farmId >= 1 and farmId <= maxFarmId
end

local function isUsableStation(station, farmId)
    if station.hideFromPricesMenu then
        return false
    end
    local placeable = station.owningPlaceable
    if placeable == nil or placeable.getOwnerFarmId == nil then
        return true
    end
    local ownerFarmId = placeable:getOwnerFarmId()
    if ownerFarmId == nil or (AccessHandler ~= nil and ownerFarmId == AccessHandler.NOBODY) then
        return true
    end
    if isPlayerFarmId(ownerFarmId) then
        return false
    end
    local accessHandler = g_currentMission.accessHandler
    if farmId == nil or accessHandler == nil or accessHandler.canFarmAccessOtherId == nil then
        return true
    end
    return accessHandler:canFarmAccessOtherId(farmId, ownerFarmId) == true
end

-- A trigger only bales, logs or pallets go into, never a tipped load.
local function isItemTrigger(trigger)
    if trigger.isa == nil then
        return false
    end
    for _, class in ipairs({ BaleUnloadTrigger, WoodUnloadTrigger, PalletUnloadTrigger }) do
        if class ~= nil and trigger:isa(class) then
            return true
        end
    end
    return false
end

-- The first of a station's unload triggers that takes a tipped load of
-- this fill type: the station accepting it isn't enough, a trigger can be
-- narrower (its own fillTypes).
local function findBulkTrigger(station, fillTypeIndex)
    for _, trigger in ipairs(station.unloadTriggers or {}) do
        if not isItemTrigger(trigger) and trigger.getIsFillTypeSupported ~= nil and
            trigger:getIsFillTypeSupported(fillTypeIndex) then
            return trigger
        end
    end
    return nil
end

-- Whether a tipped load of this fill type has a trigger to go into. A
-- station with no trigger list to go on is taken at its word.
local function hasBulkTriggerFor(station, fillTypeIndex)
    return station.unloadTriggers == nil or findBulkTrigger(station, fillTypeIndex) ~= nil
end

-- The first of a station's unload triggers that's a bale trigger taking
-- bales of this fill type - BaleUnloadTrigger:getIsBaleSupportedByUnloadTrigger's
-- own checks, less the bale itself.
local function findBaleTrigger(station, fillTypeIndex)
    if BaleUnloadTrigger == nil then
        return nil
    end
    for _, trigger in ipairs(station.unloadTriggers or {}) do
        if trigger.isa ~= nil and trigger:isa(BaleUnloadTrigger) and
            (trigger.supportedFillTypes == nil or trigger.supportedFillTypes[fillTypeIndex] ~= nil) and
            trigger:getIsFillTypeAllowed(fillTypeIndex) and trigger:getIsFillTypeSupported(fillTypeIndex) and
            trigger:getIsToolTypeAllowed(ToolType.BALE) then
            return trigger
        end
    end
    return nil
end

-- 237: the first of a station's unload triggers that's a pallet trigger
-- taking pallets of this fill type (PalletUnloadTrigger's own check).
local function findPalletTrigger(station, fillTypeIndex)
    if PalletUnloadTrigger == nil then
        return nil
    end
    for _, trigger in ipairs(station.unloadTriggers or {}) do
        if trigger.isa ~= nil and trigger:isa(PalletUnloadTrigger) and trigger.getIsFillTypeSupported ~= nil and
                trigger:getIsFillTypeSupported(fillTypeIndex) then
            return trigger
        end
    end
    return nil
end

-- 162: whether farmId can deliver fillTypeIndex to station - as a tipped
-- load, or as bales (asBales), or (237) as pallets (asPallets). farmId nil:
-- any farm, so only the triggers are checked.
-- 176: and the station is a real one the farm may use (isUsableStation).
function TCHaulage.canFarmDeliver(station, farmId, fillTypeIndex, asBales, asPallets)
    if station == nil or not isUsableStation(station, farmId) or not isFarmAllowed(station, farmId) then
        return false
    end
    if asPallets then
        return findPalletTrigger(station, fillTypeIndex) ~= nil
    end
    if asBales then
        return findBaleTrigger(station, fillTypeIndex) ~= nil
    end
    return hasBulkTriggerFor(station, fillTypeIndex)
end

-- 176: where on the map a load of this fill type goes into station: the
-- trigger that takes it (a bale trigger's triggerNode, a tipping trigger's
-- exactFillRootNode), not the placeable's own map marker, which on a
-- station with several unloading points (a farmers' market's grain point
-- and bale point) can be the wrong one. The station's root node if no
-- trigger has a node to go by. x, z, or nil.
function TCHaulage.getDropPosition(station, fillTypeIndex, asBales, asPallets)
    if station == nil then
        return nil
    end
    local node
    if asPallets then
        local trigger = findPalletTrigger(station, fillTypeIndex)
        node = trigger ~= nil and trigger.triggerNode or nil
    elseif asBales then
        local trigger = findBaleTrigger(station, fillTypeIndex)
        node = trigger ~= nil and trigger.triggerNode or nil
    else
        local trigger = findBulkTrigger(station, fillTypeIndex)
        node = trigger ~= nil and (trigger.exactFillRootNode or trigger.aiNode) or nil
    end
    node = node or station.rootNode
    if node == nil then
        return nil
    end
    local x, _, z = getWorldTranslation(node)
    return x, z
end

-- The best-paying selling point for the fill type that farmId can deliver
-- to - vanilla's harvest contract criteria (an owned placeable's selling
-- point allowing missions and accepting the fill type) plus canFarmDeliver.
local function findBestStation(fillTypeIndex, farmId, asBales, asPallets)
    local bestStation, bestPrice = nil, 0
    for _, station in pairs(g_currentMission.storageSystem:getUnloadingStations()) do
        if station.owningPlaceable ~= nil and station.isSellingPoint and station.allowMissions and
            station.acceptedFillTypes ~= nil and station.acceptedFillTypes[fillTypeIndex] and
            TCHaulage.canFarmDeliver(station, farmId, fillTypeIndex, asBales, asPallets) then
            local price = station:getEffectiveFillTypePrice(fillTypeIndex)
            if price > bestPrice then
                bestStation, bestPrice = station, price
            end
        end
    end
    return bestStation
end

-- The selling point paying most for the crop, the same pick vanilla's
-- harvest contracts make (so a mod steering that pick steers ours), unless
-- farmId can't deliver there (162): then the best of the ones it can. nil
-- if nothing on the map takes it.
function TCHaulage.findDeliveryStation(fillTypeIndex, farmId)
    if fillTypeIndex == nil or fillTypeIndex == FillType.UNKNOWN then
        return nil
    end
    local station = HarvestMission.getSellingStationWithHighestPrice(fillTypeIndex)
    if station == nil or TCHaulage.canFarmDeliver(station, farmId, fillTypeIndex, false) then
        return station
    end
    TCLog.info("TheContractor: farm %s can't unload %s at '%s', the best price - looking further",
        tostring(farmId), tostring(g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex)),
        tostring(station:getName()))
    return findBestStation(fillTypeIndex, farmId, false)
end

-- 067: the selling point paying most for the fill type that has a bale
-- trigger taking it - HarvestMission.getSellingStationWithHighestPrice's
-- pick, among the stations bales can actually be tipped into (by farmId,
-- 162). Bales sold there go through SellingStation:addFillLevelFromTool
-- like any load, so the same tracker counts them. nil if nowhere takes
-- them.
function TCHaulage.findBaleDeliveryStation(fillTypeIndex, farmId)
    if fillTypeIndex == nil or fillTypeIndex == FillType.UNKNOWN then
        return nil
    end
    return findBestStation(fillTypeIndex, farmId, true)
end

-- 237: the selling point paying most for the fill type that has a pallet
-- trigger taking it (by farmId, 162), or nil. A pallet sold there goes
-- through SellingStation:addFillLevelFromTool as its owner's, so the same
-- tracker counts it.
function TCHaulage.findPalletDeliveryStation(fillTypeIndex, farmId)
    if fillTypeIndex == nil or fillTypeIndex == FillType.UNKNOWN then
        return nil
    end
    return findBestStation(fillTypeIndex, farmId, false, true)
end

-- What a job delivers: the crop on a harvest job, straw on a bale job
-- (067).
function TCHaulage.getDeliveryFillType(job)
    -- 106: the crop that was spilt. 126: a farmer's load. 237: their
    -- pallets.
    local carried = job.spill or job.yardHaul or job.yardPallets
    if carried ~= nil then
        return g_fillTypeManager:getFillTypeIndexByName(carried.fillTypeName)
    end
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    local fruitTypeIndex = job:getFruitTypeIndex()
    if jobDef == nil or fruitTypeIndex == nil then
        return nil
    end
    if jobDef.deliversBales then
        return TheContractorJobGeneration.getStrawFillType(fruitTypeIndex)
    end
    return g_fruitTypeManager:getFillTypeIndexByFruitTypeIndex(fruitTypeIndex)
end

-- Whether the job's delivery is bales (067's bale & deliver and straw
-- delivery) rather than a tipped load.
function TCHaulage.deliversBales(job)
    if job.spill ~= nil or job.yardHaul ~= nil or job.yardPallets ~= nil then
        return false
    end
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    return jobDef ~= nil and (jobDef.deliversBales == true or jobDef.deliveryOnly == true)
end

-- Remembers a station on the job the way vanilla saves one (owning
-- placeable's uniqueId + unloading station index), plus its name for
-- display.
function TCHaulage.setDeliveryStation(job, station)
    local placeable = station.owningPlaceable
    if placeable == nil then
        return
    end
    job.deliveryStationUniqueId = placeable:getUniqueId()
    job.deliveryStationIndex = g_currentMission.storageSystem:getPlaceableUnloadingStationIndex(placeable, station)
    job.deliveryStationName = station:getName()
    -- 176: worked out again from the new station when it's next asked for.
    job.deliverySpot = nil
end

-- 176: { x, z } of the job's drop point (getDropPosition), for its map
-- marker (TCJobHotspots), or nil. The server works it out from the station
-- when first asked (it's never saved) and it rides on the job snapshot and
-- TCJobDeliveryEvent; a client only ever has what it was sent.
function TCHaulage.getDeliverySpot(job)
    if job.deliverySpot ~= nil or not g_currentMission:getIsServer() then
        return job.deliverySpot
    end
    local fillTypeIndex = TCHaulage.getDeliveryFillType(job)
    local station = TCHaulage.resolveDeliveryStation(job)
    if fillTypeIndex == nil or station == nil then
        return nil
    end
    local x, z = TCHaulage.getDropPosition(station, fillTypeIndex, TCHaulage.deliversBales(job),
        job.yardPallets ~= nil)
    if x ~= nil then
        job.deliverySpot = { x = x, z = z }
    end
    return job.deliverySpot
end

function TCHaulage.resolveDeliveryStation(job)
    if job.deliveryStationUniqueId == nil or job.deliveryStationIndex == nil then
        return nil
    end
    local placeable = g_currentMission.placeableSystem:getPlaceableByUniqueId(job.deliveryStationUniqueId)
    if placeable == nil then
        return nil
    end
    return g_currentMission.storageSystem:getPlaceableUnloadingStation(placeable, job.deliveryStationIndex)
end

-- Expected yield, vanilla HarvestMission:getMaxCutLiters' formula over the
-- whole field area (the field has just been prepared with the job's crop -
-- see TCFieldPreparation - so there's nothing to gain from a density-map
-- scan of what's actually standing).
local function getExpectedLiters(job)
    local field = g_fieldManager:getFieldById(job.fieldId)
    local fruitTypeIndex = job:getFruitTypeIndex()
    if field == nil or fruitTypeIndex == nil then
        return 0
    end

    local multiplier = field:getFieldState():getHarvestScaleMultiplier()
    local pixels = MathUtil.haToSqm(field:getAreaHa() * multiplier) / g_currentMission:getFruitPixelsToSqm()
    return g_fruitTypeManager:getFruitTypeAreaLiters(fruitTypeIndex, pixels, false)
end

-- The straw in a straw delivery's bales (067), as laid out.
local function getSpawnedBaleLiters(job)
    local liters = 0
    for _, uniqueId in ipairs(job.spawnedBaleIds) do
        local bale = g_currentMission.itemSystem:getItemByUniqueId(uniqueId)
        if bale ~= nil then
            liters = liters + bale:getFillLevel()
        end
    end
    return liters
end

-- Whether a job's delivery is a harvest's crop, cut by the player's own
-- combine (not a bale job's straw, a spill or a farmer's load).
function TCHaulage.isHarvestDelivery(job)
    if job.spill ~= nil or job.yardHaul ~= nil or job.yardPallets ~= nil or not job:needsPlayerDelivery() then
        return false
    end
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    return jobDef ~= nil and jobDef.cropDependent == true and not jobDef.deliversBales and not jobDef.deliveryOnly
end

-- Litres the job has to deliver, or nil while that isn't known yet: a
-- bale job's straw is the windrow it's baling, a straw delivery's the
-- bales laid out for it, and both are only there once its field's been
-- laid out (TCFieldPreparation, which calls startDelivery again when it
-- has). Harvest's is the field's expected yield, less
-- HARVEST_SUCCESS_FACTOR, until the field's cut (applyHarvestedTarget);
-- the rest less DELIVERY_SUCCESS_FACTOR, for what's lost along the way.
function TCHaulage.getRequiredLiters(job)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    if jobDef == nil then
        return nil
    end
    -- 106: a share of the spill, with its own allowance for losses.
    if job.spill ~= nil then
        return TheContractorCropSpill.getRequiredLiters(job)
    end
    -- 126: a farmer's trailer load.
    if job.yardHaul ~= nil then
        return (job.yardHaul.liters or 0) * TCHaulage.DELIVERY_SUCCESS_FACTOR
    end
    -- 237: a farmer's pallets.
    if job.yardPallets ~= nil then
        return (job.yardPallets.liters or 0) * TCHaulage.DELIVERY_SUCCESS_FACTOR
    end

    local liters
    if jobDef.deliveryOnly then
        if job.workTotal == nil then
            return nil
        end
        liters = getSpawnedBaleLiters(job)
    elseif jobDef.deliversBales then
        liters = job.workTotal
    else
        liters = getExpectedLiters(job)
    end
    if liters == nil then
        return nil
    end
    if TCHaulage.isHarvestDelivery(job) then
        return liters * TCHaulage.HARVEST_SUCCESS_FACTOR
    end
    return liters * TCHaulage.DELIVERY_SUCCESS_FACTOR
end

-- Delivery tracking -----------------------------------------------------------

-- Duck-typed stand-in for a vanilla mission in SellingStation.missions:
-- addFillLevelFromTool matches on fillTypeIndex + farmId, picks the
-- matching entry with the highest getCompletion(), and calls fillSold on
-- it instead of selling; SellingStation:delete calls onDeleteSellingStation.
-- "Highest" starts from 0 and only a completion above it is picked, so a
-- tracker reporting exactly 0 (nothing delivered yet) is never picked and
-- every load sells instead - vanilla's own missions are always past 0 by
-- then, from their field work. Hence MIN_COMPLETION.
-- Two of a farm's jobs taking the same fill type at the same station: a
-- bale one of them laid out goes to that job alone (routedJobId, whose
-- bale below), whatever their progress. Anything else goes to the one
-- furthest on, and while neither's started, the older (lower id) one:
-- never pairs' order, which made it pot luck.
local TCDeliveryTracker = {}
local TCDeliveryTracker_mt = { __index = TCDeliveryTracker }

TCHaulage.MIN_COMPLETION = 0.001

function TCDeliveryTracker.new(job, station, fillTypeIndex)
    return setmetatable({
        jobId = job.id,
        farmId = job.farmId,
        fillTypeIndex = fillTypeIndex,
        station = station,
    }, TCDeliveryTracker_mt)
end

function TCDeliveryTracker:getJob()
    return g_currentMission.TheContractor.Jobs:getJobById(self.jobId)
end

function TCDeliveryTracker:getCompletion()
    -- 0 is never picked (above): another job's bale passes this one by.
    if routedJobId ~= nil and routedJobId ~= self.jobId then
        return 0
    end
    local job = self:getJob()
    if job == nil or job.requiredLiters <= 0 then
        return 1
    end
    -- Up to half as much again as MIN_COMPLETION, less for each later job.
    local floor = TCHaulage.MIN_COMPLETION * (1 + 1 / (math.max(self.jobId, 1) + 1))
    return math.max(floor, job.deliveredLiters / job.requiredLiters)
end

function TCDeliveryTracker:fillSold(fillDelta)
    local job = self:getJob()
    if job == nil then
        return
    end

    local delivered = math.min(job.deliveredLiters + fillDelta, job.requiredLiters)
    g_currentMission.TheContractor.Jobs:applyJobDelivery(job.farmId, job.id, delivered, job.requiredLiters)
    dirtyJobIds[job.id] = true

    local step = job.requiredLiters > 0 and math.floor(TCHaulage.LOG_STEPS * delivered / job.requiredLiters) or 0
    if step > (self.loggedStep or 0) then
        self.loggedStep = step
        TCLog.info("TheContractor: farm %d job %d: %.0f of %.0f l delivered at '%s'", job.farmId, job.id,
            delivered, job.requiredLiters, tostring(job.deliveryStationName))
    end

    -- Terms met - anything more delivered sells as normal.
    if delivered >= job.requiredLiters then
        TCHaulage.stopDelivery(job)
    end
end

function TCDeliveryTracker:onDeleteSellingStation(station)
    TCLog.warning("TheContractor: job %d delivery station was removed - the crop can't be delivered", self.jobId)
    local job = self:getJob()
    if job ~= nil then
        TCHaulage.stopDelivery(job)
    end
end

-- 162: a station the farm can't unload at (or one that's gone) is swapped
-- for the best one it can, so a job picked before 162, or one whose
-- station has changed hands since, can still be done. 176: likewise one
-- that's scenery (isUsableStation). The station to deliver to, or nil if
-- nowhere takes it (the job keeps its station).
local function moveToUsableStation(job, fillTypeIndex)
    local station = TCHaulage.resolveDeliveryStation(job)
    local asBales = TCHaulage.deliversBales(job)
    -- 237: a farmer's pallets go into a pallet trigger.
    local asPallets = job.yardPallets ~= nil
    if station ~= nil and TCHaulage.canFarmDeliver(station, job.farmId, fillTypeIndex, asBales, asPallets) then
        return station
    end
    local replacement
    if asPallets then
        replacement = TCHaulage.findPalletDeliveryStation(fillTypeIndex, job.farmId)
    elseif asBales then
        replacement = TCHaulage.findBaleDeliveryStation(fillTypeIndex, job.farmId)
    else
        replacement = TCHaulage.findDeliveryStation(fillTypeIndex, job.farmId)
    end
    if replacement == nil then
        TCLog.warning("TheContractor: job %d can't be delivered to '%s' and nowhere else takes it", job.id,
            tostring(job.deliveryStationName))
        return nil
    end
    TCLog.info("TheContractor: job %d delivery moved from '%s' to '%s', which farm %d can unload at", job.id,
        tostring(job.deliveryStationName), tostring(replacement:getName()), job.farmId)
    TCHaulage.setDeliveryStation(job, replacement)
    dirtyJobIds[job.id] = true
    return replacement
end

local function registerTracker(job)
    if trackersByJobId[job.id] ~= nil then
        return true
    end

    local fillTypeIndex = TCHaulage.getDeliveryFillType(job)
    if fillTypeIndex == nil then
        return false
    end

    local station = moveToUsableStation(job, fillTypeIndex)
    if station == nil then
        return false
    end

    local tracker = TCDeliveryTracker.new(job, station, fillTypeIndex)
    station.missions[tracker] = tracker
    trackersByJobId[job.id] = tracker
    return true
end

-- Server-only. Called on allocating a haulage job to the player: works out
-- how much has to be delivered and starts counting deliveries. For a job
-- whose amount isn't known until its field is laid out (getRequiredLiters),
-- that's left until TCFieldPreparation calls this again - with nothing
-- required, the tracker would count the terms as met at once.
function TCHaulage.startDelivery(job)
    if not g_currentMission:getIsServer() or not job:needsPlayerDelivery() then
        return
    end

    local required = TCHaulage.getRequiredLiters(job)
    if required == nil then
        return
    end
    g_currentMission.TheContractor.Jobs:applyJobDelivery(job.farmId, job.id, 0, required)
    dirtyJobIds[job.id] = true
    if TCHaulage.isHarvestDelivery(job) then
        job.harvestedLiters = 0
    end

    if registerTracker(job) then
        TCLog.info("TheContractor: job %d needs %.0f l delivered to %s", job.id, required,
            tostring(job.deliveryStationName))
    end
end

-- Server-only (094). An unallocated job allocated again to a player: what
-- they've delivered so far still counts. If nothing was being counted (a
-- hired crew had it, and carted its own crop away), the player only has to
-- deliver the share of the crop left on the field.
function TCHaulage.resumeDelivery(job)
    if not g_currentMission:getIsServer() or not job:needsPlayerDelivery() then
        return
    end

    if job.requiredLiters <= 0 then
        local required = TCHaulage.getRequiredLiters(job)
        if required == nil then
            return
        end
        local remaining = math.clamp(1 - job.completionPercentage / 100, 0, 1)
        g_currentMission.TheContractor.Jobs:applyJobDelivery(job.farmId, job.id, 0, required * remaining)
        dirtyJobIds[job.id] = true
        if TCHaulage.isHarvestDelivery(job) then
            job.harvestedLiters = 0
        end
    end

    if job.deliveredLiters < job.requiredLiters then
        registerTracker(job)
    end
end

-- Server-only. Stops counting deliveries for a job - terms met, or the job
-- is over. Safe to call for any job.
function TCHaulage.stopDelivery(job)
    soldWhileDelivering[job.id] = nil
    local tracker = trackersByJobId[job.id]
    if tracker == nil then
        return
    end
    trackersByJobId[job.id] = nil
    if tracker.station.missions ~= nil then
        tracker.station.missions[tracker] = nil
    end
end

-- Issue #8 (server): the job's crop sold for its farm while its tracker's
-- still waiting for it, so it wasn't counted for the job. Logged every
-- SOLD_LOG_LITERS a job, saying whether it was the job's own station (a
-- load that should have reached the tracker) or another one.
function TCHaulage.onFillTypeSold(station, farmId, liters, fillTypeIndex, price)
    for jobId, tracker in pairs(trackersByJobId) do
        if tracker.farmId == farmId and tracker.fillTypeIndex == fillTypeIndex then
            local sold = soldWhileDelivering[jobId] or { liters = 0, price = 0, loggedLiters = 0 }
            soldWhileDelivering[jobId] = sold
            sold.liters = sold.liters + liters
            sold.price = sold.price + (price or 0)
            if sold.loggedLiters == 0 or sold.liters - sold.loggedLiters >= TCHaulage.SOLD_LOG_LITERS then
                sold.loggedLiters = sold.liters
                local name = station.getName ~= nil and station:getName() or "?"
                TCLog.info("TheContractor: farm %d job %d: %.0f l of %s sold at '%s' for %.0f while delivering (%s)",
                    farmId, jobId, sold.liters, tostring(g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex)),
                    tostring(name), sold.price, station == tracker.station and "the job's station, not counted" or
                    "another station")
            end
        end
    end
end

if SellingStation ~= nil and SellingStation.sellFillType ~= nil then
    local sellFillType = SellingStation.sellFillType
    SellingStation.sellFillType = function(station, farmId, fillDelta, fillTypeIndex, ...)
        local price = sellFillType(station, farmId, fillDelta, fillTypeIndex, ...)
        if next(trackersByJobId) ~= nil and fillDelta ~= nil and fillDelta > 0 then
            TCHaulage.onFillTypeSold(station, farmId, fillDelta, fillTypeIndex, price)
        end
        return price
    end
end

local function resumeDeliveriesAfterLoad()
    local jobs = g_currentMission.TheContractor.Jobs
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(jobs:getAllJobs(farm.farmId)) do
            if job:needsPlayerDelivery() and job.deliveredLiters < job.requiredLiters and
                (job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS) then
                registerTracker(job)
            elseif job.deliveryStationUniqueId ~= nil and (job.state == TheContractorJob.STATE.OFFERED or
                job.state == TheContractorJob.STATE.ACCEPTED) then
                -- 176: an offer or a job not yet started that points at
                -- scenery moves now, not only once its delivery starts, so
                -- its name and map marker are right from the start.
                local fillTypeIndex = TCHaulage.getDeliveryFillType(job)
                if fillTypeIndex ~= nil then
                    moveToUsableStation(job, fillTypeIndex)
                end
            end
        end
    end
end

-- Auto-empty ------------------------------------------------------------------

local function isOnFieldsLand(vehicle, field)
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    return TCFieldIds.isOnFieldsLand(field, x, z)
end

-- 203: the farm's own crop, carted home -----------------------------------------

-- The farm's silo storages that take this fill type, in the order a crop
-- with no chosen silo fills them (TCCropSilo.getSilos: the farm's own silos
-- before shared ones, each with the extensions it fills). Not an animal
-- shed's food store or a factory's: those are what they're fed from, not
-- where a harvest goes.
function TCHaulage.getOwnCropStorages(farmId, fillTypeIndex)
    local storages = {}
    for _, silo in ipairs(TCCropSilo.getSilos(farmId, fillTypeIndex)) do
        for _, storage in ipairs(silo.storages) do
            table.insert(storages, storage)
        end
    end
    return storages
end

-- How much more of the crop the farm's silos can take.
function TCHaulage.getOwnCropRoom(farmId, fillTypeIndex)
    local room = 0
    for _, storage in ipairs(TCHaulage.getOwnCropStorages(farmId, fillTypeIndex)) do
        room = room + storage:getFreeCapacity(fillTypeIndex)
    end
    return room
end

-- Server: up to `liters` of the crop into the farm's silos, the chosen one
-- (a placeable's uniqueId, or nil) first. Returns TCCropSilo.store's.
function TCHaulage.storeOwnCrop(farmId, fillTypeIndex, liters, siloUniqueId)
    return TCCropSilo.store(farmId, fillTypeIndex, liters, siloUniqueId)
end

-- Whether a harvest job's crop is a player farm's, carted to its silos by
-- a hired crew (203): work on the farm's own field (or, 204, another
-- farm's posted job, whose crop is that farm's) with a worker on the
-- combine.
function TCHaulage.isOwnCropJob(job)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    return (job.ownField == true or job.customerFarmId ~= nil) and jobDef ~= nil and jobDef.cropDependent == true and
        job.assignedWorkerId ~= nil
end

-- 203: the job's combine with crop in it to cart home, and how much: the
-- crop's fill type and level, or nil.
local function getOwnCropLoad(vehicle, fillTypeIndex)
    local spec = vehicle ~= nil and vehicle.spec_combine or nil
    if spec == nil then
        return nil
    end
    local fillUnitIndex = spec.fillUnitIndex
    local capacity = vehicle:getFillUnitCapacity(fillUnitIndex)
    if capacity == nil or capacity <= 0 or capacity == math.huge or
        vehicle:getFillUnitFillType(fillUnitIndex) ~= fillTypeIndex then
        return nil
    end
    return fillUnitIndex, vehicle:getFillUnitFillLevel(fillUnitIndex), capacity
end

-- Server (203): an own-field harvest's combine, emptied into the farm's
-- silos as far as they'll take it once it's past AUTO_EMPTY_FILL_RATIO (or
-- whatever's left, isFinal), the silo picked for it first (TCCropSilo).
-- What doesn't fit stays in the tank.
local function cartOwnCrop(job, isFinal)
    local fruitTypeIndex = job:getFruitTypeIndex()
    local fillTypeIndex = fruitTypeIndex ~= nil and g_fruitTypeManager:getFillTypeIndexByFruitTypeIndex(fruitTypeIndex) or
        nil
    if fillTypeIndex == nil then
        return
    end
    local emptyRatio = isFinal and 0 or TCHaulage.AUTO_EMPTY_FILL_RATIO
    for _, vehicleId in ipairs(job.assignedEquipmentIds) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        local fillUnitIndex, level, capacity = getOwnCropLoad(vehicle, fillTypeIndex)
        if fillUnitIndex ~= nil and level >= math.max(capacity * emptyRatio, 0.001) then
            local stored, usedInstead, reason = TCHaulage.storeOwnCrop(job:getFieldFarmId(), fillTypeIndex, level,
                job.cropSiloUniqueId)
            if job.cropSiloUniqueId ~= nil and stored > 0 then
                TCCropSilo.onStoredElsewhere(job, usedInstead, reason)
            end
            if stored > 0 then
                vehicle:addFillUnitFillLevel(vehicle:getOwnerFarmId(), fillUnitIndex, -stored, fillTypeIndex,
                    ToolType.UNDEFINED, nil)
                TCLog.info("TheContractor: job %d carted %.0f l of '%s' to the farm's silos (%.0f l left in it)",
                    job.id, stored, vehicle:getName(), level - stored)
            end
        end
    end
end

-- 203: why an own-field harvest's crew has to stop, or nil: its combine's
-- past AUTO_EMPTY_FILL_RATIO and the farm's silos have no room for any of
-- it. Returns TCJobSupplies' NO_STORAGE status (204: NO_CUSTOMER_STORAGE,
-- the posting farm's silos) and the crop's fill type name.
function TCHaulage.getOwnCropHold(job)
    if not TCHaulage.isOwnCropJob(job) then
        return nil
    end
    local fruitTypeIndex = job:getFruitTypeIndex()
    local fillTypeIndex = fruitTypeIndex ~= nil and g_fruitTypeManager:getFillTypeIndexByFruitTypeIndex(fruitTypeIndex) or
        nil
    if fillTypeIndex == nil then
        return nil
    end
    for _, vehicleId in ipairs(job.assignedEquipmentIds) do
        local _, level, capacity = getOwnCropLoad(NetworkUtil.getObject(vehicleId), fillTypeIndex)
        if level ~= nil and level >= capacity * TCHaulage.AUTO_EMPTY_FILL_RATIO and
            TCHaulage.getOwnCropRoom(job:getFieldFarmId(), fillTypeIndex) <= 0 then
            local status = job:isPostedJob() and TCJobSupplies.STATUS.NO_CUSTOMER_STORAGE or
                TCJobSupplies.STATUS.NO_STORAGE
            return status, g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex)
        end
    end
    return nil
end

-- isFinal: the job's over (emptyHarvestersAfterJob), so whatever's left of
-- its crop goes, however little and wherever the combine is.
local function autoEmptyJobHarvesters(job, isFinal)
    local field = g_fieldManager:getFieldById(job.fieldId)
    local farmland = field ~= nil and field:getFarmland() or nil
    local fruitTypeIndex = job:getFruitTypeIndex()
    if farmland == nil or fruitTypeIndex == nil then
        return
    end
    local fillTypeIndex = g_fruitTypeManager:getFillTypeIndexByFruitTypeIndex(fruitTypeIndex)
    local emptyRatio = isFinal and 0 or TCHaulage.AUTO_EMPTY_FILL_RATIO

    for _, vehicleId in ipairs(job.assignedEquipmentIds) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        local spec = vehicle ~= nil and vehicle.spec_combine or nil
        if spec ~= nil then
            local fillUnitIndex = spec.fillUnitIndex
            local capacity = vehicle:getFillUnitCapacity(fillUnitIndex)
            -- math.huge: a buffer combine (forage harvester) with no tank of
            -- its own to empty.
            if capacity ~= nil and capacity > 0 and capacity ~= math.huge and
                vehicle:getFillUnitFillType(fillUnitIndex) == fillTypeIndex and
                vehicle:getFillUnitFillLevel(fillUnitIndex) >= math.max(capacity * emptyRatio, 0.001) and
                (isFinal or isOnFieldsLand(vehicle, field)) then
                local level = vehicle:getFillUnitFillLevel(fillUnitIndex)
                vehicle:addFillUnitFillLevel(vehicle:getOwnerFarmId(), fillUnitIndex, -math.huge, fillTypeIndex,
                    ToolType.UNDEFINED, nil)
                TCLog.info("TheContractor: job %d emptied %.0f l from '%s'", job.id, level, vehicle:getName())
                -- 063: our hauler drove that load away.
                if job.haulerWorkerId ~= nil then
                    TCJobFuel.burnCartingFuel(job)
                end
            end
        end
    end
end

-- Whether a harvest job's crop is the customer's, taken off the combine
-- (auto-empty), rather than the player's to deliver: every harvest job but
-- a player-driven haulage one. A player-driven harvest without haulage
-- included is the customer's crop too - the player only combines it.
-- 203: never on the farm's own field, where the crop is the farm's (204:
-- nor a posted job's, the posting farm's crop).
function TCHaulage.isCustomerCropJob(job)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    return jobDef ~= nil and jobDef.cropDependent == true and not job:needsPlayerDelivery() and
        job.ownField ~= true and job.customerFarmId == nil
end

local function autoEmptyHarvesters()
    local jobs = g_currentMission.TheContractor.Jobs
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(jobs:getAllJobs(farm.farmId)) do
            if isActiveJob(job) then
                if TCHaulage.isCustomerCropJob(job) then
                    autoEmptyJobHarvesters(job)
                elseif TCHaulage.isOwnCropJob(job) then
                    cartOwnCrop(job, false)
                end
            end
        end
    end
end

-- A harvest job that's finished (or missed, or unallocated part-way) whose
-- crop is the customer's: the last part-load in the combine goes too, so
-- the machine comes home empty and nobody keeps the customer's crop. Left
-- in, it would also stop the combine being allocated again
-- (TheContractorAllocation.getFilledHarvester). A player-driven haulage
-- job's combine is the player's to empty: that crop is theirs to deliver.
-- Server-only.
function TCHaulage.emptyHarvestersAfterJob(job)
    if TCHaulage.isCustomerCropJob(job) then
        autoEmptyJobHarvesters(job, true)
    elseif TCHaulage.isOwnCropJob(job) then
        -- 203: the last of the farm's own crop goes home too, as far as
        -- there's room.
        cartOwnCrop(job, true)
    end
end

-- Unloading lock ---------------------------------------------------------------
--
-- A combine on a harvest job whose crop is the customer's can't unload the
-- job's crop into anything (a trailer, a silo, a selling point) while the
-- job's under way: auto-empty takes it. Without this a player driving the
-- job themselves could overload it into their own trailer and sell it. A
-- buffer combine (forage harvester) is left alone: it has no tank, so it
-- can't harvest at all without unloading. Every machine: the jobs, their
-- equipment and crop are synced, and clients use the check for the
-- unload action.

-- The allocated or under-way job whose crop this combine mustn't unload,
-- or nil. fillTypeIndex is what it's unloading.
function TCHaulage.getUnloadLockJob(vehicle, fillTypeIndex)
    local spec = vehicle.spec_combine
    local tc = g_currentMission.TheContractor
    if spec == nil or tc == nil or tc.Jobs == nil then
        return nil
    end
    local capacity = vehicle:getFillUnitCapacity(spec.fillUnitIndex)
    if capacity == nil or capacity == math.huge then
        return nil
    end

    local vehicleId = NetworkUtil.getObjectId(vehicle)
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(tc.Jobs:getAllJobs(farm.farmId)) do
            if isActiveJob(job) and TCHaulage.isCustomerCropJob(job) and
                table.hasElement(job.assignedEquipmentIds, vehicleId) and
                TCHaulage.getDeliveryFillType(job) == fillTypeIndex then
                return job
            end
        end
    end
    return nil
end

function TCHaulage.getCanDischargeToObject(vehicle, superFunc, dischargeNode)
    if not superFunc(vehicle, dischargeNode) then
        return false
    end
    if TCHaulage.getUnloadLockJob(vehicle, vehicle:getDischargeFillType(dischargeNode)) == nil then
        return true
    end
    -- Tell the player in the cab why the pipe won't unload.
    if g_client ~= nil and vehicle.getIsActiveForInput ~= nil and vehicle:getIsActiveForInput(true) then
        g_currentMission:showBlinkingWarning(g_i18n:getText("tc_haulage_unloadLocked"), 2000)
    end
    return false
end

-- Patched before vehicle types are finalized, as CropSpill's
-- Dischargeable hook is.
if Dischargeable ~= nil and Dischargeable.getCanDischargeToObject ~= nil and
        not Dischargeable.tcUnloadLockInstalled then
    Dischargeable.getCanDischargeToObject = Utils.overwrittenFunction(Dischargeable.getCanDischargeToObject,
        TCHaulage.getCanDischargeToObject)
    Dischargeable.tcUnloadLockInstalled = true
end

-- Whose bale --------------------------------------------------------------------
--
-- A straw delivery's bales (067) are the job's own: it keeps their
-- uniqueIds (spawnedBaleIds). Straw is only litres to a selling station, so
-- with two straw jobs at one station a field's bales could count towards
-- the other job, which then finished and took its own field's bales away
-- with it (deleteSpawnedBales). So a bale a job laid out counts towards
-- that job alone, and a bale trigger at any other station than the job's
-- won't take it while the job still needs straw: the bale stays where it
-- was tipped, and the job's farm is told where it goes. Straw a job didn't
-- lay out (bale & deliver's, the farm's own) counts as before. Server-only:
-- bale triggers only run there.

-- The live job still delivering that laid this bale out, or nil.
function TCHaulage.getBaleJob(bale)
    local tc = g_currentMission.TheContractor
    if bale == nil or bale.getUniqueId == nil or bale.getOwnerFarmId == nil or tc == nil or tc.Jobs == nil then
        return nil
    end
    local uniqueId = bale:getUniqueId()
    local farmId = bale:getOwnerFarmId()
    if uniqueId == nil or farmId == nil then
        return nil
    end
    -- Laid out owned by the job's farm (TCFieldPreparation).
    for _, job in ipairs(tc.Jobs:getAllJobs(farmId)) do
        if isActiveJob(job) and job:needsPlayerDelivery() and table.hasElement(job.spawnedBaleIds or {}, uniqueId) then
            return job
        end
    end
    return nil
end

-- The bale BaleUnloadTrigger:update takes from this frame, or nil: the
-- first in the trigger it can sell. Vanilla's own checks, in its order: it
-- stops at a deleted bale, and only ever takes from one bale a frame.
function TCHaulage.getBaleBeingSold(trigger)
    for _, bale in ipairs(trigger.balesInTrigger or {}) do
        if bale.nodeId == 0 then
            return nil
        end
        if bale:getCanBeSold() and (MountableObject == nil or
                bale.dynamicMountType == MountableObject.MOUNT_TYPE_NONE) and
            (trigger.deleteLitersPerMS ~= nil or bale:getFillLevel() > 0) then
            return bale
        end
    end
    return nil
end

-- The job whose bale this is, if the job's straw goes to another station
-- than the trigger's: nil if the trigger may take it.
function TCHaulage.getWrongStationJob(trigger, bale)
    local job = TCHaulage.getBaleJob(bale)
    local tracker = job ~= nil and trackersByJobId[job.id] or nil
    if tracker == nil or trigger.target == nil or trigger.target == tracker.station then
        return nil
    end
    return job
end

local function warnWrongStation(job)
    local now = g_time or 0
    local warnedAt = wrongStationWarnedAt[job.id]
    if warnedAt ~= nil and now - warnedAt < TCHaulage.WRONG_STATION_WARNING_MS then
        return
    end
    wrongStationWarnedAt[job.id] = now
    TCLog.info("TheContractor: farm %d job %d: a bale of its was refused away from '%s'", job.farmId, job.id,
        tostring(job.deliveryStationName))
    TCBaleWrongStationEvent.showNotification(job.farmId, job.id)
    if g_server ~= nil then
        g_server:broadcastEvent(TCBaleWrongStationEvent.new(job.farmId, job.id))
    end
end

function TCHaulage.getIsBaleSupportedByUnloadTrigger(trigger, superFunc, bale)
    if not superFunc(trigger, bale) then
        return false
    end
    if not g_currentMission:getIsServer() then
        return true
    end
    local job = TCHaulage.getWrongStationJob(trigger, bale)
    if job == nil then
        return true
    end
    warnWrongStation(job)
    return false
end

function TCHaulage.baleTriggerUpdate(trigger, superFunc, dt)
    if not trigger.isServer then
        return superFunc(trigger, dt)
    end
    local bale = TCHaulage.getBaleBeingSold(trigger)
    local job = bale ~= nil and TCHaulage.getBaleJob(bale) or nil
    routedJobId = job ~= nil and job.id or nil
    superFunc(trigger, dt)
    routedJobId = nil
end

if BaleUnloadTrigger ~= nil and BaleUnloadTrigger.update ~= nil and not BaleUnloadTrigger.tcBaleJobInstalled then
    BaleUnloadTrigger.update = Utils.overwrittenFunction(BaleUnloadTrigger.update, TCHaulage.baleTriggerUpdate)
    BaleUnloadTrigger.getIsBaleSupportedByUnloadTrigger = Utils.overwrittenFunction(
        BaleUnloadTrigger.getIsBaleSupportedByUnloadTrigger, TCHaulage.getIsBaleSupportedByUnloadTrigger)
    BaleUnloadTrigger.tcBaleJobInstalled = true
end

-- Harvested litres ------------------------------------------------------------
--
-- The expected yield is vanilla's formula, and it's only right where the
-- yield is vanilla's. Precision Farming works its own out (nitrogen, pH,
-- the soil's yield potential) everywhere but a vanilla contract's field
-- (getMissionAtWorldPosition, which finds nothing on ours), so a harvest
-- could come out well short of it with nothing left to cut. Combine damage
-- and other yield mods do the same. So what a player-driven harvest has to
-- deliver ends up measured from what their combines actually threshed on
-- the job's land (job.harvestedLiters, server-only and saved): once the
-- field's cut, the target comes down to HARVEST_SUCCESS_FACTOR of that,
-- never up. Until then it stays the estimate, so the tracker can't call
-- the terms met between two loads. nil harvestedLiters: not counted from
-- the start (a save from before this), so the estimate stands.

-- Server-only, from Combine:addCutterArea: litres that just went into a
-- combine, of outputFillType. Counted to the farm's harvest job whose crop
-- that is, if the combine's on its land.
function TCHaulage.onHarvested(combine, liters, outputFillType)
    if liters == nil or liters <= 0 or combine.rootNode == nil then
        return
    end
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    if tc == nil or tc.Jobs == nil or not g_currentMission:getIsServer() then
        return
    end
    for _, job in ipairs(tc.Jobs:getAllJobs(combine:getOwnerFarmId())) do
        if job.harvestedLiters ~= nil and isActiveJob(job) and TCHaulage.isHarvestDelivery(job) and
            TCHaulage.getDeliveryFillType(job) == outputFillType then
            local field = g_fieldManager:getFieldById(job.fieldId)
            local farmland = field ~= nil and field:getFarmland() or nil
            if farmland ~= nil and isOnFieldsLand(combine, field) then
                job.harvestedLiters = job.harvestedLiters + liters
                return
            end
        end
    end
end

-- The target once the field's cut: HARVEST_SUCCESS_FACTOR of what was
-- threshed, if that's below the estimate. nil: leave it as it is.
function TCHaulage.getHarvestedTarget(job)
    if job.harvestedLiters == nil or job.harvestedLiters <= 0 or job.requiredLiters <= 0 or
        job.completionPercentage < TheContractorJobs.COMPLETION_THRESHOLD_PERCENTAGE then
        return nil
    end
    local target = job.harvestedLiters * TCHaulage.HARVEST_SUCCESS_FACTOR
    if target >= job.requiredLiters then
        return nil
    end
    return target
end

local function applyHarvestedTargets()
    local jobs = g_currentMission.TheContractor.Jobs
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(jobs:getAllJobs(farm.farmId)) do
            if isActiveJob(job) and TCHaulage.isHarvestDelivery(job) then
                local target = TCHaulage.getHarvestedTarget(job)
                if target ~= nil then
                    TCLog.info("TheContractor: job %d threshed %.0f l, so needs %.0f l delivered, not %.0f l", job.id,
                        job.harvestedLiters, target, job.requiredLiters)
                    jobs:applyJobDelivery(job.farmId, job.id, math.min(job.deliveredLiters, target), target)
                    dirtyJobIds[job.id] = true
                    if job.deliveredLiters >= target then
                        TCHaulage.stopDelivery(job)
                    end
                end
            end
        end
    end
end

if Combine ~= nil and Combine.addCutterArea ~= nil and not Combine.tcHarvestCountInstalled then
    Combine.addCutterArea = Utils.overwrittenFunction(Combine.addCutterArea,
        function(vehicle, superFunc, area, liters, inputFruitType, outputFillType, ...)
            local applied = superFunc(vehicle, area, liters, inputFruitType, outputFillType, ...)
            TCHaulage.onHarvested(vehicle, applied, outputFillType)
            -- 275: a crop chopped for a farmer's bunker, counted likewise.
            if TheContractorSilage ~= nil then
                TheContractorSilage.onChopped(vehicle, applied, outputFillType)
            end
            return applied
        end)
    Combine.tcHarvestCountInstalled = true
end

-- Update ----------------------------------------------------------------------

local function syncDeliveryProgress()
    local jobs = g_currentMission.TheContractor.Jobs
    for jobId in pairs(dirtyJobIds) do
        local job = jobs:getJobById(jobId)
        if job ~= nil and g_server ~= nil then
            g_server:broadcastEvent(TCJobDeliveryEvent.new(job.farmId, job.id, job.deliveredLiters,
                job.requiredLiters, job.deliveryStationName, TCHaulage.getDeliverySpot(job)))
        end
    end
    dirtyJobIds = {}
end

-- Server-only, called every frame from TheContractor:update.
function TCHaulage.update(dt)
    if not g_currentMission:getIsServer() then
        return
    end
    -- Only ever set inside a bale trigger's update: one that broke off
    -- part-way mustn't leave it steering every other load.
    routedJobId = nil

    if not hasResumedAfterLoad then
        hasResumedAfterLoad = true
        resumeDeliveriesAfterLoad()
    end

    accumulatedMs = accumulatedMs + dt
    if accumulatedMs < TCHaulage.POLL_INTERVAL_MS then
        return
    end
    accumulatedMs = 0

    autoEmptyHarvesters()
    applyHarvestedTargets()
    syncDeliveryProgress()
end
