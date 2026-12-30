-- Tag Place (247): the Jobs tab tags one of a job's places (its field, a
-- pickup, a delivery point, ...) as the in-game map's own Tag Place does,
-- so vanilla draws its marker and distance in the world
-- (FSBaseMission:setMapTargetHotspot). Vanilla has one tag at a time, drops
-- it within 10 m of the place, and never saves it.
--
-- The tag's on a map icon of our own rather than 088's job circle, which
-- can't be clicked on the map, never stays on the minimap's edge and isn't
-- there for a job due later on. The icon is up only while it's the tag.
--
-- Client-side only: which place is tagged is this player's, worked out from
-- job state every machine has, so there's no saving and no events. The job
-- and place are kept by id and key and looked up again every
-- CHECK_INTERVAL_MS (a client's jobs are replaced by fresh copies), which
-- moves the tag with a machine that's moved and drops it once the place is
-- done with.

TCJobTag = {}

TCJobTag.CHECK_INTERVAL_MS = 1000
-- How far (metres) a place moves before the marker's put on it again.
TCJobTag.MOVE_DISTANCE = 3

-- { farmId, jobId, key, hotspot } of the place tagged, or nil.
TCJobTag.current = nil
TCJobTag.accumulatedMs = 0

local function getField(fieldId)
    if fieldId == nil or fieldId == 0 then
        return nil
    end
    return g_fieldManager:getFieldById(fieldId)
end

local function getFieldName(job)
    return TCFieldIds.getName(job.fieldId)
end

-- { x, z } of the silo picked for the job's crop: where it's tipped, or the
-- silo itself if that's not known.
local function getSiloSpot(job, silo)
    local station = silo.spec_silo ~= nil and silo.spec_silo.unloadingStation or nil
    local fillTypeIndex = TCCropSilo.getCropFillType(job:getFruitTypeIndex())
    if station ~= nil and fillTypeIndex ~= nil and TCHaulage ~= nil then
        local x, z = TCHaulage.getDropPosition(station, fillTypeIndex, false, false)
        if x ~= nil then
            return { x = x, z = z }
        end
    end
    if silo.rootNode == nil then
        return nil
    end
    local x, _, z = getWorldTranslation(silo.rootNode)
    return { x = x, z = z }
end

-- The job's places to go to, in the order they're visited: { key (which it
-- is, the same every time), text ("Delivery: Grain Mill"), x, z }. Empty for
-- a job that's over, one posted out to the other companies (204), or a
-- workshop job at the farm's own place.
function TCJobTag.getPlaces(job)
    local places = {}
    if job:isTerminal() or job:isPostedOut() then
        return places
    end
    local function add(key, labelKey, value, spot)
        if spot ~= nil and spot.x ~= nil and spot.z ~= nil then
            table.insert(places, {
                key = key,
                text = string.format(g_i18n:getText("tc_tagPlace_option"), g_i18n:getText(labelKey), value),
                x = spot.x,
                z = spot.z,
            })
        end
    end

    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    if job.workshop ~= nil then
        -- 101, 116: only a machine that's where its customer left it.
        if TheContractorRepairContracts.isBreakdownJob(job) or TheContractorRepairContracts.isFavourJob(job) then
            local vehicle = TheContractorRepairContracts.getVehicle(job)
            if vehicle ~= nil and vehicle.rootNode ~= nil then
                local x, _, z = getWorldTranslation(vehicle.rootNode)
                add("machine", "tc_jobDetails_machine", job:getLocationText(), { x = x, z = z })
            end
        end
    elseif job.spill ~= nil then
        add("site", "tc_jobDetails_field", getFieldName(job), job.spill)
    elseif job.dumpSite ~= nil then
        add("site", "tc_jobDetails_field", getFieldName(job), job.dumpSite)
    elseif job.yardDelivery ~= nil and job.yardDelivery.collect then
        -- 279: bales the farm's bought.
        add("pickup", "tc_tagPlace_pickup", job:getLocationText(), TheContractorYardBales.getSpot(job))
    elseif job.yardDelivery ~= nil then
        add("drop", "tc_jobDetails_delivery", job:getLocationText(), TheContractorYardBales.getSpot(job))
    elseif job.yardHaul ~= nil then
        add("pickup", "tc_tagPlace_pickup", job:getLocationText(), TheContractorYardHaul.getSpot(job))
    elseif job.yardPallets ~= nil then
        add("pickup", "tc_tagPlace_pickup", job:getLocationText(), TheContractorYardPallets.getSpot(job))
    elseif job.yardAnimals ~= nil then
        -- 254: the trailer and the dealer, then where the trailer goes back.
        local trailer, dealer, back = TheContractorYardAnimals.getSpots(job)
        add("pickup", "tc_tagPlace_pickup", job:getLocationText(), trailer)
        add("dealer", "tc_jobDetails_delivery", g_i18n:getText("tc_yardAnimals_dealer"), dealer)
        add("return", "tc_yardAnimals_returnLabel", job:getLocationText(), back)
    elseif job.transport ~= nil then
        -- 271: the new machine (the shop until it's out) and the farmer's
        -- yard, 272: the old one and the shop.
        local spots, half = TheContractorTransport.getSpots(job), TheContractorTransport.HALF
        local function getPickupKey(which)
            local isBoth = job.transport.kind == TheContractorTransport.KIND.MACHINE_EXCHANGE
            return isBoth and TheContractorTransport.getLabelKey(job.transport, which) or "tc_tagPlace_pickup"
        end
        if spots.newMachine ~= nil then
            add("pickup", getPickupKey(half.NEW), TheContractorTransport.getHalfTitle(job.transport, half.NEW),
                spots.newMachine)
            add("drop", "tc_jobDetails_delivery", job:getLocationText(), spots.yard)
        end
        if spots.materials ~= nil then
            -- 273: the farmer's building materials (the shop until they're
            -- picked up).
            add("pickup", "tc_tagPlace_pickup", g_i18n:getText("tc_materialDelivery_label"), spots.materials)
            add("drop", "tc_jobDetails_delivery", job:getLocationText(), spots.yard)
        end
        if spots.oldMachine ~= nil then
            add("oldPickup", getPickupKey(half.OLD), TheContractorTransport.getHalfTitle(job.transport, half.OLD),
                spots.oldMachine)
            add("shop", "tc_jobDetails_delivery", g_i18n:getText("tc_machineDelivery_shop"), spots.shop)
        end
    elseif job.refuel ~= nil then
        add("machine", "tc_jobDetails_machine", job:getLocationText(), TheContractorEmergencyRefuel.getSpot(job))
    elseif job.lotInspection ~= nil then
        add("machine", "tc_jobDetails_machine", job:getLocationText(), TCLotInspections.getSpot(job))
    elseif job.verge ~= nil then
        add("site", "tc_jobDetails_place", job:getLocationText(), TheContractorRoadsideVerges.getSpot(job))
    elseif jobDef ~= nil and jobDef.offField then
        -- 107: the only other work that's off its field.
        for _, spot in ipairs(TheContractorFallenTree.getJobSpots(job)) do
            local text = string.format(g_i18n:getText("tc_tagPlace_tree"), spot.index)
            table.insert(places, { key = "tree_" .. spot.index, text = text, x = spot.x, z = spot.z })
        end
    else
        local field = getField(job.fieldId)
        if field ~= nil then
            local x, z = field:getIndicatorPosition()
            add("field", "tc_jobDetails_field", field:getName(), { x = x, z = z })
        end
    end

    -- 230: the farmer's bunker.
    if job.silage ~= nil then
        add("bunker", "tc_silage_bunkerLabel", job:getCustomerName() or "?", TheContractorSilage.getSpot(job))
    end
    add("delivery", "tc_jobDetails_delivery", job.deliveryStationName, TCJobHotspots.getPendingDropSpot(job))
    -- 203: the silo picked for a player farm's own crop.
    local silo = TCCropSilo.getJobSilo(job)
    if silo ~= nil then
        add("silo", "tc_jobDetails_silo", TCCropSilo.getName(silo), getSiloSpot(job, silo))
    end
    return places
end

function TCJobTag.getPlace(job, key)
    for _, place in ipairs(TCJobTag.getPlaces(job)) do
        if place.key == key then
            return place
        end
    end
    return nil
end

local function isTarget(tag)
    return tag ~= nil and g_currentMission.currentMapTargetHotspot == tag.hotspot
end

-- Whether the job's place (any of them, with no key) is the tag now.
function TCJobTag.isTagged(job, key)
    local tag = TCJobTag.current
    return isTarget(tag) and tag.farmId == job.farmId and tag.jobId == job.id and (key == nil or tag.key == key)
end

-- Tags the job's place, instead of whatever's tagged now.
function TCJobTag.tag(job, key)
    local place = TCJobTag.getPlace(job, key)
    if place == nil or g_currentMission.hud == nil or PlaceableHotspot == nil then
        return
    end
    TCJobTag.clear()
    local hotspot = PlaceableHotspot.new()
    hotspot:setName(place.text)
    hotspot:createIcon()
    hotspot:setPlaceableType(PlaceableHotspot.TYPE.EXCLAMATION_MARK)
    hotspot:setWorldPosition(place.x, place.z)
    g_currentMission:addMapHotspot(hotspot)
    TCJobTag.current = { farmId = job.farmId, jobId = job.id, key = key, hotspot = hotspot }
    g_currentMission:setMapTargetHotspot(hotspot)
end

-- Untags our place and takes its icon down. A tag of the player's own on
-- something else is left alone.
function TCJobTag.clear()
    local tag = TCJobTag.current
    if tag == nil then
        return
    end
    TCJobTag.current = nil
    if g_currentMission ~= nil and g_currentMission.hud ~= nil then
        -- Vanilla untags a hotspot as it's removed.
        g_currentMission:removeMapHotspot(tag.hotspot)
    end
    tag.hotspot:delete()
end

function TCJobTag.update(dt)
    if TCJobTag.current == nil then
        return
    end
    TCJobTag.accumulatedMs = TCJobTag.accumulatedMs + dt
    if TCJobTag.accumulatedMs < TCJobTag.CHECK_INTERVAL_MS then
        return
    end
    TCJobTag.accumulatedMs = 0
    TCJobTag.refresh()
end

-- Follows the tagged place, or drops it: reached, untagged on the map,
-- something else tagged, or the place done with.
function TCJobTag.refresh()
    local tag = TCJobTag.current
    if tag == nil then
        return
    end
    local tc = g_currentMission.TheContractor
    local job = tag.farmId == g_currentMission:getFarmId() and tc.Jobs:getJob(tag.farmId, tag.jobId) or nil
    local place = job ~= nil and TCJobTag.getPlace(job, tag.key) or nil
    if place == nil and isTarget(tag) then
        g_currentMission:setMapTargetHotspot(nil)
    end
    if not isTarget(tag) then
        -- The map page may have the icon selected, to tag it again: it goes
        -- once the menu's closed.
        if not g_gui:getIsGuiVisible() then
            TCJobTag.clear()
        end
        return
    end
    local x, z = tag.hotspot:getWorldPosition()
    if MathUtil.vector2Length(place.x - x, place.z - z) > TCJobTag.MOVE_DISTANCE then
        tag.hotspot:setWorldPosition(place.x, place.z)
        -- The marker in the world only reads the position as it's tagged.
        g_currentMission:setMapTargetHotspot(tag.hotspot)
    end
end

-- loadMap and deleteMap: no tag carried between savegames.
function TCJobTag.reset()
    TCJobTag.clear()
    TCJobTag.accumulatedMs = 0
end
