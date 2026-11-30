-- The careers stand's candidates at the show (195), on each machine with a
-- client: the talk with one. TCShowStandsWorld puts each candidate under a
-- gazebo beside the careers stand (kind "candidate") and hands a player
-- who walks up to them here. One conversation (TCConversation, vanilla's
-- NPC chat), all of it said from the synced candidate (the pool's, as any
-- candidate's stats are) in words, never the Staff tab's numbers
-- (TCShowCandidates works out which):
--
--   A greeting: their name and age, just off their course.
--   "What can you drive?": each tractor size and how at home they are on it.
--   "What are you good at?": their best operation skills, and how quick a
--     worker they are.
--   "Any certificates?": the ones they hold.
--   "What pay are you after?": their starter pay a month (scalePay's), held
--     for their first year; then, for a company, "You're hired" (the
--     server's: TheContractorShowStands:hireCandidate, through
--     TCShowTalkEvent from a client, the answer said back) or "I'll think
--     about it".
--   Each question once a conversation (asked ones drop off the list), and
--     "Good luck" ends it.

TCShowCandidateWorld = {}

local REQUEST = TCShowStands.REQUEST

-- The candidate being talked to (their id) and what's been asked.
TCShowCandidateWorld.candidateId = nil
TCShowCandidateWorld.asked = {}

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

local function sayAndFinish(text)
    TCConversation.say(text, {}, function()
        TCConversation.finish()
    end)
end

-- "a, b and c".
local function joinList(items)
    if #items <= 1 then
        return items[1] or ""
    end
    local head = {}
    for i = 1, #items - 1 do
        table.insert(head, items[i])
    end
    return string.format(getText("tc_showCandidate_list"), table.concat(head, ", "), items[#items])
end

-- The candidate as the pool has them now (nil: hired or gone).
local function getCandidate()
    local tc = getTC()
    local event = tc.Show ~= nil and tc.Show:getEvent() or nil
    local candidate = tc.Staff ~= nil and tc.Staff:getCandidate(TCShowCandidateWorld.candidateId) or nil
    if candidate == nil or event == nil or candidate.showId ~= event.id then
        return nil
    end
    return candidate
end

local function getPay(candidate)
    return g_i18n:formatMoney(TheContractorStaff.scalePay(candidate.salary), 0, true, true)
end

-- What's said ------------------------------------------------------------------------------------------

function TCShowCandidateWorld.describeTractors(candidate)
    local tractors = TCShowCandidates.getTractors(candidate.tierCapability)
    if #tractors == 0 then
        return line("candidateNoTractors")
    end
    local sentences = {}
    for _, entry in ipairs(tractors) do
        table.insert(sentences, string.format(getText("tc_showCandidate_drive_" .. entry.band),
            getText("tc_showCandidate_tier_" .. entry.tier)))
    end
    return table.concat(sentences, " ")
end

function TCShowCandidateWorld.describeSkills(candidate)
    local skills = TCShowCandidates.getSkills(candidate.skills)
    local sentences = {}
    if #skills == 0 then
        table.insert(sentences, line("candidateNoSkills"))
    end
    for _, entry in ipairs(skills) do
        table.insert(sentences, string.format(getText("tc_showCandidate_skill_" .. entry.band),
            getText("tc_showCandidate_skillName_" .. entry.skill)))
    end
    table.insert(sentences, getText("tc_showCandidate_speed_" .. TCShowCandidates.getSpeed(candidate.workSpeed)))
    return table.concat(sentences, " ")
end

function TCShowCandidateWorld.describeCertificates(candidate)
    local certs = TCShowCandidates.getCertificates(candidate)
    if #certs == 0 then
        return line("candidateNoCerts")
    end
    local names = {}
    for _, cert in ipairs(certs) do
        table.insert(names, getText("tc_cert_" .. cert))
    end
    return string.format(line("candidateCerts"), joinList(names))
end

-- The conversation ---------------------------------------------------------------------------------------

local function hasCompany()
    local tc = getTC()
    return tc.Company ~= nil and tc.Company:hasCompany(g_currentMission:getFarmId())
end

local menu

-- Asks the server to hire them and, until the answer, they're thinking it
-- over (none on the server: the answer's there at once).
local function hire()
    local session = TCConversation.getSession()
    if not g_currentMission:getIsServer() then
        sayAndFinish(line("thinking"))
    end
    TCShowStandsWorld.request(REQUEST.HIRE, TCShowCandidateWorld.candidateId, function(answer)
        if TCConversation.getSession() ~= session then
            return
        end
        local name = TCShowStands.getAnswerLine(answer, REQUEST.HIRE)
        if name == nil then
            TCConversation.finish()
            return
        end
        sayAndFinish(line(name))
    end)
end

-- Their pay, and (for a company) whether they're hired.
local function offer(candidate)
    local text = string.format(line("candidatePay"), getPay(candidate))
    if not hasCompany() then
        menu(candidate, text)
        return
    end
    TCConversation.say(text, {
        string.format(getText("tc_showCandidate_optionHire"), getPay(candidate)),
        getText("tc_showCandidate_optionThink"),
    }, function(index)
        if index == 1 then
            if getCandidate() == nil then
                sayAndFinish(line("candidateGone"))
            else
                hire()
            end
        elseif index == 2 then
            sayAndFinish(line("candidateLater"))
        else
            TCConversation.finish()
        end
    end)
end

-- The questions not yet asked, and "Good luck".
menu = function(candidate, text)
    local options, actions = {}, {}
    for _, topic in ipairs({ "drive", "skills", "certs", "pay" }) do
        if not TCShowCandidateWorld.asked[topic] then
            table.insert(options, getText("tc_showCandidate_option_" .. topic))
            table.insert(actions, topic)
        end
    end
    table.insert(options, getText("tc_showCandidate_optionBye"))
    table.insert(actions, "bye")
    TCConversation.say(text, options, function(index)
        local action = index ~= nil and actions[index] or nil
        local now = getCandidate()
        if action == nil then
            TCConversation.finish()
            return
        end
        if action == "bye" then
            sayAndFinish(line("candidateLater"))
            return
        end
        if now == nil then
            sayAndFinish(line("candidateGone"))
            return
        end
        TCShowCandidateWorld.asked[action] = true
        if action == "drive" then
            menu(now, TCShowCandidateWorld.describeTractors(now))
        elseif action == "skills" then
            menu(now, TCShowCandidateWorld.describeSkills(now))
        elseif action == "certs" then
            menu(now, TCShowCandidateWorld.describeCertificates(now))
        else
            offer(now)
        end
    end)
end

-- TCShowStandsWorld.talkTo, the conversation started: a candidate by the
-- careers stand.
function TCShowCandidateWorld.visit(candidateId)
    TCShowCandidateWorld.candidateId = candidateId
    TCShowCandidateWorld.asked = {}
    local candidate = getCandidate()
    if candidate == nil then
        sayAndFinish(line("candidateGone"))
        return
    end
    menu(candidate, string.format(line("candidateGreet"), candidate.name, candidate.age))
end

-- deleteMap.
function TCShowCandidateWorld.reset()
    TCShowCandidateWorld.candidateId = nil
    TCShowCandidateWorld.asked = {}
end
