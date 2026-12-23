-- Giving everyone a new name in the nameStyle setting's style (240): every
-- farm's staff and office staff, the candidates (the agency's people and
-- the show's among them), the farmers and the local official. Names only:
-- gender stays, so a name still suits the look, and so does everything
-- else. Names the player typed go too (the user's call).
--
-- Two ways in: the settings page's button (TCRerollNamesEvent, the host or
-- an admin) and, in single player only, the style picked as the company's
-- created (TCCreateCompanyEvent). Rolled on the server and sent as a list,
-- since names are random.
--
-- Names already written into something (a claim, the logbook, a posted
-- message, a visitor at a show under way) stay as they were, as they do
-- when one worker's renamed (066).

TCNameReroll = {}

-- Rolls before a name somebody else already has is let through.
TCNameReroll.NAME_TRIES = 5

-- This machine's player pressed the button and hasn't had the answer yet.
TCNameReroll.isPending = false

-- Whether this is a single player game. With no mission info, no.
function TCNameReroll.isSinglePlayer()
    local dynamicInfo = g_currentMission ~= nil and g_currentMission.missionDynamicInfo or nil
    return dynamicInfo ~= nil and dynamicInfo.isMultiplayer ~= true
end

-- Everyone with a name, by id: staff (candidates, workers and office staff
-- share Staff's ids) and people (the farmers and the official, whose ids
-- are their own).
function TCNameReroll.getEveryone()
    local tc = g_currentMission.TheContractor
    local staff, people = {}, {}
    if tc.Staff ~= nil then
        for id, candidate in pairs(tc.Staff.candidatePool) do
            staff[id] = candidate
        end
        for _, farmWorkers in pairs(tc.Staff.workersByFarm) do
            for id, worker in pairs(farmWorkers) do
                staff[id] = worker
            end
        end
    end
    if tc.Office ~= nil then
        for _, members in pairs(tc.Office.membersByFarm) do
            for _, member in pairs(members) do
                staff[member.id] = member
            end
        end
    end
    if tc.Farmers ~= nil then
        for id, person in pairs(tc.Farmers.people) do
            people[id] = person
        end
    end
    return staff, people
end

-- { { id, name } } for a map of people, no two the same if it can be helped.
local function rollNames(byId, taken)
    local names = {}
    for id, person in pairs(byId) do
        local name = nil
        for _ = 1, TCNameReroll.NAME_TRIES do
            name = TheContractorStaff.generateName(person.gender)
            if not taken[name] then
                break
            end
        end
        taken[name] = true
        table.insert(names, { id = id, name = name })
    end
    return names
end

-- Server: rolls, applies and tells everyone. Returns how many were renamed.
function TCNameReroll.run()
    if not g_currentMission:getIsServer() then
        return 0
    end
    local staff, people = TCNameReroll.getEveryone()
    local taken = {}
    local staffNames = rollNames(staff, taken)
    local peopleNames = rollNames(people, taken)
    TCNameReroll.apply(staffNames, peopleNames)
    if g_server ~= nil then
        g_server:broadcastEvent(TCRerollNamesEvent.new(staffNames, peopleNames))
    end
    TCLog.info("TheContractor: re-rolled %d staff and candidate name(s) and %d farmer name(s), style %s",
        #staffNames, #peopleNames, g_currentMission.TheContractor.Settings:getNameStyle())
    return #staffNames + #peopleNames
end

-- Every machine: the new names land. Anyone gone since is skipped.
function TCNameReroll.apply(staffNames, peopleNames)
    local staff, people = TCNameReroll.getEveryone()
    for _, entry in ipairs(staffNames) do
        if staff[entry.id] ~= nil then
            staff[entry.id].name = entry.name
        end
    end
    for _, entry in ipairs(peopleNames) do
        if people[entry.id] ~= nil then
            people[entry.id].name = entry.name
        end
    end

    -- 170: a ploughing entry keeps its worker's name for the plot's board.
    local showWorker = g_currentMission.TheContractor.ShowWorker
    if showWorker ~= nil then
        for _, entry in ipairs(showWorker.entries) do
            local worker = staff[entry.workerId]
            if worker ~= nil then
                entry.name = worker.name
            end
        end
    end

    if TCNameReroll.isPending then
        TCNameReroll.isPending = false
        InfoDialog.show(g_i18n:getText("tc_nameReroll_done"))
    end
end

-- The settings page's button (local player): asks first, since it can't be
-- undone.
function TCNameReroll.askLocalPlayer()
    if not TheContractorSettings.getCanLocalPlayerChange() then
        return
    end
    local style = g_currentMission.TheContractor.Settings:getNameStyle()
    YesNoDialog.show(TCNameReroll.onAnswered, nil, string.format(g_i18n:getText("tc_nameReroll_confirm"),
        TheContractorSettings.getNameStyleText(style)))
end

function TCNameReroll.onAnswered(yes)
    if not yes then
        return
    end
    TCNameReroll.isPending = true
    g_client:getServerConnection():sendEvent(TCRerollNamesEvent.newRequest())
end
