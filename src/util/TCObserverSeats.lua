-- Observers in the passenger seat (217): a job's observers (216) sit in the
-- operator's cab, in their own look (041), when the tractor has a free
-- passenger seat. Visual only: nothing is saved or synced, and each machine
-- works it out from the job's synced observer list, as the driver's look is
-- (TCWorkerAppearance). Nothing happens on a dedicated server.
--
-- Vanilla's EnterablePassenger builds a VehicleCharacter for every passenger
-- seat whether or not seats are available to players, but only updates the
-- ones a player's in (isUsed). So we load the observer into the seat's own
-- character and update it ourselves, never setting isUsed: a real passenger
-- always comes first. A player sitting down unloads our character
-- (setPassengerSeatCharacter), so the next check moves the observer to
-- another free seat or out; when they get up, vanilla puts nobody back and
-- the observer sits down again.
--
-- Seated only while the job's in progress and the AI is running on the
-- operator's vehicle with it shown (never parked, hidden in transit or in
-- cooldown). The operator's vehicle is the first enterable of the job's
-- field rig (assignedEquipmentIds, never the hauler's: 216) with its AI
-- running. Observers fill its free seats in list order; the rest, and any
-- on a machine with no seat, stand at the field's edge (TCObserverEdge).
--
-- 256: on a job the player does themselves, it's the job machine a player's
-- in (the job stays allocated throughout), and it stays that one when they
-- get out, till they're in another. Until anyone's been in one they wait in
-- the first with a free seat. The local
-- player's own camera is usually too close to the seat for vanilla to show
-- anyone in it, so TCRideAlong's visibility hook keeps ours shown
-- (isBesideLocalPlayer).
--
-- The plan's re-read from the job every check, so a vehicle reset mid-job
-- (TCVehicleReplace) is picked up by itself, its old characters going with
-- the old vehicle (vanilla's onDelete). A lastDriven id that's no longer the
-- job's is ignored.

TCObserverSeats = {}

-- How often the plan's re-read from the jobs.
TCObserverSeats.CHECK_INTERVAL = 1000
-- Characters started loading a frame at most.
TCObserverSeats.MAX_LOADS_PER_FRAME = 1

-- "farmId:workerId" -> { farmId, workerId, vehicle, seatIndex, playerModel
-- (ours, once loading's started), isReady, noStyle }
TCObserverSeats.seated = {}
TCObserverSeats.checkTimer = 0
-- 256: "farmId:jobId" -> the id of the job machine a player was last seen in.
TCObserverSeats.lastDriven = {}

local function getKey(farmId, workerId)
    return tostring(farmId) .. ":" .. tostring(workerId)
end

-- Planning (pure, tested) ----------------------------------------------------------

-- Whether the operator's in this vehicle: an enterable with its AI running.
local function isOperatorVehicle(vehicle)
    return vehicle.spec_enterable ~= nil and vehicle.getIsAIActive ~= nil and vehicle:getIsAIActive()
end

-- The vehicle the job's operator is driving, or nil. getVehicle(id) gives a
-- vehicle that's there and shown on this machine, else nil.
function TCObserverSeats.getOperatorVehicle(job, getVehicle)
    for _, vehicleId in ipairs(job.assignedEquipmentIds or {}) do
        local vehicle = getVehicle(vehicleId)
        if vehicle ~= nil and isOperatorVehicle(vehicle) then
            return vehicle
        end
    end
    return nil
end

-- 256: the job machine a player's driving, or was last driving, or before
-- that the first with a free seat (else the first there is), or nil. The one
-- they were in wins while someone's still in it.
function TCObserverSeats.getPlayerVehicle(job, getVehicle)
    local key = getKey(job.farmId, job.id)
    local last, driven, drivenId = nil, nil, nil
    local first, firstWithSeat = nil, nil
    for _, vehicleId in ipairs(job.assignedEquipmentIds or {}) do
        local vehicle = getVehicle(vehicleId)
        if vehicle ~= nil and vehicle.spec_enterable ~= nil then
            first = first or vehicle
            if firstWithSeat == nil and #TCObserverSeats.getFreeSeats(vehicle) > 0 then
                firstWithSeat = vehicle
            end
            local isLast = vehicleId == TCObserverSeats.lastDriven[key]
            if isLast then
                last = vehicle
            end
            if vehicle.spec_enterable.isControlled and (driven == nil or isLast) then
                driven, drivenId = vehicle, vehicleId
            end
        end
    end
    if driven == nil then
        return last or firstWithSeat or first
    end
    TCObserverSeats.lastDriven[key] = drivenId
    return driven
end

-- The vehicle the job's observers go with, or nil while there's nothing to
-- watch: a hired operator's while the work's going on, or (256) the
-- player's.
function TCObserverSeats.getWatchedVehicle(job, getVehicle)
    local STATE = TheContractorJob.STATE
    if job.assignedWorkerId ~= nil then
        return job.state == STATE.IN_PROGRESS and TCObserverSeats.getOperatorVehicle(job, getVehicle) or nil
    end
    if job.state ~= STATE.ALLOCATED and job.state ~= STATE.IN_PROGRESS then
        return nil
    end
    return TCObserverSeats.getPlayerVehicle(job, getVehicle)
end

-- The vehicle's passenger seats an observer can sit in, as indices: ones
-- with a character node, no player in them and not being set up (220's
-- preview has the local player's look in it).
function TCObserverSeats.getFreeSeats(vehicle)
    local seats = {}
    local spec = vehicle.spec_enterablePassenger
    if spec == nil or spec.passengerSeats == nil then
        return seats
    end
    for seatIndex, seat in ipairs(spec.passengerSeats) do
        if seat.vehicleCharacter ~= nil and not seat.isUsed and not seat.tcPreview then
            table.insert(seats, seatIndex)
        end
    end
    return seats
end

-- Who sits where: a list of { farmId, workerId, vehicle, seatIndex } for
-- every seated observer of `jobs`.
function TCObserverSeats.getPlan(jobs, getVehicle)
    local plan = {}
    for _, job in ipairs(jobs) do
        local observerIds = job.observerWorkerIds or {}
        if #observerIds > 0 then
            local vehicle = TCObserverSeats.getWatchedVehicle(job, getVehicle)
            if vehicle ~= nil then
                local seats = TCObserverSeats.getFreeSeats(vehicle)
                for index, workerId in ipairs(observerIds) do
                    if seats[index] == nil then
                        break
                    end
                    table.insert(plan, { farmId = job.farmId, workerId = workerId, vehicle = vehicle,
                        seatIndex = seats[index] })
                end
            end
        end
    end
    return plan
end

-- On this machine ---------------------------------------------------------------------

-- A job vehicle that's here, synchronised and shown, else nil (218's too).
function TCObserverSeats.getShownVehicle(vehicleId)
    local vehicle = NetworkUtil.getObject(vehicleId)
    if vehicle == nil or vehicle.isDeleted then
        return nil
    end
    if not g_currentMission:getIsServer() and vehicle.getIsSynchronized ~= nil and not vehicle:getIsSynchronized() then
        return nil
    end
    if TCEquipmentVisibility.isVehicleHidden(vehicle) then
        return nil
    end
    return vehicle
end

-- Every job in progress, and (256) every one a player's doing with an
-- observer, which stays allocated (218's too).
function TCObserverSeats.getLiveJobs()
    local jobs = {}
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    if tc == nil or tc.Jobs == nil then
        return jobs
    end
    for _, farmJobs in pairs(tc.Jobs.jobsByFarm) do
        for _, job in pairs(farmJobs) do
            if job.state == TheContractorJob.STATE.IN_PROGRESS or
                    job.state == TheContractorJob.STATE.ALLOCATED and job.assignedWorkerId == nil and
                    #(job.observerWorkerIds or {}) > 0 then
                table.insert(jobs, job)
            end
        end
    end
    return jobs
end

local function getSeat(entry)
    local spec = entry.vehicle.spec_enterablePassenger
    return spec ~= nil and spec.passengerSeats ~= nil and spec.passengerSeats[entry.seatIndex] or nil
end

-- Whether the seat's character is still the one we loaded (a player sitting
-- down replaces it).
local function isOurs(entry, seat)
    return entry.playerModel ~= nil and seat ~= nil and seat.vehicleCharacter ~= nil and
        seat.vehicleCharacter.playerModel == entry.playerModel
end

-- Takes the observer's character out of the seat, if it's still ours.
function TCObserverSeats.free(entry)
    if not entry.vehicle.isDeleted then
        local seat = getSeat(entry)
        if isOurs(entry, seat) then
            seat.vehicleCharacter:unloadCharacter()
        end
    end
    entry.playerModel = nil
    entry.isReady = false
end

function TCObserverSeats.onCharacterLoaded(_, loadingState, entry)
    local seat = getSeat(entry)
    if loadingState ~= HumanModelLoadingState.OK or entry.vehicle.isDeleted or not isOurs(entry, seat) then
        return
    end
    entry.isReady = true
    seat.vehicleCharacter:updateVisibility()
    seat.vehicleCharacter:updateIKChains()
end

local function load(entry, seat)
    local tc = g_currentMission.TheContractor
    local worker = tc.Staff ~= nil and tc.Staff:getWorker(entry.farmId, entry.workerId) or nil
    local style = worker ~= nil and TCWorkerAppearance.getPlayerStyle(worker) or nil
    if style == nil then
        entry.noStyle = true
        return
    end
    entry.isReady = false
    seat.vehicleCharacter:loadCharacter(style, nil, TCObserverSeats.onCharacterLoaded, entry)
    entry.playerModel = seat.vehicleCharacter.playerModel
end

-- Re-reads who should be sitting where: anyone whose seat's changed or gone
-- is taken out, and anyone new waits to load.
function TCObserverSeats.check()
    local wanted = {}
    local jobs = TCObserverSeats.getLiveJobs()
    local liveKeys = {}
    for _, job in ipairs(jobs) do
        liveKeys[getKey(job.farmId, job.id)] = true
    end
    for key in pairs(TCObserverSeats.lastDriven) do
        if not liveKeys[key] then
            TCObserverSeats.lastDriven[key] = nil
        end
    end
    for _, place in ipairs(TCObserverSeats.getPlan(jobs, TCObserverSeats.getShownVehicle)) do
        wanted[getKey(place.farmId, place.workerId)] = place
    end

    for key, entry in pairs(TCObserverSeats.seated) do
        local place = wanted[key]
        if place == nil or place.vehicle ~= entry.vehicle or place.seatIndex ~= entry.seatIndex then
            TCObserverSeats.free(entry)
            TCObserverSeats.seated[key] = nil
        end
    end
    for key, place in pairs(wanted) do
        if TCObserverSeats.seated[key] == nil then
            TCObserverSeats.seated[key] = { farmId = place.farmId, workerId = place.workerId,
                vehicle = place.vehicle, seatIndex = place.seatIndex, isReady = false }
        end
    end
end

function TCObserverSeats.update(dt)
    if TCFigures.getUnavailableReason() ~= nil then
        return
    end

    TCObserverSeats.checkTimer = TCObserverSeats.checkTimer - dt
    if TCObserverSeats.checkTimer <= 0 then
        TCObserverSeats.checkTimer = TCObserverSeats.CHECK_INTERVAL
        TCObserverSeats.check()
    end

    if next(TCObserverSeats.seated) == nil then
        return
    end
    local cx, cy, cz = TCFigures.getCameraPosition()
    if cx == nil then
        return
    end

    local loadsStarted = 0
    for key, entry in pairs(TCObserverSeats.seated) do
        local seat = not entry.vehicle.isDeleted and getSeat(entry) or nil
        if seat == nil or seat.vehicleCharacter == nil then
            -- Gone with its vehicle (its characters were deleted with it).
            TCObserverSeats.seated[key] = nil
        else
            if entry.playerModel ~= nil and not isOurs(entry, seat) then
                -- A player sat down: vanilla's unloaded ours. The next check
                -- moves the observer.
                entry.playerModel = nil
                entry.isReady = false
            end

            local x, y, z = getWorldTranslation(entry.vehicle.rootNode)
            local distance = MathUtil.vector3Length(x - cx, y - cy, z - cz)
            if entry.playerModel == nil then
                if distance <= TCFigures.LOAD_DISTANCE and not entry.noStyle and not seat.isUsed and
                        seat.vehicleCharacter.playerModel == nil and
                        loadsStarted < TCObserverSeats.MAX_LOADS_PER_FRAME then
                    load(entry, seat)
                    loadsStarted = loadsStarted + 1
                end
            elseif distance > TCFigures.UNLOAD_DISTANCE then
                TCObserverSeats.free(entry)
            end

            if entry.isReady then
                seat.vehicleCharacter:updateVisibility()
                seat.vehicleCharacter:update(dt)
            end
        end
    end
end

-- 256: whether a seat's character is one of our observers', in the vehicle
-- the local player's driving.
function TCObserverSeats.isBesideLocalPlayer(character)
    local vehicle = character.vehicle
    if vehicle == nil or vehicle.spec_enterable == nil or not vehicle.spec_enterable.isEntered then
        return false
    end
    for _, entry in pairs(TCObserverSeats.seated) do
        if entry.isReady and entry.vehicle == vehicle then
            local seat = getSeat(entry)
            if seat ~= nil and seat.vehicleCharacter == character then
                return true
            end
        end
    end
    return false
end

-- The worker's look changed (066, 077): a seated observer's character is
-- taken out, and loads again in the new look.
function TCObserverSeats.reloadLook(worker)
    for _, entry in pairs(TCObserverSeats.seated) do
        if entry.workerId == worker.id then
            TCObserverSeats.free(entry)
            entry.noStyle = nil
        end
    end
end

-- Takes every observer out (map load and unload).
function TCObserverSeats.reset()
    for _, entry in pairs(TCObserverSeats.seated) do
        TCObserverSeats.free(entry)
    end
    TCObserverSeats.seated = {}
    TCObserverSeats.lastDriven = {}
    TCObserverSeats.checkTimer = 0
end
