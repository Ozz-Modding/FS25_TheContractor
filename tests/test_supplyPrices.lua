-- Issue 59: a job's supplies are priced at the shop pallet's price and its
-- fuel at the farm's diesel tank's, never at vanilla's helper cost (which
-- the difficulty scales: 0.4 on easy).

local fakes = dofile("tests/fakes.lua")

local PALLET = "data/objects/pallets/fertilizerBag.xml"

-- getCostPerLiter as vanilla's: the difficulty's multiplier unless
-- useMultiplier is false. Records each call's useMultiplier.
local function setup()
    local world = stubs.install()
    world.costCalls = {}
    g_currentMission.economyManager.getCostPerLiter = function(_, fillTypeIndex, useMultiplier)
        table.insert(world.costCalls, useMultiplier)
        local base = fillTypeIndex == FillType.DIESEL and 1.6 or 0.5
        return (useMultiplier == false) and base or base * 0.4
    end
    return world
end

-- A shop with one pallet of fertiliser: price and capacity.
local function addPallet(world, price, capacity)
    local fillTypes = {}
    local getFillTypeByIndex = g_fillTypeManager.getFillTypeByIndex
    g_fillTypeManager.getFillTypeByIndex = function(manager, index)
        local fillType = getFillTypeByIndex(manager, index)
        if index == FillType.FERTILIZER then
            fillTypes[index] = fillTypes[index] or { name = fillType.name, title = fillType.title,
                palletFilename = PALLET }
            return fillTypes[index]
        end
        return fillType
    end
    local storeItem = { xmlFilename = PALLET, price = price }
    g_storeManager = {
        getItemByXMLFilename = function(_, filename)
            return filename == PALLET and storeItem or nil
        end,
    }
    g_currentMission.economyManager.getBuyPrice = function(_, item)
        return item.price
    end
    TCSupplyPrices.readPalletCapacity = function(filename)
        return filename == PALLET and capacity or nil
    end
end

-- A buying station selling diesel at a price, owned by farmId.
local function addStation(world, price, farmId, fillTypeIndex)
    BuyingStation = BuyingStation or {}
    world.stations = world.stations or {}
    local station = {
        isa = function(_, class)
            return class == BuyingStation
        end,
        getIsFillTypeSupported = function(_, index)
            return index == (fillTypeIndex or FillType.DIESEL)
        end,
        getEffectiveFillTypePrice = function()
            return price
        end,
        getOwnerFarmId = function()
            return farmId
        end,
    }
    table.insert(world.stations, station)
    g_currentMission.storageSystem.getLoadingStations = function()
        return world.stations
    end
    return station
end

test("a product is priced at the shop pallet's price a litre", function()
    local world = setup()
    addPallet(world, 450, 2000)

    assertNear(TCSupplyPrices.getSupplyPricePerLiter(FillType.FERTILIZER), 0.225, 1e-9)
    assertEquals(#world.costCalls, 0, "no helper cost read")
end)

test("a product with no pallet is vanilla's price with no difficulty in it", function()
    local world = setup()
    addPallet(world, 450, 2000)

    assertNear(TCSupplyPrices.getSupplyPricePerLiter(FillType.SEEDS), 0.5, 1e-9)
    assertEquals(world.costCalls[1], false, "useMultiplier off")
end)

test("a pallet with no capacity falls back to vanilla's base price", function()
    local world = setup()
    addPallet(world, 450, nil)

    assertNear(TCSupplyPrices.getSupplyPricePerLiter(FillType.FERTILIZER), 0.5, 1e-9)
end)

test("the logbook prices a job's supplies at the pallet's price", function()
    local world = setup()
    fakes.installContractor(world)
    world:load("src/business/Logbook.lua")
    addPallet(world, 450, 2000)

    local supplies = TheContractorLogbook.getSuppliesUsed({ FERTILIZER = 3778 })

    assertNear(supplies[1].cost, 3778 * 0.225, 1e-6)
end)

test("fuel is priced at the farm's own diesel tank before any other station", function()
    local world = setup()
    addStation(world, 1.2, 0)
    addStation(world, 1.5, 1)
    addStation(world, 1.1, 2)

    assertNear(TCSupplyPrices.getFuelPricePerLiter(FillType.DIESEL, 1), 1.5, 1e-9)
    assertEquals(#world.costCalls, 0)
end)

test("a farm with no diesel tank pays the cheapest station's price", function()
    local world = setup()
    addStation(world, 1.2, 0)
    addStation(world, 1.1, 2)

    assertNear(TCSupplyPrices.getFuelPricePerLiter(FillType.DIESEL, 1), 1.1, 1e-9)
end)

test("a station that doesn't sell the fuel is never its price", function()
    local world = setup()
    addStation(world, 0.3, 1, FillType.DEF)
    local other = addStation(world, 0.2, 1)
    other.isa = function()
        return false
    end

    assertNear(TCSupplyPrices.getFuelPricePerLiter(FillType.DIESEL, 1), 1.6, 1e-9, "base price")
    assertEquals(world.costCalls[1], false, "useMultiplier off")
end)

test("a job's fuel is charged at the farm's diesel tank's price", function()
    local world = setup()
    fakes.installContractor(world)
    local tractor = world:addVehicle({ dieselUsagePerHour = 40, fuelStep = 2 })
    local job = world:addJob({ workerId = 3, vehicles = { tractor }, working = true })
    addStation(world, 1.5, job.farmId)
    TCJobSupplies.update(TCJobSupplies.POLL_INTERVAL_MS)

    Motorized.updateConsumers(tractor, 16, 1)

    assertNear(job.fuelCost, 2 * 1.5, 1e-9, "the tank's price")
    assertEquals(#world.costCalls, 0, "no helper cost read")
end)
