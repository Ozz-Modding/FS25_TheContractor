-- 088: the flashing map marker on the field of every job the local farm has
-- allocated or in progress, or accepted and due this month - which jobs get one, one per field,
-- markers coming and going as jobs move on and the month turns, and
-- nothing for other farms or a spectator.

local function setup()
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    TheContractorJobGeneration = { JOB_TYPES = {} }
    FarmManager.SPECTATOR_FARM_ID = 0
    world:load("src/business/Job.lua")
    world:load("src/util/TCJobHotspots.lua")
    TCJobHotspots.reset()

    -- Day 22 of a 10-day month on day 5, so the month ends on day 27.
    g_currentMission.environment = { currentMonotonicDay = 22, daysPerPeriod = 10, currentDayInPeriod = 5 }

    world.fields = {}
    g_fieldManager = {
        getFieldById = function(_, fieldId)
            return world.fields[fieldId]
        end,
    }
    for fieldId = 1, 5 do
        world.fields[fieldId] = { id = fieldId }
    end

    -- Vanilla's contract circle, recording the field it was put on.
    world.shown = {}
    AbstractFieldMissionHotspot = {
        new = function()
            local hotspot = {}
            function hotspot:setField(field) self.field = field end
            function hotspot:setWorldRadius(radius) self.radius = radius end
            function hotspot:setWorldPosition(x, z) self.x, self.z = x, z end
            function hotspot:delete() self.deleted = true end
            return hotspot
        end,
    }
    g_currentMission.hud = {}
    function g_currentMission:addMapHotspot(hotspot)
        world.shown[hotspot] = true
    end
    function g_currentMission:removeMapHotspot(hotspot)
        world.shown[hotspot] = nil
    end

    world.jobs = {}
    g_currentMission.TheContractor.Jobs = {
        getAllJobs = function(_, farmId)
            local result = {}
            for _, job in ipairs(world.jobs) do
                if job.farmId == farmId then
                    table.insert(result, job)
                end
            end
            return result
        end,
    }

    -- def: { fieldId, deadlineDay, state, farmId }
    function world:addJob(def)
        local job = TheContractorJob.new(#self.jobs + 1, def.farmId or 1, "cultivate", def.fieldId or 1, 3, 1, 1, 1000)
        job.state = def.state or TheContractorJob.STATE.ACCEPTED
        job.deadlineDay = def.deadlineDay or 25
        table.insert(self.jobs, job)
        return job
    end

    -- fieldId -> true for every field with a marker on the map.
    function world:markedFields()
        local fieldIds, count = {}, 0
        for hotspot in pairs(self.shown) do
            fieldIds[hotspot.field.id] = true
            count = count + 1
        end
        return fieldIds, count
    end

    return world
end

test("a taken-on job due this month is marked, offers and finished jobs aren't", function()
    local world = setup()
    world:addJob({ fieldId = 1, state = TheContractorJob.STATE.ACCEPTED })
    world:addJob({ fieldId = 2, state = TheContractorJob.STATE.ALLOCATED })
    world:addJob({ fieldId = 3, state = TheContractorJob.STATE.IN_PROGRESS })
    world:addJob({ fieldId = 4, state = TheContractorJob.STATE.OFFERED })
    world:addJob({ fieldId = 5, state = TheContractorJob.STATE.COMPLETED })
    TCJobHotspots.refresh()

    local marked, count = world:markedFields()
    assertTrue(marked[1] and marked[2] and marked[3], "accepted, allocated and in progress")
    assertEquals(count, 3, "markers")
end)

test("an allocated or in-progress job is marked whenever it's due", function()
    local world = setup()
    world:addJob({ fieldId = 1, deadlineDay = 28, state = TheContractorJob.STATE.ALLOCATED })
    world:addJob({ fieldId = 2, deadlineDay = 22 + 120, state = TheContractorJob.STATE.IN_PROGRESS })
    world:addJob({ fieldId = 3, deadlineDay = 28, state = TheContractorJob.STATE.ACCEPTED })
    TCJobHotspots.refresh()

    local marked, count = world:markedFields()
    assertTrue(marked[1] and marked[2], "allocated and in progress, due later")
    assertEquals(count, 2, "markers")
end)

test("an accepted job due on the month's last day is marked, due next month isn't", function()
    local world = setup()
    world:addJob({ fieldId = 1, deadlineDay = 22 })
    world:addJob({ fieldId = 2, deadlineDay = 27 })
    world:addJob({ fieldId = 3, deadlineDay = 28 })
    -- The same month next year (a harvest job taken on early).
    world:addJob({ fieldId = 4, deadlineDay = 22 + 120 })
    TCJobHotspots.refresh()

    local marked, count = world:markedFields()
    assertTrue(marked[1], "due today")
    assertTrue(marked[2], "due on the last day")
    assertEquals(count, 2, "markers")
end)

test("one marker per field, however many jobs are due on it", function()
    local world = setup()
    world:addJob({ fieldId = 1 })
    world:addJob({ fieldId = 1, state = TheContractorJob.STATE.ALLOCATED })
    TCJobHotspots.refresh()

    local _, count = world:markedFields()
    assertEquals(count, 1, "markers")
end)

test("a marker goes when its job is completed or missed", function()
    local world = setup()
    local job = world:addJob({ fieldId = 1 })
    TCJobHotspots.refresh()
    local hotspot = TCJobHotspots.hotspotsByFieldId[1]

    job.state = TheContractorJob.STATE.COMPLETED
    TCJobHotspots.refresh()
    local _, count = world:markedFields()
    assertEquals(count, 0, "markers after completion")
    assertTrue(hotspot.deleted, "the marker was deleted")

    world:addJob({ fieldId = 2 }).state = TheContractorJob.STATE.MISSED
    TCJobHotspots.refresh()
    _, count = world:markedFields()
    assertEquals(count, 0, "a missed job")
end)

test("a job due next month is marked once the month turns", function()
    local world = setup()
    world:addJob({ fieldId = 1, deadlineDay = 30 })
    TCJobHotspots.refresh()
    local _, count = world:markedFields()
    assertEquals(count, 0, "this month")

    g_currentMission.environment.currentMonotonicDay = 28
    g_currentMission.environment.currentDayInPeriod = 1
    TCJobHotspots.refresh()
    _, count = world:markedFields()
    assertEquals(count, 1, "next month")
end)

test("only the local farm's jobs, and nothing for a spectator", function()
    local world = setup()
    world:addJob({ fieldId = 1, farmId = 1 })
    world:addJob({ fieldId = 2, farmId = 2 })
    TCJobHotspots.refresh()
    local marked, count = world:markedFields()
    assertTrue(marked[1] and count == 1, "farm 1's job only")

    function g_currentMission:getFarmId() return 0 end
    TCJobHotspots.refresh()
    _, count = world:markedFields()
    assertEquals(count, 0, "a spectator")
end)

test("a field that can't be found gets no marker", function()
    local world = setup()
    world:addJob({ fieldId = 9 })
    TCJobHotspots.refresh()
    local _, count = world:markedFields()
    assertEquals(count, 0, "markers")
end)

test("refreshed once a second, and reset clears every marker", function()
    local world = setup()
    world:addJob({ fieldId = 1 })
    TCJobHotspots.update(500)
    local _, count = world:markedFields()
    assertEquals(count, 0, "before a second")

    TCJobHotspots.update(500)
    _, count = world:markedFields()
    assertEquals(count, 1, "after a second")

    TCJobHotspots.reset()
    _, count = world:markedFields()
    assertEquals(count, 0, "after reset")
end)

test("106: a spill's job is marked where the spill lies, not on its field", function()
    local world = setup()
    local spillJob = world:addJob({ fieldId = 2, state = TheContractorJob.STATE.ALLOCATED })
    spillJob.spill = { x = 120, z = -40 }
    world:addJob({ fieldId = 3 })

    local markedFields = TCJobHotspots.getMarkedFieldIds(1)
    assertTrue(markedFields[3], "an ordinary job's field")
    assertEquals(markedFields[2], nil, "not the spill's field")

    local positions = TCJobHotspots.getSpotPositions(1)
    assertEquals(positions[spillJob.id].x, 120)
    assertEquals(positions[spillJob.id].z, -40)
    assertEquals(TCJobHotspots.getSpotPositions(2)[spillJob.id], nil, "only the local farm's")

    spillJob.state = TheContractorJob.STATE.COMPLETED
    assertEquals(TCJobHotspots.getSpotPositions(1)[spillJob.id], nil, "gone once it's done")
end)

test("124: a spot sets its own circle's size, or gets a breakdown's", function()
    local world = setup()
    local spillJob = world:addJob({ fieldId = 2, state = TheContractorJob.STATE.ALLOCATED })
    spillJob.spill = { x = 120, z = -40 }
    local yardJob = world:addJob({ fieldId = 3, state = TheContractorJob.STATE.ALLOCATED })
    yardJob.yardDelivery = {}
    TheContractorYardBales = { getSpot = function() return { x = 10, z = 20, radius = 17 } end }

    TCJobHotspots.refreshMachines()
    local spill = TCJobHotspots.machineHotspotsByJobId[spillJob.id]
    local yard = TCJobHotspots.machineHotspotsByJobId[yardJob.id]
    assertEquals(spill.radius, TCJobHotspots.MACHINE_RADIUS)
    assertEquals(yard.radius, 17)
    assertEquals(yard.x, 10)
    assertEquals(yard.z, 20)
end)

-- 176: a delivery the player makes themselves gets a circle on its drop
-- point while the job's marked and the delivery isn't done.
test("176: a player's delivery is marked on its drop point until it's delivered", function()
    local world = setup()
    TCHaulage = {
        getDeliverySpot = function(job)
            return job.deliverySpot
        end,
    }
    local job = world:addJob({ fieldId = 1, state = TheContractorJob.STATE.ALLOCATED })
    job.includesHaulage = true
    job.deliveryStationName = "Market"
    job.deliverySpot = { x = 40, z = -12 }
    job.requiredLiters = 5000
    job.deliveredLiters = 0

    local spot = TCJobHotspots.getSpotPositions(1)[job.id .. "_delivery"]
    assertEquals(spot.x, 40)
    assertEquals(spot.z, -12)
    assertEquals(spot.radius, TCJobHotspots.DELIVERY_RADIUS)

    job.deliveredLiters = 5000
    assertEquals(TCJobHotspots.getSpotPositions(1)[job.id .. "_delivery"], nil, "delivered")

    job.deliveredLiters = 0
    job.assignedWorkerId = 3
    assertEquals(TCJobHotspots.getSpotPositions(1)[job.id .. "_delivery"], nil, "a hired crew delivers it")

    job.assignedWorkerId = nil
    job.state = TheContractorJob.STATE.ACCEPTED
    job.deadlineDay = 40
    assertEquals(TCJobHotspots.getSpotPositions(1)[job.id .. "_delivery"], nil, "accepted, not due this month")
    TCHaulage = nil
end)

-- 230: a silage job's field and its farmer's bunker, both marked, together.
test("230: a silage job is marked on its field and on the farmer's bunker, both at once", function()
    local world = setup()
    TheContractorSilage = { getSpot = function(job) return { x = 300, z = 80, radius = 12 } end }
    local job = world:addJob({ fieldId = 4, state = TheContractorJob.STATE.ACCEPTED, deadlineDay = 40 })
    job.silage = { area = {} }
    local key = job.id .. "_bunker"

    assertEquals(TCJobHotspots.getMarkedFieldIds(1)[4], nil, "accepted, not due this month")
    assertEquals(TCJobHotspots.getSpotPositions(1)[key], nil, "nor its bunker")

    job.deadlineDay = 25
    assertTrue(TCJobHotspots.getMarkedFieldIds(1)[4], "due this month: the field")
    assertEquals(TCJobHotspots.getSpotPositions(1)[key].x, 300, "and the bunker")

    job.state = TheContractorJob.STATE.IN_PROGRESS
    job.deadlineDay = 40
    assertTrue(TCJobHotspots.getMarkedFieldIds(1)[4], "being worked: the field")
    local spot = TCJobHotspots.getSpotPositions(1)[key]
    assertEquals(spot.z, 80, "and the bunker")
    assertEquals(spot.radius, 12)

    TCJobHotspots.refreshMachines()
    assertTrue(TCJobHotspots.machineHotspotsByJobId[key] ~= nil, "the bunker's circle is on the map")

    job.state = TheContractorJob.STATE.COMPLETED
    assertEquals(TCJobHotspots.getMarkedFieldIds(1)[4], nil, "done: the field's gone")
    assertEquals(TCJobHotspots.getSpotPositions(1)[key], nil, "and the bunker's")
    TheContractorSilage = nil
end)

test("every circle takes this machine's mapCircleColour, and a change recolours the ones up", function()
    local world = setup()
    world.texts.ui_on, world.texts.ui_off = "On", "Off"
    world:load("src/business/Settings.lua")
    TheContractorSettings.localSettingsDir = nil
    local settings = TheContractorSettings.new()
    g_currentMission.TheContractor.Settings = settings

    -- Vanilla's hotspot holds its circle overlay, which keeps a colour.
    local newHotspot = AbstractFieldMissionHotspot.new
    AbstractFieldMissionHotspot.new = function()
        local hotspot = newHotspot()
        hotspot.circle = {}
        function hotspot.circle:setColor(r, g, b, a) self.colour = { r, g, b, a } end
        return hotspot
    end

    world:addJob({ fieldId = 1 })
    TCJobHotspots.refresh()
    local first = TCJobHotspots.hotspotsByFieldId[1]
    assertEquals(first.circle.colour[1], TCJobHotspots.COLOURS.red[1], "red by default, as vanilla's")

    local blue = 2
    assertEquals(TheContractorSettings.MAP_CIRCLE_COLOURS[blue], "blue")
    settings:setLocal("mapCircleColour", blue)
    assertEquals(first.circle.colour[3], TCJobHotspots.COLOURS.blue[3], "the circle already up is recoloured")
    assertEquals(first.circle.colour[4], 1)

    world:addJob({ fieldId = 2 })
    TCJobHotspots.refresh()
    assertEquals(TCJobHotspots.hotspotsByFieldId[2].circle.colour[3], TCJobHotspots.COLOURS.blue[3], "a new one is made blue")

    for _, key in ipairs(TheContractorSettings.MAP_CIRCLE_COLOURS) do
        assertTrue(TCJobHotspots.COLOURS[key] ~= nil, "every option has a colour: " .. key)
    end
end)
