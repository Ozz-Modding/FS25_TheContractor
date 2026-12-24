-- Animals in farmers' yards (239, from 238's spike). A farmer's barns have
-- animals walking in them, and their troughs, water and straw are full.
-- The animals are only for looking at: the barn's own herd (its cluster
-- system) stays empty, so nothing eats, makes pallets or goes with the
-- land, and the barn's visual husbandry (vanilla's AnimalClusterHusbandry,
-- which RealisticLivestock replaces) is never touched. Each barn gets an
-- engine husbandry of our own on its navigation mesh (createAnimalHusbandry
-- with the animal type's config, as vanilla's and RL's are made), with
-- animals added by their subtype's model for their age
-- (AnimalSystem:getVisualByAge, which RL's subtypes fill in as the game's
-- do) once it's ready, and told the time of day every frame. RL's API
-- would refuse a real herd anyway: a map's unowned barns are farm 15's
-- (AccessHandler.NOBODY).
--
-- The herd is picked the same on every machine, from synced state only
-- (as 114's standing spots, never math.random): the yard's farmer, the
-- barn's position (rounded) and a purpose, mixed as TCYardFarmers.hashSpot
-- does. A successor (128) has a new id, so re-rolls it.
--
-- Shown on each machine only while its camera is near the yard (engine
-- husbandries cost frame rate), and only with this machine's
-- showFarmerAnimals setting on. All local: nothing saved or synced.
--
-- The server fills each held yard's barns for real, as their owner (addFood
-- and the barn's unloading station, as a player's barn is fed): once a
-- session for each yard and farmer, so after a load and when a farmer takes
-- a yard. With the herd empty nothing eats, drinks or treads the straw, so
-- it stays full, and vanilla saves and syncs it. A player buying the
-- farmland gets none of it: the server empties the barn
-- (Farmers:onFarmlandOwnerChanged), since until then nobody but us could
-- fill it.

TheContractorYardHerds = {}

-- Metres from the yard's middle: shown inside SHOW_DISTANCE, taken away
-- past HIDE_DISTANCE, so it doesn't flicker at the edge.
TheContractorYardHerds.SHOW_DISTANCE = 300
TheContractorYardHerds.HIDE_DISTANCE = 350
-- ms between distance checks, and between rebuilding the plan (which
-- yards are held and each barn's herd: a yard detection).
TheContractorYardHerds.CHECK_INTERVAL = 1000
TheContractorYardHerds.PLAN_INTERVAL = 5000
-- Without the barn's own cap on animals drawn.
TheContractorYardHerds.DEFAULT_VISUAL_CAP = 16
-- The fill level our feeding places are given (any above nothing draws
-- the animals to them).
TheContractorYardHerds.FEEDING_PLACE_LEVEL = 1000
-- Months old: grown, and young.
TheContractorYardHerds.GROWN_AGE = 24
TheContractorYardHerds.YOUNG_AGE = 3
-- The share of a herd that's young, where the subtype has a young model:
-- between these percentages, by the hash.
TheContractorYardHerds.YOUNG_MIN_PERCENT = 10
TheContractorYardHerds.YOUNG_MAX_PERCENT = 25

-- shown[placeable] = { placeable, farmlandId, key, husbandryId, pending = {
-- { visualIndex, variation } } or nil, animalIds, feedingPlaces, herd }
TheContractorYardHerds.shown = {}
-- Server: filledFor[farmlandId] = the farmer id its barns were filled for
-- this session.
TheContractorYardHerds.filledFor = {}
TheContractorYardHerds.loggedNoMesh = {}
TheContractorYardHerds.plan = nil
TheContractorYardHerds.planTimer = 0
TheContractorYardHerds.checkTimer = 0

-- loadMap: a new session's (the last one's were taken away at deleteMap).
function TheContractorYardHerds.reset()
    TheContractorYardHerds.shown = {}
    TheContractorYardHerds.filledFor = {}
    TheContractorYardHerds.loggedNoMesh = {}
    TheContractorYardHerds.plan = nil
    TheContractorYardHerds.planTimer = 0
    TheContractorYardHerds.checkTimer = 0
end

local function getDistance(dx, dz)
    return math.sqrt(dx * dx + dz * dz)
end

local function getPlaceableName(placeable)
    local name = placeable.getName ~= nil and placeable:getName() or nil
    return tostring(name or "?")
end

-- The herd pick's hash for a barn (pure): the farmer, the barn's position
-- rounded to the metre (never its index in a list, which can differ between
-- machines) and a purpose, mixed.
function TheContractorYardHerds.hash(farmerId, x, z, purpose)
    return TCIdleStaff.mixedHash(string.format("herd|%s|%d|%d|%d", purpose, farmerId, math.floor(x + 0.5),
        math.floor(z + 0.5)))
end

-- Whether a building is a barn that can show a herd: the animals spec, a
-- navigation mesh and its animal type's config. A barn with none is
-- logged once.
function TheContractorYardHerds.isUsableBarn(placeable)
    local spec = placeable.spec_husbandryAnimals
    if spec == nil then
        return false
    end
    if spec.navigationMesh == nil or spec.animalType == nil or spec.animalType.configFilename == nil then
        if not TheContractorYardHerds.loggedNoMesh[placeable] then
            TheContractorYardHerds.loggedNoMesh[placeable] = true
            TCLog.info("TheContractor: %s has no navigation mesh or animal config, so no animals shown in it",
                getPlaceableName(placeable))
        end
        return false
    end
    return true
end

-- A yard's buildings that keep animals (the animals spec), usable or not.
function TheContractorYardHerds.getAnimalBuildings(yard)
    local buildings = {}
    local group = yard ~= nil and yard.group or nil
    for _, building in ipairs(group ~= nil and group.buildings or {}) do
        local placeable = building.placeable
        if placeable ~= nil and not placeable.isDeleted and placeable.spec_husbandryAnimals ~= nil then
            table.insert(buildings, placeable)
        end
    end
    return buildings
end

-- How many the game would draw in the barn (its visual cap, which vanilla
-- sets from the graphics setting), never more than it holds.
function TheContractorYardHerds.getCount(placeable)
    local spec = placeable.spec_husbandryAnimals
    local cap = spec.maxNumVisualAnimals or TheContractorYardHerds.DEFAULT_VISUAL_CAP
    local most = placeable.getMaxNumOfAnimals ~= nil and placeable:getMaxNumOfAnimals() or cap
    return math.max(math.min(cap, most), 1)
end

-- The barn's subtypes with a grown model, in the animal system's order
-- (the same on every machine).
local function getShowableSubTypes(animalSystem, animalType)
    local subTypes = {}
    for _, subTypeIndex in ipairs(animalType ~= nil and animalType.subTypes or {}) do
        local subType = animalSystem:getSubTypeByIndex(subTypeIndex)
        local visual = animalSystem:getVisualByAge(subTypeIndex, TheContractorYardHerds.GROWN_AGE)
        if subType ~= nil and visual ~= nil and visual.visualAnimalIndex ~= nil then
            table.insert(subTypes, subTypeIndex)
        end
    end
    return subTypes
end

-- A barn's herd for a farmer (pure, the same on every machine): {
-- subTypeIndex, subTypeName, count, youngCount, animals = { { visualIndex
-- (the engine's, 0-based), variation (a coat, or nil), young } } }, or nil
-- when none of its subtypes has a model. count: how many to show.
function TheContractorYardHerds.pickHerd(animalSystem, placeable, farmerId, count)
    local x, _, z = placeable:getPosition()
    local subTypes = getShowableSubTypes(animalSystem, placeable.spec_husbandryAnimals.animalType)
    if #subTypes == 0 then
        return nil
    end
    local H = TheContractorYardHerds
    local subTypeIndex = subTypes[H.hash(farmerId, x, z, "subtype") % #subTypes + 1]
    local grown = animalSystem:getVisualByAge(subTypeIndex, H.GROWN_AGE)
    local young = animalSystem:getVisualByAge(subTypeIndex, H.YOUNG_AGE)
    if young ~= nil and (young.visualAnimalIndex == nil or young.visualAnimalIndex == grown.visualAnimalIndex) then
        young = nil
    end
    local youngCount = 0
    if young ~= nil then
        local spread = H.YOUNG_MAX_PERCENT - H.YOUNG_MIN_PERCENT + 1
        local percent = H.YOUNG_MIN_PERCENT + H.hash(farmerId, x, z, "young") % spread
        youngCount = math.floor(count * percent / 100)
    end
    local coatStart = H.hash(farmerId, x, z, "coat")
    local animals = {}
    for i = 1, count do
        local isYoung = i <= youngCount
        local visual = isYoung and young or grown
        local variations = visual.visualAnimal ~= nil and visual.visualAnimal.variations or {}
        local variation = #variations > 1 and variations[(coatStart + i - 1) % #variations + 1] or nil
        table.insert(animals, { visualIndex = visual.visualAnimalIndex - 1, variation = variation, young = isYoung })
    end
    local subType = animalSystem:getSubTypeByIndex(subTypeIndex)
    return { subTypeIndex = subTypeIndex, subTypeName = subType.name, count = count, youngCount = youngCount,
        animals = animals }
end

-- The yards a farmer holds (110's yardFarmlandId) on land no player owns,
-- each with its usable barns and their herds, on the live map: { {
-- farmlandId, farmerId, x, z, barns = { { placeable, herd } }, buildings
-- (every animal building) } }, by farmland.
function TheContractorYardHerds.buildPlan()
    local tc = g_currentMission.TheContractor
    local plan = {}
    if tc == nil or tc.Yards == nil or tc.Farmers == nil then
        return plan
    end
    local holders = {}
    for _, farmer in ipairs(tc.Farmers:getFarmers()) do
        if farmer.yardFarmlandId ~= nil then
            holders[farmer.yardFarmlandId] = farmer.id
        end
    end
    local animalSystem = g_currentMission.animalSystem
    for _, yard in ipairs((tc.Yards:getYards())) do
        local farmerId = holders[yard.farmlandId]
        if farmerId ~= nil and g_farmlandManager:getFarmlandOwner(yard.farmlandId) == FarmlandManager.NO_OWNER_FARM_ID then
            local entry = { farmlandId = yard.farmlandId, farmerId = farmerId, x = yard.x or 0, z = yard.z or 0,
                barns = {}, buildings = TheContractorYardHerds.getAnimalBuildings(yard) }
            for _, placeable in ipairs(entry.buildings) do
                if animalSystem ~= nil and TheContractorYardHerds.isUsableBarn(placeable) then
                    local herd = TheContractorYardHerds.pickHerd(animalSystem, placeable, farmerId,
                        TheContractorYardHerds.getCount(placeable))
                    if herd ~= nil then
                        table.insert(entry.barns, { placeable = placeable, herd = herd })
                    end
                end
            end
            table.insert(plan, entry)
        end
    end
    table.sort(plan, function(a, b)
        return a.farmlandId < b.farmlandId
    end)
    return plan
end

function TheContractorYardHerds.getPlan()
    if TheContractorYardHerds.plan == nil then
        TheContractorYardHerds.plan = TheContractorYardHerds.buildPlan()
    end
    return TheContractorYardHerds.plan
end

-- The plan's entry for a farmland, or nil when no farmer holds a yard there.
function TheContractorYardHerds.getYardEntry(farmlandId)
    for _, entry in ipairs(TheContractorYardHerds.getPlan()) do
        if entry.farmlandId == farmlandId then
            return entry
        end
    end
    return nil
end

-- 253: the kinds of animal a farmer keeps on a yard, on any machine: a set
-- of upper case animal type names (COW), empty when the yard has no herd.
function TheContractorYardHerds.getAnimalTypes(farmlandId)
    local entry = TheContractorYardHerds.getYardEntry(farmlandId)
    local types = {}
    for _, barn in ipairs(entry ~= nil and entry.barns or {}) do
        local animalType = barn.placeable.spec_husbandryAnimals.animalType
        if animalType.name ~= nil then
            types[string.upper(animalType.name)] = true
        end
    end
    return types
end

-- What the farmer's herds on a yard make (237), on any machine, whatever's
-- shown: the pallet fill types (sorted, each once) and the milk fill types,
-- read from each barn's picked subtype (subType.output), never names or
-- 232's makes. nil, nil when the yard has no herd (no farmer, or no barn
-- with a navigation mesh): 237 falls back to 232's makes then.
function TheContractorYardHerds.getProducts(farmlandId)
    local entry = TheContractorYardHerds.getYardEntry(farmlandId)
    if entry == nil or #entry.barns == 0 then
        return nil, nil
    end
    local animalSystem = g_currentMission.animalSystem
    local pallets, milk, seen = {}, {}, {}
    local function add(list, fillType)
        if fillType ~= nil and not seen[fillType] then
            seen[fillType] = true
            table.insert(list, fillType)
        end
    end
    for _, barn in ipairs(entry.barns) do
        local subType = animalSystem:getSubTypeByIndex(barn.herd.subTypeIndex)
        local output = subType ~= nil and subType.output or nil
        if output ~= nil then
            add(pallets, output.pallets ~= nil and output.pallets.fillType or nil)
            add(milk, output.milk ~= nil and output.milk.fillType or nil)
        end
    end
    table.sort(pallets)
    table.sort(milk)
    return pallets, milk
end

-- Filling and emptying (server) -----------------------------------------------

-- Fills a barn's trough (an equal share of what's free for each of its
-- animals' food groups, the first type of each it takes, so a mixed
-- trough), its water (unless piped) and its straw, as its owner, topping
-- up what's there. Returns what went in: { food = { [fillTypeIndex] =
-- litres }, water, straw }.
function TheContractorYardHerds.fill(placeable)
    local added = { food = {}, water = 0, straw = 0 }
    local food = placeable.spec_husbandryFood
    if food ~= nil and placeable.addFood ~= nil and food.supportedFillTypes ~= nil then
        local animalFood = g_currentMission.animalFoodSystem:getAnimalFood(food.animalTypeIndex)
        local groups = animalFood ~= nil and animalFood.groups or {}
        local free = placeable:getFoodCapacity() - placeable:getTotalFood()
        local share = #groups > 0 and free / #groups or 0
        for _, foodGroup in ipairs(groups) do
            for _, fillTypeIndex in ipairs(foodGroup.fillTypes or {}) do
                if food.supportedFillTypes[fillTypeIndex] then
                    if share > 0 then
                        added.food[fillTypeIndex] = placeable:addFood(placeable:getOwnerFarmId(), share,
                            fillTypeIndex, nil, ToolType.UNDEFINED, nil)
                    end
                    break
                end
            end
        end
    end
    local function fillStation(fillTypeIndex)
        local free = placeable:getHusbandryFreeCapacity(fillTypeIndex)
        if free <= 0 then
            return 0
        end
        return placeable:addHusbandryFillLevelFromTool(nil, free, fillTypeIndex, nil, ToolType.UNDEFINED, nil)
    end
    local water = placeable.spec_husbandryWater
    if water ~= nil and not water.automaticWaterSupply and placeable.addHusbandryFillLevelFromTool ~= nil then
        added.water = fillStation(water.fillType)
    end
    local straw = placeable.spec_husbandryStraw
    if straw ~= nil and straw.inputFillType ~= nil and placeable.addHusbandryFillLevelFromTool ~= nil then
        added.straw = fillStation(straw.inputFillType)
    end
    return added
end

-- Takes everything we could have put in a barn back out: its food, its
-- water (unless piped) and its straw, from its own storage (never a
-- storage extension a buyer's farm has in range). Returns { food = litres,
-- water, straw }.
function TheContractorYardHerds.empty(placeable)
    local taken = { food = 0, water = 0, straw = 0 }
    local food = placeable.spec_husbandryFood
    if food ~= nil and food.fillLevels ~= nil and placeable.removeFood ~= nil then
        local levels = {}
        for fillTypeIndex, level in pairs(food.fillLevels) do
            levels[fillTypeIndex] = level
        end
        for fillTypeIndex, level in pairs(levels) do
            if level > 0 then
                taken.food = taken.food + placeable:removeFood(level, fillTypeIndex)
            end
        end
    end
    local husbandry = placeable.spec_husbandry
    local storage = husbandry ~= nil and husbandry.storage or nil
    local function emptyStorage(fillTypeIndex)
        if storage == nil or fillTypeIndex == nil then
            return 0
        end
        local level = storage:getFillLevel(fillTypeIndex) or 0
        if level > 0 then
            storage:setFillLevel(0, fillTypeIndex)
        end
        return level
    end
    local water = placeable.spec_husbandryWater
    if water ~= nil and not water.automaticWaterSupply then
        taken.water = emptyStorage(water.fillType)
    end
    local straw = placeable.spec_husbandryStraw
    if straw ~= nil then
        taken.straw = emptyStorage(straw.inputFillType)
    end
    return taken
end

-- Server: fills each held yard's barns once a session for its farmer (so
-- after a load, and when a farmer takes a yard), once the farmers are set up.
function TheContractorYardHerds.fillHeldYards(plan)
    local tc = g_currentMission.TheContractor
    if not g_currentMission:getIsServer() or tc.Farmers == nil or not tc.Farmers.isSetUp then
        return
    end
    for _, entry in ipairs(plan) do
        if TheContractorYardHerds.filledFor[entry.farmlandId] ~= entry.farmerId then
            TheContractorYardHerds.filledFor[entry.farmlandId] = entry.farmerId
            for _, barn in ipairs(entry.barns) do
                local added = TheContractorYardHerds.fill(barn.placeable)
                TCLog.info("TheContractor: filled %s in yard %d for farmer #%d (water %d l, straw %d l)",
                    getPlaceableName(barn.placeable), entry.farmlandId, entry.farmerId, added.water, added.straw)
            end
        end
    end
end

-- Server (from Farmers:onFarmlandOwnerChanged, never a save's own land): a
-- player bought a yard's farmland, so its barns are emptied of what we put
-- in: a farmer moving out takes their stock. Every machine stops showing
-- the herds by itself (the farmland's owner is synced).
function TheContractorYardHerds.onFarmlandOwnerChanged(farmlandId, farmId)
    TheContractorYardHerds.plan = nil
    if farmId == nil or farmId == FarmlandManager.NO_OWNER_FARM_ID then
        return
    end
    local tc = g_currentMission.TheContractor
    local yard = tc ~= nil and tc.Yards ~= nil and tc.Yards:getYard(farmlandId) or nil
    if yard == nil then
        return
    end
    TheContractorYardHerds.filledFor[farmlandId] = nil
    for _, placeable in ipairs(TheContractorYardHerds.getAnimalBuildings(yard)) do
        local taken = TheContractorYardHerds.empty(placeable)
        TCLog.info("TheContractor: farmland %d sold to farm %d: emptied %s (food %d l, water %d l, straw %d l)",
            farmlandId, farmId, getPlaceableName(placeable), taken.food, taken.water, taken.straw)
    end
end

-- Showing (each machine) ------------------------------------------------------

-- This machine's showFarmerAnimals setting (on before the settings exist).
function TheContractorYardHerds.isEnabled()
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    if tc == nil or tc.Settings == nil then
        return true
    end
    return tc.Settings:get("showFarmerAnimals") ~= false
end

-- Whether a yard at distance should be shown, given whether it is (pure):
-- inside SHOW_DISTANCE to come, past HIDE_DISTANCE to go.
function TheContractorYardHerds.shouldShow(distance, isShown)
    if distance == nil then
        return false
    end
    if isShown then
        return distance <= TheContractorYardHerds.HIDE_DISTANCE
    end
    return distance <= TheContractorYardHerds.SHOW_DISTANCE
end

-- Gives our husbandry the barn's feeding and water places (as vanilla's
-- onHusbandryAnimalsCreated does for its own). Returns how many took.
function TheContractorYardHerds.addFeedingPlaces(placeable, husbandryId)
    if AnimalHusbandryFeedingType == nil or addFeedingPlace == nil then
        return 0
    end
    local count = 0
    local function add(places, feedingType)
        for _, place in ipairs(places or {}) do
            if place.node ~= nil then
                local _, isAccessible = addFeedingPlace(husbandryId, place.node,
                    TheContractorYardHerds.FEEDING_PLACE_LEVEL, feedingType)
                if isAccessible then
                    count = count + 1
                end
            end
        end
    end
    local food = placeable.spec_husbandryFood
    if food ~= nil then
        add(food.foodPlaces, AnimalHusbandryFeedingType.FOOD)
    end
    local water = placeable.spec_husbandryWater
    if water ~= nil then
        add(water.waterPlaces, AnimalHusbandryFeedingType.WATER)
    end
    return count
end

-- What a shown barn's herd is keyed by: a new farmer, subtype or count
-- (the graphics setting) shows it again.
local function getHerdKey(entry, herd)
    return string.format("%d|%d|%d", entry.farmerId, herd.subTypeIndex, herd.count)
end

-- Shows a barn's herd on this machine. Returns true once its husbandry's made.
function TheContractorYardHerds.show(entry, barn)
    local placeable, herd = barn.placeable, barn.herd
    local spec = placeable.spec_husbandryAnimals
    local collisionMask = CollisionMask.ANIMAL_SINGLEPLAYER
    if g_currentMission.missionDynamicInfo.isMultiplayer then
        collisionMask = CollisionMask.ANIMAL_MULTIPLAYER
    end
    local husbandryId = createAnimalHusbandry(spec.animalType.name, spec.navigationMesh,
        spec.animalType.configFilename, spec.placementRaycastDistance or 10, CollisionMask.ANIMAL_POSITIONING,
        collisionMask, AudioGroup.ENVIRONMENT)
    if husbandryId == nil or husbandryId == 0 then
        if not TheContractorYardHerds.loggedNoMesh[placeable] then
            TheContractorYardHerds.loggedNoMesh[placeable] = true
            TCLog.warning("TheContractor: the engine wouldn't make a husbandry on %s's navigation mesh",
                getPlaceableName(placeable))
        end
        return false
    end
    if setAnimalUseOutdoorAudioSetup ~= nil and g_soundManager ~= nil then
        setAnimalUseOutdoorAudioSetup(husbandryId, not g_soundManager:getIsIndoor())
    end
    TheContractorYardHerds.shown[placeable] = { placeable = placeable, farmlandId = entry.farmlandId,
        key = getHerdKey(entry, herd), husbandryId = husbandryId, pending = herd.animals, animalIds = {},
        feedingPlaces = 0, herd = herd }
    return true
end

-- Adds a shown herd's pending animals once its husbandry's ready.
function TheContractorYardHerds.addPending(shown)
    for _, animal in ipairs(shown.pending) do
        local animalId = addHusbandryAnimal(shown.husbandryId, animal.visualIndex, nil, nil)
        if animalId ~= nil and animalId ~= 0 then
            if animal.variation ~= nil then
                setAnimalTextureTile(shown.husbandryId, animalId, animal.variation.tileUIndex,
                    animal.variation.tileVIndex)
            end
            -- As vanilla does for each animal it adds: clean, its atlas.
            local rootNode = getAnimalRootNode(shown.husbandryId, animalId)
            I3DUtil.setShaderParameterRec(rootNode, "dirt", 0, nil, nil, nil)
            local x, y, z, w = getAnimalShaderParameter(shown.husbandryId, animalId, "atlasInvSizeAndOffsetUV")
            I3DUtil.setShaderParameterRec(rootNode, "atlasInvSizeAndOffsetUV", x, y, z, w)
            table.insert(shown.animalIds, animalId)
        end
    end
    shown.pending = nil
    shown.feedingPlaces = TheContractorYardHerds.addFeedingPlaces(shown.placeable, shown.husbandryId)
end

-- Takes a barn's shown animals away on this machine. A barn already deleted
-- has taken its navigation mesh with it, so its husbandry's only forgotten.
function TheContractorYardHerds.hide(placeable)
    local shown = TheContractorYardHerds.shown[placeable]
    if shown == nil then
        return
    end
    TheContractorYardHerds.shown[placeable] = nil
    if placeable.isDeleted then
        return
    end
    for _, animalId in ipairs(shown.animalIds) do
        removeHusbandryAnimal(shown.husbandryId, animalId)
    end
    delete(shown.husbandryId)
end

-- Every barn's (the setting off, and deleteMap).
function TheContractorYardHerds.hideAll()
    for placeable in pairs(TheContractorYardHerds.shown) do
        TheContractorYardHerds.hide(placeable)
    end
end

-- The point that counts as where this machine's player is: the camera (on
-- foot or in a vehicle), or nil without one.
function TheContractorYardHerds.getViewerPosition()
    local camera = g_cameraManager ~= nil and g_cameraManager:getActiveCamera() or nil
    if camera == nil or camera == 0 then
        return nil
    end
    local x, _, z = getWorldTranslation(camera)
    return x, z
end

-- The distance check: which yards' herds this machine shows.
function TheContractorYardHerds.updateShown(plan)
    local wanted = {}
    local viewerX, viewerZ = nil, nil
    if TheContractorYardHerds.isEnabled() and g_currentMission:getIsClient() then
        viewerX, viewerZ = TheContractorYardHerds.getViewerPosition()
    end
    if viewerX ~= nil then
        for _, entry in ipairs(plan) do
            local isShown = false
            for _, barn in ipairs(entry.barns) do
                if TheContractorYardHerds.shown[barn.placeable] ~= nil then
                    isShown = true
                end
            end
            local distance = getDistance(entry.x - viewerX, entry.z - viewerZ)
            -- A player's bought it since the plan was built.
            local isHeld = g_farmlandManager:getFarmlandOwner(entry.farmlandId) == FarmlandManager.NO_OWNER_FARM_ID
            if isHeld and TheContractorYardHerds.shouldShow(distance, isShown) then
                for _, barn in ipairs(entry.barns) do
                    wanted[barn.placeable] = { entry = entry, barn = barn }
                end
            end
        end
    end
    for placeable, shown in pairs(TheContractorYardHerds.shown) do
        local want = wanted[placeable]
        if want == nil or placeable.isDeleted or shown.key ~= getHerdKey(want.entry, want.barn.herd) then
            TheContractorYardHerds.hide(placeable)
        end
    end
    for placeable, want in pairs(wanted) do
        if TheContractorYardHerds.shown[placeable] == nil and not placeable.isDeleted then
            TheContractorYardHerds.show(want.entry, want.barn)
        end
    end
end

-- The setting changed: check now.
function TheContractorYardHerds.refresh()
    TheContractorYardHerds.checkTimer = TheContractorYardHerds.CHECK_INTERVAL
end

-- Every frame on every machine: the plan every few seconds (and the
-- server's filling), the distance every second, and the shown herds' time
-- of day and pending animals.
function TheContractorYardHerds.update(dt)
    local H = TheContractorYardHerds
    H.planTimer = H.planTimer + dt
    if H.plan == nil or H.planTimer >= H.PLAN_INTERVAL then
        H.planTimer = 0
        H.plan = H.buildPlan()
        H.fillHeldYards(H.plan)
        H.checkTimer = H.CHECK_INTERVAL
    end
    H.checkTimer = H.checkTimer + dt
    if H.checkTimer >= H.CHECK_INTERVAL then
        H.checkTimer = 0
        H.updateShown(H.plan)
    end
    if next(H.shown) == nil then
        return
    end
    local dayTime = g_currentMission.environment.dayTime
    for placeable, shown in pairs(H.shown) do
        if placeable.isDeleted then
            H.shown[placeable] = nil
        else
            setAnimalDaytime(shown.husbandryId, dayTime)
            if shown.pending ~= nil and isHusbandryReady(shown.husbandryId) then
                H.addPending(shown)
            end
        end
    end
end

-- Console -----------------------------------------------------------------------

-- A barn's line: its subtype and count, whether it's shown here, and its
-- food, water and straw.
function TheContractorYardHerds.getBarnLine(barn)
    local placeable, herd = barn.placeable, barn.herd
    local shown = TheContractorYardHerds.shown[placeable]
    local shownText = "not shown here"
    if shown ~= nil then
        shownText = shown.pending ~= nil and "shown here (waiting for its husbandry)" or
            string.format("shown here (%d, %d feeding place(s))", #shown.animalIds, shown.feedingPlaces)
    end
    local food, straw, water = placeable.spec_husbandryFood, placeable.spec_husbandryStraw,
        placeable.spec_husbandryWater
    return string.format("  %s: %d %s (%d young), %s; food %s, water %s, straw %s", getPlaceableName(placeable),
        herd.count, tostring(herd.subTypeName), herd.youngCount, shownText,
        food ~= nil and string.format("%d of %d l", placeable:getTotalFood(), placeable:getFoodCapacity()) or "-",
        water == nil and "-" or (water.automaticWaterSupply and "piped" or
            string.format("%d l", placeable:getHusbandryFillLevel(water.fillType))),
        (straw ~= nil and straw.inputFillType ~= nil) and
            string.format("%d l", placeable:getHusbandryFillLevel(straw.inputFillType)) or "-")
end

-- A held yard's herd lines for tcYard check, or nil when no farmer holds it.
function TheContractorYardHerds.getCheckLines(farmlandId)
    local entry = TheContractorYardHerds.getYardEntry(farmlandId)
    if entry == nil then
        return nil
    end
    local lines = { string.format("Farmer #%d's herds: %d barn(s) with animals (of %d animal building(s))",
        entry.farmerId, #entry.barns, #entry.buildings) }
    for _, barn in ipairs(entry.barns) do
        table.insert(lines, TheContractorYardHerds.getBarnLine(barn))
    end
    return lines
end

function TheContractorYardHerds.registerConsoleCommands()
    TCConsole.register("debug", "yardHerds", {
        description = "Every farmer's yard's herds, and whether each is shown on this machine (and how far it is)",
        serverOnly = false,
        run = function(_, _, context)
            local plan = TheContractorYardHerds.getPlan()
            if #plan == 0 then
                return "No farmer holds a yard."
            end
            local lines = { string.format("Animals in farmers' yards: %s here, shown within %d m, hidden past %d m",
                TheContractorYardHerds.isEnabled() and "on" or "off", TheContractorYardHerds.SHOW_DISTANCE,
                TheContractorYardHerds.HIDE_DISTANCE) }
            for _, entry in ipairs(plan) do
                local distance = "?"
                if TCConsole.hasPosition(context) then
                    distance = string.format("%d m",
                        math.floor(getDistance(entry.x - context.x, entry.z - context.z)))
                end
                table.insert(lines, string.format("Yard %d, farmer #%d, %s away: %d barn(s)", entry.farmlandId,
                    entry.farmerId, distance, #entry.barns))
                for _, barn in ipairs(entry.barns) do
                    table.insert(lines, TheContractorYardHerds.getBarnLine(barn))
                end
            end
            return table.concat(lines, "\n")
        end,
    })
end
