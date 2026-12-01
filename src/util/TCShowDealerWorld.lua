-- The dealers' stands at the show (194), on each machine with a client: the
-- talk with a dealer at their stand. TCShowStandsWorld puts each dealer
-- there (a stall of role TCShowScene.DEALER_ROLE, in front of their
-- tractor) and hands a player who walks up to them here. All of it's one
-- conversation (TCConversation, vanilla's NPC chat), everything said from
-- the synced stands (ShowDealers) and the store:
--
--   A stand that's sold its tractor: the dealer's sold out, and that's all.
--   Otherwise: the tractor by name; "Tell me about it" (its stats as the
--     shop shows them: TCShowDealers.STATS through the shop's own spec
--     types, the tractor itself once it's streamed in, the store's
--     defaults until then), "What's the show price?" (the list price, the
--     discount and the show price), or just looking.
--   "I'll take it": then it's the server's (TheContractorShowDealers:
--     handleBuy, through TCShowDealerBuyEvent from a client), and the
--     answer's said back.
--   "Can I pay on hire purchase?" (196: only with FS25_HirePurchasing and
--     a tractor the shop would lease, TCHirePurchase): the deposit (those
--     the farm can pay, each with the mod's rate for it), the term
--     (TCShowDealers.FINANCE's years), the plan (the final fee, each with
--     its monthly payment and total, the mod's own figures), the whole
--     deal said back, and "Sign" buys it as above with the terms.

TCShowDealerWorld = {}

local ANSWER = TCShowDealers.ANSWER

-- Requests sent to the server, waiting for an answer: token -> onAnswer.
TCShowDealerWorld.pending = {}
TCShowDealerWorld.nextToken = 1
-- The stand being talked at (an index of ShowDealers').
TCShowDealerWorld.index = nil

local function getTC()
    return g_currentMission ~= nil and g_currentMission.TheContractor or nil
end

local function getText(key)
    return g_i18n:getText(key)
end

-- A random variant of a line (text only, so any machine picks its own).
local function line(name)
    local count = TCShowDealers.LINES[name] or 1
    return getText(TCShowDealers.getLineKey(name, math.random(1, count)))
end

local function money(amount)
    return g_i18n:formatMoney(amount or 0, 0, true, true)
end

local function sayAndFinish(text)
    TCConversation.say(text, {}, function()
        TCConversation.finish()
    end)
end

-- Asking the server ---------------------------------------------------------------------------------

-- Sends a buy for the local player's farm (finance: nil, or hire
-- purchase's terms by index); onAnswer(answer, value) when the answer
-- comes (straight away on the server).
function TCShowDealerWorld.request(index, onAnswer, finance)
    local tc = getTC()
    local farmId = g_currentMission:getFarmId()
    if g_currentMission:getIsServer() then
        local answer, value = tc.ShowDealers:handleBuy(farmId, index, nil, finance)
        if onAnswer ~= nil then
            onAnswer(answer, value)
        end
        return
    end
    local token = TCShowDealerWorld.nextToken
    TCShowDealerWorld.nextToken = token + 1
    TCShowDealerWorld.pending[token] = onAnswer
    g_client:getServerConnection():sendEvent(TCShowDealerBuyEvent.newRequest(farmId, index, token, finance))
end

-- A client (TCShowDealerBuyEvent): the server's answer to a buy.
function TCShowDealerWorld.onAnswer(token, answer, value)
    local onAnswer = TCShowDealerWorld.pending[token]
    TCShowDealerWorld.pending[token] = nil
    if onAnswer ~= nil then
        onAnswer(answer, value)
    end
end

-- What's said ------------------------------------------------------------------------------------------

-- The tractor's name as the store has it, without the brand (the dealer's
-- is the brand).
local function getModelName(stand)
    local storeItem = g_storeManager:getItemByXMLFilename(stand.xmlFilename)
    return storeItem ~= nil and storeItem.name or stand.xmlFilename
end

-- The stand's tractor if it's streamed in here, else nil.
local function getVehicle(stand)
    local vehicle = stand.vehicleId ~= nil and NetworkUtil.getObject(stand.vehicleId) or nil
    if vehicle == nil or vehicle.isDeleted or vehicle.configurations == nil then
        return nil
    end
    return vehicle
end

-- The tractor's stats as the shop shows them, each in its phrase
-- (tc_showDealer_stat_<name>), in STATS' order: a list of texts. Empty
-- without the shop's spec types.
function TCShowDealerWorld.getStats(stand)
    local stats = {}
    local storeItem = g_storeManager:getItemByXMLFilename(stand.xmlFilename)
    if storeItem == nil or g_storeManager.getSpecTypeByName == nil then
        return stats
    end
    if StoreItemUtil ~= nil and StoreItemUtil.loadSpecsFromXML ~= nil then
        StoreItemUtil.loadSpecsFromXML(storeItem)
    end
    if storeItem.specs == nil then
        return stats
    end
    local vehicle = getVehicle(stand)
    for _, name in ipairs(TCShowDealers.STATS) do
        local specType = g_storeManager:getSpecTypeByName(name)
        local value = specType ~= nil and specType.getValueFunc ~= nil and
            specType.getValueFunc(storeItem, vehicle, vehicle ~= nil and vehicle.configurations or nil) or nil
        if type(value) == "string" and value ~= "" then
            -- The shop's tank spec can run to two lines (diesel and AdBlue).
            value = string.gsub(value, "%s*\n%s*", ", ")
            table.insert(stats, string.format(getText("tc_showDealer_stat_" .. name), value))
        end
    end
    return stats
end

-- The dealer's line about the tractor's stats.
local function describe(stand)
    local stats = TCShowDealerWorld.getStats(stand)
    if #stats == 0 then
        return string.format(getText("tc_showDealer_noStats"), getModelName(stand))
    end
    return string.format(getText("tc_showDealer_stats"), getModelName(stand), table.concat(stats, ", "))
end

-- The dealer's line about the price.
local function describePrice(stand)
    return string.format(getText("tc_showDealer_price"), money(stand.listPrice), TCShowDealers.getPercent(stand.discount),
        money(stand.price))
end

-- The conversation ----------------------------------------------------------------------------------------

local function getStand()
    local dealers = getTC().ShowDealers
    return dealers ~= nil and dealers:getStand(TCShowDealerWorld.index) or nil
end

-- Asks and, until the answer, the dealer's doing the paperwork (none on the
-- server: the answer's there at once). finance: nil, or hire purchase's
-- terms by index.
local function buy(stand, finance)
    local session = TCConversation.getSession()
    if not g_currentMission:getIsServer() then
        sayAndFinish(line("thinking"))
    end
    TCShowDealerWorld.request(TCShowDealerWorld.index, function(answer, value)
        if TCConversation.getSession() ~= session then
            return
        end
        local name = TCShowDealers.getAnswerLine(answer)
        if name == nil then
            TCConversation.finish()
            return
        end
        if answer == ANSWER.BOUGHT and finance ~= nil then
            name = "boughtFinance"
        end
        local text = line(name)
        if answer == ANSWER.BOUGHT then
            text = string.format(text, getModelName(stand))
        end
        sayAndFinish(text)
    end, finance)
end

local menu

-- Answers picked from a list (texts) with "Actually, never mind" on the
-- end: onPick(stand, index) with the stand as it is now. Backing out ends
-- the talk; the stand sold meanwhile, the dealer's sold out.
local function ask(text, options, onPick)
    local count = #options
    table.insert(options, getText("tc_showDealer_finance_cancel"))
    TCConversation.say(text, options, function(index)
        local now = getStand()
        if index == nil then
            TCConversation.finish()
        elseif now == nil or TheContractorShowDealers.isSold(now) then
            sayAndFinish(line("soldOut"))
        elseif index > count then
            sayAndFinish(line("later"))
        else
            onPick(now, index)
        end
    end)
end

-- Whether the stand's tractor can be had on hire purchase here.
function TCShowDealerWorld.canFinance(stand)
    return stand ~= nil and stand.price ~= nil and TCHirePurchase.isAvailable() and
        TCHirePurchase.isLeasable(stand.xmlFilename)
end

-- The local player's farm's money.
local function getBalance()
    local farm = g_farmManager:getFarmById(g_currentMission:getFarmId())
    return farm ~= nil and farm.getBalance ~= nil and farm:getBalance() or 0
end

local function percentText(rate)
    return string.format("%.2f%%", (rate or 0) * 100)
end

-- What a deal comes to (TCHirePurchase.getQuote) and its terms, or nil.
local function quote(stand, finance)
    local terms = TCShowDealers.getFinanceTerms(stand.price, finance)
    if terms == nil then
        return nil, nil
    end
    return TCHirePurchase.getQuote(stand.price, terms.deposit, terms.months, terms.finalFee), terms
end

-- Hire purchase, the deal said back: "Sign" buys it.
local function financeConfirm(stand, finance)
    local deal, terms = quote(stand, finance)
    if deal == nil then
        sayAndFinish(line("noFinance"))
        return
    end
    local text
    if terms.finalFee > 0 then
        text = string.format(getText("tc_showDealer_finance_confirm"), money(terms.deposit), terms.months,
            money(deal.monthly), money(terms.finalFee), money(deal.total))
    else
        text = string.format(getText("tc_showDealer_finance_confirmNoFee"), money(terms.deposit), terms.months,
            money(deal.monthly), money(deal.total))
    end
    ask(text, { getText("tc_showDealer_finance_sign") }, function(now)
        buy(now, finance)
    end)
end

-- Hire purchase, the plan: the final fee, each with what it comes to.
local function financePlan(stand, depositIndex, yearsIndex)
    local options = {}
    for plan = 1, #TCShowDealers.FINANCE.FINAL_FEE_PERCENTS do
        local deal = quote(stand, { deposit = depositIndex, years = yearsIndex, plan = plan })
        if deal == nil then
            sayAndFinish(line("noFinance"))
            return
        end
        if deal.finalFee > 0 then
            table.insert(options, string.format(getText("tc_showDealer_finance_plan"), money(deal.monthly),
                money(deal.finalFee), money(deal.total)))
        else
            table.insert(options, string.format(getText("tc_showDealer_finance_planNoFee"), money(deal.monthly),
                money(deal.total)))
        end
    end
    ask(getText("tc_showDealer_finance_planText"), options, function(now, plan)
        financeConfirm(now, { deposit = depositIndex, years = yearsIndex, plan = plan })
    end)
end

-- Hire purchase, the term.
local function financeTerm(stand, depositIndex)
    local options = {}
    for _, years in ipairs(TCShowDealers.FINANCE.YEARS) do
        table.insert(options, string.format(getText("tc_showDealer_finance_years"), years))
    end
    ask(getText("tc_showDealer_finance_term"), options, function(now, yearsIndex)
        financePlan(now, depositIndex, yearsIndex)
    end)
end

-- Hire purchase, the deposit: those the farm can put down, each with the
-- mod's rate for it (the rate follows the deposit alone).
local function financeDeposit(stand)
    local deposits = TCShowDealers.getDepositOptions(stand.price, getBalance())
    if #deposits == 0 then
        sayAndFinish(string.format(getText("tc_showDealer_finance_noDeposit"),
            money(TCShowDealers.getDeposit(stand.price, 1))))
        return
    end
    local options = {}
    for _, deposit in ipairs(deposits) do
        local deal = quote(stand, { deposit = deposit.index, years = 1, plan = 1 })
        if deal == nil then
            sayAndFinish(line("noFinance"))
            return
        end
        table.insert(options, string.format(getText("tc_showDealer_finance_depositOption"), money(deposit.amount),
            deposit.percent, percentText(deal.rate)))
    end
    ask(getText("tc_showDealer_finance_deposit"), options, function(now, index)
        financeTerm(now, deposits[index].index)
    end)
end

-- The price, and "I'll take it" (or on hire purchase, where it can be).
local function offer(stand)
    local options = { string.format(getText("tc_showDealer_optionTake"), money(stand.price)) }
    local actions = { "take" }
    if TCShowDealerWorld.canFinance(stand) then
        table.insert(options, getText("tc_showDealer_optionFinance"))
        table.insert(actions, "finance")
    end
    table.insert(options, getText("tc_showDealer_optionAbout"))
    table.insert(actions, "about")
    table.insert(options, getText("tc_showDealer_optionJustLooking"))
    table.insert(actions, "later")
    TCConversation.say(describePrice(stand), options, function(index)
        local action = index ~= nil and actions[index] or nil
        local now = getStand()
        if now == nil or TheContractorShowDealers.isSold(now) then
            if index ~= nil then
                sayAndFinish(line("soldOut"))
            else
                TCConversation.finish()
            end
            return
        end
        if action == "take" then
            buy(now)
        elseif action == "finance" then
            financeDeposit(now)
        elseif action == "about" then
            menu(now, describe(now), true)
        elseif action == "later" then
            sayAndFinish(line("later"))
        else
            TCConversation.finish()
        end
    end)
end

-- What the player can ask: about it (unless just told), the price, or
-- nothing.
menu = function(stand, text, toldAbout)
    local options, actions = {}, {}
    if not toldAbout then
        table.insert(options, getText("tc_showDealer_optionAbout"))
        table.insert(actions, "about")
    end
    table.insert(options, getText("tc_showDealer_optionPrice"))
    table.insert(actions, "price")
    table.insert(options, getText("tc_showDealer_optionJustLooking"))
    table.insert(actions, "later")
    TCConversation.say(text, options, function(index)
        local action = index ~= nil and actions[index] or nil
        local now = getStand()
        if action ~= nil and action ~= "later" and (now == nil or TheContractorShowDealers.isSold(now)) then
            sayAndFinish(line("soldOut"))
        elseif action == "about" then
            menu(now, describe(now), true)
        elseif action == "price" then
            offer(now)
        elseif action == "later" then
            sayAndFinish(line("later"))
        else
            TCConversation.finish()
        end
    end)
end

-- TCShowStandsWorld.talkTo, the conversation started: the dealer at stand
-- index.
function TCShowDealerWorld.visit(index)
    TCShowDealerWorld.index = index
    local stand = getStand()
    if stand == nil or TheContractorShowDealers.isSold(stand) then
        sayAndFinish(line("soldOut"))
        return
    end
    if stand.price == nil then
        -- Its tractor's not out yet.
        sayAndFinish(line("closed"))
        return
    end
    menu(stand, string.format(line("greet"), getModelName(stand)), false)
end

-- deleteMap.
function TCShowDealerWorld.reset()
    TCShowDealerWorld.pending = {}
    TCShowDealerWorld.index = nil
end
