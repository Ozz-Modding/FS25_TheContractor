-- Crop seed mods (202): FS25_RealisticSeeder and FS25_realSeeders each add
-- a seed per crop, in pallets, big bags, bags and seed silos. Realistic
-- Seeder names them "SEED_" and the crop's fruit type name (SEED_WHEAT,
-- SEED_BARLEY, ...), Real Seeders the crop's name and "_SEEDS"
-- (WHEAT_SEEDS, ...). A seeder takes the ones for the crops it can sow
-- beside vanilla's SEEDS, and sows the crop of the seed it's filled with.
--
-- So a sow job's seed tanks (TCJobSupplies.getTanks) take the job's crop's
-- seed as well as SEEDS, and never another crop's: another crop's seed in
-- the hopper would sow that crop, so it holds the job as "wrongFill". In
-- the Supplies tab they're another mod's products (TCJobSupplies.
-- isModProduct), listed only while the farm has some.
--
-- Nothing of either mod's is called: their fill types are read by name, so
-- without them these find nothing.

TCRealisticSeeder = {}

-- How each mod names a crop's seed: { prefix, suffix } around the fruit
-- type name. A crop with seed under both takes the first found.
TCRealisticSeeder.NAMINGS = {
    { prefix = "SEED_", suffix = "" },   -- FS25_RealisticSeeder
    { prefix = "", suffix = "_SEEDS" },  -- FS25_realSeeders
}

-- The fill type index of a crop's own seed, or nil (no such seed: neither
-- mod is loaded, or it has none for this crop).
function TCRealisticSeeder.getCropSeedFillType(fruitTypeIndex)
    if fruitTypeIndex == nil or g_fruitTypeManager == nil then
        return nil
    end
    local fruitType = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    if fruitType == nil or fruitType.name == nil then
        return nil
    end
    for _, naming in ipairs(TCRealisticSeeder.NAMINGS) do
        local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(naming.prefix .. fruitType.name .. naming.suffix)
        if fillTypeIndex ~= nil then
            return fillTypeIndex
        end
    end
    return nil
end

-- Whether a fill type is some crop's own seed.
function TCRealisticSeeder.isCropSeed(fillTypeIndex)
    local name = g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex)
    if name == nil or g_fruitTypeManager == nil then
        return false
    end
    for _, naming in ipairs(TCRealisticSeeder.NAMINGS) do
        local prefixLength, suffixLength = #naming.prefix, #naming.suffix
        if #name > prefixLength + suffixLength and name:sub(1, prefixLength) == naming.prefix and
            name:sub(#name - suffixLength + 1) == naming.suffix and
            g_fruitTypeManager:getFruitTypeByName(name:sub(prefixLength + 1, #name - suffixLength)) ~= nil then
            return true
        end
    end
    return false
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
