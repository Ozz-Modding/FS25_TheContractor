-- 218: observers at the field edge. The spot pick (the same for a job every
-- time, outside the field, facing its middle, observers spaced along the
-- edge, a bad point skipped for the next, none when nothing's usable), who
-- stands (not the seated, never before work starts or off a field), and
-- keeping it right on this machine: a figure in the worker's look on the
-- spot, gone in cooldown, nobody and no error by a field with no room, and
-- a changed look reloading.

local function setup()
    local world = stubs.install()
    TheContractorJob = { STATE = { ALLOCATED = "allocated", IN_PROGRESS = "in_progress", COOLDOWN = "cooldown" } }
    TheContractorJobGeneration = { JOB_TYPES = { plough = {}, baleDelivery = { deliveryOnly = true },
        fallenTree = { offField = true } } }
    HumanModelLoadingState = { OK = 1 }
    MathUtil = { vector3Length = function(x, y, z) return math.sqrt(x * x + y * y + z * z) end }
    getWorldTranslation = function(node) return node.x or 0, 0, node.z or 0 end
    world.camera = { x = 0, z = 0 }
    g_cameraManager = { getActiveCamera = function() return world.camera end }
    g_currentMission.getIsClient = function() return true end
    g_dedicatedServer = nil
    g_terrainNode = 1
    getTerrainHeightAtWorldPos = function() return 2 end

    -- Field ground: inside any of world.fieldAreas (rectangles).
    world.fieldAreas = {}
    FSDensityMapUtil = {
        getIsFieldAtWorldPos = function(x, z)
            for _, area in ipairs(world.fieldAreas) do
                if x >= area.x1 and x <= area.x2 and z >= area.z1 and z <= area.z2 then
                    return true
                end
            end
            return false
        end,
    }
    world.fields = {}
    g_fieldManager = { getFieldById = function(_, id) return world.fields[id] end }

    world.styles = {}
    TCWorkerAppearance = { getPlayerStyle = function(worker) return world.styles[worker.id] end }
    world.workers = {}
    g_currentMission.TheContractor.Staff = {
        getWorker = function(_, farmId, workerId) return world.workers[workerId] end,
    }
    world.jobsByFarm = { [1] = {} }
    g_currentMission.TheContractor.Jobs = { jobsByFarm = world.jobsByFarm }

    -- Characters load as soon as they're asked for.
    world.graphics = {}
    HumanGraphicsComponent = {
        new = function()
            local graphics = { defaultState = {}, shown = false }
            function graphics:setSoundsEnabled() end
            function graphics:initialize() end
            function graphics:setStyleAsync(style, callback) self.style = style; callback(nil, HumanModelLoadingState.OK) end
            function graphics:hide() self.shown = false end
            function graphics:show() self.shown = true end
            function graphics:defaultAllParameters() end
            function graphics:setModelPosition(x, y, z) self.x, self.y, self.z = x, y, z end
            function graphics:setModelYaw(yaw) self.yaw = yaw end
            function graphics:update() end
            function graphics:delete() self.deleted = true end
            table.insert(world.graphics, graphics)
            return graphics
        end,
    }
    PlayerStyle = { new = function()
        local style = {}
        function style:copyFrom(other) self.from = other end
        return style
    end }

    world:load("src/util/TCIdleStaff.lua")
    world:load("src/util/TCAuctionCrowd.lua")
    world:load("src/util/TCEquipmentVisibility.lua")
    world:load("src/util/TCFigures.lua")
    world:load("src/util/TCObserverSeats.lua")
    world:load("src/util/TCObserverEdge.lua")
    return world
end

-- A 100 m square field from (0, 0) to (100, 100), anticlockwise unless
-- `clockwise`.
local function square(clockwise)
    local points = { { x = 0, z = 0 }, { x = 100, z = 0 }, { x = 100, z = 100 }, { x = 0, z = 100 } }
    if clockwise then
        points = { points[1], points[4], points[3], points[2] }
    end
    return points
end

local function addField(world, id, polygon)
    local nodes = {}
    for _, point in ipairs(polygon) do
        table.insert(nodes, { x = point.x, z = point.z })
    end
    world.fields[id] = { getPolygonPoints = function() return nodes end }
end

local function addVehicle(world, def)
    local vehicle = { rootNode = { x = 50, z = 50 }, aiActive = def.aiActive ~= false, spec_enterable = {} }
    function vehicle:getIsAIActive() return self.aiActive end
    if def.seats ~= nil then
        local seats = {}
        for _ = 1, def.seats do
            table.insert(seats, { isUsed = false, vehicleCharacter = {} })
        end
        vehicle.spec_enterablePassenger = { passengerSeats = seats }
    end
    world:register(vehicle)
    return vehicle
end

local function addWorker(world, id)
    world.workers[id] = { id = id }
    world.styles[id] = { name = "look" .. id }
end

local function addJob(world, def)
    local job = {
        id = def.id or 1,
        farmId = 1,
        jobType = def.jobType or "plough",
        fieldId = def.fieldId or 1,
        state = def.state or TheContractorJob.STATE.IN_PROGRESS,
        assignedWorkerId = not def.isPlayers and 10 or nil,
        assignedEquipmentIds = def.equipmentIds or {},
        observerWorkerIds = def.observerIds or {},
    }
    world.jobsByFarm[1][job.id] = job
    return job
end

local function getVehicle(world)
    return function(id)
        return world.objects[id]
    end
end

local function standing(world)
    local jobs = {}
    for _, job in pairs(world.jobsByFarm[1]) do
        table.insert(jobs, job)
    end
    return TCObserverEdge.getStanding(jobs, getVehicle(world))
end

local function always() return true end

-- The spot pick -------------------------------------------------------------------------

test("the outward normal points out of the field whichever way its points run", function()
    setup()
    for _, clockwise in ipairs({ false, true }) do
        local polygon = square(clockwise)
        for distance = 10, 390, 40 do
            local x, z, _, _, nx, nz = TCObserverEdge.getBoundaryPoint(polygon, distance)
            assertTrue(not TCAuctionCrowd.pointInPolygon(x + nx, z + nz, polygon))
            assertTrue(TCAuctionCrowd.pointInPolygon(x - nx, z - nz, polygon))
        end
    end
end)

test("a job's spot is the same every time, stepped out of the field and facing its middle", function()
    setup()
    local polygon = square()
    local job = { farmId = 1, id = 7 }
    local hash = TCObserverEdge.getJobHash(job)
    assertEquals(hash, TCObserverEdge.getJobHash({ farmId = 1, id = 7 }))
    local first = TCObserverEdge.pickSpots(polygon, hash, 1, always)
    local again = TCObserverEdge.pickSpots(polygon, hash, 1, always)
    assertEquals(1, #first)
    assertEquals(first[1].x, again[1].x)
    assertEquals(first[1].z, again[1].z)

    local spot = first[1]
    assertTrue(not TCAuctionCrowd.pointInPolygon(spot.x, spot.z, polygon))
    -- EDGE_OFFSET from the nearest side.
    local gap = math.max(-spot.x, spot.x - 100, -spot.z, spot.z - 100)
    assertNear(TCObserverEdge.EDGE_OFFSET, gap, 0.001)
    -- Facing (50, 50).
    local dx, dz = 50 - spot.x, 50 - spot.z
    assertNear(math.atan2(dx, dz), spot.yaw, 0.0001)
end)

test("different jobs stand at different places round the field", function()
    setup()
    local polygon = square()
    local places = {}
    for id = 1, 6 do
        local spot = TCObserverEdge.pickSpots(polygon, TCObserverEdge.getJobHash({ farmId = 1, id = id }), 1,
            always)[1]
        places[string.format("%.1f:%.1f", spot.x, spot.z)] = true
    end
    local count = 0
    for _ in pairs(places) do
        count = count + 1
    end
    assertTrue(count >= 5)
end)

test("a job's observers stand SPACING apart along the edge", function()
    setup()
    local spots = TCObserverEdge.pickSpots(square(), 1234, 2, always)
    assertEquals(2, #spots)
    local dx, dz = spots[2].x - spots[1].x, spots[2].z - spots[1].z
    assertNear(TCObserverEdge.SPACING, math.sqrt(dx * dx + dz * dz), 0.001)
    for _, spot in ipairs(spots) do
        assertTrue(not TCAuctionCrowd.pointInPolygon(spot.x, spot.z, square()))
    end
end)

test("a bad point is skipped for the next round the boundary", function()
    setup()
    local polygon = square()
    local hash = 1234
    local first = TCObserverEdge.pickSpots(polygon, hash, 1, always)[1]
    -- Anywhere within 10 m of the first pick is water, a road or a field.
    local function isUsable(x, z)
        return (x - first.x) ^ 2 + (z - first.z) ^ 2 > 100
    end
    local spot = TCObserverEdge.pickSpots(polygon, hash, 1, isUsable)[1]
    assertTrue(spot.x ~= first.x or spot.z ~= first.z)
    assertTrue(not TCAuctionCrowd.pointInPolygon(spot.x, spot.z, polygon))
    -- The next try: an eighth of the way further round.
    local perimeter = 400
    local fraction = (hash / TCIdleStaff.MIX_MODULUS + 1 / TCObserverEdge.TRIES) % 1
    local x, z, _, _, nx, nz = TCObserverEdge.getBoundaryPoint(polygon, perimeter * fraction)
    assertNear(x + nx * TCObserverEdge.EDGE_OFFSET, spot.x, 0.001)
    assertNear(z + nz * TCObserverEdge.EDGE_OFFSET, spot.z, 0.001)
end)

test("one observer's place being bad moves them both", function()
    setup()
    local polygon = square()
    local pair = TCObserverEdge.pickSpots(polygon, 1234, 2, always)
    local function isUsable(x, z)
        return math.abs(x - pair[2].x) > 0.01 or math.abs(z - pair[2].z) > 0.01
    end
    local moved = TCObserverEdge.pickSpots(polygon, 1234, 2, isUsable)
    assertEquals(2, #moved)
    assertTrue(math.abs(moved[1].x - pair[1].x) > 1 or math.abs(moved[1].z - pair[1].z) > 1)
end)

test("no usable point round the field gives no spot", function()
    setup()
    assertTrue(TCObserverEdge.pickSpots(square(), 1234, 1, function() return false end) == nil)
    assertTrue(TCObserverEdge.pickSpots({ { x = 0, z = 0 }, { x = 1, z = 1 } }, 1234, 1, always) == nil)
    assertTrue(TCObserverEdge.pickSpots({}, 1234, 1, always) == nil)
end)

-- Who stands ------------------------------------------------------------------------------

test("observers stand while the AI works, except the seated", function()
    local world = setup()
    local tractor = addVehicle(world, { seats = 1 })
    addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20, 21 } })

    local list = standing(world)
    assertEquals(1, #list)
    assertEquals(1, #list[1].observers)
    assertEquals(21, list[1].observers[1].workerId)
    -- Their own place in the list, so the seated one's is left empty.
    assertEquals(2, list[1].observers[1].index)
end)

test("nobody stands before work starts, in cooldown, with the AI off or off a field", function()
    local world = setup()
    local tractor = addVehicle(world, {})
    local job = addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })
    assertEquals(1, #standing(world))

    job.state = TheContractorJob.STATE.ALLOCATED
    assertEquals(0, #standing(world))
    job.state = TheContractorJob.STATE.COOLDOWN
    assertEquals(0, #standing(world))
    job.state = TheContractorJob.STATE.IN_PROGRESS
    tractor.aiActive = false
    assertEquals(0, #standing(world))
    tractor.aiActive = true

    job.jobType = "baleDelivery"
    assertEquals(0, #standing(world))
    job.jobType = "fallenTree"
    assertEquals(0, #standing(world))
end)

test("with the player, observers with no seat stand while their machine's at the field", function()
    local world = setup()
    addField(world, 1, square())
    local tractor = addVehicle(world, { aiActive = false })
    addJob(world, { isPlayers = true, state = TheContractorJob.STATE.ALLOCATED, equipmentIds = { tractor.id },
        observerIds = { 20 } })
    assertEquals(1, #standing(world), "on the field, nobody in it yet")
    tractor.spec_enterable.isControlled = true
    assertEquals(1, #standing(world), "on the field")
    tractor.rootNode.x = 100 + TCObserverEdge.AT_FIELD_DISTANCE - 1
    assertEquals(1, #standing(world), "turning on the headland")
    tractor.rootNode.x = 100 + TCObserverEdge.AT_FIELD_DISTANCE + 1
    assertEquals(0, #standing(world), "off down the road")
end)

-- On this machine -------------------------------------------------------------------------

test("a standing observer is shown on their spot in their own look, and goes in cooldown", function()
    local world = setup()
    addField(world, 1, square())
    addWorker(world, 20)
    local tractor = addVehicle(world, {})
    local job = addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })
    local spot = TCObserverEdge.pickSpots(square(), TCObserverEdge.getJobHash(job), 1, always)[1]
    world.camera = { x = spot.x, z = spot.z }

    TCObserverEdge.update(16)
    local figure = TCObserverEdge.figures["1:20"]
    assertTrue(figure ~= nil)
    assertEquals(spot.x, figure.x)
    assertEquals(spot.z, figure.z)
    assertEquals(2, figure.y)
    assertTrue(figure.graphics ~= nil)
    assertTrue(figure.graphics.style.from == world.styles[20])
    assertTrue(figure.graphics.shown)

    job.state = TheContractorJob.STATE.COOLDOWN
    TCObserverEdge.update(TCObserverEdge.CHECK_INTERVAL)
    assertTrue(TCObserverEdge.figures["1:20"] == nil)
    assertTrue(world.graphics[1].deleted)
    assertEquals(0, #TCObserverEdge.figureList)
end)

test("a field whose edge is all field or road shows nobody, and says nothing's wrong", function()
    local world = setup()
    addField(world, 1, square())
    world.fieldAreas = { { x1 = -50, x2 = 150, z1 = -50, z2 = 150 } }
    addWorker(world, 20)
    local tractor = addVehicle(world, {})
    addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })

    TCObserverEdge.update(16)
    assertTrue(TCObserverEdge.figures["1:20"] == nil)
    assertEquals(0, #world.warnings)
end)

test("the spot's worked out once for the job, not every check", function()
    local world = setup()
    addField(world, 1, square())
    addWorker(world, 20)
    local tractor = addVehicle(world, {})
    addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })
    TCObserverEdge.update(16)
    local first = TCObserverEdge.figures["1:20"]

    -- The ground there changes: the observer stays put till the job's over.
    world.fieldAreas = { { x1 = -50, x2 = 150, z1 = -50, z2 = 150 } }
    TCObserverEdge.update(TCObserverEdge.CHECK_INTERVAL)
    assertTrue(TCObserverEdge.figures["1:20"] == first)
end)

test("a changed look brings the observer back in it", function()
    local world = setup()
    addField(world, 1, square())
    addWorker(world, 20)
    world.styles[20] = nil
    local tractor = addVehicle(world, {})
    local job = addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })
    local spot = TCObserverEdge.pickSpots(square(), TCObserverEdge.getJobHash(job), 1, always)[1]
    world.camera = { x = spot.x, z = spot.z }

    -- No look: nobody, and not asked again every check.
    TCObserverEdge.update(16)
    assertTrue(TCObserverEdge.figures["1:20"] == nil)
    world.styles[20] = { name = "new look" }
    TCObserverEdge.update(TCObserverEdge.CHECK_INTERVAL)
    assertTrue(TCObserverEdge.figures["1:20"] == nil)

    TCObserverEdge.reloadLook(world.workers[20])
    TCObserverEdge.update(16)
    local figure = TCObserverEdge.figures["1:20"]
    assertTrue(figure ~= nil)
    assertTrue(figure.graphics.style.from == world.styles[20])
end)

test("nothing's shown on a dedicated server", function()
    local world = setup()
    g_dedicatedServer = {}
    addField(world, 1, square())
    addWorker(world, 20)
    local tractor = addVehicle(world, {})
    addJob(world, { equipmentIds = { tractor.id }, observerIds = { 20 } })
    TCObserverEdge.update(16)
    assertTrue(next(TCObserverEdge.figures) == nil)
end)
