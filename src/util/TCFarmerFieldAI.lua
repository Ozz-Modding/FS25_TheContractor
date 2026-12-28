-- 250: the engine's half of a farmer at work on their own field
-- (TheContractorFarmersAtWork): their machines loaded at the field's edge,
-- hitched and filled, and driven by vanilla's AI, as 187's ploughing plots
-- are: under nobody's farm (0), in MISSION state, with no helper wage.
--
-- What's different from a hired worker's job (Dispatch):
-- - A combine has no trailer. Its tank's emptied into nothing at
--   EMPTY_RATIO, before vanilla's AI slows down for a full one and puts the
--   beacons on (80%, AIDriveStrategyCombine).
-- - Seed and fuel are topped up for nothing (185: a helper never buys).
-- - It doesn't count towards vanilla's helper limit (AISystem:
--   getAILimitedReached), so the player loses no helper to it. Vanilla has
--   as many helpers as the limit lets out, and picking one from an empty
--   pool is an error, so getRandomHelper falls back to any of them.
--
-- The farmer's in the cab in their own look, vanilla's helper notifications
-- are dropped and the map's helper list has the farmer's name, through the
-- same hooks as 187's (TCWorkerAppearance, TCAINotifications, Drivers).

TCFarmerFieldAI = {}

-- The gap (m) between the machine and its implement as they're loaded:
-- hitching pulls the implement up to it.
TCFarmerFieldAI.HITCH_GAP = 1.5
-- How long (ms) the rig stands once it's hitched before its AI starts, so
-- the physics has settled.
TCFarmerFieldAI.SETTLE_MS = 3000
-- How often (ms) its tanks are seen to.
TCFarmerFieldAI.TANK_MS = 500
TCFarmerFieldAI.EMPTY_RATIO = 0.7
TCFarmerFieldAI.REFILL_RATIO = 0.3
-- Given up on once it's been this long (ms) within STUCK_DISTANCE (m).
TCFarmerFieldAI.STUCK_MS = 180000
TCFarmerFieldAI.STUCK_DISTANCE = 3
-- 251: it's got going once it's this far (m) from where its AI started.
TCFarmerFieldAI.GOING_DISTANCE = 30
-- 262: a mower leaving a strip wider than this (m) uncut between its beds is
-- half of a set, made to go with a front mower.
TCFarmerFieldAI.MAX_MOWER_GAP = 1

TCFarmerFieldAI.SPOT_PROBLEM = {
    NO_ROOM = "no room at the field's edge (try again for another spot)",
    WATCHED = "a player's too near to where they'd start",
}

local sinceTanksMs = 0

local function getFarmersAtWork()
    return TheContractorFarmersAtWork ~= nil and TheContractorFarmersAtWork.getInstance() or nil
end

local function getVehicles(outing)
    local vehicles = {}
    for _, vehicleId in ipairs(outing.vehicleIds) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        if vehicle ~= nil and not vehicle.isDeleted then
            table.insert(vehicles, vehicle)
        end
    end
    return vehicles
end

-- Where the rig's loaded (pure) --------------------------------------------------------------

-- The ground what drives and what's hitched to it take together, as a model
-- FieldBreakdowns.pickSpot can place.
function TCFarmerFieldAI.getRigSize(models)
    local rig = { width = 0, height = 0, length = (#models - 1) * TCFarmerFieldAI.HITCH_GAP }
    for _, model in ipairs(models) do
        rig.width = math.max(rig.width, model.width)
        rig.height = math.max(rig.height, model.height)
        rig.length = rig.length + model.length
    end
    return rig
end

-- Where each is loaded in that ground, centred on x, z and facing rotY:
-- { x, z } origins in the models' order. The first drives; places[i] says
-- whether another goes at its "front" or (anything else) behind it.
function TCFarmerFieldAI.getRigPoses(models, places, x, z, rotY)
    local rig = TCFarmerFieldAI.getRigSize(models)
    -- From the rig's front to its back.
    local order = {}
    for i = 2, #models do
        if places[i] == "front" then
            table.insert(order, i)
        end
    end
    table.insert(order, 1)
    for i = 2, #models do
        if places[i] ~= "front" then
            table.insert(order, i)
        end
    end
    local vX, vZ = math.sin(rotY), math.cos(rotY)
    local uX, uZ = vZ, -vX
    local poses = {}
    local along = rig.length * 0.5
    for _, i in ipairs(order) do
        local model = models[i]
        local middle = along - model.length * 0.5
        poses[i] = { x + vX * (middle - model.lengthOffset) - uX * model.widthOffset,
            z + vZ * (middle - model.lengthOffset) - uZ * model.widthOffset }
        along = along - model.length - TCFarmerFieldAI.HITCH_GAP
    end
    return poses
end

-- Loading (server) ----------------------------------------------------------------------------

local function loadVehicle(xmlFilename, configurations, x, z, rotY, onLoaded)
    local storeItem = g_storeManager:getItemByXMLFilename(xmlFilename)
    local loadingData = VehicleLoadingData.new()
    loadingData:setStoreItem(storeItem)
    TCStoreConfigurations.applyChosen(loadingData, storeItem, configurations)
    loadingData:setIgnoreShopOffset(true)
    loadingData:setPosition(x, nil, z, TCParking.PLACE_HEIGHT_OFFSET)
    loadingData:setRotation(0, rotY, 0)
    loadingData:setPropertyState(VehiclePropertyState.MISSION)
    loadingData:setOwnerFarmId(AccessHandler.EVERYONE)
    loadingData:setIsSaved(false)
    loadingData:load(onLoaded, nil, nil)
end

-- Whether load's answer was about the spot it looked for.
function TCFarmerFieldAI.isSpotProblem(problem)
    return problem == TCFarmerFieldAI.SPOT_PROBLEM.NO_ROOM or problem == TCFarmerFieldAI.SPOT_PROBLEM.WATCHED
end

-- The outing's machines loaded and hitched, then its AI started (update).
-- mustBeUnseen: only with no player near the spot.
-- Returns nil once they're on their way, or why they can't come.
function TCFarmerFieldAI.load(farmersAtWork, outing, machines, mustBeUnseen)
    local models, places = {}, {}
    for i, machine in ipairs(machines) do
        -- A fleet's own header goes on the front; 251's leased ones say.
        places[i] = machine.place or (outing.work == "harvest" and "front" or "back")
        models[i] = TheContractorFarmerFleet.getSizeModel(machine.xmlFilename)
        if models[i] == nil then
            return "a machine's not in the store: " .. tostring(machine.xmlFilename)
        end
    end
    local rig = TCFarmerFieldAI.getRigSize(models)
    local x, z, rotY = TheContractorFieldBreakdowns.pickSpot(outing.fieldId, rig, math.random)
    if x == nil or not TCParking.isAreaClear(x, z, rotY, rig.width, rig.length, rig.height) then
        return TCFarmerFieldAI.SPOT_PROBLEM.NO_ROOM
    end
    if mustBeUnseen and TheContractorFarmersAtWork.isPlayerNear(x, z) then
        return TCFarmerFieldAI.SPOT_PROBLEM.WATCHED
    end
    local poses = TCFarmerFieldAI.getRigPoses(models, places, x, z, rotY)

    local function loadNext(index)
        loadVehicle(machines[index].xmlFilename, machines[index].configurations, poses[index][1], poses[index][2], rotY,
            function(_, vehicles, loadingState)
                local vehicle = vehicles ~= nil and vehicles[1] or nil
                if farmersAtWork.outing ~= outing or outing.stage ~= TheContractorFarmersAtWork.STAGE.LOADING then
                    -- Called off while it loaded.
                    TheContractorRepairContracts.deleteVehicle(vehicle)
                    return
                end
                if vehicle == nil or loadingState ~= VehicleLoadingState.OK then
                    TheContractorRepairContracts.deleteVehicle(vehicle)
                    farmersAtWork:finish("didn't load: " .. machines[index].xmlFilename)
                    return
                end
                TheContractorFarmerFleet.applyToVehicle(vehicle, outing.farmerId, machines[index].id, true)
                table.insert(outing.vehicleIds, NetworkUtil.getObjectId(vehicle))
                if index < #machines then
                    loadNext(index + 1)
                else
                    TCFarmerFieldAI.onLoaded(farmersAtWork, outing, machines)
                end
            end)
    end
    loadNext(1)
    return nil
end

-- The seed a drill's hopper takes for a crop: plain seed, or the crop's own
-- (202) where a mod's hopper takes only that.
local function getSeedFillType(vehicle, spec, fruitTypeIndex)
    for _, fillTypeIndex in ipairs({ spec.seedFillType or FillType.SEEDS,
        TCRealisticSeeder.getCropSeedFillType(fruitTypeIndex) }) do
        if vehicle:getFillUnitSupportsFillType(spec.fillUnitIndex, fillTypeIndex) then
            return fillTypeIndex
        end
    end
    return nil
end

-- The vehicle with a specialization, or nil.
local function findWith(vehicles, spec)
    for _, vehicle in ipairs(vehicles) do
        if vehicle[spec] ~= nil then
            return vehicle
        end
    end
    return nil
end

-- 251: what goes in a sprayer's or spreader's tank for the work: its fill
-- unit and the fill type, or nil if it takes none of it.
local function getProduct(vehicle, work)
    local fillUnitIndex = vehicle.spec_sprayer ~= nil and vehicle.spec_sprayer.fillUnitIndex or nil
    if fillUnitIndex == nil then
        return nil, nil
    end
    for _, name in ipairs(TheContractorFarmersAtWork.PRODUCTS[work] or {}) do
        local fillTypeIndex = FillType[name]
        if fillTypeIndex ~= nil and vehicle:getFillUnitSupportsFillType(fillUnitIndex, fillTypeIndex) then
            return fillUnitIndex, fillTypeIndex
        end
    end
    return nil, nil
end

-- 262: the widest strip (m) a mower leaves uncut between its beds, 0 for
-- none. Measured on the mower: its file doesn't say. Its work areas hang
-- off its body, not its arms, so it can be folded.
function TCFarmerFieldAI.getMowerGap(mower)
    local spans = {}
    for _, workArea in ipairs(mower:getTypedWorkAreas(WorkAreaType.MOWER)) do
        local span = { math.huge, -math.huge }
        for _, node in ipairs({ workArea.start, workArea.width, workArea.height }) do
            local x = localToLocal(node, mower.rootNode, 0, 0, 0)
            span[1], span[2] = math.min(span[1], x), math.max(span[2], x)
        end
        table.insert(spans, span)
    end
    table.sort(spans, function(a, b) return a[1] < b[1] end)
    local gap, reached = 0, nil
    for _, span in ipairs(spans) do
        if reached ~= nil then
            gap = math.max(gap, span[1] - reached)
        end
        reached = math.max(reached or span[2], span[2])
    end
    return gap
end

-- Whether the machines do the outing's work on its crop: only certain once
-- they're loaded. A harvester with no tank of its own (its fill unit's a
-- bottomless buffer) only works with a trailer alongside, so it can't.
function TCFarmerFieldAI.canDoCrop(outing, vehicles)
    if outing.work == "harvest" then
        local combine = findWith(vehicles, "spec_combine")
        if combine == nil or not TCEquipmentClass.canHarvestFruit(combine, outing.fruitTypeIndex) then
            return false
        end
        local fillUnitIndex = combine.spec_combine.fillUnitIndex
        if fillUnitIndex == nil or combine:getFillUnitCapacity(fillUnitIndex) == math.huge then
            return false
        end
        if combine.spec_cutter ~= nil then
            return true
        end
        for _, vehicle in ipairs(vehicles) do
            if TCEquipmentClass.canCutFruit(vehicle, outing.fruitTypeIndex) then
                return true
            end
        end
        return false
    elseif outing.work == "sow" then
        -- One with no hopper of its own needs a front tank nobody's brought.
        local drill = findWith(vehicles, "spec_sowingMachine")
        return drill ~= nil and TCEquipmentClass.canSowFruit(drill, outing.fruitTypeIndex) and
            getSeedFillType(drill, drill.spec_sowingMachine, outing.fruitTypeIndex) ~= nil and
            (drill:getFillUnitCapacity(drill.spec_sowingMachine.fillUnitIndex) or 0) > 0
    elseif outing.work == "mow" then
        local mower = findWith(vehicles, "spec_mower")
        return mower ~= nil and mower.spec_mower.fruitTypeConverters[outing.fruitTypeIndex] ~= nil and
            TCFarmerFieldAI.getMowerGap(mower) <= TCFarmerFieldAI.MAX_MOWER_GAP
    elseif TheContractorFarmersAtWork.PRODUCTS[outing.work] ~= nil then
        local sprayer = findWith(vehicles, "spec_sprayer")
        return sprayer ~= nil and getProduct(sprayer, outing.work) ~= nil
    end
    return true
end

function TCFarmerFieldAI.onLoaded(farmersAtWork, outing, machines)
    local vehicles = getVehicles(outing)
    local isHitched = #vehicles == #machines
    if isHitched and not TCFarmerFieldAI.canDoCrop(outing, vehicles) then
        farmersAtWork:onUnsuited(machines)
        return
    end
    -- Attaching asks whether a farm may, and any real one may (187).
    for i = 2, #vehicles do
        isHitched = isHitched and
            TCJobSiteSetup.hitchImplement(vehicles[1], vehicles[i], FarmManager.SINGLEPLAYER_FARM_ID)
    end
    if not isHitched and (next(outing.leased or {}) ~= nil or outing.work == "mow") then
        -- 251: a set that doesn't go together: another next time. 262: nor
        -- does a front mower on a tractor with no front linkage.
        farmersAtWork:onUnsuited(machines)
        return
    end
    if not isHitched then
        farmersAtWork:onStopped("couldn't be hitched")
        return
    end
    outing.settleMs = TCFarmerFieldAI.SETTLE_MS
    farmersAtWork:setStage(TheContractorFarmersAtWork.STAGE.SETTLING)
end

-- Tanks (server) --------------------------------------------------------------------------------

-- A fill unit kept topped up with fillTypeIndex, for nothing.
local function topUp(vehicle, fillUnitIndex, fillTypeIndex)
    local capacity = vehicle:getFillUnitCapacity(fillUnitIndex) or 0
    local level = vehicle:getFillUnitFillLevel(fillUnitIndex) or 0
    if capacity > 0 and level < capacity * TCFarmerFieldAI.REFILL_RATIO then
        vehicle:addFillUnitFillLevel(vehicle:getOwnerFarmId(), fillUnitIndex, capacity - level, fillTypeIndex,
            ToolType.UNDEFINED, nil)
    end
end

-- Fuel and seed topped up, and a combine's tank (and its buffer) emptied
-- before its AI minds. 251: a sprayer's or spreader's tank too, for its
-- work. Returns the liters emptied.
function TCFarmerFieldAI.serviceTanks(vehicles, fruitTypeIndex, work)
    local emptied = 0
    for _, vehicle in ipairs(vehicles) do
        for _, consumer in ipairs(vehicle.spec_motorized ~= nil and vehicle.spec_motorized.consumers or {}) do
            -- A consumer that's made as it goes (air) has no tank to fill.
            if consumer.fillUnitIndex ~= nil and consumer.fillType ~= nil and consumer.fillType ~= FillType.AIR then
                topUp(vehicle, consumer.fillUnitIndex, consumer.fillType)
            end
        end
        local sowing = vehicle.spec_sowingMachine
        if sowing ~= nil and sowing.fillUnitIndex ~= nil then
            local seed = getSeedFillType(vehicle, sowing, fruitTypeIndex)
            if seed ~= nil then
                topUp(vehicle, sowing.fillUnitIndex, seed)
            end
        end
        local productUnitIndex, product = getProduct(vehicle, work)
        if product ~= nil then
            topUp(vehicle, productUnitIndex, product)
        end
        local combine = vehicle.spec_combine
        if combine ~= nil then
            for _, fillUnitIndex in pairs({ combine.fillUnitIndex, combine.bufferFillUnitIndex }) do
                local level = vehicle:getFillUnitFillLevel(fillUnitIndex) or 0
                if level > 0 and level > (vehicle:getFillUnitCapacity(fillUnitIndex) or 0) *
                        TCFarmerFieldAI.EMPTY_RATIO then
                    vehicle:addFillUnitFillLevel(vehicle:getOwnerFarmId(), fillUnitIndex, -level,
                        vehicle:getFillUnitFillType(fillUnitIndex), ToolType.UNDEFINED, nil)
                    emptied = emptied + level
                end
            end
        end
    end
    return emptied
end

-- Driving (server) -------------------------------------------------------------------------------

local function noWage()
    return 0
end

-- Whether an AI job's a farmer's at work (Drivers' start gate lets it by).
function TCFarmerFieldAI.isOurJob(aiJob)
    return aiJob ~= nil and aiJob.tcFarmerFieldId ~= nil
end

-- Returns nil on a start, or why it can't (plain text).
function TCFarmerFieldAI.startAI(outing)
    local vehicles = getVehicles(outing)
    local driver = vehicles[1]
    if driver == nil or #vehicles ~= #outing.machineIds then
        return "its machines are gone"
    end
    if TCADSWorkerRefusal.needsService(driver) or TCADSWorkerRefusal.isBrokenDown(driver) then
        return "ADS refuses an AI helper on it"
    end
    if outing.work == "sow" then
        findWith(vehicles, "spec_sowingMachine"):setSeedFruitType(outing.fruitTypeIndex)
    elseif outing.work == "harvest" and findWith(vehicles, "spec_combine").setIsSwathActive ~= nil then
        -- The straw's chopped (one with no chopper leaves it, as vanilla has
        -- it: Combine:onUpdateTick).
        findWith(vehicles, "spec_combine"):setIsSwathActive(false)
    end
    if (TheContractorFarmersAtWork.PREPARED[outing.work] or outing.isForced) and not outing.hasStarted then
        TCFieldPreparation.prepareFieldForJob(TheContractorFarmersAtWork.toJob(outing))
    end
    TCFarmerFieldAI.serviceTanks(vehicles, outing.fruitTypeIndex, outing.work)
    -- Manual Attach: whatever's come off since it was hitched.
    TCJobSiteSetup.connectRig(driver)

    local farmId = AccessHandler.EVERYONE
    local aiJob = g_currentMission.aiJobTypeManager:createJob(AIJobType.FIELDWORK)
    aiJob.getPricePerMs = noWage
    aiJob.tcFarmerFieldId = outing.fieldId
    aiJob:applyCurrentState(driver, g_currentMission, farmId, true)
    aiJob:setValues()
    if not aiJob:getIsAvailableForVehicle(driver) then
        return "vanilla's AI can't work with this rig"
    end
    local isValid, validationError = aiJob:validate(farmId)
    if not isValid then
        return "vanilla's AI job didn't validate: " .. tostring(validationError)
    end
    local isStartable, startError = aiJob:getIsStartable(nil)
    if not isStartable then
        return "vanilla's AI job can't start: " .. tostring(AIJobFieldWork.getIsStartErrorText(startError))
    end
    TCFarmerFieldAI.subscribe()
    outing.aiJob = aiJob
    outing.startedAt = g_time
    outing.hasStarted = true
    outing.stuck = nil
    g_currentMission.aiSystem:startJob(aiJob, farmId)
    return nil
end

-- Whether the machine at x, z has been about there for STUCK_MS. stuck: the
-- outing's own count ({ x, z, ms }), kept here.
function TCFarmerFieldAI.isStuck(outing, x, z, dt)
    local stuck = outing.stuck
    if stuck == nil or (x - stuck.x) ^ 2 + (z - stuck.z) ^ 2 > TCFarmerFieldAI.STUCK_DISTANCE ^ 2 then
        outing.stuck = { x = x, z = z, ms = 0 }
        return false
    end
    stuck.ms = stuck.ms + dt
    return stuck.ms >= TCFarmerFieldAI.STUCK_MS
end

-- 251: marks the outing (isGoing) once the machine at x, z is well away from
-- where it was first seen.
function TCFarmerFieldAI.updateGoing(outing, x, z)
    outing.startX, outing.startZ = outing.startX or x, outing.startZ or z
    if (x - outing.startX) ^ 2 + (z - outing.startZ) ^ 2 >= TCFarmerFieldAI.GOING_DISTANCE ^ 2 then
        outing.isGoing = true
    end
end

function TCFarmerFieldAI.update(farmersAtWork, outing, dt)
    local STAGE = TheContractorFarmersAtWork.STAGE
    if outing.stage == STAGE.SETTLING then
        outing.settleMs = outing.settleMs - dt
        if outing.settleMs > 0 then
            return
        end
        -- Every machine has the outing at work before vanilla's start
        -- event lands, so the cab's filled with the farmer.
        farmersAtWork:setStage(STAGE.WORKING)
        local problem = TCFarmerFieldAI.startAI(outing)
        if problem ~= nil then
            farmersAtWork:onStopped(problem)
        end
    elseif outing.stage == STAGE.WORKING then
        sinceTanksMs = sinceTanksMs + dt
        if sinceTanksMs >= TCFarmerFieldAI.TANK_MS then
            local elapsedMs = sinceTanksMs
            sinceTanksMs = 0
            local vehicles = getVehicles(outing)
            outing.emptiedLiters = (outing.emptiedLiters or 0) +
                TCFarmerFieldAI.serviceTanks(vehicles, outing.fruitTypeIndex, outing.work)
            local x, _, z
            if vehicles[1] ~= nil then
                x, _, z = getWorldTranslation(vehicles[1].rootNode)
            end
            if x == nil then
                farmersAtWork:finish("its machines are gone")
                return
            end
            TCFarmerFieldAI.updateGoing(outing, x, z)
            if TCFarmerFieldAI.isStuck(outing, x, z, elapsedMs) then
                farmersAtWork:onStopped("stuck")
            end
        end
    end
end

-- Vanilla's word that an AI job's stopped: finished its field, or why not.
function TCFarmerFieldAI.onAIJobStopped(_, aiJob, aiMessage)
    local farmersAtWork = getFarmersAtWork()
    local outing = farmersAtWork ~= nil and farmersAtWork.outing or nil
    if outing == nil or outing.aiJob ~= aiJob then
        return
    end
    outing.aiJob = nil
    if aiMessage ~= nil and aiMessage.isa ~= nil and aiMessage:isa(AIMessageSuccessFinishedJob) then
        farmersAtWork:finish("finished")
        return
    end
    local reason = aiMessage ~= nil and aiMessage.getMessage ~= nil and aiMessage:getMessage(aiJob) or "no reason given"
    farmersAtWork:onStopped("the AI stopped: " .. tostring(reason))
end

function TCFarmerFieldAI.subscribe()
    if not TCFarmerFieldAI.subscribed then
        g_messageCenter:subscribe(MessageType.AI_JOB_STOPPED, TCFarmerFieldAI.onAIJobStopped, TCFarmerFieldAI)
        TCFarmerFieldAI.subscribed = true
    end
end

-- The AI stopped, the machines left standing.
function TCFarmerFieldAI.stop(outing)
    local aiJob = outing.aiJob
    outing.aiJob = nil
    if aiJob ~= nil and aiJob.isRunning then
        g_currentMission.aiSystem:stopJob(aiJob, AIMessageSuccessStoppedByUser.new())
    end
end

-- The AI stopped and the machines gone, their hours home on the fleet
-- (deleteVehicle). What's hitched goes before what drives it.
function TCFarmerFieldAI.remove(outing)
    TCFarmerFieldAI.stop(outing)
    local vehicles = getVehicles(outing)
    for i = #vehicles, 1, -1 do
        TheContractorRepairContracts.deleteVehicle(vehicles[i])
    end
    TCFarmerFieldAI.removeBales(outing)
end

-- 251: a harvester that bales what it picks (cotton) leaves its bales on
-- the field: nobody's, of the crop that's been harvested, on its farmland.
function TCFarmerFieldAI.removeBales(outing)
    local field = outing.work == "harvest" and g_fieldManager:getFieldById(outing.fieldId) or nil
    local farmland = field ~= nil and field.getFarmland ~= nil and field:getFarmland() or nil
    local itemSystem = g_currentMission.itemSystem
    if farmland == nil or outing.fruitTypeIndex == nil or itemSystem == nil then
        return
    end
    local fillTypeIndex = g_fruitTypeManager:getFillTypeIndexByFruitTypeIndex(outing.fruitTypeIndex)
    local bales = {}
    for _, entry in pairs(itemSystem.itemsToSave or {}) do
        local bale = entry.item
        if bale.isa ~= nil and bale:isa(Bale) and bale:getOwnerFarmId() == AccessHandler.EVERYONE and
                bale:getFillType() == fillTypeIndex and not bale:getIsMounted() then
            local x, _, z = getWorldTranslation(bale.nodeId)
            if g_farmlandManager:getFarmlandIdAtWorldPosition(x, z) == farmland.id then
                table.insert(bales, bale)
            end
        end
    end
    for _, bale in ipairs(bales) do
        bale:delete()
    end
end

-- At the map's end.
function TCFarmerFieldAI.reset()
    if TCFarmerFieldAI.subscribed and g_messageCenter ~= nil then
        g_messageCenter:unsubscribeAll(TCFarmerFieldAI)
    end
    TCFarmerFieldAI.subscribed = false
    sinceTanksMs = 0
end

-- Every machine -----------------------------------------------------------------------------------

-- The farmer driving this vehicle (or its root), or nil.
function TCFarmerFieldAI.getFarmerOnVehicle(vehicle)
    local farmersAtWork = getFarmersAtWork()
    if farmersAtWork == nil or farmersAtWork.outing == nil or vehicle == nil then
        return nil
    end
    local root = vehicle.getRootVehicle ~= nil and vehicle:getRootVehicle() or vehicle
    if not farmersAtWork:isVehicleOurs(NetworkUtil.getObjectId(root)) then
        return nil
    end
    return farmersAtWork:getFarmer()
end

-- TCFieldAccess: whether a vehicle's a farmer's at work, on the field it's
-- there for, doing (workAreaType, nil for the AI finding its field) the
-- work it's there to do.
function TCFarmerFieldAI.isWorkAllowed(vehicle, x, z, workAreaType)
    local farmersAtWork = getFarmersAtWork()
    local outing = farmersAtWork ~= nil and farmersAtWork.outing or nil
    if outing == nil or vehicle == nil or not farmersAtWork:isVehicleOurs(NetworkUtil.getObjectId(vehicle)) then
        return false
    end
    if outing.boundary == nil then
        local field = g_fieldManager:getFieldById(outing.fieldId)
        outing.boundary = field ~= nil and TCJoyriderRuts.getFieldBoundary(field) or {}
        outing.workAreaTypes = TCFieldAccess.getWorkAreaTypeSet(outing.work)
    end
    return (workAreaType == nil or outing.workAreaTypes[workAreaType] == true) and #outing.boundary >= 3 and
        TCJoyriderRuts.isPointInside(x, z, outing.boundary)
end

-- Vanilla's helper limit, a farmer at work not counted.
function TCFarmerFieldAI.getAILimitedReached(aiSystem, superFunc)
    if not superFunc(aiSystem) then
        return false
    end
    local farmersAtWork = getFarmersAtWork()
    local ours = 0
    if farmersAtWork ~= nil and farmersAtWork.outing ~= nil then
        for _, vehicle in ipairs(aiSystem.activeJobVehicles or {}) do
            if farmersAtWork:isVehicleOurs(NetworkUtil.getObjectId(vehicle)) then
                ours = ours + 1
            end
        end
    end
    return ours == 0 or g_currentMission.maxNumHirables <= #aiSystem.activeJobVehicles - ours
end

-- With every helper out and a farmer too, vanilla has none left to pick:
-- any of them then.
function TCFarmerFieldAI.getRandomHelper(helperManager, superFunc)
    if #helperManager.availableHelpers == 0 then
        return helperManager:getHelperByIndex(helperManager:getRandomIndex())
    end
    return superFunc(helperManager)
end

if AISystem ~= nil and AISystem.getAILimitedReached ~= nil and not AISystem.tcFarmerFieldHookInstalled then
    AISystem.getAILimitedReached = Utils.overwrittenFunction(AISystem.getAILimitedReached,
        TCFarmerFieldAI.getAILimitedReached)
    AISystem.tcFarmerFieldHookInstalled = true
end
if HelperManager ~= nil and HelperManager.getRandomHelper ~= nil and not HelperManager.tcFarmerFieldHookInstalled then
    HelperManager.getRandomHelper = Utils.overwrittenFunction(HelperManager.getRandomHelper,
        TCFarmerFieldAI.getRandomHelper)
    HelperManager.tcFarmerFieldHookInstalled = true
end
