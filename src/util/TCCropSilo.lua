-- Where a hired crew's harvest on a player farm's field goes (203, 204):
-- the silo the player picked as they made the job, or, when that one's
-- full or gone, the farm's next silo with room, its own before a shared
-- one (a map's communal grain store, one storage per farm). The farm's
-- players are told when the crop goes elsewhere (TCCropSiloEvent). Every
-- silo full and the crew's held (TCHaulage.getOwnCropHold).
--
-- A silo is a placeable with a silo spec: its own storages and the silo
-- extensions its unloading station fills, as tipping there would. An
-- extension no silo reaches is a silo of its own, last.
--
-- The job keeps the silo as the placeable's uniqueId on the server
-- (job.cropSiloUniqueId, saved), sent to clients as its network object id
-- (job.cropSiloObjectId, since a placed silo's uniqueId isn't streamed).
-- A request names it by the object id too.

TCCropSilo = {}

local function getOwner(object)
    if object.getOwnerFarmId ~= nil then
        return object:getOwnerFarmId()
    end
    return object.ownerFarmId
end

local function takesCrop(storage, farmId, fillTypeIndex)
    return storage ~= nil and getOwner(storage) == farmId and storage.getIsFillTypeSupported ~= nil and
        storage:getIsFillTypeSupported(fillTypeIndex)
end

local function getPlaceables()
    local placeableSystem = g_currentMission.placeableSystem
    return placeableSystem ~= nil and placeableSystem.placeables or {}
end

-- The farm's silos that take this fill type: { placeable, storages, isOwn
-- (the farm's own placeable, not a shared one) }, its own first, each
-- group in placeable order. No storage is in two.
function TCCropSilo.getSilos(farmId, fillTypeIndex)
    local own, shared, seen = {}, {}, {}
    local function addStorage(silo, storage)
        if not seen[storage] and takesCrop(storage, farmId, fillTypeIndex) then
            seen[storage] = true
            table.insert(silo.storages, storage)
        end
    end
    local function addSilo(silo)
        if #silo.storages > 0 then
            table.insert(silo.isOwn and own or shared, silo)
        end
    end
    local placeables = getPlaceables()
    for _, placeable in ipairs(placeables) do
        local spec = placeable.spec_silo
        if spec ~= nil then
            local silo = { placeable = placeable, storages = {}, isOwn = getOwner(placeable) == farmId }
            for _, storage in ipairs(spec.storages or {}) do
                addStorage(silo, storage)
            end
            local station = spec.unloadingStation
            if station ~= nil and station.targetStorages ~= nil then
                -- Extensions after the silo's own, in a fixed order.
                local extensions = {}
                for _, storage in pairs(station.targetStorages) do
                    if not seen[storage] then
                        table.insert(extensions, storage)
                    end
                end
                local order = {}
                for _, other in ipairs(placeables) do
                    if other.spec_siloExtension ~= nil and other.spec_siloExtension.storage ~= nil then
                        order[other.spec_siloExtension.storage] = #order + 1
                    end
                end
                table.sort(extensions, function(a, b)
                    return (order[a] or math.huge) < (order[b] or math.huge)
                end)
                for _, storage in ipairs(extensions) do
                    addStorage(silo, storage)
                end
            end
            addSilo(silo)
        end
    end
    for _, placeable in ipairs(placeables) do
        local spec = placeable.spec_siloExtension
        if spec ~= nil and spec.storage ~= nil and not seen[spec.storage] then
            local silo = { placeable = placeable, storages = {}, isOwn = getOwner(placeable) == farmId }
            addStorage(silo, spec.storage)
            addSilo(silo)
        end
    end
    for _, silo in ipairs(shared) do
        table.insert(own, silo)
    end
    return own
end

-- How much more of the fill type one silo (getSilos') takes.
function TCCropSilo.getRoom(silo, fillTypeIndex)
    local room = 0
    for _, storage in ipairs(silo.storages) do
        room = room + storage:getFreeCapacity(fillTypeIndex)
    end
    return room
end

-- The placeable with this uniqueId, or nil.
function TCCropSilo.findByUniqueId(uniqueId)
    if uniqueId == nil then
        return nil
    end
    for _, placeable in ipairs(getPlaceables()) do
        if placeable.getUniqueId ~= nil and placeable:getUniqueId() == uniqueId then
            return placeable
        end
    end
    return nil
end

-- The job's chosen silo's placeable, on any machine, or nil (none chosen,
-- or it's gone).
function TCCropSilo.getJobSilo(job)
    if job.cropSiloUniqueId ~= nil then
        return TCCropSilo.findByUniqueId(job.cropSiloUniqueId)
    end
    if job.cropSiloObjectId ~= nil then
        return NetworkUtil.getObject(job.cropSiloObjectId)
    end
    return nil
end

-- Whether the job has a silo chosen (gone or not).
function TCCropSilo.hasChosenSilo(job)
    return job.cropSiloUniqueId ~= nil or job.cropSiloObjectId ~= nil
end

-- The fill type a harvest job's crop goes in as, or nil.
function TCCropSilo.getCropFillType(fruitTypeIndex)
    if fruitTypeIndex == nil then
        return nil
    end
    return g_fruitTypeManager:getFillTypeIndexByFruitTypeIndex(fruitTypeIndex)
end

-- Whether a job of this type, on a player farm's field, has its crop
-- carted to a silo (TCHaulage.isOwnCropJob's type check).
function TCCropSilo.isCropJobType(jobType)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[jobType]
    return jobDef ~= nil and jobDef.cropDependent == true
end

-- The field nearest a placeable, or nil.
local function getNearestField(placeable)
    if placeable.rootNode == nil or getWorldTranslation == nil or g_fieldManager == nil then
        return nil
    end
    local x, _, z = getWorldTranslation(placeable.rootNode)
    local best, bestDistanceSq = nil, math.huge
    for _, field in ipairs(g_fieldManager:getFields()) do
        if field.getCenterOfFieldWorldPosition ~= nil then
            local fx, fz = field:getCenterOfFieldWorldPosition()
            local distanceSq = (fx - x) ^ 2 + (fz - z) ^ 2
            if distanceSq < bestDistanceSq then
                best, bestDistanceSq = field, distanceSq
            end
        end
    end
    return best
end

-- A silo's name the player can tell apart from another of the same kind:
-- its store name and the field nearest it ("Grain Silo (Field 12)").
function TCCropSilo.getName(placeable)
    local name = placeable.getName ~= nil and placeable:getName() or "?"
    local field = getNearestField(placeable)
    if field ~= nil then
        return string.format(g_i18n:getText("tc_cropSilo_name"), name, field:getName())
    end
    return name
end

-- Why a request's silo can't be had, as an l10n key, or nil and its
-- uniqueId (nil for none). objectId: the placeable's network id, or nil.
function TCCropSilo.getRequestProblem(farmId, jobType, fruitTypeIndex, objectId)
    if objectId == nil then
        return nil, nil
    end
    local fillTypeIndex = TCCropSilo.getCropFillType(fruitTypeIndex)
    local placeable = NetworkUtil.getObject(objectId)
    if not TCCropSilo.isCropJobType(jobType) or fillTypeIndex == nil or placeable == nil then
        return "tc_cropSilo_problemSilo"
    end
    for _, silo in ipairs(TCCropSilo.getSilos(farmId, fillTypeIndex)) do
        if silo.placeable == placeable then
            local uniqueId = placeable.getUniqueId ~= nil and placeable:getUniqueId() or nil
            if uniqueId == nil then
                return "tc_cropSilo_problemSilo"
            end
            return nil, uniqueId
        end
    end
    return "tc_cropSilo_problemSilo"
end

-- Server: up to `liters` of the crop into the farm's silos: the chosen one
-- (uniqueId, or nil) first, then the rest in getSilos' order. Returns how
-- much went in and, when some didn't go in the chosen one, the silo's
-- placeable it went in instead (the first) and whether the chosen one is
-- gone ("gone") or full ("full").
function TCCropSilo.store(farmId, fillTypeIndex, liters, uniqueId)
    local silos = TCCropSilo.getSilos(farmId, fillTypeIndex)
    local chosen = TCCropSilo.findByUniqueId(uniqueId)
    local ordered, chosenSilo = {}, nil
    for _, silo in ipairs(silos) do
        if chosen ~= nil and silo.placeable == chosen then
            chosenSilo = silo
        else
            table.insert(ordered, silo)
        end
    end
    if chosenSilo ~= nil then
        table.insert(ordered, 1, chosenSilo)
    end
    local stored, usedInstead = 0, nil
    for _, silo in ipairs(ordered) do
        for _, storage in ipairs(silo.storages) do
            if stored >= liters then
                break
            end
            local amount = math.min(storage:getFreeCapacity(fillTypeIndex), liters - stored)
            if amount > 0 then
                storage:setFillLevel(storage:getFillLevel(fillTypeIndex) + amount, fillTypeIndex)
                stored = stored + amount
                if silo ~= chosenSilo and usedInstead == nil then
                    usedInstead = silo.placeable
                end
            end
        end
    end
    if uniqueId == nil or usedInstead == nil then
        return stored
    end
    return stored, usedInstead, chosenSilo == nil and "gone" or "full"
end

-- Server: the crop went somewhere other than the job's chosen silo. The
-- field's farm's players are told once for each silo it goes to instead,
-- until it goes in the chosen one again.
function TCCropSilo.onStoredElsewhere(job, usedInstead, reason)
    if usedInstead == nil then
        job.cropSiloNotified = nil
        return
    end
    if job.cropSiloNotified == usedInstead then
        return
    end
    job.cropSiloNotified = usedInstead
    local farmId = job:getFieldFarmId()
    local chosen = TCCropSilo.getJobSilo(job)
    local chosenObjectId = chosen ~= nil and NetworkUtil.getObjectId(chosen) or 0
    local usedObjectId = NetworkUtil.getObjectId(usedInstead)
    TCLog.info("TheContractor: job %d's crop went into '%s' (its chosen silo %s)", job.id,
        tostring(usedInstead.getName ~= nil and usedInstead:getName() or "?"), reason)
    TCCropSiloEvent.showNotification(farmId, job.fieldId, chosenObjectId, usedObjectId)
    if g_server ~= nil then
        g_server:broadcastEvent(TCCropSiloEvent.new(farmId, job.fieldId, chosenObjectId, usedObjectId))
    end
end

-- Jobs' save and stream ----------------------------------------------------------

function TCCropSilo.saveJobToXML(xmlFile, jobKey, job)
    if job.cropSiloUniqueId ~= nil then
        setXMLString(xmlFile, jobKey .. "#cropSilo", job.cropSiloUniqueId)
    end
end

function TCCropSilo.loadJobFromXML(xmlFile, jobKey, job)
    job.cropSiloUniqueId = getXMLString(xmlFile, jobKey .. "#cropSilo")
end

-- The silo's object id (0: none, or gone).
function TCCropSilo.writeJobStream(streamId, job)
    local placeable = TCCropSilo.getJobSilo(job)
    streamWriteInt32(streamId, placeable ~= nil and NetworkUtil.getObjectId(placeable) or 0)
end

function TCCropSilo.readJobStream(streamId, job)
    local objectId = streamReadInt32(streamId)
    job.cropSiloObjectId = objectId ~= 0 and objectId or nil
end
