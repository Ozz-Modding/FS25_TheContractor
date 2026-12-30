-- Job map markers (088): the field of every job the local player's farm
-- has allocated or has in progress, and of every accepted one that's due
-- this month, gets vanilla's flashing contract circle on the map, as an
-- accepted vanilla contract does. "Due this month" is a deadlineDay
-- (absolute, so a job due in the same month next year doesn't count) no
-- later than the month's last day. Anything past its deadline has already
-- been missed at the day change, so that's everything due between today
-- and the end of the month.
--
-- The marker is vanilla's own AbstractFieldMissionHotspot (a 50 m red
-- circle at the field's name indicator, pulsing with the map's blink
-- alpha), which nothing else uses with vanilla contracts disabled.
--
-- Client-side and visual only: every machine works its markers out from
-- the job state it already has (deadlineDay is streamed with the job), so
-- there's no saving and no events. Job state changes along many paths
-- (a quote, allocation, completion, missing, a client's snapshots), so
-- rather than hooking each one this re-reads the jobs every
-- CHECK_INTERVAL_MS and adds or removes markers to match. One marker per
-- field, however many jobs are due on it.
--
-- 101: a field breakdown (a customer's machine to fix on the spot) gets the
-- same circle, smaller, on the machine itself while it's on offer or taken
-- on, following it if it's moved. One per job. 106: a spilt crop's job gets
-- one on the spill, not its field, and 107's fallen trees one on each
-- tree's road until that road's clear. 124: bales to a farmer's yard get
-- one just covering the drop area, 126's load to sell one on the
-- farmer's trailer, following it, and 127's refuel one on the machine run
-- dry. 176: a job the player delivers themselves gets one on its drop
-- point (TCHaulage.getDeliverySpot: the unload trigger that takes the
-- load, not the station's own map icon, which can be at another of its
-- unloading points) while it's marked and the delivery isn't done. 075: a
-- fly-tipped pile gets one on its dump site (job.dumpSite) from its offer
-- until the job's over, instead of its field's (a pile from before the
-- site was kept still has its field's).
-- 222: a roadside verge job gets one on the middle of its nearest verge
-- section still to cut (the map draws the verges themselves, TCVergeMap).
-- 230: a silage job keeps its field's circle and gets a second on the
-- farmer's bunker (keyed "<jobId>_bunker"), marked whenever the field is.
-- Every circle is coloured by this machine's mapCircleColour setting
-- (vanilla's circle overlay keeps a colour set on it; its render only
-- changes the alpha).

TCJobHotspots = {}

TCJobHotspots.CHECK_INTERVAL_MS = 1000

TCJobHotspots.hotspotsByFieldId = {}
TCJobHotspots.machineHotspotsByJobId = {}
TCJobHotspots.accumulatedMs = 0

-- 101: a breakdown's circle (metres), tighter than a field's. Vanilla's
-- "radius" is the circle's width. A spot can set its own (124's drop area).
TCJobHotspots.MACHINE_RADIUS = 25
-- 176: a drop point's circle, just around the trigger.
TCJobHotspots.DELIVERY_RADIUS = 15

-- The mapCircleColour setting's colours (TheContractorSettings.MAP_CIRCLE_COLOURS'
-- keys), in the overlay's linear RGB. Red is vanilla's contract circle's.
TCJobHotspots.COLOURS = {
    red = { 0.5089, 0.016, 0.016 },
    blue = { 0.01, 0.12, 0.75 },
    green = { 0.02, 0.40, 0.03 },
    yellow = { 0.85, 0.65, 0.0 },
    orange = { 0.85, 0.22, 0.0 },
    purple = { 0.32, 0.04, 0.58 },
    white = { 0.85, 0.85, 0.85 },
}

-- The colour the setting picks (red without the settings).
function TCJobHotspots.getColour()
    local key = TheContractorSettings ~= nil and TheContractorSettings.getMapCircleColour ~= nil and
        TheContractorSettings.getMapCircleColour() or "red"
    return TCJobHotspots.COLOURS[key] or TCJobHotspots.COLOURS.red
end

function TCJobHotspots.applyColour(hotspot)
    if hotspot.circle ~= nil and hotspot.circle.setColor ~= nil then
        local colour = TCJobHotspots.getColour()
        hotspot.circle:setColor(colour[1], colour[2], colour[3], 1)
    end
end

-- The setting changed: every circle on the map now.
function TCJobHotspots.applyColourToAll()
    for _, hotspot in pairs(TCJobHotspots.hotspotsByFieldId) do
        TCJobHotspots.applyColour(hotspot)
    end
    for _, hotspot in pairs(TCJobHotspots.machineHotspotsByJobId) do
        TCJobHotspots.applyColour(hotspot)
    end
end

local function isTakenOn(state)
    return state == TheContractorJob.STATE.ACCEPTED or state == TheContractorJob.STATE.ALLOCATED or
        state == TheContractorJob.STATE.IN_PROGRESS
end

-- The absolute (monotonic) day of the current month's last day.
function TCJobHotspots.getLastDayOfMonth()
    local environment = g_currentMission.environment
    return environment.currentMonotonicDay + environment.daysPerPeriod - environment.currentDayInPeriod
end

-- Allocated or in progress is always marked, whenever it's due: someone's
-- on it. Just accepted is marked once it's due this month. 204: never a job
-- posted out to the other companies: it's not this farm's to work.
function TCJobHotspots.isMarked(job, lastDayOfMonth)
    if job.isPostedOut ~= nil and job:isPostedOut() then
        return false
    end
    if job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS then
        return true
    end
    return job.state == TheContractorJob.STATE.ACCEPTED and job.deadlineDay ~= nil and
        job.deadlineDay <= lastDayOfMonth
end

-- fieldId -> true for every field with a marked job of the farm's.
function TCJobHotspots.getMarkedFieldIds(farmId)
    local fieldIds = {}
    local tc = g_currentMission.TheContractor
    if farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID or tc == nil or tc.Jobs == nil or
        g_currentMission.environment == nil then
        return fieldIds
    end

    local lastDayOfMonth = TCJobHotspots.getLastDayOfMonth()
    for _, job in ipairs(tc.Jobs:getAllJobs(farmId)) do
        -- 100: a workshop job (field 0) has no field to mark. 106: a spill's
        -- is marked where it lies (getSpotPositions), as is 107's fallen
        -- tree (offField), and 075's pile on its dump site.
        local jobDef = TheContractorJobGeneration ~= nil and TheContractorJobGeneration.JOB_TYPES[job.jobType] or nil
        if job.fieldId ~= nil and job.fieldId ~= 0 and job.spill == nil and job.dumpSite == nil and
                not (jobDef ~= nil and jobDef.offField) and TCJobHotspots.isMarked(job, lastDayOfMonth) then
            fieldIds[job.fieldId] = true
        end
    end
    return fieldIds
end

function TCJobHotspots.update(dt)
    TCJobHotspots.accumulatedMs = TCJobHotspots.accumulatedMs + dt
    if TCJobHotspots.accumulatedMs < TCJobHotspots.CHECK_INTERVAL_MS then
        return
    end
    TCJobHotspots.accumulatedMs = 0
    TCJobHotspots.refresh()
end

-- 101: jobId -> machine for each of the farm's breakdowns that's on offer
-- or taken on and whose machine is there.
function TCJobHotspots.getBreakdownMachines(farmId)
    local machines = {}
    local tc = g_currentMission.TheContractor
    if TheContractorRepairContracts == nil or farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID or
            tc == nil or tc.Jobs == nil then
        return machines
    end
    for _, job in ipairs(tc.Jobs:getAllJobs(farmId)) do
        local state = job.state
        -- 116: and each favour's, wherever the farmer's machine stands.
        if (TheContractorRepairContracts.isBreakdownJob(job) or TheContractorRepairContracts.isFavourJob(job)) and
                (state == TheContractorJob.STATE.OFFERED or state == TheContractorJob.STATE.ACCEPTED) then
            local vehicle = TheContractorRepairContracts.getVehicle(job)
            if vehicle ~= nil and vehicle.rootNode ~= nil then
                machines[job.id] = vehicle
            end
        end
    end
    return machines
end

-- jobId -> { x, z, radius? } for each circle that isn't a field's: 101's
-- breakdowns (on the machine), 106's spills (on the spill, while it's taken on),
-- 124's drop areas, 126's trailers and 127's machines run dry (likewise),
-- 152's auction lots to inspect, and 075's dump sites (from the offer).
-- 107's fallen trees have one per tree still on its road, keyed
-- "<jobId>_<n>". 176's drop points are keyed "<jobId>_delivery", 230's
-- bunkers "<jobId>_bunker", 254's animal dealers "<jobId>_dealer",
-- 271's areas in a yard "<jobId>_yard" and at the shop "<jobId>_shop", with
-- an exchange's old machine "<jobId>_old", and 279's bought bales
-- "bales_<collection id>".
function TCJobHotspots.getSpotPositions(farmId)
    local positions = {}
    for jobId, vehicle in pairs(TCJobHotspots.getBreakdownMachines(farmId)) do
        local x, _, z = getWorldTranslation(vehicle.rootNode)
        positions[jobId] = { x = x, z = z }
    end
    local tc = g_currentMission.TheContractor
    if farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID or tc == nil or tc.Jobs == nil then
        return positions
    end
    local lastDayOfMonth = g_currentMission.environment ~= nil and TCJobHotspots.getLastDayOfMonth() or nil
    for _, job in ipairs(tc.Jobs:getAllJobs(farmId)) do
        local dropSpot = lastDayOfMonth ~= nil and TCJobHotspots.getDropSpot(job, lastDayOfMonth) or nil
        if dropSpot ~= nil then
            positions[job.id .. "_delivery"] = dropSpot
        end
        -- 230: the farmer's bunker, whenever its field is marked, so the two
        -- come and go together.
        if job.silage ~= nil and lastDayOfMonth ~= nil and TCJobHotspots.isMarked(job, lastDayOfMonth) then
            positions[job.id .. "_bunker"] = TheContractorSilage.getSpot(job)
        end
        if job.spill ~= nil and isTakenOn(job.state) then
            positions[job.id] = { x = job.spill.x, z = job.spill.z }
        elseif job.yardDelivery ~= nil and not job.yardDelivery.collect then
            -- 124: on the farmer's drop area.
            positions[job.id] = TheContractorYardBales.getSpot(job)
        elseif job.yardHaul ~= nil then
            -- 126: on the farmer's trailer.
            positions[job.id] = TheContractorYardHaul.getSpot(job)
        elseif job.yardPallets ~= nil then
            -- 237: on the farmer's pallets.
            positions[job.id] = TheContractorYardPallets.getSpot(job)
        elseif job.yardAnimals ~= nil then
            -- 254: on the farmer's livestock trailer and the animal dealer,
            -- then where the trailer goes back.
            local trailer, dealer, back = TheContractorYardAnimals.getSpots(job)
            positions[job.id] = trailer or back
            positions[job.id .. "_dealer"] = dealer
        elseif job.transport ~= nil then
            -- 271: on the farmer's machines, and where they're to be left (273:
            -- or their building materials).
            local spots = TheContractorTransport.getSpots(job)
            positions[job.id] = spots.newMachine or spots.oldMachine or spots.materials
            positions[job.id .. "_old"] = spots.newMachine ~= nil and spots.oldMachine or nil
            positions[job.id .. "_yard"] = spots.yard
            positions[job.id .. "_shop"] = spots.shop
        elseif job.refuel ~= nil then
            -- 127: on the farmer's machine run dry.
            positions[job.id] = TheContractorEmergencyRefuel.getSpot(job)
        elseif job.lotInspection ~= nil then
            -- 152: on the auction lot to inspect.
            positions[job.id] = TCLotInspections.getSpot(job)
        elseif job.verge ~= nil then
            -- 222: on the nearest verge section still to cut, while it's on
            -- offer or taken on (the map draws the verges themselves,
            -- TCVergeMap).
            positions[job.id] = TheContractorRoadsideVerges.getSpot(job)
        elseif job.dumpSite ~= nil then
            -- 075: on the fly-tipped pile, while it's on offer or taken on.
            if not job:isTerminal() then
                positions[job.id] = { x = job.dumpSite.x, z = job.dumpSite.z }
            end
        elseif isTakenOn(job.state) and TheContractorFallenTree ~= nil then
            -- 107: on each fallen tree.
            for _, spot in ipairs(TheContractorFallenTree.getJobSpots(job)) do
                positions[job.id .. "_" .. spot.index] = spot
            end
        end
    end
    -- 279: where bales the farm's bought are lying, job or no job.
    if tc.BaleSales ~= nil then
        for key, collection in pairs(tc.BaleSales:getMarkedCollections(farmId)) do
            positions[key] = { x = collection.x, z = collection.z,
                radius = math.sqrt(collection.width ^ 2 + collection.length ^ 2) }
        end
    end
    return positions
end

-- 176: the job's drop point circle, or nil: a delivery the farm's player
-- makes (needsPlayerDelivery) that isn't done yet, on a job marked as its
-- field would be (isMarked).
function TCJobHotspots.getDropSpot(job, lastDayOfMonth)
    if not TCJobHotspots.isMarked(job, lastDayOfMonth) then
        return nil
    end
    return TCJobHotspots.getPendingDropSpot(job)
end

-- 176, 247: the drop point of a delivery the farm's player makes that isn't
-- done yet, whenever the job's due, or nil.
function TCJobHotspots.getPendingDropSpot(job)
    if TCHaulage == nil or job.deliveryStationName == nil or not job:needsPlayerDelivery() then
        return nil
    end
    if job.requiredLiters ~= nil and job.requiredLiters > 0 and job.deliveredLiters ~= nil and
            job.deliveredLiters >= job.requiredLiters then
        return nil
    end
    local spot = TCHaulage.getDeliverySpot(job)
    if spot == nil then
        return nil
    end
    return { x = spot.x, z = spot.z, radius = TCJobHotspots.DELIVERY_RADIUS }
end

function TCJobHotspots.refreshMachines()
    local wanted = TCJobHotspots.getSpotPositions(g_currentMission:getFarmId())
    for jobId in pairs(TCJobHotspots.machineHotspotsByJobId) do
        if wanted[jobId] == nil then
            TCJobHotspots.removeMachineHotspot(jobId)
        end
    end
    for jobId, position in pairs(wanted) do
        local hotspot = TCJobHotspots.machineHotspotsByJobId[jobId]
        if hotspot == nil then
            hotspot = AbstractFieldMissionHotspot.new()
            TCJobHotspots.applyColour(hotspot)
            g_currentMission:addMapHotspot(hotspot)
            TCJobHotspots.machineHotspotsByJobId[jobId] = hotspot
        end
        hotspot:setWorldRadius(position.radius or TCJobHotspots.MACHINE_RADIUS)
        hotspot:setWorldPosition(position.x, position.z)
    end
end

function TCJobHotspots.removeMachineHotspot(jobId)
    local hotspot = TCJobHotspots.machineHotspotsByJobId[jobId]
    if hotspot == nil then
        return
    end
    TCJobHotspots.machineHotspotsByJobId[jobId] = nil
    if g_currentMission ~= nil and g_currentMission.removeMapHotspot ~= nil and g_currentMission.hud ~= nil then
        g_currentMission:removeMapHotspot(hotspot)
    end
    hotspot:delete()
end

-- Adds and removes markers to match the local farm's jobs now.
function TCJobHotspots.refresh()
    if AbstractFieldMissionHotspot == nil or g_currentMission.addMapHotspot == nil then
        return
    end

    TCJobHotspots.refreshMachines()

    local wanted = TCJobHotspots.getMarkedFieldIds(g_currentMission:getFarmId())

    for fieldId in pairs(TCJobHotspots.hotspotsByFieldId) do
        if not wanted[fieldId] then
            TCJobHotspots.removeHotspot(fieldId)
        end
    end

    for fieldId in pairs(wanted) do
        if TCJobHotspots.hotspotsByFieldId[fieldId] == nil then
            local field = g_fieldManager:getFieldById(fieldId)
            if field ~= nil then
                local hotspot = AbstractFieldMissionHotspot.new()
                hotspot:setField(field)
                TCJobHotspots.applyColour(hotspot)
                g_currentMission:addMapHotspot(hotspot)
                TCJobHotspots.hotspotsByFieldId[fieldId] = hotspot
            end
        end
    end
end

function TCJobHotspots.removeHotspot(fieldId)
    local hotspot = TCJobHotspots.hotspotsByFieldId[fieldId]
    if hotspot == nil then
        return
    end
    TCJobHotspots.hotspotsByFieldId[fieldId] = nil
    if g_currentMission ~= nil and g_currentMission.removeMapHotspot ~= nil and g_currentMission.hud ~= nil then
        g_currentMission:removeMapHotspot(hotspot)
    end
    hotspot:delete()
end

-- loadMap and deleteMap: no markers carried between savegames.
function TCJobHotspots.reset()
    for fieldId in pairs(TCJobHotspots.hotspotsByFieldId) do
        TCJobHotspots.removeHotspot(fieldId)
    end
    TCJobHotspots.hotspotsByFieldId = {}
    for jobId in pairs(TCJobHotspots.machineHotspotsByJobId) do
        TCJobHotspots.removeMachineHotspot(jobId)
    end
    TCJobHotspots.machineHotspotsByJobId = {}
    TCJobHotspots.accumulatedMs = 0
end
