-- 251: the machines a farmer leases for a day to harvest or sow a crop
-- their own can't (maize, sunflower, potatoes, beet, cotton, cane...).
-- Never for work their fleet's own kinds of machine do (spraying,
-- spreading, weeding, rolling), and never kept: a leased machine isn't on
-- the fleet, has no hours, and is gone when the work's over.
--
-- In this order:
--   a header for their own combine that takes the crop, from what the shop
--     offers with it;
--   one of vanilla's own contract sets for the crop (MissionManager's
--     missionVehicles, which vanilla loads whether or not contracts are on,
--     maps' and mods' own included), by field size, its tractor held to the
--     Local farming setting's power (249). A trailed machine goes behind the
--     farmer's own medium tractor when that has the power;
--   whatever the store has whose file says it does the crop: a harvester
--     and a header offered with it, or a seeder their tractor can pull (a
--     map with contracts off has no sets, and a mod's crop no variant).
-- With none, the crop's left to the contractor.
--
-- Whether a machine really does the crop is only certain once it's loaded
-- (TCFarmerFieldAI.canDoCrop), so what its file says (canCut, canSow: nil
-- when it doesn't) only rules out what's known not to.
--
-- A machine here: { xmlFilename, configurations (nil: the default ones),
-- place ("front" or "back" of what drives it) }, or a fleet record.

TCLeasedKit = {}

-- Crops with work the AI's never been seen doing.
TCLeasedKit.EXCLUDED_FRUITS = { "RICE", "RICELONGGRAIN", "GRAPE", "OLIVE", "POPLAR" }

TCLeasedKit.SIZES = { "small", "medium", "large" }

local function getMission(work)
    if work == "harvest" then
        return HarvestMission
    elseif work == "sow" then
        return SowMission
    end
    return nil
end

function TCLeasedKit.isExcluded(fruitTypeIndex)
    for _, name in ipairs(TCLeasedKit.EXCLUDED_FRUITS) do
        if FruitType[name] ~= nil and FruitType[name] == fruitTypeIndex then
            return true
        end
    end
    return false
end

-- What the files say --------------------------------------------------------------------------

local function takesFruit(names, categories, fruitTypeIndex)
    if fruitTypeIndex == nil or g_fruitTypeManager == nil or (names == nil and categories == nil) then
        return nil
    end
    local indices = categories ~= nil and g_fruitTypeManager:getFruitTypeIndicesByCategoryNames(categories) or
        g_fruitTypeManager:getFruitTypeIndicesByNames(names)
    for _, index in ipairs(indices or {}) do
        if index == fruitTypeIndex then
            return true
        end
    end
    return false
end

-- Whether a header cuts a crop, or nil if its file doesn't say.
function TCLeasedKit.canCut(xmlFilename, fruitTypeIndex)
    local info = TheContractorFarmerFleet.getModelFileInfo(xmlFilename)
    if info == nil then
        return nil
    end
    return takesFruit(info.cutFruitTypes, info.cutFruitCategories, fruitTypeIndex)
end

-- Whether a seeder sows a crop, or nil if its file doesn't say.
function TCLeasedKit.canSow(xmlFilename, fruitTypeIndex)
    local info = TheContractorFarmerFleet.getModelFileInfo(xmlFilename)
    if info == nil then
        return nil
    end
    return takesFruit(info.sowFruitTypes, info.sowFruitCategories, fruitTypeIndex)
end

function TCLeasedKit.canDo(work, xmlFilename, fruitTypeIndex)
    if work == "harvest" then
        return TCLeasedKit.canCut(xmlFilename, fruitTypeIndex)
    end
    return TCLeasedKit.canSow(xmlFilename, fruitTypeIndex)
end

-- Vanilla's sets --------------------------------------------------------------------------------

-- A set as what drives it, then what goes on it, or nil if it isn't one we
-- can use. vehicles: vanilla's ({ filename, configurations }).
-- getSpecs(filename): its type's specializations, by name. The trailers and
-- tractors a set has for carting the crop, and its weights, are left out.
function TCLeasedKit.parseSet(vehicles, work, getSpecs)
    local tractor, drivenWorker, trailedWorker, header, topper = nil, nil, nil, nil, nil
    for _, vehicle in ipairs(vehicles) do
        local specs = getSpecs(vehicle.filename)
        if specs == nil then
            return nil
        end
        local isWorker
        if work == "harvest" then
            isWorker = specs.combine ~= nil
        else
            isWorker = specs.sowingMachine ~= nil
        end
        local entry = { xmlFilename = vehicle.filename, configurations = vehicle.configurations }
        if isWorker and specs.drivable ~= nil then
            drivenWorker = drivenWorker or entry
        elseif isWorker then
            trailedWorker = trailedWorker or entry
        elseif specs.drivable ~= nil then
            tractor = tractor or entry
        elseif work == "harvest" and specs.cutter ~= nil then
            header = header or entry
        elseif work == "harvest" and specs.fruitPreparer ~= nil then
            topper = topper or entry
        end
    end
    local result
    if drivenWorker ~= nil then
        result = { drivenWorker }
        if header ~= nil then
            header.place = "front"
            table.insert(result, header)
        end
    elseif trailedWorker ~= nil and tractor ~= nil then
        trailedWorker.place = "back"
        result = { tractor, trailedWorker }
    else
        return nil
    end
    if topper ~= nil then
        topper.place = "front"
        table.insert(result, topper)
    end
    return result
end

-- Vanilla's sets for a crop: size -> list of sets of vehicles.
function TCLeasedKit.getGroups(work, fruitTypeIndex)
    local mission = getMission(work)
    local manager = g_missionManager
    if mission == nil or mission.getVehicleVariant == nil or manager == nil or manager.missionVehicles == nil then
        return {}
    end
    local variant = mission.getVehicleVariant({ fruitTypeIndex = fruitTypeIndex })
    local result = {}
    for size, groups in pairs(manager.missionVehicles[mission.NAME] or {}) do
        result[size] = {}
        for _, group in ipairs(groups) do
            if group.variant == variant then
                table.insert(result[size], group.vehicles)
            end
        end
    end
    return result
end

-- The configurations vanilla's sets give a model, or nil (a saved outing's
-- machines, which are saved by model alone).
function TCLeasedKit.findConfigurations(work, xmlFilename)
    local mission = getMission(work)
    local manager = g_missionManager
    if mission == nil or manager == nil or manager.missionVehicles == nil then
        return nil
    end
    for _, size in ipairs(TCLeasedKit.SIZES) do
        for _, group in ipairs((manager.missionVehicles[mission.NAME] or {})[size] or {}) do
            for _, vehicle in ipairs(group.vehicles) do
                if vehicle.filename == xmlFilename then
                    return vehicle.configurations
                end
            end
        end
    end
    return nil
end

-- The size vanilla gives a field (AbstractFieldMission:getVehicleSize).
function TCLeasedKit.getFieldSize(areaHa)
    if areaHa > (AbstractFieldMission ~= nil and AbstractFieldMission.FIELD_SIZE_LARGE or 4) then
        return "large"
    elseif areaHa > (AbstractFieldMission ~= nil and AbstractFieldMission.FIELD_SIZE_MEDIUM or 1.5) then
        return "medium"
    end
    return "small"
end

-- The store -------------------------------------------------------------------------------------

-- What's found for a crop is kept for as long as the fleets' catalog is
-- (reading every header's file is slow): "work|fruit" -> list.
local storeKits, storeCatalog = {}, nil

-- The machines in the store that do a crop: harvest: lists of machines (a
-- harvester that cuts for itself, or one and its header); sow: seeders.
function TCLeasedKit.getStoreKits(work, fruitTypeIndex)
    local F = TheContractorFarmerFleet
    local catalog = F.buildCatalog()
    if catalog ~= storeCatalog then
        storeKits, storeCatalog = {}, catalog
    end
    local key = string.format("%s|%d", work, fruitTypeIndex)
    if storeKits[key] ~= nil then
        return storeKits[key]
    end
    local kits = {}
    if work == "harvest" then
        for _, model in ipairs(catalog.byRole[F.ROLE.COMBINE] or {}) do
            if TCLeasedKit.canCut(model.xmlFilename, fruitTypeIndex) then
                table.insert(kits, { { xmlFilename = model.xmlFilename } })
            else
                for _, header in ipairs(F.getHeaderChoices(model.xmlFilename)) do
                    if TCLeasedKit.canCut(header, fruitTypeIndex) then
                        table.insert(kits, { { xmlFilename = model.xmlFilename },
                            { xmlFilename = header, place = "front" } })
                    end
                end
            end
        end
    else
        for _, seeder in ipairs(F.getSeederChoices()) do
            if TCLeasedKit.canSow(seeder, fruitTypeIndex) then
                table.insert(kits, { { xmlFilename = seeder, place = "back" } })
            end
        end
    end
    storeKits[key] = kits
    return kits
end

-- Picking ----------------------------------------------------------------------------------------

-- The farmer's strongest medium tractor that's free, or nil.
local function getOwnTractor(farmer, isOut, getPower)
    return TheContractorFarmersAtWork.getTractors(farmer, isOut, getPower)[1]
end

local function pickFromStore(farmer, work, fruitTypeIndex, isOut, getPower, isUnsuited, random)
    local tractor = work == "sow" and getOwnTractor(farmer, isOut, getPower) or nil
    local power = tractor ~= nil and getPower(tractor.xmlFilename) or nil
    local choices = {}
    for _, kit in ipairs(TCLeasedKit.getStoreKits(work, fruitTypeIndex)) do
        local machines = kit
        if work == "sow" then
            local needed = TheContractorFarmerFleet.getNeededPower(kit[1].xmlFilename)
            machines = tractor ~= nil and (power == nil or needed == nil or needed <= power) and
                { tractor, kit[1] } or nil
        end
        if machines ~= nil and not isUnsuited(machines) then
            table.insert(choices, machines)
        end
    end
    return #choices > 0 and choices[random(1, #choices)] or nil
end

-- What a farmer comes with to do `work` on a crop their own machines
-- can't, what drives it first, or nil. isOut(farmerId, machineId),
-- getPower(xmlFilename), isUnsuited(machines): found not to do it before.
function TCLeasedKit.pick(farmer, work, fruitTypeIndex, areaHa, isOut, getPower, isUnsuited, random)
    local F = TheContractorFarmerFleet
    if getMission(work) == nil or TCLeasedKit.isExcluded(fruitTypeIndex) then
        return nil
    end
    if work == "harvest" then
        for _, combine in ipairs(F.getMachinesByRole(farmer, F.ROLE.COMBINE)) do
            if not isOut(farmer.id, combine.id) then
                local headers = {}
                for _, xmlFilename in ipairs(F.getHeaderChoices(combine.xmlFilename)) do
                    local machines = { combine, { xmlFilename = xmlFilename, place = "front" } }
                    if TCLeasedKit.canCut(xmlFilename, fruitTypeIndex) and not isUnsuited(machines) then
                        table.insert(headers, machines)
                    end
                end
                if #headers > 0 then
                    return headers[random(1, #headers)]
                end
            end
        end
    end

    local maxPower = F.getScaleTractors().maxLargePower
    local groups = TCLeasedKit.getGroups(work, fruitTypeIndex)
    local sizes = { TCLeasedKit.getFieldSize(areaHa) }
    for _, size in ipairs(TCLeasedKit.SIZES) do
        if size ~= sizes[1] then
            table.insert(sizes, size)
        end
    end
    -- Too strong a tractor for the setting only when there's nothing else.
    local tooStrong = {}
    for _, size in ipairs(sizes) do
        local sets = {}
        for _, vehicles in ipairs(groups[size] or {}) do
            local machines = TCLeasedKit.parseSet(vehicles, work, F.getModelSpecs)
            if machines ~= nil and not isUnsuited(machines) and
                    TCLeasedKit.canDo(work, (machines[2] or machines[1]).xmlFilename, fruitTypeIndex) ~= false then
                local own = nil
                if #machines == 2 and machines[2].place == "back" then
                    own = getOwnTractor(farmer, isOut, getPower)
                    local power = own ~= nil and getPower(own.xmlFilename) or nil
                    local needed = F.getNeededPower(machines[2].xmlFilename)
                    if power ~= nil and needed ~= nil and power >= needed then
                        machines[1] = own
                    else
                        own = nil
                    end
                end
                local isTractor = machines[2] ~= nil and machines[2].place == "back"
                local power = isTractor and own == nil and getPower(machines[1].xmlFilename) or nil
                table.insert(power ~= nil and maxPower ~= nil and power > maxPower and tooStrong or sets, machines)
            end
        end
        if #sets > 0 then
            return sets[random(1, #sets)]
        end
    end
    if #tooStrong > 0 then
        return tooStrong[random(1, #tooStrong)]
    end
    return pickFromStore(farmer, work, fruitTypeIndex, isOut, getPower, isUnsuited, random)
end
