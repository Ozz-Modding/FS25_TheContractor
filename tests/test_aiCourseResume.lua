-- TCAICourseResume: a restart of the same job keeps the AI's course
-- (vanilla's reconstructionData) and tells it where the vehicle stands
-- now, so vanilla's 25 m check (AIFieldCourseReconstructionData:apply)
-- doesn't throw the worked segments away; anything else drops it.
-- The field is a 100 m square at the origin; FieldCourseUtil's boundary
-- test is cut down to that square.

local function setup()
    local world = stubs.install()
    FieldCourseUtil = {
        getIsPointInsideBoundary = function(x, z, boundary)
            local minX, minZ, maxX, maxZ = math.huge, math.huge, -math.huge, -math.huge
            for _, p in ipairs(boundary) do
                minX, maxX = math.min(minX, p[1]), math.max(maxX, p[1])
                minZ, maxZ = math.min(minZ, p[2]), math.max(maxZ, p[2])
            end
            return x >= minX and x <= maxX and z >= minZ and z <= maxZ
        end,
    }
    localToWorld = function(node, lx, ly, lz)
        return node.x + lx, ly, node.z + lz
    end
    world:load("src/util/TCAICourseResume.lua")
    return world
end

-- A vehicle whose AI stopped at (10, 10) on the field, two of its three
-- segments worked; it now stands at (x, z).
local function addVehicle(world, x, z)
    local vehicle = world:addVehicle({ farmId = 1, name = "Tractor" })
    vehicle.rootNode = { x = x, z = z }
    local data = {
        lastVehicleX = 10, lastVehicleZ = 10,
        fieldCourseField = { boundaryPositions = { { 0, 0 }, { 100, 0 }, { 100, 100 }, { 0, 100 }, { 0, 0 } } },
        fieldCourseSegments = { { segmentId = 1, used = true }, { segmentId = 2, used = true }, { segmentId = 3, used = false } },
    }
    vehicle.spec_aiFieldWorker = { reconstructionData = { aiFieldCourseReconstructionData = data } }
    return vehicle, data
end

test("a resumed job keeps its course, moved to where the vehicle now stands", function()
    local world = setup()
    local vehicle, data = addVehicle(world, 50, 60)
    assertTrue(TCAICourseResume.prepare(vehicle, true))
    assertTrue(vehicle.spec_aiFieldWorker.reconstructionData.aiFieldCourseReconstructionData == data)
    assertEquals(50, data.lastVehicleX)
    assertEquals(60, data.lastVehicleZ)
end)

test("a resumed job off the course's field starts a new course", function()
    local world = setup()
    local vehicle = addVehicle(world, 500, 60)
    assertEquals(false, TCAICourseResume.prepare(vehicle, true))
    assertEquals(nil, vehicle.spec_aiFieldWorker.reconstructionData.aiFieldCourseReconstructionData)
end)

test("a fresh dispatch drops the old course, even on the same field", function()
    local world = setup()
    local vehicle = addVehicle(world, 50, 60)
    assertEquals(false, TCAICourseResume.prepare(vehicle, false))
    assertEquals(nil, vehicle.spec_aiFieldWorker.reconstructionData.aiFieldCourseReconstructionData)
end)

test("a vehicle with no saved course is left alone", function()
    local world = setup()
    local vehicle = world:addVehicle({ farmId = 1 })
    vehicle.rootNode = { x = 0, z = 0 }
    vehicle.spec_aiFieldWorker = { reconstructionData = {} }
    assertEquals(false, TCAICourseResume.prepare(vehicle, true))
    assertEquals(false, TCAICourseResume.prepare(world:addVehicle({ farmId = 1 }), true))
end)

test("the worked segments are counted from the course", function()
    local world = setup()
    local _, data = addVehicle(world, 50, 60)
    assertEquals(2, TCAICourseResume.countWorked(data))
end)
