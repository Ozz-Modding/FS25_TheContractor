-- The show's drop-off zone (182's trailer lines) has one livestock trailer
-- parked in an end bay while the showground's dressed, a cue for where
-- entrants' trailers go (TCShowScene.getDisplayTrailerSpots: which bay,
-- and how it stands).
--
-- A real vehicle, not a prop: a store trailer's tyres and parts come from
-- its configurations, so its i3d alone looks wrong. The base game's
-- livestock trailer that takes cattle with the fewest slots (BreedersPen's
-- pick), owned by nobody (AccessHandler.NOBODY: no farm can enter, hitch,
-- sell or load it), MISSION state (no costs), and never saved: the server
-- follows the site's synced scene (every CHECK_MS), putting it out once
-- the showground's dressed as the show (again after a load), and taking
-- it away when the dressing goes or changes. Unsaved, it can't be reset or
-- reconfigured, so TCVehicleReplace never swaps it. An end bay with a
-- vehicle in it already is skipped for the other, and with both taken it
-- waits. Nothing's kept by farm, synced or saved: vanilla streams the
-- vehicle, and isDisplayTrailer knows it on any machine by its owner.
-- Tested in tests/test_showDisplayTrailer.lua.

TCShowDisplayTrailer = {}

TCShowDisplayTrailer.CHECK_MS = 2000

-- What it does in the world, swapped by the tests.
local ENGINE = {}
TCShowDisplayTrailer.ENGINE = ENGINE

-- Server state: the trailer's object id (nil while it isn't out), the
-- scene seed it's for, whether it's loading, a count that goes up whenever
-- it's taken away (a load landing after is dropped), and the seed it
-- couldn't be put out for (so it isn't tried every check).
TCShowDisplayTrailer.vehicleId = nil
TCShowDisplayTrailer.seed = nil
TCShowDisplayTrailer.loading = false
TCShowDisplayTrailer.generation = 0
TCShowDisplayTrailer.failedSeed = nil
TCShowDisplayTrailer.timer = 0

-- Whether a vehicle is the drop-off zone's trailer (any machine): a
-- livestock trailer owned by nobody. A list of every vehicle skips it.
function TCShowDisplayTrailer.isDisplayTrailer(vehicle)
    return vehicle ~= nil and vehicle.spec_livestockTrailer ~= nil and type(vehicle.getOwnerFarmId) == "function" and
        vehicle:getOwnerFarmId() == AccessHandler.NOBODY
end

-- Takes the trailer away (server).
function TCShowDisplayTrailer.remove()
    local self = TCShowDisplayTrailer
    self.generation = self.generation + 1
    self.loading = false
    if self.vehicleId ~= nil then
        self.engine().deleteVehicle(self.vehicleId)
        TCLog.info("TheContractor: the drop-off zone's trailer taken away")
    end
    self.vehicleId = nil
end

function TCShowDisplayTrailer.engine()
    return TCShowDisplayTrailer.ENGINE
end

-- Server: the trailer follows the scene, checked every CHECK_MS.
function TCShowDisplayTrailer.update(dt)
    local self = TCShowDisplayTrailer
    if g_currentMission == nil or not g_currentMission:getIsServer() then
        return
    end
    self.timer = self.timer - dt
    if self.timer > 0 then
        return
    end
    self.timer = self.CHECK_MS
    self.check()
end

-- Server: one check (update's, and the tests').
function TCShowDisplayTrailer.check()
    local self = TCShowDisplayTrailer
    local engine = self.engine()
    local scene = engine.getScene()
    local spots = TCShowScene.getDisplayTrailerSpots(scene)
    local seed = #spots > 0 and scene.seed or nil
    if self.seed ~= seed then
        self.remove()
        self.seed = seed
        self.failedSeed = nil
    end
    -- Gone from under us (deleted by something else): out again.
    if self.vehicleId ~= nil and not engine.exists(self.vehicleId) then
        self.vehicleId = nil
    end
    if seed == nil or self.vehicleId ~= nil or self.loading or self.failedSeed == seed then
        return
    end
    for _, spot in ipairs(spots) do
        if not engine.isBayTaken(scene, spot.bay) then
            local storeItem = engine.pickModel()
            if storeItem == nil then
                TCLog.info("TheContractor: no livestock trailer for the drop-off zone")
                self.failedSeed = seed
                return
            end
            self.loading = true
            engine.spawn(storeItem, spot, self.generation)
            return
        end
    end
end

-- Server: the trailer's loaded (vehicle nil: it didn't), kept or dropped if
-- it was taken away while loading.
function TCShowDisplayTrailer.onSpawned(vehicleId, generation)
    local self = TCShowDisplayTrailer
    if generation ~= self.generation then
        if vehicleId ~= nil then
            self.engine().deleteVehicle(vehicleId)
        end
        return
    end
    self.loading = false
    if vehicleId == nil then
        TCLog.warning("TheContractor: the drop-off zone's trailer didn't load")
        self.failedSeed = self.seed
        return
    end
    self.vehicleId = vehicleId
    TCLog.info("TheContractor: the drop-off zone's trailer is out")
end

-- deleteMap: the vehicle goes with the map.
function TCShowDisplayTrailer.reset()
    local self = TCShowDisplayTrailer
    self.generation = self.generation + 1
    self.vehicleId = nil
    self.seed = nil
    self.loading = false
    self.failedSeed = nil
    self.timer = 0
end

-- The world (server) ---------------------------------------------------------------------------

function ENGINE.getScene()
    local tc = g_currentMission.TheContractor
    local site = tc ~= nil and tc.AuctionSite or nil
    return site ~= nil and site:getScene() or nil
end

function ENGINE.exists(vehicleId)
    local vehicle = NetworkUtil.getObject(vehicleId)
    return vehicle ~= nil and not vehicle.isDeleted
end

-- Whether any vehicle stands in a bay of the lines (its root node).
function ENGINE.isBayTaken(scene, bay)
    local vehicleSystem = g_currentMission.vehicleSystem
    for _, vehicle in ipairs(vehicleSystem ~= nil and vehicleSystem.vehicles or {}) do
        if vehicle.rootNode ~= nil and not vehicle.isDeleted then
            local x, _, z = getWorldTranslation(vehicle.rootNode)
            if TCShowScene.findBay(scene, x, z) == bay then
                return true
            end
        end
    end
    return false
end

-- The base game's livestock trailer for cattle with the fewest slots
-- (BreedersPen's pick from the store), or nil.
function ENGINE.pickModel()
    local model = TheContractorBreedersPen.ENGINE.pickTrailerModel("COW", 1)
    if model == nil or g_storeManager == nil then
        return nil
    end
    return g_storeManager:getItemByXMLFilename(model.xmlFilename)
end

function ENGINE.spawn(storeItem, spot, generation)
    if VehicleLoadingData == nil then
        TCShowDisplayTrailer.onSpawned(nil, generation)
        return
    end
    local loadingData = VehicleLoadingData.new()
    loadingData:setStoreItem(storeItem)
    TCStoreConfigurations.apply(loadingData, storeItem)
    loadingData:setPosition(spot.x, nil, spot.z, TCParking.PLACE_HEIGHT_OFFSET)
    loadingData:setRotation(0, spot.yaw, 0)
    loadingData:setPropertyState(VehiclePropertyState.MISSION)
    loadingData:setOwnerFarmId(AccessHandler.NOBODY)
    loadingData:setIsSaved(false)
    loadingData:load(function(_, vehicles, loadingState)
        local vehicle = vehicles ~= nil and vehicles[1] or nil
        if vehicle == nil or loadingState ~= VehicleLoadingState.OK then
            for _, loaded in ipairs(vehicles or {}) do
                if not loaded.isDeleted then
                    loaded:delete()
                end
            end
            TCShowDisplayTrailer.onSpawned(nil, generation)
            return
        end
        TCShowDisplayTrailer.onSpawned(NetworkUtil.getObjectId(vehicle), generation)
    end, nil, nil)
end

function ENGINE.deleteVehicle(vehicleId)
    local vehicle = NetworkUtil.getObject(vehicleId)
    if vehicle ~= nil and not vehicle.isDeleted then
        vehicle:delete()
    end
end
