-- Talking in the yard (130). The rules and numbers are TCYardTalk's
-- (src/util/TCYardTalk.lua); the prompt and the conversations are
-- TCYardTalkWorld's. This does what a chat does, on the server:
--
--   Staff: a permanent worker's first chat of the day lifts their morale
--     (Morale:adjust, silent). An agency temp (201) and office staff chat
--     for nothing: they have no morale.
--   Farmers: the first chat of the day lifts their opinion of the farm, up
--     to TCYardTalk.CHAT_CEILING (113's adjust, WORD_REASON so word never
--     gets round from it); one who's fallen out is curt and gives nothing.
--     "Any work going?" rolls once a farm per farmer per day (rollOffer, 171's
--     roll too), and Yes to their favour or offer accepts it as the Inbox
--     does.
--   Letting go (210): a worker of the farm's let go as the Staff tab does
--     (Staff:releaseWorker, which refuses temps and anyone driving).
--
-- Server only: talked = { farmId -> { personKey ("w<id>"/"f<id>") -> day } },
-- asked = { farmId -> { farmerId -> day } }, days monotonic. Only today's
-- count, so only today's are saved (TheContractor.xml, .yardTalk); nothing's
-- streamed (a client asks, the server answers, TCYardTalkEvent). Holds farms
-- (forgetFarm) and farmers (replacePerson, from Farmers:
-- replacePersonReferences). A day count, never a date: nothing to remap.
-- Tested in tests/test_yardTalk.lua.

TheContractorYardTalk = {}
TheContractorYardTalk_mt = Class(TheContractorYardTalk)

TheContractorYardTalk.SAVE_KEY = "yardTalk"
-- Job.offerSource for an offer asked for in a farmer's yard.
TheContractorYardTalk.OFFER_SOURCE = "yard"

local REQUEST = TCYardTalk.REQUEST
local ANSWER = TCYardTalk.ANSWER

function TheContractorYardTalk.new()
    local self = setmetatable({}, TheContractorYardTalk_mt)
    self.talked = {}
    self.asked = {}
    -- Server: the roll (the tests swap it), in [0, 1).
    self.random = math.random
    return self
end

local function getTC()
    return g_currentMission ~= nil and g_currentMission.TheContractor or nil
end

local function getToday()
    return g_currentMission.environment.currentMonotonicDay or 0
end

function TheContractorYardTalk.getStaffKey(id)
    return "w" .. tostring(id)
end

function TheContractorYardTalk.getFarmerKey(id)
    return "f" .. tostring(id)
end

-- Queries (server) --------------------------------------------------------------------------------

function TheContractorYardTalk:hasTalkedToday(farmId, personKey)
    local farmTalks = self.talked[farmId]
    return farmTalks ~= nil and farmTalks[personKey] == getToday()
end

function TheContractorYardTalk:hasAskedToday(farmId, farmerId)
    local farmAsks = self.asked[farmId]
    return farmAsks ~= nil and farmAsks[farmerId] == getToday()
end

-- Marks a chat today. Returns whether it's the first today.
function TheContractorYardTalk:noteTalk(farmId, personKey)
    if self:hasTalkedToday(farmId, personKey) then
        return false
    end
    self.talked[farmId] = self.talked[farmId] or {}
    self.talked[farmId][personKey] = getToday()
    return true
end

-- "Any work going?" (server; 171's too): the farm's relationship with the
-- farmer gives the chance (TCShowStands.getOfferChance), and a hit is an
-- offer from their fields (JobGeneration:generateForFarm with the farmer,
-- offerSource). random() in [0, 1). Returns the job, or nil.
function TheContractorYardTalk.rollOffer(farmId, personId, offerSource, random, where)
    local tc = getTC()
    local relationships = tc.Relationships
    local score = relationships ~= nil and relationships:getScore(farmId, personId) or 0
    local refuses = relationships ~= nil and relationships:refuses(farmId, personId)
    local chance = TCShowStands.getOfferChance(score, refuses)
    local roll = (random or math.random)()
    local job = nil
    if roll < chance and tc.JobGeneration ~= nil then
        job = tc.JobGeneration:generateForFarm(farmId, offerSource, personId)
    end
    TCLog.info("TheContractor: farm %d asked farmer %d for work %s: roll %.2f against %.2f, %s", farmId, personId,
        where or "", roll, chance, job ~= nil and string.format("job %d offered", job.id) or "nothing")
    return job
end

-- Requests (server) -------------------------------------------------------------------------------

-- Server: a player's request (TCYardTalkEvent, or the host's own directly).
-- personId: the member of staff or the farmer. extra: { jobId (ACCEPT),
-- playerName (who accepted, for a job allocated as it's taken on) }.
-- Returns an ANSWER and a value (the job's id for OFFER and ACCEPTED, else
-- 0).
function TheContractorYardTalk:handleRequest(farmId, request, personId, extra)
    if not g_currentMission:getIsServer() or personId == nil then
        return ANSWER.NOT_HERE, 0
    end
    extra = extra or {}
    if request == REQUEST.STAFF then
        return self:talkToStaff(farmId, personId), 0
    elseif request == REQUEST.FARMER then
        return self:talkToFarmer(farmId, personId), 0
    elseif request == REQUEST.ASK then
        return self:ask(farmId, personId)
    elseif request == REQUEST.ACCEPT then
        return self:accept(farmId, personId, extra.jobId, extra.playerName)
    elseif request == REQUEST.RELEASE then
        return self:release(farmId, personId), 0
    elseif request == REQUEST.INVOICE then
        return self:askAboutInvoices(farmId, personId), 0
    end
    return ANSWER.NOT_HERE, 0
end

-- Whether a worker's where a player could be talking to them: about the
-- yard (065's), or at the show (170, 172).
local function isAbout(worker)
    if worker.status == TheContractorWorker.STATUS.SHOW then
        return true
    end
    return TCIdleStaff.isAbout(worker, TheContractorWorkingHours.getNow())
end

function TheContractorYardTalk:talkToStaff(farmId, personId)
    local tc = getTC()
    local farmWorkers = tc.Staff.workersByFarm[farmId]
    local worker = farmWorkers ~= nil and farmWorkers[personId] or nil
    if worker == nil then
        if tc.Office ~= nil and tc.Office:getMemberById(farmId, personId) ~= nil then
            return ANSWER.OK
        end
        return ANSWER.NOT_HERE
    end
    if not isAbout(worker) then
        return ANSWER.NOT_HERE
    end
    if TheContractorStaff.isTemp(worker) then
        return ANSWER.OK
    end
    if self:noteTalk(farmId, TheContractorYardTalk.getStaffKey(personId)) and tc.Morale ~= nil then
        tc.Morale:adjust(farmId, { worker }, TCYardTalk.STAFF_MORALE, false)
        TCLog.info("TheContractor: farm %d talked to worker %d (%s), first today", farmId, worker.id, worker.name)
    end
    return ANSWER.OK
end

-- 210: lets a worker of the farm's go, as the Staff tab does (what they're
-- owed worked out again now, so a quote gone stale charges today's). Office
-- staff aren't workers: not here.
function TheContractorYardTalk:release(farmId, personId)
    local tc = getTC()
    local farmWorkers = tc.Staff.workersByFarm[farmId]
    local worker = farmWorkers ~= nil and farmWorkers[personId] or nil
    if worker == nil then
        return ANSWER.NOT_HERE
    end
    if TheContractorStaff.isTemp(worker) or not tc.Staff:releaseWorker(farmId, personId) then
        return ANSWER.CANT_RELEASE
    end
    TCLog.info("TheContractor: farm %d let worker %d go in a chat", farmId, personId)
    return ANSWER.RELEASED
end

function TheContractorYardTalk:talkToFarmer(farmId, personId)
    local tc = getTC()
    if tc.Farmers == nil or tc.Farmers:getPerson(personId) == nil then
        return ANSWER.NOT_HERE
    end
    local relationships = tc.Relationships
    if relationships == nil then
        return ANSWER.OK
    end
    if relationships:refuses(farmId, personId) then
        return ANSWER.REFUSED
    end
    if self:noteTalk(farmId, TheContractorYardTalk.getFarmerKey(personId)) then
        local lift = TCYardTalk.getChatLift(relationships:getScore(farmId, personId))
        if lift > 0 then
            relationships:adjust(farmId, personId, lift, TheContractorRelationships.WORD_REASON)
        end
        TCLog.info("TheContractor: farm %d talked to farmer %d, first today (opinion %+d)", farmId, personId, lift)
    end
    return ANSWER.OK
end

function TheContractorYardTalk:ask(farmId, personId)
    local tc = getTC()
    if tc.Farmers == nil or tc.Farmers:getPerson(personId) == nil then
        return ANSWER.NOT_HERE, 0
    end
    if tc.Company == nil or not tc.Company:hasCompany(farmId) then
        return ANSWER.NO_COMPANY, 0
    end
    if tc.Relationships ~= nil and tc.Relationships:refuses(farmId, personId) then
        return ANSWER.REFUSED, 0
    end
    if self:hasAskedToday(farmId, personId) then
        return ANSWER.ASKED, 0
    end
    self.asked[farmId] = self.asked[farmId] or {}
    self.asked[farmId][personId] = getToday()
    local job = TheContractorYardTalk.rollOffer(farmId, personId, TheContractorYardTalk.OFFER_SOURCE, self.random,
        "in their yard")
    if job == nil then
        return ANSWER.NO_WORK, 0
    end
    return ANSWER.OFFER, job.id
end

-- 270: "about that overdue invoice", even to a farmer who's fallen out. The
-- decision and the once a month are the invoices' (Finances:chaseInvoices).
function TheContractorYardTalk:askAboutInvoices(farmId, personId)
    local tc = getTC()
    if tc.Farmers == nil or tc.Farmers:getPerson(personId) == nil or tc.Finances == nil then
        return ANSWER.NOT_HERE
    end
    local RESULT = TheContractorFinances.CHASE_RESULT
    local answers = {
        [RESULT.NOTHING_OWED] = ANSWER.NOTHING_OWED,
        [RESULT.ASKED] = ANSWER.CHASED,
        [RESULT.PAID] = ANSWER.PAID,
        [RESULT.TOMORROW] = ANSWER.PAYS_TOMORROW,
        [RESULT.FOBBED_OFF] = ANSWER.FOBBED_OFF,
    }
    return answers[tc.Finances:chaseInvoices(farmId, personId)]
end

-- Whether a job's an offer still open to answer.
function TheContractorYardTalk.isOpenOffer(job)
    local STATE = TheContractorJob.STATE
    return job ~= nil and job.state == STATE.OFFERED
end

-- Whether a job can be taken on in a conversation: an open offer with a
-- fixed price (116's favour, a yard job), never one that's quoted for in the
-- Inbox (214: field work, a repair contract), and nothing in the way
-- (TheContractorJobs.getAcceptProblem).
function TheContractorYardTalk.canAcceptInConversation(job)
    return TheContractorYardTalk.isOpenOffer(job) and not TheContractorQuotes.isQuotedJob(job)
end

-- Yes to a farmer's favour or offer: accepted as the Inbox would
-- (TCRespondToJobOfferEvent's transition).
function TheContractorYardTalk:accept(farmId, personId, jobId, playerName)
    local tc = getTC()
    local job = jobId ~= nil and tc.Jobs:getJob(farmId, jobId) or nil
    if job == nil or job.farmId ~= farmId or job.customerId ~= personId or not TheContractorYardTalk.isOpenOffer(job) then
        return ANSWER.GONE, 0
    end
    if not TheContractorYardTalk.canAcceptInConversation(job) or TheContractorJobs.getAcceptProblem(job) ~= nil then
        return ANSWER.CANT_ACCEPT, 0
    end
    if not tc.Jobs:transitionJobState(farmId, jobId, TheContractorJob.STATE.ACCEPTED, playerName) then
        return ANSWER.CANT_ACCEPT, 0
    end
    TCLog.info("TheContractor: farm %d took on job %d talking to farmer %d", farmId, jobId, personId)
    return ANSWER.ACCEPTED, jobId
end

-- Farms and farmers ------------------------------------------------------------------------------

-- Every machine (TCFarmDeletion).
function TheContractorYardTalk:forgetFarm(farmId)
    self.talked[farmId] = nil
    self.asked[farmId] = nil
end

-- Every machine (128, Farmers:replacePersonReferences): a retired farmer's
-- chats today are their successor's. Returns how many.
function TheContractorYardTalk:replacePerson(oldId, newId)
    local count = 0
    local oldKey, newKey = TheContractorYardTalk.getFarmerKey(oldId), TheContractorYardTalk.getFarmerKey(newId)
    for _, farmTalks in pairs(self.talked) do
        if farmTalks[oldKey] ~= nil then
            farmTalks[newKey] = farmTalks[oldKey]
            farmTalks[oldKey] = nil
            count = count + 1
        end
    end
    for _, farmAsks in pairs(self.asked) do
        if farmAsks[oldId] ~= nil then
            farmAsks[newId] = farmAsks[oldId]
            farmAsks[oldId] = nil
            count = count + 1
        end
    end
    return count
end

-- Sync: nothing's streamed (see the header) ---------------------------------------------------

function TheContractorYardTalk:writeInitialClientState(streamId, connection)
end

function TheContractorYardTalk:readInitialClientState(streamId, connection)
end

-- Persistence (server) -------------------------------------------------------------------------------

local function sortedKeys(set)
    local keys = {}
    for key in pairs(set) do
        table.insert(keys, key)
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

function TheContractorYardTalk:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local key = TheContractor.SaveKey .. "." .. TheContractorYardTalk.SAVE_KEY
    local today = getToday()
    local i = 0
    for _, farmId in ipairs(sortedKeys(self.talked)) do
        for _, personKey in ipairs(sortedKeys(self.talked[farmId])) do
            if self.talked[farmId][personKey] == today then
                local talkKey = string.format("%s.talk(%d)", key, i)
                setXMLInt(xmlFile, talkKey .. "#farmId", farmId)
                setXMLString(xmlFile, talkKey .. "#person", personKey)
                setXMLInt(xmlFile, talkKey .. "#day", today)
                i = i + 1
            end
        end
    end
    i = 0
    for _, farmId in ipairs(sortedKeys(self.asked)) do
        for _, farmerId in ipairs(sortedKeys(self.asked[farmId])) do
            if self.asked[farmId][farmerId] == today then
                local askKey = string.format("%s.ask(%d)", key, i)
                setXMLInt(xmlFile, askKey .. "#farmId", farmId)
                setXMLInt(xmlFile, askKey .. "#farmerId", farmerId)
                setXMLInt(xmlFile, askKey .. "#day", today)
                i = i + 1
            end
        end
    end
end

function TheContractorYardTalk:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then
        return
    end
    local key = TheContractor.SaveKey .. "." .. TheContractorYardTalk.SAVE_KEY
    self.talked, self.asked = {}, {}
    local i = 0
    while hasXMLProperty(xmlFile, string.format("%s.talk(%d)", key, i)) do
        local talkKey = string.format("%s.talk(%d)", key, i)
        local farmId = getXMLInt(xmlFile, talkKey .. "#farmId")
        local personKey = getXMLString(xmlFile, talkKey .. "#person")
        local day = getXMLInt(xmlFile, talkKey .. "#day")
        if farmId ~= nil and personKey ~= nil and day ~= nil then
            self.talked[farmId] = self.talked[farmId] or {}
            self.talked[farmId][personKey] = day
        end
        i = i + 1
    end
    i = 0
    while hasXMLProperty(xmlFile, string.format("%s.ask(%d)", key, i)) do
        local askKey = string.format("%s.ask(%d)", key, i)
        local farmId = getXMLInt(xmlFile, askKey .. "#farmId")
        local farmerId = getXMLInt(xmlFile, askKey .. "#farmerId")
        local day = getXMLInt(xmlFile, askKey .. "#day")
        if farmId ~= nil and farmerId ~= nil and day ~= nil then
            self.asked[farmId] = self.asked[farmId] or {}
            self.asked[farmId][farmerId] = day
        end
        i = i + 1
    end
end

-- Console ----------------------------------------------------------------------------------------------

-- tcDebug yardTalk: who the farm's talked to and asked today.
function TheContractorYardTalk:describe(farmId)
    local tc = getTC()
    local lines = { string.format("Farm %d's chats today (day %d):", farmId, getToday()) }
    local any = false
    for _, personKey in ipairs(sortedKeys(self.talked[farmId] or {})) do
        if self:hasTalkedToday(farmId, personKey) then
            local kind, id = personKey:sub(1, 1), tonumber(personKey:sub(2))
            local name
            if kind == "f" then
                local person = tc.Farmers ~= nil and tc.Farmers:getPerson(id) or nil
                name = string.format("farmer %d %s", id, person ~= nil and person.name or "?")
            else
                local farmWorkers = tc.Staff.workersByFarm[farmId]
                local worker = farmWorkers ~= nil and farmWorkers[id] or nil
                name = string.format("worker %d %s", id, worker ~= nil and worker.name or "?")
            end
            local asked = kind == "f" and self:hasAskedToday(farmId, id)
            table.insert(lines, string.format("  %s%s", name, asked and " (asked for work)" or ""))
            any = true
        end
    end
    for _, farmerId in ipairs(sortedKeys(self.asked[farmId] or {})) do
        if self:hasAskedToday(farmId, farmerId) and
                not self:hasTalkedToday(farmId, TheContractorYardTalk.getFarmerKey(farmerId)) then
            table.insert(lines, string.format("  farmer %d (asked for work)", farmerId))
            any = true
        end
    end
    if not any then
        table.insert(lines, "  Nobody yet: the next chat with anyone lifts their morale or opinion.")
    end
    return table.concat(lines, "\n")
end

function TheContractorYardTalk.registerConsoleCommands()
    TCConsole.register("debug", "yardTalk", {
        args = "[reset]",
        description = "Who your farm's talked to and asked for work today (130); reset forgets them, so the daily lifts and asks can be tested again",
        run = function(farmId, args)
            local yardTalk = g_currentMission.TheContractor.YardTalk
            if args[1] == nil then
                return yardTalk:describe(farmId)
            end
            if args[1] ~= "reset" or args[2] ~= nil then
                return false
            end
            yardTalk:forgetFarm(farmId)
            return string.format("Farm %d's chats today are forgotten.", farmId)
        end,
    })
end
