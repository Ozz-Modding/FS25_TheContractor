-- Strikes against staff (211). When a permanent worker messes up, the
-- Inbox asks the farm whether to give them a strike. Three live strikes and
-- they can be let go with nothing to pay.
--
-- A mess-up is only something the game recorded against the worker, never
-- the player's say-so (the user's call):
--   - a botch claim arriving (052, Claims:deliverClaim),
--   - a road accident they were at fault in (079, onReport),
--   - a tipped trailer (105, onTipped),
--   - an upheld spray drift complaint (081, onFindings),
--   - a job finished below QUALITY_THRESHOLD (080, Jobs:completeJob), each
--     hired crew member on it. Not an own-field job (203), and a job with no
--     consequences (141) never gets that far.
-- 106's spilt crop names no worker (it follows a tipped trailer, already a
-- mess-up). Agency temps (201) and office staff never get one.
--
-- Asking: one Inbox message per worker per mess-up (MESSAGE_KIND, category
-- staff), its reason a key (tc_strike_body_<reason>) with plain args, open
-- a month, with an in-game notification for the farm's players (NOTIFY.ASKED
-- on TCWorkerStrikesEvent). Give a strike: it's added (the period it was given) and their
-- morale takes STRIKE_MORALE (temperament-scaled, 118). Let it go, or not
-- answering: LET_GO_MORALE.
--
-- Strikes: worker.strikes = { { period, reason }, ... }, period a TCCalendar
-- period index like 056's hiredPeriod (a count of months, so a days-per-
-- month change never moves it: nothing to remap). One lapses EXPIRY_MONTHS
-- after it was given (onPeriodChanged, server). Saved with the worker
-- (Staff.writeWorkerXML), streamed with it (Staff.writeWorker) and changed
-- by TCWorkerStrikesEvent, so this subsystem's own save/sync methods are
-- stubs. They go with the worker.
--
-- Three strikes: with MAX_STRIKES live, Staff.getReleaseCost says
-- dismissed and costs nothing, on every machine, so the release dialog,
-- 210's chat quote and the server's charge agree; the rest of the staff
-- don't take 056's colleague-released knock for it.
--
-- Tested in tests/test_strikes.lua.

TheContractorStrikes = {}
TheContractorStrikes_mt = Class(TheContractorStrikes)

TheContractorStrikes.MAX_STRIKES = 3
TheContractorStrikes.EXPIRY_MONTHS = 12
-- A job's quality score (080, 0-100) below this is a mess-up.
TheContractorStrikes.QUALITY_THRESHOLD = 80
-- 056's morale points.
TheContractorStrikes.STRIKE_MORALE = -6
TheContractorStrikes.LET_GO_MORALE = 2

TheContractorStrikes.MESSAGE_KIND = "strike"
TheContractorStrikes.ACTION = {
    STRIKE = "strike",
    LET_GO = "letGo",
}

-- What a strike's for (its question's body: tc_strike_body_<reason>).
TheContractorStrikes.REASON = {
    BOTCH = "botch",
    ROAD_ACCIDENT = "roadAccident",
    TIPPED_TRAILER = "tippedTrailer",
    SPRAY_DRIFT = "sprayDrift",
    QUALITY = "quality",
}
TheContractorStrikes.REASON_ORDER = { "botch", "roadAccident", "tippedTrailer", "sprayDrift", "quality" }

-- What TCWorkerStrikesEvent tells the farm about.
TheContractorStrikes.NOTIFY = {
    NONE = 0,
    GIVEN = 1,
    ASKED = 2,          -- a mess-up's question is in the Inbox (strikes unchanged)
}

function TheContractorStrikes.new()
    local self = setmetatable({}, TheContractorStrikes_mt)
    return self
end

-- Every machine, at load, once the Inbox exists.
function TheContractorStrikes:register(inbox)
    inbox:registerMessageKind(TheContractorStrikes.MESSAGE_KIND, {
        onAction = function(farmId, message, actionKey)
            self:onMessageAnswered(farmId, message, actionKey)
        end,
        -- Not answering is letting it go.
        onExpire = function(farmId, message)
            self:onMessageAnswered(farmId, message, TheContractorStrikes.ACTION.LET_GO)
        end,
        category = "staff",
        chipTone = "warn",
    })
end

local function getTC()
    return g_currentMission.TheContractor
end

-- Query API (every machine) ---------------------------------------------------

function TheContractorStrikes.isReason(reason)
    for _, key in ipairs(TheContractorStrikes.REASON_ORDER) do
        if key == reason then
            return true
        end
    end
    return false
end

-- The strikes not yet lapsed at period index now (today's by default).
function TheContractorStrikes.getLiveStrikes(worker, now)
    now = now or TCCalendar.getPeriodIndex()
    local live = {}
    for _, strike in ipairs(worker.strikes or {}) do
        if now < strike.period + TheContractorStrikes.EXPIRY_MONTHS then
            table.insert(live, strike)
        end
    end
    return live
end

function TheContractorStrikes.getCount(worker, now)
    return #TheContractorStrikes.getLiveStrikes(worker, now)
end

-- Whether letting them go costs nothing: MAX_STRIKES live.
function TheContractorStrikes.isDismissable(worker, now)
    return TheContractorStrikes.getCount(worker, now) >= TheContractorStrikes.MAX_STRIKES
end

-- The period index the oldest live strike lapses at, or nil.
function TheContractorStrikes.getNextLapse(worker, now)
    local first = nil
    for _, strike in ipairs(TheContractorStrikes.getLiveStrikes(worker, now)) do
        local lapse = strike.period + TheContractorStrikes.EXPIRY_MONTHS
        if first == nil or lapse < first then
            first = lapse
        end
    end
    return first
end

-- Whether a worker can be given strikes: on a farm's roster, not an agency
-- temp (201). Office staff aren't workers, so never get here.
function TheContractorStrikes.canHaveStrikes(worker)
    return worker ~= nil and worker.farmId ~= nil and not TheContractorStaff.isTemp(worker)
end

-- The Staff tab's chip: text and tone, or nil for none.
function TheContractorStrikes.getChip(worker)
    local count = TheContractorStrikes.getCount(worker)
    if count == 0 then
        return nil, nil
    end
    return string.format(g_i18n:getText("tc_strike_chip"), count, TheContractorStrikes.MAX_STRIKES),
        count >= TheContractorStrikes.MAX_STRIKES and "bad" or "warn"
end

-- Mess-ups (server) ---------------------------------------------------------------

-- A worker messed up: asks the farm whether to give them a strike. args:
-- the body's args after the worker's name (plain values). Returns the
-- message's id, or nil if they can't have one.
function TheContractorStrikes:onMessUp(farmId, workerId, reason, args)
    if not g_currentMission:getIsServer() or not TheContractorStrikes.isReason(reason) then
        return nil
    end
    local tc = getTC()
    local worker = tc.Staff:getWorker(farmId, workerId)
    if not TheContractorStrikes.canHaveStrikes(worker) then
        return nil
    end
    local bodyArgs = { worker.name }
    for _, arg in ipairs(args or {}) do
        table.insert(bodyArgs, arg)
    end
    table.insert(bodyArgs, TheContractorStrikes.getCount(worker))
    table.insert(bodyArgs, TheContractorStrikes.MAX_STRIKES)
    local id = tc.Inbox:postMessage(farmId, TheContractorStrikes.MESSAGE_KIND, "tc_strike_title",
        "tc_strike_body_" .. reason, bodyArgs,
        {
            { key = TheContractorStrikes.ACTION.STRIKE, textKey = "tc_strike_giveButton" },
            { key = TheContractorStrikes.ACTION.LET_GO, textKey = "tc_strike_letGoButton" },
        },
        { workerId = worker.id, reason = reason, period = TCCalendar.getPeriodIndex() },
        g_currentMission.environment.daysPerPeriod)
    TCLog.info("TheContractor: farm %d worker %d (%s) messed up (%s): asked about a strike", farmId, worker.id,
        worker.name, reason)
    -- The farm's players are told it's there.
    self:sendStrikesChanged(worker, TheContractorStrikes.NOTIFY.ASKED)
    return id
end

-- 080: a finished job's quality, from Jobs:completeJob with the crew still
-- on it (not an own-field job's).
function TheContractorStrikes:onJobCompleted(job)
    if job.qualityScore == nil or job.qualityScore >= TheContractorStrikes.QUALITY_THRESHOLD or job:isOwnField() then
        return
    end
    for _, member in ipairs(TCJobConsequences.getCrew(job)) do
        self:onMessUp(job.farmId, member.workerId, TheContractorStrikes.REASON.QUALITY,
            { "$l10n_tc_jobType_" .. job:getTypeLabel(), job:getLocationText(), job.qualityScore })
    end
end

-- Answers (server) ----------------------------------------------------------------

function TheContractorStrikes:onMessageAnswered(farmId, message, actionKey)
    local tc = getTC()
    local worker = tc.Staff:getWorker(farmId, message.payload.workerId)
    if worker == nil then
        return
    end
    if actionKey == TheContractorStrikes.ACTION.STRIKE then
        self:giveStrike(worker, message.payload.reason)
    else
        TCLog.info("TheContractor: farm %d let worker %d (%s) off a strike (%s)", farmId, worker.id, worker.name,
            tostring(message.payload.reason))
        tc.Morale:adjust(farmId, { worker }, TheContractorStrikes.LET_GO_MORALE)
    end
end

-- Adds a strike given now, knocks their morale and tells the farm.
function TheContractorStrikes:giveStrike(worker, reason)
    if not TheContractorStrikes.canHaveStrikes(worker) then
        return false
    end
    local strikes = TheContractorStrikes.getLiveStrikes(worker)
    table.insert(strikes, { period = TCCalendar.getPeriodIndex(), reason = reason })
    worker.strikes = strikes
    TCLog.info("TheContractor: farm %d worker %d (%s) given a strike (%s), %d live", worker.farmId, worker.id,
        worker.name, tostring(reason), #strikes)
    self:sendStrikesChanged(worker, TheContractorStrikes.NOTIFY.GIVEN)
    getTC().Morale:adjust(worker.farmId, { worker }, TheContractorStrikes.STRIKE_MORALE)
    return true
end

-- The console's: every strike gone.
function TheContractorStrikes:clearStrikes(worker)
    worker.strikes = {}
    self:sendStrikesChanged(worker, TheContractorStrikes.NOTIFY.NONE)
end

-- Once they're gone from the roster (Staff:onWorkerGone).
function TheContractorStrikes:removeMessagesFor(farmId, workerId)
    local inbox = getTC().Inbox
    for _, message in ipairs(inbox:getMessages(farmId)) do
        if message.kind == TheContractorStrikes.MESSAGE_KIND and message.payload.workerId == workerId then
            inbox:removeMessage(message.id)
        end
    end
end

-- Month tick (server, from Staff:onPeriodChanged): lapsed strikes go.
function TheContractorStrikes:onPeriodChanged()
    if not g_currentMission:getIsServer() then
        return
    end
    local now = TCCalendar.getPeriodIndex()
    for _, farmWorkers in pairs(getTC().Staff.workersByFarm) do
        for _, worker in pairs(farmWorkers) do
            local strikes = worker.strikes or {}
            local live = TheContractorStrikes.getLiveStrikes(worker, now)
            if #live ~= #strikes then
                worker.strikes = live
                TCLog.info("TheContractor: farm %d worker %d (%s): %d strike(s) lapsed, %d live", worker.farmId,
                    worker.id, worker.name, #strikes - #live, #live)
                self:sendStrikesChanged(worker, TheContractorStrikes.NOTIFY.NONE)
            end
        end
    end
end

-- Sync ------------------------------------------------------------------------------

-- Broadcasts a worker's strikes, after showing the host's own notification
-- (the broadcast doesn't loop back to it).
function TheContractorStrikes:sendStrikesChanged(worker, notify)
    TCWorkerStrikesEvent.showNotification(worker, notify)
    if g_server ~= nil then
        g_server:broadcastEvent(TCWorkerStrikesEvent.new(worker, notify))
    end
end

-- A worker's strikes on a stream (Staff.writeWorker, TCWorkerStrikesEvent).
function TheContractorStrikes.writeState(streamId, worker)
    local strikes = worker.strikes or {}
    streamWriteUInt8(streamId, #strikes)
    for _, strike in ipairs(strikes) do
        streamWriteInt32(streamId, strike.period)
        streamWriteString(streamId, strike.reason or "")
    end
end

function TheContractorStrikes.readState(streamId)
    local strikes = {}
    for _ = 1, streamReadUInt8(streamId) do
        local period = streamReadInt32(streamId)
        local reason = streamReadString(streamId)
        table.insert(strikes, { period = period, reason = reason })
    end
    return strikes
end

-- Worker XML (Staff.writeWorkerXML/readWorkerXML).
function TheContractorStrikes.writeXML(xmlFile, key, worker)
    for i, strike in ipairs(worker.strikes or {}) do
        local strikeKey = string.format("%s.strike(%d)", key, i - 1)
        setXMLInt(xmlFile, strikeKey .. "#period", strike.period)
        setXMLString(xmlFile, strikeKey .. "#reason", strike.reason or "")
    end
end

function TheContractorStrikes.readXML(xmlFile, key, worker)
    local strikes = {}
    local i = 0
    while true do
        local strikeKey = string.format("%s.strike(%d)", key, i)
        if not hasXMLProperty(xmlFile, strikeKey) then
            break
        end
        local period = getXMLInt(xmlFile, strikeKey .. "#period")
        if period ~= nil then
            table.insert(strikes, { period = period, reason = getXMLString(xmlFile, strikeKey .. "#reason") or "" })
        end
        i = i + 1
    end
    worker.strikes = strikes
end

-- Persistence (nothing of its own - see the header) ---------------------------------

function TheContractorStrikes:loadFromXMLFile(xmlFile)
end

function TheContractorStrikes:saveToXmlFile(xmlFile)
end

function TheContractorStrikes:writeInitialClientState(streamId, connection)
end

function TheContractorStrikes:readInitialClientState(streamId, connection)
end

-- Console commands (tcWorker, tcDebug - see TCConsole) ------------------------------------

local function describe(worker)
    local live = TheContractorStrikes.getLiveStrikes(worker)
    if #live == 0 then
        return string.format("%s has no strikes", worker.name)
    end
    local lines = { string.format("%s: %d of %d strike(s)", worker.name, #live, TheContractorStrikes.MAX_STRIKES) }
    for _, strike in ipairs(live) do
        table.insert(lines, string.format("  %s, given %s, lapses %s", strike.reason,
            TCCalendar.formatPeriodIndex(strike.period),
            TCCalendar.formatPeriodIndex(strike.period + TheContractorStrikes.EXPIRY_MONTHS)))
    end
    return table.concat(lines, "\n")
end

function TheContractorStrikes.registerConsoleCommands()
    local reasons = table.concat(TheContractorStrikes.REASON_ORDER, "|")

    TCConsole.register("worker", "strikes", {
        args = "<worker>",
        description = "List a worker's strikes and when each lapses",
        serverOnly = false,
        run = function(farmId, args)
            local worker, problem = TCConsole.findWorker(farmId, args[1])
            if worker == nil then
                return problem or false
            end
            return describe(worker)
        end,
    })

    TCConsole.register("debug", "strike", {
        args = string.format("<worker> [%s]", reasons),
        description = "Post a mess-up's strike question for a worker to the Inbox now (default quality)",
        run = function(farmId, args)
            local worker, problem = TCConsole.findWorker(farmId, args[1])
            if worker == nil then
                return problem or false
            end
            local reason = args[2] or TheContractorStrikes.REASON.QUALITY
            if not TheContractorStrikes.isReason(reason) then
                return string.format("Unknown reason '%s': %s", reason, reasons)
            end
            if not TheContractorStrikes.canHaveStrikes(worker) then
                return string.format("%s is an agency temp: no strikes", worker.name)
            end
            local sample = {
                botch = { "$l10n_tc_jobType_plow", 1 },
                roadAccident = { 1 },
                tippedTrailer = { 1 },
                sprayDrift = { 1 },
                quality = { "$l10n_tc_jobType_plow", "1", 70 },
            }
            g_currentMission.TheContractor.Strikes:onMessUp(farmId, worker.id, reason, sample[reason])
            return string.format("Asked about a strike for %s (%s): see the Inbox", worker.name, reason)
        end,
    })

    TCConsole.register("debug", "clearStrikes", {
        args = "<worker>",
        description = "Take every strike off a worker",
        run = function(farmId, args)
            local worker, problem = TCConsole.findWorker(farmId, args[1])
            if worker == nil then
                return problem or false
            end
            g_currentMission.TheContractor.Strikes:clearStrikes(worker)
            return string.format("%s has no strikes now", worker.name)
        end,
    })
end
