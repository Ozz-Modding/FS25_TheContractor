-- The show's ball-throwing stall (205), on each machine with a client: the
-- stallholder's talk and what the thrower's told. TCShowStandsWorld puts
-- the stallholder behind the stall's table (role TCShowScene.THROW_ROLE)
-- and hands a player who walks up to them here (TCConversation, vanilla's
-- NPC chat):
--
--   The greeting: the price of a go and the day's best so far.
--   "Have a go": asked of the server (TheContractorShowThrow:startGo,
--     through TCShowTalkEvent from a client), the answer said back: the
--     balls on the table (and how to throw: hold it back to throw harder),
--     someone else on, can't pay, or closed.
--   "How do I play?": how to throw, and back to the greeting's answers.
--   The thrower's own machine (update, from the synced stall): a notice for
--     each ball as it's done (in a bucket, missed, over the line), and once
--     the go's over the stallholder says the score, any prize and the day's
--     best (a notice instead when they've walked off or are talking).

TCShowThrowWorld = {}

local REQUEST = TCShowStands.REQUEST
local ANSWER = TCShowStands.ANSWER
local BALL = TCShowThrow.BALL

-- Within this of the stallholder, the go's result is said by them (metres).
TCShowThrowWorld.RESULT_DISTANCE = 8

-- What this machine's seen: each ball's state by its object id, and the
-- last result's seq (nil until the first look).
TCShowThrowWorld.ballStates = {}
TCShowThrowWorld.lastResultSeq = nil

local function getTC()
    return g_currentMission ~= nil and g_currentMission.TheContractor or nil
end

local function getText(key)
    return g_i18n:getText(key)
end

local function line(name)
    local count = TCShowStands.LINES[name] or 1
    return getText(TCShowStands.getLineKey(name, math.random(1, count)))
end

local function money(amount)
    return g_i18n:formatMoney(amount, 0, true, true)
end

local function sayAndFinish(text)
    TCConversation.say(text, {}, function()
        TCConversation.finish()
    end)
end

local function getStall()
    local tc = getTC()
    return tc ~= nil and tc.ShowThrow or nil
end

local function isLocalUser(userId)
    return userId ~= nil and userId == g_currentMission.playerUserId
end

-- The day's best as the stallholder has it: "Best today's 11, by Tom", or
-- nobody yet.
function TCShowThrowWorld.getBestLine()
    local stall = getStall()
    local event = getTC().Show:getEvent()
    local leader = TCShowThrow.getLeader(stall:getShowBoard(event))
    if leader == nil then
        return line("throwNoBest")
    end
    return string.format(line("throwBest"), leader.score, TheContractorShowThrow.getEntryName(leader))
end

-- The conversation ---------------------------------------------------------------------------------------

local function answerLine(answer)
    if answer == ANSWER.THROW_STARTED then
        return line("throwStarted")
    elseif answer == ANSWER.THROW_BUSY then
        local go = getStall().go
        return string.format(line("throwBusy"), go ~= nil and go.name or getText("tc_showThrow_someone"))
    elseif answer == ANSWER.THROW_YOURS then
        return line("throwYours")
    elseif answer == ANSWER.CANT_AFFORD then
        return line("throwCantAfford")
    end
    return line("throwClosed")
end

-- Asks the server for a go and, until the answer, a line of the
-- stallholder's (none on the server: the answer's there at once).
local function haveAGo()
    local session = TCConversation.getSession()
    if not g_currentMission:getIsServer() then
        sayAndFinish(line("thinking"))
    end
    TCShowStandsWorld.request(REQUEST.THROW, nil, function(answer)
        if TCConversation.getSession() ~= session then
            return
        end
        sayAndFinish(answerLine(answer))
    end)
end

local function menu(text)
    local price = money(TheContractorShowThrow.getPrice())
    TCConversation.say(text, {
        string.format(getText("tc_showThrow_optionGo"), price),
        getText("tc_showThrow_optionHowTo"),
        getText("tc_showTalk_optionNotToday"),
    }, function(index)
        if index == 1 then
            haveAGo()
        elseif index == 2 then
            menu(string.format(line("throwHowTo"), TCShowThrow.PRIZE_SCORE, TCShowThrow.CLOSE_HOUR))
        elseif index == 3 then
            sayAndFinish(line("throwLater"))
        else
            TCConversation.finish()
        end
    end)
end

-- TCShowStandsWorld.talkTo, the conversation started: the ball-throwing
-- stall's stallholder.
function TCShowThrowWorld.visit()
    local stall = getStall()
    if stall == nil or not stall:isOpen() then
        sayAndFinish(line("throwClosed"))
        return
    end
    local go = stall.go
    if go ~= nil then
        if isLocalUser(go.userId) then
            sayAndFinish(line("throwYours"))
        else
            sayAndFinish(string.format(line("throwBusy"), go.name or getText("tc_showThrow_someone")))
        end
        return
    end
    local greeting = string.format(line("throwGreet"), money(TheContractorShowThrow.getPrice()))
    menu(greeting .. " " .. TCShowThrowWorld.getBestLine())
end

-- What the thrower's told ---------------------------------------------------------------------------------

-- A go's result, as the stallholder says it (text): the score and any
-- prize, throws over the line, and how it stands against the day's best.
function TCShowThrowWorld.getResultText(result)
    local parts = {}
    if result.score <= 0 then
        table.insert(parts, line("throwResultNone"))
    elseif (result.prize or 0) > 0 then
        table.insert(parts, string.format(line("throwResultPrize"), result.score, money(result.prize)))
    else
        table.insert(parts, string.format(line("throwResult"), result.score))
    end
    if (result.fouls or 0) > 0 then
        table.insert(parts, string.format(line("throwResultFoul"), result.fouls))
    end
    local stall = getStall()
    local leader = TCShowThrow.getLeader(stall:getShowBoard(getTC().Show:getEvent()))
    if result.score > 0 and result.newBest and leader ~= nil and leader.score == result.score and
            leader.name == result.name and leader.farmId == result.farmId then
        table.insert(parts, line("throwResultBest"))
    elseif leader ~= nil then
        table.insert(parts, string.format(line("throwResultBehind"), leader.score,
            TheContractorShowThrow.getEntryName(leader)))
    end
    return table.concat(parts, " ")
end

-- The stallholder's figure (TCShowStandsWorld's), or nil.
local function findStallholder()
    for _, figure in ipairs(TCShowStandsWorld.figures or {}) do
        if figure.target.role == TCShowScene.THROW_ROLE then
            return figure
        end
    end
    return nil
end

local function notify(text)
    if g_currentMission.addIngameNotification ~= nil then
        g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_INFO, text)
    end
end

-- The result said by the stallholder if the thrower's near them and free to
-- talk, else a notice.
function TCShowThrowWorld.announce(result)
    local text = TCShowThrowWorld.getResultText(result)
    local figure = findStallholder()
    local player = g_localPlayer
    if figure ~= nil and player ~= nil and player.getPosition ~= nil and not TCConversation.isActive() and
            TCConversation.isAvailable() then
        local x, _, z = player:getPosition()
        if math.sqrt((x - figure.x) ^ 2 + (z - figure.z) ^ 2) <= TCShowThrowWorld.RESULT_DISTANCE then
            local started = TCConversation.start({
                name = figure.target.name,
                getGraphics = function()
                    return figure.graphics
                end,
                getPosition = function()
                    return figure.x, figure.y, figure.z
                end,
            })
            if started then
                sayAndFinish(text)
                return
            end
        end
    end
    notify(text)
end

-- A ball of the local player's just done: a notice.
local function notifyBall(entry)
    if entry.foul then
        notify(getText("tc_showThrow_ballFoul"))
    elseif (entry.points or 0) > 0 then
        notify(string.format(getText("tc_showThrow_ballIn"), entry.points))
    else
        notify(getText("tc_showThrow_ballMissed"))
    end
end

-- Every frame on a machine with a client: the local thrower's notices.
function TCShowThrowWorld.update(dt)
    local stall = getStall()
    if stall == nil then
        return
    end
    local go = stall.go
    local seen = {}
    if go ~= nil then
        local mine = isLocalUser(go.userId)
        for _, entry in ipairs(go.balls) do
            local before = TCShowThrowWorld.ballStates[entry.objectId]
            if mine and before ~= nil and before ~= BALL.DONE and entry.state == BALL.DONE then
                notifyBall(entry)
            end
            seen[entry.objectId] = entry.state
        end
    end
    TCShowThrowWorld.ballStates = seen
    local result = stall.result
    local seq = result ~= nil and result.seq or 0
    if TCShowThrowWorld.lastResultSeq == nil then
        -- The first look: anything already there is old news.
        TCShowThrowWorld.lastResultSeq = seq
        return
    end
    if seq ~= TCShowThrowWorld.lastResultSeq then
        TCShowThrowWorld.lastResultSeq = seq
        if result ~= nil and isLocalUser(result.userId) then
            TCShowThrowWorld.announce(result)
        end
    end
end

-- deleteMap.
function TCShowThrowWorld.reset()
    TCShowThrowWorld.ballStates = {}
    TCShowThrowWorld.lastResultSeq = nil
end
