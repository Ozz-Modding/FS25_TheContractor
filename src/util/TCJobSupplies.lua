-- Job supplies (032): the seed, fertilizer, herbicide and bale net/twine/
-- wrap film a job's equipment uses up. The contractor supplies them, out of
-- the farm's own stock - nothing is conjured up or paid for on the side:
--
--   stock     what the farm owns, wherever it's kept: any storage it owns
--             (silos, storage tanks, silo extensions, husbandry and manure
--             heap storage - everything the storage system knows about),
--             plus its pallets, big bags and liquid tanks (pallet
--             vehicles). The same places FS25_TSStockCheck counts.
--   tanks     the fill units on the job's equipment that the work draws
--             from: a seeder's seed hopper, or the separate seed tank
--             (front hopper) feeding a seeder that has none of its own
--             (TCEquipmentClass.isSeedTank), either taking seed or the
--             job's crop's own (202, FS25_RealisticSeeder's - see
--             TCRealisticSeeder), a sprayer's tank (taking one of
--             the job's products - getProductFillTypes), and any
--             consumable holder (Consumable spec - a baler's net/twine, a
--             wrapper's film) on the job's implement. A hired worker's job
--             also has each of its machines' diesel tanks (063) - see
--             "Diesel" below.
--
-- Tanks are topped up from stock (topUp): as a hired worker sets off,
-- which adds loading time to their trip (Dispatch's "supplies" transport
-- factor); at allocation for a player-driven job; and while the job's being
-- worked, whenever a tank drops below REFILL_RATIO (a player-driven job's
-- equipment only while it's on the job's farmland, so it's never touched
-- working the player's own fields).
--
-- A job goes on hold (job.supplyStatus, synced) when a tank is empty and
-- the farm has nothing left to fill it from ("noStock"), or a tank holds
-- something that isn't one of the job's products ("wrongFill" - herbicide
-- in the sprayer on a fertilizing job). A hired worker waits - in the yard
-- if they hadn't set off, or stopped on the field if they had - and carries
-- on by themselves once the farm restocks; a player-driven job just shows
-- the status. Server-only apart from that status.
--
-- 150: the same hold covers a machine FS25_AdvancedDamageSystem won't let
-- the worker drive until it's serviced ("needsService", the machine's name
-- where a product's would be - TCADSWorkerRefusal). The worker waits on the
-- field and carries on once it's been seen to (Dispatch:startJobForWorker
-- checks again each poll). A breakdown ADS stops the AI for is the same
-- hold as "needsRepair".
--
-- Diesel (063): a hired worker's machines run on the farm's own diesel,
-- out of the same stock (a fuel tank is a storage). Their diesel tanks are
-- tanks like the rest, filled as the worker sets off and topped up below
-- REFILL_RATIO, for every job type (crop-dependent ones too - a combine
-- carries no supplies but still burns fuel). Vanilla's "helper buys fuel"
-- is ignored for them (TCJobFuel), so they never pay cash at the pump. A
-- player's own machines are never refuelled - they drive to the tank. DEF
-- needs nothing of its own: vanilla tops it up in step with diesel
-- (Motorized:onFillUnitFillLevelChanged).
--
-- The autoRefill setting off: nothing is ever filled from stock, at set-off
-- or while working, and a tank that runs dry holds the job as "needsFill"
-- (the player fills it however they like) instead of "noStock". A hired
-- worker carries on a minute after it's found filled (Dispatch's
-- FILL_GRACE_MS), so the player can finish filling first.
--
-- While any job is held for something the farm has run out of, the farm's
-- Overview board carries a notice per product (refreshNotices). Not saved:
-- the holds are worked out again by the first poll after a load.

TCJobSupplies = {}

-- Top a tank up once it's below this share of its capacity - well before
-- it runs dry, so the AI Helper never stops for an empty tank while there's
-- stock to fill it from.
TCJobSupplies.REFILL_RATIO = 0.25

-- Loading supplies onto a hired worker's equipment as they set off: a
-- fixed LOAD_MINUTES whenever anything's loaded at all, plus LITERS_PER_
-- MINUTE of filling (a 3000 l seed hopper: 5 + 1.5 minutes). Diesel isn't
-- part of that: refuelling is a flat FUEL_MINUTES whenever any went in.
TCJobSupplies.LOAD_MINUTES = 5
TCJobSupplies.LITERS_PER_MINUTE = 2000
TCJobSupplies.FUEL_MINUTES = 3

TCJobSupplies.POLL_INTERVAL_MS = TCJobProgress.POLL_INTERVAL_MS

TCJobSupplies.STATUS = {
    NO_STOCK = "noStock",
    WRONG_FILL = "wrongFill",
    NEEDS_SERVICE = "needsService",
    NEEDS_REPAIR = "needsRepair",
    -- autoRefill off: a tank's empty and waits for the player to fill it.
    NEEDS_FILL = "needsFill",
    -- 203: a harvest on the farm's own field with nowhere left to put the
    -- crop (TCHaulage.getOwnCropHold); the product is the crop.
    NO_STORAGE = "noStorage",
    -- 204: the same on another farm's posted job: its silos are full.
    NO_CUSTOMER_STORAGE = "noCustomerStorage",
}

-- The autoRefill setting (on without Settings, as before it existed).
function TCJobSupplies.isAutoRefillOn()
    local tc = g_currentMission.TheContractor
    local settings = tc ~= nil and tc.Settings or nil
    if settings == nil or settings.isAutoRefillOn == nil then
        return true
    end
    return settings:isAutoRefillOn()
end

local accumulatedMs = 0

-- farmId -> fillTypeName -> { id, count }: the notices refreshNotices has
-- up. Server-only.
local supplyNotices = {}

-- vehicle -> true for equipment on an allocated/in_progress hired-worker
-- job (see "The AI Helper buying as it goes" below). Server-only, rebuilt
-- every poll (checkJobs).
local contractVehicles = {}

function TCJobSupplies.reset()
    accumulatedMs = 0
    contractVehicles = {}
    watchedTanks = {}
    supplyNotices = {}
end

-- vehicle -> fillUnitIndex -> { job, fillTypes } for the product tanks (not
-- diesel) of every allocated/in_progress job, for the logbook's count of
-- what's filled by hand (see "Filled by hand" below). Server-only, rebuilt
-- every poll (checkJobs).
local watchedTanks = {}

-- True while fillTank is putting stock in, so its own fill isn't taken for
-- one by hand.
local isFillingFromStock = false

local function getJobDef(job)
    return TheContractorJobGeneration.JOB_TYPES[job.jobType]
end

local function resolveFillTypeNames(names, result, seen)
    for _, name in ipairs(names) do
        local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(name)
        if fillTypeIndex ~= nil and not seen[fillTypeIndex] then
            seen[fillTypeIndex] = true
            table.insert(result, fillTypeIndex)
        end
    end
    return result
end

-- The fill types a job type's sprayer can do it with: its own products
-- (JOB_TYPES' supplyFillTypeNames), then the ones other mods add
-- (modSupplyFillTypeNames - FS25_SoilFertilizer's), skipping any the game
-- doesn't know. nil for a job type with no products.
function TCJobSupplies.getProductFillTypes(jobDef)
    if jobDef == nil or jobDef.supplyFillTypeNames == nil then
        return nil
    end
    local result, seen = {}, {}
    resolveFillTypeNames(jobDef.supplyFillTypeNames, result, seen)
    resolveFillTypeNames(jobDef.modSupplyFillTypeNames or {}, result, seen)
    return result
end

-- Whether a fill type is only some job type's product from another mod
-- (modSupplyFillTypeNames), never one of a job type's own, or a crop's
-- own seed (202, TCRealisticSeeder): those are only named to the player
-- when the farm has some.
function TCJobSupplies.isModProduct(fillTypeIndex)
    local name = g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex)
    if name == nil then
        return false
    end
    if TCRealisticSeeder.isCropSeed(fillTypeIndex) then
        return true
    end
    local isMod = false
    for _, jobDef in pairs(TheContractorJobGeneration.JOB_TYPES) do
        for _, own in ipairs(jobDef.supplyFillTypeNames or {}) do
            if own == name then
                return false
            end
        end
        for _, other in ipairs(jobDef.modSupplyFillTypeNames or {}) do
            if other == name then
                isMod = true
            end
        end
    end
    return isMod
end

-- The job's product fill types this fill unit takes.
local function getSupportedOf(vehicle, fillUnitIndex, fillTypes)
    local result = {}
    for _, fillTypeIndex in ipairs(fillTypes) do
        if vehicle:getFillUnitSupportsFillType(fillUnitIndex, fillTypeIndex) then
            table.insert(result, fillTypeIndex)
        end
    end
    return result
end

local function addTank(tanks, vehicle, fillUnitIndex, fillTypes, consumableType)
    local capacity = vehicle:getFillUnitCapacity(fillUnitIndex)
    if capacity == nil or capacity <= 0 or #fillTypes == 0 then
        return nil
    end
    local tank = {
        vehicle = vehicle,
        fillUnitIndex = fillUnitIndex,
        fillTypes = fillTypes,
        consumableType = consumableType,
    }
    table.insert(tanks, tank)
    return tank
end

-- FS25_RedDiesel's fuel. That mod moves every farm machine's diesel
-- consumer onto it (re-keyed in consumersByFillType, its tank taking only
-- red), leaving road vehicles on DIESEL.
TCJobSupplies.RED_DIESEL_NAME = "RED_DIESEL"

-- The fuels a diesel engine can run on: DIESEL, then RED_DIESEL when
-- FS25_RedDiesel is loaded.
function TCJobSupplies.getDieselFillTypes()
    local result = { FillType.DIESEL }
    local red = g_fillTypeManager:getFillTypeIndexByName(TCJobSupplies.RED_DIESEL_NAME)
    if red ~= nil and red ~= FillType.DIESEL then
        table.insert(result, red)
    end
    return result
end

-- 063: a motorised vehicle's diesel consumer (its fillUnitIndex is the
-- tank, its fillType the fuel it takes: DIESEL or RED_DIESEL), or nil if
-- it doesn't run on diesel. Anything that adds to or takes from the tank
-- uses consumer.fillType, never FillType.DIESEL. TCJobFuel's travel burn
-- uses it too.
function TCJobSupplies.getDieselConsumer(vehicle)
    local spec = vehicle.spec_motorized
    if spec == nil or spec.consumersByFillType == nil then
        return nil
    end
    for _, fillTypeIndex in ipairs(TCJobSupplies.getDieselFillTypes()) do
        local consumer = spec.consumersByFillType[fillTypeIndex]
        if consumer ~= nil then
            return consumer
        end
    end
    return nil
end

local function addFuelTank(tanks, vehicle)
    local consumer = TCJobSupplies.getDieselConsumer(vehicle)
    if consumer == nil then
        return
    end
    local tank = addTank(tanks, vehicle, consumer.fillUnitIndex, { consumer.fillType })
    if tank ~= nil then
        tank.isFuel = true
    end
end

-- The tanks (see file header) on `vehicles` for a job of this type.
-- fruitTypeIndex: a sow job's crop, whose own seed (202) its seed tanks
-- take too; nil, only seed.
function TCJobSupplies.getTanks(jobDef, vehicles, fruitTypeIndex)
    local tanks = {}
    if jobDef == nil or jobDef.cropDependent then
        return tanks
    end

    local productFillTypes = TCJobSupplies.getProductFillTypes(jobDef)
    local cropSeed = TCRealisticSeeder.getCropSeedFillType(fruitTypeIndex)
    local function getSeedFillTypes(seedFillType)
        if cropSeed == nil or cropSeed == seedFillType then
            return { seedFillType }
        end
        return { seedFillType, cropSeed }
    end

    for _, vehicle in ipairs(vehicles) do
        -- A separate seed tank (front hopper) feeding a seeder with no
        -- hopper of its own: each of its fill units that takes seed.
        if jobDef.implementSpec == "spec_sowingMachine" and TCEquipmentClass.isSeedTank(vehicle) then
            for fillUnitIndex in pairs(vehicle.spec_fillUnit.fillUnits) do
                addTank(tanks, vehicle, fillUnitIndex,
                    getSupportedOf(vehicle, fillUnitIndex, getSeedFillTypes(TCEquipmentClass.getSeedTankFillType())))
            end
        end

        if vehicle.getFillUnitCapacity ~= nil and TCEquipmentClass.isJobImplement(vehicle, jobDef) then
            local sowingSpec = vehicle.spec_sowingMachine
            if jobDef.implementSpec == "spec_sowingMachine" and sowingSpec ~= nil then
                addTank(tanks, vehicle, sowingSpec.fillUnitIndex,
                    getSupportedOf(vehicle, sowingSpec.fillUnitIndex, getSeedFillTypes(sowingSpec.seedFillType)))
            end

            if productFillTypes ~= nil and vehicle.spec_sprayer ~= nil then
                local fillUnitIndex = vehicle.spec_sprayer.fillUnitIndex
                addTank(tanks, vehicle, fillUnitIndex, getSupportedOf(vehicle, fillUnitIndex, productFillTypes))
            end

            local consumableSpec = vehicle.spec_consumable
            if consumableSpec ~= nil and consumableSpec.types ~= nil then
                for _, consumableType in ipairs(consumableSpec.types) do
                    local supported = {}
                    for fillTypeIndex, isSupported in pairs(vehicle:getFillUnitSupportedFillTypes(
                        consumableType.fillUnitIndex) or {}) do
                        if isSupported then
                            table.insert(supported, fillTypeIndex)
                        end
                    end
                    addTank(tanks, vehicle, consumableType.fillUnitIndex, supported, consumableType)
                end
            end
        end
    end

    return tanks
end

local function resolveVehicles(ids)
    local vehicles = {}
    for _, vehicleId in ipairs(ids) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        if vehicle ~= nil then
            table.insert(vehicles, vehicle)
        end
    end
    return vehicles
end

-- A sow job's crop (202's own seed), or nil.
local function getSeedCrop(jobDef, job)
    if jobDef == nil or jobDef.implementSpec ~= "spec_sowingMachine" then
        return nil
    end
    return job:getFruitTypeIndex()
end

-- The job's tanks, plus its machines' diesel tanks if a hired worker is
-- driving them (063) - the haulage rig's (035) included, though it never
-- leaves the yard.
function TCJobSupplies.getJobTanks(job)
    local jobDef = getJobDef(job)
    local tanks = TCJobSupplies.getTanks(jobDef, resolveVehicles(job.assignedEquipmentIds), getSeedCrop(jobDef, job))
    if job.assignedWorkerId ~= nil then
        for _, vehicle in ipairs(resolveVehicles(job:getAllEquipmentIds())) do
            addFuelTank(tanks, vehicle)
        end
    end
    return tanks
end

-- Whether the job needs supplies at all, going by what the farm owns that
-- could do it - drives the Inbox's supplies line. Returns the fill types
-- the farm's eligible equipment would draw on (empty if none). job: for a
-- sow job's crop (getTanks), optional.
function TCJobSupplies.getRequiredFillTypes(jobDef, vehicles, job)
    local seen, result = {}, {}
    local fruitTypeIndex = job ~= nil and getSeedCrop(jobDef, job) or nil
    for _, tank in ipairs(TCJobSupplies.getTanks(jobDef, vehicles, fruitTypeIndex)) do
        for _, fillTypeIndex in ipairs(tank.fillTypes) do
            if not seen[fillTypeIndex] then
                seen[fillTypeIndex] = true
                table.insert(result, fillTypeIndex)
            end
        end
    end
    return result
end

-- Stock ---------------------------------------------------------------------

local function isOwnedBy(object, farmId)
    return object.getOwnerFarmId ~= nil and object:getOwnerFarmId() == farmId
end

-- Storages holding this fill type for the farm: { storage, level }...
local function getStorageSources(farmId, fillTypeIndex)
    local sources = {}
    for _, storage in pairs(g_currentMission.storageSystem:getStorages()) do
        if isOwnedBy(storage, farmId) and storage.getIsFillTypeSupported ~= nil and
            storage:getIsFillTypeSupported(fillTypeIndex) then
            local level = storage:getFillLevel(fillTypeIndex) or 0
            if level > 0 then
                table.insert(sources, { storage = storage, level = level })
            end
        end
    end
    return sources
end

-- Pallets/big bags/liquid tanks holding this fill type for the farm:
-- { pallet, fillUnitIndex, level }... Also the Supplies tab's (064)
-- pallet rows.
function TCJobSupplies.getPalletSources(farmId, fillTypeIndex)
    local sources = {}
    for _, vehicle in ipairs(g_currentMission.vehicleSystem.vehicles) do
        if vehicle.isPallet and isOwnedBy(vehicle, farmId) and vehicle.getFillUnitFillType ~= nil then
            local fillUnitIndex = vehicle.spec_pallet ~= nil and vehicle.spec_pallet.fillUnitIndex or 1
            if vehicle:getFillUnitFillType(fillUnitIndex) == fillTypeIndex then
                local level = vehicle:getFillUnitFillLevel(fillUnitIndex) or 0
                if level > 0 then
                    table.insert(sources, { pallet = vehicle, fillUnitIndex = fillUnitIndex, level = level })
                end
            end
        end
    end
    return sources
end

-- The farm's object storages (vanilla's pallet sheds, mods like
-- StorageRack). A pallet put in one is deleted and kept as an abstract
-- object with its fill in `palletAttributes`, so it's no longer a vehicle.
local function getObjectStorages(farmId)
    local result = {}
    local placeableSystem = g_currentMission.placeableSystem
    if placeableSystem == nil or placeableSystem.placeables == nil then
        return result
    end
    for _, placeable in ipairs(placeableSystem.placeables) do
        if placeable.spec_objectStorage ~= nil and isOwnedBy(placeable, farmId) then
            table.insert(result, placeable)
        end
    end
    return result
end

local function holdsFill(attributes, fillTypeIndex)
    return attributes ~= nil and attributes.fillType == fillTypeIndex and (attributes.fillLevel or 0) > 0
end

-- Pallets of this fill type put away in the farm's object storages:
-- { placeable, count, level }..., one per storage. The server reads the
-- stored objects themselves; a client only gets vanilla's groups of
-- identical pallets (one sample and a count, no owner), so it reads those.
function TCJobSupplies.getStoredPalletSources(farmId, fillTypeIndex)
    local sources = {}
    local isServer = g_currentMission:getIsServer()
    for _, placeable in ipairs(getObjectStorages(farmId)) do
        local spec = placeable.spec_objectStorage
        local count, level = 0, 0
        if isServer then
            for _, object in ipairs(spec.storedObjects or {}) do
                if holdsFill(object.palletAttributes, fillTypeIndex) then
                    count = count + 1
                    level = level + object.palletAttributes.fillLevel
                end
            end
        else
            for _, info in ipairs(spec.objectInfos or {}) do
                local sample = info.objects ~= nil and info.objects[1] or nil
                if sample ~= nil and holdsFill(sample.palletAttributes, fillTypeIndex) then
                    count = count + info.numObjects
                    level = level + sample.palletAttributes.fillLevel * info.numObjects
                end
            end
        end
        if level > 0 then
            table.insert(sources, { placeable = placeable, count = count, level = level })
        end
    end
    return sources
end

-- Server-only. Takes up to `amount` out of the pallets in one object
-- storage, emptying them one at a time, and returns how much it got. An
-- emptied pallet goes, as a loose one would. Skipped while the storage is
-- handing pallets out, since that works through its object list.
local function drawFromObjectStorage(placeable, fillTypeIndex, amount)
    local spec = placeable.spec_objectStorage
    if spec.storedObjects == nil or (spec.objectSpawn ~= nil and spec.objectSpawn.isActive) then
        return 0
    end

    local taken, removed = 0, 0
    for i = #spec.storedObjects, 1, -1 do
        if taken >= amount then
            break
        end
        local attributes = spec.storedObjects[i].palletAttributes
        if holdsFill(attributes, fillTypeIndex) then
            local take = math.min(attributes.fillLevel, amount - taken)
            attributes.fillLevel = attributes.fillLevel - take
            taken = taken + take
            if attributes.fillLevel <= 0 then
                table.remove(spec.storedObjects, i)
                removed = removed + 1
            end
        end
    end

    if taken > 0 then
        spec.numStoredObjects = #spec.storedObjects
        if removed > 0 then
            g_farmManager:updateFarmStats(placeable:getOwnerFarmId(), "storedPallets", -removed)
        end
        -- Regroups the pallets, redraws the shelves and syncs clients.
        if placeable.setObjectStorageObjectInfosDirty ~= nil then
            placeable:setObjectStorageObjectInfosDirty()
        end
    end
    return taken
end

-- How much of a fill type the farm has in stock, all sources together.
function TCJobSupplies.getFarmStock(farmId, fillTypeIndex)
    local total = 0
    for _, source in ipairs(getStorageSources(farmId, fillTypeIndex)) do
        total = total + source.level
    end
    for _, source in ipairs(TCJobSupplies.getPalletSources(farmId, fillTypeIndex)) do
        total = total + source.level
    end
    for _, source in ipairs(TCJobSupplies.getStoredPalletSources(farmId, fillTypeIndex)) do
        total = total + source.level
    end
    return total
end

-- Server-only. Takes up to `amount` out of the farm's stock - storages
-- first, then loose pallets, then pallets put away in object storages
-- (the most bother to get back out) - and returns how much it got.
function TCJobSupplies.drawFromStock(farmId, fillTypeIndex, amount)
    local taken = 0

    for _, source in ipairs(getStorageSources(farmId, fillTypeIndex)) do
        if taken >= amount then
            break
        end
        local take = math.min(source.level, amount - taken)
        source.storage:setFillLevel(source.level - take, fillTypeIndex)
        taken = taken + take
    end

    for _, source in ipairs(TCJobSupplies.getPalletSources(farmId, fillTypeIndex)) do
        if taken >= amount then
            break
        end
        local take = math.min(source.level, amount - taken)
        local applied = source.pallet:addFillUnitFillLevel(farmId, source.fillUnitIndex, -take, fillTypeIndex,
            ToolType.UNDEFINED, nil)
        taken = taken + math.abs(applied or 0)
    end

    for _, placeable in ipairs(getObjectStorages(farmId)) do
        if taken >= amount then
            break
        end
        taken = taken + drawFromObjectStorage(placeable, fillTypeIndex, amount - taken)
    end

    return taken
end

-- "12,400 l" - an amount in the fill type's own unit (pieces for
-- net/twine/film, volume for everything else).
function TCJobSupplies.formatQuantity(fillTypeIndex, amount)
    local fillType = g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
    if fillType ~= nil and fillType.unitShort ~= nil and fillType.unitShort ~= "" then
        return string.format("%s %s", g_i18n:formatNumber(math.floor(amount)), fillType.unitShort)
    end
    return g_i18n:formatVolume(amount, 0)
end

-- "Seeds 12,400 l" - a fill type's title with an amount in its own unit.
function TCJobSupplies.formatAmount(fillTypeIndex, amount)
    local fillType = g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
    local title = fillType ~= nil and fillType.title or tostring(fillTypeIndex)
    return string.format("%s %s", title, TCJobSupplies.formatQuantity(fillTypeIndex, amount))
end

-- Tanks ---------------------------------------------------------------------

-- A tank with nothing left to work with. A consumable holder isn't out
-- until the roll it's working through is used up as well.
local function isTankOut(tank)
    if tank.vehicle:getFillUnitFillLevel(tank.fillUnitIndex) > 0.001 then
        return false
    end
    return tank.consumableType == nil or tank.consumableType.consumingFillLevel <= 0
end

local function hasFillType(fillTypes, fillTypeIndex)
    for _, candidate in ipairs(fillTypes) do
        if candidate == fillTypeIndex then
            return true
        end
    end
    return false
end

-- Whether every tank these machines would draw on for the job already
-- holds one of its products (seed left in a seeder's hopper): the job can
-- start with no stock at all, and goes on hold only once one runs dry.
-- False with no tanks. job: for a sow job's crop (getTanks), optional.
function TCJobSupplies.areTanksFilled(jobDef, vehicles, job)
    local fruitTypeIndex = job ~= nil and getSeedCrop(jobDef, job) or nil
    local tanks = TCJobSupplies.getTanks(jobDef, vehicles, fruitTypeIndex)
    if #tanks == 0 then
        return false
    end
    for _, tank in ipairs(tanks) do
        if isTankOut(tank) or
            not hasFillType(tank.fillTypes, tank.vehicle:getFillUnitFillType(tank.fillUnitIndex)) then
            return false
        end
    end
    return true
end

-- What to fill an empty tank with: whatever was in it last, if that's one
-- of its products and the farm has enough to fill it, else the product the
-- farm has most of (a trickle of slurry never beats a full digestate store).
local function pickFillType(farmId, tank)
    local lastFillType = tank.vehicle:getFillUnitLastValidFillType(tank.fillUnitIndex)
    if lastFillType ~= nil and hasFillType(tank.fillTypes, lastFillType) then
        local stock = TCJobSupplies.getFarmStock(farmId, lastFillType)
        local free = tank.vehicle:getFillUnitFreeCapacity(tank.fillUnitIndex, lastFillType, farmId) or 0
        if stock > 0 and stock >= free then
            return lastFillType
        end
    end

    local best, bestStock = nil, 0
    for _, fillTypeIndex in ipairs(tank.fillTypes) do
        local stock = TCJobSupplies.getFarmStock(farmId, fillTypeIndex)
        if stock > bestStock then
            best, bestStock = fillTypeIndex, stock
        end
    end
    return best
end

-- Returns the amount loaded and its fill type.
local function fillTank(farmId, tank)
    local vehicle, fillUnitIndex = tank.vehicle, tank.fillUnitIndex
    local fillTypeIndex = vehicle:getFillUnitFillLevel(fillUnitIndex) > 0 and
        vehicle:getFillUnitFillType(fillUnitIndex) or pickFillType(farmId, tank)
    if fillTypeIndex == nil then
        return 0
    end

    local free = vehicle:getFillUnitFreeCapacity(fillUnitIndex, fillTypeIndex, farmId) or 0
    if free <= 0 then
        return 0
    end

    local taken = TCJobSupplies.drawFromStock(farmId, fillTypeIndex, free)
    if taken <= 0 then
        return 0
    end
    isFillingFromStock = true
    vehicle:addFillUnitFillLevel(farmId, fillUnitIndex, taken, fillTypeIndex, ToolType.UNDEFINED, nil)
    isFillingFromStock = false
    TCLog.info("TheContractor: filled '%s' with %s from farm %d's stock", vehicle:getName(),
        TCJobSupplies.formatAmount(fillTypeIndex, taken), farmId)
    return taken, fillTypeIndex
end

-- Server-only. Tops up the job's tanks from the farm's stock and says
-- whether the job can carry on. Returns amount loaded (diesel included),
-- then status and fill type name if it's on hold (see file header), else
-- nil, then how much of the amount loaded was diesel.
--   onlyBelowRatio  only tanks under REFILL_RATIO (a top-up mid-job),
--                   rather than filling everything that has room
--   canFill(tank)   optional: whether this tank may be filled right now
--                   (a player's equipment only on the job's farmland) -
--                   tanks it refuses still count towards the status
-- With autoRefill off nothing is filled, and an empty tank is "needsFill".
function TCJobSupplies.topUp(job, onlyBelowRatio, canFill)
    local loaded, fuelLoaded = 0, 0
    local status, statusFillType = nil, nil
    local autoRefill = TCJobSupplies.isAutoRefillOn()
    local emptyStatus = autoRefill and TCJobSupplies.STATUS.NO_STOCK or TCJobSupplies.STATUS.NEEDS_FILL

    local tanks = TCJobSupplies.getJobTanks(job)
    -- 158: what's in them before anything goes in, for what the job used.
    g_currentMission.TheContractor.Logbook:onTanksFound(job, tanks)

    for _, tank in ipairs(tanks) do
        local vehicle, fillUnitIndex = tank.vehicle, tank.fillUnitIndex
        local level = vehicle:getFillUnitFillLevel(fillUnitIndex)
        local currentFillType = vehicle:getFillUnitFillType(fillUnitIndex)

        if level > 0.001 and not hasFillType(tank.fillTypes, currentFillType) then
            status = TCJobSupplies.STATUS.WRONG_FILL
            statusFillType = currentFillType
        else
            local capacity = vehicle:getFillUnitCapacity(fillUnitIndex)
            local wantsFill = not onlyBelowRatio or level < capacity * TCJobSupplies.REFILL_RATIO
            if autoRefill and wantsFill and (canFill == nil or canFill(tank)) then
                local taken, fillTypeIndex = fillTank(job.farmId, tank)
                loaded = loaded + taken
                if tank.isFuel then
                    fuelLoaded = fuelLoaded + taken
                end
                -- 060: the job's supplies, for the logbook (158: what's
                -- left at the end comes off). Not diesel: the logbook's
                -- fuel line has what was burned.
                if taken > 0 and not tank.isFuel then
                    g_currentMission.TheContractor.Logbook:onSuppliesLoaded(job, fillTypeIndex, taken)
                end
            end

            if isTankOut(tank) and status == nil then
                status = emptyStatus
                statusFillType = level > 0 and currentFillType or
                    (vehicle:getFillUnitLastValidFillType(fillUnitIndex) or tank.fillTypes[1])
                if not hasFillType(tank.fillTypes, statusFillType) then
                    statusFillType = tank.fillTypes[1]
                end
            end
        end
    end

    local fillTypeName = statusFillType ~= nil and g_fillTypeManager:getFillTypeNameByIndex(statusFillType) or nil
    return loaded, status, fillTypeName, fuelLoaded
end

-- Dispatch's "supplies" transport factor: in-game minutes to load `liters`
-- of supplies before setting off.
-- liters: supplies loaded, not counting diesel; fuelLiters: diesel.
function TCJobSupplies.getLoadingMinutes(liters, fuelLiters)
    local minutes = 0
    if liters ~= nil and liters > 0 then
        minutes = TCJobSupplies.LOAD_MINUTES + liters / TCJobSupplies.LITERS_PER_MINUTE
    end
    if fuelLiters ~= nil and fuelLiters > 0 then
        minutes = minutes + TCJobSupplies.FUEL_MINUTES
    end
    return minutes
end

-- The AI Helper buying as it goes ---------------------------------------------
--
-- Vanilla's "helper buys seeds/fertilizer" game settings (on by default) let
-- an AI Helper leave its tank alone and pay for seed and fertilizer as it
-- works (SowingMachine:onEndWorkAreaProcessing, Sprayer:
-- getIsSprayerExternallyFilled). That would sidestep the farm's stock
-- entirely, so equipment out on a hired worker's contract job always works
-- from its tank, whatever the settings - the player's own vanilla helpers
-- still follow them (a player's job included: 063 keeps its helper's 1.5x
-- diesel). Patched at source time, before vehicle types are finalized
-- (they copy specialization functions then); the event listeners are
-- looked up when they fire, so those take either way.

-- Whether the vehicle's AI job is one of Dispatch's (a hired worker's).
local function isOnOurAIJob(vehicle)
    local rootVehicle = vehicle.rootVehicle or vehicle
    local aiJob = rootVehicle.getJob ~= nil and rootVehicle:getJob() or nil
    local dispatch = g_currentMission.TheContractor ~= nil and g_currentMission.TheContractor.Dispatch or nil
    return aiJob ~= nil and dispatch ~= nil and dispatch.isOurAIJob ~= nil and dispatch:isOurAIJob(aiJob)
end

-- A machine on a live hired-worker job (the poll's list), or (185) running
-- one of our AI jobs, which holds from the moment the AI starts, poll or
-- not.
function TCJobSupplies.isContractVehicle(vehicle)
    return vehicle ~= nil and (contractVehicles[vehicle] == true or isOnOurAIJob(vehicle))
end

-- Runs func with helperBuySeeds off for a contract vehicle, then puts the
-- setting back.
local function withOwnSeeds(vehicle, func, ...)
    if not TCJobSupplies.isContractVehicle(vehicle) then
        return func(...)
    end
    local missionInfo = g_currentMission.missionInfo
    local helperBuySeeds = missionInfo.helperBuySeeds
    missionInfo.helperBuySeeds = false
    local a, b, c = func(...)
    missionInfo.helperBuySeeds = helperBuySeeds
    return a, b, c
end

local originalProcessSowingMachineArea = SowingMachine.processSowingMachineArea
SowingMachine.processSowingMachineArea = function(self, workArea, dt)
    return withOwnSeeds(self, originalProcessSowingMachineArea, self, workArea, dt)
end

local originalOnEndWorkAreaProcessing = SowingMachine.onEndWorkAreaProcessing
SowingMachine.onEndWorkAreaProcessing = function(self, dt, hasProcessed)
    return withOwnSeeds(self, originalOnEndWorkAreaProcessing, self, dt, hasProcessed)
end

Sprayer.getIsSprayerExternallyFilled = Utils.overwrittenFunction(Sprayer.getIsSprayerExternallyFilled,
    function(self, superFunc)
        if TCJobSupplies.isContractVehicle(self) then
            return false
        end
        return superFunc(self)
    end)

-- 185: and the spray step itself (an event listener, so never copied) runs
-- with nothing to buy from - "helper buys fertilizer" off, slurry and
-- manure from nowhere (1) - which is all vanilla's getExternalFill reads,
-- whatever getIsSprayerExternallyFilled says.
local function withOwnFertilizer(vehicle, func, ...)
    if not TCJobSupplies.isContractVehicle(vehicle) then
        return func(...)
    end
    local missionInfo = g_currentMission.missionInfo
    local helperBuyFertilizer = missionInfo.helperBuyFertilizer
    local helperSlurrySource = missionInfo.helperSlurrySource
    local helperManureSource = missionInfo.helperManureSource
    missionInfo.helperBuyFertilizer = false
    missionInfo.helperSlurrySource = 1
    missionInfo.helperManureSource = 1
    local a, b, c = func(...)
    missionInfo.helperBuyFertilizer = helperBuyFertilizer
    missionInfo.helperSlurrySource = helperSlurrySource
    missionInfo.helperManureSource = helperManureSource
    return a, b, c
end

local originalSprayerStartWorkAreaProcessing = Sprayer.onStartWorkAreaProcessing
if originalSprayerStartWorkAreaProcessing ~= nil then
    Sprayer.onStartWorkAreaProcessing = function(self, dt)
        return withOwnFertilizer(self, originalSprayerStartWorkAreaProcessing, self, dt)
    end
end

-- Filled by hand -----------------------------------------------------------------
--
-- The logbook (158) counts a job's supplies as what was in its tanks at the
-- start, plus what topUp loaded, less what's left at the end. Anything else
-- put into one of those tanks while the job's live (the player filling it
-- from a trailer, a pallet or the shop, which is the whole job with the
-- autoRefill setting off) is counted here, so it isn't missed. Only the
-- job's products: a wrong one is the wrongFill hold's business. Diesel's
-- left out, as the logbook's fuel line has what was burned. Patched at
-- source time like the patches above, so the vehicle types copy it.

-- Server-only, from the patch below: a positive fill that went in.
function TCJobSupplies.onTankFilled(vehicle, fillUnitIndex, fillTypeIndex, applied)
    if isFillingFromStock or applied == nil or applied <= 0 then
        return
    end
    local byUnit = watchedTanks[vehicle]
    local watched = byUnit ~= nil and byUnit[fillUnitIndex] or nil
    if watched == nil or not hasFillType(watched.fillTypes, fillTypeIndex) then
        return
    end
    local logbook = g_currentMission.TheContractor ~= nil and g_currentMission.TheContractor.Logbook or nil
    if logbook ~= nil and logbook.onSuppliesFilledByHand ~= nil then
        logbook:onSuppliesFilledByHand(watched.job, fillTypeIndex, applied)
    end
end

if FillUnit ~= nil and FillUnit.addFillUnitFillLevel ~= nil then
    FillUnit.addFillUnitFillLevel = Utils.overwrittenFunction(FillUnit.addFillUnitFillLevel,
        function(self, superFunc, farmId, fillUnitIndex, fillLevelDelta, fillTypeIndex, toolType, fillPositionData)
            local applied = superFunc(self, farmId, fillUnitIndex, fillLevelDelta, fillTypeIndex, toolType,
                fillPositionData)
            -- Cheap first: most calls are a machine working its tank down,
            -- or nothing on a job.
            if fillLevelDelta ~= nil and fillLevelDelta > 0 and watchedTanks[self] ~= nil and
                g_currentMission:getIsServer() then
                TCJobSupplies.onTankFilled(self, fillUnitIndex, fillTypeIndex, applied)
            end
            return applied
        end)
end

local function refreshWatchedTanks(jobs)
    local result = {}
    for _, job in ipairs(jobs) do
        for _, tank in ipairs(TCJobSupplies.getTanks(getJobDef(job), resolveVehicles(job.assignedEquipmentIds))) do
            local byUnit = result[tank.vehicle] or {}
            result[tank.vehicle] = byUnit
            byUnit[tank.fillUnitIndex] = { job = job, fillTypes = tank.fillTypes }
        end
    end
    watchedTanks = result
end

local function refreshContractVehicles()
    local result = {}
    local tc = g_currentMission.TheContractor
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(tc.Jobs:getAllJobs(farm.farmId)) do
            if job.assignedWorkerId ~= nil and (job.state == TheContractorJob.STATE.ALLOCATED or
                    job.state == TheContractorJob.STATE.IN_PROGRESS) then
                for _, vehicle in ipairs(resolveVehicles(job.assignedEquipmentIds)) do
                    result[vehicle] = true
                end
            end
        end
    end
    contractVehicles = result
end

-- Poll ----------------------------------------------------------------------

local function isOnJobFarmland(job, vehicle)
    local field = g_fieldManager:getFieldById(job.fieldId)
    local farmland = field ~= nil and field:getFarmland() or nil
    if farmland == nil then
        return false
    end
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    return g_farmlandManager:getFarmlandIdAtWorldPosition(x, z) == farmland.id
end

-- A hired worker's job: on hold and not out working -> try setting off
-- again, which re-checks the supplies (Dispatch:startJobForWorker); its AI
-- stopped for an empty tank -> refill and restart it, or put it on hold;
-- out working -> top up, or stop and wait if a tank's run dry with nothing
-- left to fill it.
local function checkWorkerJob(job, jobs, dispatch)
    if job:isWaitingForSupplies() then
        if not dispatch:isJobActive(job) then
            dispatch:startJobForWorker(job, job.state == TheContractorJob.STATE.IN_PROGRESS)
        end
        return
    end

    -- 203: an own-field harvest whose combine's filling with nowhere to cart
    -- the crop to stops before it's full (the AI would only sit waiting for
    -- a trailer), until there's room (startJobForWorker checks again).
    if (job.ownField or job.customerFarmId ~= nil) and dispatch:isJobWorking(job) then
        local status, fillTypeName = TCHaulage.getOwnCropHold(job)
        if status ~= nil then
            jobs:setJobSupplyStatus(job, status, fillTypeName)
            dispatch:pauseForSupplies(job)
            return
        end
    end

    if dispatch:takeRanOutOfFill(job.id) then
        local loaded, status, fillTypeName = TCJobSupplies.topUp(job)
        if status ~= nil then
            jobs:setJobSupplyStatus(job, status, fillTypeName)
        elseif loaded > 0 then
            dispatch:startJobForWorker(job, true)
        else
            -- Something ran dry that isn't one of the job's supplies (a
            -- seeder's fertilizer tank, say) - restarting would just stop
            -- again, so it's left to the stuck watchdog (021) to retry and
            -- then flag.
            TCLog.warning("TheContractor: job %d's AI ran out of something the contractor doesn't supply", job.id)
        end
        return
    end

    if not dispatch:isJobWorking(job) then
        return
    end

    local _, status, fillTypeName = TCJobSupplies.topUp(job, true)
    if status ~= nil then
        jobs:setJobSupplyStatus(job, status, fillTypeName)
        dispatch:pauseForSupplies(job)
    end
end

-- A player-driven job: top up whatever's out on the job's farmland, and
-- keep the status showing what's missing.
local function checkPlayerJob(job, jobs)
    local _, status, fillTypeName = TCJobSupplies.topUp(job, true, function(tank)
        return isOnJobFarmland(job, tank.vehicle)
    end)
    jobs:setJobSupplyStatus(job, status, fillTypeName)
end

local function isActiveJob(job)
    return job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS
end

-- 063: one Overview notice per product a farm has jobs waiting on, kept in
-- step with how many are waiting.
local function refreshNotices(tc)
    local wanted = {}
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(tc.Jobs:getAllJobs(farm.farmId)) do
            if isActiveJob(job) and job.supplyStatus == TCJobSupplies.STATUS.NO_STOCK and
                job.supplyFillTypeName ~= nil then
                local byName = wanted[farm.farmId] or {}
                wanted[farm.farmId] = byName
                byName[job.supplyFillTypeName] = (byName[job.supplyFillTypeName] or 0) + 1
            end
        end
    end

    for farmId, byName in pairs(supplyNotices) do
        for fillTypeName, notice in pairs(byName) do
            if wanted[farmId] == nil or wanted[farmId][fillTypeName] ~= notice.count then
                tc.Notices:remove(notice.id)
                byName[fillTypeName] = nil
            end
        end
    end

    for farmId, byName in pairs(wanted) do
        supplyNotices[farmId] = supplyNotices[farmId] or {}
        for fillTypeName, count in pairs(byName) do
            if supplyNotices[farmId][fillTypeName] == nil then
                local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(fillTypeName)
                local title = fillTypeIndex ~= nil and g_fillTypeManager:getFillTypeTitleByIndex(fillTypeIndex) or
                    fillTypeName
                local text = count == 1 and string.format(g_i18n:getText("tc_supplies_noticeOne"), title) or
                    string.format(g_i18n:getText("tc_supplies_noticeMany"), title, count)
                supplyNotices[farmId][fillTypeName] = { id = tc.Notices:publish(farmId, text, nil, true), count = count }
            end
        end
    end
end

-- How many jobs the farm's notice for this product counts, or nil with no
-- notice up.
function TCJobSupplies.getNoticeCount(farmId, fillTypeName)
    local notice = supplyNotices[farmId] ~= nil and supplyNotices[farmId][fillTypeName] or nil
    return notice ~= nil and notice.count or nil
end

local function checkJobs()
    refreshContractVehicles()

    local tc = g_currentMission.TheContractor
    local activeJobs = {}
    for _, farm in ipairs(g_farmManager:getFarms()) do
        for _, job in ipairs(tc.Jobs:getAllJobs(farm.farmId)) do
            if isActiveJob(job) then
                table.insert(activeJobs, job)
                local jobDef = getJobDef(job)
                if jobDef ~= nil then
                    -- A crop-dependent job carries no supplies, but a hired
                    -- worker's machines still need diesel (063).
                    if job.assignedWorkerId ~= nil then
                        checkWorkerJob(job, tc.Jobs, tc.Dispatch)
                    elseif not jobDef.cropDependent then
                        checkPlayerJob(job, tc.Jobs)
                    end
                end
            end
        end
    end

    refreshWatchedTanks(activeJobs)
    refreshNotices(tc)
end

-- Server-only, called every frame from TheContractor:update.
function TCJobSupplies.update(dt)
    if not g_currentMission:getIsServer() then
        return
    end

    accumulatedMs = accumulatedMs + dt
    if accumulatedMs < TCJobSupplies.POLL_INTERVAL_MS then
        return
    end
    accumulatedMs = 0

    checkJobs()
end
