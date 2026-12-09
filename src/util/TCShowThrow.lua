-- The show's ball-throwing stall (205): the pure half, every machine.
-- TheContractorShowThrow (src/business/ShowThrow.lua) runs the stall on the
-- server and holds the day's leaderboard; TCShowThrowWorld (the
-- stallholder's talk, the thrower's notices) and TCShowBall (a ball) are
-- the engine's halves.
--
--   A go: PRICE for BALLS balls (a fixed fairground price, the user's
--     call: only FS25_EconomyScale's factor, so the stall's chalkboard can
--     say it), thrown with vanilla's hands into the buckets
--     (TCShowScene.THROW_STALL's targets, each worth its points).
--   A ball (updateBall, on what the server reads of it each frame): ready
--     on the table until it's thrown (vanilla's hands set
--     thrownFromPosition on a throw, never a drop); a throw from over the
--     line (isBehindLine) scores nothing. A thrown ball scores the first
--     bucket it drops into through the rim (findTarget), else nothing once
--     it's still or BALL_SETTLE seconds after the throw. A ball BALL_LOST
--     from the table is done for nothing, thrown or not.
--   A prize on the spot (PRIZE_SCORE or more): PRIZE_MONEY back, the
--     user's call (no teddy).
--   The leaderboard (addScore, sortBoard): one entry a person, their best,
--     ties to whoever got there first. The map's farmers at the show and
--     visitors fill it through the day (rollSchedule: NPC_GOES goes at
--     minutes from FROM_MINUTE to TO_MINUTE, each score rolled up front,
--     rollScore), and its leader wins HIGH_SCORE_PRIZE at 16:00.
--
-- Tested in tests/test_showThrow.lua.

TCShowThrow = {}

-- A go: its price (pounds, before EconomyScale) and balls.
TCShowThrow.PRICE = 2
TCShowThrow.BALLS = 3
-- A score of PRIZE_SCORE or more wins PRIZE_MONEY back on the spot
-- (pounds, before EconomyScale).
TCShowThrow.PRIZE_SCORE = 7
TCShowThrow.PRIZE_MONEY = 5
-- The day's high score wins this at 16:00 (a show amount: Show's
-- rewardPlacing scales it, as any prize).
TCShowThrow.HIGH_SCORE_PRIZE = 30
-- The stall takes goes until then (the results' hour).
TCShowThrow.CLOSE_HOUR = 16

-- Metres: a throw counts from at least THROW_LINE back from the line; a
-- ball BALL_LOST from the table is gone; a thrower WALK_AWAY from it ends
-- their go.
TCShowThrow.THROW_LINE = 0.1
TCShowThrow.BALL_LOST = 6
TCShowThrow.WALK_AWAY = 10
-- Seconds: a thrown ball's done BALL_SETTLE after its throw at the latest,
-- or once it's been under STILL_SPEED (m/s) for STILL_TIME, MIN_FLIGHT
-- after the throw at the soonest; the go ends END_DELAY after its last
-- ball's done (so the last one's seen landing).
TCShowThrow.BALL_SETTLE = 6
TCShowThrow.STILL_SPEED = 0.15
TCShowThrow.STILL_TIME = 0.5
TCShowThrow.MIN_FLIGHT = 0.3
TCShowThrow.END_DELAY = 2

-- The buckets (i3d/showThrowBucket.i3d, genShowPropsI3d.py's BUCKET),
-- metres: inside the rim, and the rim's height. A ball's radius
-- (i3d/showThrowBall.i3d's).
TCShowThrow.BUCKET = { inner = 0.135, height = 0.3 }
TCShowThrow.BALL_RADIUS = 0.035

-- A ball's state.
TCShowThrow.BALL = { READY = 1, THROWN = 2, DONE = 3 }

-- The farmers' and visitors' goes through the day (rollSchedule), minutes
-- of the day; a share of them the map's farmers at the show, the rest
-- visitors.
TCShowThrow.NPC_GOES = 12
TCShowThrow.FROM_MINUTE = 8 * 60
TCShowThrow.TO_MINUTE = 16 * 60 - 1
TCShowThrow.FARMER_SHARE = 0.4
-- A thrower's aim (rollScore): each ball at a bucket picked in proportion
-- to what it's worth to them (points times their chance of it), going in
-- with their chance: `low` at no skill to `high` at the best, by points.
-- Skill is the mean of SKILL_ROLLS rolls. Simulated in the tests.
TCShowThrow.HIT_CHANCE = {
    [1] = { low = 0.45, high = 0.9 },
    [2] = { low = 0.3, high = 0.75 },
    [3] = { low = 0.12, high = 0.5 },
}
TCShowThrow.SKILL_ROLLS = 2

-- A throw (pure) ---------------------------------------------------------------------------------------

-- Whether a throw from (px, pz) is behind the line: line = { x, z, nx, nz }
-- (TCShowScene.layOutThrowStall's, n the way out to the lane), at least
-- THROW_LINE back from it.
function TCShowThrow.isBehindLine(px, pz, line)
    if line == nil or px == nil then
        return false
    end
    return (px - line.x) * line.nx + (pz - line.z) * line.nz >= TCShowThrow.THROW_LINE
end

-- The bucket a ball at (x, y, z) has just dropped into, or nil: within its
-- rim and below it now, above the rim last time (prevY) and not below the
-- bucket's floor. targets: { { points, x, z, floorY } } (floorY: the
-- bucket's foot, in the world).
function TCShowThrow.findTarget(targets, x, y, z, prevY)
    if prevY == nil then
        return nil
    end
    local B = TCShowThrow.BUCKET
    for _, target in ipairs(targets or {}) do
        local rimY = target.floorY + B.height
        local dx, dz = x - target.x, z - target.z
        if dx * dx + dz * dz <= B.inner * B.inner and y < rimY and prevY >= rimY and
                y > target.floorY - TCShowThrow.BALL_RADIUS then
            return target
        end
    end
    return nil
end

function TCShowThrow.newBall()
    return { state = TCShowThrow.BALL.READY, points = 0 }
end

-- A ball's turn (pure) on what the server's just read of it. sample = {
--   x, y, z, speed (m/s), time (seconds, any clock), dt (seconds since the
--   last), distance (from the table, metres), thrownFrom ({ x, y, z } for
--   a throw since the last sample, else nil),
-- }; ctx = { line, targets } (findTarget's, with floorY). Returns "thrown"
-- for a new throw, "done" once it's done (ball.points what it scored,
-- ball.foul for a throw over the line, ball.lost for one gone), else nil.
function TCShowThrow.updateBall(ball, sample, ctx)
    local BALL = TCShowThrow.BALL
    if ball.state == BALL.DONE then
        return nil
    end
    local function done(points)
        ball.state = BALL.DONE
        ball.points = points
        return "done"
    end
    if ball.state == BALL.READY then
        if sample.thrownFrom ~= nil then
            ball.state = BALL.THROWN
            ball.thrownAt = sample.time
            ball.stillFor = 0
            ball.prevY = sample.y
            ball.foul = not TCShowThrow.isBehindLine(sample.thrownFrom[1], sample.thrownFrom[3], ctx.line)
            return "thrown"
        end
        if (sample.distance or 0) > TCShowThrow.BALL_LOST then
            ball.lost = true
            return done(0)
        end
        return nil
    end
    -- Thrown: into a bucket, or still, or long enough.
    local target = TCShowThrow.findTarget(ctx.targets, sample.x, sample.y, sample.z, ball.prevY)
    ball.prevY = sample.y
    if target ~= nil then
        ball.target = target.points
        return done(ball.foul and 0 or target.points)
    end
    local flight = sample.time - (ball.thrownAt or sample.time)
    if (sample.speed or 0) < TCShowThrow.STILL_SPEED then
        ball.stillFor = (ball.stillFor or 0) + (sample.dt or 0)
    else
        ball.stillFor = 0
    end
    if (sample.distance or 0) > TCShowThrow.BALL_LOST then
        ball.lost = true
        return done(0)
    end
    if (flight >= TCShowThrow.MIN_FLIGHT and ball.stillFor >= TCShowThrow.STILL_TIME) or
            flight >= TCShowThrow.BALL_SETTLE then
        return done(0)
    end
    return nil
end

-- A go's balls (pure): whether they're all done, and its score.
function TCShowThrow.isGoDone(balls)
    for _, ball in ipairs(balls) do
        if ball.state ~= TCShowThrow.BALL.DONE then
            return false
        end
    end
    return true
end

function TCShowThrow.getScore(balls)
    local score = 0
    for _, ball in ipairs(balls) do
        score = score + (ball.points or 0)
    end
    return score
end

-- How many of a go's throws were over the line.
function TCShowThrow.countFouls(balls)
    local count = 0
    for _, ball in ipairs(balls) do
        if ball.foul then
            count = count + 1
        end
    end
    return count
end

-- What a score wins on the spot (pure): PRIZE_MONEY (unscaled) or 0.
function TCShowThrow.getSpotPrize(score)
    return score >= TCShowThrow.PRIZE_SCORE and TCShowThrow.PRIZE_MONEY or 0
end

-- The farmers' and visitors' goes (pure) -----------------------------------------------------------

-- A thrower's skill, 0 to 1. random() in [0, 1).
function TCShowThrow.rollSkill(random)
    local total = 0
    for _ = 1, TCShowThrow.SKILL_ROLLS do
        total = total + random()
    end
    return total / TCShowThrow.SKILL_ROLLS
end

-- A bucket's chance for a skill.
function TCShowThrow.getHitChance(points, skill)
    local chance = TCShowThrow.HIT_CHANCE[points]
    if chance == nil then
        return 0
    end
    return chance.low + (chance.high - chance.low) * math.max(0, math.min(1, skill))
end

-- The most a go can score: every ball in the best bucket.
function TCShowThrow.getMaxScore()
    local values = TCShowThrow.getPointValues()
    return TCShowThrow.BALLS * (values[#values] or 0)
end

-- The buckets' points, lowest first.
function TCShowThrow.getPointValues()
    local values = {}
    for points in pairs(TCShowThrow.HIT_CHANCE) do
        table.insert(values, points)
    end
    table.sort(values)
    return values
end

-- A go's score for a skill (pure): each ball aimed at a bucket picked in
-- proportion to its worth (points x chance), in or out with its chance.
function TCShowThrow.rollScore(skill, random)
    local values = TCShowThrow.getPointValues()
    local worth, total = {}, 0
    for i, points in ipairs(values) do
        worth[i] = points * TCShowThrow.getHitChance(points, skill)
        total = total + worth[i]
    end
    local score = 0
    for _ = 1, TCShowThrow.BALLS do
        local pick = random() * total
        local aim = values[#values]
        for i, points in ipairs(values) do
            pick = pick - worth[i]
            if pick < 0 then
                aim = points
                break
            end
        end
        if random() < TCShowThrow.getHitChance(aim, skill) then
            score = score + aim
        end
    end
    return score
end

-- The day's goes (pure): NPC_GOES at minutes between FROM_MINUTE and
-- TO_MINUTE, in order, each { minute, farmerId (one of farmerIds, or nil),
-- visitor (a name from newName(), for one not a farmer), score }. A share
-- FARMER_SHARE of them farmers' while there are any. random() in [0, 1),
-- randomInt(a, b) as math.random's.
function TCShowThrow.rollSchedule(farmerIds, random, randomInt, newName, count)
    count = count or TCShowThrow.NPC_GOES
    local goes = {}
    for _ = 1, count do
        local go = { minute = randomInt(TCShowThrow.FROM_MINUTE, TCShowThrow.TO_MINUTE) }
        if #farmerIds > 0 and random() < TCShowThrow.FARMER_SHARE then
            go.farmerId = farmerIds[randomInt(1, #farmerIds)]
        else
            go.visitor = newName()
        end
        go.score = TCShowThrow.rollScore(TCShowThrow.rollSkill(random), random)
        table.insert(goes, go)
    end
    table.sort(goes, function(a, b)
        return a.minute < b.minute
    end)
    return goes
end

-- The leaderboard (pure) ------------------------------------------------------------------------------

-- An entry's key: one a person. A player by their unique user id, a farmer
-- by their id, a visitor by their name.
function TCShowThrow.getPlayerKey(uniqueUserId)
    return "u:" .. tostring(uniqueUserId)
end

function TCShowThrow.getFarmerKey(farmerId)
    return "f:" .. tostring(farmerId)
end

function TCShowThrow.getVisitorKey(name)
    return "v:" .. tostring(name)
end

-- A go's score onto the board (pure): entry = { key, name, farmId,
-- farmerId, who, score, minute }, its own if it beats the person's best
-- (seq: the order it came, for ties in the same minute). Returns whether
-- it's their new best.
function TCShowThrow.addScore(board, entry, seq)
    for _, existing in ipairs(board) do
        if existing.key == entry.key then
            if entry.score <= existing.score then
                return false
            end
            existing.score, existing.minute, existing.seq = entry.score, entry.minute, seq
            existing.name, existing.farmId = entry.name, entry.farmId
            return true
        end
    end
    table.insert(board, { key = entry.key, name = entry.name, farmId = entry.farmId or 0,
        farmerId = entry.farmerId or 0, who = entry.who, score = entry.score, minute = entry.minute or 0, seq = seq })
    return true
end

-- The board in placing order (a new list): the highest score first, ties to
-- whoever got there first.
function TCShowThrow.sortBoard(board)
    local sorted = {}
    for _, entry in ipairs(board) do
        table.insert(sorted, entry)
    end
    table.sort(sorted, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        if a.minute ~= b.minute then
            return a.minute < b.minute
        end
        return (a.seq or 0) < (b.seq or 0)
    end)
    return sorted
end

-- The day's leader (pure), or nil for an empty board (or nobody scored).
function TCShowThrow.getLeader(board)
    local leader = TCShowThrow.sortBoard(board)[1]
    if leader == nil or leader.score <= 0 then
        return nil
    end
    return leader
end

-- The day's minute a game time is (pure): dayTime in ms.
function TCShowThrow.getMinute(dayTime)
    return math.floor((dayTime or 0) / 60000)
end
