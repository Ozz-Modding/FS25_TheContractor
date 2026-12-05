-- Where a hired worker's AI picks its course up again. Vanilla keeps each
-- AI vehicle's course progress (AIFieldWorker's reconstructionData: the
-- field, the settings, which segments are worked), refreshed whenever its
-- AI stops and saved with the vehicle, and a fresh start on that vehicle
-- skips the worked segments - but only within 25 m of where it stopped
-- (AIFieldCourseReconstructionData:apply). Our restarts re-rig the kit and
-- set it down in the middle of the field (TCJobSiteSetup), so vanilla threw
-- the progress away and the worker started the whole course again: a
-- part-done job resumed after a load (or a watchdog retry) re-drove worked
-- ground, its progress stood still, and the watchdog took it for stuck.
--
-- prepare() runs just before our AI job starts, on the server:
--   resume  the same job carrying on (after a load, a watchdog retry, a
--           supplies restart): the course is kept, told the vehicle's new
--           spot, as long as that's inside the course's field.
--   fresh   anything else (a new dispatch, 184's second time round, whose
--           whole course is worked): the old course is dropped, so nothing
--           of another job's or the player's carries over.

TCAICourseResume = {}

-- Returns true if the vehicle's saved course is kept.
function TCAICourseResume.prepare(vehicle, resume)
    local spec = vehicle ~= nil and vehicle.spec_aiFieldWorker or nil
    if spec == nil then
        return false
    end

    local data = spec.reconstructionData ~= nil and spec.reconstructionData.aiFieldCourseReconstructionData or nil
    if data == nil then
        return false
    end

    if resume then
        local x, z = TCAICourseResume.getPosition(vehicle)
        local field = data.fieldCourseField
        if x ~= nil and field ~= nil and field.boundaryPositions ~= nil and FieldCourseUtil ~= nil and
            FieldCourseUtil.getIsPointInsideBoundary ~= nil and
            FieldCourseUtil.getIsPointInsideBoundary(x, z, field.boundaryPositions) then
            data.lastVehicleX = x
            data.lastVehicleZ = z
            TCLog.info("TheContractor: '%s' carries on its course (%d of %d segments worked)", vehicle:getName(),
                TCAICourseResume.countWorked(data), data.fieldCourseSegments ~= nil and #data.fieldCourseSegments or 0)
            return true
        end
    end

    spec.reconstructionData = {}
    return false
end

-- The point vanilla measures from: the AI direction node, as it does.
function TCAICourseResume.getPosition(vehicle)
    local node = vehicle.getAIDirectionNode ~= nil and vehicle:getAIDirectionNode() or vehicle.rootNode
    if node == nil then
        return nil, nil
    end
    local x, _, z = localToWorld(node, 0, 0, 0)
    return x, z
end

function TCAICourseResume.countWorked(data)
    local count = 0
    for _, segment in ipairs(data.fieldCourseSegments or {}) do
        if segment.used then
            count = count + 1
        end
    end
    return count
end

-- How many of its course's segments a vehicle's running AI has finished
-- (AIFieldCourse.usedSegments), or nil with no course. 021's watchdog
-- reads it as progress.
function TCAICourseResume.getWorkedSegmentCount(vehicle)
    local spec = vehicle ~= nil and vehicle.spec_aiFieldWorker or nil
    if spec == nil or spec.driveStrategies == nil then
        return nil
    end
    for _, strategy in ipairs(spec.driveStrategies) do
        local course = strategy.aiFieldCourse
        if course ~= nil and course.usedSegments ~= nil then
            local count = 0
            for _ in pairs(course.usedSegments) do
                count = count + 1
            end
            return count
        end
    end
    return nil
end
