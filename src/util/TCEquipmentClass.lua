-- Equipment size/capability classification (009). Only tractors carry a
-- vanilla small/medium/large split, and it's expressed as a suffix on the
-- store category id (TRACTORSS/TRACTORSM/TRACTORSL), not a numeric stat.
-- Confirmed by FS25_RedTape's tractor demo scheme (SchemeList.lua's
-- rt_scheme_tractor_demo), which already relies on exactly these three
-- category ids to pick a tractor of a given size for its demo events — so
-- we reuse the game's own bucketing instead of inventing power/mass
-- thresholds (see 009's Outcome for why the original threshold plan was
-- dropped). No other vehicle type has an equivalent S/M/L split, so
-- everything else is left as a single category (e.g. "COMBINES") rather
-- than force-fit into small/medium/large.

TCEquipmentClass = {}

TCEquipmentClass.TRACTOR_SIZE_CATEGORIES = {
    TRACTORSS = "small",
    TRACTORSM = "medium",
    TRACTORSL = "large",
}

-- storeItem.categoryName is categoryNames[1], the item's primary category
-- (shop/StoreManager.lua, StoreItemUtil.loadSpecsFromXML) — fine here since
-- vanilla tractors only ever carry one of the three size categories as
-- their primary category.
local function getStoreItem(vehicle)
    if vehicle == nil or vehicle.configFileName == nil then
        return nil
    end

    return g_storeManager:getItemByXMLFilename(vehicle.configFileName)
end

-- Returns "small" | "medium" | "large" for a tractor, or nil for anything
-- else — implements, harvesters, etc. don't carry a size-tiered store
-- category in vanilla (see file header). Callers that need to bucket
-- non-tractor equipment should match on getCategory() instead.
function TCEquipmentClass.getSizeTier(vehicle)
    local storeItem = getStoreItem(vehicle)
    if storeItem == nil or storeItem.categoryName == nil then
        return nil
    end

    return TCEquipmentClass.TRACTOR_SIZE_CATEGORIES[storeItem.categoryName]
end

-- Returns the vehicle's primary store category id (e.g. "COMBINES",
-- "TRACTORSM", "PLOWS"), or nil if it has no resolvable store item. This is
-- the single bucket non-tractor equipment is classified by, since it has no
-- size tier of its own.
function TCEquipmentClass.getCategory(vehicle)
    local storeItem = getStoreItem(vehicle)
    if storeItem == nil then
        return nil
    end

    return storeItem.categoryName
end

-- Job equipment requirements --------------------------------------------
--
-- Matched on what a vehicle can actually *do* (its specializations), not
-- its store category. Store categories turned out too coarse and
-- inconsistent to key jobs off: combines live under HARVESTERS (there is no
-- COMBINES category, the original harvest requirement never matched
-- anything), a spinach harvester under SPINACHHARVESTERS, planters under
-- PLANTERS rather than SEEDERS, disc harrows under DISCHARROWS rather than
-- CULTIVATORS, and so on. Specializations are also what vanilla's own AI
-- and field missions care about, and mod equipment gets them for free.
--
-- Harvest is crop-specific: something has to *cut* the job's crop (a header
-- whose spec_cutter lists that fruit, or a combined cutter+harvester unit
-- like the spinach/beet harvesters), something has to *harvest* it
-- (spec_combine — the combine itself, or that same combined unit), and if
-- the harvester has no engine of its own (a trailed spinach harvester) a
-- tractor to pull it.

function TCEquipmentClass.isTractor(vehicle)
    return TCEquipmentClass.getSizeTier(vehicle) ~= nil
end

-- Whether a crop is harvested as itself: a harvest job's customer wants
-- their crop, not what a fruit type converter makes of it (a forage
-- harvester's chaff). Only a crop vanilla never contracts out
-- (useForFieldMissions false: poplar, which only ever comes off as
-- woodchips) may come off converted - it's only ever on a player's own
-- field (203), where whatever comes off is theirs. nil (any crop) and
-- anything we can't read count as needing the crop itself.
function TCEquipmentClass.mayHarvestConverted(fruitTypeIndex)
    if fruitTypeIndex == nil or g_fruitTypeManager == nil then
        return false
    end
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    return fruitType ~= nil and fruitType.useForFieldMissions == false
end

-- Whether a cutter cuts the crop: it's in its list and, unless
-- mayHarvestConverted, the cutter doesn't convert it (Cutter:
-- spec.fruitTypeConverters) - a forage harvester's direct-cut or maize
-- header, making chaff, is no use on a soybean job.
-- fruitTypeIndex nil means "any crop" — used where a harvest job's crop
-- isn't known (e.g. the tcJob availability per-type summary).
-- jobDef: for a forageHarvest job (275) only a header that chops counts: it
-- cuts the crop's forage stage (allowsForageGrowthState) and makes of it what
-- the game's forage harvesters do.
function TCEquipmentClass.canCutFruit(vehicle, fruitTypeIndex, jobDef)
    local spec = vehicle.spec_cutter
    if spec == nil or spec.fruitTypeIndices == nil then
        return false
    end
    local converters = spec.fruitTypeConverters or {}
    if jobDef ~= nil and jobDef.forageHarvest then
        if not spec.allowsForageGrowthState then
            return false
        end
        for _, index in ipairs(spec.fruitTypeIndices) do
            local wanted = TheContractorJobGeneration.getForageConversion(index)
            if (fruitTypeIndex == nil or index == fruitTypeIndex) and wanted ~= nil and converters[index] ~= nil and
                    converters[index].fillTypeIndex == wanted.fillTypeIndex then
                return true
            end
        end
        return false
    end
    local converted = TCEquipmentClass.mayHarvestConverted(fruitTypeIndex)
    for _, index in ipairs(spec.fruitTypeIndices) do
        if (fruitTypeIndex == nil or index == fruitTypeIndex) and (converted or converters[index] == nil) then
            return true
        end
    end
    return false
end

function TCEquipmentClass.isHarvester(vehicle)
    return vehicle.spec_combine ~= nil
end

-- Whether a harvester can take this crop. One with its own cutter can if
-- the cutter cuts it (canCutFruit); a combine without one cuts nothing
-- itself, so what it can harvest is what its tank takes, which is what
-- Cutter:isAttachAllowed checks (Combine:getIsCutterCompatible) before
-- letting a header hitch on. The tank has to take the crop's own fill
-- type: a grain combine takes wheat and maize but not cotton, and a forage
-- harvester, whose tank takes only what a converter makes of the crop
-- (chaff), takes none - the customer wants their crop, not silage. For a
-- crop that mayHarvestConverted, a converter's output counts too.
-- Anything we can't read counts as taking it - better a harvester shown
-- that can't do the job than one hidden that can.
-- jobDef: for a forageHarvest job (275) it's the other way round: the tank
-- has to take what the crop's chopped into, so a grain combine doesn't count.
function TCEquipmentClass.canHarvestFruit(vehicle, fruitTypeIndex, jobDef)
    if not TCEquipmentClass.isHarvester(vehicle) then
        return false
    end
    if vehicle.spec_cutter ~= nil then
        return TCEquipmentClass.canCutFruit(vehicle, fruitTypeIndex, jobDef)
    end
    local fillUnitIndex = vehicle.spec_combine.fillUnitIndex
    if fruitTypeIndex == nil or fillUnitIndex == nil or vehicle.getFillUnitSupportsFillType == nil or
        g_fruitTypeManager == nil or g_fruitTypeManager.getFillTypeIndexByFruitTypeIndex == nil then
        return true
    end

    if jobDef ~= nil and jobDef.forageHarvest then
        local conversion = TheContractorJobGeneration.getForageConversion(fruitTypeIndex)
        return conversion ~= nil and
            vehicle:getFillUnitSupportsFillType(fillUnitIndex, conversion.fillTypeIndex) == true
    end

    local fillTypeIndex = g_fruitTypeManager:getFillTypeIndexByFruitTypeIndex(fruitTypeIndex)
    if fillTypeIndex ~= nil and vehicle:getFillUnitSupportsFillType(fillUnitIndex, fillTypeIndex) then
        return true
    end
    if not TCEquipmentClass.mayHarvestConverted(fruitTypeIndex) then
        return fillTypeIndex == nil
    end
    for _, converter in pairs(g_fruitTypeManager.fruitTypeConverters or {}) do
        local conversion = converter[fruitTypeIndex]
        if conversion ~= nil and conversion.fillTypeIndex ~= nil and
            vehicle:getFillUnitSupportsFillType(fillUnitIndex, conversion.fillTypeIndex) then
            return true
        end
    end
    return false
end

function TCEquipmentClass.isSelfPropelled(vehicle)
    return vehicle.spec_motorized ~= nil
end

-- A standalone header, as opposed to a harvester with its own cutter built
-- in (spinach/beet harvesters).
function TCEquipmentClass.isStandaloneCutter(vehicle, fruitTypeIndex, jobDef)
    return TCEquipmentClass.canCutFruit(vehicle, fruitTypeIndex, jobDef) and not TCEquipmentClass.isHarvester(vehicle)
end

-- Whether a job type's kit is a harvester and header that take its crop: a
-- harvest (cropDependent), or a crop chopped green (275's forageHarvest).
function TCEquipmentClass.usesHarvester(jobDef)
    return jobDef.cropDependent == true or jobDef.forageHarvest == true
end

-- Whether `implement` could ever hitch to one of `attacher`'s joints -
-- the same jointType + AttacherJoints.getAttacherJointCompatibility test
-- TCJobSiteSetup's rigging uses, minus anything about what's currently
-- occupying the joints.
function TCEquipmentClass.canHitch(attacher, implement)
    if attacher.getAttacherJoints == nil or implement.getInputAttacherJoints == nil then
        return false
    end
    for _, attacherJoint in ipairs(attacher:getAttacherJoints()) do
        for _, inputJoint in ipairs(implement:getInputAttacherJoints()) do
            if inputJoint.jointType == attacherJoint.jointType and
                AttacherJoints.getAttacherJointCompatibility(attacher, attacherJoint, implement, inputJoint) then
                return true
            end
        end
    end
    return false
end

-- Whether a header fits a harvester: it has to hitch on, and the
-- harvester's tank has to take what the header puts out - the same check
-- base-game Cutter:isAttachAllowed makes (Combine:getIsCutterCompatible),
-- which is what stops a player hitching e.g. a grain header to a forage
-- harvester by hand.
function TCEquipmentClass.isCutterCompatible(harvester, cutter)
    local spec = cutter.spec_cutter
    if spec == nil or spec.outputFillTypes == nil or harvester.getIsCutterCompatible == nil then
        return false
    end
    return harvester:getIsCutterCompatible(spec.outputFillTypes) and TCEquipmentClass.canHitch(harvester, cutter)
end

-- 181: whether a baler takes the windrow the crop's baled from
-- (getBaleWindrowFillType): a map's alfalfa is baled from its own
-- DRYALFALFA_WINDROW, which a baler only picks up if the map has bales of
-- it. fruitTypeIndex nil means "any crop"; anything we can't read counts as
-- taking it.
function TCEquipmentClass.canBaleFruit(vehicle, fruitTypeIndex)
    local windrow = TheContractorJobGeneration.getBaleWindrowFillType(fruitTypeIndex)
    local fillUnitIndex = vehicle.spec_baler ~= nil and vehicle.spec_baler.fillUnitIndex or nil
    if windrow == nil or fillUnitIndex == nil or vehicle.getFillUnitSupportsFillType == nil then
        return true
    end
    return vehicle:getFillUnitSupportsFillType(fillUnitIndex, windrow) == true
end

-- 286: a subsoiler: no plough, but it resets the field's plough level as
-- one does (Cultivator's isSubsoiler).
function TCEquipmentClass.isSubsoiler(vehicle)
    return vehicle.spec_cultivator ~= nil and vehicle.spec_cultivator.isSubsoiler == true
end

-- A job's JOB_TYPES entry as its equipment's to be checked against. 286:
-- with takesSubsoiler for a plough job a subsoiler does too
-- (TCFieldPreparation.canSubsoil). Pass this, not the type's own entry,
-- wherever there's a job.
function TCEquipmentClass.getJobDef(job)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    if jobDef ~= nil and jobDef.ownFieldSubsoil and TCFieldPreparation.canSubsoil(job) then
        return setmetatable({ takesSubsoiler = true }, { __index = jobDef })
    end
    return jobDef
end

-- Whether `vehicle` is the implement a non-harvest job type needs (032):
-- it carries the job's implementSpec and none of its excludedSpecs (a plow
-- with a packer isn't a cultivator), and on top of that a weeder has to be
-- able to do the job (canWeed), a roller has to roll soil (209), and a
-- sprayer has to take one of the job's products (fertilizer, herbicide or
-- lime - the same sprayer spec covers fertilizer and lime spreaders, manure
-- spreaders and slurry tankers). A sowing machine has to take the job's crop
-- (canSowFruit): a grain drill can't put in parsnips, nor a potato planter
-- wheat. fruitTypeIndex nil means "any crop", as for canCutFruit.
-- standingCrop (getStandingCrop) is the crop on the job's field right now,
-- nil when that isn't known (a job type check at generation).
function TCEquipmentClass.isJobImplement(vehicle, jobDef, fruitTypeIndex, standingCrop)
    if jobDef.takesSubsoiler and TCEquipmentClass.isSubsoiler(vehicle) then
        return true
    end
    if jobDef.implementSpec == nil or vehicle[jobDef.implementSpec] == nil then
        return false
    end
    for _, spec in ipairs(jobDef.excludedSpecs or {}) do
        if vehicle[spec] ~= nil then
            return false
        end
    end

    if jobDef.implementSpec == "spec_sowingMachine" then
        return TCEquipmentClass.canSowFruit(vehicle, fruitTypeIndex)
    end

    if jobDef.implementSpec == "spec_baler" then
        return TCEquipmentClass.canBaleFruit(vehicle, fruitTypeIndex)
    end

    -- 209: a soil roller; a grass-only roller (Roller's isGrassRoller
    -- without isSoilRoller) never touches the roller level.
    if jobDef.implementSpec == "spec_roller" then
        return vehicle.spec_roller.isSoilRoller ~= false
    end

    if jobDef.weederType ~= nil then
        return TCEquipmentClass.canWeed(vehicle, jobDef, standingCrop)
    end

    if jobDef.implementSpec == "spec_sprayer" and jobDef.supplyFillTypeNames ~= nil then
        local fillUnitIndex = vehicle.spec_sprayer.fillUnitIndex
        if fillUnitIndex == nil or vehicle.getFillUnitSupportsFillType == nil then
            return false
        end
        for _, fillTypeIndex in ipairs(TCJobSupplies.getProductFillTypes(jobDef)) do
            if vehicle:getFillUnitSupportsFillType(fillUnitIndex, fillTypeIndex) then
                return true
            end
        end
        return false
    end

    return true
end

-- Whether a weeder can do a weed or hoe job. The job's own kind (a tine
-- weeder for weeding, a hoe for hoeing - vanilla's WeedMission/HoeMission
-- tell them apart by Weeder's isHoeWeeder) always can: the job was offered
-- for a crop that kind can work. The other kind can when it kills every
-- weed state the job's own kind does (the weed system's weeder
-- replacements: a hoe clears all a tine weeder does, not the other way
-- round) and, with the standing crop known, the crop is at a stage that
-- kind can work: past it the tool leaves the weeds standing
-- (FSDensityMapUtil.updateWeederArea: the crop at or below the tool's last
-- allowed stage, or cut). A hoe's stages and a tine weeder's differ per
-- crop (a hoe stops earlier in cereals, later in sugar beet).
function TCEquipmentClass.canWeed(vehicle, jobDef, standingCrop)
    local isHoe = vehicle.spec_weeder.isHoeWeeder == true
    local jobIsHoe = jobDef.weederType == "hoe"
    if isHoe == jobIsHoe then
        return true
    end

    local weedSystem = g_currentMission ~= nil and g_currentMission.weedSystem or nil
    if weedSystem == nil or weedSystem.getWeederReplacements == nil then
        return false
    end
    local jobReplacements = weedSystem:getWeederReplacements(jobIsHoe)
    local toolReplacements = weedSystem:getWeederReplacements(isHoe)
    if jobReplacements == nil or jobReplacements.weed == nil or toolReplacements == nil or
        toolReplacements.weed == nil then
        return false
    end
    for state, target in pairs(jobReplacements.weed.replacements) do
        if target == 0 and toolReplacements.weed.replacements[state] ~= 0 then
            return false
        end
    end

    if standingCrop ~= nil and standingCrop.fruitTypeIndex ~= nil and
        standingCrop.fruitTypeIndex ~= FruitType.UNKNOWN then
        local fruitType = g_fruitTypeManager:getFruitTypeByIndex(standingCrop.fruitTypeIndex)
        if fruitType ~= nil then
            local maxState = isHoe and fruitType.maxWeederHoeState or fruitType.maxWeederState
            local growthState = standingCrop.growthState or 0
            return growthState <= (maxState or 0) or growthState == fruitType.cutState
        end
    end
    return true
end

-- The crop standing on a weed or hoe job's field right now, as
-- { fruitTypeIndex, growthState } for canWeed; nil for any other job type,
-- or a field that can't be found. Read from the density map at the field's
-- centre, as the field's own state is (FieldState:update), since vanilla
-- only keeps that up to date on the server and the menu asks on clients.
function TCEquipmentClass.getStandingCrop(jobDef, fieldId)
    if jobDef == nil or jobDef.weederType == nil or fieldId == nil then
        return nil
    end
    local field = g_fieldManager:getFieldById(fieldId)
    if field == nil or field.posX == nil or field.posZ == nil then
        return nil
    end
    local state = FieldState.new()
    state:update(field.posX, field.posZ)
    return { fruitTypeIndex = state.fruitTypeIndex, growthState = state.growthState }
end

-- Whether a sowing machine can put in this crop: it's in the machine's own
-- seed list (SowingMachine's spec.seeds, from its seedFruitTypeCategories/
-- seedFruitTypes), the same list the player cycles through in the cab.
-- That's what tells a seeder from a planter, mod machines included.
-- fruitTypeIndex nil means "any crop". A machine with no list we can read
-- counts as taking it - better shown and unable than hidden and able.
function TCEquipmentClass.canSowFruit(vehicle, fruitTypeIndex)
    local spec = vehicle.spec_sowingMachine
    if spec == nil then
        return false
    end
    if fruitTypeIndex == nil or fruitTypeIndex == FruitType.UNKNOWN or spec.seeds == nil then
        return true
    end
    for _, index in ipairs(spec.seeds) do
        if index == fruitTypeIndex then
            return true
        end
    end
    return false
end

-- Seed tanks (032 follow-up): some seeders have no hopper of their own
-- (capacity 0) and are fed from a separate tank - typically a front hopper
-- on the tractor's front linkage. Vanilla draws their seed from any vehicle
-- in the same rig with a fill unit that takes the seed
-- (SowingMachine:onStateChange -> FillUnit.addFillTypeSources), so that's
-- what counts as a seed tank here: something hitchable, not itself a
-- seeder, trailer or pallet, with a fill unit that takes
-- getSeedTankFillType(). Read at each use: vanilla fills FillType in only
-- as the map loads, after our scripts are sourced, so a copy taken at
-- source time is nil and no tank ever counted.
function TCEquipmentClass.getSeedTankFillType()
    return FillType.SEEDS
end

-- Whether a seeder has no hopper of its own to sow from (a seeder that uses
-- up a consumable instead - a tree planter's saplings - doesn't count).
function TCEquipmentClass.needsSeedTank(vehicle)
    local spec = vehicle.spec_sowingMachine
    if spec == nil or spec.consumableName ~= nil or vehicle.getFillUnitCapacity == nil then
        return false
    end
    local capacity = vehicle:getFillUnitCapacity(spec.fillUnitIndex)
    return capacity == nil or capacity <= 0
end

function TCEquipmentClass.isSeedTank(vehicle)
    if vehicle.spec_sowingMachine ~= nil or vehicle.spec_trailer ~= nil or vehicle.isPallet or
        vehicle.spec_motorized ~= nil or vehicle.getInputAttacherJoints == nil or vehicle.spec_fillUnit == nil then
        return false
    end
    for _, fillUnit in pairs(vehicle.spec_fillUnit.fillUnits) do
        if fillUnit.capacity > 0 and fillUnit.supportedFillTypes[TCEquipmentClass.getSeedTankFillType()] then
            return true
        end
    end
    return false
end

-- Tools on a tank: some implements do no work of their own and work
-- through whatever's hitched to them - a slurry tanker (Kotte's Profi)
-- with a dribble bar or injector on its rear hitch. The AI finds the tool
-- through the tank's hitch (AttacherJoints:addVehicleToAIImplementList);
-- the tank itself has no AI markers, so with no tool on the AI won't
-- start. Whether `vehicle` is one of those: something can hitch to it, it
-- has no AI markers of its own, and it either takes its tool's AI
-- attributes (ai.useAttributesOfAttachedImplement) or is a spreader with
-- no work areas of its own - so a sprayer with a hitch for a trailer isn't
-- one, and nor is a machine that works without work areas or AI markers
-- (a bale wrapper with a rear hitch, #29).
function TCEquipmentClass.needsTool(vehicle)
    local spec = vehicle.spec_aiImplement
    if spec == nil or vehicle.spec_attacherJoints == nil then
        return false
    end
    local setup = vehicle.getCustomAIImplementBaseSetup ~= nil and vehicle:getCustomAIImplementBaseSetup() or nil
    if setup == nil or setup.rightMarker == nil then
        setup = spec
    end
    if setup.leftMarker ~= nil and setup.rightMarker ~= nil and setup.backMarker ~= nil then
        return false
    end
    if spec.useAttributesOfAttachedImplement then
        return true
    end
    if vehicle.spec_sprayer == nil then
        return false
    end
    local workAreas = vehicle.spec_workArea ~= nil and vehicle.spec_workArea.workAreas or nil
    return workAreas == nil or #workAreas == 0
end

-- Carriers: some implements only go on another implement, never on a
-- tractor: a seeder mounted on a power or disc harrow (mod combinations
-- like Amazone's Centaya on its KG, Pöttinger's Aerosem on its Fox). The
-- carrier isn't the job's implement (a harrow on a sow job) but goes with
-- it. Whether `carrier` is one for `implement`: an implement of its own
-- (hitches to something, has no engine) that `implement` hitches to.
-- Nothing's named: any machine that fits counts, whatever mod it's from.
function TCEquipmentClass.canCarry(carrier, implement)
    if carrier == implement or carrier.spec_motorized ~= nil or carrier.spec_attacherJoints == nil or
        carrier.getInputAttacherJoints == nil then
        return false
    end
    return TCEquipmentClass.canHitch(carrier, implement)
end

-- Whether `implement` hitches to `attacher`; nil when either can't say
-- (no joints to read), which counts as fitting.
local function hitchesTo(attacher, implement)
    if attacher.getAttacherJoints == nil or implement.getInputAttacherJoints == nil then
        return nil
    end
    return TCEquipmentClass.canHitch(attacher, implement)
end

-- Power units: a machine with an engine and hitches that isn't a tractor
-- by its store category (isTractor), nor a harvester - a self-propelled
-- swather whose mower headers hitch on (the AGCO Swather Pack's, in the
-- shop's mowers). It stands in for a tractor only for an implement that
-- hitches to it (canPullAny), so a truck or a telehandler is never offered
-- to pull a plough. It has no size tier, so, as with a self-propelled
-- combine, driving it needs no tractor experience.
function TCEquipmentClass.isPowerUnit(vehicle)
    return vehicle.spec_motorized ~= nil and vehicle.spec_attacherJoints ~= nil and
        vehicle.getAttacherJoints ~= nil and not TCEquipmentClass.isTractor(vehicle) and
        not TCEquipmentClass.isHarvester(vehicle)
end

-- Whether `vehicle` can be the tractor for one of `implements`: a tractor
-- always can, a power unit only if one of them hitches to it.
function TCEquipmentClass.canPullAny(vehicle, implements)
    if TCEquipmentClass.isTractor(vehicle) then
        return true
    end
    if not TCEquipmentClass.isPowerUnit(vehicle) then
        return false
    end
    for _, implement in ipairs(implements) do
        if implement ~= vehicle and TCEquipmentClass.canHitch(vehicle, implement) then
            return true
        end
    end
    return false
end

-- Whether `implement` can be rigged from `vehicles` with one of `tractors`:
-- on a tractor, or on a carrier (canCarry) that goes on one.
local function fitsRig(implement, vehicles, tractors)
    for _, tractor in ipairs(tractors) do
        if hitchesTo(tractor, implement) ~= false then
            return true
        end
    end
    for _, carrier in ipairs(vehicles) do
        if not TCEquipmentClass.isTractor(carrier) and TCEquipmentClass.canCarry(carrier, implement) then
            for _, tractor in ipairs(tractors) do
                if hitchesTo(tractor, carrier) ~= false then
                    return true
                end
            end
        end
    end
    return false
end

-- Whether `carrier` should be offered for `implement`, with `tractors` the
-- farm's tractors and power units: only when the implement can't go on
-- any of them itself (a seeder that only mounts on a power harrow), or
-- for a seeder, a cultivator it fits (a harrow it may also go on). Not
-- every machine the implement happens to hitch to: a trailed sprayer fits
-- the rear hitch of most of a fleet. No tractors, no carriers (the job's
-- missing a tractor anyway).
function TCEquipmentClass.isCarrierFor(carrier, implement, tractors)
    if #tractors == 0 or TCEquipmentClass.isSelfPropelled(implement) or
        not TCEquipmentClass.canCarry(carrier, implement) then
        return false
    end
    if implement.spec_sowingMachine ~= nil and carrier.spec_cultivator ~= nil then
        return true
    end
    for _, tractor in ipairs(tractors) do
        if hitchesTo(tractor, implement) ~= false then
            return false
        end
    end
    return true
end

-- What part a vehicle can play in a job, or nil if none:
-- "harvester" | "header" | "implement" | "seedTank" | "tractor". jobDef is
-- a TheContractorJobGeneration.JOB_TYPES entry.
function TCEquipmentClass.getJobRole(vehicle, jobDef, fruitTypeIndex, standingCrop)
    if TCEquipmentClass.usesHarvester(jobDef) then
        if TCEquipmentClass.canHarvestFruit(vehicle, fruitTypeIndex, jobDef) then
            return "harvester"
        end
        if TCEquipmentClass.canCutFruit(vehicle, fruitTypeIndex, jobDef) then
            return "header"
        end
    elseif TCEquipmentClass.isJobImplement(vehicle, jobDef, fruitTypeIndex, standingCrop) then
        return "implement"
    elseif jobDef.implementSpec == "spec_sowingMachine" and TCEquipmentClass.isSeedTank(vehicle) then
        return "seedTank"
    end

    if TCEquipmentClass.isTractor(vehicle) then
        return "tractor"
    end
    return nil
end

-- Which required pieces are missing from `vehicles` for a job of this
-- type/crop (and standingCrop, see isJobImplement). Returns a list of
-- requirement keys, in display order — empty
-- means the set covers the job:
--   "cutter"    harvest: nothing that can cut this crop
--   "harvester" harvest: nothing that can harvest this crop (canHarvestFruit)
--   "cutterMismatch" harvest: headers and harvesters both there, but no
--               header fits any of the harvesters (isCutterCompatible)
--   "implement" non-harvest: no plow/cultivator/seeder/... (isJobImplement)
--   "tractor"   something needs pulling and there's no tractor - a job
--               needs one unless its harvester/implement is self-propelled
--               (a power unit it hitches to counts: isPowerUnit)
--   "seedTank"  sow: the seeders have no hopper of their own (needsSeedTank)
--               and there's no seed tank to feed them
--   "seedTankHitch" sow: seed tanks there, but none hitches to any of the
--               tractors (a front hopper needs front linkage)
--   "tool"      every implement there works only through a tool hitched
--               to it (needsTool: a slurry tanker with no dribble bar)
--   "carrier"   no implement there hitches to any of the tractors, nor to
--               anything there that does (canCarry: a seeder that only
--               mounts on a power harrow, with no harrow)
-- See getMissingEquipmentText for the player-facing wording. A job type
-- that needs nothing (067's noEquipment) is never missing anything.
function TCEquipmentClass.getMissingEquipment(vehicles, jobDef, fruitTypeIndex, standingCrop)
    if jobDef.noEquipment then
        return {}
    end

    local hasCutter, hasHarvester, hasSelfPropelledHarvester, hasImplement, hasTractor = false, false, false, false,
        false
    local usesHarvester = TCEquipmentClass.usesHarvester(jobDef)
    local hasSelfPropelledImplement = false
    local hasWorkingImplement = false
    local hasSeederWithHopper, hasSeederNeedingTank = false, false
    local seedTanks, tractors = {}, {}
    local hasPairing = false
    local harvesters, cutters = {}, {}
    local implements = {}

    for _, vehicle in ipairs(vehicles) do
        if usesHarvester then
            if TCEquipmentClass.canCutFruit(vehicle, fruitTypeIndex, jobDef) then
                hasCutter = true
            end
            if TCEquipmentClass.isStandaloneCutter(vehicle, fruitTypeIndex, jobDef) then
                table.insert(cutters, vehicle)
            end
            if TCEquipmentClass.canHarvestFruit(vehicle, fruitTypeIndex, jobDef) then
                hasHarvester = true
                table.insert(harvesters, vehicle)
                -- Its own cutter already takes the crop.
                if vehicle.spec_cutter ~= nil then
                    hasPairing = true
                end
                if TCEquipmentClass.isSelfPropelled(vehicle) then
                    hasSelfPropelledHarvester = true
                end
            end
        elseif TCEquipmentClass.isJobImplement(vehicle, jobDef, fruitTypeIndex, standingCrop) then
            hasImplement = true
            table.insert(implements, vehicle)
            if not TCEquipmentClass.needsTool(vehicle) then
                hasWorkingImplement = true
            end
            if TCEquipmentClass.isSelfPropelled(vehicle) then
                hasSelfPropelledImplement = true
            end
            -- Only on a sow job: a cultivator that can also sow (Horsch's
            -- Finer SL with its seeding option) needs no seed to cultivate.
            if jobDef.implementSpec == "spec_sowingMachine" then
                if TCEquipmentClass.needsSeedTank(vehicle) then
                    hasSeederNeedingTank = true
                else
                    hasSeederWithHopper = true
                end
            end
        elseif jobDef.implementSpec == "spec_sowingMachine" and TCEquipmentClass.isSeedTank(vehicle) then
            table.insert(seedTanks, vehicle)
        end

        if TCEquipmentClass.isTractor(vehicle) then
            hasTractor = true
            table.insert(tractors, vehicle)
        end
    end

    -- A power unit is the tractor when what needs pulling hitches to it.
    local pulled = usesHarvester and harvesters or implements
    for _, vehicle in ipairs(vehicles) do
        if TCEquipmentClass.isPowerUnit(vehicle) and TCEquipmentClass.canPullAny(vehicle, pulled) then
            hasTractor = true
            table.insert(tractors, vehicle)
        end
    end

    if not hasPairing then
        for _, harvester in ipairs(harvesters) do
            for _, cutter in ipairs(cutters) do
                if TCEquipmentClass.isCutterCompatible(harvester, cutter) then
                    hasPairing = true
                    break
                end
            end
            if hasPairing then
                break
            end
        end
    end

    local missing = {}
    if usesHarvester then
        if not hasCutter then
            table.insert(missing, "cutter")
        end
        if not hasHarvester then
            table.insert(missing, "harvester")
        elseif hasCutter and not hasPairing then
            table.insert(missing, "cutterMismatch")
        elseif not hasSelfPropelledHarvester and not hasTractor then
            table.insert(missing, "tractor")
        end
    else
        if not hasImplement then
            table.insert(missing, "implement")
        elseif not hasWorkingImplement then
            table.insert(missing, "tool")
        end
        if not hasSelfPropelledImplement and not hasTractor then
            table.insert(missing, "tractor")
        end
        if hasImplement and not hasSelfPropelledImplement and #tractors > 0 then
            local fits = false
            for _, implement in ipairs(implements) do
                if fitsRig(implement, vehicles, tractors) then
                    fits = true
                    break
                end
            end
            if not fits then
                table.insert(missing, "carrier")
            end
        end
        if hasSeederNeedingTank and not hasSeederWithHopper then
            if #seedTanks == 0 then
                table.insert(missing, "seedTank")
            elseif #tractors > 0 then
                local canHitchTank = false
                for _, tank in ipairs(seedTanks) do
                    for _, tractor in ipairs(tractors) do
                        if TCEquipmentClass.canHitch(tractor, tank) then
                            canHitchTank = true
                        end
                    end
                end
                if not canHitchTank then
                    table.insert(missing, "seedTankHitch")
                end
            end
        end
    end
    return missing
end

-- Operation skills (044) ------------------------------------------------
--
-- What kind of work a single vehicle does, as a worker operation skill
-- (TheContractorWorker.SKILLS), from its specializations - or nil for
-- something that does no work of its own (a plain tractor). Used where
-- there's no job to say (AutoDrive/Courseplay driving, 037 - see
-- getOperationSkillForVehicles). A sowing machine is planting when the
-- seed it's set to is a planted crop
-- (TheContractorJobGeneration.isPlantingFruitType), seeding otherwise.
TCEquipmentClass.OPERATION_SKILL_SPECS = {
    { spec = "spec_combine", skill = "harvesting" },
    { spec = "spec_cutter", skill = "harvesting" },
    { spec = "spec_baler", skill = "baling" },
    { spec = "spec_baleWrapper", skill = "baling" },
    { spec = "spec_mower", skill = "grassland" },
    { spec = "spec_tedder", skill = "grassland" },
    { spec = "spec_windrower", skill = "grassland" },
    { spec = "spec_plow", skill = "tillage" },
    { spec = "spec_cultivator", skill = "tillage" },
    { spec = "spec_stonePicker", skill = "tillage" },
    { spec = "spec_sowingMachine", skill = "seeding" },
    { spec = "spec_sprayer", skill = "cropCare" },
    { spec = "spec_weeder", skill = "cropCare" },
    -- 209: after the drill and cultivator, so one carrying a roller is
    -- still their work.
    { spec = "spec_roller", skill = "tillage" },
    { spec = "spec_mulcher", skill = "tillage" },
    { spec = "spec_trailer", skill = "haulage" },
}

function TCEquipmentClass.getOperationSkill(vehicle)
    for _, entry in ipairs(TCEquipmentClass.OPERATION_SKILL_SPECS) do
        if vehicle[entry.spec] ~= nil then
            if entry.spec == "spec_sowingMachine" then
                local spec = vehicle.spec_sowingMachine
                local seeds = spec.seeds
                if seeds ~= nil and spec.currentSeed ~= nil and
                    TheContractorJobGeneration.isPlantingFruitType(seeds[spec.currentSeed]) then
                    return "planting"
                end
            end
            return entry.skill
        end
    end
    return nil
end

-- The skill for a whole rig (a tractor and what's hitched to it): the
-- first vehicle doing real work wins over a trailer, so a seeder with a
-- trailer behind it is still seeding. nil if nothing in it does any work.
function TCEquipmentClass.getOperationSkillForVehicles(vehicles)
    local haulage = nil
    for _, vehicle in pairs(vehicles) do
        local skill = TCEquipmentClass.getOperationSkill(vehicle)
        if skill == "haulage" then
            haulage = skill
        elseif skill ~= nil then
            return skill
        end
    end
    return haulage
end

-- Haulage (035): a trailer the crop can go in - a tipping trailer
-- (spec_trailer) with a fill unit that takes the crop's fill type.
function TCEquipmentClass.isTrailerFor(vehicle, fillTypeIndex)
    if vehicle.spec_trailer == nil or vehicle.getFillUnits == nil or fillTypeIndex == nil then
        return false
    end
    for fillUnitIndex in ipairs(vehicle:getFillUnits()) do
        if vehicle:getFillUnitSupportsFillType(fillUnitIndex, fillTypeIndex) then
            return true
        end
    end
    return false
end

-- A truck with its own bed the crop can go in (the base game's
-- International CV, the Lizard Dragon): a trailer with an engine of its
-- own, so it's a whole haulage rig by itself, no tractor to pull it.
function TCEquipmentClass.isHaulTruckFor(vehicle, fillTypeIndex)
    return TCEquipmentClass.isSelfPropelled(vehicle) and TCEquipmentClass.isTrailerFor(vehicle, fillTypeIndex)
end

-- A trailer the crop can go in that a tractor has to pull (not a truck).
function TCEquipmentClass.isTowedTrailerFor(vehicle, fillTypeIndex)
    return not TCEquipmentClass.isSelfPropelled(vehicle) and TCEquipmentClass.isTrailerFor(vehicle, fillTypeIndex)
end

-- Which pieces of a two-worker haulage rig are missing from `vehicles`:
--   "haulTractor"  no tractor
--   "trailer"      no trailer that takes this crop
--   "trailerHitch" both there, but no trailer hitches to any of the tractors
-- A truck that takes the crop (isHaulTruckFor) is the whole rig: nothing's
-- missing.
function TCEquipmentClass.getMissingHaulageEquipment(vehicles, fillTypeIndex)
    local tractors, trailers = {}, {}
    for _, vehicle in ipairs(vehicles) do
        if TCEquipmentClass.isHaulTruckFor(vehicle, fillTypeIndex) then
            return {}
        elseif TCEquipmentClass.isTractor(vehicle) then
            table.insert(tractors, vehicle)
        elseif TCEquipmentClass.isTowedTrailerFor(vehicle, fillTypeIndex) then
            table.insert(trailers, vehicle)
        end
    end

    local missing = {}
    if #tractors == 0 then
        table.insert(missing, "haulTractor")
    end
    if #trailers == 0 then
        table.insert(missing, "trailer")
    end
    if #missing == 0 then
        for _, tractor in ipairs(tractors) do
            for _, trailer in ipairs(trailers) do
                if TCEquipmentClass.canHitch(tractor, trailer) then
                    return missing
                end
            end
        end
        table.insert(missing, "trailerHitch")
    end
    return missing
end

-- Player-facing name of the implement a job needs: the text at `prefix`
-- (tc_equipment_need_implement_/tc_equipment_missing_implement_) plus the
-- job's type label (TheContractorJob:getTypeLabel). A seeder's or planter's
-- names the crop, since only one that takes it will do (canSowFruit).
function TCEquipmentClass.getImplementText(prefix, typeLabel, cropTitle)
    local text = g_i18n:getText(prefix .. typeLabel)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[typeLabel]
    if typeLabel == TheContractorJobGeneration.PLANT_TYPE_LABEL or
        (jobDef ~= nil and jobDef.implementSpec == "spec_sowingMachine") then
        text = string.format(text, cropTitle or g_i18n:getText("tc_equipment_anyCrop"))
    end
    return text
end

-- The text key for a harvester or header a job needs, at `prefix`
-- (tc_equipment_need_/tc_equipment_missing_): a forageHarvest job's (275) say
-- they're the chopping kind.
function TCEquipmentClass.getHarvestKitTextKey(prefix, key, jobDef)
    if jobDef ~= nil and jobDef.forageHarvest then
        if key == "cutter" then
            return prefix .. "forageCutter"
        elseif key == "harvester" then
            return prefix .. "forageHarvester"
        end
    end
    return prefix .. key
end

-- Player-facing, comma-joined list for getMissingEquipment's result, e.g.
-- "a header or harvester that can harvest Spinach, a tractor". typeLabel
-- is the job's getTypeLabel().
function TCEquipmentClass.getMissingEquipmentText(missing, typeLabel, cropTitle)
    local parts = {}
    local jobDef = TheContractorJobGeneration.JOB_TYPES[typeLabel]
    for _, key in ipairs(missing) do
        local textKey = TCEquipmentClass.getHarvestKitTextKey("tc_equipment_missing_", key, jobDef)
        if key == "cutter" or key == "cutterMismatch" or key == "trailer" then
            table.insert(parts, string.format(g_i18n:getText(textKey),
                cropTitle or g_i18n:getText("tc_equipment_anyCrop")))
        elseif key == "implement" then
            table.insert(parts, TCEquipmentClass.getImplementText("tc_equipment_missing_implement_", typeLabel,
                cropTitle))
        else
            table.insert(parts, g_i18n:getText(textKey))
        end
    end
    return table.concat(parts, ", ")
end
