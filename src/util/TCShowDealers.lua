-- The dealers' stands at the show (194): the pure half, every machine.
-- TheContractorShowDealers (src/business/ShowDealers.lua) picks the
-- tractors, puts them out and sells them on the server;
-- TCShowDealerWorld talks to the player at a stand.
--
--   Who comes: every brand that can sponsor the ploughing match
--     (TCPloughMatch.SPONSORS: New Holland, Massey Ferguson, Fendt, John
--     Deere), each with a stand of its own, as long as the store has a
--     medium tractor of theirs (CATEGORY) that fits a stand (MAX_SIZE).
--     The show's sponsor's stand is first, so it's the one that's there
--     when the entrance hasn't room for them all (orderStands).
--   Each stand's tractor: one of the brand's medium tractors, picked at
--     random when the show's set out (pickTractors), brand new, at a
--     discount of DISCOUNT_PERCENT (whole percents, picked then too).
--   The price: the tractor's own price as vanilla has it (its store price
--     with the configurations it came with: already EconomyScale's, never
--     scaled again) less the discount (getPrice).
--   Talking to the dealer: its stats as the shop shows them (STATS, the
--     shop's own spec types), the list price and the show price, and the
--     sale (ANSWER).
--   Hire purchase (196, only with FS25_HirePurchasing: TCHirePurchase):
--     the show price financed on the mod's own deal, its terms picked from
--     FINANCE (getFinanceTerms) by index, so the server works the amounts
--     out from the stand's price itself.
--
-- Tested in tests/test_showDealers.lua.

TCShowDealers = {}

-- The store category the tractors come from.
TCShowDealers.CATEGORY = "TRACTORSM"
-- The discount, in whole percents, from and to.
TCShowDealers.DISCOUNT_PERCENT = { 15, 20 }
-- The most a tractor can take on a stand (metres: its store size).
TCShowDealers.MAX_SIZE = { width = 3.4, length = 7.0 }

-- The shop's spec types the dealer talks about, in the order said.
TCShowDealers.STATS = { "power", "maxSpeed", "transmission", "fuel", "weight" }

-- The buyer's answer from the server (TCShowDealerBuyEvent).
TCShowDealers.ANSWER = {
    BOUGHT = 1,         -- value: what was paid
    SOLD = 2,           -- someone bought it first, or it's not there
    CANT_AFFORD = 3,
    CLOSED = 4,         -- the stands aren't open
    NO_PERMISSION = 5,  -- the player may not buy vehicles for their farm
    NO_FINANCE = 6,     -- hire purchase asked for, but not to be had (196)
}

-- Hire purchase's terms (196), each picked by its index: the deposit and
-- the final fee in whole percents of the show price (the mod's own, from
-- its dialog, which doesn't share them), the term in years (the user's
-- pick for the show: fewer than the mod's 1-10, as conversation answers).
TCShowDealers.FINANCE = {
    DEPOSIT_PERCENTS = { 5, 10, 20, 30, 40, 50 },
    YEARS = { 3, 4, 5, 10 },
    FINAL_FEE_PERCENTS = { 0, 10, 20, 30 },
}
local ANSWER = TCShowDealers.ANSWER

-- How many variants each line has (tc_showDealer_<line>_<n>). Text only: a
-- client picks one as it likes.
TCShowDealers.LINES = {
    greet = 3,
    soldOut = 2,
    bought = 2,
    sold = 1,
    cantAfford = 2,
    closed = 1,
    noPermission = 1,
    later = 3,
    thinking = 2,
    boughtFinance = 2,
    noFinance = 1,
}

function TCShowDealers.getLineKey(name, index)
    return string.format("tc_showDealer_%s_%d", name, index)
end

-- The line for the server's answer, or nil.
function TCShowDealers.getAnswerLine(answer)
    if answer == ANSWER.BOUGHT then
        return "bought"
    elseif answer == ANSWER.SOLD then
        return "sold"
    elseif answer == ANSWER.CANT_AFFORD then
        return "cantAfford"
    elseif answer == ANSWER.NO_PERMISSION then
        return "noPermission"
    elseif answer == ANSWER.CLOSED then
        return "closed"
    elseif answer == ANSWER.NO_FINANCE then
        return "noFinance"
    end
    return nil
end

-- A candidate fits a stand (its store size; one without a size does).
function TCShowDealers.fits(candidate)
    return (candidate.width or 0) <= TCShowDealers.MAX_SIZE.width and
        (candidate.length or 0) <= TCShowDealers.MAX_SIZE.length
end

-- The stands (pure): from candidates { brand (BrandManager's name),
-- xmlFilename, width, length }, one stand for each brand of brands (in
-- that order) with a candidate that fits: { brand, xmlFilename, discount
-- (a fraction) }, its tractor picked at random among the brand's (random(n):
-- 1..n, in file order, so a pick's the same for the same roll) and its
-- discount a whole percent of DISCOUNT_PERCENT (randomInt(a, b)).
function TCShowDealers.pickTractors(candidates, brands, random, randomInt)
    local byBrand = {}
    for _, candidate in ipairs(candidates) do
        if candidate.brand ~= nil and candidate.xmlFilename ~= nil and TCShowDealers.fits(candidate) then
            byBrand[candidate.brand] = byBrand[candidate.brand] or {}
            table.insert(byBrand[candidate.brand], candidate)
        end
    end
    local stands = {}
    for _, brand in ipairs(brands) do
        local tractors = byBrand[brand]
        if tractors ~= nil then
            table.sort(tractors, function(a, b)
                return a.xmlFilename < b.xmlFilename
            end)
            local tractor = tractors[random(#tractors)]
            local percent = randomInt(TCShowDealers.DISCOUNT_PERCENT[1], TCShowDealers.DISCOUNT_PERCENT[2])
            table.insert(stands, { brand = brand, xmlFilename = tractor.xmlFilename, discount = percent / 100 })
        end
    end
    return stands
end

-- The stands in the order they're laid out (pure): the sponsor's first
-- (it's the one that's there when there's room for one), the rest as
-- they were. Returns a new list.
function TCShowDealers.orderStands(stands, sponsor)
    local ordered = {}
    for _, stand in ipairs(stands) do
        if stand.brand == sponsor then
            table.insert(ordered, stand)
        end
    end
    for _, stand in ipairs(stands) do
        if stand.brand ~= sponsor then
            table.insert(ordered, stand)
        end
    end
    return ordered
end

-- The show price (pure): the list price less the discount, to the nearest
-- whole unit.
function TCShowDealers.getPrice(listPrice, discount)
    return math.floor((listPrice or 0) * (1 - (discount or 0)) + 0.5)
end

-- The discount as the dealer says it: a whole percent.
function TCShowDealers.getPercent(discount)
    return math.floor((discount or 0) * 100 + 0.5)
end

-- A deposit (pure): percent of price, in whole money.
function TCShowDealers.getDeposit(price, depositIndex)
    local percent = TCShowDealers.FINANCE.DEPOSIT_PERCENTS[depositIndex or 0]
    if percent == nil then
        return nil
    end
    return math.floor((price or 0) * percent / 100 + 0.5)
end

-- The deposits a farm can put down (pure): { { index, amount, percent } }
-- of FINANCE's, those balance covers, smallest first.
function TCShowDealers.getDepositOptions(price, balance)
    local options = {}
    for index, percent in ipairs(TCShowDealers.FINANCE.DEPOSIT_PERCENTS) do
        local amount = TCShowDealers.getDeposit(price, index)
        if amount <= (balance or 0) then
            table.insert(options, { index = index, amount = amount, percent = percent })
        end
    end
    return options
end

-- A hire purchase deal's terms (pure) from the indices picked ({ deposit,
-- years, plan }: FINANCE's DEPOSIT_PERCENTS, YEARS, FINAL_FEE_PERCENTS) on
-- a show price: { deposit, months, finalFee } in whole money, or nil for
-- an index that isn't one.
function TCShowDealers.getFinanceTerms(price, finance)
    if finance == nil or price == nil or price <= 0 then
        return nil
    end
    local deposit = TCShowDealers.getDeposit(price, finance.deposit)
    local years = TCShowDealers.FINANCE.YEARS[finance.years or 0]
    local feePercent = TCShowDealers.FINANCE.FINAL_FEE_PERCENTS[finance.plan or 0]
    if deposit == nil or years == nil or feePercent == nil then
        return nil
    end
    return {
        deposit = deposit,
        months = years * 12,
        finalFee = math.floor(price * feePercent / 100 + 0.5),
    }
end
