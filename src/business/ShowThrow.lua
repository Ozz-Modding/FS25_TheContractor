-- The show's ball-throwing stall (205): the first gazebo along the ring, a
-- fairground stall where a player pays for three balls and throws them at
-- buckets for points. The rules and numbers are TCShowThrow's
-- (src/util/TCShowThrow.lua); the stallholder's talk is TCShowThrowWorld's
-- and a ball is a TCShowBall. This runs the stall on the server and holds
-- the day's leaderboard:
--
--   A go: asked for at the stallholder (TCShowStands' REQUEST.THROW,
--     through TCShowTalkEvent), open to any player (no company needed),
--     one at a time, while the stands are open until CLOSE_HOUR. Its price
--     (a fixed 2 pounds, only EconomyScale's factor) is charged to the player's
--     farm (MoneyType TC_SHOW_GAMES) and three balls put on the table
--     (startGo). Only that player can pick them up (canPickUp), and each
--     can be thrown once.
--   Each frame (update): each ball read (TCShowThrow.updateBall: a throw
--     from behind the line into a bucket scores its points), the go ended
--     once they're all done (END_DELAY later), or when the player walks
--     off WALK_AWAY from the table or leaves the game. Its score goes on
--     the leaderboard if it's the player's best, PRIZE_SCORE or more wins
--     PRIZE_MONEY back there and then, and the balls go (finishGo). The
--     result's sent with the state, for the stallholder to say.
--   The leaderboard: one entry a person (a player by their unique user id,
--     so one rejoining keeps theirs; a farmer; a visitor). The farmers at
--     the show and visitors have NPC_GOES goes rolled as it's set out
--     (onSetOut: rollSchedule, server only until each happens), each put
--     on the board at its minute (applyDueGoes). A competition of the
--     show's ("throw"): at 16:00 its leader's placed 1st, for
--     HIGH_SCORE_PRIZE and no reputation or opinion (getPlacings).
--
-- Every machine holds the show the board's for, the board, the go (who,
-- their farm, the balls' ids and states, the score so far) and the last
-- go's result, kept until the next show's announced so the Show tab can
-- show it. Saved in TheContractor.xml (.showThrow: the board, the
-- schedule, and a go running then, refunded at load since its balls are
-- never saved), in the initial client state and sent whole
-- (TCShowThrowEvent). The board holds farms (forgetFarm) and farmers
-- (replacePerson, through the show). Nothing's a date. Tested in
-- tests/test_showThrow.lua.

TheContractorShowThrow = {}
TheContractorShowThrow_mt = Class(TheContractorShowThrow)

TheContractorShowThrow.KEY = "throw"
TheContractorShowThrow.SAVE_KEY = "showThrow"
TheContractorShowThrow.TITLE_KEY = "tc_show_throw"

local BALL = TCShowThrow.BALL

table.insert(FinanceStats.statNames, "tcShowGames")
FinanceStats.statNameToIndex["tcShowGames"] = #FinanceStats.statNames

function TheContractorShowThrow.new()
    local self = setmetatable({}, TheContractorShowThrow_mt)
    MoneyType.TC_SHOW_GAMES = MoneyType.register("tcShowGames", "tc_moneyType_showGames")
    MoneyType.LAST_ID = MoneyType.LAST_ID + 1
    self.showId = nil
    -- Every machine: the board (TCShowThrow.addScore's entries; key only
    -- on the server), the go ({ userId, farmId, name, balls = { {
    -- objectId, state, points, foul } } }, the server's with more), and
    -- the last go's result ({ seq, userId, name, farmId, score, prize (as
    -- paid), fouls, newBest }).
    self.board = {}
    self.go = nil
    self.result = nil
    -- Server: the order scores came (ties), the farmers' and visitors' goes
    -- still to come, a go's refund owed after a load, and a clock
    -- (seconds) for the balls.
    self.nextSeq = 1
    self.schedule = {}
    self.pendingRefund = nil
    self.time = 0
    self.resultSeq = 0
    -- Server: the rolls (the tests swap them). random() in [0, 1), and
    -- randomInt(a, b) as math.random's.
    self.random = math.random
    self.randomInt = math.random
    return self
end

-- Every machine, at load.
function TheContractorShowThrow:register(show)
    show:registerCompetition(TheContractorShowThrow.KEY, {
        titleKey = TheContractorShowThrow.TITLE_KEY,
        onAnnounced = function(event)
            self:reset(event.id)
        end,
        onSetOut = function(event)
            self:rollSchedule(event)
        end,
        onHour = function(event)
            self:applyDueGoes(event)
        end,
        getPlacings = function(event)
            return self:getPlacings(event)
        end,
        onFinished = function(event)
            self:abortGo(false)
            self.schedule = {}
        end,
        onCancelled = function(event)
            self:abortGo(true)
            self:reset(nil)
        end,
        replacePerson = function(oldId, newId)
            return self:replacePerson(oldId, newId)
        end,
    })
end

local function getTC()
    return g_currentMission ~= nil and g_currentMission.TheContractor or nil
end

local function getShowEvent()
    local tc = getTC()
    return tc ~= nil and tc.Show ~= nil and tc.Show:getEvent() or nil
end

local function getToday()
    return g_currentMission.environment.currentMonotonicDay
end

local function getHour()
    local environment = g_currentMission.environment
    if environment.dayTime ~= nil then
        return environment.dayTime / 3600000
    end
    return environment.currentHour or 0
end

local function getMinute()
    return TCShowThrow.getMinute(g_currentMission.environment.dayTime)
end

-- Server: starts again for a show (nil: none).
function TheContractorShowThrow:reset(showId)
    self:abortGo(true)
    self.showId = showId
    self.board = {}
    self.schedule = {}
    self.result = nil
    self.nextSeq = 1
    self:sync()
end

-- Queries (every machine) ------------------------------------------------------------------------

-- The stall as laid out on the show's scene (TCShowScene.layOutThrowStall's
-- throw), or nil without a showground or a stand for it.
function TheContractorShowThrow:getStall()
    local tc = getTC()
    local scene = tc ~= nil and tc.ShowStands ~= nil and tc.ShowStands:getScene() or nil
    if scene == nil then
        self.stallScene, self.stall = nil, nil
        return nil
    end
    if self.stallScene ~= scene then
        self.stallScene = scene
        self.stall = TCShowScene.layOut(scene).throw
    end
    return self.stall
end

-- Whether the stall takes goes now: the stands open (the show's day), until
-- CLOSE_HOUR.
function TheContractorShowThrow:isOpen()
    local tc = getTC()
    return tc.ShowStands ~= nil and tc.ShowStands:isOpen() and getHour() < TCShowThrow.CLOSE_HOUR and
        self:getStall() ~= nil
end

-- What a go costs now (every machine): the fixed price, EconomyScale's
-- factor only.
function TheContractorShowThrow.getPrice()
    return TCEconomyScale.scale(TCShowThrow.PRICE)
end

-- The board in placing order (TCShowThrow.sortBoard).
function TheContractorShowThrow:getBoard()
    return TCShowThrow.sortBoard(self.board)
end

-- The board for this show (empty for another).
function TheContractorShowThrow:getShowBoard(event)
    if event == nil or self.showId ~= event.id then
        return {}
    end
    return self:getBoard()
end

-- An entry's name now: a farmer's their own (a successor's after 128), a
-- player's or a visitor's as kept.
function TheContractorShowThrow.getEntryName(entry)
    local tc = getTC()
    if (entry.farmerId or 0) > 0 and tc.Farmers ~= nil then
        local person = tc.Farmers:getPerson(entry.farmerId)
        if person ~= nil then
            return person.name
        end
    end
    return entry.name or entry.who or "?"
end

-- Whether a ball can be picked up by a player (TCShowBall:getCanBePickedUp,
-- every machine): it's on the go, the go's that player's, and it's not
-- been thrown yet.
function TheContractorShowThrow:canPickUp(ball, player)
    local go = self.go
    if go == nil or ball == nil or player == nil or player.userId == nil or player.userId ~= go.userId then
        return false
    end
    local objectId = NetworkUtil.getObjectId(ball)
    for _, entry in ipairs(go.balls) do
        if entry.objectId == objectId then
            return entry.state == BALL.READY
        end
    end
    return false
end

-- A user as the server knows them: { userId, uniqueId (their unique user
-- id, the board's key: their nickname if there's none), name }, or nil.
function TheContractorShowThrow.getUserInfo(userId)
    local mission = g_currentMission
    if userId == nil then
        return nil
    end
    local userManager = mission.userManager
    local user = userManager ~= nil and userManager:getUserByUserId(userId) or nil
    local name = user ~= nil and user:getNickname() or nil
    if name == nil or name == "" then
        name = mission.playerNickname
    end
    local uniqueId = user ~= nil and user:getUniqueUserId() or nil
    return { userId = userId, uniqueId = uniqueId or name or tostring(userId), name = name or "?" }
end

-- The user a request came from (server, getUserInfo's), the host's own (and
-- single player's) without a connection.
function TheContractorShowThrow.getRequestUser(connection)
    local mission = g_currentMission
    local userId = nil
    if connection ~= nil and mission.userManager ~= nil then
        userId = mission.userManager:getUserIdByConnection(connection)
    end
    return TheContractorShowThrow.getUserInfo(userId or mission.playerUserId)
end

-- The player on the go (server), or nil once they've left the game.
function TheContractorShowThrow:getGoPlayer()
    local go = self.go
    local playerSystem = g_currentMission.playerSystem
    if go == nil or playerSystem == nil then
        return nil
    end
    return playerSystem:getPlayerByUserId(go.userId)
end

-- Starting a go (server) -------------------------------------------------------------------------------

-- Server: a player asks for a go (TCShowStands' REQUEST.THROW). Returns a
-- TCShowStands.ANSWER and its value (the balls put out).
function TheContractorShowThrow:startGo(farmId, connection)
    local ANSWER = TCShowStands.ANSWER
    local user = TheContractorShowThrow.getRequestUser(connection)
    local stall = self:getStall()
    if not self:isOpen() or user == nil or stall == nil then
        return ANSWER.CLOSED, 0
    end
    if self.go ~= nil then
        return self.go.userId == user.userId and ANSWER.THROW_YOURS or ANSWER.THROW_BUSY, 0
    end
    local price = TheContractorShowThrow.getPrice()
    local farm = farmId ~= nil and farmId ~= FarmManager.SPECTATOR_FARM_ID and g_farmManager:getFarmById(farmId) or nil
    if farm == nil or farm:getBalance() < price then
        return ANSWER.CANT_AFFORD, 0
    end
    local event = getShowEvent()
    if event ~= nil and self.showId ~= event.id then
        self:reset(event.id)
    end
    g_currentMission:addMoney(-price, farmId, MoneyType.TC_SHOW_GAMES, true, true)
    local go = { userId = user.userId, uniqueId = user.uniqueId, name = user.name, farmId = farmId, paid = price,
        balls = {}, targets = self:getTargetHeights(stall), line = stall.line }
    self.go = go
    local baseY = TheContractorShowThrow.getGroundHeight(stall.tableProp)
    for _, spot in ipairs(stall.balls) do
        local ball = TCShowBall ~= nil and TCShowBall.spawn(spot.x, baseY + TCShowScene.THROW_STALL.ballDrop, spot.z) or
            nil
        local entry = TCShowThrow.newBall()
        entry.object = ball
        entry.objectId = ball ~= nil and NetworkUtil.getObjectId(ball) or 0
        if ball == nil then
            entry.state = BALL.DONE
        end
        table.insert(go.balls, entry)
    end
    TCLog.info("TheContractor: show %s: %s (farm %d) has a go at the ball-throwing stall, paid %.0f",
        tostring(self.showId), user.name, farmId, price)
    self:sync()
    return ANSWER.THROW_STARTED, #go.balls
end

-- The ground a prop stands on (TCAuctionProps' lowest under its footprint,
-- or under its baseOf's), plus its raise.
function TheContractorShowThrow.getGroundHeight(prop)
    if TCAuctionProps ~= nil and TCAuctionProps.getPropBaseHeight ~= nil then
        return TCAuctionProps.getPropBaseHeight(prop)
    end
    return getTerrainHeightAtWorldPos(g_terrainNode, prop.x, 0, prop.z) + (prop.raise or 0)
end

-- The stall's buckets with their feet in the world (TCShowThrow.findTarget's
-- targets).
function TheContractorShowThrow:getTargetHeights(stall)
    local targets = {}
    for _, target in ipairs(stall.targets) do
        table.insert(targets, { points = target.points, x = target.x, z = target.z,
            floorY = TheContractorShowThrow.getGroundHeight(target.prop) })
    end
    return targets
end

-- The go (server, each frame) ------------------------------------------------------------------------

function TheContractorShowThrow:update(dt)
    self.time = self.time + dt / 1000
    if self.pendingRefund ~= nil then
        self:payPendingRefund()
    end
    local event = getShowEvent()
    if event ~= nil and self.showId == event.id and #self.schedule > 0 and getToday() >= event.day then
        self:applyDueGoes(event)
    end
    if self.go ~= nil then
        self:updateGo(dt / 1000)
    end
end

-- What the server reads of a ball now (TCShowThrow.updateBall's sample).
-- A throw since the last read is taken off the ball (vanilla's hands set
-- thrownFromPosition afresh on each throw, and never clear it).
function TheContractorShowThrow:readBall(entry, stall, dt)
    local object = entry.object
    if object == nil or object.isDeleted or object.nodeId == nil or object.nodeId == 0 or
            not entityExists(object.nodeId) then
        return nil
    end
    local node = object.nodeId
    local x, y, z = getWorldTranslation(node)
    local vx, vy, vz = getLinearVelocity(node)
    local thrownFrom = object.thrownFromPosition
    object.thrownFromPosition = nil
    return {
        x = x, y = y, z = z,
        speed = math.sqrt((vx or 0) ^ 2 + (vy or 0) ^ 2 + (vz or 0) ^ 2),
        time = self.time,
        dt = dt,
        distance = math.sqrt((x - stall.x) ^ 2 + (z - stall.z) ^ 2),
        thrownFrom = thrownFrom,
    }
end

function TheContractorShowThrow:updateGo(dt)
    local go = self.go
    local stall = self:getStall()
    if stall == nil then
        -- The showground's gone from under it.
        self:abortGo(true)
        return
    end
    local player = self:getGoPlayer()
    local px, pz = nil, nil
    if player ~= nil and player.getPosition ~= nil then
        local x, _, z = player:getPosition()
        px, pz = x, z
    end
    if player == nil or (px ~= nil and math.sqrt((px - stall.x) ^ 2 + (pz - stall.z) ^ 2) > TCShowThrow.WALK_AWAY) then
        -- Walked off (or gone): what's not thrown counts for nothing.
        if go.endAt == nil then
            TCLog.info("TheContractor: %s walked away from the ball-throwing stall", go.name)
        end
        self:finishGo()
        return
    end
    local changed = false
    local ctx = { line = go.line, targets = go.targets }
    for _, entry in ipairs(go.balls) do
        if entry.state ~= BALL.DONE then
            local sample = self:readBall(entry, stall, dt)
            local outcome
            if sample == nil then
                entry.state, entry.points = BALL.DONE, 0
                outcome = "done"
            else
                outcome = TCShowThrow.updateBall(entry, sample, ctx)
            end
            if outcome ~= nil then
                changed = true
                if outcome == "done" then
                    TCLog.info("TheContractor: ball-throwing stall: %s's ball %s for %d%s%s", go.name,
                        entry.target ~= nil and ("in the " .. entry.target) or "missed", entry.points,
                        entry.foul and " (over the line)" or "", entry.lost and " (lost)" or "")
                end
            end
        end
    end
    if go.endAt == nil and TCShowThrow.isGoDone(go.balls) then
        go.endAt = self.time + TCShowThrow.END_DELAY
    end
    if go.endAt ~= nil and self.time >= go.endAt then
        self:finishGo()
        return
    end
    if changed then
        self:sync()
    end
end

local function deleteBalls(go)
    for _, entry in ipairs(go.balls) do
        local object = entry.object
        if object ~= nil and not object.isDeleted then
            object:delete()
        end
        entry.object = nil
    end
end

-- Server: the go's over: its score on the board and any prize paid, the
-- balls gone. Balls not thrown count for nothing.
function TheContractorShowThrow:finishGo()
    local go = self.go
    if go == nil then
        return
    end
    for _, entry in ipairs(go.balls) do
        if entry.state ~= BALL.DONE then
            entry.state, entry.points = BALL.DONE, 0
        end
    end
    local score = TCShowThrow.getScore(go.balls)
    local newBest = false
    if score > 0 then
        newBest = self:addBoardScore({ key = TCShowThrow.getPlayerKey(go.uniqueId), name = go.name,
            farmId = go.farmId, score = score, minute = getMinute() })
    end
    local prize = 0
    local unscaled = TCShowThrow.getSpotPrize(score)
    if unscaled > 0 and g_farmManager:getFarmById(go.farmId) ~= nil then
        prize = TCEconomyScale.scale(unscaled)
        g_currentMission:addMoney(prize, go.farmId, MoneyType.TC_SHOW_GAMES, true, true)
    end
    self.resultSeq = self.resultSeq + 1
    self.result = { seq = self.resultSeq, userId = go.userId, name = go.name, farmId = go.farmId, score = score,
        prize = prize, fouls = TCShowThrow.countFouls(go.balls), newBest = newBest }
    TCLog.info("TheContractor: ball-throwing stall: %s scored %d%s%s", go.name, score,
        prize > 0 and string.format(", won %.0f back", prize) or "", newBest and " (their best today)" or "")
    deleteBalls(go)
    self.go = nil
    self:sync()
end

-- Server: a go stopped before it's played (the show over or called off,
-- the showground gone, the debug console's): the balls gone, and with
-- refund its price back.
function TheContractorShowThrow:abortGo(refund)
    local go = self.go
    if go == nil then
        return
    end
    deleteBalls(go)
    if refund and go.paid ~= nil and go.paid > 0 and g_farmManager:getFarmById(go.farmId) ~= nil then
        g_currentMission:addMoney(go.paid, go.farmId, MoneyType.TC_SHOW_GAMES, true, true)
    end
    TCLog.info("TheContractor: ball-throwing stall: %s's go stopped%s", go.name, refund and ", refunded" or "")
    self.go = nil
    self:sync()
end

-- Server, after a load: a go that was running at the save, refunded.
function TheContractorShowThrow:payPendingRefund()
    local refund = self.pendingRefund
    self.pendingRefund = nil
    if g_farmManager:getFarmById(refund.farmId) ~= nil and refund.amount > 0 then
        g_currentMission:addMoney(refund.amount, refund.farmId, MoneyType.TC_SHOW_GAMES, true, true)
        TCLog.info("TheContractor: ball-throwing stall: farm %d refunded %.0f for a go running at the save",
            refund.farmId, refund.amount)
    end
end

-- The leaderboard (server) ---------------------------------------------------------------------------

-- A score onto the board (TCShowThrow.addScore), in the order they come.
-- Returns whether it's the person's new best.
function TheContractorShowThrow:addBoardScore(entry)
    local seq = self.nextSeq
    self.nextSeq = seq + 1
    return TCShowThrow.addScore(self.board, entry, seq)
end

-- Server (onSetOut, midnight before): the farmers' and visitors' goes for
-- the day. The farmers are those at the show (never a breeder, nor one
-- ploughing).
function TheContractorShowThrow:rollSchedule(event)
    local tc = getTC()
    if self.showId ~= event.id then
        self:reset(event.id)
    end
    local farmerIds = tc.ShowStands ~= nil and tc.ShowStands:getFarmersAtShow() or {}
    self.schedule = TCShowThrow.rollSchedule(farmerIds, self.random, self.randomInt, function()
        return TheContractorStaff.generateName(self.random() < 0.5 and "male" or "female")
    end)
    TCLog.info("TheContractor: show %d: %d goes at the ball-throwing stall by farmers and visitors", event.id,
        #self.schedule)
    return #self.schedule
end

-- Server: the farmers' and visitors' goes whose minute has come on the
-- show's day (all of them after it), onto the board. Returns how many.
function TheContractorShowThrow:applyDueGoes(event)
    if event == nil or self.showId ~= event.id or #self.schedule == 0 then
        return 0
    end
    local today = getToday()
    if today < event.day then
        return 0
    end
    local minute = today > event.day and math.huge or getMinute()
    local tc = getTC()
    local count = 0
    while #self.schedule > 0 and self.schedule[1].minute <= minute do
        local go = table.remove(self.schedule, 1)
        count = count + 1
        if go.score > 0 then
            if go.farmerId ~= nil then
                local person = tc.Farmers ~= nil and tc.Farmers:getPerson(go.farmerId) or nil
                if person ~= nil then
                    self:addBoardScore({ key = TCShowThrow.getFarmerKey(go.farmerId), name = person.name,
                        farmerId = go.farmerId, score = go.score, minute = go.minute })
                end
            elseif go.visitor ~= nil then
                self:addBoardScore({ key = TCShowThrow.getVisitorKey(go.visitor), name = go.visitor,
                    who = go.visitor, score = go.score, minute = go.minute })
            end
        end
    end
    if count > 0 then
        self:sync()
    end
    return count
end

-- Server, at 16:00 (the show's results): the board's leader placed 1st,
-- for the stall's prize and nothing else. Goes that were due are in first.
function TheContractorShowThrow:getPlacings(event)
    if event == nil or self.showId ~= event.id then
        return {}
    end
    self:applyDueGoes(event)
    local leader = TCShowThrow.getLeader(self.board)
    if leader == nil then
        return {}
    end
    return { {
        placing = 1,
        farmId = leader.farmId > 0 and leader.farmId or nil,
        farmerId = leader.farmerId > 0 and leader.farmerId or nil,
        entrant = TheContractorShowThrow.getEntryName(leader),
        who = leader.farmId == 0 and leader.farmerId == 0 and leader.who or nil,
        prize = TCShowThrow.HIGH_SCORE_PRIZE,
        reputation = 0,
        opinion = 0,
    } }
end

-- Farms and farmers ------------------------------------------------------------------------------

-- Every machine (TCFarmDeletion): a deleted farm's players' entries go, and
-- a go of theirs stops.
function TheContractorShowThrow:forgetFarm(farmId)
    for i = #self.board, 1, -1 do
        if self.board[i].farmId == farmId then
            table.remove(self.board, i)
        end
    end
    if self.go ~= nil and self.go.farmId == farmId then
        if g_currentMission:getIsServer() then
            self:abortGo(false)
        else
            self.go = nil
        end
    end
    if self.result ~= nil and self.result.farmId == farmId then
        self.result = nil
    end
end

-- Every machine (128, through the show): a retired farmer's entry and goes
-- are their successor's (one entry a person: the better kept). Returns how
-- many.
function TheContractorShowThrow:replacePerson(oldId, newId)
    local count = 0
    local successor = nil
    for _, entry in ipairs(self.board) do
        if entry.farmerId == newId then
            successor = entry
        end
    end
    for i = #self.board, 1, -1 do
        local entry = self.board[i]
        if entry.farmerId == oldId then
            count = count + 1
            if successor ~= nil then
                if entry.score > successor.score then
                    successor.score, successor.minute, successor.seq = entry.score, entry.minute, entry.seq
                end
                table.remove(self.board, i)
            else
                entry.farmerId = newId
                entry.key = TCShowThrow.getFarmerKey(newId)
            end
        end
    end
    for _, go in ipairs(self.schedule) do
        if go.farmerId == oldId then
            go.farmerId = newId
            count = count + 1
        end
    end
    return count
end

-- Sync ---------------------------------------------------------------------------------------------

function TheContractorShowThrow:sync()
    if g_server ~= nil and TCShowThrowEvent ~= nil then
        g_server:broadcastEvent(TCShowThrowEvent.new(self))
    end
end

local function writeString(streamId, text)
    streamWriteString(streamId, text or "")
end

local function readString(streamId)
    local text = streamReadString(streamId)
    return text ~= "" and text or nil
end

function TheContractorShowThrow.writeState(streamId, state)
    streamWriteInt32(streamId, state.showId or -1)
    streamWriteUInt16(streamId, #state.board)
    for _, entry in ipairs(state.board) do
        writeString(streamId, entry.name)
        streamWriteInt32(streamId, entry.farmId or 0)
        streamWriteInt32(streamId, entry.farmerId or 0)
        writeString(streamId, entry.who)
        streamWriteUInt8(streamId, entry.score)
        streamWriteUInt16(streamId, entry.minute or 0)
        streamWriteInt32(streamId, entry.seq or 0)
    end
    local go = state.go
    if streamWriteBool(streamId, go ~= nil) then
        streamWriteInt32(streamId, go.userId or -1)
        streamWriteInt32(streamId, go.farmId or 0)
        writeString(streamId, go.name)
        streamWriteUInt8(streamId, #go.balls)
        for _, entry in ipairs(go.balls) do
            streamWriteInt32(streamId, entry.objectId or 0)
            streamWriteUInt8(streamId, entry.state)
            streamWriteUInt8(streamId, entry.points or 0)
            streamWriteBool(streamId, entry.foul == true)
        end
    end
    local result = state.result
    if streamWriteBool(streamId, result ~= nil) then
        streamWriteInt32(streamId, result.seq)
        streamWriteInt32(streamId, result.userId or -1)
        writeString(streamId, result.name)
        streamWriteInt32(streamId, result.farmId or 0)
        streamWriteUInt8(streamId, result.score)
        streamWriteInt32(streamId, result.prize or 0)
        streamWriteUInt8(streamId, result.fouls or 0)
        streamWriteBool(streamId, result.newBest == true)
    end
end

function TheContractorShowThrow.readState(streamId)
    local state = { board = {} }
    local showId = streamReadInt32(streamId)
    state.showId = showId >= 0 and showId or nil
    for _ = 1, streamReadUInt16(streamId) do
        table.insert(state.board, {
            name = readString(streamId),
            farmId = streamReadInt32(streamId),
            farmerId = streamReadInt32(streamId),
            who = readString(streamId),
            score = streamReadUInt8(streamId),
            minute = streamReadUInt16(streamId),
            seq = streamReadInt32(streamId),
        })
    end
    if streamReadBool(streamId) then
        local go = { balls = {} }
        local userId = streamReadInt32(streamId)
        go.userId = userId >= 0 and userId or nil
        go.farmId = streamReadInt32(streamId)
        go.name = readString(streamId)
        for _ = 1, streamReadUInt8(streamId) do
            table.insert(go.balls, { objectId = streamReadInt32(streamId), state = streamReadUInt8(streamId),
                points = streamReadUInt8(streamId), foul = streamReadBool(streamId) })
        end
        state.go = go
    end
    if streamReadBool(streamId) then
        local result = { seq = streamReadInt32(streamId) }
        local userId = streamReadInt32(streamId)
        result.userId = userId >= 0 and userId or nil
        result.name = readString(streamId)
        result.farmId = streamReadInt32(streamId)
        result.score = streamReadUInt8(streamId)
        result.prize = streamReadInt32(streamId)
        result.fouls = streamReadUInt8(streamId)
        result.newBest = streamReadBool(streamId)
        state.result = result
    end
    return state
end

-- A client: the stall as the server sent it.
function TheContractorShowThrow:applyState(state)
    self.showId = state.showId
    self.board = state.board
    self.go = state.go
    self.result = state.result
end

function TheContractorShowThrow:writeInitialClientState(streamId, connection)
    TheContractorShowThrow.writeState(streamId, self)
end

function TheContractorShowThrow:readInitialClientState(streamId, connection)
    self:applyState(TheContractorShowThrow.readState(streamId))
end

-- Persistence (server) -------------------------------------------------------------------------------

function TheContractorShowThrow:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local key = TheContractor.SaveKey .. "." .. TheContractorShowThrow.SAVE_KEY
    if self.showId ~= nil then
        setXMLInt(xmlFile, key .. "#showId", self.showId)
    end
    setXMLInt(xmlFile, key .. "#nextSeq", self.nextSeq)
    for i, entry in ipairs(self.board) do
        local entryKey = string.format("%s.entry(%d)", key, i - 1)
        setXMLString(xmlFile, entryKey .. "#key", entry.key or "")
        setXMLString(xmlFile, entryKey .. "#name", entry.name or "")
        setXMLInt(xmlFile, entryKey .. "#farmId", entry.farmId or 0)
        setXMLInt(xmlFile, entryKey .. "#farmerId", entry.farmerId or 0)
        if entry.who ~= nil then
            setXMLString(xmlFile, entryKey .. "#who", entry.who)
        end
        setXMLInt(xmlFile, entryKey .. "#score", entry.score)
        setXMLInt(xmlFile, entryKey .. "#minute", entry.minute or 0)
        setXMLInt(xmlFile, entryKey .. "#seq", entry.seq or 0)
    end
    for i, go in ipairs(self.schedule) do
        local goKey = string.format("%s.npcGo(%d)", key, i - 1)
        setXMLInt(xmlFile, goKey .. "#minute", go.minute)
        setXMLInt(xmlFile, goKey .. "#score", go.score)
        if go.farmerId ~= nil then
            setXMLInt(xmlFile, goKey .. "#farmerId", go.farmerId)
        end
        if go.visitor ~= nil then
            setXMLString(xmlFile, goKey .. "#visitor", go.visitor)
        end
    end
    -- A go running now: its balls aren't saved, so it's refunded at load.
    local go = self.go
    if go ~= nil and go.paid ~= nil then
        setXMLInt(xmlFile, key .. ".refund#farmId", go.farmId)
        setXMLFloat(xmlFile, key .. ".refund#amount", go.paid)
    end
end

function TheContractorShowThrow:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local key = TheContractor.SaveKey .. "." .. TheContractorShowThrow.SAVE_KEY
    self.showId = getXMLInt(xmlFile, key .. "#showId")
    self.nextSeq = getXMLInt(xmlFile, key .. "#nextSeq") or 1
    self.board = {}
    local i = 0
    while hasXMLProperty(xmlFile, string.format("%s.entry(%d)", key, i)) do
        local entryKey = string.format("%s.entry(%d)", key, i)
        local score = getXMLInt(xmlFile, entryKey .. "#score")
        local entryKeyValue = getXMLString(xmlFile, entryKey .. "#key")
        if score ~= nil and entryKeyValue ~= nil and entryKeyValue ~= "" then
            table.insert(self.board, {
                key = entryKeyValue,
                name = getXMLString(xmlFile, entryKey .. "#name"),
                farmId = getXMLInt(xmlFile, entryKey .. "#farmId") or 0,
                farmerId = getXMLInt(xmlFile, entryKey .. "#farmerId") or 0,
                who = getXMLString(xmlFile, entryKey .. "#who"),
                score = score,
                minute = getXMLInt(xmlFile, entryKey .. "#minute") or 0,
                seq = getXMLInt(xmlFile, entryKey .. "#seq") or 0,
            })
        end
        i = i + 1
    end
    self.schedule = {}
    i = 0
    while hasXMLProperty(xmlFile, string.format("%s.npcGo(%d)", key, i)) do
        local goKey = string.format("%s.npcGo(%d)", key, i)
        local minute = getXMLInt(xmlFile, goKey .. "#minute")
        if minute ~= nil then
            table.insert(self.schedule, { minute = minute, score = getXMLInt(xmlFile, goKey .. "#score") or 0,
                farmerId = getXMLInt(xmlFile, goKey .. "#farmerId"), visitor = getXMLString(xmlFile, goKey .. "#visitor") })
        end
        i = i + 1
    end
    table.sort(self.schedule, function(a, b)
        return a.minute < b.minute
    end)
    local refundFarmId = getXMLInt(xmlFile, key .. ".refund#farmId")
    if refundFarmId ~= nil then
        self.pendingRefund = { farmId = refundFarmId, amount = getXMLFloat(xmlFile, key .. ".refund#amount") or 0 }
    end
end

-- deleteMap: the balls go with the map.
function TheContractorShowThrow:delete()
    if self.go ~= nil then
        deleteBalls(self.go)
        self.go = nil
    end
end

-- Console ----------------------------------------------------------------------------------------------

local function formatMinute(minute)
    return string.format("%02d:%02d", math.floor(minute / 60), minute % 60)
end

-- tcShow throw: the stall (open or not, a go on and its balls), then the
-- day's leaderboard. Nothing of the goes still to come.
function TheContractorShowThrow:describe(farmId, context)
    local event = getShowEvent()
    local lines = {}
    if event == nil then
        table.insert(lines, "There's no show announced.")
    else
        local stall = self:getStall()
        local price = g_i18n:formatMoney(TheContractorShowThrow.getPrice(), 0, true, true)
        if self:isOpen() then
            table.insert(lines, string.format("Show %d's ball-throwing stall is open until %02d:00: %d balls for %s.",
                event.id, TCShowThrow.CLOSE_HOUR, TCShowThrow.BALLS, price))
        else
            table.insert(lines, string.format(
                "Show %d's ball-throwing stall is open on the day, %02d:%02d to %02d:00 (%d balls for %s); closed now.",
                event.id, math.floor(TheContractorShow.PEOPLE_HOUR), math.floor(TheContractorShow.PEOPLE_HOUR % 1 * 60 + 0.5),
                TCShowThrow.CLOSE_HOUR, TCShowThrow.BALLS, price))
        end
        if stall ~= nil and TCConsole.hasPosition(context) then
            table.insert(lines, string.format("  The stall's table is at %.0f, %.0f, %.0f m from you.", stall.x, stall.z,
                math.sqrt((stall.x - context.x) ^ 2 + (stall.z - context.z) ^ 2)))
        elseif stall == nil and getToday() == event.day then
            table.insert(lines, "  The showground has no stand for it.")
        end
    end
    local go = self.go
    if go ~= nil then
        local states = {}
        local names = { [BALL.READY] = "on the table", [BALL.THROWN] = "in the air", [BALL.DONE] = "done" }
        for i, entry in ipairs(go.balls) do
            local text = string.format("ball %d %s", i, names[entry.state] or "?")
            if entry.state == BALL.DONE then
                text = text .. string.format(" (%d%s)", entry.points or 0, entry.foul and ", over the line" or "")
            end
            table.insert(states, text)
        end
        table.insert(lines, string.format("  %s (farm %d) is having a go: %s; %d so far.", go.name or "?", go.farmId or 0,
            table.concat(states, ", "), TCShowThrow.getScore(go.balls)))
    end
    local result = self.result
    if result ~= nil then
        table.insert(lines, string.format("  The last go: %s scored %d%s.", result.name or "?", result.score,
            result.prize > 0 and string.format(", winning %s back", g_i18n:formatMoney(result.prize, 0, true, true)) or ""))
    end
    local board = self:getBoard()
    if #board == 0 then
        table.insert(lines, "  Nobody's on the leaderboard yet.")
    else
        table.insert(lines, string.format("  The leaderboard%s:", (event ~= nil and self.showId == event.id) and "" or
            " (the last show's)"))
        for i, entry in ipairs(board) do
            local who = "a visitor"
            if (entry.farmId or 0) > 0 then
                who = string.format("farm %d", entry.farmId)
            elseif (entry.farmerId or 0) > 0 then
                who = string.format("farmer %d", entry.farmerId)
            end
            table.insert(lines, string.format("    %d. %s (%s): %d, at %s", i, TheContractorShowThrow.getEntryName(entry),
                who, entry.score, formatMinute(entry.minute or 0)))
        end
    end
    return table.concat(lines, "\n")
end

-- tcDebug showThrow: roll the farmers' and visitors' goes again, put a
-- score on the board for the typing player, or end the go on now.
function TheContractorShowThrow:consoleDebug(farmId, args, context)
    local action = args[1] ~= nil and string.lower(args[1]) or nil
    local event = getShowEvent()
    if action == "roll" then
        if event == nil then
            return "There's no show announced."
        end
        local count = self:rollSchedule(event)
        local lines = { string.format("Rolled %d goes by farmers and visitors for show %d:", count, event.id) }
        local tc = getTC()
        for _, go in ipairs(self.schedule) do
            local person = go.farmerId ~= nil and tc.Farmers ~= nil and tc.Farmers:getPerson(go.farmerId) or nil
            table.insert(lines, string.format("  %s %s: %d", formatMinute(go.minute),
                go.farmerId ~= nil and string.format("farmer %d (%s)", go.farmerId, person ~= nil and person.name or "?") or
                ("visitor " .. tostring(go.visitor)), go.score))
        end
        return table.concat(lines, "\n")
    elseif action == "score" then
        local score = tonumber(args[2] or "")
        if score == nil or score < 0 or score > TCShowThrow.getMaxScore() or args[3] ~= nil then
            return false
        end
        if event == nil then
            return "There's no show announced."
        end
        if self.showId ~= event.id then
            self:reset(event.id)
        end
        local user = TheContractorShowThrow.getUserInfo(context ~= nil and context.userId or
            g_currentMission.playerUserId)
        if user == nil then
            return "No player to score for."
        end
        local best = self:addBoardScore({ key = TCShowThrow.getPlayerKey(user.uniqueId), name = user.name,
            farmId = farmId, score = math.floor(score), minute = getMinute() })
        self:sync()
        return string.format("%s scored %d at the ball-throwing stall%s.\n%s", user.name, math.floor(score),
            best and " (their best today)" or " (not their best today)", self:describe(farmId, context))
    elseif action == "end" then
        if self.go == nil then
            return "Nobody's having a go."
        end
        self:finishGo()
        return "The go's ended.\n" .. self:describe(farmId, context)
    end
    return false
end

function TheContractorShowThrow.registerConsoleCommands()
    TCConsole.register("show", "throw", {
        description = "The show's ball-throwing stall: whether it's open, who's having a go, and the day's leaderboard",
        serverOnly = false,
        run = function(farmId, args, context)
            if args[1] ~= nil then
                return false
            end
            return g_currentMission.TheContractor.ShowThrow:describe(farmId, context)
        end,
    })
    TCConsole.register("debug", "showThrow", {
        args = "<roll|score|end> [score]",
        description = "The show's ball-throwing stall: roll the farmers' and visitors' goes again, put a score on the leaderboard for you, or end the go on now",
        run = function(farmId, args, context)
            return g_currentMission.TheContractor.ShowThrow:consoleDebug(farmId, args, context)
        end,
    })
end
