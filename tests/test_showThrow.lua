-- 205: the show's ball-throwing stall. Its place on the showground (the
-- first stand, the others as before, its buckets inside the gazebo clear of
-- its table, the same on every machine), a throw's scoring on what the
-- server reads of a ball (the line, a new throw once, a drop not counted,
-- into a bucket only through its rim), a go from asking to its end (paid
-- for, one at a time, only its player's balls, the prize back, the board),
-- the farmers' and visitors' goes through the day (simulated: their
-- scores' spread), the leaderboard (best per person, ties to the earlier)
-- and its leader's prize at 16:00, and the stall's sync, save, deleted farm
-- and retired farmer.
--
-- The real show scene, TCShowThrow, ShowThrow and Show (its results); the
-- balls, the engine's bodies, players and users, the stands and the
-- farmers faked.

local SHOW_DAY = 51
local HOST_ID = 7

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor", dir = "" }
    Environment = { PERIODS_IN_YEAR = 12 }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    Event = { new = function(mt) return setmetatable({}, mt) end }
    InitEventClass = function() end
    MessageType = { DAY_CHANGED = 1, HOUR_CHANGED = 2, FARMLAND_OWNER_CHANGED = 3 }
    g_messageCenter = { subscribe = function() end, unsubscribeAll = function() end }
    FarmManager.SPECTATOR_FARM_ID = 0
    world.events = {}
    g_server = { broadcastEvent = function(_, event) table.insert(world.events, event) end }
    TheContractorStaff = { generateName = function(gender) return "Visitor " .. gender end,
        scalePay = function(pay) return pay end }
    TheContractorJob = { STATE = { OFFERED = 1, NEGOTIATING = 2 } }
    TheContractorJobGeneration = { JOB_TYPES = {} }

    world:load("src/util/TCCalendar.lua")
    world:load("src/util/TCAuctionAttendance.lua")
    world:load("src/util/TCAuctionLayout.lua")
    world:load("src/util/TCAuctionScene.lua")
    world:load("src/util/TCShowScene.lua")
    world:load("src/util/TCShowStands.lua")
    world:load("src/util/TCShowThrow.lua")
    world:load("src/business/PublicEvents.lua")
    world:load("src/business/EventDay.lua")
    world:load("src/business/Show.lua")
    world:load("src/business/ShowThrow.lua")
    world:load("src/events/TCShowEvent.lua")
    world:load("src/events/TCShowPlacingEvent.lua")
    world:load("src/events/TCShowThrowEvent.lua")

    g_currentMission.environment = {
        currentYear = 1, currentPeriod = 1, currentDayInPeriod = 1, daysPerPeriod = 10,
        plannedDaysPerPeriod = 10, currentMonotonicDay = 1, currentHour = 0, dayTime = 0,
    }
    world.balance = { [1] = 100, [2] = 100 }
    g_farmManager.getFarmById = function(_, farmId)
        if world.balance[farmId] == nil then
            return nil
        end
        return { farmId = farmId, getBalance = function() return world.balance[farmId] end }
    end
    world.money = {}
    g_currentMission.addMoney = function(_, amount, farmId, moneyType)
        world.balance[farmId] = (world.balance[farmId] or 0) + amount
        table.insert(world.money, { amount = amount, farmId = farmId, moneyType = moneyType })
    end

    -- The engine: each ball's body (position and velocity), the ground flat
    -- at 0.
    g_terrainNode = 1
    getTerrainHeightAtWorldPos = function() return 0 end
    world.nodes = {}
    world.nextNode = 100
    getWorldTranslation = function(node)
        local body = world.nodes[node]
        return body.x, body.y, body.z
    end
    getLinearVelocity = function(node)
        local body = world.nodes[node]
        return body.vx or 0, body.vy or 0, body.vz or 0
    end
    entityExists = function(node) return world.nodes[node] ~= nil end
    world.balls = {}
    TCShowBall = {
        spawn = function(x, y, z)
            local node = world.nextNode
            world.nextNode = node + 1
            world.nodes[node] = { x = x, y = y, z = z, vx = 0, vy = -1, vz = 0 }
            local ball = { nodeId = node, isDeleted = false }
            function ball:delete()
                self.isDeleted = true
                world.nodes[self.nodeId] = nil
            end
            world:register(ball)
            table.insert(world.balls, ball)
            return ball
        end,
    }

    -- Players: the host (user 1, farm 1) and a client (user 2, farm 2).
    world.users = {}
    world.players = {}
    local function addUser(userId, name, uniqueId, farmId)
        world.users[userId] = { getNickname = function() return name end, getUniqueUserId = function() return uniqueId end }
        local player = { userId = userId, farmId = farmId, x = 0, z = 0 }
        function player:getPosition()
            return self.x, 0, self.z
        end
        world.players[userId] = player
    end
    addUser(1, "Sam", "uid-sam", 1)
    addUser(2, "Jo", "uid-jo", 2)
    g_currentMission.playerUserId = 1
    g_currentMission.playerNickname = "Sam"
    g_currentMission.userManager = {
        getUserByUserId = function(_, userId) return world.users[userId] end,
        getUserIdByConnection = function(_, connection) return connection.userId end,
    }
    g_currentMission.playerSystem = {
        getPlayerByUserId = function(_, userId) return world.players[userId] end,
    }

    local tc = g_currentMission.TheContractor
    world.people = { [7] = { id = 7, name = "Tom" }, [8] = { id = 8, name = "Ann" }, [9] = { id = 9, name = "Bob" } }
    tc.Farmers = { getPerson = function(_, id) return world.people[id] end }

    -- The showground (tests/test_showStands.lua's) and the stands.
    local rect = { cx = 100, cz = 50, angle = 0, halfU = 60, halfV = 30 }
    local entrance = { x = rect.cx + rect.halfU + 10, z = rect.cz }
    world.scene = TCAuctionLayout.getScene(TCAuctionLayout.layOutOpenRect(rect, entrance), entrance, 99)
    world.scene.dressing = "show"
    world.open = false
    world.farmersAtShow = { 7, 8 }
    tc.ShowStands = {
        isOpen = function() return world.open end,
        getScene = function() return world.open and world.scene or nil end,
        getFarmersAtShow = function() return world.farmersAtShow end,
    }

    tc.PublicEvents = TheContractorPublicEvents.new()
    tc.Show = TheContractorShow.new()
    tc.ShowThrow = TheContractorShowThrow.new()
    tc.ShowThrow:register(tc.Show)
    world.tc = tc
    world.stall = tc.ShowThrow
    return world
end

-- The show on SHOW_DAY, its showground out, at hour.
local function openShow(world, hour)
    local event = { id = 3, day = SHOW_DAY, fieldId = 5, hostFarmerId = HOST_ID }
    world.tc.Show.event = event
    world.stall:reset(event.id)
    world.open = true
    local environment = g_currentMission.environment
    environment.currentMonotonicDay = SHOW_DAY
    environment.currentHour = math.floor(hour or 10)
    environment.dayTime = (hour or 10) * 3600000
    return event
end

-- A player stood in front of the stall's table, a step back from the line.
local function standAtTable(world, userId)
    local line = world.stall:getStall().line
    local player = world.players[userId]
    player.x, player.z = line.x + line.nx * 0.5, line.z + line.nz * 0.5
    return player.x, player.z
end

local function update(world, seconds)
    world.stall:update((seconds or 0.1) * 1000)
end

-- The go's target with these points.
local function findTarget(world, points)
    for _, target in ipairs(world.stall.go.targets) do
        if target.points == points then
            return target
        end
    end
end

-- Throws a go's ball (index) from (fromX, fromZ) into the bucket worth
-- points (nil: onto the ground, out of every bucket): over its rim, then in.
local function throwInto(world, index, points, fromX, fromZ)
    local entry = world.stall.go.balls[index]
    local ball = entry.object
    ball.thrownFromPosition = { fromX, 1, fromZ }
    local body = world.nodes[ball.nodeId]
    local target = points ~= nil and findTarget(world, points) or nil
    local x, z = body.x, body.z
    if target ~= nil then
        x, z = target.x, target.z
    else
        x, z = x + 0.5, z + 0.5
    end
    body.x, body.y, body.z, body.vy = x, (target ~= nil and target.floorY or 0) + 1, z, -3
    update(world)
    body.y = (target ~= nil and target.floorY or 0) + 0.05
    update(world)
    if target == nil then
        -- Lying still on the ground.
        body.vx, body.vy, body.vz = 0, 0, 0
        update(world, 0.4)
        update(world, 0.4)
    end
end



-- The showground ------------------------------------------------------------------------------------

test("the stall's on the first stand; the association, careers and candidates keep theirs; fewer than four stands have none", function()
    setup()
    local stalls = TCShowScene.getStallStands(5)
    assertEquals(stalls.throw, 1)
    assertEquals(stalls.association, 2)
    assertEquals(stalls.careers, 4)
    assertEquals(table.concat(TCShowScene.getCandidateStands(5), ","), "3,5")
    assertEquals(TCShowScene.getStallStands(4).throw, 1)
    assertEquals(table.concat(TCShowScene.getCandidateStands(4), ","), "3")
    assertEquals(TCShowScene.getStallStands(3).throw, nil, "no stand spare")
    assertEquals(TCShowScene.getStallStands(2).throw, nil)
end)

test("inside the stall's gazebo: the buckets behind the table and the line, the stallholder clear of them, the balls on the table", function()
    local world = setup()
    local dressed = TCShowScene.layOut(world.scene)
    local throw = dressed.throw
    assertTrue(throw ~= nil, "the stall's laid out")
    local stand, tableProp
    for _, prop in ipairs(dressed.props) do
        if prop.kind == "stand" and prop.stall == "throw" then
            stand = prop
        elseif prop.kind == "standTable" and prop.stall == "throw" then
            tableProp = prop
        end
    end
    assertTrue(stand ~= nil and tableProp ~= nil and throw.tableProp == tableProp)
    local function depth(x, z)
        -- Back from the line (into the stall), metres.
        return -((x - throw.line.x) * throw.line.nx + (z - throw.line.z) * throw.line.nz)
    end
    local half = TCShowScene.SIZES.stand.width * 0.5
    local buckets = 0
    for _, prop in ipairs(dressed.props) do
        if prop.kind == "throwBucket" then
            buckets = buckets + 1
            assertTrue(math.abs(prop.x - stand.x) < half - 0.1 and math.abs(prop.z - stand.z) < half - 0.1,
                "inside the gazebo")
            assertTrue(depth(prop.x, prop.z) > 1.0, "behind the front table")
        end
    end
    assertEquals(buckets, #throw.targets)
    local points = {}
    for _, target in ipairs(throw.targets) do
        table.insert(points, target.points)
        assertTrue(not TCShowThrow.isBehindLine(target.x, target.z, throw.line), "the far side of the line")
        for _, stall in ipairs(dressed.stalls) do
            if stall.role == "throw" then
                assertTrue(math.sqrt((stall.x - target.x) ^ 2 + (stall.z - target.z) ^ 2) > 0.5,
                    "the stallholder clear of a bucket")
            end
        end
    end
    table.sort(points)
    assertEquals(table.concat(points, ","), "1,1,1,2,2,3")
    -- Every bucket on the gazebo's trestle table (on the stand's ground), the
    -- front row worth less than the back.
    local frontRow, backRow = math.huge, 0
    for _, target in ipairs(throw.targets) do
        assertTrue((target.prop.raise or 0) > 0, "on the table")
        assertTrue(target.prop.baseOf ~= nil and target.prop.baseOf.x == stand.x)
        local d = depth(target.x, target.z)
        if target.points == 1 then
            frontRow = math.min(frontRow, d)
        else
            backRow = math.max(backRow, d)
            assertTrue(d > frontRow, "the back row further back")
        end
    end
    for i, a in ipairs(throw.targets) do
        for j = i + 1, #throw.targets do
            local b = throw.targets[j]
            assertTrue(math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) >= TCShowScene.SIZES.throwBucket.width,
                "buckets side by side, not in each other")
        end
    end
    assertEquals(#throw.balls, TCShowThrow.BALLS)
    for _, ball in ipairs(throw.balls) do
        assertTrue(math.sqrt((ball.x - tableProp.x) ^ 2 + (ball.z - tableProp.z) ^ 2) < 0.5, "on the table")
    end
    -- The stall's chalkboard and stallholder, and the same from the same scene.
    local boards = 0
    for _, prop in ipairs(dressed.props) do
        if prop.kind == "board" and prop.board == TCShowScene.THROW_STALL.board then
            boards = boards + 1
        end
    end
    assertEquals(boards, 1)
    local again = TCShowScene.layOut(world.scene).throw
    assertEquals(again.targets[4].x, throw.targets[4].x)
    assertEquals(again.line.z, throw.line.z)
end)

-- A throw (pure) ---------------------------------------------------------------------------------------

local function ctx()
    local line = { x = 0, z = 0, nx = 0, nz = -1 }
    return { line = line, targets = { { points = 3, x = 0, z = 2, floorY = 0 } } }
end

test("a throw from behind the line into a bucket through its rim scores it, once", function()
    setup()
    local ball = TCShowThrow.newBall()
    local c = ctx()
    -- Lying on the table, moved about: not a throw.
    assertEquals(TCShowThrow.updateBall(ball, { x = 0, y = 1, z = 0.3, time = 0, dt = 0.1, distance = 0.3 }, c), nil)
    assertEquals(ball.state, TCShowThrow.BALL.READY)
    assertEquals(TCShowThrow.updateBall(ball, { x = 0, y = 1.4, z = 0.5, time = 1, dt = 0.1, distance = 0.5,
        thrownFrom = { 0, 1, -0.6 } }, c), "thrown")
    assertEquals(ball.state, TCShowThrow.BALL.THROWN)
    assertEquals(ball.foul, false)
    assertEquals(TCShowThrow.updateBall(ball, { x = 0, y = 0.6, z = 2, speed = 3, time = 1.3, dt = 0.1, distance = 2 }, c), nil)
    assertEquals(TCShowThrow.updateBall(ball, { x = 0.05, y = 0.2, z = 2, speed = 3, time = 1.4, dt = 0.1, distance = 2 }, c),
        "done")
    assertEquals(ball.points, 3)
    -- Done: nothing it does after counts again, even thrown again.
    assertEquals(TCShowThrow.updateBall(ball, { x = 0, y = 0.6, z = 2, time = 2, dt = 0.1, distance = 2,
        thrownFrom = { 0, 1, -0.6 } }, c), nil)
    assertEquals(ball.points, 3)
end)

test("a throw from over the line scores nothing, in a bucket or not", function()
    setup()
    local ball = TCShowThrow.newBall()
    local c = ctx()
    TCShowThrow.updateBall(ball, { x = 0, y = 1.4, z = 0.5, time = 1, dt = 0.1, distance = 0.5, thrownFrom = { 0, 1, 0.2 } }, c)
    assertTrue(ball.foul, "leaning over the table")
    TCShowThrow.updateBall(ball, { x = 0, y = 0.6, z = 2, speed = 3, time = 1.2, dt = 0.1, distance = 2 }, c)
    assertEquals(TCShowThrow.updateBall(ball, { x = 0, y = 0.2, z = 2, speed = 3, time = 1.3, dt = 0.1, distance = 2 }, c),
        "done")
    assertEquals(ball.points, 0)
    assertEquals(ball.target, 3, "it went in, for nothing")
    -- Just short of THROW_LINE back from it is over it too.
    assertTrue(not TCShowThrow.isBehindLine(0, -TCShowThrow.THROW_LINE * 0.5, c.line))
    assertTrue(TCShowThrow.isBehindLine(0, -TCShowThrow.THROW_LINE * 1.5, c.line))
end)

test("a ball only scores a bucket dropping in through the rim: not through its side, nor rolling past", function()
    setup()
    local c = ctx()
    local ball = TCShowThrow.newBall()
    TCShowThrow.updateBall(ball, { x = 0, y = 0.2, z = 1, time = 1, dt = 0.1, distance = 1, thrownFrom = { 0, 1, -0.6 } }, c)
    -- Low the whole way, inside the bucket's ring below its rim: through its side.
    assertEquals(TCShowThrow.updateBall(ball, { x = 0, y = 0.15, z = 2, speed = 2, time = 1.2, dt = 0.1, distance = 2 }, c), nil)
    assertEquals(ball.state, TCShowThrow.BALL.THROWN)
    -- Over the rim, but outside the ring, then down beside it.
    TCShowThrow.updateBall(ball, { x = 0.3, y = 0.6, z = 2, speed = 2, time = 1.3, dt = 0.1, distance = 2 }, c)
    assertEquals(TCShowThrow.updateBall(ball, { x = 0.3, y = 0.1, z = 2, speed = 2, time = 1.4, dt = 0.1, distance = 2 }, c), nil)
end)

test("a thrown ball's done for nothing once it's still, or at the latest BALL_SETTLE after its throw, or gone", function()
    setup()
    local c = ctx()
    local ball = TCShowThrow.newBall()
    TCShowThrow.updateBall(ball, { x = 0, y = 1, z = 0, time = 0, dt = 0.1, distance = 0, thrownFrom = { 0, 1, -0.6 } }, c)
    -- Still for a moment straight after the throw: not done yet.
    assertEquals(TCShowThrow.updateBall(ball, { x = 1, y = 0, z = 1, speed = 0, time = 0.1, dt = 0.1, distance = 1 }, c), nil)
    TCShowThrow.updateBall(ball, { x = 1, y = 0, z = 1, speed = 0, time = 0.4, dt = 0.3, distance = 1 }, c)
    assertEquals(TCShowThrow.updateBall(ball, { x = 1, y = 0, z = 1, speed = 0, time = 0.7, dt = 0.3, distance = 1 }, c), "done")
    assertEquals(ball.points, 0)

    local rolling = TCShowThrow.newBall()
    TCShowThrow.updateBall(rolling, { x = 0, y = 1, z = 0, time = 0, dt = 0.1, distance = 0, thrownFrom = { 0, 1, -0.6 } }, c)
    assertEquals(TCShowThrow.updateBall(rolling, { x = 1, y = 0, z = 1, speed = 1, time = TCShowThrow.BALL_SETTLE - 0.1,
        dt = 0.1, distance = 1 }, c), nil)
    assertEquals(TCShowThrow.updateBall(rolling, { x = 1, y = 0, z = 1, speed = 1, time = TCShowThrow.BALL_SETTLE, dt = 0.1,
        distance = 1 }, c), "done")

    -- Never thrown, carried or rolled off: gone for nothing.
    local lost = TCShowThrow.newBall()
    assertEquals(TCShowThrow.updateBall(lost, { x = 9, y = 0, z = 0, time = 0, dt = 0.1,
        distance = TCShowThrow.BALL_LOST + 1 }, c), "done")
    assertTrue(lost.lost)
    assertEquals(lost.points, 0)
end)

-- A go ---------------------------------------------------------------------------------------------------

test("a go: paid for, three balls on the table, only its player can pick them up, and only until each is thrown", function()
    local world = setup()
    openShow(world, 10)
    local A = TCShowStands.ANSWER
    local answer, value = world.stall:startGo(1, nil)
    assertEquals(answer, A.THROW_STARTED)
    assertEquals(value, TCShowThrow.BALLS)
    assertEquals(world.money[1].amount, -TCShowThrow.PRICE, "the price, no more than EconomyScale's")
    assertEquals(world.money[1].farmId, 1)
    assertEquals(world.money[1].moneyType, MoneyType.TC_SHOW_GAMES)
    assertEquals(#world.balls, TCShowThrow.BALLS)
    local go = world.stall.go
    assertEquals(go.userId, 1)
    assertEquals(go.name, "Sam")
    local ball = go.balls[1].object
    assertTrue(world.stall:canPickUp(ball, world.players[1]), "the go's player")
    assertTrue(not world.stall:canPickUp(ball, world.players[2]), "anyone else")
    -- Someone else is told to wait, the player that their go's on.
    assertEquals((world.stall:startGo(2, { userId = 2 })), A.THROW_BUSY)
    assertEquals((world.stall:startGo(1, nil)), A.THROW_YOURS)
    assertEquals(#world.money, 1, "nobody else charged")
    -- Thrown: it can't be picked up again.
    local fromX, fromZ = standAtTable(world, 1)
    throwInto(world, 1, 2, fromX, fromZ)
    assertEquals(go.balls[1].state, TCShowThrow.BALL.DONE)
    assertTrue(not world.stall:canPickUp(ball, world.players[1]))
    assertTrue(world.stall:canPickUp(go.balls[2].object, world.players[1]))
end)

test("a go isn't started closed, after 16:00, without the money or for a spectator", function()
    local world = setup()
    local A = TCShowStands.ANSWER
    assertEquals((world.stall:startGo(1, nil)), A.CLOSED, "no show")
    openShow(world, TCShowThrow.CLOSE_HOUR + 0.5)
    assertEquals((world.stall:startGo(1, nil)), A.CLOSED, "the stall's closed for the prizes")
    openShow(world, 10)
    world.balance[2] = 1
    assertEquals((world.stall:startGo(2, { userId = 2 })), A.CANT_AFFORD)
    assertEquals((world.stall:startGo(0, nil)), A.CANT_AFFORD, "a spectator has no farm to pay")
    assertEquals(#world.money, 0)
    assertEquals(world.stall.go, nil)
end)

test("the go's played out: its score on the board, a prize back for a good one, the balls gone, the result for the stallholder", function()
    local world = setup()
    openShow(world, 11)
    world.stall:startGo(1, nil)
    local fromX, fromZ = standAtTable(world, 1)
    throwInto(world, 1, 3, fromX, fromZ)
    throwInto(world, 2, 2, fromX, fromZ)
    throwInto(world, 3, 2, fromX, fromZ)
    local go = world.stall.go
    assertEquals(go.balls[1].points, 3)
    assertEquals(go.balls[2].points, 2)
    assertEquals(go.balls[3].points, 2)
    assertTrue(go.endAt ~= nil, "ending once the last one's seen down")
    update(world, TCShowThrow.END_DELAY + 0.1)
    assertEquals(world.stall.go, nil)
    for _, ball in ipairs(world.balls) do
        assertTrue(ball.isDeleted, "the balls taken away")
    end
    local result = world.stall.result
    assertEquals(result.score, 7)
    assertEquals(result.userId, 1)
    assertEquals(result.prize, TCShowThrow.PRIZE_MONEY)
    assertTrue(result.newBest)
    local last = world.money[#world.money]
    assertEquals(last.amount, TCShowThrow.PRIZE_MONEY)
    assertEquals(last.moneyType, MoneyType.TC_SHOW_GAMES)
    local board = world.stall:getBoard()
    assertEquals(#board, 1)
    assertEquals(board[1].key, TCShowThrow.getPlayerKey("uid-sam"))
    assertEquals(board[1].score, 7)
    assertEquals(board[1].farmId, 1)

    -- A worse go later: no prize, the board keeps the best.
    world.stall:startGo(1, nil)
    throwInto(world, 1, 1, fromX, fromZ)
    throwInto(world, 2, nil, fromX, fromZ)
    throwInto(world, 3, nil, fromX, fromZ)
    local paid = #world.money
    update(world, TCShowThrow.END_DELAY + 0.1)
    assertEquals(#world.money, paid, "no prize for 1")
    assertEquals(world.stall.result.score, 1)
    assertTrue(not world.stall.result.newBest)
    assertEquals(world.stall:getBoard()[1].score, 7)
    assertTrue(#world.events > 0, "sent to the clients")
end)

test("throws from over the line count for nothing and are told; walking off ends the go, the balls left counting nothing", function()
    local world = setup()
    openShow(world, 11)
    world.stall:startGo(1, nil)
    local line = world.stall:getStall().line
    standAtTable(world, 1)
    -- Thrown from inside the stall, past the table.
    throwInto(world, 1, 3, line.x - line.nx * 0.5, line.z - line.nz * 0.5)
    assertTrue(world.stall.go.balls[1].foul)
    assertEquals(world.stall.go.balls[1].points, 0)
    -- Off down the showground.
    local player = world.players[1]
    player.x = player.x + TCShowThrow.WALK_AWAY + 1
    update(world)
    assertEquals(world.stall.go, nil)
    assertEquals(world.stall.result.score, 0)
    assertEquals(world.stall.result.fouls, 1)
    assertEquals(#world.stall:getBoard(), 0, "nothing on the board for 0")
end)

test("a go's player leaving the game ends it; one stopped by the show's end is refunded only when it's called off", function()
    local world = setup()
    openShow(world, 11)
    world.stall:startGo(2, { userId = 2 })
    world.players[2] = nil
    update(world)
    assertEquals(world.stall.go, nil)
    assertEquals(world.stall.result.userId, 2)

    world.stall:startGo(1, nil)
    world.stall:abortGo(true)
    assertEquals(world.money[#world.money].amount, TCShowThrow.PRICE, "refunded")
    assertTrue(world.balls[#world.balls].isDeleted)
end)

-- The farmers' and visitors' goes -------------------------------------------------------------------

test("the day's goes: through the open day in order, the farmers at the show (never a breeder) and visitors filling in", function()
    local world = setup()
    local event = openShow(world, 0)
    math.randomseed(205)
    world.stall.random = math.random
    world.stall.randomInt = math.random
    -- ShowStands' farmers at the show leave the breeders out (188).
    world.farmersAtShow = { 7, 8 }
    local count = world.stall:rollSchedule(event)
    assertEquals(count, TCShowThrow.NPC_GOES)
    local farmers, visitors, last = 0, 0, -1
    for _, go in ipairs(world.stall.schedule) do
        assertTrue(go.minute >= TCShowThrow.FROM_MINUTE and go.minute <= TCShowThrow.TO_MINUTE)
        assertTrue(go.minute >= last, "in order")
        last = go.minute
        if go.farmerId ~= nil then
            assertTrue(go.farmerId == 7 or go.farmerId == 8, "a farmer at the show")
            farmers = farmers + 1
        else
            assertTrue(go.visitor ~= nil)
            visitors = visitors + 1
        end
    end
    assertTrue(farmers > 0 and visitors > 0)
    -- No farmers about: all visitors.
    world.farmersAtShow = {}
    world.stall:rollSchedule(event)
    for _, go in ipairs(world.stall.schedule) do
        assertEquals(go.farmerId, nil)
    end
end)

test("the farmers' and visitors' goes go on the board at their minute, a farmer by name, nothing for a score of 0 or a farmer gone", function()
    local world = setup()
    local event = openShow(world, 9)
    world.stall.schedule = {
        { minute = 8 * 60 + 30, farmerId = 7, score = 6 },
        { minute = 8 * 60 + 40, visitor = "Gareth Price", score = 0 },
        { minute = 8 * 60 + 50, farmerId = 99, score = 9 },
        { minute = 10 * 60, visitor = "Rhys Morgan", score = 7 },
    }
    update(world)
    assertEquals(#world.stall.schedule, 1, "the three due by 09:00 taken")
    local board = world.stall:getBoard()
    assertEquals(#board, 1)
    assertEquals(board[1].farmerId, 7)
    assertEquals(TheContractorShowThrow.getEntryName(board[1]), "Tom")
    -- The rest by 16:00's results, the clock jumped past their minutes.
    g_currentMission.environment.dayTime = TCShowThrow.CLOSE_HOUR * 3600000
    local placings = world.stall:getPlacings(event)
    assertEquals(#world.stall.schedule, 0)
    assertEquals(placings[1].who, "Rhys Morgan", "the visitor's 7 leads")
end)

test("simulated: most goes are middling, the day's best usually beatable but not always, and a full score rare", function()
    setup()
    math.randomseed(20512)
    local goes, days = 20000, 4000
    local scores = {}
    for i = 1, goes do
        scores[i] = TCShowThrow.rollScore(TCShowThrow.rollSkill(math.random), math.random)
    end
    table.sort(scores)
    local median = scores[math.floor(goes / 2)]
    local full = 0
    for _, score in ipairs(scores) do
        if score == TCShowThrow.getMaxScore() then
            full = full + 1
        end
    end
    local bests, fullDays, beatable = {}, 0, 0
    for d = 1, days do
        local best = 0
        for _, go in ipairs(TCShowThrow.rollSchedule({ 7, 8 }, math.random, math.random, function() return "v" end)) do
            best = math.max(best, go.score)
        end
        bests[d] = best
        if best == TCShowThrow.getMaxScore() then
            fullDays = fullDays + 1
        end
        -- A good go (a 3 and two 2s and a bit) beats it.
        if best < 8 then
            beatable = beatable + 1
        end
    end
    table.sort(bests)
    local medianBest = bests[math.floor(days / 2)]
    print(string.format("\n    a go's median %d, a full score %.2f%% of goes; the day's best: median %d, under 8 on %.0f%% of days, full on %.2f%%",
        median, 100 * full / goes, medianBest, 100 * beatable / days, 100 * fullDays / days))
    assertTrue(median >= 2 and median <= 4, "middling")
    assertTrue(medianBest >= 5 and medianBest <= 7, "a fair day's best")
    assertTrue(beatable / days > 0.5 and beatable / days < 0.95, "usually beatable, not always")
    assertTrue(fullDays / days < 0.04, "a full score rare")
end)

-- The leaderboard and its prize --------------------------------------------------------------------------------

test("the leaderboard: one entry a person, their best; ties to whoever got there first", function()
    setup()
    local board = {}
    assertTrue(TCShowThrow.addScore(board, { key = "u:a", name = "Amy", farmId = 1, score = 5, minute = 600 }, 1))
    assertTrue(TCShowThrow.addScore(board, { key = "f:7", name = "Tom", farmerId = 7, score = 8, minute = 610 }, 2))
    assertTrue(not TCShowThrow.addScore(board, { key = "u:a", name = "Amy", farmId = 1, score = 4, minute = 620 }, 3))
    assertTrue(not TCShowThrow.addScore(board, { key = "u:a", name = "Amy", farmId = 1, score = 5, minute = 625 }, 4),
        "equalling your best isn't a new one")
    assertTrue(TCShowThrow.addScore(board, { key = "u:a", name = "Amy", farmId = 2, score = 8, minute = 630 }, 5))
    assertEquals(#board, 2)
    local sorted = TCShowThrow.sortBoard(board)
    assertEquals(sorted[1].key, "f:7", "8 at 10:10 before 8 at 10:30")
    assertEquals(sorted[2].farmId, 2, "a player's farm is their best go's")
    -- The same minute: the one in first.
    TCShowThrow.addScore(board, { key = "v:x", name = "X", score = 9, minute = 700 }, 6)
    TCShowThrow.addScore(board, { key = "v:y", name = "Y", score = 9, minute = 700 }, 7)
    assertEquals(TCShowThrow.getLeader(board).key, "v:x")
    assertEquals(TCShowThrow.getLeader({}), nil)
    assertEquals(TCShowThrow.getLeader({ { key = "z", score = 0, minute = 1 } }), nil, "nobody scored")
end)

test("at 16:00 the leader's placed 1st in the show's results: a player's farm paid the stall's prize, no reputation or opinion", function()
    local world = setup()
    local event = openShow(world, 12)
    local tc = world.tc
    tc.RandomEvents = { getCompanyFarmIds = function() return { 1 } end }
    tc.Inbox = { postMessage = function() end }
    TheContractorInbox = { DISMISS_ACTION = "dismiss" }
    tc.Notices = { publish = function() end }
    world.reputation, world.opinions = {}, {}
    tc.Reputation = { addReputation = function(_, farmId, amount) table.insert(world.reputation, amount) end }
    tc.Relationships = { adjust = function(_, ...) table.insert(world.opinions, { ... }) end }
    world.stall:addBoardScore({ key = "f:8", name = "Ann", farmerId = 8, score = 7, minute = 600 })
    world.stall:addBoardScore({ key = TCShowThrow.getPlayerKey("uid-jo"), name = "Jo", farmId = 2, score = 9, minute = 700 })
    tc.Show:giveResults(event)
    local results = tc.Show:getResults()
    assertEquals(#results.placings, 1, "the leader only")
    local placing = results.placings[1]
    assertEquals(placing.titleKey, TheContractorShowThrow.TITLE_KEY)
    assertEquals(placing.placing, 1)
    assertEquals(placing.farmId, 2)
    assertEquals(placing.entrant, "Jo")
    assertEquals(placing.paid, TheContractorShow.scalePrize(TCShowThrow.HIGH_SCORE_PRIZE))
    assertEquals(world.money[#world.money].moneyType, MoneyType.TC_SHOW_PRIZES)
    assertEquals(#world.reputation, 0)
    assertEquals(#world.opinions, 0)
end)

test("a farmer or visitor leading wins it as a placing of theirs, nobody paid; an empty board places nobody", function()
    local world = setup()
    local event = openShow(world, 12)
    assertEquals(#world.stall:getPlacings(event), 0)
    world.stall:addBoardScore({ key = "v:Rhys", name = "Rhys", who = "Rhys", score = 6, minute = 600 })
    local placing = world.stall:getPlacings(event)[1]
    assertEquals(placing.who, "Rhys")
    assertEquals(placing.farmId, nil)
    world.stall:addBoardScore({ key = "f:9", name = "Bob", farmerId = 9, score = 10, minute = 650 })
    placing = world.stall:getPlacings(event)[1]
    assertEquals(placing.farmerId, 9)
    assertEquals(placing.who, nil)
    assertEquals(placing.reputation, 0)
    assertEquals(placing.opinion, 0)
end)

-- Sync, save, farms and farmers ---------------------------------------------------------------------------

test("a client gets the board, the go and its balls, and the last result, as the server has them", function()
    local world = setup()
    openShow(world, 11)
    world.stall:addBoardScore({ key = "f:7", name = "Tom", farmerId = 7, score = 6, minute = 600 })
    world.stall:addBoardScore({ key = "v:Rhys", name = "Rhys", who = "Rhys", score = 4, minute = 610 })
    world.stall.result = { seq = 4, userId = 2, name = "Jo", farmId = 2, score = 3, prize = 0, fouls = 1, newBest = true }
    world.stall:startGo(1, nil)
    local fromX, fromZ = standAtTable(world, 1)
    throwInto(world, 1, 2, fromX, fromZ)
    local stream = world:newStream()
    TheContractorShowThrow.writeState(stream, world.stall)
    local client = TheContractorShowThrow.new()
    client:applyState(TheContractorShowThrow.readState(stream))
    assertEquals(client.showId, 3)
    assertEquals(#client.board, 2)
    assertEquals(client:getBoard()[1].farmerId, 7)
    assertEquals(client.board[2].who, "Rhys")
    assertEquals(client.go.userId, 1)
    assertEquals(#client.go.balls, 3)
    assertEquals(client.go.balls[1].state, TCShowThrow.BALL.DONE)
    assertEquals(client.go.balls[1].points, 2)
    assertEquals(client.go.balls[2].objectId, world.stall.go.balls[2].objectId)
    assertEquals(client.result.seq, 4)
    assertEquals(client.result.fouls, 1)
    -- The client's hands ask its copy.
    assertTrue(client:canPickUp(world.stall.go.balls[2].object, world.players[1]))
    assertTrue(not client:canPickUp(world.stall.go.balls[1].object, world.players[1]))
end)

test("the board and the goes still to come survive a save; a go running then is refunded at load", function()
    local world = setup()
    openShow(world, 11)
    world.stall:addBoardScore({ key = "f:7", name = "Tom", farmerId = 7, score = 6, minute = 600 })
    world.stall:addBoardScore({ key = "u:uid-jo", name = "Jo", farmId = 2, score = 9, minute = 640 })
    world.stall.schedule = { { minute = 900, visitor = "Rhys", score = 5 }, { minute = 930, farmerId = 8, score = 2 } }
    world.stall:startGo(2, { userId = 2 })
    local xmlFile = {}
    world.stall:saveToXmlFile(xmlFile)

    local loaded = TheContractorShowThrow.new()
    loaded:loadFromXMLFile(xmlFile)
    assertEquals(loaded.showId, 3)
    assertEquals(#loaded.board, 2)
    assertEquals(loaded:getBoard()[1].key, "u:uid-jo", "a rejoining player keeps their entry")
    assertEquals(#loaded.schedule, 2)
    assertEquals(loaded.schedule[2].farmerId, 8)
    assertEquals(loaded.go, nil, "the balls aren't saved")
    local before = world.balance[2]
    world.tc.ShowThrow = loaded
    loaded:update(100)
    assertEquals(world.balance[2], before + TCShowThrow.PRICE, "refunded")
    assertEquals(loaded.pendingRefund, nil)
end)

test("a retired farmer's entry and goes are their successor's, the better kept if they've one of their own", function()
    local world = setup()
    openShow(world, 11)
    world.stall:addBoardScore({ key = "f:7", name = "Tom", farmerId = 7, score = 6, minute = 600 })
    world.stall:addBoardScore({ key = "f:8", name = "Ann", farmerId = 8, score = 4, minute = 610 })
    world.stall.schedule = { { minute = 900, farmerId = 7, score = 5 } }
    assertEquals(world.tc.Show:replacePerson(7, 8), 2)
    local board = world.stall:getBoard()
    assertEquals(#board, 1)
    assertEquals(board[1].farmerId, 8)
    assertEquals(board[1].score, 6)
    assertEquals(world.stall.schedule[1].farmerId, 8)
    -- One with no entry of their own just takes it (and the go passed on).
    assertEquals(world.stall:replacePerson(8, 9), 2)
    assertEquals(world.stall:getBoard()[1].key, TCShowThrow.getFarmerKey(9))
end)

test("the stall's leaderboard is the show's own: announced afresh, called off cleared", function()
    local world = setup()
    local event = openShow(world, 11)
    world.stall:addBoardScore({ key = "f:7", name = "Tom", farmerId = 7, score = 6, minute = 600 })
    world.stall:startGo(1, nil)
    world.tc.Show:callCompetitions("onCancelled", event)
    assertEquals(#world.stall.board, 0)
    assertEquals(world.stall.go, nil)
    assertEquals(world.money[#world.money].amount, TCShowThrow.PRICE, "the go refunded")
    world.tc.Show:callCompetitions("onAnnounced", { id = 4 })
    assertEquals(world.stall.showId, 4)
end)
