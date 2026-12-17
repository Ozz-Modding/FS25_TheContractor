-- 222: the verge to cut shown on the ground, as steering assist shows its
-- course (vanilla's drawDebugTriangle and drawDebugLine, which draw in the
-- game). While the local farm has a verge job taken on and the local player
-- (or what they're driving) is within GUIDE_DISTANCE of a section still to
-- cut, the nearest one's verge is drawn on each side that has one: a line
-- down the middle of its strip (no wider than a mower's pass,
-- TheContractorRoadsideVerges.MAX_BAND_WIDTH), a little over the ground, to
-- run the mower's middle along. One section at a time, so the next shows
-- once that one's green on the map. Client-side
-- and visual only, from the job state every machine has.

TCVergeGuide = {}

TCVergeGuide.GUIDE_DISTANCE = 50
-- How often (ms) the nearest section is looked for again.
TCVergeGuide.PICK_INTERVAL_MS = 500
-- Metres along a stretch between the guide's points, so it follows the
-- ground.
TCVergeGuide.STEP = 2
TCVergeGuide.HEIGHT = 0.25
TCVergeGuide.COLOR = { 0.05, 0.45, 1 }

TCVergeGuide.section = nil
TCVergeGuide.accumulatedMs = math.huge

-- Pure ------------------------------------------------------------------------------

-- The guide's lines for a section, in the world: for each side with a band
-- on a stretch, STEP-long pieces down the middle of its strip, each
-- { a = { x, z }, b = { x, z } }.
function TCVergeGuide.getLines(section)
    if section.guideLines ~= nil then
        return section.guideLines
    end
    local lines = {}
    local points = section.points
    for i = 1, #points - 1 do
        local a, b = points[i], points[i + 1]
        local dx, dz = b.x - a.x, b.z - a.z
        local length = math.sqrt(dx * dx + dz * dz)
        local count = math.max(1, math.floor(length / TCVergeGuide.STEP + 0.5))
        for _, side in ipairs(TheContractorRoadsideVerges.getSectionSides(section)) do
            local bandA, bandB = TheContractorRoadsideVerges.getStretchBands(a, b, side)
            if bandA ~= nil then
                local middleA = (bandA.inner + bandA.outer) * 0.5
                local middleB = (bandB.inner + bandB.outer) * 0.5
                local function at(t)
                    local px, pz = a.x + dx * t, a.z + dz * t
                    local offset = (middleA + (middleB - middleA) * t) * side
                    return { x = px - a.dirZ * offset, z = pz + a.dirX * offset }
                end
                for k = 0, count - 1 do
                    table.insert(lines, { a = at(k / count), b = at((k + 1) / count) })
                end
            end
        end
    end
    section.guideLines = lines
    return lines
end

-- The undone section of the jobs' verges nearest (x, z) within
-- GUIDE_DISTANCE of one of its points, or nil.
function TCVergeGuide.pickSection(jobs, x, z)
    local best, bestDistance = nil, TCVergeGuide.GUIDE_DISTANCE ^ 2
    for _, job in ipairs(jobs) do
        for _, section in ipairs(job.verge.sections) do
            if not section.done then
                for _, point in ipairs(section.points) do
                    local distance = (point.x - x) ^ 2 + (point.z - z) ^ 2
                    if distance <= bestDistance then
                        best, bestDistance = section, distance
                    end
                end
            end
        end
    end
    return best
end

-- Engine side -----------------------------------------------------------------------

-- The local farm's verge jobs taken on (allocated or under way).
function TCVergeGuide.getJobs()
    local jobs = {}
    for _, job in ipairs(TCVergeMap.getJobs()) do
        if job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS then
            table.insert(jobs, job)
        end
    end
    return jobs
end

-- Where the local player is: what they're driving, or themselves.
function TCVergeGuide.getPosition()
    local player = g_localPlayer
    if player == nil then
        return nil
    end
    local vehicle = player.getCurrentVehicle ~= nil and player:getCurrentVehicle() or nil
    if vehicle ~= nil and vehicle.rootNode ~= nil then
        local x, _, z = getWorldTranslation(vehicle.rootNode)
        return x, z
    end
    if player.getPosition ~= nil then
        local x, _, z = player:getPosition()
        return x, z
    end
    return nil
end

function TCVergeGuide.update(dt)
    TCVergeGuide.accumulatedMs = TCVergeGuide.accumulatedMs + dt
    if TCVergeGuide.accumulatedMs < TCVergeGuide.PICK_INTERVAL_MS then
        return
    end
    TCVergeGuide.accumulatedMs = 0
    TCVergeGuide.section = nil
    local jobs = TCVergeGuide.getJobs()
    if #jobs == 0 then
        return
    end
    local x, z = TCVergeGuide.getPosition()
    if x ~= nil then
        TCVergeGuide.section = TCVergeGuide.pickSection(jobs, x, z)
    end
end

-- Every frame, from TheContractor:draw.
function TCVergeGuide.draw()
    local section = TCVergeGuide.section
    if section == nil or section.done or drawDebugLine == nil or g_terrainNode == nil then
        return
    end
    local r, g, b = unpack(TCVergeGuide.COLOR)
    local function y(point)
        return getTerrainHeightAtWorldPos(g_terrainNode, point.x, 0, point.z) + TCVergeGuide.HEIGHT
    end
    for _, line in ipairs(TCVergeGuide.getLines(section)) do
        drawDebugLine(line.a.x, y(line.a), line.a.z, r, g, b, line.b.x, y(line.b), line.b.z, r, g, b, false)
    end
end

-- loadMap and deleteMap.
function TCVergeGuide.reset()
    TCVergeGuide.section = nil
    TCVergeGuide.accumulatedMs = math.huge
end
