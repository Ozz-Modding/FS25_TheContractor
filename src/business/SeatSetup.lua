-- Passenger seat set-up (220): per vehicle model, whether it has a seat we
-- added, how far each seat's moved from its own position and how far its
-- feet and hands are from theirs (242). Game state,
-- not a local preference: an added seat must be there on every machine, or
-- a request for it names a seat the server doesn't have and observers (217)
-- sit in different places on different screens. So it's saved with the
-- savegame, sent to a joining client and changed only on the server
-- (TCSeatSetupEvent); TCPassengerSeats gives every vehicle of the model
-- the change on every machine.
--
-- Per model, not per vehicle or farm: it fixes the model's geometry, so
-- every one of them gets it, whoever's farm it's on. Nothing holds a
-- vehicle id, so a reset vehicle (TCVehicleReplace) gets it again by
-- itself and a deleted farm leaves nothing behind.

TheContractorSeatSetup = {}
local TheContractorSeatSetup_mt = Class(TheContractorSeatSetup)

-- Why the set-up isn't open to the player at a vehicle (nil: it is). Keys
-- of the problems, not texts: the prompt only shows when there's none.
TheContractorSeatSetup.PROBLEM = {
    NO_SEAT = "noSeat",
    NOT_OWN = "notOwn",
    OCCUPIED = "occupied",
    AI = "ai",
    ON_JOB = "onJob",
    LOCKED = "locked",
    HIDDEN = "hidden",
    STOLEN = "stolen",
    CUSTOMER = "customer",
    ADDED_IN_USE = "addedInUse",
}
local PROBLEM = TheContractorSeatSetup.PROBLEM

-- Offsets closer to zero than this are none (a half millimetre).
TheContractorSeatSetup.EPSILON = 0.0005

function TheContractorSeatSetup.new()
    local self = setmetatable({}, TheContractorSeatSetup_mt)
    -- modelKey -> { added = bool, offsets = { [seatIndex] = { x, y, z } },
    -- pose = { [seatIndex] = { feetUp, feetForward, handsUp } } }.
    -- A change replaces the model's table, so TCPassengerSeats can tell a
    -- vehicle's applied setting is old by identity.
    self.models = {}
    return self
end

function TheContractorSeatSetup:getSetting(modelKey)
    if modelKey == nil then
        return nil
    end
    return self.models[modelKey]
end

-- Models with a setting, sorted (the console's list).
function TheContractorSeatSetup:getModelKeys()
    local keys = {}
    for key in pairs(self.models) do
        table.insert(keys, key)
    end
    table.sort(keys)
    return keys
end

local function isZero(offset)
    for _, value in ipairs(offset) do
        if math.abs(value) >= TheContractorSeatSetup.EPSILON then
            return false
        end
    end
    return true
end

-- The seats a setting moves, or moves the feet or hands of, in order.
local function getSeatIndices(setting)
    local seen, indices = {}, {}
    for _, moved in ipairs({ setting.offsets, setting.pose or {} }) do
        for index in pairs(moved) do
            if not seen[index] then
                seen[index] = true
                table.insert(indices, index)
            end
        end
    end
    table.sort(indices)
    return indices
end

-- A setting as stored: clamped offsets, zero ones dropped, nil if there's
-- nothing left (no added seat and nothing moved).
function TheContractorSeatSetup.normalize(added, offsets, addedSeatIndex, pose)
    local setting = { added = added == true, offsets = {}, pose = {} }
    local hasOffset = false
    for seatIndex, seatPose in pairs(pose or {}) do
        local index = tonumber(seatIndex)
        if index ~= nil and index >= 1 and (index ~= addedSeatIndex or setting.added) then
            local clamped = TCPassengerSeats.clampPose(seatPose)
            if not isZero(clamped) then
                setting.pose[index] = clamped
                hasOffset = true
            end
        end
    end
    for seatIndex, offset in pairs(offsets or {}) do
        local index = tonumber(seatIndex)
        if index ~= nil and index >= 1 and (index ~= addedSeatIndex or setting.added) then
            local clamped = TCPassengerSeats.clampOffset(offset, index == addedSeatIndex)
            if not isZero(clamped) then
                setting.offsets[index] = clamped
                hasOffset = true
            end
        end
    end
    if not setting.added and not hasOffset then
        return nil
    end
    return setting
end

-- Every machine: the model's setting is now this (nil for none).
function TheContractorSeatSetup:applySetting(modelKey, setting)
    if modelKey == nil then
        return
    end
    self.models[modelKey] = setting
    TCPassengerSeats.markDirty()
end

-- Checks ------------------------------------------------------------------------------

local function isOnLiveJob(vehicleId)
    local tc = g_currentMission.TheContractor
    if tc.Jobs == nil or vehicleId == nil then
        return false
    end
    for _, farmJobs in pairs(tc.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS then
                for _, id in ipairs(job:getAllEquipmentIds()) do
                    if id == vehicleId then
                        return true
                    end
                end
            end
        end
    end
    return false
end

local function isFarmVehicle(vehicle, farmId)
    if vehicle.getOwnerFarmId == nil or vehicle:getOwnerFarmId() ~= farmId or farmId == nil or farmId == 0 then
        return false
    end
    if VehiclePropertyState ~= nil and vehicle.propertyState ~= nil then
        return vehicle.propertyState == VehiclePropertyState.OWNED or
            vehicle.propertyState == VehiclePropertyState.LEASED
    end
    return true
end

-- Why farmId's player can't set up the vehicle's passenger seat now, or nil.
function TheContractorSeatSetup.getProblem(vehicle, farmId)
    if vehicle == nil or vehicle.isDeleted or vehicle.spec_enterable == nil or
            vehicle.spec_enterablePassenger == nil then
        return PROBLEM.NO_SEAT
    end
    if TCPassengerSeats.getSeatCount(vehicle) == 0 and not TCPassengerSeats.canAddSeat(vehicle) then
        return PROBLEM.NO_SEAT
    end
    if not isFarmVehicle(vehicle, farmId) then
        return PROBLEM.NOT_OWN
    end
    if (vehicle.getIsControlled ~= nil and vehicle:getIsControlled()) or TCRideAlong.hasPassenger(vehicle) then
        return PROBLEM.OCCUPIED
    end
    if vehicle.getIsAIActive ~= nil and vehicle:getIsAIActive() then
        return PROBLEM.AI
    end
    local vehicleId = NetworkUtil.getObjectId(vehicle)
    local tc = g_currentMission.TheContractor
    if isOnLiveJob(vehicleId) then
        return PROBLEM.ON_JOB
    end
    if tc.Cooldown ~= nil and tc.Cooldown:isVehicleInCooldown(vehicleId) then
        return PROBLEM.ON_JOB
    end
    if tc.Parking ~= nil and tc.Parking:isPending(vehicleId) then
        return PROBLEM.ON_JOB
    end
    if TCVehicleLock.isLocked(vehicle) then
        return PROBLEM.LOCKED
    end
    if TCEquipmentVisibility.isVehicleHidden(vehicle) then
        return PROBLEM.HIDDEN
    end
    if tc.Theft ~= nil and tc.Theft:isStolen(vehicleId) then
        return PROBLEM.STOLEN
    end
    if TheContractorRepairContracts ~= nil and TheContractorRepairContracts.isContractVehicle ~= nil and
            TheContractorRepairContracts.isContractVehicle(vehicle) then
        return PROBLEM.CUSTOMER
    end
    return nil
end

-- Whether anyone's in the added seat of any vehicle of the model.
function TheContractorSeatSetup.isAddedSeatInUse(modelKey)
    for _, vehicle in ipairs(g_currentMission.vehicleSystem.vehicles) do
        local index = TCPassengerSeats.getAddedSeatIndex(vehicle)
        if index ~= nil and TCPassengerSeats.getModelKey(vehicle) == modelKey and
                TCPassengerSeats.isSeatUsed(vehicle, index) then
            return true
        end
    end
    return false
end

-- Server: a player on farmId asks for the vehicle's model to have this
-- set-up. Returns the model key and the setting to store, or nil and the
-- problem.
function TheContractorSeatSetup:checkRequest(vehicle, farmId, added, offsets, pose)
    local problem = TheContractorSeatSetup.getProblem(vehicle, farmId)
    if problem ~= nil then
        return nil, problem
    end
    local modelKey = TCPassengerSeats.getModelKey(vehicle)
    if modelKey == nil then
        return nil, PROBLEM.NO_SEAT
    end
    -- Only a vehicle with no seat of its own gets one added.
    added = added == true and TCPassengerSeats.getVanillaSeatCount(vehicle) == 0 and
        TCPassengerSeats.canAddSeat(vehicle)
    local current = self:getSetting(modelKey)
    if current ~= nil and current.added and not added and TheContractorSeatSetup.isAddedSeatInUse(modelKey) then
        return nil, PROBLEM.ADDED_IN_USE
    end
    local addedSeatIndex = TCPassengerSeats.getVanillaSeatCount(vehicle) + 1
    return modelKey, TheContractorSeatSetup.normalize(added, offsets, addedSeatIndex, pose)
end

-- Server: stores the request's setting and sends it to every client.
-- Returns whether it was taken.
function TheContractorSeatSetup:request(vehicle, farmId, added, offsets, pose)
    local modelKey, setting = self:checkRequest(vehicle, farmId, added, offsets, pose)
    if modelKey == nil then
        TCLog.info("TheContractor: passenger seat set-up refused (%s)", tostring(setting))
        return false
    end
    self:applySetting(modelKey, setting)
    TCLog.info("TheContractor: passenger seat set-up for '%s' saved (%s)", modelKey,
        setting == nil and "back to the model's own" or (setting.added and "added seat" or "moved"))
    if g_server ~= nil then
        g_server:broadcastEvent(TCSeatSetupEvent.newApply(modelKey, setting))
    end
    return true
end

-- Server: a model back to its own seats (the console). False if its added
-- seat's in use.
function TheContractorSeatSetup:resetModel(modelKey)
    local current = self:getSetting(modelKey)
    if current == nil then
        return true
    end
    if current.added and TheContractorSeatSetup.isAddedSeatInUse(modelKey) then
        return false
    end
    self:applySetting(modelKey, nil)
    if g_server ~= nil then
        g_server:broadcastEvent(TCSeatSetupEvent.newApply(modelKey, nil))
    end
    return true
end

-- Save ---------------------------------------------------------------------------------

function TheContractorSeatSetup:loadFromXMLFile(xmlFile)
    if not g_currentMission:getIsServer() then return end

    self.models = {}
    local i = 0
    while true do
        local key = string.format("%s.seatSetup.model(%d)", TheContractor.SaveKey, i)
        if not hasXMLProperty(xmlFile, key) then
            break
        end
        local modelKey = getXMLString(xmlFile, key .. "#key")
        local added = getXMLBool(xmlFile, key .. "#added") == true
        local offsets, pose = {}, {}
        local j = 0
        while true do
            local seatKey = string.format("%s.seat(%d)", key, j)
            if not hasXMLProperty(xmlFile, seatKey) then
                break
            end
            local index = getXMLInt(xmlFile, seatKey .. "#index")
            if index ~= nil then
                offsets[index] = { getXMLFloat(xmlFile, seatKey .. "#x") or 0, getXMLFloat(xmlFile, seatKey .. "#y") or 0,
                    getXMLFloat(xmlFile, seatKey .. "#z") or 0 }
                pose[index] = { getXMLFloat(xmlFile, seatKey .. "#feetUp") or 0,
                    getXMLFloat(xmlFile, seatKey .. "#feetForward") or 0,
                    getXMLFloat(xmlFile, seatKey .. "#handsUp") or 0 }
            end
            j = j + 1
        end
        if modelKey ~= nil and modelKey ~= "" then
            -- The added seat's index isn't known until a vehicle loads: it
            -- always follows the model's own, and a model with one added
            -- has none of its own.
            local setting = TheContractorSeatSetup.normalize(added, offsets, added and 1 or nil, pose)
            self.models[modelKey] = setting
        end
        i = i + 1
    end
    TCPassengerSeats.markDirty()
end

function TheContractorSeatSetup:saveToXmlFile(xmlFile)
    if not g_currentMission:getIsServer() then return end

    local i = 0
    for _, modelKey in ipairs(self:getModelKeys()) do
        local setting = self.models[modelKey]
        local key = string.format("%s.seatSetup.model(%d)", TheContractor.SaveKey, i)
        setXMLString(xmlFile, key .. "#key", modelKey)
        setXMLBool(xmlFile, key .. "#added", setting.added == true)
        for j, index in ipairs(getSeatIndices(setting)) do
            local offset = setting.offsets[index] or { 0, 0, 0 }
            local pose = setting.pose ~= nil and setting.pose[index] or nil
            local seatKey = string.format("%s.seat(%d)", key, j - 1)
            setXMLInt(xmlFile, seatKey .. "#index", index)
            setXMLFloat(xmlFile, seatKey .. "#x", offset[1])
            setXMLFloat(xmlFile, seatKey .. "#y", offset[2])
            setXMLFloat(xmlFile, seatKey .. "#z", offset[3])
            if pose ~= nil then
                setXMLFloat(xmlFile, seatKey .. "#feetUp", pose[1])
                setXMLFloat(xmlFile, seatKey .. "#feetForward", pose[2])
                setXMLFloat(xmlFile, seatKey .. "#handsUp", pose[3])
            end
        end
        i = i + 1
    end
end

-- Sync -----------------------------------------------------------------------------------

function TheContractorSeatSetup.writeSetting(streamId, setting)
    if not streamWriteBool(streamId, setting ~= nil) then
        return
    end
    streamWriteBool(streamId, setting.added == true)
    local indices = getSeatIndices(setting)
    streamWriteUInt8(streamId, #indices)
    for _, index in ipairs(indices) do
        local offset = setting.offsets[index] or { 0, 0, 0 }
        local pose = setting.pose ~= nil and setting.pose[index] or { 0, 0, 0 }
        streamWriteUInt8(streamId, index)
        streamWriteFloat32(streamId, offset[1])
        streamWriteFloat32(streamId, offset[2])
        streamWriteFloat32(streamId, offset[3])
        streamWriteFloat32(streamId, pose[1])
        streamWriteFloat32(streamId, pose[2])
        streamWriteFloat32(streamId, pose[3])
    end
end

function TheContractorSeatSetup.readSetting(streamId)
    if not streamReadBool(streamId) then
        return nil
    end
    local setting = { added = streamReadBool(streamId), offsets = {}, pose = {} }
    local count = streamReadUInt8(streamId)
    for _ = 1, count do
        local index = streamReadUInt8(streamId)
        setting.offsets[index] = { streamReadFloat32(streamId), streamReadFloat32(streamId),
            streamReadFloat32(streamId) }
        setting.pose[index] = { streamReadFloat32(streamId), streamReadFloat32(streamId),
            streamReadFloat32(streamId) }
    end
    return setting
end

function TheContractorSeatSetup:writeInitialClientState(streamId, connection)
    local keys = self:getModelKeys()
    streamWriteInt32(streamId, #keys)
    for _, modelKey in ipairs(keys) do
        streamWriteString(streamId, modelKey)
        TheContractorSeatSetup.writeSetting(streamId, self.models[modelKey])
    end
    TCPassengerSeats.writeOccupants(streamId)
end

function TheContractorSeatSetup:readInitialClientState(streamId, connection)
    self.models = {}
    local count = streamReadInt32(streamId)
    for _ = 1, count do
        local modelKey = streamReadString(streamId)
        self.models[modelKey] = TheContractorSeatSetup.readSetting(streamId)
    end
    TCPassengerSeats.readOccupants(streamId)
    TCPassengerSeats.markDirty()
end

-- Console --------------------------------------------------------------------------------

local function formatOffset(offset)
    return string.format("%+d %+d %+d cm", math.floor(offset[1] * 100 + 0.5), math.floor(offset[2] * 100 + 0.5),
        math.floor(offset[3] * 100 + 0.5))
end

local function formatPose(pose)
    return string.format("feet %+d %+d cm hands %+d cm", math.floor(pose[1] * 100 + 0.5),
        math.floor(pose[2] * 100 + 0.5), math.floor(pose[3] * 100 + 0.5))
end

function TheContractorSeatSetup.registerConsoleCommands()
    TCConsole.registerHint("model", "a vehicle model's xml path as tcCompany seats lists it")

    TCConsole.register("company", "seats", {
        description = "Every vehicle model with a passenger seat set up (Right Shift + P), and how",
        serverOnly = false,
        run = function()
            local seatSetup = g_currentMission.TheContractor.SeatSetup
            local keys = seatSetup:getModelKeys()
            if #keys == 0 then
                return "No vehicle model has a passenger seat set up."
            end
            local lines = { "Passenger seats set up (left, up, forward; feet up, forward; hands up):" }
            for _, modelKey in ipairs(keys) do
                local setting = seatSetup:getSetting(modelKey)
                local parts = {}
                if setting.added then
                    table.insert(parts, "seat added")
                end
                for _, index in ipairs(getSeatIndices(setting)) do
                    local part = string.format("seat %d %s", index, formatOffset(setting.offsets[index] or { 0, 0, 0 }))
                    local pose = setting.pose ~= nil and setting.pose[index] or nil
                    if pose ~= nil and not isZero(pose) then
                        part = part .. " " .. formatPose(pose)
                    end
                    table.insert(parts, part)
                end
                table.insert(lines, string.format("  %s: %s", modelKey, table.concat(parts, ", ")))
            end
            return table.concat(lines, "\n")
        end,
    })

    TCConsole.register("company", "resetSeat", {
        args = "<model>",
        description = "Put a vehicle model's passenger seats back to its own, taking out a seat that was added",
        run = function(_, args)
            -- A path can have spaces in it.
            local modelKey = table.concat(args, " ")
            if modelKey == "" then
                return false
            end
            local seatSetup = g_currentMission.TheContractor.SeatSetup
            if seatSetup:getSetting(modelKey) == nil then
                return string.format("Error: no passenger seat set up for '%s' (tcCompany seats lists them)",
                    modelKey)
            end
            if not seatSetup:resetModel(modelKey) then
                return string.format("Error: someone's sitting in the added seat of a '%s'", modelKey)
            end
            return string.format("Passenger seats of '%s' are back to the model's own", modelKey)
        end,
    })
end
