-- Observers at the field edge (218): a job's observers (216) who aren't
-- seated in the cab (217: no passenger seat, the seats taken, or more
-- observers than seats) stand just outside the field being worked, in their
-- own look (041), facing the field's middle. Visual only: nothing is saved
-- or synced, and each machine works it out from synced state (the job's
-- observer list, its field's polygon, the operator's AI), so every machine
-- puts them on the same spot. Nothing happens on a dedicated server.
--
-- Only while the job's in progress and the AI is running on the operator's
-- vehicle with it shown (TCObserverSeats' operator vehicle): never before
-- the crew's there, in transit or in cooldown. 256: on a job the player does
-- themselves, while the machine they're in (or left, or will take) is at the field. A job with no field of its
-- own (deliveryOnly, offField, or no field found) shows nobody.
--
-- The spot: a point on the field's boundary picked by a mixed hash of the
-- job (TCIdleStaff.mixedHash, never math.random), stepped EDGE_OFFSET out
-- of the field. The job's observers stand SPACING apart along the edge
-- there, each at their place in the job's list (a seated one's place is
-- left empty, so nobody shuffles when someone sits down or gets up). Every
-- place must be outside the field's polygon, off any field's ground (this
-- field's crop past its polygon, or another field), out of water and off
-- anything that isn't the terrain (a road's mesh, a yard, a wall). If any
-- isn't, the next of TRIES points round the boundary is tried, and if none
-- work nobody's shown. In wet weather they stand anyway (155's shelter is
-- for idle staff; these are at work).
--
-- At most MAX_OBSERVERS (216) a job, so never a crowd: loading, culling
-- and the idle animation are TCFigures'.

TCObserverEdge = {}

-- Metres out of the field the spot is stepped.
TCObserverEdge.EDGE_OFFSET = 4
-- Metres between a job's observers along the edge.
TCObserverEdge.SPACING = 1.5
-- Boundary points tried, evenly round it from the hashed one.
TCObserverEdge.TRIES = 8
-- 256: metres off the field a player's machine still counts as at it.
TCObserverEdge.AT_FIELD_DISTANCE = 30
-- How often the jobs are re-read (ms).
TCObserverEdge.CHECK_INTERVAL = 1000

-- On this machine: spots by job ("farmId:jobId" -> { fieldId, count,
-- spots (a list, or false for none) }), figures by observer
-- ("farmId:workerId" -> a TCFigures figure plus farmId, workerId, jobKey,
-- index), the figures as a list for TCFigures.update, and observers whose
-- look can't be built ("farmId:workerId" -> true) until it changes.
TCObserverEdge.spotsByJob = {}
TCObserverEdge.figures = {}
TCObserverEdge.figureList = {}
TCObserverEdge.noStyle = {}
TCObserverEdge.checkTimer = 0

local function getKey(farmId, id)
    return tostring(farmId) .. ":" .. tostring(id)
end

-- Geometry (pure, tested) -------------------------------------------------------------

local function getEdge(polygon, i)
    local a = polygon[i]
    -- 265: a slit out to a hole is no edge to stand at.
    if polygon.slits ~= nil and polygon.slits[i] then
        return a, 0, 0, 0
    end
    local b = polygon[i % #polygon + 1]
    local dx, dz = b.x - a.x, b.z - a.z
    return a, dx, dz, math.sqrt(dx * dx + dz * dz)
end

local function getPerimeter(polygon)
    local perimeter = 0
    for i = 1, #polygon do
        local _, _, _, length = getEdge(polygon, i)
        perimeter = perimeter + length
    end
    return perimeter
end

-- Twice the polygon's signed area: positive when its points run
-- anticlockwise (x right, z up).
local function getSignedArea(polygon)
    local area = 0
    for i = 1, #polygon do
        local a = polygon[i]
        local b = polygon[i % #polygon + 1]
        area = area + a.x * b.z - b.x * a.z
    end
    return area
end

-- The point `distance` metres round the boundary from its first point, the
-- edge's direction there, and its outward normal.
function TCObserverEdge.getBoundaryPoint(polygon, distance)
    local outwardSign = getSignedArea(polygon) >= 0 and 1 or -1
    local remaining = distance
    local lastI = #polygon
    for i = 1, #polygon do
        local a, dx, dz, length = getEdge(polygon, i)
        if length > 0 and (remaining <= length or i == lastI) then
            local t = math.min(remaining / length, 1)
            local tx, tz = dx / length, dz / length
            -- Anticlockwise, the inside is to the edge's left: out is right.
            return a.x + dx * t, a.z + dz * t, tx, tz, tz * outwardSign, -tx * outwardSign
        end
        remaining = remaining - length
    end
    return nil
end

-- The middle of the polygon's points, which the observers face.
function TCObserverEdge.getMiddle(polygon)
    local x, z = 0, 0
    for _, point in ipairs(polygon) do
        x, z = x + point.x, z + point.z
    end
    return x / #polygon, z / #polygon
end

-- Where `count` observers stand round a field's polygon, from the hash (0
-- to TCIdleStaff.MIX_MODULUS - 1): a list of { x, z, yaw }, or nil if no
-- boundary point tried has room for all of them. isUsable(x, z) says
-- whether a place outside the polygon can be stood on.
function TCObserverEdge.pickSpots(polygon, hash, count, isUsable)
    if polygon == nil or #polygon < 3 or count < 1 then
        return nil
    end
    local perimeter = getPerimeter(polygon)
    if perimeter <= 0 then
        return nil
    end
    local middleX, middleZ = TCObserverEdge.getMiddle(polygon)
    local start = hash / TCIdleStaff.MIX_MODULUS
    local tries = TCObserverEdge.TRIES
    for try = 0, tries - 1 do
        local fraction = (start + try / tries) % 1
        local x, z, tx, tz, nx, nz = TCObserverEdge.getBoundaryPoint(polygon, perimeter * fraction)
        if x ~= nil then
            local baseX = x + nx * TCObserverEdge.EDGE_OFFSET
            local baseZ = z + nz * TCObserverEdge.EDGE_OFFSET
            local spots = {}
            for index = 1, count do
                local along = (index - (count + 1) / 2) * TCObserverEdge.SPACING
                local spotX, spotZ = baseX + tx * along, baseZ + tz * along
                if TCAuctionCrowd.pointInPolygon(spotX, spotZ, polygon) or not isUsable(spotX, spotZ) then
                    spots = nil
                    break
                end
                table.insert(spots, { x = spotX, z = spotZ, yaw = math.atan2(middleX - spotX, middleZ - spotZ) })
            end
            if spots ~= nil then
                return spots
            end
        end
    end
    return nil
end

-- The job's hash for its spot: the same on every machine.
function TCObserverEdge.getJobHash(job)
    return TCIdleStaff.mixedHash(string.format("observerEdge|%d|%d", job.farmId or 0, job.id or 0))
end

-- Whether a job has a field of its own to stand by.
function TCObserverEdge.hasOwnField(job)
    if job.fieldId == nil then
        return false
    end
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    return jobDef == nil or not (jobDef.deliveryOnly or jobDef.offField)
end

-- Metres from a point to the polygon: 0 inside it, math.huge with no polygon.
function TCObserverEdge.getDistance(polygon, x, z)
    if #polygon < 3 then
        return math.huge
    end
    if TCAuctionCrowd.pointInPolygon(x, z, polygon) then
        return 0
    end
    local nearest = math.huge
    for i = 1, #polygon do
        local a, dx, dz, length = getEdge(polygon, i)
        local t = length > 0 and ((x - a.x) * dx + (z - a.z) * dz) / (length * length) or 0
        t = math.max(0, math.min(1, t))
        local offX, offZ = x - (a.x + dx * t), z - (a.z + dz * t)
        nearest = math.min(nearest, math.sqrt(offX * offX + offZ * offZ))
    end
    return nearest
end

-- 256: whether a vehicle's at the job's field.
function TCObserverEdge.isAtField(job, vehicle)
    local field = g_fieldManager ~= nil and g_fieldManager:getFieldById(job.fieldId) or nil
    local x, _, z = getWorldTranslation(vehicle.rootNode)
    return TCObserverEdge.getDistance(TCAuctionCrowd.getFieldPolygon(field), x, z) <= TCObserverEdge.AT_FIELD_DISTANCE
end

-- Who stands at the edge: for each job being worked with observers that
-- aren't seated (TCObserverSeats.getPlan), { job, observers = { { workerId,
-- index (their place in the job's list) } } }. getVehicle(id) gives a
-- vehicle that's there and shown on this machine, else nil.
function TCObserverEdge.getStanding(jobs, getVehicle)
    local seated = {}
    for _, place in ipairs(TCObserverSeats.getPlan(jobs, getVehicle)) do
        seated[getKey(place.farmId, place.workerId)] = true
    end

    local standing = {}
    for _, job in ipairs(jobs) do
        local observerIds = job.observerWorkerIds or {}
        local vehicle = #observerIds > 0 and TCObserverEdge.hasOwnField(job) and
            TCObserverSeats.getWatchedVehicle(job, getVehicle) or nil
        if vehicle ~= nil and (job.assignedWorkerId ~= nil or TCObserverEdge.isAtField(job, vehicle)) then
            local observers = {}
            for index, workerId in ipairs(observerIds) do
                if not seated[getKey(job.farmId, workerId)] then
                    table.insert(observers, { workerId = workerId, index = index })
                end
            end
            if #observers > 0 then
                table.insert(standing, { job = job, observers = observers })
            end
        end
    end
    return standing
end

-- On this machine ---------------------------------------------------------------------

-- What's under a spot, as vanilla finds the ground (AuctionSigns').
local GROUND_MASK = CollisionFlag ~= nil and (CollisionFlag.TERRAIN + CollisionFlag.STATIC_OBJECT +
    CollisionFlag.ROAD + CollisionFlag.AI_DRIVABLE + CollisionFlag.BUILDING) or 0

-- Whether a place by a field can be stood on here: off any field's ground,
-- out of water and on the terrain itself (not a road's mesh, a yard or a
-- wall).
function TCObserverEdge.isUsable(x, z)
    if FSDensityMapUtil ~= nil and FSDensityMapUtil.getIsFieldAtWorldPos(x, z) then
        return false
    end
    local groundY = getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
    local environment = g_currentMission.environmentAreaSystem
    local waterY = environment ~= nil and environment.getWaterYAtWorldPosition ~= nil and
        environment:getWaterYAtWorldPosition(x, groundY, z) or nil
    if waterY ~= nil and groundY < waterY then
        return false
    end
    if RaycastUtil ~= nil and RaycastUtil.raycastClosest ~= nil then
        local hitId, _, hitY = RaycastUtil.raycastClosest(x, groundY + 3, z, 0, -1, 0, 4, GROUND_MASK)
        if hitId ~= nil and hitId ~= 0 and hitId ~= g_terrainNode and hitY ~= nil and hitY > groundY - 0.1 then
            return false
        end
    end
    return true
end

-- The job's spots for `count` observers, worked out once for the job (and
-- again if its field or observer count changes). A list, or false for none.
function TCObserverEdge.getJobSpots(job)
    local jobKey = getKey(job.farmId, job.id)
    local count = #(job.observerWorkerIds or {})
    local cached = TCObserverEdge.spotsByJob[jobKey]
    if cached ~= nil and cached.fieldId == job.fieldId and cached.count == count then
        return cached.spots
    end
    local field = g_fieldManager ~= nil and g_fieldManager:getFieldById(job.fieldId) or nil
    local polygon = field ~= nil and TCAuctionCrowd.getFieldPolygon(field) or {}
    local spots = TCObserverEdge.pickSpots(polygon, TCObserverEdge.getJobHash(job), count,
        TCObserverEdge.isUsable) or false
    if not spots then
        TCLog.info("TheContractor: no room at field %s's edge for job %d's observers", tostring(job.fieldId),
            job.id)
    end
    TCObserverEdge.spotsByJob[jobKey] = { fieldId = job.fieldId, count = count, spots = spots }
    return spots
end

local function rebuildList()
    local list = {}
    for _, figure in pairs(TCObserverEdge.figures) do
        table.insert(list, figure)
    end
    TCObserverEdge.figureList = list
end

local function makeFigure(farmId, workerId, jobKey, index, spot)
    local key = getKey(farmId, workerId)
    if TCObserverEdge.noStyle[key] then
        return nil
    end
    local tc = g_currentMission.TheContractor
    local worker = tc.Staff ~= nil and tc.Staff:getWorker(farmId, workerId) or nil
    local style = worker ~= nil and TCWorkerAppearance.getPlayerStyle(worker) or nil
    if style == nil then
        TCObserverEdge.noStyle[key] = true
        return nil
    end
    return { kind = "stand", template = { style = style }, x = spot.x, y = TCFigures.groundY(spot.x, spot.z),
        z = spot.z, yaw = spot.yaw, farmId = farmId, workerId = workerId, jobKey = jobKey, index = index }
end

-- Re-reads who should be standing where: anyone whose place changed or
-- went is taken away, and anyone new waits for TCFigures to load them.
function TCObserverEdge.check()
    local wanted = {}
    local liveJobKeys = {}
    for _, entry in ipairs(TCObserverEdge.getStanding(TCObserverSeats.getLiveJobs(),
            TCObserverSeats.getShownVehicle)) do
        local job = entry.job
        local jobKey = getKey(job.farmId, job.id)
        liveJobKeys[jobKey] = true
        local spots = TCObserverEdge.getJobSpots(job)
        if spots then
            for _, observer in ipairs(entry.observers) do
                wanted[getKey(job.farmId, observer.workerId)] = { farmId = job.farmId, workerId = observer.workerId,
                    jobKey = jobKey, index = observer.index, spot = spots[observer.index] }
            end
        end
    end

    for key, figure in pairs(TCObserverEdge.figures) do
        local place = wanted[key]
        if place == nil or place.jobKey ~= figure.jobKey or place.index ~= figure.index or
                place.spot.x ~= figure.x or place.spot.z ~= figure.z then
            TCFigures.freeModel(figure)
            TCObserverEdge.figures[key] = nil
        end
    end
    for key, place in pairs(wanted) do
        if TCObserverEdge.figures[key] == nil then
            TCObserverEdge.figures[key] = makeFigure(place.farmId, place.workerId, place.jobKey, place.index,
                place.spot)
        end
    end
    for jobKey in pairs(TCObserverEdge.spotsByJob) do
        if not liveJobKeys[jobKey] then
            TCObserverEdge.spotsByJob[jobKey] = nil
        end
    end

    rebuildList()
end

function TCObserverEdge.update(dt)
    if TCFigures.getUnavailableReason() ~= nil then
        return
    end

    TCObserverEdge.checkTimer = TCObserverEdge.checkTimer - dt
    if TCObserverEdge.checkTimer <= 0 then
        TCObserverEdge.checkTimer = TCObserverEdge.CHECK_INTERVAL
        TCObserverEdge.check()
    end

    if #TCObserverEdge.figureList == 0 then
        return
    end
    local cx, cy, cz = TCFigures.getCameraPosition()
    if cx == nil then
        return
    end
    TCFigures.update(TCObserverEdge.figureList, dt, cx, cy, cz, 1)
end

-- The worker's look changed (066, 077): a standing observer's taken away
-- and comes back in the new look at the next check.
function TCObserverEdge.reloadLook(worker)
    for key, figure in pairs(TCObserverEdge.figures) do
        if figure.workerId == worker.id then
            TCFigures.freeModel(figure)
            TCObserverEdge.figures[key] = nil
        end
    end
    for key in pairs(TCObserverEdge.noStyle) do
        if key:match(":(%d+)$") == tostring(worker.id) then
            TCObserverEdge.noStyle[key] = nil
        end
    end
    rebuildList()
    TCObserverEdge.checkTimer = 0
end

-- Takes everyone away (map load and unload).
function TCObserverEdge.reset()
    TCFigures.freeAll(TCObserverEdge.figureList)
    TCObserverEdge.spotsByJob = {}
    TCObserverEdge.figures = {}
    TCObserverEdge.figureList = {}
    TCObserverEdge.noStyle = {}
    TCObserverEdge.checkTimer = 0
end
