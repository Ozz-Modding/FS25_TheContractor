-- FS25_RealisticSeeder (202, GitHub issue 31): that mod adds a seed per
-- crop (SEED_WHEAT, SEED_BARLEY, ... - "SEED_" and the crop's fruit type
-- name) in pallets, big bags, bags and seed silos. A seeder takes the ones
-- for the crops it can sow beside vanilla's SEEDS, and once filled with
-- one it sows only that crop (its seed choice is locked to it).
--
-- So a sow job's seed tanks (TCJobSupplies.getTanks) take the job's crop's
-- seed as well as SEEDS, and never another crop's: another crop's seed in
-- the hopper would sow that crop, so it holds the job as "wrongFill". In
-- the Supplies tab they're another mod's products (TCJobSupplies.
-- isModProduct), listed only while the farm has some.
--
-- Nothing of the mod's is called: its fill types are read by name, so
-- without it these find nothing.

TCRealisticSeeder = {}

TCRealisticSeeder.PREFIX = "SEED_"

-- The fill type index of a crop's own seed, or nil (no such seed: the mod
-- isn't loaded, or it has none for this crop).
function TCRealisticSeeder.getCropSeedFillType(fruitTypeIndex)
    if fruitTypeIndex == nil or g_fruitTypeManager == nil then
        return nil
    end
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    if fruitType == nil or fruitType.name == nil then
        return nil
    end
    return g_fillTypeManager:getFillTypeIndexByName(TCRealisticSeeder.PREFIX .. fruitType.name)
end

-- Whether a fill type is some crop's own seed.
function TCRealisticSeeder.isCropSeed(fillTypeIndex)
    local name = g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex)
    if name == nil or g_fruitTypeManager == nil or
        name:sub(1, #TCRealisticSeeder.PREFIX) ~= TCRealisticSeeder.PREFIX then
        return false
    end
    return g_fruitTypeManager:getFruitTypeByName(name:sub(#TCRealisticSeeder.PREFIX + 1)) ~= nil
end

-- Every crop's own seed the game knows, in the crops' order.
function TCRealisticSeeder.getCropSeedFillTypes()
    local result = {}
    if g_fruitTypeManager == nil then
        return result
    end
    for _, fruitType in ipairs(g_fruitTypeManager:getFruitTypes() or {}) do
        local fillTypeIndex = TCRealisticSeeder.getCropSeedFillType(fruitType.index)
        if fillTypeIndex ~= nil then
            table.insert(result, fillTypeIndex)
        end
    end
    return result
end
