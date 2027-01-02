-- Job generation engine (011): the hourly-tick system that actually
-- creates new Job offers (008), matched to the player's owned equipment
-- (009's TCEquipmentClass) and, where relevant, a predicted future-ready
-- crop (010's TCCropPrediction). Reputation-driven, with 012's advertising
-- state layered in as an additive chance bonus. 026 set the numbers: see
-- getHourlyChance (frequency), pickField (job size) and estimatePrice (pay).
-- Advertising only ever adds frequency - job size and pay follow
-- reputation alone, so a new company buying ads gets more small, low-paid
-- work, not bigger jobs.
--
-- No state of its own to persist — every job it creates goes straight
-- through TheContractorJobs:createJob, which already owns the
-- server-authoritative apply+broadcast (005). So unlike Reputation/Jobs/
-- Staff/Company this isn't added to TCInitialClientStateEvent; there's
-- nothing here a joining client would need replayed to it.

TheContractorJobGeneration = {}
TheContractorJobGeneration_mt = Class(TheContractorJobGeneration)

-- One entry per generatable job type, one per vanilla field mission type
-- (032, Reference/FS25_Lua/missions/field/):
--   implementSpec    the vehicle specialization an implement must carry to
--                    do the work (harvest has none - its crop-specific
--                    header/harvester matching lives in TCEquipmentClass.
--                    getMissingEquipment). weederType/supplyFillTypeNames
--                    narrow it further (TCEquipmentClass.isJobImplement).
--                    modSupplyFillTypeNames are more products, ones only
--                    other mods add: they do the job just the same, but the
--                    Supplies tab and the Inbox only name them when the farm
--                    has some (TCJobSupplies.getProductFillTypes).
--                    excludedSpecs rules out an implement that carries the
--                    spec but does other work: a plow with a packer has
--                    spec_cultivator (vanilla's PlowPacker needs it), but
--                    it plows, so it's no use on a cultivate job.
--                    Whether a tractor is needed too is worked out from the
--                    equipment itself: only when nothing chosen is
--                    self-propelled.
--   vanillaMission   the vanilla mission class whose static
--                    isAvailableForField(field, nil) decides which fields
--                    qualify (getCandidateFields) - vanilla's own rules, not
--                    re-derived. Harvest keeps its own predicate instead,
--                    since it also offers future-dated work (010).
--   cropDependent    harvest only: the header/harvester matching, 010's
--                    ready-date prediction, 035's haulage and auto-empty.
--   recordsCrop      the field's crop is recorded on the job at generation
--                    (fruitTypeName) - "Mow (Grass)", "Bale (Barley)".
--   recordsPlannedCrop  sow: the crop to sow (the field's planned crop) is
--                    recorded instead - "Sow (Wheat)". Clients only ever
--                    learn it from the job, since vanilla keeps the plan on
--                    the server.
--   startState       which field state the job starts from, recorded at
--                    generation (job.startState) and put back at allocation
--                    (TCFieldPreparation) - fertilize's spray level and
--                    herbicide's weed state set the target, weed/hoe just
--                    need the weeds back if an NPC dealt with them since.
--   seasonRule       vanilla's own seasonal cut-off (isAvailableForField's
--                    environment block), applied to future days too
--                    (isDoableOnDay): "noWinter", or "noWinterOrEarlySpring".
--                    277: "notFrozen" and "notFrozenAfterEarlyWinter" are
--                    ours (vanilla's tillage has no season): out for all of
--                    winter, or all but its first month, but only in a
--                    winter that freezes (isFrozenOut). The farm's own
--                    fields never ask (ownFieldAlways).
--   grassWork        181: work on grass, which on a map with its own grasses
--                    (alfalfa, clover: isGrass) is more than vanilla's
--                    grass, so the job type has its own availability on
--                    one (isGrassWorkAvailable): "standing" (mow, tedder:
--                    grass only, at a harvestable state, as MowMission
--                    asks) or "cut" (bale: harvest-ready, as BaleMission
--                    asks; a straw crop still goes by BaleMission).
--   needsGrowingCrop 179: only a crop that's still growing (vanilla's
--                    getIsGrowing). Vanilla's herbicide spraying
--                    (FSDensityMapUtil.updateHerbicideArea) never touches
--                    the weeds in a ripe or withered crop, but its
--                    HerbicideMission.isAvailableForField lets a withered
--                    one through, so such a job could never be done. At
--                    allocation a crop that's moved on since the offer goes
--                    back to its last growing state (TCFieldPreparation).
--   requiresWeeds    only when the save has weeds switched on (vanilla's
--                    weed missions' canRun). requiresStones likewise for
--                    stones.
--   requiresLime     149: spreading lime, which vanilla has no contract for,
--                    so no vanillaMission: only on a save that needs lime
--                    (getLimeRequired), and the field by our own rule
--                    (needsLime).
--   requiresRolling  209: rolling a crop just sown, which vanilla has no
--                    contract for: only where the platform uses rolling
--                    (Platform.gameplay.useRolling), the field by needsRolling.
--   requiresStubbleShred  209: mulching stubble or a catch crop, likewise:
--                    only where the platform keeps a stubble-shred level
--                    (useStubbleShred) and a mulcher works on the map
--                    (getCanMulcherWork), the field by needsMulching.
--   withinMonth      209: due by the end of the month it's offered in, never
--                    later (isDoableOnDay): the month's growth would take
--                    the field past the work (a roller only works a crop
--                    not yet up).
--   offerWithinMonth  a customer's job is due by the end of the month it's
--                    offered in (getDeadlineDay), as every vanilla contract
--                    is (AbstractMission:setDefaultEndDate): the month's
--                    growth can ripen the crop, and fertiliser does nothing
--                    on a ripe one (FSDensityMapUtil.updateFertilizerArea),
--                    so the job sat at 0% (GitHub issue 32). Unlike
--                    withinMonth, the farm's own field can still be booked
--                    for a later month.
--   endsIfFieldMovesOn  209: once the month's growth is done, a job of this
--                    type that isn't allocated yet (so its field grew) ends
--                    if the field's no longer one it's offered for
--                    (isStillDue, Jobs:endJobsMovedOn): an offer withdrawn,
--                    a job taken on called off, nobody at fault. Its field
--                    is never put back to suit it.
--   spreads         184: a spreader throws its product in a cone, so the AI
--                    leaves gaps it never fills: a hired worker's job is done
--                    at a lower share once its AI has driven the whole course
--                    (TheContractorJobs.getDoneThreshold).
--   serverMeasured   progress is measured against something only the server
--                    knows (spawned windrow, the field's weeds at the start,
--                    spawned bales) - see TCJobProgress.
--   playerOnly       no hired worker can do it: the AI Helper can't drive a
--                    standalone bale wrapper, or a bale loader.
--   playerRowsPlayerOnly  280: nor can one on a player farm's field, whose
--                    rows aren't ours: a baler's AI has to be told how far
--                    apart they are (TCBalerAI), and only the player knows.
--   deliversBales    067: the job's crop can have to go to a selling point
--                    as bales (straw only, see getStrawFillType) - a bale
--                    job rolls it like harvest's haulage, and with it
--                    becomes player-only (isPlayerOnly).
--   deliveryOnly     067: the job is the delivery and nothing else - always
--                    includesHaulage, no field work to measure (progress is
--                    what's been delivered) and nothing to equip
--                    (noEquipment: we can't tell how the player will move
--                    the bales). Priced per bale and by distance
--                    (getStrawDeliveryReward), not per hectare.
--   skill            the worker operation skill the work uses (044, see
--                    TheContractorWorker.SKILLS). Sow says "seeding", but
--                    is split by crop - see getOperationSkill.
--   certification    a certificate the hired worker doing it must hold (054,
--                    TheContractorTraining.CERTIFICATIONS) - herbicide needs
--                    "spraying" (PA1/PA2). The player is assumed certified.
--   rewardPerHa      the pricing anchor, vanilla's own per-mission-type
--                    loadMapData default (plow 2800, cultivate 2300, sow
--                    2000, harvest 2500, mow 2500, tedder 1500, bale 2200,
--                    fertilize 1500, herbicide 1500, weed 2000, hoe 1500,
--                    stone pick 2200), so a job here reads as "the same job
--                    vanilla contracts would pay for". Bale wrap is paid per
--                    bale in vanilla (rewardPerBale 300), turned into a
--                    per-hectare figure by getRewardPerHa. estimatePrice
--                    layers reputation and skill on top (026).
--   rewardPerItem    075: paid per piece rather than per hectare (fly-tipping,
--                    see estimatePrice's itemCount), with reputationPerItem
--                    in place of reputationPerHa.
--   declineReputation  148: reputation lost when the offer's turned down,
--                    lapses or is walked away from (Jobs:onJobDeclined), on
--                    top of the customer's relationship knock: a job the
--                    council's counting on.
--   spill            106: a tipped trailer's spilt crop to clear off the road
--                    and deliver (TheContractorCropSpill), on the harvest
--                    job's field. Also deliveryOnly, and:
--   noReward         106: no reputation for doing it (or pay: its price is 0)
--   noJobEvents      106: no job events (074) roll on it as it completes
--   noConsequences   141: a reminder, nothing more. Done or missed, it
--                    changes no reputation (024) or relationship (113), gets
--                    no quality score (080), invoice or logbook entry, and
--                    a miss ends it quietly (TheContractorJobs:
--                    endWithoutConsequences), not with a missed notification
--   noAllocation     141: never allocated: there's nobody or nothing to
--                    put on it (the farm's players just turn up)
--   worksWindrow     203: on the farm's own field the job works a windrow
--                    that's already lying there (nothing's laid out for it):
--                    "fresh" (tedder: cut grass) or "dry" (bale: hay or
--                    straw, or fresh grass baled as silage). TCOwnFieldJobs
--                    offers it only with one on the field.
--   ownFieldRule     on the farm's own field (TCOwnFieldJobs) the job's
--                    offered by what the work would do there now, not by
--                    vanilla's contract rules: "lime" (the lime level below
--                    its top and lime would land), "roll" or "mulch"
--   ownFieldAlways   on the farm's own field the job's always offered, any
--                    month, whatever's there. Progress is read as usual, so
--                    it starts from what's done already.
--   doneGroundTypes  the FieldGroundType names a tillage job's progress
--                    counts as done
--   ownFieldSubsoil  286: on a player farm's field (its own, or a posted
--                    job's) a subsoiler does the job too, and the field's
--                    plough level is what's measured
--                    (TCFieldPreparation.canSubsoil)
--   noOwnField       203: never made for the farm's own field
--                    (TCOwnFieldJobs): bale wrap is the player's alone, so a
--                    job of it on their own bales is no help
--   workAreaTypes    076: the WorkAreaType names the job's field can be
--                    worked with (TCFieldAccess), copied from the vanilla
--                    mission's own workAreaTypes, so a cultivate job lets
--                    you cultivate the field and nothing else (harvest's
--                    TEDDER is the one vanilla adds for onions). Names, not
--                    the WorkAreaType values, since those are looked up
--                    when the map loads. None at all for a job with no
--                    ground work (bale wrap, deliveries, fly-tipping).
--   favour           116: a workshop job on a farmer's own machine, a part
--                    to fit as a favour (TheContractorFarmerFavours):
--                    accepted as it stands, never quoted for, the farmer
--                    its customer.
--   fixedPrice       214: accepted or declined as it stands, never quoted
--                    for (TheContractorQuotes.isQuotedJob): council work, a
--                    favour, a yard job, a refuel, an inspection's fee, a
--                    spill of the farm's own.
--   yardDelivery     a job in a farmer's yard, the farmer its customer: 124's
--                    bales taken there and put down in a marked area
--                    (job.yardDelivery, TheContractorYardBales), or 126's
--                    load of theirs sold from it (job.yardHaul,
--                    TheContractorYardHaul), or 237's pallets of theirs
--                    (job.yardPallets, TheContractorYardPallets), or
--                    254's animals (job.yardAnimals,
--                    TheContractorYardAnimals), or 271's new machine
--                    brought there (job.transport,
--                    TheContractorTransport). Its
--                    missed notification is
--                    its own (tc_<type>_missedNotification).
--   fillsBunker      230: the work ends in a farmer's bunker, the field's
--                    crop mown and put in it, compacted and blanketed
--                    (job.silage, TheContractorSilage): only offered where
--                    the field's farmer has an empty bunker in their yard
--                    that holds the crop (getFieldRejection's "noBunker"),
--                    and done only once that bunker's blanketed.
--   forageHarvest    275: a crop chopped green by a forage harvester with a
--                    header that cuts its forage stage, and nothing else
--                    (TCEquipmentClass.canCutFruit, canHarvestFruit). Offered
--                    by the crop's live growth state alone (isForageReady),
--                    so no season: the map's own growth data says when.
--   offerWeight      how much likelier the type is to be picked for an
--                    offer than one without (default 1), in both of
--                    pickJobType's shares. Harvest's is 2: it's one type
--                    among a dozen with work in autumn, yet the work players
--                    most want.
-- A type left out of JOB_TYPE_KEYS (flyTipping, flyTippingRoadside, spillRecovery,
-- attendAuction, lotInspection, roadsideVerge, ...) is never
-- generated, shown by the availability snapshot or created by tcJob: only
-- its random event makes one (075 with createJobOnField, 106 with
-- createJob).
-- reputationPerHa is the completion reputation reward per hectare for a
-- 100% job (see TheContractorJobs:calculateReputationReward, 080): plow anchored at ~10 for a
-- 1.07 ha (2.65 acre) field, the rest scaled from it by the same ratios as
-- rewardPerHa (REPUTATION_PER_REWARD), since those already reflect how
-- slow/laborious each job is.
-- FS25_SoilFertilizer's products, by the job they do (JOB_TYPES'
-- modSupplyFillTypeNames). That mod sprays its fertilisers as vanilla's
-- fertilizer and its liquid lime as lime, so they finish our jobs the same
-- way. Its crop protection (insecticide, fungicide and their mixes) does
-- nothing to weeds, and gypsum is no fertiliser, so they're left out. Names
-- the game doesn't know (the mod not loaded) are skipped.
TheContractorJobGeneration.SOIL_FERTILIZER_PRODUCTS = {
    fertilize = { "UAN32", "UAN28", "ANHYDROUS", "STARTER", "LIQUID_UREA", "LIQUID_AMS", "LIQUID_MAP", "LIQUID_DAP",
        "LIQUID_POTASH", "UREA", "AN", "AMS", "MAP", "DAP", "POTASH", "POLIFOSKA", "COMPOST", "BIOSOLIDS",
        "CHICKEN_MANURE", "PELLETIZED_MANURE" },
    lime = { "LIQUIDLIME" },
}

TheContractorJobGeneration.JOB_TYPES = {
    harvest = { cropDependent = true, recordsCrop = true, rewardPerHa = 2500, reputationPerHa = 8.5,
        skill = "harvesting", offerWeight = 2,
        workAreaTypes = { "CUTTER", "COMBINECHOPPER", "COMBINESWATH", "FRUITPREPARER", "TEDDER" } },
    cultivate = { implementSpec = "spec_cultivator", excludedSpecs = { "spec_plow" }, vanillaMission = CultivateMission,
        seasonRule = "notFrozen", rewardPerHa = 2300, reputationPerHa = 7.8, skill = "tillage", ownFieldAlways = true,
        doneGroundTypes = { "STUBBLE_TILLAGE", "CULTIVATED", "SEEDBED" },
        workAreaTypes = { "CULTIVATOR" } },
    sow = { implementSpec = "spec_sowingMachine", vanillaMission = SowMission, recordsPlannedCrop = true,
        rewardPerHa = 2000,
        reputationPerHa = 6.8, skill = "seeding",
        workAreaTypes = { "SOWINGMACHINE", "RIDGEMARKER" } },
    plow = { implementSpec = "spec_plow", vanillaMission = PlowMission, rewardPerHa = 2800, reputationPerHa = 9.5,
        seasonRule = "notFrozenAfterEarlyWinter", skill = "tillage", ownFieldAlways = true,
        doneGroundTypes = { "PLOWED" }, ownFieldSubsoil = true,
        workAreaTypes = { "PLOW" } },
    mow = { implementSpec = "spec_mower", vanillaMission = MowMission, recordsCrop = true, grassWork = "standing",
        seasonRule = "noWinterOrEarlySpring", rewardPerHa = 2500, reputationPerHa = 8.5, skill = "grassland",
        workAreaTypes = { "MOWER" } },
    tedder = { implementSpec = "spec_tedder", vanillaMission = TedderMission, recordsCrop = true,
        grassWork = "standing", worksWindrow = "fresh", seasonRule = "noWinterOrEarlySpring",
        serverMeasured = true, rewardPerHa = 1500, reputationPerHa = 5.1, skill = "grassland",
        workAreaTypes = { "TEDDER" } },
    bale = { implementSpec = "spec_baler", vanillaMission = BaleMission, recordsCrop = true, grassWork = "cut",
        worksWindrow = "dry", seasonRule = "noWinter",
        serverMeasured = true, deliversBales = true, playerRowsPlayerOnly = true, rewardPerHa = 2200,
        reputationPerHa = 7.5, skill = "baling", workAreaTypes = { "BALER" } },
    baleWrap = { implementSpec = "spec_baleWrapper", vanillaMission = BaleWrapMission, seasonRule = "noWinter",
        serverMeasured = true, playerOnly = true, noOwnField = true, rewardPerBale = 300, skill = "baling" },
    strawDelivery = { vanillaMission = BaleMission, recordsCrop = true, seasonRule = "noWinter", serverMeasured = true,
        playerOnly = true, noEquipment = true, deliversBales = true, deliveryOnly = true, reputationPerHa = 5.1,
        skill = "haulage" },
    fertilize = { implementSpec = "spec_sprayer", vanillaMission = FertilizeMission, startState = "sprayLevel",
        supplyFillTypeNames = { "FERTILIZER", "LIQUIDFERTILIZER", "MANURE", "LIQUIDMANURE", "DIGESTATE" },
        modSupplyFillTypeNames = TheContractorJobGeneration.SOIL_FERTILIZER_PRODUCTS.fertilize, seasonRule = "noWinter",
        spreads = true, rewardPerHa = 1500, reputationPerHa = 5.1, skill = "cropCare", ownFieldAlways = true,
        offerWithinMonth = true,
        workAreaTypes = { "SPRAYER" } },
    herbicide = { implementSpec = "spec_sprayer", vanillaMission = HerbicideMission, startState = "weedState",
        supplyFillTypeNames = { "HERBICIDE" }, seasonRule = "noWinter", requiresWeeds = true, needsGrowingCrop = true,
        rewardPerHa = 1500,
        reputationPerHa = 5.1, skill = "cropCare", certification = "spraying",
        workAreaTypes = { "SPRAYER" } },
    weed = { implementSpec = "spec_weeder", weederType = "weed", vanillaMission = WeedMission,
        startState = "weedState", seasonRule = "noWinter", requiresWeeds = true, serverMeasured = true,
        rewardPerHa = 2000, reputationPerHa = 6.8, skill = "cropCare",
        workAreaTypes = { "WEEDER" } },
    hoe = { implementSpec = "spec_weeder", weederType = "hoe", vanillaMission = HoeMission, startState = "weedState",
        seasonRule = "noWinter", requiresWeeds = true, serverMeasured = true, rewardPerHa = 1500,
        reputationPerHa = 5.1, skill = "cropCare",
        workAreaTypes = { "WEEDER" } },
    stonePick = { implementSpec = "spec_stonePicker", vanillaMission = StonePickMission, seasonRule = "noWinter",
        requiresStones = true, rewardPerHa = 2200, reputationPerHa = 7.5, skill = "tillage",
        workAreaTypes = { "STONEPICKER" } },
    -- 149: a lime spreader is a sprayer that takes lime. Paid twice
    -- fertilize's, as lime costs far more to spread a hectare with; the
    -- work's fertilize's, so the reputation is too.
    lime = { implementSpec = "spec_sprayer", supplyFillTypeNames = { "LIME" },
        modSupplyFillTypeNames = TheContractorJobGeneration.SOIL_FERTILIZER_PRODUCTS.lime, requiresLime = true,
        spreads = true, seasonRule = "noWinter", rewardPerHa = 3000, reputationPerHa = 5.1, skill = "cropCare",
        ownFieldRule = "lime", workAreaTypes = { "SPRAYER" } },
    -- 209: a soil roller over a crop just sown, before it's up (the only
    -- rolling vanilla's harvest counts). A drill or cultivator that carries
    -- a roller does other work, so it isn't one. Quick work with a wide
    -- machine, so paid well under cultivate.
    roll = { implementSpec = "spec_roller", excludedSpecs = { "spec_sowingMachine", "spec_cultivator", "spec_plow" },
        recordsCrop = true, requiresRolling = true, withinMonth = true, endsIfFieldMovesOn = true,
        seasonRule = "noWinter", rewardPerHa = 1200,
        reputationPerHa = 4.1, skill = "tillage", ownFieldRule = "roll", workAreaTypes = { "ROLLER" } },
    -- 209: a mulcher over harvested stubble, or a catch crop, about
    -- cultivate's work. A catch crop grows on with the months, so it can
    -- move past the work too.
    mulch = { implementSpec = "spec_mulcher", recordsCrop = true, requiresStubbleShred = true,
        endsIfFieldMovesOn = true, seasonRule = "noWinter", rewardPerHa = 2000, reputationPerHa = 6.8,
        skill = "tillage", ownFieldRule = "mulch", workAreaTypes = { "MULCHER" } },
    -- 075: clearing a fly-tipped pile by hand. A piece pays what a bale
    -- wrap's bale does, and earns about the reputation that pay would on
    -- a plow job (REPUTATION_PER_REWARD).
    flyTipping = { serverMeasured = true, playerOnly = true, noEquipment = true, rewardPerItem = 300,
        reputationPerItem = 1 },
    -- 148: the same on a road's verge, for the council (the local
    -- official, as an offField job). Its field only names where it is.
    flyTippingRoadside = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        rewardPerItem = 300, reputationPerItem = 1, declineReputation = 3, fixedPrice = true,
        locationKey = "tc_flyTipping_roadsideLocation" },
    -- 106: a tipped trailer's load off the road and to the customer's
    -- selling point, by the end of tomorrow, for nothing.
    spillRecovery = { serverMeasured = true, playerOnly = true, noEquipment = true, deliveryOnly = true,
        spill = true, noReward = true, noJobEvents = true, skill = "haulage", fixedPrice = true },
    -- 107: trees down across roads after bad weather, for the council
    -- (TheContractorFallenTree). Its field is only the one nearest the
    -- first tree, to say where they are (offField: nothing's done to it,
    -- the markers are on the trees). Taken on means allocated to the farm's
    -- players at once (allocateOnAccept), since it's due the same day. A
    -- fixed reward and price (the event's own), done once every road is
    -- clear.
    fallenTree = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, noJobEvents = true, reputationReward = 10, locationKey = "tc_fallenTree_location",
        equipmentNeed = "chainsaw", fixedPrice = true },
    -- 230: grass mown, into a farmer's bunker, compacted and blanketed
    -- (TheContractorSilage). Mow's set-up and season, but player only (the
    -- player can hand parts to staff through Courseplay), never on the
    -- farm's own field, and paid for the mowing, carting and clamping
    -- (about twice mow's). Its field can be worked by anything that handles
    -- the grass: mower, tedder, rake, forage wagon, a forage harvester's
    -- pick-up.
    silage = { implementSpec = "spec_mower", vanillaMission = MowMission, recordsCrop = true, grassWork = "standing",
        seasonRule = "noWinterOrEarlySpring", fillsBunker = true, playerOnly = true, noOwnField = true,
        rewardPerHa = 5000, reputationPerHa = 17, skill = "grassland",
        workAreaTypes = { "MOWER", "TEDDER", "WINDROWER", "FORAGEWAGON", "CUTTER" } },
    -- 275: maize chopped at its forage stage, into a farmer's bunker as
    -- 230's grass. More to cart and compact a hectare than grass, so paid
    -- more. Not cropDependent: that's a harvest's ready dates, haulage and
    -- silos too.
    maizeSilage = { recordsCrop = true, forageHarvest = true, fillsBunker = true, playerOnly = true, noOwnField = true,
        rewardPerHa = 7000, reputationPerHa = 24, skill = "harvesting", workAreaTypes = { "CUTTER" } },
    -- 222: the council's verge cutting every May and October
    -- (TheContractorRoadsideVerges): the road's verges near its field
    -- (offField: the field only names it), mown by the player with any
    -- mower, paid per metre of road (its price set by the offer) and earning
    -- per metre (job.workTotal).
    roadsideVerge = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, noJobEvents = true, reputationPerItem = 0.01, declineReputation = 3,
        fixedPrice = true, locationKey = "tc_verge_location", workAreaTypes = { "MOWER" },
        equipmentNeed = "implement_mow" },
    -- 278: the council's road salting, when snow's forecast
    -- (TheContractorRoadSalting): 222's job with stretches of road in place
    -- of verges, done by driving them with a salt spreader on.
    roadSalting = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, noJobEvents = true, reputationPerItem = 0.0067, declineReputation = 3,
        fixedPrice = true, locationKey = "tc_salting_location", equipmentNeed = "saltSpreader" },
    -- 100: a customer's machine in a repair zone, for a repair or a
    -- service with FS25_AdvancedDamageSystem (TheContractorRepairContracts).
    -- No field (fieldId 0), crew or kit of ours: priced from ADS's quote,
    -- rewarded by severity, done when ADS says so.
    adsRepair = { workshopJob = true, playerOnly = true, noEquipment = true },
    adsMaintenance = { workshopJob = true, playerOnly = true, noEquipment = true },
    -- 101: a customer's machine broken down on a field, fixed on the spot
    -- (TheContractorFieldBreakdowns), otherwise as 100's.
    adsBreakdown = { workshopJob = true, playerOnly = true, noEquipment = true },
    -- 116: a farmer's own machine needing a new part, fitted as a favour.
    -- Paid back within the month, never late (paysPromptly, Finances).
    adsFavour = { workshopJob = true, playerOnly = true, noEquipment = true, favour = true, paysPromptly = true,
        fixedPrice = true },
    -- 124: the farm's own bales to a farmer's yard (TheContractorYardBales).
    -- Its field is only the farmer's nearest one (offField: the marker's on
    -- the drop area), it's the player's as soon as it's accepted
    -- (allocateOnAccept), and it earns per bale asked for (job.workTotal).
    yardBales = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, yardDelivery = true, reputationPerItem = 1, skill = "haulage", fixedPrice = true },
    -- 279: bales bought from a farmer, to fetch from their yard
    -- (TheContractorBaleSales), on 124's data and with 124's telehandler. The
    -- bales are the farm's already: it's there for the day's grace and the
    -- telehandler, so nothing's paid or scored, and nobody's allocated to it.
    collectBales = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true, noReward = true,
        noJobEvents = true, noConsequences = true, noAllocation = true, yardDelivery = true, fixedPrice = true },
    -- 126: a farmer's own trailer, full, from their yard to a selling point
    -- (TheContractorYardHaul): 035's haulage and nothing else (deliveryOnly),
    -- offField and allocateOnAccept as 124's, and a straw delivery's sort of
    -- reward for its one load.
    yardHaul = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, yardDelivery = true, deliveryOnly = true, reputationReward = 10, skill = "haulage",
        equipmentNeed = "trailerTractor", fixedPrice = true },
    -- 237: a farmer's pallets, from their yard to a selling point
    -- (TheContractorYardPallets): 126's shape, with the player's own flatbed.
    yardPallets = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, yardDelivery = true, deliveryOnly = true, reputationReward = 8, skill = "haulage",
        equipmentNeed = "palletFlatbed", fixedPrice = true },
    -- 254: a farmer's animals, in their own trailer, to the animal dealer and
    -- the trailer back (TheContractorYardAnimals). Not deliveryOnly: that's
    -- 035's haulage, litres to a selling station.
    yardAnimals = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, yardDelivery = true, reputationReward = 10, skill = "haulage",
        equipmentNeed = "animalTrailerTractor", fixedPrice = true },
    -- 271: a farmer's new machine, from the shop to their yard
    -- (TheContractorTransport): driven, towed or on a low loader.
    machineDelivery = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, yardDelivery = true, reputationReward = 8, skill = "haulage",
        equipmentNeed = "machineTransport", fixedPrice = true },
    -- 272: their old one, from their yard to the shop, or both.
    machineCollection = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, yardDelivery = true, reputationReward = 8, skill = "haulage",
        equipmentNeed = "machineTransport", fixedPrice = true },
    machineExchange = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, yardDelivery = true, reputationReward = 12, skill = "haulage",
        equipmentNeed = "machineTransport", fixedPrice = true },
    -- 273: a farmer's building materials, pallets from the shop to their yard
    -- (TheContractorMaterials), with the player's own flatbed.
    materialDelivery = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, yardDelivery = true, reputationReward = 10, skill = "haulage",
        equipmentNeed = "materialFlatbed", fixedPrice = true },
    -- 127: a farmer's machine run dry on their field, filled from the farm's
    -- own diesel (TheContractorEmergencyRefuel). Its field only says where
    -- the machine is (offField: the marker's on the machine), it's due the
    -- same day (allocateOnAccept), and like a favour (116) it earns a little
    -- reputation and more of the farmer's goodwill.
    emergencyRefuel = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, noJobEvents = true, reputationReward = 2, equipmentNeed = "diesel",
        fixedPrice = true },
    -- 141: go to the machinery auction (137) on its sale day
    -- (TCAuctionAttendance). Made, already accepted, for every company farm
    -- as the sale's month begins; done by turning up, and missing it costs
    -- nothing. Its field is the sale's (the due-job circle goes there) and
    -- its customer the host, for show. No ground work, so no workAreaTypes.
    -- eventKind (165): the public day out it's for (a TheContractorEventDay
    -- kind's KIND); the job's auctionId is that day's id.
    attendAuction = { playerOnly = true, noEquipment = true, noReward = true, noJobEvents = true,
        noConsequences = true, noAllocation = true, eventKind = "auction" },
    -- 165: go to the agricultural show on its day, as attendAuction does for
    -- the auction (TCAuctionAttendance, with the show's kind).
    attendShow = { playerOnly = true, noEquipment = true, noReward = true, noJobEvents = true,
        noConsequences = true, noAllocation = true, eventKind = "show" },
    -- 152: an ADS standard inspection of a tractor lot at the auction, for a
    -- farmer thinking of bidding (TCLotInspections). On the sale's field
    -- (offField: the marker's on the lot), the player's as it's accepted,
    -- done when ADS's log shows it, and due by the lot's closing time. A
    -- fixed fee and a little reputation.
    lotInspection = { serverMeasured = true, playerOnly = true, noEquipment = true, offField = true,
        allocateOnAccept = true, noJobEvents = true, reputationReward = 2, equipmentNeed = "impactWrench",
        fixedPrice = true },
}
TheContractorJobGeneration.JOB_TYPE_KEYS = { "harvest", "cultivate", "sow", "plow", "mow", "tedder", "bale",
    "baleWrap", "strawDelivery", "fertilize", "herbicide", "weed", "hoe", "stonePick", "lime", "roll", "mulch",
    "silage", "maizeSilage" }

-- 282: the offers made by events, the council and the workshop that a company
-- can turn off as it can JOB_TYPE_KEYS, in the order they're listed. The ones
-- left out are never a choice: clearing up after the farm's own accident,
-- bales it bought, a day out. A new job type goes in one list or the other,
-- or in tests/test_configureCompany.lua's with the reason.
TheContractorJobGeneration.EVENT_JOB_TYPE_KEYS = { "yardBales", "yardHaul", "yardPallets", "yardAnimals",
    "machineDelivery", "machineCollection", "machineExchange", "materialDelivery", "emergencyRefuel",
    "roadsideVerge", "roadSalting", "fallenTree", "flyTipping", "flyTippingRoadside" }
-- Only with FS25_AdvancedDamageSystem.
TheContractorJobGeneration.ADS_JOB_TYPE_KEYS = { "adsRepair", "adsMaintenance", "adsBreakdown", "adsFavour",
    "lotInspection" }

-- Reputation per unit of rewardPerHa, from plow's anchor above - for job
-- types without a fixed reputationPerHa (bale wrap, whose rewardPerHa is
-- worked out rather than fixed).
TheContractorJobGeneration.REPUTATION_PER_REWARD = 9.5 / 2800

-- Bale wrap (032): vanilla sizes its jobs in bales of this type (its round
-- option), so pricing does too - see getRewardPerHa.
TheContractorJobGeneration.BALE_WRAP_PRICING_BALE = { isRoundbale = true, width = 1.2, diameter = 1.5 }

-- Offer frequency (026), before the daysPerPeriod division in
-- getHourlyChance. Expected generation hits per period are 24x the chance:
-- BASE (standing 0) is ~2 per period, REPUTATION_MAX (standing 1) ~8.4,
-- linear on Reputation:getStanding between them. Advertising's chanceBonus
-- (already scaled down by reputation, 027) adds on top, and MAX caps the total at ~12 per period so the biggest ad
-- on the top tier can't flood the inbox. A hit only fails to become an
-- offer when no job type has an eligible field with a workable deadline
-- (see tryGenerateJob).
TheContractorJobGeneration.BASE_HOURLY_CHANCE = 0.08
TheContractorJobGeneration.REPUTATION_MAX_HOURLY_CHANCE = 0.35
TheContractorJobGeneration.MAX_HOURLY_CHANCE = 0.5

-- Fleet weighting (033): the share of generation hits that draw from the
-- work the farm owns the equipment for (see pickJobType). The rest draw
-- from every job type with work going, so there's still a reason to buy
-- kit for work the farm can't take on yet (011's Q15). Placeholder split.
TheContractorJobGeneration.FULFILLABLE_TYPE_SHARE = 0.7

-- Job size (026): a field bigger than the farm's tier's maxPreferredFieldHa
-- (Reputation.TIERS) is this much less likely to be picked than one within
-- it. Weighted rather than excluded, so a map short on small fields still
-- produces work.
TheContractorJobGeneration.OVERSIZE_FIELD_WEIGHT = 0.1

-- Relative likelihood of an offer arriving in each in-game hour (index =
-- hour 0-23): farmers mostly ring round in the morning, a steady trickle
-- through the afternoon, little in the evening, almost nothing overnight.
-- Normalised at load (HOUR_WEIGHT_SCALE) so the weights average 1 — they
-- shift *when* offers arrive, not how many arrive per day.
TheContractorJobGeneration.HOUR_WEIGHTS = {
    [0] = 0.1, 0.1, 0.1, 0.1, 0.1, 0.1, -- 00-05
    0.5, 0.5, -- 06-07
    3, 3, 3, 3, -- 08-11
    1, 1, 1, 1, 1, 1, -- 12-17
    0.5, 0.5, -- 18-19
    0.1, 0.1, 0.1, 0.1, -- 20-23
}
do
    local total = 0
    for hour = 0, 23 do
        total = total + TheContractorJobGeneration.HOUR_WEIGHTS[hour]
    end
    TheContractorJobGeneration.HOUR_WEIGHT_SCALE = 24 / total
end

-- Daily floor: the hourly rolls average under one offer a day for a new
-- company on longer months (~0.6 a day on 3-day months), and some days
-- they all miss. So if a farm has had no offer from the roll by
-- FLOOR_HOURS' first hour, one may be forced then (FLOOR_FIRST_HOUR_CHANCE,
-- so they don't all land on the hour), and is forced at its last hour if
-- there's still none. It still goes through tryGenerateJob, so a day with
-- no work to offer stays a day with no offer.
TheContractorJobGeneration.FLOOR_FIRST_HOUR = 8
TheContractorJobGeneration.FLOOR_LAST_HOUR = 9
TheContractorJobGeneration.FLOOR_FIRST_HOUR_CHANCE = 0.5

-- Deadlines (see getDeadlineDay). An offer arriving with fewer than
-- MIN_HOURS_LEFT_TODAY hours of the day left can't be due today — it's due
-- tomorrow at the earliest. On top of that earliest day comes random slack,
-- trimmed back to the last day the job is still actually doable (crop still
-- plantable/harvest-ready):
--   months under MIN_DAYS_FOR_LONG_SLACK days  up to MAX_EXTRA_DAYS
--   longer months (283)  past what counts as urgent (Quotes'
--                        getShortDeadlineDays), up to about
--                        LONG_SLACK_SHARE of the month; but RUSH_CHANCE of
--                        jobs are wanted in a hurry, so due within it
TheContractorJobGeneration.MIN_HOURS_LEFT_TODAY = 8
TheContractorJobGeneration.MAX_EXTRA_DAYS = 2
TheContractorJobGeneration.MIN_DAYS_FOR_LONG_SLACK = 3
TheContractorJobGeneration.LONG_SLACK_SHARE = 0.5
TheContractorJobGeneration.RUSH_CHANCE = 0.2

-- Pricing (026): rewardPerHa (above) scaled by the same economicDifficulty
-- curve vanilla's AbstractFieldMission:getReward uses, then by a premium
-- for the job's required skill level (SKILL_PRICE_PREMIUM per level above
-- 1 - a job that needs a better operator pays for one), then a small
-- random spread so offers don't all land on the exact same number for a
-- given field size. That's the going rate (214): reputation no longer
-- scales it, only what a customer will pay over it (TheContractorQuotes).
TheContractorJobGeneration.SKILL_PRICE_PREMIUM = 0.04
TheContractorJobGeneration.MIN_PRICE_VARIANCE = 0.9
TheContractorJobGeneration.MAX_PRICE_VARIANCE = 1.1

-- Job pay rate (048): the whole price is then scaled by the "Job pay rate"
-- setting (TheContractorSettings, 50-500%), where 100% is JOB_PAY_BASELINE
-- of the vanilla-scale price above. Vanilla mission pay is roughly 20-35x
-- real UK contractor rates, and wages are 1x UK since 047; the right level
-- is still being found in play - retune this once it is. Reputation isn't
-- scaled (reputationPerHa / REPUTATION_PER_REWARD use rewardPerHa).
TheContractorJobGeneration.JOB_PAY_BASELINE = 0.8

-- Harvest & haul (035): the share of harvest offers where the client wants
-- the crop carted to a selling point as well as the field combined - a
-- two-person job, worth more money and reputation than a plain harvest.
-- Only rolled when some selling point takes the crop at all. Reviewed in
-- 026 and kept: it needs a second worker and a tractor+trailer, and 1.5x
-- roughly pays for that second operator.
TheContractorJobGeneration.HAULAGE_CHANCE = 0.4
TheContractorJobGeneration.HAULAGE_PRICE_MULTIPLIER = 1.5
TheContractorJobGeneration.HAULAGE_REPUTATION_MULTIPLIER = 1.5

-- Straw delivery (067), the shape of vanilla TransportMission.calculateReward:
-- so much per bale, plus so much per metre (field to selling point, as the
-- crow flies) for every load of BALES_PER_LOAD - before the same
-- difficulty, reputation, skill, spread and pay-rate layers as any other
-- job (estimatePrice). Both rates are 70% of vanilla's (350 a bale, 0.5 a
-- metre), cut after the first in-game test. Bale & deliver (a straw bale
-- job with delivery) is priced like harvest & haul, by
-- HAULAGE_PRICE_MULTIPLIER.
TheContractorJobGeneration.STRAW_DELIVERY_REWARD_PER_BALE = 245
TheContractorJobGeneration.STRAW_DELIVERY_REWARD_PER_METER = 0.35
TheContractorJobGeneration.STRAW_DELIVERY_BALES_PER_LOAD = 5

-- Required operator skill (026) rises with standing: the top of the range
-- runs from MAX_REQUIRED_SKILL_LEVEL_AT_START (standing 0) to
-- MAX_REQUIRED_SKILL_LEVEL (standing 1), and the range reaches
-- REQUIRED_SKILL_SPREAD levels below that, floored at
-- MIN_REQUIRED_SKILL_LEVEL. A new company's clients ask little of its
-- operators; a prestigious one's expect the best.
TheContractorJobGeneration.MIN_REQUIRED_SKILL_LEVEL = 1
TheContractorJobGeneration.MAX_REQUIRED_SKILL_LEVEL_AT_START = 3
TheContractorJobGeneration.MAX_REQUIRED_SKILL_LEVEL = 10
TheContractorJobGeneration.REQUIRED_SKILL_SPREAD = 4

-- 282: the job types a company can turn on and off, in order.
function TheContractorJobGeneration.getChoosableTypes()
    local lists = { TheContractorJobGeneration.JOB_TYPE_KEYS, TheContractorJobGeneration.EVENT_JOB_TYPE_KEYS }
    if TCADSRepairContracts.isActive() then
        table.insert(lists, TheContractorJobGeneration.ADS_JOB_TYPE_KEYS)
    end
    local result = {}
    for _, list in ipairs(lists) do
        for _, jobType in ipairs(list) do
            table.insert(result, jobType)
        end
    end
    return result
end

-- 282: whether the farm's company wants offers of this type. For what the
-- game offers by itself: something the player asked for (a bale advert's
-- replies, a supply agreement, the console, another company's post) doesn't
-- ask.
function TheContractorJobGeneration.isTypeWanted(farmId, jobType)
    local company = g_currentMission.TheContractor.Company
    local refused = company ~= nil and company.refusedJobTypes ~= nil and company.refusedJobTypes[farmId] or nil
    return refused == nil or not refused[jobType]
end

-- 282: the ones wanted among jobTypes, in order.
function TheContractorJobGeneration.getWantedTypes(farmId, jobTypes)
    local result = {}
    for _, jobType in ipairs(jobTypes) do
        if TheContractorJobGeneration.isTypeWanted(farmId, jobType) then
            table.insert(result, jobType)
        end
    end
    return result
end

function TheContractorJobGeneration.new()
    local self = {}
    setmetatable(self, TheContractorJobGeneration_mt)
    -- Server-only, not saved: the monotonic day each farm last had an offer
    -- from the hourly roll, for the daily floor.
    self.lastOfferDayByFarm = {}
    TheContractorJobGeneration.clearGrassWindrows()
    return self
end

-- Server-only (Q9/MP requirement): clients never roll for or create jobs
-- themselves, they just receive TCJobCreatedEvent broadcasts like any other
-- client-side Jobs consumer.
-- A farm deleted in multiplayer (TCFarmDeletion), on every machine.
function TheContractorJobGeneration:forgetFarm(farmId)
    self.lastOfferDayByFarm[farmId] = nil
end

function TheContractorJobGeneration:startHourlyTick()
    if not g_currentMission:getIsServer() then
        return
    end

    g_messageCenter:subscribe(MessageType.HOUR_CHANGED, self.onHourChanged, self)
end

function TheContractorJobGeneration:stopHourlyTick()
    g_messageCenter:unsubscribe(MessageType.HOUR_CHANGED, self)
end

function TheContractorJobGeneration:onHourChanged(hour)
    hour = hour or g_currentMission.environment.currentHour
    for _, farm in ipairs(g_farmManager:getFarms()) do
        local farmId = farm.farmId
        if g_currentMission.TheContractor.Company:hasCompany(farmId) then
            self:rollForFarm(farmId, hour)
        end
    end
end

function TheContractorJobGeneration:rollForFarm(farmId, hour)
    local hourWeight = (TheContractorJobGeneration.HOUR_WEIGHTS[hour] or 1) * TheContractorJobGeneration.HOUR_WEIGHT_SCALE
    local roll = math.random()
    if roll <= self:getHourlyChance(farmId) * hourWeight then
        self:generateForFarm(farmId, self:getOfferSource(farmId, roll / hourWeight))
    end

    if self:isFloorDue(farmId, hour) then
        self:generateForFarm(farmId, "reputation")
    end
end

-- 171: customerId (optional) limits it to that farmer's fields.
function TheContractorJobGeneration:generateForFarm(farmId, offerSource, customerId)
    local job = self:tryGenerateJob(farmId, nil, offerSource, customerId)
    if job ~= nil then
        self.lastOfferDayByFarm[farmId] = g_currentMission.environment.currentMonotonicDay
    end
    return job
end

-- See FLOOR_FIRST_HOUR.
function TheContractorJobGeneration:isFloorDue(farmId, hour)
    if self.lastOfferDayByFarm[farmId] == g_currentMission.environment.currentMonotonicDay then
        return false
    end
    if hour == TheContractorJobGeneration.FLOOR_LAST_HOUR then
        return true
    end
    return hour == TheContractorJobGeneration.FLOOR_FIRST_HOUR and
        math.random() < TheContractorJobGeneration.FLOOR_FIRST_HOUR_CHANCE
end

-- The hourly chance reputation alone gives, before the daysPerPeriod
-- division (see getHourlyChance).
function TheContractorJobGeneration.getReputationChance(farmId)
    local standing = g_currentMission.TheContractor.Reputation:getStanding(farmId)
    return TheContractorJobGeneration.BASE_HOURLY_CHANCE + standing *
        (TheContractorJobGeneration.REPUTATION_MAX_HOURLY_CHANCE - TheContractorJobGeneration.BASE_HOURLY_CHANCE)
end

-- What advertising adds to the hourly chance once MAX_HOURLY_CHANCE has had
-- its say (before the daysPerPeriod division): a bonus of advertisingBonus
-- on top of reputation's. 0 when reputation alone is at the cap.
function TheContractorJobGeneration.getAdvertisingChance(farmId, advertisingBonus)
    local reputationChance = math.min(TheContractorJobGeneration.MAX_HOURLY_CHANCE,
        TheContractorJobGeneration.getReputationChance(farmId))
    return math.min(TheContractorJobGeneration.MAX_HOURLY_CHANCE, reputationChance + advertisingBonus) -
        reputationChance
end

function TheContractorJobGeneration:getHourlyChance(farmId)
    local advertisingBonus = g_currentMission.TheContractor.Advertising:getChanceBonus(farmId)
    local daysPerPeriod = g_currentMission.environment.daysPerPeriod

    -- The roll is per hour, but a save's daysPerPeriod setting (how many
    -- real hours a full period/"month" spans) directly multiplies how many
    -- rolls happen per month for the exact same per-hour chance — a 1-day
    -- month gets 24 rolls, a 5-day month gets 120. Dividing by daysPerPeriod
    -- keeps the *expected number of jobs per month* roughly constant across
    -- that setting instead of scaling up with it.
    local chance = TheContractorJobGeneration.getReputationChance(farmId) + advertisingBonus
    return math.min(TheContractorJobGeneration.MAX_HOURLY_CHANCE, chance) / daysPerPeriod
end

-- Which part of the hourly chance a hit fell in, from the same roll that
-- made it (scaled back to getHourlyChance's terms): reputation's share of
-- the chance comes first, then each running campaign's bonus in LEVELS
-- order, all under MAX_HOURLY_CHANCE. A roll in reputation's share is an
-- offer that would have come that hour with no adverts running
-- ("reputation"); one past it came only because of the adverts, and is
-- the campaign's whose share it fell in. At the cap a campaign's share is
-- cut short (the later ones first), and one with nothing left gets none.
function TheContractorJobGeneration:getOfferSource(farmId, chanceRoll)
    local daysPerPeriod = g_currentMission.environment.daysPerPeriod
    local roll = chanceRoll * daysPerPeriod
    local limit = math.min(TheContractorJobGeneration.MAX_HOURLY_CHANCE,
        TheContractorJobGeneration.getReputationChance(farmId))
    if roll <= limit then
        return "reputation"
    end

    for _, campaign in ipairs(g_currentMission.TheContractor.Advertising:getCampaignBonuses(farmId)) do
        limit = math.min(TheContractorJobGeneration.MAX_HOURLY_CHANCE, limit + campaign.bonus)
        if roll <= limit then
            return campaign.levelKey
        end
    end
    return "reputation"
end

-- Picks a job type + eligible field (pickJobType/pickField), works out its
-- deadline (see getDeadlineDay), tags it with current equipment
-- fulfillment, and creates it. A field with no workable deadline is
-- dropped and the type re-picked (033), so a roll only generates nothing
-- when no type has an eligible field with a workable deadline — and then
-- generation just skips a beat rather than forcing a bad offer out.
--
-- onlyJobType (the tcJob offer console command) restricts the roll to that
-- one type and always prefers a field the farm can fulfill, falling back
-- to any of the type's fields - same rules otherwise, so a forced offer is
-- still one the generator could have made on its own.
--
-- customerId (171: "any work going?" at the show) restricts it to fields
-- that customer's work is for (Farmers:getCustomerIdForField).
function TheContractorJobGeneration:tryGenerateJob(farmId, onlyJobType, offerSource, customerId)
    local options = self:getJobTypeOptions(farmId, onlyJobType, customerId)
    local preferFulfillable = onlyJobType ~= nil or
        math.random() < TheContractorJobGeneration.FULFILLABLE_TYPE_SHARE
    local field, deadlineDay, readyDay, option
    while deadlineDay == nil do
        local candidates
        option, candidates = self:pickJobType(options, preferFulfillable)
        if option == nil then
            return nil
        end

        -- Exhaust this type's fields before re-picking the type, so a type
        -- with many undatable fields is as likely as any other.
        while deadlineDay == nil and #candidates > 0 do
            field = self:pickField(farmId, candidates)
            deadlineDay, readyDay = self:getDeadlineDay(field, option.jobDef)
            if deadlineDay == nil then
                TheContractorJobGeneration.removeCandidate(option, field)
            end
        end
    end

    local jobType, jobDef = option.jobType, option.jobDef
    local requiredSkillLevel = self:rollRequiredSkillLevel(farmId)
    local fruitTypeName = TheContractorJobGeneration.getRecordedFruitTypeName(field, jobDef)
    local fruitTypeIndex = TheContractorJobGeneration.getFruitTypeIndexByName(fruitTypeName)
    local equipmentAvailable = table.hasElement(option.fulfillable, field)

    -- 067: a straw delivery always has somewhere to go (getCandidateFields
    -- only offers it when somewhere takes straw bales), and its price
    -- depends on how far that is.
    local deliveryStation = nil
    if jobDef.deliveryOnly then
        deliveryStation = TCHaulage.findBaleDeliveryStation(TheContractorJobGeneration.getStrawFillType(fruitTypeIndex),
            farmId)
        if deliveryStation == nil then
            return nil
        end
    end
    local price = self:estimatePrice(field, jobDef, farmId, requiredSkillLevel, deliveryStation)

    if not jobDef.deliveryOnly and fruitTypeIndex ~= nil and
        math.random() < TheContractorJobGeneration.HAULAGE_CHANCE then
        if jobDef.cropDependent then
            deliveryStation = TCHaulage.findDeliveryStation(g_fruitTypeManager:getFillTypeIndexByFruitTypeIndex(
                fruitTypeIndex), farmId)
        elseif jobDef.deliversBales then
            deliveryStation = TCHaulage.findBaleDeliveryStation(TheContractorJobGeneration.getStrawFillType(
                fruitTypeIndex), farmId)
        end
        if deliveryStation ~= nil then
            price = math.floor(price * TheContractorJobGeneration.HAULAGE_PRICE_MULTIPLIER)
        end
    end

    -- 230: the bunker it fills, picked now (it's held from the offer).
    local silage = nil
    if jobDef.fillsBunker then
        silage = g_currentMission.TheContractor.Silage:getFieldPlan(field, jobDef)
        if silage == nil then
            return nil
        end
    end

    local settings = g_currentMission.TheContractor.Settings
    TCLog.info("TheContractor: priced %s on field %d at %.0f (%.2f/ha, job pay rate %d%% = %.2fx vanilla)",
        jobType, field:getId(), price, price / math.max(field:getAreaHa() or 1, 0.01), settings:get("jobPayRate"),
        settings:getJobPayMultiplier())

    return g_currentMission.TheContractor.Jobs:createJob(farmId, jobType, field:getId(), requiredSkillLevel,
        TCCalendar.getPeriodFromDay(deadlineDay), TCCalendar.getDayInPeriodFromDay(deadlineDay), price,
        equipmentAvailable, fruitTypeName, deadlineDay, deliveryStation ~= nil, deliveryStation,
        TheContractorJobGeneration.getFieldStartState(field, jobDef), nil, nil, nil, nil, nil, readyDay, nil, nil,
        offerSource, nil, nil, nil, nil, nil, silage)
end

-- 072: a job of this type on this field, offered now, for work something
-- else has caused (a random event's damage, a follow-on job) rather than
-- the hourly roll. The field's eligibility isn't checked - the caller knows
-- why it needs the work (vanilla's plow rules turn down standing grass,
-- say) - but it's dated, priced and flagged like any offer. No haulage.
-- sameMonth keeps the deadline in the current month (see getDeadlineDay).
-- itemCount prices a job paid per piece (075's rewardPerItem).
-- Returns the job, or nil if it can't be dated (getDeadlineDay).
function TheContractorJobGeneration:createJobOnField(farmId, jobType, field, sameMonth, itemCount, dumpSite)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[jobType]
    if jobDef == nil or field == nil then
        return nil
    end
    local deadlineDay, readyDay = self:getDeadlineDay(field, jobDef, sameMonth)
    if deadlineDay == nil then
        return nil
    end

    local requiredSkillLevel = self:rollRequiredSkillLevel(farmId)
    local fruitTypeName = TheContractorJobGeneration.getRecordedFruitTypeName(field, jobDef)
    local equipmentAvailable = self:canFulfill(farmId, jobDef,
        TheContractorJobGeneration.getFruitTypeIndexByName(fruitTypeName))
    local price = self:estimatePrice(field, jobDef, farmId, requiredSkillLevel, nil, itemCount)

    return g_currentMission.TheContractor.Jobs:createJob(farmId, jobType, field:getId(), requiredSkillLevel,
        TCCalendar.getPeriodFromDay(deadlineDay), TCCalendar.getDayInPeriodFromDay(deadlineDay), price,
        equipmentAvailable, fruitTypeName, deadlineDay, false, nil,
        TheContractorJobGeneration.getFieldStartState(field, jobDef), nil, nil, nil, nil, nil, readyDay,
        nil, nil, nil, dumpSite)
end

-- The field state a job starts from (see JOB_TYPES' startState), or nil
-- for job types that don't record one.
function TheContractorJobGeneration.getFieldStartState(field, jobDef)
    if jobDef.startState == nil or field == nil then
        return nil
    end
    local fieldState = field:getFieldState()
    if fieldState == nil then
        return nil
    end
    return fieldState[jobDef.startState]
end

-- The crop currently on the field, by name (stable across saves and mod
-- load order, unlike the numeric index) — captured onto harvest jobs at
-- creation so "harvest what?" has an answer even after the field changes.
function TheContractorJobGeneration.getFieldFruitTypeName(field)
    local fieldState = field ~= nil and field:getFieldState() or nil
    if fieldState == nil or fieldState.fruitTypeIndex == FruitType.UNKNOWN then
        return nil
    end
    return g_fruitTypeManager:getFruitTypeNameByIndex(fieldState.fruitTypeIndex)
end

-- The crop the field's owner plans to sow next (vanilla's NPC plan, what
-- SowMission sows), by name, or nil if none. Server only: vanilla never
-- streams the plan.
function TheContractorJobGeneration.getFieldPlannedFruitTypeName(field)
    local plannedFruitTypeIndex = field ~= nil and field:getPlannedFruitTypeIndex() or nil
    if plannedFruitTypeIndex == nil or plannedFruitTypeIndex == FruitType.UNKNOWN then
        return nil
    end
    return g_fruitTypeManager:getFruitTypeNameByIndex(plannedFruitTypeIndex)
end

-- The crop a new job of this type records (fruitTypeName): the one on the
-- field for recordsCrop, the one to sow for recordsPlannedCrop.
function TheContractorJobGeneration.getRecordedFruitTypeName(field, jobDef)
    if jobDef.recordsCrop then
        return TheContractorJobGeneration.getFieldFruitTypeName(field)
    elseif jobDef.recordsPlannedCrop then
        return TheContractorJobGeneration.getFieldPlannedFruitTypeName(field)
    end
    return nil
end

-- The JOB_TYPE_KEYS entry matching `name`, case-insensitively (console
-- input), or nil.
function TheContractorJobGeneration.findJobType(name)
    if name == nil then
        return nil
    end
    for _, jobType in ipairs(TheContractorJobGeneration.JOB_TYPE_KEYS) do
        if jobType:lower() == name:lower() then
            return jobType
        end
    end
    return nil
end

-- 044: sowing is two skills - drilling (wheat, barley, canola, ...) is
-- seeding, row crops put in with a planter (maize, sunflower, beet,
-- potatoes, ...) are planting. Decided by the map's own fruit type category
-- for planters (PLANTER_FRUIT_TYPE_CATEGORY - what planters list in their
-- seedFruitTypeCategories, so mod crops come along for free), plus a
-- fallback list of crops vanilla plants with dedicated machines that may
-- sit outside that category: every crop vanilla's SowMission:
-- getVehicleVariant gives a planter rather than a grain drill (maize-type,
-- beet, potatoes, cotton, sugarcane, vegetables, onions), plus poplar.
-- The same split names the job "Plant" rather than "Sow" (getTypeLabel).
TheContractorJobGeneration.PLANTER_FRUIT_TYPE_CATEGORY = "PLANTER"
TheContractorJobGeneration.PLANTING_FRUIT_TYPE_NAMES = { "MAIZE", "SUNFLOWER", "SOYBEAN", "SORGHUM", "GREENBEAN",
    "SUGARBEET", "POTATO", "SUGARCANE", "COTTON", "CARROT", "PARSNIP", "BEETROOT", "ONION", "POPLAR" }

function TheContractorJobGeneration.isPlantingFruitType(fruitTypeIndex)
    if fruitTypeIndex == nil or fruitTypeIndex == FruitType.UNKNOWN then
        return false
    end

    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    if fruitType == nil then
        return false
    end
    for _, name in ipairs(TheContractorJobGeneration.PLANTING_FRUIT_TYPE_NAMES) do
        if fruitType.name == name then
            return true
        end
    end

    -- No warning argument, so a map without the category stays quiet.
    if g_fruitTypeManager.categories[TheContractorJobGeneration.PLANTER_FRUIT_TYPE_CATEGORY] ~= nil then
        for _, index in ipairs(g_fruitTypeManager:getFruitTypeIndicesByCategoryNames(
            TheContractorJobGeneration.PLANTER_FRUIT_TYPE_CATEGORY)) do
            if index == fruitTypeIndex then
                return true
            end
        end
    end
    return false
end

-- 044: the worker operation skill a job of this type on this field uses -
-- JOB_TYPES' skill, except that sow is planting when the field's planned
-- crop (what vanilla's SowMission sows) is a planted one. Worked out once,
-- at creation (TheContractorJobs:createJob), and kept on the job.
function TheContractorJobGeneration.getOperationSkill(jobType, fieldId)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[jobType]
    if jobDef == nil then
        return nil
    end

    if jobDef.implementSpec == "spec_sowingMachine" then
        local field = fieldId ~= nil and g_fieldManager:getFieldById(fieldId) or nil
        if field ~= nil and TheContractorJobGeneration.isPlantingFruitType(field:getPlannedFruitTypeIndex()) then
            return "planting"
        end
    end
    return jobDef.skill
end

-- 203: the same for a job whose crop is known, not the field's plan (a sow
-- job on the farm's own field, its crop the player's pick).
function TheContractorJobGeneration.getOperationSkillForCrop(jobType, fruitTypeIndex)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[jobType]
    if jobDef == nil then
        return nil
    end
    if jobDef.implementSpec == "spec_sowingMachine" and TheContractorJobGeneration.isPlantingFruitType(fruitTypeIndex) then
        return "planting"
    end
    return jobDef.skill
end

-- What a job of this type on this crop is called, as the suffix of its
-- tc_jobType_/tc_equipment_*_implement_ keys: the job type, except that a
-- sow job for a planted crop (isPlantingFruitType) is "plant" - "Plant
-- (Parsnips)", not "Sow (Parsnips)". Only ever a label: behaviour still
-- keys off the job type and its JOB_TYPES flags.
TheContractorJobGeneration.PLANT_TYPE_LABEL = "plant"

function TheContractorJobGeneration.getTypeLabel(jobType, fruitTypeIndex)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[jobType]
    if jobDef ~= nil and jobDef.implementSpec == "spec_sowingMachine" and
        TheContractorJobGeneration.isPlantingFruitType(fruitTypeIndex) then
        return TheContractorJobGeneration.PLANT_TYPE_LABEL
    end
    return jobType
end

function TheContractorJobGeneration.getFruitTypeIndexByName(fruitTypeName)
    if fruitTypeName == nil then
        return nil
    end
    local fruitType = g_fruitTypeManager:getFruitTypeByName(fruitTypeName)
    return fruitType ~= nil and fruitType.index or nil
end

-- 067: FillType.STRAW if the crop leaves straw once cut, else nil - grass
-- (hay) never gets delivered, nor does anything else baled.
function TheContractorJobGeneration.getStrawFillType(fruitTypeIndex)
    if fruitTypeIndex == nil or fruitTypeIndex == FruitType.GRASS then
        return nil
    end
    if g_fruitTypeManager:getWindrowFillTypeIndexByFruitTypeIndex(fruitTypeIndex) ~= FillType.STRAW then
        return nil
    end
    return FillType.STRAW
end

-- Whether only the player can do the job: a job type the AI Helper can't
-- do at all (bale wrapping, delivering straw), or a bale job that includes
-- delivery (067) - the bales have to be loaded and carted, and a worker
-- can't bale while the player hauls (035 never mixes the two) - or (280)
-- one on rows the player made (playerRowsPlayerOnly).
function TheContractorJobGeneration.isPlayerOnly(job)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    if jobDef == nil then
        return false
    end
    return jobDef.playerOnly == true or (job.includesHaulage and jobDef.deliversBales == true) or
        (jobDef.playerRowsPlayerOnly == true and (job.ownField == true or job.customerFarmId ~= nil))
end

-- The job types some field qualifies for right now (032), one option each:
--   candidates   the type's eligible fields (getCandidateFields)
--   fulfillable  the ones the farm owns the equipment for (033) - all or
--                none of them, except for harvest, where it's crop by crop
-- With fourteen types, most of which only fit a field at certain points in
-- its year (and weeding not at all on a save with weeds off), drawing from
-- every type would waste most rolls on types with nothing to offer and cut
-- the offer rate to a fraction of 026's tuning. onlyJobType limits it to
-- that one type (see tryGenerateJob), customerId to that customer's fields.
-- 282: a type the company's turned off has none, unless it's onlyJobType.
function TheContractorJobGeneration:getJobTypeOptions(farmId, onlyJobType, customerId)
    TheContractorJobGeneration.refreshFieldStates()
    local vehicles = TheContractorJobGeneration.getFarmVehicles(farmId)
    local options = {}
    for _, jobType in ipairs(TheContractorJobGeneration.JOB_TYPE_KEYS) do
        local jobDef = TheContractorJobGeneration.JOB_TYPES[jobType]
        local isIncluded = onlyJobType == jobType or (onlyJobType == nil and
            TheContractorJobGeneration.isTypeWanted(farmId, jobType))
        local candidates = isIncluded and self:getCandidateFields(farmId, jobDef) or {}
        if customerId ~= nil then
            candidates = self:filterByCustomer(candidates, customerId)
        end
        if #candidates > 0 then
            table.insert(options, {
                jobType = jobType,
                jobDef = jobDef,
                candidates = candidates,
                fulfillable = TheContractorJobGeneration.getFulfillableFields(vehicles, jobDef, candidates),
            })
        end
    end
    return options
end

-- 171: the fields among fields whose work is for customerId.
function TheContractorJobGeneration:filterByCustomer(fields, customerId)
    local farmers = g_currentMission.TheContractor.Farmers
    local result = {}
    for _, field in ipairs(fields) do
        if farmers:getCustomerIdForField(field:getId()) == customerId then
            table.insert(result, field)
        end
    end
    return result
end

-- Which of `fields` the farm's `vehicles` could do a job of this type on
-- (getMissingEquipment, ownership only). Only a cut crop's and sow's answers
-- depend on the field (the crop on it, the crop to go in), so it's worked
-- out once per crop, not per field.
function TheContractorJobGeneration.getFulfillableFields(vehicles, jobDef, fields)
    local result = {}
    local byFruitType = {}
    for _, field in ipairs(fields) do
        local fruitTypeIndex = nil
        if TCEquipmentClass.usesHarvester(jobDef) then
            fruitTypeIndex = field:getFieldState().fruitTypeIndex
        elseif jobDef.recordsPlannedCrop then
            fruitTypeIndex = field:getPlannedFruitTypeIndex()
        end
        local key = fruitTypeIndex or 0
        if byFruitType[key] == nil then
            byFruitType[key] = #TCEquipmentClass.getMissingEquipment(vehicles, jobDef, fruitTypeIndex) == 0
        end
        if byFruitType[key] then
            table.insert(result, field)
        end
    end
    return result
end

-- Fleet-weighted (033): with preferFulfillable (rolled once per hit by
-- tryGenerateJob, FULFILLABLE_TYPE_SHARE of the time, so re-picks don't
-- dilute the share), among the options with fulfillable fields left, and
-- only from those fields - so a wheat-only combine owner's fulfillable
-- harvest offer is wheat. Otherwise, or once nothing fulfillable is left,
-- among every option, from all its fields. Either way by each type's
-- offerWeight (JOB_TYPES). Returns the option and the fields to pick from,
-- or nil once no option has any fields left.
function TheContractorJobGeneration:pickJobType(options, preferFulfillable)
    local fulfillableOptions, anyOptions = {}, {}
    for _, option in ipairs(options) do
        if #option.candidates > 0 then
            table.insert(anyOptions, option)
        end
        if #option.fulfillable > 0 then
            table.insert(fulfillableOptions, option)
        end
    end

    if preferFulfillable and #fulfillableOptions > 0 then
        local option = TheContractorJobGeneration.pickWeightedOption(fulfillableOptions)
        return option, option.fulfillable
    end
    if #anyOptions == 0 then
        return nil
    end
    local option = TheContractorJobGeneration.pickWeightedOption(anyOptions)
    return option, option.candidates
end

-- A job type's offerWeight (JOB_TYPES), 1 if it has none.
function TheContractorJobGeneration.getOfferWeight(jobDef)
    return jobDef ~= nil and jobDef.offerWeight or 1
end

-- One of a non-empty list of options, by its type's offerWeight.
function TheContractorJobGeneration.pickWeightedOption(options)
    local total = 0
    for _, option in ipairs(options) do
        total = total + TheContractorJobGeneration.getOfferWeight(option.jobDef)
    end
    local roll = math.random() * total
    for _, option in ipairs(options) do
        roll = roll - TheContractorJobGeneration.getOfferWeight(option.jobDef)
        if roll <= 0 then
            return option
        end
    end
    return options[#options]
end

-- Drops a field with no workable deadline from an option (033), so the
-- next pick doesn't land on it again.
function TheContractorJobGeneration.removeCandidate(option, field)
    table.removeElement(option.candidates, field)
    table.removeElement(option.fulfillable, field)
end

-- Picks one of a job type's candidate fields (getCandidateFields), weighted
-- by size (026) and by the farm's relationship with the field's customer
-- (113, Relationships:getOfferWeight).
function TheContractorJobGeneration:pickField(farmId, candidates)
    if #candidates == 0 then
        return nil
    end

    -- Job size (026): fields over the farm's tier's size are rarer, not
    -- ruled out - see OVERSIZE_FIELD_WEIGHT.
    local tc = g_currentMission.TheContractor
    local maxPreferredHa = tc.Reputation:getReputationTier(farmId).maxPreferredFieldHa
    local weights, totalWeight = {}, 0
    for i, field in ipairs(candidates) do
        local weight = 1
        if maxPreferredHa ~= nil and (field:getAreaHa() or 0) > maxPreferredHa then
            weight = TheContractorJobGeneration.OVERSIZE_FIELD_WEIGHT
        end
        weight = weight * tc.Relationships:getOfferWeight(farmId, tc.Farmers:getCustomerIdForField(field:getId()))
        weights[i] = weight
        totalWeight = totalWeight + weight
    end

    local roll = math.random() * totalWeight
    for i, field in ipairs(candidates) do
        roll = roll - weights[i]
        if roll <= 0 then
            return field
        end
    end
    return candidates[#candidates]
end

-- See MAX_REQUIRED_SKILL_LEVEL_AT_START/MAX_REQUIRED_SKILL_LEVEL.
function TheContractorJobGeneration:rollRequiredSkillLevel(farmId)
    local standing = g_currentMission.TheContractor.Reputation:getStanding(farmId)
    local maxLevel = math.floor(TheContractorJobGeneration.MAX_REQUIRED_SKILL_LEVEL_AT_START + standing *
        (TheContractorJobGeneration.MAX_REQUIRED_SKILL_LEVEL - TheContractorJobGeneration.MAX_REQUIRED_SKILL_LEVEL_AT_START)
        + 0.5)
    local minLevel = math.max(TheContractorJobGeneration.MIN_REQUIRED_SKILL_LEVEL,
        maxLevel - TheContractorJobGeneration.REQUIRED_SKILL_SPREAD)
    return math.random(minLevel, maxLevel)
end

-- Candidates are fields nobody owns (an NPC's, a farmer's from 110) that
-- qualify for the job type right now (isFieldEligible): this is a
-- contracting business, hired to work the farmers' land, as vanilla's own
-- field contracts only ever target unowned farmland (Reference/FS25_Lua/
-- missions/field/AbstractFieldMission.lua's validate(),
-- `not self.field:getHasOwner()`). Never the farm's own fields, and never
-- another player farm's in multiplayer: its customer would be nobody (the
-- official stands in) and the job would be work on a friend's land they
-- never asked for. Picked fresh each
-- roll against live field state, not cached, so it can't go stale between
-- rolls. A field with a live job on it (any farm's, offers included) is
-- left out: the job freezes vanilla's NPC fieldwork there (034), so the
-- field still qualifies for the same work and would otherwise be offered
-- again, a month later, as a second job on top of the first. 113: so is a
-- field whose customer has fallen out with the farm (Relationships:refuses).
function TheContractorJobGeneration:getCandidateFields(farmId, jobDef)
    local candidates = {}
    if TheContractorJobGeneration.getTypeRejection(farmId, jobDef) ~= nil then
        return candidates
    end

    for _, field in ipairs(g_fieldManager:getFields()) do
        if TheContractorJobGeneration.getFieldRejection(farmId, field, jobDef) == nil then
            table.insert(candidates, field)
        end
    end

    return candidates
end

-- Why no field at all can have a job of this type on this save right now,
-- as a key, or nil if fields can: "weedsOff", "stonesOff", "limeOff", or
-- "noStrawBuyer" (067: nowhere on the map takes straw bales, so nowhere to
-- deliver to).
-- Console and report wording for getTypeRejection's keys (plain English,
-- like the console's other output).
TheContractorJobGeneration.TYPE_REJECTION_TEXTS = {
    weedsOff = "weeds are off for this save or map",
    stonesOff = "stones are switched off for this save",
    limeOff = "lime isn't required on this save",
    rollingOff = "this platform doesn't use rolling",
    stubbleShredOff = "this platform doesn't use mulching",
    mulcherBroken = "this map has no weed layer, and the base game's mulchers fail without one",
    noStrawBuyer = "no selling point on this map takes straw bales from this farm",
}

function TheContractorJobGeneration.getTypeRejection(farmId, jobDef)
    if jobDef.requiresWeeds and not TheContractorJobGeneration.getHasWeeds() then
        return "weedsOff"
    end
    if jobDef.requiresStones and g_currentMission.missionInfo.stonesEnabled == false then
        return "stonesOff"
    end
    if jobDef.requiresLime and not TheContractorJobGeneration.getLimeRequired() then
        return "limeOff"
    end
    if jobDef.requiresRolling and not TheContractorJobGeneration.getPlatformUses("useRolling") then
        return "rollingOff"
    end
    if jobDef.requiresStubbleShred and not TheContractorJobGeneration.getPlatformUses("useStubbleShred") then
        return "stubbleShredOff"
    end
    if jobDef.requiresStubbleShred and not TheContractorJobGeneration.getCanMulcherWork() then
        return "mulcherBroken"
    end
    if jobDef.deliveryOnly and TCHaulage.findBaleDeliveryStation(FillType.STRAW, farmId) == nil then
        return "noStrawBuyer"
    end
    return nil
end

-- Why a field isn't a candidate for this job type (see getCandidateFields),
-- as a key, or nil if it is: "owned" (a player farm's), "protected" (a live
-- job, or an auction or show site), "notEligible" (isFieldEligible),
-- "customerRefuses" (113) or "noBunker" (230: no bunker in the farmer's
-- yard for it, TheContractorSilage:getFieldPlan). The type's own checks (getTypeRejection) aren't
-- repeated here.
function TheContractorJobGeneration.getFieldRejection(farmId, field, jobDef)
    local tc = g_currentMission.TheContractor
    if field:getOwner() ~= FarmlandManager.NO_OWNER_FARM_ID then
        return "owned"
    end
    if tc.Jobs:isFieldProtected(field:getId()) then
        return "protected"
    end
    if not TheContractorJobGeneration.isFieldEligible(field, jobDef) then
        return "notEligible"
    end
    if tc.Relationships:refuses(farmId, tc.Farmers:getCustomerIdForField(field:getId())) then
        return "customerRefuses"
    end
    -- 230: the farmer's yard has to have a bunker for it.
    if jobDef.fillsBunker and (tc.Silage == nil or tc.Silage:getFieldPlan(field, jobDef) == nil) then
        return "noBunker"
    end
    return nil
end

-- Re-reads every field's state from the map before the generator checks
-- them. Vanilla's cached field state (field:getFieldState(), one sample at
-- the field's centre) is only refreshed by its own once-per-period pass
-- (unowned fields only) or when one of its NPC tasks ends on the field -
-- never when anyone else works it. Left alone, a field our job had just
-- mowed (or harvested, plowed, ...) still read as needing it, and was
-- offered again the moment the job ended and its protection lifted. A field
-- with a live job is skipped: its job's progress reads that state while the
-- work goes on (TCJobProgress), and it isn't a candidate anyway. Once per
-- roll, not per job type (getCandidateFields runs once for each). Then
-- each bare field read is given a planned crop if it has none (planCrop).
function TheContractorJobGeneration.refreshFieldStates()
    local jobs = g_currentMission.TheContractor.Jobs
    for _, field in ipairs(g_fieldManager:getFields()) do
        local fieldId = field:getId()
        if field.updateState ~= nil and fieldId ~= nil and not jobs:isFieldProtected(fieldId) then
            TCPrecisionFarming.updateFieldState(field)
            TheContractorJobGeneration.planCrop(field)
        end
    end
end

-- A bare field nobody owns with no planned crop, given one plantable this
-- month. Vanilla (FieldManager:updateField) only picks a field's plan at a
-- monthly update, after the one it's cultivated or ploughed at, so until
-- then the field has nothing to sow (SowMission wants a plan) and no sow
-- offer. Its plan's picked as vanilla's is, from the same crops
-- (availableFruitTypeIndices; grass on a grass-only field), but only from
-- those plantable now, so the field's sow job can be offered today. None
-- plantable (winter), none planned. A plan the field already has is never
-- changed, even out of season: it waits for its crop's months, as vanilla's
-- farmers do. Vanilla saves the plan with the field and sows it itself if
-- no job does. Server only, as the plan is.
function TheContractorJobGeneration.planCrop(field)
    local fieldState = field:getFieldState()
    if field:getOwner() ~= FarmlandManager.NO_OWNER_FARM_ID or field.isMissionAllowed == false or
        fieldState == nil or not fieldState.isValid or fieldState.fruitTypeIndex ~= FruitType.UNKNOWN or
        (field.plannedFruitTypeIndex ~= nil and field.plannedFruitTypeIndex ~= FruitType.UNKNOWN) then
        return
    end
    local mission = g_currentMission
    if mission.environment == nil or mission.missionInfo == nil then
        return
    end
    local growthMode, period = mission.missionInfo.growthMode, mission.environment.currentPeriod
    local choices = {}
    local candidates = field.grassMissionOnly and { FruitType.GRASS } or g_fieldManager.availableFruitTypeIndices or {}
    for _, fruitTypeIndex in ipairs(candidates) do
        local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
        if fruitType ~= nil and fruitType:getIsPlantableInPeriod(growthMode, period) then
            table.insert(choices, fruitTypeIndex)
        end
    end
    if #choices == 0 then
        return
    end
    field.plannedFruitTypeIndex = choices[math.random(1, #choices)]
    TCLog.info("TheContractor: field %d had no planned crop, now %s", field:getId(),
        tostring(g_fruitTypeManager:getFruitTypeNameByIndex(field.plannedFruitTypeIndex)))
end

-- Vanilla's weed missions only run with weeds switched on for the save and
-- present on the map (WeedMission.canRun and friends).
function TheContractorJobGeneration.getHasWeeds()
    local mission = g_currentMission
    return mission.missionInfo.weedsEnabled == true and mission.weedSystem ~= nil and
        mission.weedSystem:getMapHasWeed() == true
end

-- Harvest: any crop that isn't grass (that's mowing/baling work, 032) or a
-- catch crop (nothing to combine - vanilla's HarvestMission skips those
-- too). It doesn't have to be ready yet - a future-dated offer is fine,
-- see getDeadlineDay. Everything else: vanilla's own rules for the matching
-- mission type - narrowed to straw crops for a straw delivery (067), whose
-- bales lie where a bale job's would.
function TheContractorJobGeneration.isFieldEligible(field, jobDef)
    local fieldState = field:getFieldState()
    if fieldState == nil or not fieldState.isValid then
        return false
    end

    if jobDef.cropDependent then
        local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
        return fruitType ~= nil and not fruitType:getIsCatchCrop() and
            not TheContractorJobGeneration.isGrass(fruitType.index)
    end

    -- 275: at its forage stage right now, by the map's own growth, and a crop
    -- a bunker takes chopped.
    if jobDef.forageHarvest then
        local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
        return TheContractorJobGeneration.isForageReady(fruitType, fieldState.growthState) and
            TheContractorSilage ~= nil and TheContractorSilage.getCropKey(fieldState.fruitTypeIndex, jobDef) ~= nil
    end

    if jobDef.deliveryOnly and TheContractorJobGeneration.getStrawFillType(fieldState.fruitTypeIndex) == nil then
        return false
    end
    if jobDef.requiresLime then
        return TheContractorJobGeneration.needsLime(fieldState)
    end
    if jobDef.requiresRolling then
        return TheContractorJobGeneration.needsRolling(fieldState)
    end
    if jobDef.requiresStubbleShred then
        return TheContractorJobGeneration.needsMulching(fieldState)
    end
    if jobDef.needsGrowingCrop and not TheContractorJobGeneration.isCropGrowing(fieldState) then
        return false
    end
    if jobDef.grassWork ~= nil then
        if TheContractorJobGeneration.isGrass(fieldState.fruitTypeIndex) then
            return TheContractorJobGeneration.isGrassWorkAvailable(fieldState, jobDef)
        end
        if jobDef.grassWork == "standing" then
            return false
        end
    end
    return TheContractorJobGeneration.isVanillaAvailable(field, jobDef)
end

-- 181: a grassWork job type on a grass field (isGrass), by vanilla's own
-- rules for grass (MowMission/TedderMission for "standing", BaleMission for
-- "cut"), which only ever know vanilla's grass: the crop at a state it can
-- be cut at, and the job's season today (seasonRule).
function TheContractorJobGeneration.isGrassWorkAvailable(fieldState, jobDef)
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
    if fruitType == nil or fieldState.growthState == nil then
        return false
    end
    if jobDef.grassWork == "cut" then
        if not fruitType:getIsHarvestReady(fieldState.growthState) then
            return false
        end
    elseif not fruitType:getIsHarvestable(fieldState.growthState) then
        return false
    end
    local environment = g_currentMission.environment
    if environment ~= nil and jobDef.seasonRule ~= nil then
        if environment.currentSeason == Season.WINTER then
            return false
        end
        if jobDef.seasonRule == "noWinterOrEarlySpring" and (environment.currentPeriod == SeasonPeriod.EARLY_SPRING or
                environment.currentPeriod == SeasonPeriod.MID_SPRING) then
            return false
        end
    end
    return true
end

-- 275: whether a crop is at its forage stage: ready to be chopped but not
-- yet ripe (then it's an ordinary harvest). Never for a crop with no forage
-- stage (vanilla's minForageGrowthState is 0).
function TheContractorJobGeneration.isForageReady(fruitType, growthState)
    if fruitType == nil or growthState == nil or (fruitType.minForageGrowthState or 0) <= 0 then
        return false
    end
    return growthState >= fruitType.minForageGrowthState and growthState < fruitType.minHarvestingGrowthState
end

-- 275: whether a forage header can still cut the crop: from its forage stage
-- on through ripe (what Cutter cuts with allowsForageGrowthState).
function TheContractorJobGeneration.isForageCuttable(fruitType, growthState)
    if fruitType == nil or growthState == nil or (fruitType.minForageGrowthState or 0) <= 0 then
        return false
    end
    return growthState >= fruitType.minForageGrowthState and growthState <= fruitType.maxHarvestingGrowthState
end

-- 275: the growth state a crop's stood at to be chopped, its first forage
-- one at its best yield, and that yield's scale. nil with no forage stage.
function TheContractorJobGeneration.getForageGrowthState(fruitType)
    if fruitType == nil or (fruitType.minForageGrowthState or 0) <= 0 then
        return nil
    end
    local best, bestScale = nil, 0
    for state = fruitType.minForageGrowthState, fruitType.minHarvestingGrowthState - 1 do
        local scale = fruitType.getYieldScale ~= nil and fruitType:getYieldScale(state) or 1
        if best == nil or scale > bestScale then
            best, bestScale = state, scale
        end
    end
    return best, bestScale
end

-- 275: what a forage harvester makes of a crop, vanilla's converter entry
-- { fillTypeIndex, conversionFactor }, or nil if it takes none of it.
function TheContractorJobGeneration.getForageConversion(fruitTypeIndex)
    if fruitTypeIndex == nil or g_fruitTypeManager == nil or g_fruitTypeManager.getConverterDataByName == nil then
        return nil
    end
    local converter = g_fruitTypeManager:getConverterDataByName("FORAGEHARVESTER")
    local conversion = converter ~= nil and converter[fruitTypeIndex] or nil
    if conversion == nil or conversion.fillTypeIndex == nil then
        return nil
    end
    return conversion
end

-- 179: whether the field's crop is still growing (vanilla's getIsGrowing:
-- sown, not yet ready, preparing or withered).
function TheContractorJobGeneration.isCropGrowing(fieldState)
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
    return fruitType ~= nil and fieldState.growthState ~= nil and fruitType.getIsGrowing ~= nil and
        fruitType:getIsGrowing(fieldState.growthState)
end

-- 179: a crop's last growing state, the same bound getIsGrowing uses (the
-- state before it's ready, or before it's prepared for harvest), or nil.
function TheContractorJobGeneration.getLastGrowingState(fruitType)
    local last = fruitType.minHarvestingGrowthState - 1
    if fruitType.minPreparingGrowthState ~= nil and fruitType.minPreparingGrowthState >= 0 then
        last = math.min(last, fruitType.minPreparingGrowthState - 1)
    end
    if last < 1 then
        return nil
    end
    return last
end

-- 149: whether lime matters on this save: the platform keeps a lime level
-- and the save's "lime required" setting is on (FieldState:
-- getHarvestScaleFactors ignores the level otherwise).
function TheContractorJobGeneration.getLimeRequired()
    local maxValue = g_fieldManager ~= nil and g_fieldManager.limeLevelMaxValue or nil
    return Platform ~= nil and Platform.gameplay ~= nil and Platform.gameplay.useLimeCounter == true and
        g_currentMission.missionInfo.limeRequired == true and maxValue ~= nil and maxValue > 0
end

-- 149: a field due lime: its lime level has run out (harvests wear it down,
-- FieldManager:harvestField) and lime would land on it. Vanilla's spreading
-- (FSDensityMapUtil.updateLimeArea) only writes to bare ground, a crop just
-- sown or one past harvest, never to a growing crop. So the field's empty
-- or its crop's cut, and that crop doesn't regrow (grass would be growing
-- again by the time the job's done, GrowthSystem's regrowth). A just-sown
-- crop takes lime too, but is left out for the same reason: it can grow on
-- before the work's done. Catch crops are left out too.
function TheContractorJobGeneration.needsLime(fieldState)
    if fieldState.limeLevel == nil or fieldState.limeLevel > 0 then
        return false
    end
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
    if fruitType == nil then
        return true
    end
    if fruitType:getIsCatchCrop() or fruitType.regrows then
        return false
    end
    local growthState = fieldState.growthState
    return growthState ~= nil and fruitType:getIsCut(growthState) and growthState > fruitType.maxHarvestingGrowthState
end

-- 209: whether the platform has a gameplay feature on (vanilla's
-- Platform.gameplay flags: useRolling, useStubbleShred, off on mobile).
function TheContractorJobGeneration.getPlatformUses(flag)
    return Platform ~= nil and Platform.gameplay ~= nil and Platform.gameplay[flag] == true
end

-- Whether a mulcher works on this map at all. Vanilla's
-- FSDensityMapUtil.updateMulcherArea never asks getMapHasWeed, as its weeder
-- and herbicide code does, so on a map with no weed layer it errors every
-- update a mulcher's lowered (GitHub issue 68). Weeds only switched off in
-- the settings are fine, so this isn't getHasWeeds.
function TheContractorJobGeneration.getCanMulcherWork()
    local weedSystem = g_currentMission.weedSystem
    return weedSystem == nil or weedSystem.getMapHasWeed == nil or weedSystem:getMapHasWeed() == true
end

-- 209: the growth state a roller works a crop at: just sown, not yet up
-- (FSDensityMapUtil.updateRollerArea's first growth state filter).
TheContractorJobGeneration.ROLLING_GROWTH_STATE = 1

-- 209: a field due rolling: a crop just sown that needs it (the fruit
-- type's needsRolling, vanilla's default), not grass or a catch crop, and
-- not rolled already: a roller leaves roller lines on the ground
-- (FSDensityMapUtil.updateRollerArea), and so does a roll job's finish, so
-- a field just rolled was offered again while its crop was still at the
-- sown state. The roller level isn't read: vanilla's own farmers never set
-- it, so it only says "needs rolling" where a player's seeder went. The
-- job sets it at allocation (TCFieldPreparation).
function TheContractorJobGeneration.needsRolling(fieldState)
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
    if fruitType == nil or fruitType.needsRolling == false or fruitType:getIsCatchCrop() or
        TheContractorJobGeneration.isGrass(fruitType.index) then
        return false
    end
    if fieldState.groundType ~= nil and fieldState.groundType == FieldGroundType.ROLLER_LINES then
        return false
    end
    return fieldState.growthState == TheContractorJobGeneration.ROLLING_GROWTH_STATE
end

-- 209: whether a mulcher works this crop at this growth state and the
-- job's for it: harvested stubble or a withered crop of a crop that's
-- cultivated in (as vanilla's plough and cultivate contracts take, Plow/
-- CultivateMission.isAvailableForField: there's no vanilla mulch contract;
-- withered added 2026-12-19), or a catch crop anywhere a mulcher takes it.
-- Vanilla's mulcher (FSDensityMapUtil.updateMulcherArea) works states 2 to
-- the cut state, leaving the mulched state, so a growing cash crop would
-- be mulched too: never offered.
function TheContractorJobGeneration.isMulchable(fruitType, growthState)
    if fruitType == nil or growthState == nil or fruitType.isCultivationAllowed == false or fruitType.cutState == nil or
        TheContractorJobGeneration.isGrass(fruitType.index) then
        return false
    end
    if growthState == (fruitType.mulchedState or 0) then
        return false
    end
    if fruitType:getIsCatchCrop() then
        return growthState >= 2 and growthState <= fruitType.cutState
    end
    return growthState == fruitType.cutState or
        (fruitType.getIsWithered ~= nil and fruitType:getIsWithered(growthState))
end

-- The growth states a harvested crop is left at, as a set: its cut states,
-- and every state its harvest transitions go to (FruitTypeDesc's
-- harvestTransitions, which the cutting follows: FSDensityMapUtil.
-- cutFruitArea), as vanilla's map overlay reads them. A map's crop can send
-- a harvest to a state it doesn't mark cut (FS25_StMary_NE_RCS's feed corn
-- goes from harvestReady3 to "harvested", isCut false), so the cut states
-- alone would read a field harvested end to end as never cut.
function TheContractorJobGeneration.getHarvestedStates(fruitType)
    local states = {}
    if fruitType == nil then
        return states
    end
    for state in pairs(fruitType.cutStates or {}) do
        states[state] = true
    end
    for _, target in pairs(fruitType.harvestTransitions or {}) do
        if target ~= nil and target > 0 then
            states[target] = true
        end
    end
    return states
end

-- 209: whether a job's field is still one its type is offered for, the
-- job's own crop on it (endsIfFieldMovesOn). Reads the field afresh: its
-- cached state is only one sample, refreshed when vanilla's own passes run.
function TheContractorJobGeneration.isStillDue(job, field)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    if jobDef == nil or field == nil then
        return false
    end
    TCPrecisionFarming.updateFieldState(field)
    local fieldState = field:getFieldState()
    if fieldState == nil or not fieldState.isValid then
        return false
    end
    local fruitTypeIndex = job:getFruitTypeIndex()
    if fruitTypeIndex ~= nil and fieldState.fruitTypeIndex ~= fruitTypeIndex then
        return false
    end
    return TheContractorJobGeneration.isFieldEligible(field, jobDef)
end

-- 209: a field due mulching. As with rolling, the stubble-shred level isn't
-- read (vanilla's farmers never set it); the job sets it at allocation.
function TheContractorJobGeneration.needsMulching(fieldState)
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
    return TheContractorJobGeneration.isMulchable(fruitType, fieldState.growthState)
end

-- Grass by vanilla's own definition: what its mow contracts cut (grass),
-- plus meadow. 072's joyriders tear up and resow only this.
function TheContractorJobGeneration.isVanillaGrass(fruitTypeIndex)
    if fruitTypeIndex == FruitType.MEADOW and FruitType.MEADOW ~= nil then
        return true
    end
    local mowData = TheContractorJobGeneration.getMowMissionData()
    return mowData ~= nil and mowData.fruitTypeIndices[fruitTypeIndex] == true
end

-- 181: grass, vanilla's and a map's own (alfalfa, clover): mow, tedder and
-- bale work, never a harvest. Vanilla's grass, or a crop with grass
-- windrows (getGrassWindrows).
function TheContractorJobGeneration.isGrass(fruitTypeIndex)
    return TheContractorJobGeneration.isVanillaGrass(fruitTypeIndex) or
        TheContractorJobGeneration.getGrassWindrows(fruitTypeIndex) ~= nil
end

-- 181: fruitTypeIndex -> { fresh, dry } for the crops with grass windrows,
-- built from the converter tables once they're loaded, for the session.
local grassWindrows = nil

-- 181: a crop's grass windrows, { fresh, dry } fill type indices, or nil
-- if it has none. A crop has them when the map's mower turns it into a
-- windrow (the MOWER fruit type converter: fresh) that the map's tedder
-- dries into something else (the TEDDER fill type converter: dry), as
-- grass's GRASS_WINDROW into DRYGRASS_WINDROW, or a map's alfalfa into its
-- DRYALFALFA_WINDROW. Straw is never tedded into anything else, so a
-- cereal has none. FS25_MoistureSystem classes grass and hay by the same
-- tedder converter.
function TheContractorJobGeneration.getGrassWindrows(fruitTypeIndex)
    if fruitTypeIndex == nil then
        return nil
    end
    if grassWindrows == nil then
        local mower = g_fruitTypeManager.getConverterDataByName ~= nil and
            g_fruitTypeManager:getConverterDataByName("MOWER") or nil
        local tedder = g_fillTypeManager.getConverterDataByName ~= nil and
            g_fillTypeManager:getConverterDataByName("TEDDER") or nil
        if mower == nil or tedder == nil then
            return nil
        end
        local found = {}
        for index, conversion in pairs(mower) do
            local fresh = conversion.fillTypeIndex
            local drying = fresh ~= nil and tedder[fresh] or nil
            if drying ~= nil and drying.targetFillTypeIndex ~= nil and drying.targetFillTypeIndex ~= fresh then
                found[index] = { fresh = fresh, dry = drying.targetFillTypeIndex }
            end
        end
        grassWindrows = found
    end
    return grassWindrows[fruitTypeIndex]
end

-- The windrow a crop's baled from once it's cut, or nil: straw, grass's
-- hay (DRYGRASS_WINDROW, as BaleMission:setFruitType), and 181 a map's own
-- grass's dry windrow (getGrassWindrows).
function TheContractorJobGeneration.getBaleWindrowFillType(fruitTypeIndex)
    if fruitTypeIndex == nil then
        return nil
    end
    local grassWindrows = TheContractorJobGeneration.getGrassWindrows(fruitTypeIndex)
    if grassWindrows ~= nil then
        return grassWindrows.dry
    end
    if fruitTypeIndex == FruitType.GRASS then
        return FillType.DRYGRASS_WINDROW
    end
    return g_fruitTypeManager:getWindrowFillTypeIndexByFruitTypeIndex(fruitTypeIndex)
end

-- The table above is built again on the next ask (a new session's types).
function TheContractorJobGeneration.clearGrassWindrows()
    grassWindrows = nil
end

-- MowMission.isAvailableForField reads the mow fruit list its loadMapData
-- fills in - which never runs on a map with vanilla missions switched off
-- (map.missions#enabled). Filled in with loadMapData's own default then.
function TheContractorJobGeneration.getMowMissionData()
    local data = g_missionManager:getMissionTypeDataByName(MowMission.NAME)
    if data ~= nil and data.fruitTypeIndices == nil then
        data.fruitTypeIndices = {}
        if FruitType.GRASS ~= nil then
            data.fruitTypeIndices[FruitType.GRASS] = true
        end
    end
    return data
end

function TheContractorJobGeneration.isVanillaAvailable(field, jobDef)
    TheContractorJobGeneration.getMowMissionData()
    return jobDef.vanillaMission.isAvailableForField(field, nil) == true
end

-- The job's deadline as an absolute (monotonic) day — it's due by the end
-- of that day (024's miss check) — and, second, its ready day (132): the
-- first day work can start, which is when allocation's allowed. That's
-- today, or for a not-yet-ready harvest the crop's predicted ready date
-- (010).
--
--   earliest  today, or tomorrow if fewer than MIN_HOURS_LEFT_TODAY hours
--             remain; for a future harvest, its predicted ready day
--   desired   earliest plus random slack by the month's length
--             (rollDesiredDay); with sameMonth (072's urgent jobs) always
--             0..MAX_EXTRA_DAYS, and no later than the current month's
--             last day, unless earliest is already past it (too late on
--             the month's last day)
--   deadline  the last day from the start of the work window up to
--             `desired` on which the job is still doable, walking forward
--             and stopping at the first day it isn't (isDoableOnDay)
--
-- Returns nil if the job isn't doable through `earliest` — better no offer
-- than one that expires a few hours after it arrives. The ready day is the
-- start of the work window, not `earliest`: that's only the offer's
-- courtesy of a full day, not a limit on when work can begin.
function TheContractorJobGeneration:getDeadlineDay(field, jobDef, sameMonth)
    local workStartDay, earliest = self:getWorkWindowStart(field, jobDef)
    if workStartDay == nil then
        return nil
    end

    local environment = g_currentMission.environment
    local desired
    if sameMonth then
        local monthEnd = environment.currentMonotonicDay + environment.daysPerPeriod - environment.currentDayInPeriod
        desired = earliest + math.random(0, TheContractorJobGeneration.MAX_EXTRA_DAYS)
        desired = math.max(earliest, math.min(desired, monthEnd))
    else
        desired = TheContractorJobGeneration.rollDesiredDay(workStartDay, earliest, environment.daysPerPeriod)
    end
    desired = TheContractorJobGeneration.capToMonth(jobDef, desired)

    local lastDoable = self:getLastDoableDay(field, jobDef, workStartDay, desired)
    if lastDoable == nil or lastDoable < earliest then
        return nil
    end
    return lastDoable, workStartDay
end

-- 283: the least and most days of slack an unhurried job gets past its
-- earliest day, by the month's length (see the deadline constants).
function TheContractorJobGeneration.getSlackRange(daysPerPeriod)
    if daysPerPeriod < TheContractorJobGeneration.MIN_DAYS_FOR_LONG_SLACK then
        return 0, TheContractorJobGeneration.MAX_EXTRA_DAYS
    end
    local least = TheContractorQuotes.getShortDeadlineDays(daysPerPeriod) + 1
    local most = math.floor(daysPerPeriod * TheContractorJobGeneration.LONG_SLACK_SHARE) + 1
    return least, math.max(least, most)
end

-- 283: the day a customer would like the job done by, before the crop and
-- season trim it. A rush job counts from the work window's start, not
-- `earliest`, so a late-in-the-day offer still falls within what's urgent.
function TheContractorJobGeneration.rollDesiredDay(workStartDay, earliest, daysPerPeriod)
    if daysPerPeriod >= TheContractorJobGeneration.MIN_DAYS_FOR_LONG_SLACK and
            math.random(1, 100) <= TheContractorJobGeneration.RUSH_CHANCE * 100 then
        return math.max(earliest,
            workStartDay + math.random(0, TheContractorQuotes.getShortDeadlineDays(daysPerPeriod)))
    end
    return earliest + math.random(TheContractorJobGeneration.getSlackRange(daysPerPeriod))
end

-- An offer's last day, brought back to the current month's last for a job
-- type due within it (offerWithinMonth).
function TheContractorJobGeneration.capToMonth(jobDef, day)
    if not jobDef.offerWithinMonth then
        return day
    end
    local today = g_currentMission.environment.currentMonotonicDay
    while day > today and TCCalendar.getDayInfo(day) ~= TCCalendar.getPeriodIndex() do
        day = day - 1
    end
    return day
end

-- getDeadlineDay's work window start and earliest day (see there): today,
-- or for a harvest whose crop isn't ready yet its predicted ready day. Nil
-- if that crop's ready day can't be predicted.
function TheContractorJobGeneration:getWorkWindowStart(field, jobDef)
    local environment = g_currentMission.environment
    local today = environment.currentMonotonicDay

    local workStartDay = today
    local earliest = today
    if 24 - environment.currentHour < TheContractorJobGeneration.MIN_HOURS_LEFT_TODAY then
        earliest = today + 1
    end

    if jobDef.cropDependent then
        local fieldState = field:getFieldState()
        local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
        if fruitType == nil or not TCCropPrediction.isHarvestReadyState(fruitType, fieldState.growthState) then
            local prediction = TCCropPrediction.getEstimatedHarvestReadyDate(field)
            if prediction == nil then
                return nil
            end
            workStartDay = prediction.absoluteDay
            earliest = math.max(earliest, workStartDay)
        end
    end
    return workStartDay, earliest
end

-- The last day from fromDay to toDay the job is doable on every day up to
-- (isDoableOnDay), or nil if it isn't on fromDay. fruitTypeIndex: a sow
-- job's own crop (203's own-field jobs), in place of the field's plan.
function TheContractorJobGeneration:getLastDoableDay(field, jobDef, fromDay, toDay, fruitTypeIndex)
    local lastDoable = nil
    for day = fromDay, toDay do
        if not self:isDoableOnDay(field, jobDef, day, fruitTypeIndex) then
            break
        end
        lastDoable = day
    end
    return lastDoable
end

-- 277: the winter months (their place in the season, 1 to 3) each of our
-- own tillage season rules is out for.
TheContractorJobGeneration.FROZEN_PERIODS = {
    notFrozen = { true, true, true },
    notFrozenAfterEarlyWinter = { false, true, true },
}

-- 277: whether this save's winters freeze the ground, as the player sees
-- it: seasonal growth on (without it crops are sown and harvested all year,
-- and need the tillage between), the visuals not locked to another season,
-- and a map whose winter weather has snow (a tropical one's may not).
function TheContractorJobGeneration.hasFrozenWinters()
    local environment = g_currentMission.environment
    if GrowthMode == nil or g_currentMission.missionInfo.growthMode ~= GrowthMode.SEASONAL then
        return false
    end
    if environment.visualPeriodLocked and environment.currentVisualSeason ~= Season.WINTER then
        return false
    end
    local weather = environment.weather
    local winterWeather = weather ~= nil and weather.typeToWeatherObject ~= nil and
        weather.typeToWeatherObject[Season.WINTER] or nil
    return winterWeather ~= nil and winterWeather[WeatherType.SNOW] ~= nil
end

-- 277: whether the ground's frozen for a job type's tillage on a day, by
-- the month and never the temperature: a deadline's set days ahead.
function TheContractorJobGeneration.isFrozenOut(jobDef, day)
    local frozenPeriods = TheContractorJobGeneration.FROZEN_PERIODS[jobDef.seasonRule]
    if frozenPeriods == nil or not TheContractorJobGeneration.hasFrozenWinters() or
            TCCalendar.getSeasonAtDay(day) ~= Season.WINTER then
        return false
    end
    return frozenPeriods[(TCCalendar.getPeriodFromDay(day) - 1) % 3 + 1]
end

-- Whether the job could still be carried out on a given absolute day, as
-- far as we can predict from here: harvest needs the crop harvest-ready
-- that day (010's growth walk — not withered or regrown past it); sow
-- needs the field's planned crop (vanilla's NPC plan, same thing
-- SowMission checks) still plantable in that day's period, when there is
-- one; everything else has vanilla's seasonal cut-off (seasonRule) applied
-- to that day's season/period, and plow/cultivate isFrozenOut's.
-- fruitTypeIndex: the crop a sow job sows when it isn't the field's plan
-- (203: the farm's own field, the player's pick).
function TheContractorJobGeneration:isDoableOnDay(field, jobDef, day, fruitTypeIndex)
    if jobDef.cropDependent then
        return TCCropPrediction.isHarvestReadyOnDay(field, day)
    end
    -- 275: once it's ripe the header still cuts it.
    if jobDef.forageHarvest then
        return TCCropPrediction.isHarvestReadyOnDay(field, day, TheContractorJobGeneration.isForageCuttable)
    end

    if jobDef.withinMonth and TCCalendar.getDayInfo(day) ~= TCCalendar.getPeriodIndex() then
        return false
    end

    if TheContractorJobGeneration.FROZEN_PERIODS[jobDef.seasonRule] ~= nil then
        if TheContractorJobGeneration.isFrozenOut(jobDef, day) then
            return false
        end
    elseif jobDef.seasonRule ~= nil then
        if TCCalendar.getSeasonAtDay(day) == Season.WINTER then
            return false
        end
        local period = TCCalendar.getPeriodFromDay(day)
        if jobDef.seasonRule == "noWinterOrEarlySpring" and
            (period == SeasonPeriod.EARLY_SPRING or period == SeasonPeriod.MID_SPRING) then
            return false
        end
    end

    if jobDef.implementSpec == "spec_sowingMachine" then
        local plannedFruitTypeIndex = fruitTypeIndex or field:getPlannedFruitTypeIndex()
        if plannedFruitTypeIndex ~= nil and plannedFruitTypeIndex ~= FruitType.UNKNOWN then
            local fruitType = g_fruitTypeManager:getFruitTypeByIndex(plannedFruitTypeIndex)
            if fruitType ~= nil then
                return fruitType:getIsPlantableInPeriod(g_currentMission.missionInfo.growthMode,
                    TCCalendar.getPeriodFromDay(day))
            end
        end
    end

    return true
end

-- The work's worth before anything about the contractor: vanilla's own
-- AbstractFieldMission:getReward formula (rewardPerHa * areaHa * (1.3 - 0.1
-- * economicDifficulty)). A straw delivery (067) swaps rewardPerHa * areaHa
-- for getStrawDeliveryReward to its deliveryStation, and a job paid per
-- piece (075's rewardPerItem) rewardPerItem * itemCount. 204's posted jobs
-- are priced from it too (TCOwnJobPosting.getSuggestedPriceFor).
function TheContractorJobGeneration.getBasePrice(field, jobDef, deliveryStation, itemCount)
    local difficultyMultiplier = 1.3 - 0.1 * g_currentMission.missionInfo.economicDifficulty
    local reward
    if jobDef.rewardPerItem ~= nil then
        reward = jobDef.rewardPerItem * (itemCount or 0)
    elseif jobDef.deliveryOnly then
        reward = TheContractorJobGeneration.getStrawDeliveryReward(field, deliveryStation)
    else
        reward = TheContractorJobGeneration.getRewardPerHa(jobDef) * (field:getAreaHa() or 1)
    end
    return reward * difficultyMultiplier
end

-- The going rate (214): base price (getBasePrice), then layers in required
-- skill and a small random spread (see the pricing constants above). farmId
-- is unused since 214 took reputation out.
function TheContractorJobGeneration:estimatePrice(field, jobDef, farmId, requiredSkillLevel, deliveryStation,
                                                  itemCount)
    local basePrice = TheContractorJobGeneration.getBasePrice(field, jobDef, deliveryStation, itemCount)

    local skillMultiplier = 1 + (requiredSkillLevel - 1) * TheContractorJobGeneration.SKILL_PRICE_PREMIUM

    local randomMultiplier = TheContractorJobGeneration.MIN_PRICE_VARIANCE +
        math.random() * (TheContractorJobGeneration.MAX_PRICE_VARIANCE - TheContractorJobGeneration.MIN_PRICE_VARIANCE)

    local payMultiplier = g_currentMission.TheContractor.Settings:getJobPayMultiplier()

    return math.floor(basePrice * skillMultiplier * randomMultiplier * payMultiplier)
end

-- The job type's rewardPerHa, or for bale wrap (paid per bale in vanilla,
-- BaleWrapMission:getReward) vanilla's 1/ha base plus rewardPerBale times
-- the bales a hectare of grass makes (BaleWrapMission.tryGenerateMission's
-- own bale count) in BALE_WRAP_PRICING_BALE-sized bales.
function TheContractorJobGeneration.getRewardPerHa(jobDef)
    if jobDef.rewardPerBale == nil then
        return jobDef.rewardPerHa
    end

    local bale = TheContractorJobGeneration.BALE_WRAP_PRICING_BALE
    local grass = g_fruitTypeManager:getFruitTypeByIndex(FruitType.GRASS)
    local baleIndex = g_baleManager:getBaleIndex(FillType.GRASS_WINDROW, bale.isRoundbale, bale.width, 0, 0,
        bale.diameter)
    local capacity = baleIndex ~= nil and g_baleManager:getBaleCapacityByBaleIndex(baleIndex, FillType.GRASS_WINDROW)
        or nil
    if grass == nil or capacity == nil or capacity <= 0 then
        return jobDef.rewardPerBale
    end
    return 1 + jobDef.rewardPerBale * MathUtil.haToSqm(1) * grass.literPerSqm / capacity
end

-- How many straw bales the field's crop makes, in the bales a straw
-- delivery lays out (TCFieldPreparation.getStrawBaleIndex) - the same
-- whole-bales sum the spawn does. 0 if there's no such bale.
function TheContractorJobGeneration.estimateStrawBales(field)
    local fieldState = field:getFieldState()
    local fruitType = fieldState ~= nil and g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex) or nil
    local baleIndex = TCFieldPreparation.getStrawBaleIndex()
    local capacity = baleIndex ~= nil and g_baleManager:getBaleCapacityByBaleIndex(baleIndex, FillType.STRAW) or 0
    if fruitType == nil or capacity <= 0 then
        return 0
    end
    local liters = MathUtil.haToSqm(field:getAreaHa() or 0) * (fruitType.windrowLiterPerSqm or fruitType.literPerSqm)
    return math.floor(liters / capacity)
end

-- 067: TransportMission.calculateReward's shape - see the STRAW_DELIVERY_*
-- constants. Distance is field centre to the station.
function TheContractorJobGeneration.getStrawDeliveryReward(field, deliveryStation)
    local bales = TheContractorJobGeneration.estimateStrawBales(field)
    local distance = 0
    if deliveryStation ~= nil and deliveryStation.rootNode ~= nil then
        local fieldX, fieldZ = field:getCenterOfFieldWorldPosition()
        local stationX, _, stationZ = getWorldTranslation(deliveryStation.rootNode)
        distance = MathUtil.vector2Length(stationX - fieldX, stationZ - fieldZ)
    end
    local loads = math.ceil(bales / TheContractorJobGeneration.STRAW_DELIVERY_BALES_PER_LOAD)
    return bales * TheContractorJobGeneration.STRAW_DELIVERY_REWARD_PER_BALE +
        loads * distance * TheContractorJobGeneration.STRAW_DELIVERY_REWARD_PER_METER
end

-- Completion reputation per hectare (see JOB_TYPES' reputationPerHa).
function TheContractorJobGeneration.getReputationPerHa(jobDef)
    return jobDef.reputationPerHa or
        TheContractorJobGeneration.getRewardPerHa(jobDef) * TheContractorJobGeneration.REPUTATION_PER_REWARD
end

-- Flags (doesn't filter, per Q15) whether the farm currently owns
-- equipment able to fulfill a job of this type (and, for harvest, this
-- crop) — see TCEquipmentClass.getMissingEquipment. Ownership only, not
-- whether it's free right now: that's allocation's (018) concern.
function TheContractorJobGeneration:canFulfill(farmId, jobDef, fruitTypeIndex)
    return #TCEquipmentClass.getMissingEquipment(TheContractorJobGeneration.getFarmVehicles(farmId), jobDef,
        fruitTypeIndex) == 0
end

function TheContractorJobGeneration.getFarmVehicles(farmId)
    local result = {}
    for _, vehicle in ipairs(g_currentMission.vehicleSystem.vehicles) do
        -- 100: not a customer's machine in a repair zone.
        if vehicle.getOwnerFarmId ~= nil and vehicle:getOwnerFarmId() == farmId and
                not (TheContractorRepairContracts ~= nil and TheContractorRepairContracts.isContractVehicle(vehicle)) then
            table.insert(result, vehicle)
        end
    end
    return result
end

-- 025 investigation aid (not a smoothing mechanism): a dry run of what
-- tryGenerateJob would see for each job type right now — how many fields
-- qualify (getCandidateFields), how many of those also resolve a workable
-- deadline (the rest — unpredictable or too-short harvest window, sow crop
-- out of season — are dropped and re-picked past, 033), and how many of
-- those the farm could fulfill (getFulfillableFields). A type is offered
-- only with a datable field; it's in pickJobType's fulfillable share only
-- with a fulfillable datable one. Drives the tcJob availability console
-- command.
function TheContractorJobGeneration:getAvailabilitySnapshot(farmId)
    TheContractorJobGeneration.refreshFieldStates()
    local snapshot = {}
    local vehicles = TheContractorJobGeneration.getFarmVehicles(farmId)

    for _, jobType in ipairs(TheContractorJobGeneration.JOB_TYPE_KEYS) do
        local jobDef = TheContractorJobGeneration.JOB_TYPES[jobType]
        local candidates = self:getCandidateFields(farmId, jobDef)

        local datableFields = {}
        for _, field in ipairs(candidates) do
            if self:getDeadlineDay(field, jobDef) ~= nil then
                table.insert(datableFields, field)
            end
        end

        table.insert(snapshot, {
            jobType = jobType,
            isWanted = TheContractorJobGeneration.isTypeWanted(farmId, jobType),
            candidates = #candidates,
            datable = #datableFields,
            fulfillable = #TheContractorJobGeneration.getFulfillableFields(vehicles, jobDef, datableFields),
        })
    end

    return snapshot
end

-- Console commands (tcJob - see TCConsole) ---------------------------------------------

-- The job types the console takes: generated ones, then 100's bay kinds.
function TheContractorJobGeneration.getConsoleJobTypesText()
    return table.concat(TheContractorJobGeneration.JOB_TYPE_KEYS, ", ") .. ", " ..
        table.concat(TheContractorRepairContracts.CONSOLE_OFFER_KINDS, ", ") .. " (ADS)"
end

function TheContractorJobGeneration.registerConsoleCommands()
    TCConsole.registerHint("jobType", TheContractorJobGeneration.getConsoleJobTypesText)
    TCConsole.registerHint("fieldId", "a field's number, as the map shows it")

    TCConsole.register("job", "types", {
        description = "The job types tcJob offer and tcJob create take",
        serverOnly = false,
        run = function()
            return "Job types: " .. TheContractorJobGeneration.getConsoleJobTypesText()
        end,
    })

    -- Forces one generation hit for a single job type (tryGenerateJob's
    -- onlyJobType): a real offer on a real field, priced and dated by the
    -- same rules as the hourly roll, so it's safe for testing and for
    -- scripting a storyline. Jobs broadcasts the new job itself. Fails only
    -- when no field qualifies for the type right now, or none that does has
    -- a workable deadline.
    -- `repair`, `maintenance` and `parts` (100) go to RepairContracts
    -- instead: a customer's machine sent to a repair zone bay, with an
    -- optional severity.
    TCConsole.register("job", "offer", {
        args = "<jobType> [severity 1-3]",
        description = "Offer your farm a real job of that type now (severity only for repair, maintenance and parts)",
        run = function(farmId, args)
            local tc = g_currentMission.TheContractor
            local typeList = TheContractorJobGeneration.getConsoleJobTypesText()
            if args[1] == nil then
                return false
            end
            local repairKind = TheContractorRepairContracts.findConsoleOfferKind(args[1])
            local jobType = TheContractorJobGeneration.findJobType(args[1])
            if jobType == nil and repairKind == nil then
                return string.format("Unknown job type '%s'. Job types: %s", args[1], typeList)
            end
            if not tc.Company:hasCompany(farmId) then
                return string.format("Error: farm %d has no company yet", farmId)
            end
            if repairKind ~= nil then
                return TheContractorRepairContracts.consoleOffer(farmId, repairKind, args[2])
            end

            local job = tc.JobGeneration:tryGenerateJob(farmId, jobType)
            if job ~= nil then
                return string.format("Offered %s job %d on field %s to farm %d (%s, due period %d day %d, skill %d%s)",
                    jobType, job.id, TCFieldIds.getName(job.fieldId), farmId, g_i18n:formatMoney(job:getPrice(), 0, true, true),
                    job.targetPeriod, job.targetDayInPeriod, job.requiredSkillLevel,
                    job.equipmentAvailable and "" or ", farm lacks the equipment")
            end

            local jobDef = TheContractorJobGeneration.JOB_TYPES[jobType]
            local typeRejection = TheContractorJobGeneration.getTypeRejection(farmId, jobDef)
            if typeRejection ~= nil then
                return string.format("No %s job possible: %s", jobType,
                    TheContractorJobGeneration.TYPE_REJECTION_TEXTS[typeRejection])
            end
            local candidates = #tc.JobGeneration:getCandidateFields(farmId, jobDef)
            if candidates == 0 then
                return string.format("No %s job possible right now: no field the farm doesn't own qualifies for it",
                    jobType)
            end
            return string.format("No %s job possible right now: %d field(s) qualify, but none has a workable deadline (crop not ready/predictable in time, or out of season)",
                jobType, candidates)
        end,
    })

    -- 025 investigation aid: what the hourly generator could offer this farm
    -- right now, per job type. Read-only, but server-only because field
    -- state and generation both live there.
    TCConsole.register("job", "availability", {
        description = "Dry run: which job types have fields and dates available right now",
        run = function(farmId, args)
            local jobGeneration = g_currentMission.TheContractor.JobGeneration
            local environment = g_currentMission.environment
            local hourlyChance = jobGeneration:getHourlyChance(farmId)
            local rollsPerPeriod = 24 * environment.daysPerPeriod

            local snapshot = jobGeneration:getAvailabilitySnapshot(farmId)
            local datableTypes, fulfillableTypes = 0, 0
            for _, entry in ipairs(snapshot) do
                if entry.isWanted and entry.datable > 0 then
                    datableTypes = datableTypes + 1
                end
                if entry.isWanted and entry.fulfillable > 0 then
                    fulfillableTypes = fulfillableTypes + 1
                end
            end

            local hitsPerPeriod = hourlyChance * rollsPerPeriod
            local split
            if datableTypes == 0 then
                split = "no job type has a datable field - every hit is wasted"
            elseif fulfillableTypes == 0 then
                split = string.format("nothing fulfillable - split evenly across the %d types with datable fields",
                    datableTypes)
            else
                local share = TheContractorJobGeneration.FULFILLABLE_TYPE_SHARE
                split = string.format("%d%% evenly across the %d fulfillable types, %d%% across all %d types with datable fields; ~%.1f fulfillable offers per period",
                    math.floor(share * 100 + 0.5), fulfillableTypes, math.floor((1 - share) * 100 + 0.5), datableTypes,
                    hitsPerPeriod * (share + (1 - share) * fulfillableTypes / datableTypes))
            end

            local lines = {
                string.format("Farm %d, period %d day %d: hourly chance %.4f, ~%.1f generation hits per period (%s)",
                    farmId, environment.currentPeriod, environment.currentDayInPeriod, hourlyChance, hitsPerPeriod,
                    split),
            }
            for _, entry in ipairs(snapshot) do
                table.insert(lines, string.format("  %-13s eligible fields %3d, with target date %3d, fulfillable %3d%s",
                    entry.jobType, entry.candidates, entry.datable, entry.fulfillable,
                    entry.isWanted and "" or " (turned off by your company)"))
            end
            return table.concat(lines, "\n")
        end,
    })
end
