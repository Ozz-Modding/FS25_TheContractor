-- The livestock steward (190), on each machine with a client: the talk at
-- their table by the show's drop-off zone. TCShowStandsWorld puts the
-- steward there (a stall of role TCShowScene.LIVESTOCK_DESK_ROLE, behind the
-- table TCShowScene.layOutLivestockDesk sets out) and hands a player who
-- walks up to them here. One conversation (TCConversation, vanilla's NPC
-- chat), everything it shows from synced state: the entries, the ring's
-- timetable and the trailers' animals (vanilla streams them).
--
--   The opening (getOpening): no company, entries closed for every class,
--     no trailer of the farm's in the drop-off zone, or nothing in them
--     that could be entered, is said, and that's all.
--   Otherwise what could be entered (getOffers): from each of the farm's
--     livestock trailers parked in the zone's bays, each class their
--     animals show in that's open to them now (167's getEntryProblem, 190's
--     window: until the class is called into the ring), with RL each
--     animal not yet entered, by its name, overall genetics and age, without RL one of the
--     breed and band (as the Show tab's). Best Kept Herd isn't (it's a
--     husbandry's).
--   Picking one asks the server (REQUEST.ENTER_ANIMAL through
--     TCShowTalkEvent, TheContractorShowStands:enterAnimal), and the
--     answer's said back: entered, with when its class is in the ring.

TCShowStewardWorld = {}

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

-- The farm's livestock trailers parked in the drop-off zone (every
-- machine).
function TCShowStewardWorld.getTrailers(farmId)
    local tc = getTC()
    local trailers = {}
    local husbandrySystem = g_currentMission.husbandrySystem
    if tc.ShowStands == nil then
        return trailers
    end
    for _, trailer in ipairs(husbandrySystem ~= nil and husbandrySystem.livestockTrailers or {}) do
        if tc.ShowStands:isTrailerInZone(trailer, farmId) then
            table.insert(trailers, trailer)
        end
    end
    return trailers
end

-- What the farm could enter now from its trailers in the zone (every
-- machine): a list of { trailer, classKey, animalKey (RL's, or nil), read
-- (RL: the animal's), count (without RL: of the breed and band in the
-- trailer) }, in the trailers' order, then their classes'.
function TCShowStewardWorld.getOffers(farmId, trailers)
    local livestock = getTC().ShowLivestock
    local offers = {}
    if livestock == nil then
        return offers
    end
    for _, trailer in ipairs(trailers or TCShowStewardWorld.getTrailers(farmId)) do
        for _, item in ipairs(TheContractorShowLivestock.getHusbandryClasses(trailer)) do
            local classKey = item.classKey
            if item.animals[1] ~= nil and item.animals[1].animal ~= nil then
                for _, read in ipairs(item.animals) do
                    local request = { classKey = classKey, husbandry = trailer, animalKey = read.animal.key }
                    if livestock:getEntryProblem(farmId, request) == nil then
                        table.insert(offers, { trailer = trailer, classKey = classKey, animalKey = read.animal.key,
                            read = read })
                    end
                end
            elseif livestock:getEntryProblem(farmId, { classKey = classKey, husbandry = trailer }) == nil then
                table.insert(offers, { trailer = trailer, classKey = classKey, count = item.count })
            end
        end
    end
    return offers
end

-- What the steward says first when there's nothing to offer (every
-- machine): { line, args }, or nil to offer what could be entered.
function TCShowStewardWorld.getOpening(farmId)
    local tc = getTC()
    if not hasCompany(farmId) then
        return { line = "stewardNoCompany", args = {} }
    end
    local event = tc.Show ~= nil and tc.Show:getEvent() or nil
    local livestock = tc.ShowLivestock
    if event == nil or livestock == nil or not livestock:isEntryWindow(event) then
        return { line = "stewardClosed", args = {} }
    end
    local trailers = TCShowStewardWorld.getTrailers(farmId)
    if #trailers == 0 then
        return { line = "stewardNoTrailer", args = {} }
    end
    if #TCShowStewardWorld.getOffers(farmId, trailers) == 0 then
        return { line = "stewardNothing", args = {} }
    end
    return nil
end

-- An offer's answer as { key, args }: RL's animal by its name (or key),
-- its overall genetics (RL's figure, as the breeders give it, when RL's
-- formatter's there) and age in months, with its class; else the class and
-- how many of it are there.
function TCShowStewardWorld.getOfferLine(offer)
    local title = TCShowClasses.getTitle(offer.classKey)
    if offer.read ~= nil and offer.read.animal ~= nil then
        local animal = offer.read.animal
        local name = animal.name or animal.key
        local overall = TCRealisticLivestock.getOverall(animal.genetics)
        if overall ~= nil then
            return { key = "tc_showSteward_optionAnimalGenetics", args = { title, name, overall, offer.read.age or 0 } }
        end
        return { key = "tc_showSteward_optionAnimal", args = { title, name, offer.read.age or 0 } }
    end
    return { key = "tc_showSteward_optionClass", args = { title, offer.count or 0 } }
end

function TCShowStewardWorld.getOfferText(offer)
    local offerLine = TCShowStewardWorld.getOfferLine(offer)
    return string.format(getText(offerLine.key), unpack(offerLine.args))
end

-- The line for the server's answer: { line, args }.
function TCShowStewardWorld.getAnswerLine(answer, value, classKey)
    if answer == ANSWER.ANIMAL_ENTERED then
        local livestock = getTC().ShowLivestock
        local minute = livestock ~= nil and livestock:getRingMinute(classKey) or nil
        return { line = "stewardEntered", args = { TCShowClasses.getTitle(classKey),
            minute ~= nil and TCShowRing.formatMinute(minute) or "-" } }
    elseif answer == ANSWER.ANIMAL_REFUSED then
        local problem = TheContractorShowLivestock.getProblemByIndex(value)
        return { line = "stewardRefused", args = { problem ~= nil and getText(problem) or "" } }
    end
    return { line = TCShowStands.getAnswerLine(answer, REQUEST.ENTER_ANIMAL) or "stewardClosed", args = {} }
end

-- Asks and, until the answer, the steward checking their book (none on the
-- server: the answer's there at once). A late answer to a conversation
-- that's over is dropped (the Show tab catches up by itself).
local function enter(offer)
    local session = TCConversation.getSession()
    if not g_currentMission:getIsServer() then
        sayLine("stewardChecking")
    end
    TCShowStandsWorld.request(REQUEST.ENTER_ANIMAL, NetworkUtil.getObjectId(offer.trailer), function(answer, value)
        if TCConversation.getSession() ~= session then
            return
        end
        local said = TCShowStewardWorld.getAnswerLine(answer, value, offer.classKey)
        sayLine(said.line, said.args)
    end, { classKey = offer.classKey, animalKey = offer.animalKey })
end

-- Talking to the steward (TCShowStandsWorld.talkTo, the conversation
-- started).
function TCShowStewardWorld.visit()
    local farmId = g_currentMission:getFarmId()
    local opening = TCShowStewardWorld.getOpening(farmId)
    if opening ~= nil then
        sayLine(opening.line, opening.args)
        return
    end
    local offers = TCShowStewardWorld.getOffers(farmId)
    local options = {}
    for i, offer in ipairs(offers) do
        options[i] = TCShowStewardWorld.getOfferText(offer)
    end
    table.insert(options, getText("tc_showSteward_optionNothing"))
    TCConversation.say(line("stewardGreet"), options, function(index)
        local offer = offers[index or 0]
        if offer ~= nil then
            enter(offer)
        elseif index ~= nil and index > 0 then
            sayLine("stewardLater")
        else
            TCConversation.finish()
        end
    end)
end
