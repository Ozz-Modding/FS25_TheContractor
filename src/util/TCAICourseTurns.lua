-- Two places where vanilla's AI helper waits for ever, standing still with
-- no message, for the next stretch of its course (AIFieldCourse:getDriveData
-- gives a speed of 0 until there is one). Small fields with several
-- headlands bring them on. Patched for every helper, as they'd hang too.
--
-- 1. No turn found from one headland run to the next in the same direction
--    (AIFieldCourseSegmentOrderTask:onSegmentTurnDataFound). Vanilla tries
--    the pair again with the turn allowed over the headland's edge, but if
--    that fails too it sets the same allowance and tries again, without end.
--    Here the second failure rules the run out, as vanilla does for any
--    other pair, and the search moves on to another.
-- 2. A course starting with one run left within reach
--    (AIFieldCourseInitialSegment:onFirstSegmentFound). The start waits for
--    the last piece of the first run, which is only ever the turn after it.
--    With no turn to come, the run is the last piece.

TCAICourseTurns = {}

-- Whether the pair just tried has had its try over the headland's edge.
function TCAICourseTurns.isRetryUsed(orderTask)
    local from, to = orderTask.curTurnSegment1, orderTask.curTurnSegment2
    return from ~= nil and to ~= nil and from.isHeadlandSegment == true and to.isHeadlandSegment == true and
        orderTask.curTurnSegmentDirection1 == orderTask.curTurnSegmentDirection2 and
        orderTask.allowedProtectedBoundaryCrossings ~= nil and
        orderTask.allowedProtectedBoundaryCrossings[from] == to
end

function TCAICourseTurns.onSegmentTurnDataFound(orderTask, superFunc, turn)
    if turn ~= nil or not TCAICourseTurns.isRetryUsed(orderTask) then
        return superFunc(orderTask, turn)
    end
    local segment = orderTask.curTurnSegment2
    if orderTask.curTurnSegmentDirection2 > 0 then
        orderTask.segmentExcludeListPositive[segment] = true
    else
        orderTask.segmentExcludeListNegative[segment] = true
    end
    TCLog.info("TheContractor: an AI helper found no turn from headland run %s to %s, trying another",
        tostring(orderTask.curTurnSegment1.index), tostring(segment.index))
    if not orderTask:fillNextBufferSlot() then
        orderTask:onBufferSlotFilled()
    end
end

function TCAICourseTurns.onFirstSegmentFound(initialSegment, superFunc, segmentData, direction, isTurn, addStraighting,
        nextTurn, isLast)
    if segmentData ~= nil and not isTurn and nextTurn == nil and not isLast then
        -- A corner cut out sends the rest of its pieces later.
        local orderTask = initialSegment.aiFieldCourse.segmentOrderTask
        isLast = not orderTask.cornerCutOutInProgress
    end
    return superFunc(initialSegment, segmentData, direction, isTurn, addStraighting, nextTurn, isLast)
end

-- What a vehicle's helper is doing, for the log when it's stuck (021), or
-- nil with no course running.
function TCAICourseTurns.describe(vehicle)
    local spec = vehicle ~= nil and vehicle.spec_aiFieldWorker or nil
    for _, strategy in ipairs(spec ~= nil and spec.driveStrategies or {}) do
        local course = strategy.aiFieldCourse
        if course ~= nil then
            local first = course.segmentQueue ~= nil and course.segmentQueue[1] or nil
            local orderTask = course.segmentOrderTask
            return string.format(
                "course state %s, %d in queue, next ready %s, valid %s, searching %s, blocked %s, static collision %s, can work %s",
                tostring(course.state), #(course.segmentQueue or {}), tostring(first ~= nil and first:isReady()),
                tostring(first ~= nil and first:isValid()),
                tostring(orderTask ~= nil and orderTask.pendingSegmentSearch == true), tostring(strategy.isBlocked),
                tostring(strategy.hasStaticCollision), tostring(strategy.lastContinueWorkState))
        end
    end
    return nil
end

function TCAICourseTurns.install()
    if AIFieldCourseSegmentOrderTask ~= nil and AIFieldCourseSegmentOrderTask.onSegmentTurnDataFound ~= nil then
        AIFieldCourseSegmentOrderTask.onSegmentTurnDataFound = Utils.overwrittenFunction(
            AIFieldCourseSegmentOrderTask.onSegmentTurnDataFound, TCAICourseTurns.onSegmentTurnDataFound)
    end
    if AIFieldCourseInitialSegment ~= nil and AIFieldCourseInitialSegment.onFirstSegmentFound ~= nil then
        AIFieldCourseInitialSegment.onFirstSegmentFound = Utils.overwrittenFunction(
            AIFieldCourseInitialSegment.onFirstSegmentFound, TCAICourseTurns.onFirstSegmentFound)
    end
end

TCAICourseTurns.install()
