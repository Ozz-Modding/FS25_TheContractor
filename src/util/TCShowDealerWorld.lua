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

-- Sends a buy for the local player's farm; onAnswer(answer, value) when
-- the answer comes (straight away on the server).
function TCShowDealerWorld.request(index, onAnswer)
    local tc = getTC()
    local farmId = g_currentMission:getFarmId()
    if g_currentMission:getIsServer() then
        local answer, value = tc.ShowDealers:handleBuy(farmId, index, nil)
        if onAnswer ~= nil then
            onAnswer(answer, value)
        end
        return
    end
    local token = TCShowDealerWorld.nextToken
    TCShowDealerWorld.nextToken = token + 1
    TCShowDealerWorld.pending[token] = onAnswer
    g_client:getServerConnection():sendEvent(TCShowDealerBuyEvent.newRequest(farmId, index, token))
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
-- server: the answer's there at once).
local function buy(stand)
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
        local text = line(name)
        if answer == ANSWER.BOUGHT then
            text = string.format(text, getModelName(stand))
        end
        sayAndFinish(text)
    end)
end

local menu

-- The price, and "I'll take it".
local function offer(stand)
    TCConversation.say(describePrice(stand), {
        string.format(getText("tc_showDealer_optionTake"), money(stand.price)),
        getText("tc_showDealer_optionAbout"),
        getText("tc_showDealer_optionJustLooking"),
    }, function(index)
        local now = getStand()
        if now == nil or TheContractorShowDealers.isSold(now) then
            if index ~= nil then
                sayAndFinish(line("soldOut"))
            else
                TCConversation.finish()
            end
            return
        end
        if index == 1 then
            buy(now)
        elseif index == 2 then
            menu(now, describe(now), true)
        elseif index == 3 then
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
