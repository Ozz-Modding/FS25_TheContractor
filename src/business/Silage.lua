-- 230: grass silage into a farmer's bunker. A farmer with a grass field
-- ready to mow and an empty bunker in their yard (108) offers a silage job
-- (JOB_TYPES' fillsBunker): mow the field, tip at least TARGET_FACTOR of
-- its expected yield into the bunker, compact it and blanket it. Player
-- only: the player can hand parts to staff through Courseplay or AutoDrive
-- themselves.
--
-- Vanilla's bunker (Reference/FS25_Lua/objects/BunkerSilo.lua) does most
-- of the work: tipped grass turns into chaff on its floor, any vehicle
-- driving over it compacts it, and it can only be blanketed at 100%
-- compaction (getCanCloseSilo). Its state, fill level and compaction are
-- streamed to every machine, so progress is read on every machine from
-- the bunker itself (TCJobProgress' silage handler): the mow's own scan
-- for the first share, then what's in the bunker and how compacted it is.
-- The job's done only once the bunker's blanketed with the target in it.
-- All or nothing: blanketed short, or the deadline passed, it's missed,
-- and whatever's in the bunker is cleared at once.
--
-- The farmer's land isn't the farm's, so tipping there is refused by
-- vanilla; while the job's live its bunker's area is one of 106's sites
-- (TheContractorCropSpill.refreshSites asks getSites), where the farm may
-- tip, shovel and level. A farmer's yard's buildings belong to nobody
-- (AccessHandler.NOBODY, not EVERYONE), so vanilla's blanket prompt
-- (BunkerSiloActivatable:getHasAccess) refuses every farm too; the hook at
-- the end of this file lets the job's farm blanket its own bunker while the
-- job's worked, and nobody else.
--
-- After a completed job the bunker ferments for vanilla's month, and once
-- vanilla marks it fermented the farmer feeds it out: the server empties it
-- (the feed-out list, saved). The wait is vanilla's own, so nothing here
-- books a date.
--
-- 275: maize too (JOB_TYPES' maizeSilage, forageHarvest), chopped at its
-- forage stage with a forage harvester instead of mown. Everything about the
-- crop goes through CROPS (which crops, how the yield's worked out, what
-- counts in the bunker), so another crop is an entry there.
--
-- The target's vanilla's yield, and mods that work out their own (Precision
-- Farming, FS25_MoistureSystem) can give a good deal less. A mower's yield
-- can't be counted, but a forage harvester's can (Combine:addCutterArea, as
-- 035's harvestedLiters): once the field's chopped, the target comes down to
-- TARGET_FACTOR of what really came off it, never up (applyChoppedTargets,
-- sent with TCSilageTargetEvent).
--
-- The job's state is job.silage, saved and streamed with the job:
--   crop               a CROPS key
--   yardFarmlandId     the farmer's yard
--   placeableUniqueId  the bunker's placeable (server: saved and looked up)
--   bunkerIndex        which of the placeable's bunkers (a multi-bunker
--                      placeable has several)
--   bunkerObjectId     the bunker's network object id (streamed; a client
--                      finds the bunker by it)
--   targetLiters       what has to be in the bunker
--   choppedLiters      a chopped crop's litres off the field so far (server
--                      only, saved), nil for a mown one
--   area               the bunker's area corners { sx, sz, wx, wz, hx, hz }
--                      (the tipping site, the map marker)

TheContractorSilage = {}
local TheContractorSilage_mt = Class(TheContractorSilage)

-- The share of the field's expected yield that has to go in.
TheContractorSilage.TARGET_FACTOR = 0.9

-- Vanilla bunkers have no capacity, only an area: what one holds is its
-- inner area heaped to this height (or the map's own limit, if lower), its
-- open ends sloping as steeply as the fill lies (getCapacityLiters).
TheContractorSilage.FILL_HEIGHT = 3
-- The slope (radians) and the litres a cubic metre holds, when the map's
-- can't be read (vanilla's for chaff).
TheContractorSilage.DEFAULT_SLOPE = math.rad(40)
TheContractorSilage.DEFAULT_LITERS_PER_CUBIC_METER = 1000

-- A bunker with less than this in it counts as empty (vanilla's own
-- emptyThreshold).
TheContractorSilage.EMPTY_LITERS = 100

-- How a job's progress is shared between its stages: the mow, the bunker
-- filled, and its compaction. The last bit (blanketing) is the job done.
TheContractorSilage.MOW_SHARE = 0.3
TheContractorSilage.FILL_SHARE = 0.5
TheContractorSilage.COMPACT_SHARE = 0.19

-- How often the server checks its live jobs' bunkers and the feed-outs.
TheContractorSilage.CHECK_INTERVAL_MS = 3000

-- Vanilla's states (BunkerSilo.STATE_*), for when the class isn't there.
TheContractorSilage.STATE = { FILL = 0, CLOSED = 1, FERMENTED = 2, DRAIN = 3 }

local function getState(name)
    if BunkerSilo ~= nil and BunkerSilo["STATE_" .. name] ~= nil then
        return BunkerSilo["STATE_" .. name]
    end
    return TheContractorSilage.STATE[name]
end

-- The crops a bunker takes, in the order they're tried. Each:
--   matches(fruitTypeIndex)     whether the field's crop is this one
--   getYieldLiters(field, fruitTypeIndex)  litres the field gives, as they
--                               go into the bunker
--   getFillTypes(fruitTypeIndex)  what's tipped (the bunker has to take
--                               one of them)
--   forageHarvest               chopped, not mown: only for a job type with
--                               the same flag (so a maize field's never given
--                               a grass job, nor the other way round)
--   textKeys                    its own l10n keys for texts that name the
--                               work (getTextKey)
TheContractorSilage.CROP_ORDER = { "grass", "maize" }

-- A field's harvest multiplier times its area, as vanilla's fruit pixels.
local function getYieldPixels(field)
    local fieldState = field:getFieldState()
    local multiplier = fieldState ~= nil and fieldState.getHarvestScaleMultiplier ~= nil and
        fieldState:getHarvestScaleMultiplier() or 1
    return MathUtil.haToSqm((field:getAreaHa() or 0) * multiplier) / g_currentMission:getFruitPixelsToSqm()
end

TheContractorSilage.CROPS = {
    -- Mown grass, fresh or wilted (tedded), as vanilla's bunker takes it.
    -- The yield is what a mower lays down (Mower: the crop's windrow litres
    -- over the area, times the field's harvest multiplier and the mower's
    -- conversion), over the whole field (as 035's getExpectedLiters).
    grass = {
        matches = function(fruitTypeIndex)
            return TheContractorJobGeneration.isGrass(fruitTypeIndex)
        end,
        getYieldLiters = function(field, fruitTypeIndex)
            local liters = g_fruitTypeManager:getFruitTypeAreaLiters(fruitTypeIndex, getYieldPixels(field), true)
            local mower = g_fruitTypeManager.getConverterDataByName ~= nil and
                g_fruitTypeManager:getConverterDataByName("MOWER") or nil
            local conversion = mower ~= nil and mower[fruitTypeIndex] or nil
            if conversion ~= nil and conversion.conversionFactor ~= nil then
                liters = liters * conversion.conversionFactor
            end
            return liters
        end,
        getFillTypes = function(fruitTypeIndex)
            local windrows = TheContractorJobGeneration.getGrassWindrows(fruitTypeIndex)
            if windrows ~= nil then
                return { windrows.fresh, windrows.dry }
            end
            return { FillType.GRASS_WINDROW, FillType.DRYGRASS_WINDROW }
        end,
    },
    -- 275: maize, if this game's forage harvesters take it: the crop's own
    -- litres over the area, by what the harvester makes of them, both the
    -- loaded map's.
    maize = {
        forageHarvest = true,
        textKeys = { mow = "tc_silage_chip_chop", mownLabel = "tc_silage_choppedLabel",
            offerNote = "tc_silage_chopOfferNote" },
        matches = function(fruitTypeIndex)
            return FruitType.MAIZE ~= nil and fruitTypeIndex == FruitType.MAIZE and
                TheContractorJobGeneration.getForageConversion(fruitTypeIndex) ~= nil
        end,
        getYieldLiters = function(field, fruitTypeIndex)
            local conversion = TheContractorJobGeneration.getForageConversion(fruitTypeIndex)
            if conversion == nil then
                return 0
            end
            local _, yieldScale = TheContractorJobGeneration.getForageGrowthState(
                g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex))
            return g_fruitTypeManager:getFruitTypeAreaLiters(fruitTypeIndex, getYieldPixels(field), false) *
                (conversion.conversionFactor or 1) * (yieldScale or 1)
        end,
        getFillTypes = function(fruitTypeIndex)
            local conversion = TheContractorJobGeneration.getForageConversion(fruitTypeIndex)
            return { conversion ~= nil and conversion.fillTypeIndex or nil }
        end,
    },
}

-- The l10n keys for a mown crop, for those a crop's textKeys doesn't have.
TheContractorSilage.TEXT_KEYS = { mow = "tc_silage_chip_mow", mownLabel = "tc_silage_mownLabel",
    offerNote = "tc_silage_offerNote" }

-- A job's key for a text that names the work (TEXT_KEYS' names).
function TheContractorSilage.getTextKey(job, name)
    local crop = TheContractorSilage.CROPS[job.silage.crop]
    return crop ~= nil and crop.textKeys ~= nil and crop.textKeys[name] or TheContractorSilage.TEXT_KEYS[name]
end

function TheContractorSilage.new()
    local self = setmetatable({}, TheContractorSilage_mt)
    -- Server: bunkers to empty once they've fermented, { placeableUniqueId,
    -- bunkerIndex }.
    self.feedOuts = {}
    self.checkMs = 0
    return self
end

-- The crop rule (a CROPS key) for a crop on a job of this type (a JOB_TYPES
-- entry; nil: a mown one), or nil if there's none.
function TheContractorSilage.getCropKey(fruitTypeIndex, jobDef)
    if fruitTypeIndex == nil then
        return nil
    end
    local isChopped = jobDef ~= nil and jobDef.forageHarvest == true
    for _, key in ipairs(TheContractorSilage.CROP_ORDER) do
        local crop = TheContractorSilage.CROPS[key]
        if (crop.forageHarvest == true) == isChopped and crop.matches(fruitTypeIndex) then
            return key
        end
    end
    return nil
end

-- Bunkers ---------------------------------------------------------------------------

-- A placeable's bunkers, in vanilla's order: one (spec_bunkerSilo) or
-- several (spec_multiBunkerSilo).
function TheContractorSilage.getPlaceableBunkers(placeable)
    if placeable == nil then
        return {}
    end
    if placeable.spec_bunkerSilo ~= nil and placeable.spec_bunkerSilo.bunkerSilo ~= nil then
        return { placeable.spec_bunkerSilo.bunkerSilo }
    end
    if placeable.spec_multiBunkerSilo ~= nil and placeable.spec_multiBunkerSilo.bunkerSilos ~= nil then
        return placeable.spec_multiBunkerSilo.bunkerSilos
    end
    return {}
end

local function getPlaceables()
    local system = g_currentMission.placeableSystem
    return system ~= nil and system.placeables or {}
end

local function getFarmlandId(placeable)
    return placeable.getFarmlandId ~= nil and placeable:getFarmlandId() or nil
end

-- Every bunker on a farmland, { placeable, index, bunker }, in placeable
-- order.
function TheContractorSilage.getBunkersOn(farmlandId)
    local result = {}
    if farmlandId == nil then
        return result
    end
    for _, placeable in ipairs(getPlaceables()) do
        if not placeable.isDeleted and getFarmlandId(placeable) == farmlandId then
            for index, bunker in ipairs(TheContractorSilage.getPlaceableBunkers(placeable)) do
                table.insert(result, { placeable = placeable, index = index, bunker = bunker })
            end
        end
    end
    return result
end

-- Server: the bunker by its placeable's uniqueId and its index, or nil.
function TheContractorSilage.findBunker(placeableUniqueId, bunkerIndex)
    if placeableUniqueId == nil then
        return nil
    end
    for _, placeable in ipairs(getPlaceables()) do
        if not placeable.isDeleted and placeable.getUniqueId ~= nil and placeable:getUniqueId() == placeableUniqueId then
            return TheContractorSilage.getPlaceableBunkers(placeable)[bunkerIndex or 1]
        end
    end
    return nil
end

-- The job's bunker, or nil: by its network id (every machine), else (the
-- server, after a load) by its placeable, its network id kept for next time.
function TheContractorSilage.getBunker(silage)
    if silage == nil then
        return nil
    end
    if silage.bunkerObjectId ~= nil and silage.bunkerObjectId ~= 0 then
        local bunker = NetworkUtil.getObject(silage.bunkerObjectId)
        if bunker ~= nil then
            return bunker
        end
    end
    if not g_currentMission:getIsServer() then
        return nil
    end
    local bunker = TheContractorSilage.findBunker(silage.placeableUniqueId, silage.bunkerIndex)
    if bunker ~= nil then
        silage.bunkerObjectId = NetworkUtil.getObjectId(bunker)
    end
    return bunker
end

-- The bunker's area corners { sx, sz, wx, wz, hx, hz } (vanilla's
-- bunkerSiloArea, its walls' middles), or for inner the area its fill is
-- read over. nil if it has none.
function TheContractorSilage.getArea(bunker, inner)
    local area = bunker ~= nil and bunker.bunkerSiloArea or nil
    if inner and area ~= nil then
        area = area.inner
    end
    if area == nil or area.sx == nil or area.wx == nil or area.hx == nil then
        return nil
    end
    return { sx = area.sx, sz = area.sz, wx = area.wx, wz = area.wz, hx = area.hx, hz = area.hz }
end

-- Square metres of a parallelogram area.
function TheContractorSilage.getAreaSqm(area)
    if area == nil then
        return 0
    end
    local ax, az = area.wx - area.sx, area.wz - area.sz
    local bx, bz = area.hx - area.sx, area.hz - area.sz
    return math.abs(ax * bz - az * bx)
end

-- The loaded map's heaps: the slope (radians) the bunker's fill lies at,
-- the litres in a cubic metre and how high a heap can go (m).
function TheContractorSilage.getHeapLimits(bunker)
    local slope = TheContractorSilage.DEFAULT_SLOPE
    local litersPerCubicMeter = TheContractorSilage.DEFAULT_LITERS_PER_CUBIC_METER
    local maxHeight = math.huge
    local manager = g_densityMapHeightManager
    if manager == nil then
        return slope, litersPerCubicMeter, maxHeight
    end
    local heightType = manager.getDensityMapHeightTypeByFillTypeIndex ~= nil and
        manager:getDensityMapHeightTypeByFillTypeIndex(bunker.inputFillType) or nil
    if heightType ~= nil and (heightType.maxSurfaceAngle or 0) > 0 then
        slope = heightType.maxSurfaceAngle
    end
    if (manager.volumePerPixel or 0) > 0 and (manager.literPerPixel or 0) > 0 then
        litersPerCubicMeter = manager.literPerPixel / manager.volumePerPixel
        if (manager.densityToWorldMap or 0) > 0 then
            maxHeight = manager.volumePerPixel / manager.densityToWorldMap ^ 2
        end
    end
    return slope, litersPerCubicMeter, maxHeight
end

-- What the bunker holds, in litres: its inner area (all vanilla reads its
-- fill over) heaped to FILL_HEIGHT, sloping down to the floor at both ends
-- (the start-height side is its length, its ends open).
function TheContractorSilage.getCapacityLiters(bunker)
    local area = TheContractorSilage.getArea(bunker, true)
    if area == nil then
        return 0
    end
    local length = math.sqrt((area.hx - area.sx) ^ 2 + (area.hz - area.sz) ^ 2)
    if length <= 0 then
        return 0
    end
    local width = TheContractorSilage.getAreaSqm(area) / length
    local slope, litersPerCubicMeter, maxHeight = TheContractorSilage.getHeapLimits(bunker)
    -- Too short to reach the height, the slopes meet lower down.
    local height = math.min(TheContractorSilage.FILL_HEIGHT, maxHeight, length * 0.5 * math.tan(slope))
    return width * height * (length - height / math.tan(slope)) * litersPerCubicMeter
end

-- Whether a point is in a parallelogram area.
function TheContractorSilage.isInArea(area, x, z)
    if area == nil or x == nil or z == nil then
        return false
    end
    local ax, az = area.wx - area.sx, area.wz - area.sz
    local bx, bz = area.hx - area.sx, area.hz - area.sz
    local det = ax * bz - az * bx
    if math.abs(det) < 0.0001 then
        return false
    end
    local px, pz = x - area.sx, z - area.sz
    local u = (px * bz - pz * bx) / det
    local v = (ax * pz - az * px) / det
    return u >= 0 and u <= 1 and v >= 0 and v <= 1
end

-- The middle of an area, x and z.
function TheContractorSilage.getAreaMiddle(area)
    return (area.wx + area.hx) * 0.5, (area.wz + area.hz) * 0.5
end

function TheContractorSilage.isEmpty(bunker)
    return bunker.state == getState("FILL") and (bunker.fillLevel or 0) < TheContractorSilage.EMPTY_LITERS
end

-- Whether it's been blanketed (or has fermented, or been opened since).
function TheContractorSilage.isBlanketed(bunker)
    return bunker ~= nil and bunker.state ~= nil and bunker.state ~= getState("FILL")
end

-- Whether the bunker takes one of the crop's fill types.
function TheContractorSilage.accepts(bunker, cropKey, fruitTypeIndex)
    local crop = TheContractorSilage.CROPS[cropKey]
    if crop == nil or bunker.acceptedFillTypes == nil then
        return false
    end
    for _, fillTypeIndex in ipairs(crop.getFillTypes(fruitTypeIndex)) do
        if fillTypeIndex ~= nil and bunker.acceptedFillTypes[fillTypeIndex] then
            return true
        end
    end
    return false
end

local function isLive(job)
    return job.silage ~= nil and not job:isTerminal()
end

-- Server: whether a bunker's held, by a live job (any farm's) or a
-- feed-out still to come.
function TheContractorSilage:isBunkerHeld(placeableUniqueId, bunkerIndex)
    for _, feedOut in ipairs(self.feedOuts) do
        if feedOut.placeableUniqueId == placeableUniqueId and feedOut.bunkerIndex == bunkerIndex then
            return true
        end
    end
    local jobs = g_currentMission.TheContractor.Jobs
    for _, farmJobs in pairs(jobs ~= nil and jobs.jobsByFarm or {}) do
        for _, job in pairs(farmJobs) do
            if isLive(job) and job.silage.placeableUniqueId == placeableUniqueId and
                    job.silage.bunkerIndex == bunkerIndex then
                return true
            end
        end
    end
    return false
end

-- Offers (server) ---------------------------------------------------------------------

-- All a field's crop gives for a bunker, in litres, or 0.
function TheContractorSilage.getYieldLiters(field, cropKey, fruitTypeIndex)
    local crop = TheContractorSilage.CROPS[cropKey]
    if crop == nil or field == nil then
        return 0
    end
    return crop.getYieldLiters(field, fruitTypeIndex)
end

-- The litres a field's crop has to put in a bunker, or 0.
function TheContractorSilage.getTargetLiters(field, cropKey, fruitTypeIndex)
    return math.floor(TheContractorSilage.getYieldLiters(field, cropKey, fruitTypeIndex) *
        TheContractorSilage.TARGET_FACTOR)
end

-- Why a field can't have a silage job (see getFieldPlan), for the log.
TheContractorSilage.REJECTION = {
    NO_CROP = "noCrop",
    NO_FARMER = "noFarmer",
    NO_YARD = "noYard",
    YARD_BUSY = "yardBusy",
    NO_BUNKER = "noBunker",
}

-- Server: the bunker a silage job on this field would fill, as the job's
-- job.silage, or nil and a REJECTION. jobDef is the job's type. The field's
-- crop has to go in a bunker by that type's work; its customer is a farmer (not the official)
-- with a yard no player owns and no other yard job on (124, 126); the
-- bunker's in that yard, empty, not held, takes the crop, and holds all the
-- field gives (not just the target). Of the bunkers that do, the smallest.
function TheContractorSilage:getFieldPlan(field, jobDef)
    local fieldState = field ~= nil and field:getFieldState() or nil
    local fruitTypeIndex = fieldState ~= nil and fieldState.fruitTypeIndex or nil
    local cropKey = TheContractorSilage.getCropKey(fruitTypeIndex, jobDef)
    if cropKey == nil then
        return nil, TheContractorSilage.REJECTION.NO_CROP
    end
    local tc = g_currentMission.TheContractor
    local farmer = tc.Farmers:getPerson(tc.Farmers:getCustomerIdForField(field:getId()))
    if farmer == nil or farmer.isOfficial then
        return nil, TheContractorSilage.REJECTION.NO_FARMER
    end
    local yardFarmlandId = TheContractorFieldBreakdowns.getUsableYard(farmer)
    if yardFarmlandId == nil then
        return nil, TheContractorSilage.REJECTION.NO_YARD
    end
    local _, openFarmers = TheContractorYardBales.getOpenJobs()
    if openFarmers[farmer.id] then
        return nil, TheContractorSilage.REJECTION.YARD_BUSY
    end

    local targetLiters = TheContractorSilage.getTargetLiters(field, cropKey, fruitTypeIndex)
    if targetLiters <= 0 then
        return nil, TheContractorSilage.REJECTION.NO_CROP
    end
    local yieldLiters = TheContractorSilage.getYieldLiters(field, cropKey, fruitTypeIndex)
    local best, bestCapacity = nil, math.huge
    for _, entry in ipairs(TheContractorSilage.getBunkersOn(yardFarmlandId)) do
        local uniqueId = entry.placeable.getUniqueId ~= nil and entry.placeable:getUniqueId() or nil
        local capacity = TheContractorSilage.getCapacityLiters(entry.bunker)
        if uniqueId ~= nil and TheContractorSilage.isEmpty(entry.bunker) and
                TheContractorSilage.accepts(entry.bunker, cropKey, fruitTypeIndex) and
                capacity >= yieldLiters and capacity < bestCapacity and
                not self:isBunkerHeld(uniqueId, entry.index) then
            best, bestCapacity = entry, capacity
        end
    end
    if best == nil then
        return nil, TheContractorSilage.REJECTION.NO_BUNKER
    end
    return {
        crop = cropKey,
        yardFarmlandId = yardFarmlandId,
        placeableUniqueId = best.placeable:getUniqueId(),
        bunkerIndex = best.index,
        bunkerObjectId = NetworkUtil.getObjectId(best.bunker),
        targetLiters = targetLiters,
        choppedLiters = TheContractorSilage.CROPS[cropKey].forageHarvest and 0 or nil,
        area = TheContractorSilage.getArea(best.bunker, false),
    }
end

-- Progress (every machine) --------------------------------------------------------------

-- jobId -> the mow's share done (0-1), as last read by getCompletion.
local mowByJobId = {}

-- The job's bunker readings: litres in it, the share of the target in, its
-- compaction (0-1) and whether it's blanketed. nil without the bunker.
function TheContractorSilage.getReadings(job)
    local bunker = TheContractorSilage.getBunker(job.silage)
    if bunker == nil then
        return nil
    end
    local liters = bunker.fillLevel or 0
    local target = math.max(job.silage.targetLiters or 0, 1)
    return {
        liters = liters,
        filled = math.min(1, liters / target),
        compacted = math.clamp((bunker.compactedPercent or 0) / 100, 0, 1),
        blanketed = TheContractorSilage.isBlanketed(bunker),
    }
end

-- The job's completion (0-1) from the mow's share done: done (1) only
-- once the bunker's blanketed with the target in it, else the stages'
-- shares, held under 1.
function TheContractorSilage.getCompletion(job, mowFraction)
    mowFraction = math.clamp(mowFraction or 0, 0, 1)
    mowByJobId[job.id] = mowFraction
    local readings = job.silage ~= nil and TheContractorSilage.getReadings(job) or nil
    if readings == nil then
        return TheContractorSilage.MOW_SHARE * mowFraction
    end
    if readings.blanketed and readings.filled >= 1 then
        return 1
    end
    -- A bunker filled counts as mown, whatever the scan says (a strip left).
    if readings.filled >= 1 then
        mowFraction = 1
    end
    local completion = TheContractorSilage.MOW_SHARE * mowFraction + TheContractorSilage.FILL_SHARE * readings.filled
    if readings.filled >= 1 then
        completion = completion + TheContractorSilage.COMPACT_SHARE * readings.compacted
    end
    return math.min(completion, 0.99)
end

function TheContractorSilage.clearJob(jobId)
    mowByJobId[jobId] = nil
end

-- What's next on the job, a stage key and its share done (0-1): "mow"
-- (nothing in the bunker yet), "fill", "compact", "blanket" (compacted,
-- to be blanketed) or "done".
function TheContractorSilage.getStage(job)
    local readings = TheContractorSilage.getReadings(job)
    if readings == nil or readings.liters < TheContractorSilage.EMPTY_LITERS then
        return "mow", mowByJobId[job.id] or 0
    end
    if readings.blanketed then
        return "done", 1
    end
    if readings.filled < 1 then
        return "fill", readings.filled
    end
    if readings.compacted < 1 then
        return "compact", readings.compacted
    end
    return "blanket", 1
end

-- The status chip's text: what's next and how far it's got.
function TheContractorSilage.getStatusText(job)
    local stage, share = TheContractorSilage.getStage(job)
    local key = stage == "mow" and TheContractorSilage.getTextKey(job, "mow") or "tc_silage_chip_" .. stage
    return string.format(g_i18n:getText(key), math.floor(share * 100))
end

-- "Tom's yard": where the bunker is.
function TheContractorSilage.getBunkerText(job)
    return string.format(g_i18n:getText("tc_yardBales_location"), job:getCustomerName() or "?")
end

-- The mow's share done (0-1), as this machine's progress last read it, or
-- nil before it's been read.
function TheContractorSilage.getMownShare(job)
    return mowByJobId[job.id]
end

-- "45,000 l": what has to go in the bunker.
function TheContractorSilage.getExpectedText(job)
    return g_i18n:formatVolume(job.silage.targetLiters or 0, 0)
end

-- "12,000 l (27%)": what's in the bunker, and its share of the target.
function TheContractorSilage.getFillText(job)
    local readings = TheContractorSilage.getReadings(job)
    return string.format(g_i18n:getText("tc_silage_fillShare"), g_i18n:formatVolume(readings ~= nil and
        readings.liters or 0, 0), math.floor((readings ~= nil and readings.filled or 0) * 100))
end

-- The bunker's compaction, "45%", or nil without the bunker.
function TheContractorSilage.getCompactionText(job)
    local readings = TheContractorSilage.getReadings(job)
    if readings == nil then
        return nil
    end
    return string.format("%d%%", math.floor(readings.compacted * 100))
end

-- The map marker on the bunker (TCJobHotspots), or nil: its middle, the
-- circle as wide as its diagonal (vanilla's "radius" is the width), as
-- 124's drop area's.
function TheContractorSilage.getSpot(job)
    local area = job.silage ~= nil and job.silage.area or nil
    if area == nil then
        return nil
    end
    local x, z = TheContractorSilage.getAreaMiddle(area)
    local farX, farZ = area.wx + area.hx - area.sx, area.wz + area.hz - area.sz
    return { x = x, z = z, radius = math.sqrt((farX - area.sx) ^ 2 + (farZ - area.sz) ^ 2) }
end

-- What was really chopped (275) ----------------------------------------------------------

-- Server-only, from Combine:addCutterArea (TCHaulage): litres that just went
-- into a harvester. Counted to its farm's job being chopped where it stands.
function TheContractorSilage.onChopped(combine, liters, outputFillType)
    if liters == nil or liters <= 0 or combine.rootNode == nil or g_currentMission == nil or
            not g_currentMission:getIsServer() then
        return
    end
    local tc = g_currentMission.TheContractor
    if tc == nil or tc.Jobs == nil then
        return
    end
    for _, job in ipairs(tc.Jobs:getAllJobs(combine:getOwnerFarmId())) do
        if TheContractorSilage.isOpen(job) and job.silage.choppedLiters ~= nil and
                TCFieldPreparation.getJobWindrowFillType(job) == outputFillType then
            local field = g_fieldManager:getFieldById(job.fieldId)
            local x, _, z = getWorldTranslation(combine.rootNode)
            if field ~= nil and TCFieldIds.isOnFieldsLand(field, x, z) then
                job.silage.choppedLiters = job.silage.choppedLiters + liters
                return
            end
        end
    end
end

-- The target once the field's all chopped: TARGET_FACTOR of what came off
-- it, if that's below the target it has. nil: leave it as it is.
function TheContractorSilage.getChoppedTarget(job)
    local chopped = job.silage.choppedLiters
    if chopped == nil or chopped <= 0 or (mowByJobId[job.id] or 0) < 1 then
        return nil
    end
    local target = math.floor(chopped * TheContractorSilage.TARGET_FACTOR)
    if target <= 0 or target >= (job.silage.targetLiters or 0) then
        return nil
    end
    return target
end

-- Every machine: a job's new target (the server's, or TCSilageTargetEvent).
function TheContractorSilage.applyTarget(farmId, jobId, targetLiters)
    local job = g_currentMission.TheContractor.Jobs:getJob(farmId, jobId)
    if job ~= nil and job.silage ~= nil then
        job.silage.targetLiters = targetLiters
    end
end

function TheContractorSilage:applyChoppedTargets()
    for farmId, farmJobs in pairs(g_currentMission.TheContractor.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            local target = TheContractorSilage.isOpen(job) and TheContractorSilage.getChoppedTarget(job) or nil
            if target ~= nil then
                TCLog.info("TheContractor: job %d chopped %.0f l, so needs %.0f l in the bunker, not %.0f l", job.id,
                    job.silage.choppedLiters, target, job.silage.targetLiters or 0)
                TheContractorSilage.applyTarget(farmId, job.id, target)
                if g_server ~= nil then
                    g_server:broadcastEvent(TCSilageTargetEvent.new(farmId, job.id, target))
                end
            end
        end
    end
end

-- Tipping access (every machine) --------------------------------------------------------

-- Whether the job is being worked: its bunker open to the farm.
function TheContractorSilage.isOpen(job)
    return job.silage ~= nil and job.silage.area ~= nil and
        (job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS)
end

-- The farm's open bunkers' areas, for 106's sites.
function TheContractorSilage.getSites(farmId)
    local sites = {}
    local jobs = g_currentMission.TheContractor ~= nil and g_currentMission.TheContractor.Jobs or nil
    if jobs == nil then
        return sites
    end
    for _, job in ipairs(jobs:getAllJobs(farmId)) do
        if TheContractorSilage.isOpen(job) then
            table.insert(sites, { area = job.silage.area })
        end
    end
    return sites
end

-- Whether the farm has a silage job being worked on this bunker.
function TheContractorSilage.isJobBunker(farmId, bunker)
    local jobs = g_currentMission.TheContractor ~= nil and g_currentMission.TheContractor.Jobs or nil
    if jobs == nil or bunker == nil or farmId == nil then
        return false
    end
    for _, job in ipairs(jobs:getAllJobs(farmId)) do
        if TheContractorSilage.isOpen(job) and TheContractorSilage.getBunker(job.silage) == bunker then
            return true
        end
    end
    return false
end

-- Vanilla's blanket (and open) prompt's access: its own answer, else (to
-- blanket it, while it's filling) the farm's silage job's bunker.
function TheContractorSilage.getActivatableHasAccess(activatable, superFunc, farmId)
    if superFunc(activatable, farmId) then
        return true
    end
    local bunker = activatable.bunkerSilo
    return bunker ~= nil and bunker.state == getState("FILL") and TheContractorSilage.isJobBunker(farmId, bunker)
end

-- Ending (server) ------------------------------------------------------------------------

-- Empties a bunker: everything off its area, back to filling, nothing
-- compacted (vanilla's own clear and reset).
function TheContractorSilage.emptyBunker(bunker)
    if bunker == nil then
        return false
    end
    if bunker.clearSiloArea ~= nil then
        bunker:clearSiloArea()
    end
    if bunker.state ~= getState("FILL") and bunker.setState ~= nil then
        bunker:setState(getState("FILL"), false)
    end
    bunker.fillLevel = 0
    if bunker.updateCompacting ~= nil then
        bunker:updateCompacting(0)
    else
        bunker.compactedFillLevel = 0
        bunker.compactedPercent = 0
    end
    return true
end

-- A completed job's bunker ferments, then is fed out.
function TheContractorSilage:onJobCompleted(job)
    TheContractorSilage.clearJob(job.id)
    if job.silage == nil then
        return
    end
    -- A job completed by hand (tcJob state) before it was blanketed: the
    -- bunker's cleared, as there's nothing to ferment.
    local bunker = TheContractorSilage.getBunker(job.silage)
    if bunker ~= nil and not TheContractorSilage.isBlanketed(bunker) then
        TheContractorSilage.emptyBunker(bunker)
        return
    end
    table.insert(self.feedOuts, { placeableUniqueId = job.silage.placeableUniqueId,
        bunkerIndex = job.silage.bunkerIndex })
    TCLog.info("TheContractor: job %d's bunker (%s #%d) blanketed, to be fed out once it's fermented", job.id,
        tostring(job.silage.placeableUniqueId), job.silage.bunkerIndex or 1)
end

-- A missed job's bunker is cleared at once.
function TheContractorSilage:onJobMissed(job)
    TheContractorSilage.clearJob(job.id)
    if job.silage == nil then
        return
    end
    local bunker = TheContractorSilage.getBunker(job.silage)
    if TheContractorSilage.emptyBunker(bunker) then
        TCLog.info("TheContractor: job %d missed, its bunker (%s #%d) cleared", job.id,
            tostring(job.silage.placeableUniqueId), job.silage.bunkerIndex or 1)
    end
end

-- A live job's bunker blanketed short can never be done.
function TheContractorSilage:checkJobs()
    local jobs = g_currentMission.TheContractor.Jobs
    local short = {}
    for _, farmJobs in pairs(jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if TheContractorSilage.isOpen(job) then
                local readings = TheContractorSilage.getReadings(job)
                if readings ~= nil and readings.blanketed and readings.filled < 1 then
                    table.insert(short, job)
                end
            end
        end
    end
    for _, job in ipairs(short) do
        TCLog.info("TheContractor: job %d's bunker was blanketed short of its %.0f l, so it's missed", job.id,
            job.silage.targetLiters or 0)
        jobs:missJob(job)
    end
end

-- The feed-outs: a fermented bunker (or one opened) is emptied; one gone,
-- or emptied by someone else, is forgotten.
function TheContractorSilage:checkFeedOuts()
    local kept = {}
    for _, feedOut in ipairs(self.feedOuts) do
        local bunker = TheContractorSilage.findBunker(feedOut.placeableUniqueId, feedOut.bunkerIndex)
        if bunker == nil then
            TCLog.info("TheContractor: bunker %s #%d to feed out is gone", tostring(feedOut.placeableUniqueId),
                feedOut.bunkerIndex or 1)
        elseif bunker.state == getState("FERMENTED") or bunker.state == getState("DRAIN") then
            TheContractorSilage.emptyBunker(bunker)
            TCLog.info("TheContractor: bunker %s #%d fermented and fed out", tostring(feedOut.placeableUniqueId),
                feedOut.bunkerIndex or 1)
        elseif not TheContractorSilage.isEmpty(bunker) then
            table.insert(kept, feedOut)
        end
    end
    self.feedOuts = kept
end

function TheContractorSilage:update(dt)
    if not g_currentMission:getIsServer() then
        return
    end
    self.checkMs = self.checkMs + dt
    if self.checkMs < TheContractorSilage.CHECK_INTERVAL_MS then
        return
    end
    self.checkMs = 0
    -- Before a bunker's judged short of its target.
    self:applyChoppedTargets()
    self:checkJobs()
    self:checkFeedOuts()
end

-- Saves and sync -----------------------------------------------------------------------

local AREA_FIELDS = { "sx", "sz", "wx", "wz", "hx", "hz" }

function TheContractorSilage.writeStream(streamId, silage)
    if streamWriteBool(streamId, silage ~= nil) then
        streamWriteString(streamId, silage.crop or "")
        streamWriteInt32(streamId, silage.yardFarmlandId or 0)
        streamWriteInt32(streamId, silage.bunkerIndex or 1)
        local bunker = g_currentMission:getIsServer() and TheContractorSilage.getBunker(silage) or nil
        local objectId = bunker ~= nil and NetworkUtil.getObjectId(bunker) or silage.bunkerObjectId
        streamWriteInt32(streamId, objectId or 0)
        streamWriteFloat32(streamId, silage.targetLiters or 0)
        if streamWriteBool(streamId, silage.area ~= nil) then
            for _, name in ipairs(AREA_FIELDS) do
                streamWriteFloat32(streamId, silage.area[name])
            end
        end
    end
end

function TheContractorSilage.readStream(streamId)
    if not streamReadBool(streamId) then
        return nil
    end
    local silage = {
        crop = streamReadString(streamId),
        yardFarmlandId = streamReadInt32(streamId),
        bunkerIndex = streamReadInt32(streamId),
        bunkerObjectId = streamReadInt32(streamId),
        targetLiters = streamReadFloat32(streamId),
    }
    if streamReadBool(streamId) then
        silage.area = {}
        for _, name in ipairs(AREA_FIELDS) do
            silage.area[name] = streamReadFloat32(streamId)
        end
    end
    return silage
end

function TheContractorSilage.saveToXML(xmlFile, key, silage)
    setXMLString(xmlFile, key .. "#crop", silage.crop or "")
    setXMLInt(xmlFile, key .. "#yardFarmlandId", silage.yardFarmlandId or 0)
    setXMLString(xmlFile, key .. "#placeableUniqueId", silage.placeableUniqueId or "")
    setXMLInt(xmlFile, key .. "#bunkerIndex", silage.bunkerIndex or 1)
    setXMLFloat(xmlFile, key .. "#targetLiters", silage.targetLiters or 0)
    if silage.choppedLiters ~= nil then
        setXMLFloat(xmlFile, key .. "#choppedLiters", silage.choppedLiters)
    end
    if silage.area ~= nil then
        for _, name in ipairs(AREA_FIELDS) do
            setXMLFloat(xmlFile, key .. ".area#" .. name, silage.area[name])
        end
    end
end

function TheContractorSilage.loadFromXML(xmlFile, key)
    if not hasXMLProperty(xmlFile, key) then
        return nil
    end
    local uniqueId = getXMLString(xmlFile, key .. "#placeableUniqueId")
    local silage = {
        crop = getXMLString(xmlFile, key .. "#crop") or "grass",
        yardFarmlandId = getXMLInt(xmlFile, key .. "#yardFarmlandId") or 0,
        placeableUniqueId = uniqueId ~= "" and uniqueId or nil,
        bunkerIndex = getXMLInt(xmlFile, key .. "#bunkerIndex") or 1,
        targetLiters = getXMLFloat(xmlFile, key .. "#targetLiters") or 0,
        choppedLiters = getXMLFloat(xmlFile, key .. "#choppedLiters"),
    }
    if hasXMLProperty(xmlFile, key .. ".area") then
        silage.area = {}
        for _, name in ipairs(AREA_FIELDS) do
            silage.area[name] = getXMLFloat(xmlFile, key .. ".area#" .. name) or 0
        end
    end
    return silage
end

function TheContractorSilage:loadFromXMLFile(xmlFile)
    self.feedOuts = {}
    local i = 0
    while true do
        local key = string.format("%s.silage.feedOut(%d)", TheContractor.SaveKey, i)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local uniqueId = getXMLString(xmlFile, key .. "#placeableUniqueId")
        if uniqueId ~= nil and uniqueId ~= "" then
            table.insert(self.feedOuts, { placeableUniqueId = uniqueId,
                bunkerIndex = getXMLInt(xmlFile, key .. "#bunkerIndex") or 1 })
        end
        i = i + 1
    end
end

function TheContractorSilage:saveToXmlFile(xmlFile)
    for i, feedOut in ipairs(self.feedOuts) do
        local key = string.format("%s.silage.feedOut(%d)", TheContractor.SaveKey, i - 1)
        setXMLString(xmlFile, key .. "#placeableUniqueId", feedOut.placeableUniqueId)
        setXMLInt(xmlFile, key .. "#bunkerIndex", feedOut.bunkerIndex or 1)
    end
end

-- The feed-outs are the server's alone, and a job's silage travels with
-- the job.
function TheContractorSilage:writeInitialClientState(streamId, connection)
end

function TheContractorSilage:readInitialClientState(streamId, connection)
end

-- Console (tcDebug) ---------------------------------------------------------------------

local STATE_NAMES = { [0] = "filling", "blanketed", "fermented", "opened" }

-- Every bunker in a farmer's yard, in a fixed order: { farmer, yardFarmlandId,
-- placeable, index, bunker }. Numbered from 1 for the console.
function TheContractorSilage:getYardBunkerList()
    local list = {}
    local tc = g_currentMission.TheContractor
    for _, farmer in ipairs(tc.Farmers:getFarmers()) do
        local yardFarmlandId = TheContractorFieldBreakdowns.getUsableYard(farmer)
        for _, entry in ipairs(TheContractorSilage.getBunkersOn(yardFarmlandId)) do
            entry.farmer = farmer
            entry.yardFarmlandId = yardFarmlandId
            table.insert(list, entry)
        end
    end
    return list
end

function TheContractorSilage:getHolderText(entry)
    local uniqueId = entry.placeable.getUniqueId ~= nil and entry.placeable:getUniqueId() or nil
    for _, feedOut in ipairs(self.feedOuts) do
        if feedOut.placeableUniqueId == uniqueId and feedOut.bunkerIndex == entry.index then
            return "feed-out to come"
        end
    end
    for farmId, farmJobs in pairs(g_currentMission.TheContractor.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if isLive(job) and job.silage.placeableUniqueId == uniqueId and job.silage.bunkerIndex == entry.index then
                return string.format("farm %d job %d (%.0f l)", farmId, job.id, job.silage.targetLiters or 0)
            end
        end
    end
    return "free"
end

function TheContractorSilage:getConsoleBunkersText()
    local list = self:getYardBunkerList()
    if #list == 0 then
        return "bunkers: no farmer has a bunker in their yard"
    end
    local lines = { string.format("bunkers: %d in farmers' yards", #list) }
    for number, entry in ipairs(list) do
        local bunker = entry.bunker
        table.insert(lines, string.format("  #%d %s's yard (farmland %d), bunker %d: %s, %.0f l, %d%% compacted, holds %.0f l, %s",
            number, entry.farmer.name or "?", entry.yardFarmlandId, entry.index,
            STATE_NAMES[bunker.state] or tostring(bunker.state), bunker.fillLevel or 0, bunker.compactedPercent or 0,
            TheContractorSilage.getCapacityLiters(bunker), self:getHolderText(entry)))
    end
    return table.concat(lines, "\n")
end

function TheContractorSilage:getConsoleEntry(text)
    local number = tonumber(text or "")
    return number ~= nil and self:getYardBunkerList()[number] or nil
end

function TheContractorSilage.registerConsoleCommands()
    TCConsole.registerHint("bunker", "a bunker's number (tcDebug bunkers)")
    TCConsole.register("debug", "bunkers", {
        args = "",
        description = "230: every bunker in a farmer's yard: its state, litres, compaction, what it holds and what holds it",
        run = function(farmId, args)
            if #args > 0 then
                return false
            end
            return g_currentMission.TheContractor.Silage:getConsoleBunkersText()
        end,
    })
    TCConsole.register("debug", "bunkerFerment", {
        args = "<bunker>",
        description = "230: a blanketed bunker fermented now, so a feed-out to come happens at the next check",
        run = function(farmId, args)
            if #args ~= 1 then
                return false
            end
            local entry = g_currentMission.TheContractor.Silage:getConsoleEntry(args[1])
            if entry == nil then
                return false
            end
            if entry.bunker.state ~= getState("CLOSED") then
                return "bunkerFerment: that bunker isn't blanketed"
            end
            entry.bunker.fermentingPercent = 1
            entry.bunker:setState(getState("FERMENTED"), true)
            return string.format("bunkerFerment: bunker #%s fermented", args[1])
        end,
    })
    TCConsole.register("debug", "bunkerEmpty", {
        args = "<bunker>",
        description = "230: a bunker emptied now, as a feed-out or a missed job does",
        run = function(farmId, args)
            if #args ~= 1 then
                return false
            end
            local entry = g_currentMission.TheContractor.Silage:getConsoleEntry(args[1])
            if entry == nil then
                return false
            end
            TheContractorSilage.emptyBunker(entry.bunker)
            return string.format("bunkerEmpty: bunker #%s emptied", args[1])
        end,
    })
end

-- Vanilla's prompt class: its instances find the method through it, so
-- patching the class reaches every bunker.
if BunkerSiloActivatable ~= nil and BunkerSiloActivatable.getHasAccess ~= nil and Utils ~= nil and
        not BunkerSiloActivatable.tcSilageHookInstalled then
    BunkerSiloActivatable.getHasAccess = Utils.overwrittenFunction(BunkerSiloActivatable.getHasAccess,
        TheContractorSilage.getActivatableHasAccess)
    BunkerSiloActivatable.tcSilageHookInstalled = true
end

