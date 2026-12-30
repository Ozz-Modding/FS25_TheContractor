-- 222: a roadside verge job drawn on the map as lines along its verges, one
-- section at a time, each down the middle of the side's band (so the map
-- says which side of the road, or both): a section still to cut in blue, a
-- done one green. For the local farm's verge jobs from the offer until
-- they're over, on every map vanilla draws its fields on (the HUD's minimap and the
-- in-game menu's map, through IngameMap:drawFields, inside the minimap's
-- mask), as AutoDrive draws a route: vanilla's drawLine2D between the
-- points' map positions (each layout's getMapObjectPosition, which turns
-- them with a rotating minimap). Client-side and visual only: every machine
-- draws from the job state it has (each section's points and done flag).

TCVergeMap = {}

TCVergeMap.TODO_COLOR = { 0.05, 0.45, 1 }
TCVergeMap.DONE_COLOR = { 0.1, 0.8, 0.15 }
-- Pixels.
TCVergeMap.THICKNESS = 6

-- The local farm's verge jobs on offer or taken on.
function TCVergeMap.getJobs()
    local jobs = {}
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    local farmId = g_currentMission ~= nil and g_currentMission:getFarmId() or nil
    if tc == nil or tc.Jobs == nil or farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID then
        return jobs
    end
    for _, job in ipairs(tc.Jobs:getAllJobs(farmId)) do
        if job.verge ~= nil and not job:isTerminal() then
            table.insert(jobs, job)
        end
    end
    return jobs
end

-- A world position on the map's screen, and whether it's on it.
local function toScreen(map, x, z)
    local u = (x + map.worldCenterOffsetX) / map.worldSizeX * map.mapExtensionScaleFactor + map.mapExtensionOffsetX
    local v = (z + map.worldCenterOffsetZ) / map.worldSizeZ * map.mapExtensionScaleFactor + map.mapExtensionOffsetZ
    local sx, sy, _, visible = map.layout:getMapObjectPosition(u, v, 0, 0, 0, false)
    return sx, sy, visible
end

local function isInClip(map, x, y)
    return map.clipX1 == nil or (x >= map.clipX1 and x <= map.clipX2 and y >= map.clipY1 and y <= map.clipY2)
end

function TCVergeMap.draw(map)
    TCVergeMap.drewThisCall = true
    if drawLine2D == nil or map == nil or map.layout == nil or map.layout.getMapObjectPosition == nil or
            map.worldSizeX == nil then
        return
    end
    local jobs = TCVergeMap.getJobs()
    if #jobs == 0 then
        return
    end
    local thickness = TCVergeMap.THICKNESS / g_screenHeight
    for _, job in ipairs(jobs) do
        for _, section in ipairs(job.verge.sections) do
            local r, g, b = unpack(section.done and TCVergeMap.DONE_COLOR or TCVergeMap.TODO_COLOR)
            for _, line in ipairs(TCVergeMap.getSectionLines(section)) do
                local x1, y1, visible1 = toScreen(map, line.x1, line.z1)
                local x2, y2, visible2 = toScreen(map, line.x2, line.z2)
                if visible1 and visible2 and isInClip(map, x1, y1) and isInClip(map, x2, y2) then
                    drawLine2D(x1, y1, x2, y2, thickness, r, g, b, 1)
                end
            end
        end
    end
end

-- A section's lines in the world, { x1, z1, x2, z2 }: for each stretch
-- between its points and each side, down the middle of that side's band
-- where it has one (a point with none, a gateway, takes its neighbour's).
-- 278: a road to salt has no bands at all, so its line is the road's middle.
function TCVergeMap.getSectionLines(section)
    if section.mapLines ~= nil then
        return section.mapLines
    end
    local lines = {}
    local points = section.points
    for i = 1, #points - 1 do
        local a, b = points[i], points[i + 1]
        if a.bands == nil and b.bands == nil then
            table.insert(lines, { x1 = a.x, z1 = a.z, x2 = b.x, z2 = b.z })
        end
        for _, side in ipairs(TheContractorRoadsideVerges.getSectionSides(section)) do
            local bandA, bandB = TheContractorRoadsideVerges.getStretchBands(a, b, side)
            if bandA ~= nil then
                local offsetA = (bandA.inner + bandA.outer) * 0.5 * side
                local offsetB = (bandB.inner + bandB.outer) * 0.5 * side
                table.insert(lines, { x1 = a.x - a.dirZ * offsetA, z1 = a.z + a.dirX * offsetA,
                    x2 = b.x - b.dirZ * offsetB, z2 = b.z + b.dirX * offsetB })
            end
        end
    end
    section.mapLines = lines
    return lines
end

-- At source time: after vanilla's fields, on the class (every IngameMap
-- looks its methods up there).
function TCVergeMap.install()
    if TCVergeMap.installed or IngameMap == nil or IngameMap.drawFields == nil then
        return
    end
    IngameMap.drawFields = Utils.appendedFunction(IngameMap.drawFields, function(map)
        TCVergeMap.draw(map)
    end)
    TCVergeMap.installed = true
end

-- At mission start (after every mod's loadMap): a mod that overwrites the
-- HUD map's own drawFields and doesn't call through to the class's on the
-- minimap (FS25_minimapPlus) would leave the lines off it, so the instance's
-- is wrapped too, drawing only if the call didn't reach the class's hook.
function TCVergeMap.installInstanceHook(map)
    if map == nil or map.tcVergeHooked or rawget(map, "drawFields") == nil then
        return
    end
    local original = map.drawFields
    map.drawFields = function(self, ...)
        TCVergeMap.drewThisCall = false
        original(self, ...)
        if not TCVergeMap.drewThisCall then
            TCVergeMap.draw(self)
        end
    end
    map.tcVergeHooked = true
end

TCVergeMap.install()
