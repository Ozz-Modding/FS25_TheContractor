-- Everyone's names re-rolled (240, TCNameReroll). Both ways: a client's
-- request (the settings page's button) carries nothing, and the server
-- checks the sender is the host or an admin, rolls, applies and broadcasts
-- the new names to every client, the requester included. See
-- src/events/README.md for the general event conventions.

TCRerollNamesEvent = {}
local TCRerollNamesEvent_mt = Class(TCRerollNamesEvent, Event)

InitEventClass(TCRerollNamesEvent, "TCRerollNamesEvent")

function TCRerollNamesEvent.emptyNew()
    return Event.new(TCRerollNamesEvent_mt)
end

-- Both { { id, name } }.
function TCRerollNamesEvent.new(staffNames, peopleNames)
    local self = TCRerollNamesEvent.emptyNew()
    self.staffNames = staffNames
    self.peopleNames = peopleNames
    return self
end

function TCRerollNamesEvent.newRequest()
    return TCRerollNamesEvent.new({}, {})
end

local function writeNames(streamId, names)
    streamWriteInt32(streamId, #names)
    for _, entry in ipairs(names) do
        streamWriteInt32(streamId, entry.id)
        streamWriteString(streamId, entry.name)
    end
end

local function readNames(streamId)
    local names = {}
    for _ = 1, streamReadInt32(streamId) do
        local id = streamReadInt32(streamId)
        table.insert(names, { id = id, name = streamReadString(streamId) })
    end
    return names
end

function TCRerollNamesEvent:writeStream(streamId, connection)
    writeNames(streamId, self.staffNames)
    writeNames(streamId, self.peopleNames)
end

function TCRerollNamesEvent:readStream(streamId, connection)
    self.staffNames = readNames(streamId)
    self.peopleNames = readNames(streamId)
    self:run(connection)
end

function TCRerollNamesEvent:run(connection)
    if g_currentMission:getIsServer() then
        if TheContractorSettings.getCanConnectionChange(connection) then
            TCNameReroll.run()
        end
    else
        TCNameReroll.apply(self.staffNames, self.peopleNames)
    end
end
