-- 247: Tag Place on the Jobs tab - which places each kind of job offers,
-- and the tag following its place, or going when it's done with.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    TheContractorJobGeneration = { getFruitTypeIndexByName = function() return 1 end, JOB_TYPES = {
        harvest = {}, silage = { fillsBunker = true }, yardHaul = { offField = true },
        fallenTree = { offField = true },
    } }
    world:load("src/business/Job.lua")
    world:load("src/util/TCJobHotspots.lua")
    world:load("src/util/TCJobTag.lua")
    TCJobTag.current, TCJobTag.accumulatedMs = nil, 0
    TCHaulage = {
        getDeliverySpot = function(job) return job.deliverySpot end,
        getDropPosition = function() return 70, 71 end,
    }
    TCCropSilo = {
        getJobSilo = function(job) return job.silo end,
        getName = function() return "Silo" end,
        getCropFillType = function() return 1 end,
    }
    MathUtil = MathUtil or {}
    MathUtil.vector2Length = function(x, z) return math.sqrt(x * x + z * z) end

    g_fieldManager = {
        getFieldById = function(_, fieldId)
            return {
                getName = function() return tostring(fieldId) end,
                getIndicatorPosition = function() return fieldId * 100, 5 end,
            }
        end,
    }
    world.guiVisible = false
    g_gui = { getIsGuiVisible = function() return world.guiVisible end }

    -- Vanilla's icon and its one tag, dropped with its icon.
    PlaceableHotspot = { TYPE = { EXCLAMATION_MARK = 1 } }
    function PlaceableHotspot.new()
        local hotspot = {}
        function hotspot:setName(name) self.name = name end
        function hotspot:createIcon() end
        function hotspot:setPlaceableType() end
        function hotspot:setWorldPosition(x, z) self.x, self.z = x, z end
        function hotspot:getWorldPosition() return self.x, self.z end
        function hotspot:delete() self.deleted = true end
        return hotspot
    end
    world.shown, world.timesTagged = {}, 0
    local mission = g_currentMission
    mission.hud = {}
    mission.currentMapTargetHotspot = nil
    function mission:addMapHotspot(hotspot) world.shown[hotspot] = true end
    function mission:setMapTargetHotspot(hotspot)
        self.currentMapTargetHotspot = hotspot
        if hotspot ~= nil then
            world.timesTagged = world.timesTagged + 1
        end
    end
    function mission:removeMapHotspot(hotspot)
        world.shown[hotspot] = nil
        if self.currentMapTargetHotspot == hotspot then
            self:setMapTargetHotspot(nil)
        end
    end

    world.jobs = {}
    mission.TheContractor.Jobs = {
        getJob = function(_, farmId, jobId)
            for _, job in ipairs(world.jobs) do
                if job.farmId == farmId and job.id == jobId then
                    return job
                end
            end
            return nil
        end,
    }
    function world:addJob(jobType, fieldId)
        local job = TheContractorJob.new(#self.jobs + 1, 1, jobType, fieldId, 1, 1, 1, 1000)
        job.state = TheContractorJob.STATE.ACCEPTED
        table.insert(self.jobs, job)
        return job
    end
    return world
end

local function getKeys(job)
    local keys = {}
    for _, place in ipairs(TCJobTag.getPlaces(job)) do
        table.insert(keys, place.key)
    end
    return table.concat(keys, ",")
end

local function addDelivery(job)
    job.includesHaulage = true
    job.deliveryStationName = "Market"
    job.deliverySpot = { x = 40, z = -12 }
    job.requiredLiters, job.deliveredLiters = 5000, 0
end

test("a job's field, whenever it's due, until it's over", function()
    local world = setup()
    local job = world:addJob("harvest", 3)
    assertEquals(getKeys(job), "field")
    assertEquals(TCJobTag.getPlaces(job)[1].x, 300)
    job.state = TheContractorJob.STATE.COMPLETED
    assertEquals(getKeys(job), "")
end)

test("a delivery the player makes has its drop point too, until it's in", function()
    local world = setup()
    local job = world:addJob("harvest", 3)
    addDelivery(job)
    assertEquals(getKeys(job), "field,delivery")
    assertEquals(TCJobTag.getPlace(job, "delivery").z, -12)
    job.assignedWorkerId = 4
    assertEquals(getKeys(job), "field", "a hired crew delivers it")
    job.assignedWorkerId = nil
    job.deliveredLiters = 5000
    assertEquals(getKeys(job), "field", "delivered")
end)

test("a farmer's load has its pickup, not the field that names it", function()
    local world = setup()
    TheContractorYardHaul = { getSpot = function() return { x = 1, z = 2 } end }
    local job = world:addJob("yardHaul", 3)
    job.yardHaul = {}
    addDelivery(job)
    assertEquals(getKeys(job), "pickup,delivery")
end)

test("silage has its bunker, an own harvest its silo", function()
    local world = setup()
    TheContractorSilage = { getSpot = function() return { x = 9, z = 9 } end }
    local silage = world:addJob("silage", 2)
    silage.silage = {}
    assertEquals(getKeys(silage), "field,bunker")

    local own = world:addJob("harvest", 4)
    own.silo = { spec_silo = { unloadingStation = {} } }
    assertEquals(getKeys(own), "field,silo")
    assertEquals(TCJobTag.getPlace(own, "silo").x, 70)
end)

test("each fallen tree still down is a place", function()
    local world = setup()
    TheContractorFallenTree = { getJobSpots = function()
        return { { x = 1, z = 1, index = 1 }, { x = 5, z = 5, index = 3 } }
    end }
    assertEquals(getKeys(world:addJob("fallenTree", 2)), "tree_1,tree_3")
end)

test("a workshop job has a place only when the machine's out with its customer", function()
    local world = setup()
    local machine = { rootNode = 55 }
    getWorldTranslation = function() return 7, 0, 8 end
    TheContractorRepairContracts = {
        isBreakdownJob = function(job) return job.workshop.isOut == true end,
        isFavourJob = function() return false end,
        getVehicle = function() return machine end,
    }
    local job = world:addJob("harvest", 0)
    job.workshop = { vehicleName = "Tractor" }
    assertEquals(getKeys(job), "")
    job.workshop.isOut = true
    assertEquals(getKeys(job), "machine")
end)

test("tagging another place takes the first one's icon down", function()
    local world = setup()
    local job = world:addJob("harvest", 3)
    addDelivery(job)
    TCJobTag.tag(job, "field")
    local first = g_currentMission.currentMapTargetHotspot
    assertTrue(world.shown[first])
    assertTrue(TCJobTag.isTagged(job, "field"))
    TCJobTag.tag(job, "delivery")
    assertTrue(first.deleted)
    assertEquals(world.shown[first], nil)
    assertTrue(TCJobTag.isTagged(job, "delivery"))
    assertTrue(not TCJobTag.isTagged(job, "field"))
    TCJobTag.clear()
    assertEquals(g_currentMission.currentMapTargetHotspot, nil)
    assertEquals(next(world.shown), nil)
end)

test("the tag follows its place, and goes with it, on a fresh copy of the job", function()
    local world = setup()
    local job = world:addJob("harvest", 3)
    addDelivery(job)
    TCJobTag.tag(job, "delivery")
    TCJobTag.refresh()
    assertEquals(world.timesTagged, 1, "not moved")

    local copy = world:addJob("harvest", 3)
    addDelivery(copy)
    copy.id, copy.deliverySpot = job.id, { x = 90, z = 90 }
    world.jobs = { copy }
    TCJobTag.update(TCJobTag.CHECK_INTERVAL_MS)
    assertEquals(g_currentMission.currentMapTargetHotspot.x, 90)
    assertEquals(world.timesTagged, 2, "the marker's put there again")

    copy.deliveredLiters = 5000
    TCJobTag.refresh()
    assertEquals(g_currentMission.currentMapTargetHotspot, nil)
    assertEquals(TCJobTag.current, nil)
    assertEquals(next(world.shown), nil)
end)

test("reached or untagged on the map, the icon goes once the menu's closed", function()
    local world = setup()
    local job = world:addJob("harvest", 3)
    TCJobTag.tag(job, "field")
    local hotspot = g_currentMission.currentMapTargetHotspot
    world.guiVisible = true
    g_currentMission:setMapTargetHotspot(nil)
    TCJobTag.refresh()
    assertTrue(world.shown[hotspot], "still there to tag again")
    assertTrue(not TCJobTag.isTagged(job))
    world.guiVisible = false
    TCJobTag.refresh()
    assertEquals(world.shown[hotspot], nil)
end)

test("a tag the player puts on something else is left alone", function()
    local world = setup()
    local job = world:addJob("harvest", 3)
    TCJobTag.tag(job, "field")
    local other = {}
    g_currentMission:setMapTargetHotspot(other)
    TCJobTag.refresh()
    assertEquals(TCJobTag.current, nil)
    assertEquals(g_currentMission.currentMapTargetHotspot, other)
end)
