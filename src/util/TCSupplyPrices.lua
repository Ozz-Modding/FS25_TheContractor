-- What the farm really pays for a litre of what a job uses up (issue 59).
--
-- Vanilla's getCostPerLiter isn't that: it's the helper's running cost,
-- scaled by the difficulty's COST_MULTIPLIER (0.4 on easy), while nothing
-- the player buys is. The shop's pallets are the store item's own price,
-- whatever the difficulty, and fuel stations (the farm's diesel tank too)
-- charge diesel and DEF at x1 and the station's priceScale. Buying-station
-- silos and pallet buying stations charge PRICE_MULTIPLIER (3 on easy), so
-- a product isn't priced from them.
--
--   getSupplyPricePerLiter   a product (lime, seed, fertiliser, ...): the
--                            shop pallet's price over its capacity.
--   getFuelPricePerLiter     a machine's fuel (diesel, FS25_RedDiesel's):
--                            refilling the farm's own diesel tank, or the
--                            cheapest station that sells it if it has none.
--
-- Either falls back to vanilla's price with no difficulty in it
-- (getCostPerLiter(fillType, false), as Sprayer and SowingMachine charge).
-- Every amount here is read from vanilla's price getters (getBuyPrice, a
-- station's price, getCostPerLiter), so it's EconomyScale's already and
-- never goes through TCEconomyScale.

TCSupplyPrices = {}

TCSupplyPrices.PALLET_CAPACITY_KEY = "vehicle.fillUnit.fillUnitConfigurations.fillUnitConfiguration(0).fillUnits" ..
    ".fillUnit(0)#capacity"

-- A pallet's capacity by its xml filename, read once a session.
local palletCapacities = {}

-- The litres a pallet's xml says it holds, or nil. Through XMLFile, not
-- the legacy API: vanilla's pallets are a parentFile (bigBagPallet.xml)
-- with their capacity <set> over it, which only XMLFile resolves.
function TCSupplyPrices.readPalletCapacity(xmlFilename)
    if xmlFilename == nil or XMLFile == nil or XMLFile.load == nil then
        return nil
    end
    if palletCapacities[xmlFilename] == nil then
        local xmlFile = XMLFile.load("tcPalletCapacity", xmlFilename)
        if xmlFile == nil then
            return nil
        end
        palletCapacities[xmlFilename] = xmlFile:getFloat(TCSupplyPrices.PALLET_CAPACITY_KEY) or false
        xmlFile:delete()
    end
    return palletCapacities[xmlFilename] or nil
end

-- vanilla's price with no difficulty in it, or 0.
local function getBasePricePerLiter(fillTypeIndex)
    local economyManager = g_currentMission.economyManager
    if fillTypeIndex == nil or economyManager == nil or economyManager.getCostPerLiter == nil then
        return 0
    end
    return economyManager:getCostPerLiter(fillTypeIndex, false) or 0
end

-- The shop pallet's price a litre, or nil when the product has none.
function TCSupplyPrices.getPalletPricePerLiter(fillTypeIndex)
    local fillType = fillTypeIndex ~= nil and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex) or nil
    local economyManager = g_currentMission.economyManager
    if fillType == nil or fillType.palletFilename == nil or g_storeManager == nil or economyManager == nil or
        economyManager.getBuyPrice == nil then
        return nil
    end
    local storeItem = g_storeManager:getItemByXMLFilename(fillType.palletFilename)
    local capacity = storeItem ~= nil and TCSupplyPrices.readPalletCapacity(storeItem.xmlFilename) or nil
    if capacity == nil or capacity <= 0 then
        return nil
    end
    local price = economyManager:getBuyPrice(storeItem)
    return price ~= nil and price / capacity or nil
end

-- A product's price a litre: the shop pallet's, else vanilla's base.
function TCSupplyPrices.getSupplyPricePerLiter(fillTypeIndex)
    return TCSupplyPrices.getPalletPricePerLiter(fillTypeIndex) or getBasePricePerLiter(fillTypeIndex)
end

-- What a station selling the fuel charges a litre: the farm's own (its
-- diesel tank) if it has one, else the cheapest. nil when none sells it.
function TCSupplyPrices.getStationPricePerLiter(fillTypeIndex, farmId)
    local storageSystem = g_currentMission.storageSystem
    if fillTypeIndex == nil or storageSystem == nil or storageSystem.getLoadingStations == nil or
        BuyingStation == nil then
        return nil
    end
    local ownPrice, cheapest = nil, nil
    for _, station in pairs(storageSystem:getLoadingStations()) do
        if station.isa ~= nil and station:isa(BuyingStation) and station.getEffectiveFillTypePrice ~= nil and
            station:getIsFillTypeSupported(fillTypeIndex) then
            local price = station:getEffectiveFillTypePrice(fillTypeIndex)
            if price ~= nil then
                if farmId ~= nil and station.getOwnerFarmId ~= nil and station:getOwnerFarmId() == farmId and
                    (ownPrice == nil or price < ownPrice) then
                    ownPrice = price
                end
                if cheapest == nil or price < cheapest then
                    cheapest = price
                end
            end
        end
    end
    return ownPrice or cheapest
end

-- A machine's fuel's price a litre for this farm: its diesel tank's (or a
-- station's), else vanilla's base.
function TCSupplyPrices.getFuelPricePerLiter(fillTypeIndex, farmId)
    return TCSupplyPrices.getStationPricePerLiter(fillTypeIndex, farmId) or getBasePricePerLiter(fillTypeIndex)
end
