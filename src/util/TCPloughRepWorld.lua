-- The ploughing match secretary (189), on each machine with a client: the
-- talk at their table by the plots. TCShowStandsWorld puts the secretary
-- there (a stall of role TCShowScene.PLOUGH_DESK_ROLE, behind the table
-- TCShowScene.layOutPloughDesk sets out) and hands a player who walks up to
-- them here. All of it's one conversation (TCConversation, vanilla's NPC
-- chat), everything it shows from the synced match, entries and roster:
--
--   The opening (getOpening): a farm without a company, a match that's
--     over or full, or a farm already on a plot (its own, or its worker's)
--     is told so, and that's all.
--   Otherwise: plough a plot yourself, enter one of your workers (until
--     TCShowWorker.LATE_ENTRY_HOUR, with any worker who can go: the ones
--     ShowWorker:getLateEntryProblem passes), or just looking.
--   Ploughing yourself: the free plots by number (getFreePlots), then
--     REQUEST.TAKE_PLOT, as the start peg's take.
--   A worker: those who can go, then REQUEST.ENTER_WORKER: the server gives
--     them the first free plot.
--   Then it's the server's (TheContractorShowStands:handleRequest, through
--     TCShowTalkEvent from a client), and the answer's said back.

TCPloughRepWorld = {}

local REQUEST = TCShowStands.REQUEST
local ANSWER = TCShowStands.ANSWER

local function getTC()
    return g_currentMission ~= nil and g_currentMission.TheContractor or nil
end

local function getText(key)
    return g_i18n:getText(key)
end

-- A random variant of a line (text only, so any machine picks its own).
local function line(name)
    local count = TCShowStands.LINES[name] or 1
    return getText(TCShowStands.getLineKey(name, math.random(1, count)))
end

local function sayLine(name, args)
    local text = line(name)
    if args ~= nil and #args > 0 then
        text = string.format(text, unpack(args))
    end
    TCConversation.say(text, {}, function()
        TCConversation.finish()
    end)
end

local function hasCompany(farmId)
    local tc = getTC()
    return tc ~= nil and tc.Company ~= nil and tc.Company:hasCompany(farmId)
end

-- What the secretary says first to a farm when there's nothing to offer it
-- (every machine, from the synced match): { line, args }, or nil to offer
-- a plot (or a worker's entry).
function TCPloughRepWorld.getOpening(farmId)
    local tc = getTC()
    local match = tc ~= nil and tc.PloughingMatch or nil
    if not hasCompany(farmId) then
        return { line = "ploughNoCompany", args = {} }
    end
    if match == nil or not match.setOut or match.over then
        return { line = "ploughOver", args = {} }
    end
    local plot = match:getFarmPlot(farmId)
    if plot ~= nil then
        if (plot.workerId or 0) > 0 then
            local name = tc.ShowWorker ~= nil and tc.ShowWorker:getWorkerName(farmId, plot.workerId) or ""
            return { line = "ploughHasWorker", args = { name or "", plot.number } }
        end
        if plot.state == TCPloughMatch.STATE.FINISHED then
            return { line = "ploughDone", args = { plot.number } }
        end
        return { line = match.started and "ploughHasPlotNow" or "ploughHasPlot", args = { plot.number } }
    end
    if match:getFreePlot() == nil then
        return { line = "ploughFull", args = {} }
    end
    return nil
end

-- The free plots' numbers, in order (every machine).
function TCPloughRepWorld.getFreePlots()
    local match = getTC().PloughingMatch
    local numbers = {}
    for _, plot in ipairs(match ~= nil and match.plots or {}) do
        if plot.state == TCPloughMatch.STATE.OPEN then
            table.insert(numbers, plot.number)
        end
    end
    return numbers
end

-- The farm's workers who could be entered now, by name (every machine).
function TCPloughRepWorld.getWorkers(farmId)
    local tc = getTC()
    local workers = {}
    if tc.Staff == nil or tc.ShowWorker == nil then
        return workers
    end
    for _, worker in ipairs(tc.Staff:getRoster(farmId)) do
        if tc.ShowWorker:getLateEntryProblem(farmId, worker.id) == nil then
            table.insert(workers, worker)
        end
    end
    table.sort(workers, function(a, b)
        return a.name < b.name
    end)
    return workers
end

-- Whether a worker could still be entered today (the hour and the farm;
-- not any one worker): the secretary offers it.
function TCPloughRepWorld.isWorkerEntryOpen(farmId)
    local tc = getTC()
    if tc.ShowWorker == nil then
        return false
    end
    -- Asked for nobody: only the worker's own problems may remain.
    local problem = tc.ShowWorker:getLateEntryProblem(farmId, nil)
    return problem == TCShowWorker.PROBLEM.noWorker
end

-- Asking the server --------------------------------------------------------------------------------

-- Asks and, until the answer, a line of the secretary checking their sheet
-- (none on the server: the answer's there at once). onAnswer(answer, value)
-- in the same conversation; a late answer to one that's over is dropped
-- (the match catches up by itself).
local function askAndWait(request, id, onAnswer)
    local session = TCConversation.getSession()
    if not g_currentMission:getIsServer() then
        sayLine("ploughChecking")
    end
    TCShowStandsWorld.request(request, id, function(answer, value)
        if TCConversation.getSession() ~= session then
            return
        end
        onAnswer(answer, value)
    end)
end

-- The line for an answer to either request, said and the talk finished.
function TCPloughRepWorld.getAnswerLine(request, answer, value, workerName)
    if answer == ANSWER.PLOT_TAKEN then
        local match = getTC().PloughingMatch
        if match ~= nil and match.started then
            return { line = "ploughTakenNow", args = { value } }
        end
        return { line = "ploughTaken", args = { value, TCPloughMatch.START_HOUR } }
    elseif answer == ANSWER.WORKER_ENTERED then
        return { line = "ploughWorkerEntered", args = { workerName or "", value } }
    elseif answer == ANSWER.WORKER_REFUSED then
        local problem = TCShowWorker.getProblemByIndex(value)
        return { line = "ploughRefused", args = { problem ~= nil and getText(problem) or "" } }
    end
    return { line = TCShowStands.getAnswerLine(answer, request) or "closed", args = {} }
end

local function answerWith(request, workerName)
    return function(answer, value)
        local said = TCPloughRepWorld.getAnswerLine(request, answer, value, workerName)
        sayLine(said.line, said.args)
    end
end

-- Conversations ------------------------------------------------------------------------------------

function TCPloughRepWorld.pickPlot()
    local numbers = TCPloughRepWorld.getFreePlots()
    if #numbers == 0 then
        sayLine("ploughFull")
        return
    end
    local options = {}
    for i, number in ipairs(numbers) do
        options[i] = string.format(getText("tc_ploughRep_optionPlot"), number)
    end
    table.insert(options, getText("tc_ploughRep_optionNeverMind"))
    TCConversation.say(line("ploughPickPlot"), options, function(index)
        local number = numbers[index or 0]
        if number ~= nil then
            askAndWait(REQUEST.TAKE_PLOT, number, answerWith(REQUEST.TAKE_PLOT))
        elseif index ~= nil and index > 0 then
            sayLine("ploughLater")
        else
            TCConversation.finish()
        end
    end)
end

function TCPloughRepWorld.pickWorker()
    local farmId = g_currentMission:getFarmId()
    local workers = TCPloughRepWorld.getWorkers(farmId)
    if #workers == 0 then
        sayLine("ploughNoWorkers", { TCShowWorker.MIN_TILLAGE })
        return
    end
    local tier = TheContractorShowWorker.getKitTier()
    local options = {}
    for i, worker in ipairs(workers) do
        options[i] = string.format(getText("tc_ploughRep_optionWorker"), worker.name, worker:getSkill("tillage"),
            tostring(worker:getTierCapability(tier) or "-"))
    end
    table.insert(options, getText("tc_ploughRep_optionNeverMind"))
    TCConversation.say(line("ploughPickWorker"), options, function(index)
        local worker = workers[index or 0]
        if worker ~= nil then
            askAndWait(REQUEST.ENTER_WORKER, worker.id, answerWith(REQUEST.ENTER_WORKER, worker.name))
        elseif index ~= nil and index > 0 then
            sayLine("ploughLater")
        else
            TCConversation.finish()
        end
    end)
end

-- Talking to the secretary (TCShowStandsWorld.talkTo, the conversation
-- started).
function TCPloughRepWorld.visit()
    local farmId = g_currentMission:getFarmId()
    local opening = TCPloughRepWorld.getOpening(farmId)
    if opening ~= nil then
        sayLine(opening.line, opening.args)
        return
    end
    local actions = { "plot" }
    local options = { getText("tc_ploughRep_optionPlough") }
    if TCPloughRepWorld.isWorkerEntryOpen(farmId) then
        table.insert(actions, "worker")
        table.insert(options, getText("tc_ploughRep_optionEnterWorker"))
    end
    table.insert(actions, "later")
    table.insert(options, getText("tc_ploughRep_optionJustLooking"))
    TCConversation.say(line("ploughGreet"), options, function(index)
        local action = actions[index or 0]
        if action == "plot" then
            TCPloughRepWorld.pickPlot()
        elseif action == "worker" then
            TCPloughRepWorld.pickWorker()
        elseif action == "later" then
            sayLine("ploughLater")
        else
            TCConversation.finish()
        end
    end)
end
