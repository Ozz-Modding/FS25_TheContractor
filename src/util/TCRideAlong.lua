-- Ride along (219): while a hired crew works a job with nobody observing
-- it, Job Details offers Ride Along, which puts the local player in a free
-- passenger seat of the operator's vehicle (TCObserverSeats'), wherever
-- they are. Vanilla does the entering (requestToEnterVehicleAsPassenger:
-- the server checks the seat's free and tells everyone, and the player's
-- put in it with its camera and character) and the leaving (its leave key,
-- at the seat's exit point).
--
-- Vanilla keeps passenger seats switched off in single player
-- (spec_enterablePassenger.available false; FS25_PassengerSeatUnlock
-- exists to turn it on), and then gives a passenger no leave key, camera
-- switch or character update. So a vehicle we put someone in has it
-- switched on (switchSeatsOn), on the clicking machine before the request
-- and on every other machine once it sees someone in a seat, and switched
-- off again once nobody's in any seat. A vehicle whose seats were already
-- on (multiplayer, or the unlock mod) is left alone.
--
-- With seats on and someone in one, vanilla's getIsInUse is true, which
-- would refuse our own AI restarts mid-job (a refill, the watchdog). So
-- Dispatch asks with the seats off for that one check (withSeatsOff).
--
-- The ride ends with the work: hiding a vehicle (TCEquipmentVisibility.
-- hideVehicle, which cooldown and the parking queue go through) puts
-- each machine's own player out first, a passenger too, and park all
-- treats a vehicle with a passenger as busy (hasPassenger).

TCRideAlong = {}

TCRideAlong.CHECK_INTERVAL = 1000

-- This machine: vehicles whose seats we switched on (vehicle -> true).
TCRideAlong.switchedOn = {}
TCRideAlong.checkTimer = 0

-- Which seat (pure, tested) -----------------------------------------------------------

-- The vehicle and seat index the player would ride in on `job`, or nil.
-- getVehicle(id) gives a vehicle that's there and shown on this machine,
-- else nil; farmId is the player's farm; currentVehicle what they're in.
function TCRideAlong.getSeat(job, getVehicle, farmId, currentVehicle)
    if job == nil or job.farmId ~= farmId or job.state ~= TheContractorJob.STATE.IN_PROGRESS or
            job.assignedWorkerId == nil or #(job.observerWorkerIds or {}) > 0 then
        return nil
    end
    local vehicle = TCObserverSeats.getOperatorVehicle(job, getVehicle)
    if vehicle == nil or vehicle == currentVehicle then
        return nil
    end
    local seatIndex = TCObserverSeats.getFreeSeats(vehicle)[1]
    if seatIndex == nil then
        return nil
    end
    return vehicle, seatIndex
end

-- Whether anyone's in one of the vehicle's passenger seats.
function TCRideAlong.hasPassenger(vehicle)
    local spec = vehicle ~= nil and vehicle.spec_enterablePassenger or nil
    if spec == nil or spec.passengerSeats == nil then
        return false
    end
    for _, seat in ipairs(spec.passengerSeats) do
        if seat.isUsed then
            return true
        end
    end
    return false
end

-- Seats on and off (every machine) --------------------------------------------------

-- Switches the vehicle's passenger seats on, as vanilla's onLoad does when
-- they're available, remembering it was us.
function TCRideAlong.switchSeatsOn(vehicle)
    local spec = vehicle.spec_enterablePassenger
    if spec == nil or spec.available then
        return
    end
    spec.available = true
    TCRideAlong.switchedOn[vehicle] = true
    if vehicle.onPassengerPlayerStyleChanged ~= nil then
        g_messageCenter:subscribe(MessageType.PLAYER_STYLE_CHANGED, vehicle.onPassengerPlayerStyleChanged, vehicle)
    end
end

function TCRideAlong.switchSeatsOff(vehicle)
    TCRideAlong.switchedOn[vehicle] = nil
    if vehicle.isDeleted then
        return
    end
    vehicle.spec_enterablePassenger.available = false
    g_messageCenter:unsubscribe(MessageType.PLAYER_STYLE_CHANGED, vehicle)
end

-- Runs fn() with the vehicle's passenger seats off, so vanilla's getIsInUse
-- doesn't count a passenger (our AI start checks), and returns what it
-- returned.
function TCRideAlong.withSeatsOff(vehicle, fn)
    local spec = vehicle ~= nil and vehicle.spec_enterablePassenger or nil
    if spec == nil or not spec.available then
        return fn()
    end
    spec.available = false
    local first, second = fn()
    spec.available = true
    return first, second
end

-- Seats on wherever someone's riding in a job's vehicle, off again where
-- we turned them on and nobody's in.
function TCRideAlong.check()
    for _, job in ipairs(TCObserverSeats.getLiveJobs()) do
        for _, vehicleId in ipairs(job.assignedEquipmentIds or {}) do
            local vehicle = NetworkUtil.getObject(vehicleId)
            if vehicle ~= nil and not vehicle.isDeleted and TCRideAlong.hasPassenger(vehicle) then
                TCRideAlong.switchSeatsOn(vehicle)
            end
        end
    end
    for vehicle in pairs(TCRideAlong.switchedOn) do
        if vehicle.isDeleted or not TCRideAlong.hasPassenger(vehicle) then
            TCRideAlong.switchSeatsOff(vehicle)
        end
    end
end

function TCRideAlong.update(dt)
    TCRideAlong.checkTimer = TCRideAlong.checkTimer - dt
    if TCRideAlong.checkTimer <= 0 then
        TCRideAlong.checkTimer = TCRideAlong.CHECK_INTERVAL
        TCRideAlong.check()
    end
end

-- Puts back every vehicle we switched on (map load and unload).
function TCRideAlong.reset()
    for vehicle in pairs(TCRideAlong.switchedOn) do
        TCRideAlong.switchSeatsOff(vehicle)
    end
    TCRideAlong.switchedOn = {}
    TCRideAlong.checkTimer = 0
end

-- The driver from the passenger seat --------------------------------------------------

-- Vanilla hides a vehicle's character whenever the camera's within its
-- cameraMinDistance (1.5 m by default) of its head, so the driver never sees
-- their own body. A passenger seat's camera is usually that close to the
-- driver, so the AI's operator vanished beside the player riding along.
-- While the local player's a passenger in the vehicle, its driver stays
-- shown, and (256) so does an observer beside them while they're the driver;
-- every other character is vanilla's.
function TCRideAlong.updateVisibility(character, superFunc)
    superFunc(character)
    local vehicle = character.vehicle
    if not character.isVisible and character.isStyleLoaded and vehicle ~= nil and vehicle.spec_enterable ~= nil and
            vehicle.spec_enterable.vehicleCharacter == character and vehicle.spec_enterablePassenger ~= nil and
            vehicle.spec_enterablePassenger.passengerEntered then
        character:setCharacterVisibility(true)
    elseif not character.isVisible and character.isStyleLoaded and TCObserverSeats.isBesideLocalPlayer(character) then
        character:setCharacterVisibility(true)
    end
end

if VehicleCharacter ~= nil and VehicleCharacter.updateVisibility ~= nil and
        not VehicleCharacter.tcRideAlongHookInstalled then
    VehicleCharacter.updateVisibility = Utils.overwrittenFunction(VehicleCharacter.updateVisibility,
        TCRideAlong.updateVisibility)
    VehicleCharacter.tcRideAlongHookInstalled = true
end

-- The local player (Job Details) ----------------------------------------------------

local function getLocalSeat(job)
    local player = g_localPlayer
    if player == nil or player.requestToEnterVehicleAsPassenger == nil then
        return nil
    end
    local currentVehicle = player.getCurrentVehicle ~= nil and player:getCurrentVehicle() or nil
    return TCRideAlong.getSeat(job, TCObserverSeats.getShownVehicle, g_currentMission:getFarmId(), currentVehicle)
end

-- Whether the local player can ride along on the job now.
function TCRideAlong.canRide(job)
    return getLocalSeat(job) ~= nil
end

-- Asks for the local player to be put in the seat. False if they can't
-- ride now. The caller closes the menu first.
function TCRideAlong.ride(job)
    local vehicle, seatIndex = getLocalSeat(job)
    if vehicle == nil then
        return false
    end
    TCRideAlong.switchSeatsOn(vehicle)
    TCLog.info("TheContractor: riding along on job %d in '%s', seat %d", job.id, vehicle:getName(), seatIndex)
    g_localPlayer:requestToEnterVehicleAsPassenger(vehicle, seatIndex)
    return true
end
