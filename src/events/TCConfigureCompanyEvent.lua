-- 282: a farm's company settings from TCConfigureCompanyDialog: its name and
-- the job types it doesn't want offered. The client requests, the server
-- checks, applies and broadcasts (see TCCreateCompanyEvent and
-- src/events/README.md).

TCConfigureCompanyEvent = {}
local TCConfigureCompanyEvent_mt = Class(TCConfigureCompanyEvent, Event)

InitEventClass(TCConfigureCompanyEvent, "TCConfigureCompanyEvent")

function TCConfigureCompanyEvent.emptyNew()
    return Event.new(TCConfigureCompanyEvent_mt)
end

-- refusedJobTypes: a set.
function TCConfigureCompanyEvent.new(farmId, name, refusedJobTypes)
    local self = TCConfigureCompanyEvent.emptyNew()
    self.farmId = farmId
    self.name = name
    self.refusedJobTypes = refusedJobTypes
    return self
end

function TCConfigureCompanyEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.farmId)
    streamWriteString(streamId, self.name)
    streamWriteString(streamId, TheContractorCompany.jobTypesToText(self.refusedJobTypes))
end

function TCConfigureCompanyEvent:readStream(streamId, connection)
    self.farmId = streamReadInt32(streamId)
    self.name = streamReadString(streamId)
    self.refusedJobTypes = TheContractorCompany.textToJobTypes(streamReadString(streamId))
    self:run(connection)
end

function TCConfigureCompanyEvent:run(connection)
    local company = g_currentMission.TheContractor.Company
    if not g_currentMission:getIsServer() then
        company:applyConfiguration(self.farmId, self.name, self.refusedJobTypes)
        return
    end

    local name = TheContractorCompany.cleanName(self.name)
    if name == nil or not company:hasCompany(self.farmId) then
        return
    end
    company:applyConfiguration(self.farmId, name, self.refusedJobTypes)
    TCLog.info("TheContractor: farm %d's company is '%s', job types it doesn't want: %s", self.farmId, name,
        TheContractorCompany.jobTypesToText(self.refusedJobTypes))
    -- To every client, the requester too: it's applied nothing itself.
    g_server:broadcastEvent(TCConfigureCompanyEvent.new(self.farmId, name, self.refusedJobTypes))
end
