-- Talking in the yard (130), on each machine with a client: the R prompt
-- (one activatable) and the conversations (171's TCConversation: vanilla's
-- NPC box and camera). The rules are TCYardTalk's; what has to be decided
-- goes to the server (TheContractorYardTalk:handleRequest, through
-- TCYardTalkEvent from a client) and the answer is said back in the same
-- conversation.
--
--   Who: the local farm's own staff on its standing spots and seats
--     (TCIdleStaff.figures, shown), and farmers in their yards or by their
--     machines (TCYardFarmers.figures, shown), the nearest within
--     TCYardTalk.TALK_DISTANCE. 172's staff ringside at the show are
--     TCShowStandsWorld's figures, its prompt sending them here (talkToStaff).
--   Staff: a greeting for their mood (TCYardTalk.getStaffGreeting), maybe
--     small talk, "Keep up the good work" (a thanks) or "See you later",
--     and for a permanent worker in the yard "We need to talk..." (210):
--     they say what they're owed, and Yes lets them go (RELEASE). The
--     chat's noted on the server (STAFF: the day's morale lift).
--   Farmers: curt if fallen out. Otherwise a greeting for how they feel
--     about the farm, maybe small talk, and the first of: their machine
--     (a favour on offer: Yes takes it on; a breakdown on offer: price it in
--     the Inbox; one taken on: thanks), an offer of theirs (Yes takes it
--     on), or nothing; then "Any work going?" or "Goodbye". The chat's noted
--     on the server (FARMER: the day's opinion lift).
--     One with an invoice overdue to the farm can be asked about it (270,
--     INVOICE), the one thing a fallen-out farmer can still be asked.
--
-- Lines are text only, picked on this machine as it likes (math.random).

TCYardTalkWorld = {}

local REQUEST = TCYardTalk.REQUEST
local ANSWER = TCYardTalk.ANSWER

-- Requests sent to the server, waiting for an answer: token -> onAnswer.
TCYardTalkWorld.pending = {}
TCYardTalkWorld.nextToken = 1

local function getTC()
    return g_currentMission ~= nil and g_currentMission.TheContractor or nil
end

local function getText(key)
    return g_i18n:getText(key)
end

-- A random variant of a line.
local function line(name)
    local count = TCYardTalk.LINES[name] or 1
    return getText(TCYardTalk.getLineKey(name, math.random(1, count)))
end

local function hasCompany(farmId)
    local tc = getTC()
    return tc.Company ~= nil and tc.Company:hasCompany(farmId)
end

-- Who's there to talk to ---------------------------------------------------------------------------

local function isShown(figure)
    return figure ~= nil and figure.isReady and figure.isVisible and figure.graphics ~= nil
end

-- The nearest person a local player at (x, z) can talk to, and how far:
-- { kind ("staff"/"farmer"), personId, person, figure } or nil.
function TCYardTalkWorld.findNearest(x, z)
    local tc = getTC()
    if tc == nil then
        return nil, math.huge
    end
    local farmId = g_currentMission:getFarmId()
    local best, bestDistance = nil, TCYardTalk.TALK_DISTANCE
    local function consider(kind, id, figure)
        local spot = figure.spot
        local distance = MathUtil.vector2Length(x - spot.x, z - spot.z)
        if distance <= bestDistance then
            best, bestDistance = { kind = kind, personId = id, person = figure.person, figure = figure }, distance
        end
    end
    for id, figure in pairs(TCIdleStaff.figures) do
        local placeable = figure.spot.placeable
        if isShown(figure) and placeable ~= nil and not placeable.isDeleted and placeable:getOwnerFarmId() == farmId and
                TCIdleStaff.isFarmStaff(tc, farmId, id) then
            consider("staff", id, figure)
        end
    end
    for id, figure in pairs(TCYardFarmers.figures) do
        if isShown(figure) then
            consider("farmer", id, figure)
        end
    end
    return best, bestDistance
end

-- Asking the server ------------------------------------------------------------------------------------

-- Sends a request for the local player's farm; onAnswer(answer, value) when
-- the answer comes (straight away on the server).
function TCYardTalkWorld.request(request, personId, jobId, onAnswer)
    local tc = getTC()
    local farmId = g_currentMission:getFarmId()
    if g_currentMission:getIsServer() then
        local playerName = TheContractorAllocation ~= nil and TheContractorAllocation.getConnectionPlayerName(nil) or nil
        local answer, value = tc.YardTalk:handleRequest(farmId, request, personId,
            { jobId = jobId, playerName = playerName })
        if onAnswer ~= nil then
            onAnswer(answer, value)
        end
        return
    end
    local token = TCYardTalkWorld.nextToken
    TCYardTalkWorld.nextToken = token + 1
    TCYardTalkWorld.pending[token] = onAnswer
    g_client:getServerConnection():sendEvent(TCYardTalkEvent.newRequest(farmId, request, personId, jobId, token))
end

-- A client (TCYardTalkEvent): the server's answer to a request.
function TCYardTalkWorld.onAnswer(request, token, answer, value)
    local onAnswer = TCYardTalkWorld.pending[token]
    TCYardTalkWorld.pending[token] = nil
    if onAnswer ~= nil then
        onAnswer(answer, value)
    end
end

-- Conversations ----------------------------------------------------------------------------------------

local function sayAndFinish(text)
    TCConversation.say(text, {}, function()
        TCConversation.finish()
    end)
end

-- Some small talk after a greeting, or "" (TCYardTalk.SMALL_TALK_CHANCE).
function TCYardTalkWorld.getSmallTalk()
    if math.random() >= TCYardTalk.SMALL_TALK_CHANCE then
        return ""
    end
    local tc = getTC()
    local kind = tc.PublicEvents ~= nil and tc.PublicEvents:getActive() or nil
    local lines = TCYardTalk.getSmallTalk({
        isWet = TCShelter.isWet,
        season = TCCalendar.getSeasonAtDay(g_currentMission.environment.currentMonotonicDay or 0),
        eventKey = kind ~= nil and kind.TC_KEY or nil,
    })
    if #lines == 0 then
        return ""
    end
    return " " .. line(lines[math.random(1, #lines)])
end

-- The answer's line, in the conversation it was asked in (a late answer to
-- one that's over is dropped: an offer still comes by Inbox).
local function answerIn(session, onAnswered)
    return function(answer, value)
        if TCConversation.getSession() ~= session then
            return
        end
        if onAnswered ~= nil then
            onAnswered(answer, value)
        end
        local name = TCYardTalk.getAnswerLine(answer)
        if name == nil then
            TCConversation.finish()
            return
        end
        sayAndFinish(line(name))
    end
end

-- Asks and, until the answer, a line of the farmer's thinking it over
-- (waitLine, "thinking" by default; none on the server: the answer's there
-- at once).
local function askAndWait(request, personId, jobId, onAnswered, waitLine)
    local session = TCConversation.getSession()
    if not g_currentMission:getIsServer() then
        sayAndFinish(line(waitLine or "thinking"))
    end
    TCYardTalkWorld.request(request, personId, jobId, answerIn(session, onAnswered))
end

-- Staff --------------------------------------------------------------------------------------------------

-- A member of the local farm's staff, in a conversation already started.
-- options: { atShow } (172's ringside).
function TCYardTalkWorld.talkToStaff(personId, options)
    local tc = getTC()
    local farmId = g_currentMission:getFarmId()
    local farmWorkers = tc.Staff.workersByFarm[farmId]
    local worker = farmWorkers ~= nil and farmWorkers[personId] or nil
    local member = worker == nil and tc.Office ~= nil and tc.Office:getMemberById(farmId, personId) or nil
    if worker == nil and member == nil then
        TCConversation.finish()
        return
    end
    TCYardTalkWorld.request(REQUEST.STAFF, personId, nil, nil)
    local who = {
        isOffice = member ~= nil,
        isTemp = worker ~= nil and TheContractorStaff.isTemp(worker),
        isLate = not TheContractorWorkingHours.isWorkingTime(TheContractorWorkingHours.getNow()),
        atShow = options ~= nil and options.atShow == true,
    }
    local band = worker ~= nil and TheContractorMorale.getBand(worker.morale) or nil
    -- At the show, the show's the talk.
    local text = line(TCYardTalk.getStaffGreeting(who, band)) .. (who.atShow and "" or TCYardTalkWorld.getSmallTalk())
    local options = { getText("tc_yardTalk_optionKeepItUp"), getText("tc_yardTalk_optionSeeYou") }
    local canLetGo = worker ~= nil and TCYardTalk.canLetGo(who)
    if canLetGo then
        table.insert(options, getText("tc_yardTalk_optionLetGo"))
    end
    TCConversation.say(text, options, function(index)
        if index == 1 then
            sayAndFinish(line("staffThanks"))
        elseif index == 3 and canLetGo then
            TCYardTalkWorld.offerLetGo(worker)
        else
            TCConversation.finish()
        end
    end)
end

-- 210: what the worker's owed, as the Staff tab's release dialog works it
-- out (TheContractorStaff.getReleaseCost), as the line's args.
function TCYardTalkWorld.getLetGoText(worker)
    local cost = TheContractorStaff.getReleaseCost(worker)
    local name = TCYardTalk.getLetGoLine(worker:isLeaving(), cost)
    local function money(amount)
        return g_i18n:formatMoney(amount, 0, true, true)
    end
    local args = {}
    if name == "letGoNotice" then
        args = { TheContractorStaff.formatService(cost.years), money(cost.total),
            TheContractorStaff.formatNotice(cost.noticeWeeks) }
    elseif name == "letGoRedundancy" then
        -- Always two years or more, so always plural.
        args = { tostring(cost.years), money(cost.total), TheContractorStaff.formatWeeks(cost.noticeWeeks),
            money(cost.redundancyPay) }
    elseif name == "letGoLeaving" then
        args = { money(cost.total), TheContractorStaff.formatNotice(cost.noticeWeeks) }
    end
    return string.format(line(name), unpack(args))
end

-- 210: "We need to talk...": they say what they're owed; Yes lets them go
-- on the server (it works the cost out again), "Forget it" ends it.
function TCYardTalkWorld.offerLetGo(worker)
    local workerId = worker.id
    TCConversation.say(TCYardTalkWorld.getLetGoText(worker),
        { getText("tc_yardTalk_optionLetGoYes"), getText("tc_yardTalk_optionLetGoNo") }, function(index)
            if index == 1 then
                askAndWait(REQUEST.RELEASE, workerId, nil, nil, "letGoWait")
            elseif index == 2 then
                sayAndFinish(line("letGoKept"))
            else
                TCConversation.finish()
            end
        end)
end

-- Farmers ------------------------------------------------------------------------------------------------

-- A machine's name, for the lines about it.
local function getMachineName(vehicle)
    if vehicle ~= nil and vehicle.getFullName ~= nil then
        return vehicle:getFullName()
    elseif vehicle ~= nil and vehicle.getName ~= nil then
        return vehicle:getName()
    end
    return ""
end

-- The farmer's open offer to the local farm that can be taken on in a
-- conversation (the lowest id's), or nil. Machine jobs are asked about by
-- their machine instead (getMachineTopic).
function TCYardTalkWorld.getOffer(farmId, personId, jobs)
    local found = nil
    for _, job in pairs(jobs.jobsByFarm[farmId] or {}) do
        if job.customerId == personId and job.refuel == nil and
                TheContractorYardTalk.canAcceptInConversation(job) and (found == nil or job.id < found.id) then
            found = job
        end
    end
    return found
end

-- What the farmer says about their machine to the local farm (114's
-- getMachineJob: the one they're waiting by), or nil: { line, args,
-- jobId (set: Yes takes it on) }.
function TCYardTalkWorld.getMachineTopic(person, farmId, jobs)
    local job, vehicle = TCYardFarmers.getMachineJob(person, jobs)
    if job == nil or job.farmId ~= farmId then
        return nil
    end
    local name = getMachineName(vehicle)
    if job.refuel ~= nil then
        return { line = "refuelThanks", args = { name } }
    end
    if not TheContractorYardTalk.isOpenOffer(job) then
        return { line = "machineThanks", args = { name } }
    end
    if TheContractorRepairContracts.isFavourJob(job) then
        return { line = "machineFavour", args = { name }, jobId = job.id }
    end
    return { line = "machineBreakdown", args = { name } }
end

-- 270: whether the farmer has an invoice overdue to the local farm.
local function owesInvoice(personId, farmId)
    local finances = getTC().Finances
    return finances ~= nil and #finances:getOverdueInvoicesOf(farmId, personId) > 0
end

-- What's offered after the farmer's said their piece: "Any work going?"
-- (with a company, unless they've fallen out), their overdue invoice (270)
-- and "Goodbye".
local function farmerMenu(text, personId, farmId, hasFallenOut)
    local options, requests = {}, {}
    if hasCompany(farmId) and not hasFallenOut then
        table.insert(options, getText("tc_yardTalk_optionAsk"))
        table.insert(requests, REQUEST.ASK)
    end
    if owesInvoice(personId, farmId) then
        table.insert(options, getText("tc_yardTalk_optionInvoice"))
        table.insert(requests, REQUEST.INVOICE)
    end
    if #options == 0 then
        sayAndFinish(text)
        return
    end
    table.insert(options, getText("tc_yardTalk_optionBye"))
    TCConversation.say(text, options, function(index)
        local request = index ~= nil and requests[index] or nil
        if request ~= nil then
            askAndWait(request, personId, nil)
        else
            TCConversation.finish()
        end
    end)
end

-- Yes to a favour or offer: taken on through the server; a refusal also
-- puts up why, as the Inbox's Accept would.
local function acceptAndWait(personId, jobId, farmId)
    askAndWait(REQUEST.ACCEPT, personId, jobId, function(answer)
        if answer ~= ANSWER.CANT_ACCEPT then
            return
        end
        local job = getTC().Jobs:getJob(farmId, jobId)
        local problem = TheContractorJobs.getAcceptProblem(job)
        if problem ~= nil then
            g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_CRITICAL, problem)
        end
    end)
end

-- A farmer, in a conversation already started.
function TCYardTalkWorld.talkToFarmer(personId)
    local tc = getTC()
    local farmId = g_currentMission:getFarmId()
    local person = tc.Farmers ~= nil and tc.Farmers:getPerson(personId) or nil
    if person == nil then
        TCConversation.finish()
        return
    end
    local relationships = tc.Relationships
    if relationships ~= nil and relationships:refuses(farmId, personId) then
        farmerMenu(line("farmerCurt"), personId, farmId, true)
        return
    end
    TCYardTalkWorld.request(REQUEST.FARMER, personId, nil, nil)
    local score = relationships ~= nil and relationships:getScore(farmId, personId) or 0
    local greeting = line(TCYardTalk.getFarmerGreeting(score))
    local topic = TCYardTalkWorld.getMachineTopic(person, farmId, tc.Jobs)
    if topic == nil then
        local job = TCYardTalkWorld.getOffer(farmId, personId, tc.Jobs)
        if job ~= nil then
            topic = { line = "offerAsk", args = { job:getTypeText(), job:getLocationText() }, jobId = job.id }
        end
    end
    if topic == nil then
        farmerMenu(greeting .. TCYardTalkWorld.getSmallTalk(), personId, farmId)
        return
    end
    local text = greeting .. " " .. string.format(line(topic.line), unpack(topic.args))
    if topic.jobId == nil then
        farmerMenu(text, personId, farmId)
        return
    end
    TCConversation.say(text, { getText("tc_yardTalk_optionYes"), getText("tc_yardTalk_optionNotYet") },
        function(index)
            if index == 1 then
                acceptAndWait(personId, topic.jobId, farmId)
            elseif index == 2 then
                farmerMenu(line("notYet"), personId, farmId)
            else
                TCConversation.finish()
            end
        end)
end

-- Starts a conversation with someone found by findNearest.
function TCYardTalkWorld.talkTo(target)
    local figure = target.figure
    local started = TCConversation.start({
        name = target.kind == "staff" and TheContractorStaff.getListName(target.person) or target.person.name,
        getGraphics = function()
            return figure.graphics
        end,
        getPosition = function()
            return figure.spot.x, figure.spot.y, figure.spot.z
        end,
    })
    if not started then
        return
    end
    if target.kind == "staff" then
        TCYardTalkWorld.talkToStaff(target.personId)
    else
        TCYardTalkWorld.talkToFarmer(target.personId)
    end
end

-- The prompt -------------------------------------------------------------------------------------------

TCYardTalkActivatable = {}
local TCYardTalkActivatable_mt = Class(TCYardTalkActivatable)

function TCYardTalkActivatable.new()
    local self = setmetatable({}, TCYardTalkActivatable_mt)
    self.activateText = ""
    self.target = nil
    self.distance = math.huge
    return self
end

function TCYardTalkActivatable:getIsActivatable()
    self.target, self.distance = nil, math.huge
    local player = g_localPlayer
    if player == nil or player.getCurrentVehicle == nil or player:getCurrentVehicle() ~= nil or
            TCConversation.isActive() or not TCConversation.isAvailable() then
        return false
    end
    local x, _, z = player:getPosition()
    local target, distance = TCYardTalkWorld.findNearest(x, z)
    if target == nil then
        return false
    end
    if self.shownPerson ~= target.person then
        self.shownPerson = target.person
        local name = target.kind == "staff" and TheContractorStaff.getListName(target.person) or target.person.name
        self.activateText = string.format(getText("tc_yardTalk_prompt"), name)
    end
    self.target, self.distance = target, distance
    return true
end

function TCYardTalkActivatable:getDistance(x, y, z)
    return self.distance
end

function TCYardTalkActivatable:run()
    if self.target ~= nil then
        TCYardTalkWorld.talkTo(self.target)
    end
end

-- Registered once per load, taken away in deleteMap.
function TCYardTalkWorld.install()
    local system = g_currentMission.activatableObjectsSystem
    if system == nil then
        return
    end
    TCYardTalkWorld.activatable = TCYardTalkActivatable.new()
    system:addActivatable(TCYardTalkWorld.activatable)
end

function TCYardTalkWorld.uninstall()
    local activatable = TCYardTalkWorld.activatable
    if activatable ~= nil then
        local system = g_currentMission ~= nil and g_currentMission.activatableObjectsSystem or nil
        if system ~= nil then
            system:removeActivatable(activatable)
        end
        TCYardTalkWorld.activatable = nil
    end
    TCYardTalkWorld.pending = {}
end
