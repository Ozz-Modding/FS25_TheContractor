-- FS25_HirePurchasing (the user's own mod), for 196's show dealers: a
-- tractor bought on a hire purchase deal. Everything of the mod's is
-- reached here, found by its functions and nil-checked, and a missing one
-- hides the option (isAvailable): never call the mod anywhere else.
--
-- The mod's deal is its LeaseDeal (deposit, months, final fee: its own
-- interest rate and monthly payment, so ours always match its menu), held
-- in g_currentMission.LeasingOptions on every machine and announced by its
-- NewLeaseDealEvent. Once a deal's registered the mod does the rest: the
-- monthly payments, the final fee, settling early, settling when the
-- vehicle's sold, its menu and the vehicle's info box. Its classes live in
-- its own mod environment, reached through LeasingOptions' functions (as
-- FS25_UsedEquipmentYards does), since its dialog's buying is the shop's
-- (a new vehicle from the store) and can't take a vehicle already out.
--
-- Tested in tests/test_showDealers.lua.

TCHirePurchase = {}

TCHirePurchase.MOD_NAME = "FS25_HirePurchasing"

-- The mod's LeasingOptions, or nil.
local function getLeasingOptions()
    if g_modIsLoaded == nil or not g_modIsLoaded[TCHirePurchase.MOD_NAME] then
        return nil
    end
    local options = g_currentMission ~= nil and g_currentMission.LeasingOptions or nil
    if options == nil or type(options.registerLeaseDeal) ~= "function" or type(options.generateId) ~= "function" then
        return nil
    end
    return options
end

-- The mod's environment (its LeaseDeal, NewLeaseDealEvent), or nil.
local function getEnv()
    local options = getLeasingOptions()
    if options == nil then
        return nil
    end
    local env = getfenv(options.registerLeaseDeal)
    if env == nil or env.LeaseDeal == nil or type(env.LeaseDeal.new) ~= "function" or
            env.LeaseDeal.TYPE == nil or env.LeaseDeal.TYPE.HIRE_PURCHASE == nil or
            env.NewLeaseDealEvent == nil or type(env.NewLeaseDealEvent.new) ~= "function" then
        return nil
    end
    return env
end

-- Whether a vehicle can be bought on hire purchase here (the mod's in and
-- everything we use of it is there).
function TCHirePurchase.isAvailable()
    return getEnv() ~= nil
end

-- Whether the shop would lease a store item (the mod finances only those).
function TCHirePurchase.isLeasable(xmlFilename)
    local storeItem = g_storeManager ~= nil and xmlFilename ~= nil and
        g_storeManager:getItemByXMLFilename(xmlFilename) or nil
    if storeItem == nil then
        return false
    end
    if StoreItemUtil == nil or StoreItemUtil.getIsLeasable == nil then
        return true
    end
    return StoreItemUtil.getIsLeasable(storeItem) == true
end

-- A hire purchase deal (not registered): baseCost, deposit and finalFee in
-- whole money, over months. nil without the mod.
function TCHirePurchase.newDeal(baseCost, deposit, months, finalFee)
    local env = getEnv()
    if env == nil then
        return nil
    end
    return env.LeaseDeal.new(env.LeaseDeal.TYPE.HIRE_PURCHASE, baseCost, deposit, months, finalFee, 0)
end

-- What a deal comes to, as the mod works it out: { rate (a fraction a
-- year), monthly, finalFee, total (deposit included) }, or nil without
-- the mod.
function TCHirePurchase.getQuote(baseCost, deposit, months, finalFee)
    local deal = TCHirePurchase.newDeal(baseCost, deposit, months, finalFee)
    if deal == nil or deal.getInterestRate == nil or deal.getMonthlyPayment == nil or deal.getTotalCost == nil then
        return nil
    end
    return {
        rate = deal:getInterestRate(),
        monthly = deal:getMonthlyPayment(),
        finalFee = finalFee,
        total = deal:getTotalCost(),
    }
end

-- Server: a deal from another save (244) carried on with a copy of its
-- vehicle, as far through as it was. terms: { baseCost, deposit,
-- durationMonths, finalFee, monthsPaid }. Returns whether it was.
function TCHirePurchase.resume(terms, farmId, vehicle)
    local deal = TCHirePurchase.newDeal(terms.baseCost, terms.deposit, terms.durationMonths, terms.finalFee)
    if deal == nil then
        return false
    end
    deal.monthsPaid = terms.monthsPaid
    return TCHirePurchase.register(deal, farmId, vehicle)
end

-- Server: a deal made with newDeal taken out on a vehicle by a farm,
-- registered with the mod here and sent to every client (as its own
-- NewLeaseDealEvent does). Returns whether it was.
function TCHirePurchase.register(deal, farmId, vehicle)
    local options = getLeasingOptions()
    local env = getEnv()
    if options == nil or env == nil or deal == nil or vehicle == nil then
        return false
    end
    deal.farmId = farmId
    deal.objectId = NetworkUtil.getObjectId(vehicle)
    deal.vehicle = vehicle.uniqueId or (vehicle.getUniqueId ~= nil and vehicle:getUniqueId()) or ""
    options:registerLeaseDeal(deal)
    if type(options.checkObjectIds) == "function" then
        options:checkObjectIds()
    end
    if g_server ~= nil then
        g_server:broadcastEvent(env.NewLeaseDealEvent.new(deal))
    end
    return true
end
