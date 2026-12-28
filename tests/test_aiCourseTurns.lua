-- TCAICourseTurns: vanilla's course search never waits for ever. The fakes
-- keep vanilla's own rule for a turn that isn't found
-- (AIFieldCourseSegmentOrderTask:onSegmentTurnDataFound) and for the first
-- run's last piece (AIFieldCourseInitialSegment:onFirstSegmentFound).

local TRIES_LIMIT = 50

local function setup()
    local world = stubs.install()
    AIFieldCourseSegmentOrderTask = {}
    -- Each try's turn is found, or not, straight away.
    function AIFieldCourseSegmentOrderTask:fillNextBufferSlot()
        for _, segment in ipairs(self.candidates) do
            if not self.segmentExcludeListPositive[segment] then
                self.tries = self.tries + 1
                if self.tries > TRIES_LIMIT then
                    return true
                end
                self.curTurnSegment2, self.curTurnSegmentDirection2 = segment, 1
                self:onSegmentTurnDataFound(segment.turn)
                return true
            end
        end
        return false
    end
    function AIFieldCourseSegmentOrderTask:onBufferSlotFilled()
        self.isFilled = true
    end
    function AIFieldCourseSegmentOrderTask:onSegmentTurnDataFound(turn)
        if turn ~= nil then
            self.found = self.curTurnSegment2
            self:onBufferSlotFilled()
            return
        end
        if self.curTurnSegment1.isHeadlandSegment and self.curTurnSegment2.isHeadlandSegment and
                self.curTurnSegmentDirection1 == self.curTurnSegmentDirection2 then
            self.allowedProtectedBoundaryCrossings[self.curTurnSegment1] = self.curTurnSegment2
        else
            self.segmentExcludeListPositive[self.curTurnSegment2] = true
        end
        if not self:fillNextBufferSlot() then
            self:onBufferSlotFilled()
        end
    end
    AIFieldCourseInitialSegment = {}
    function AIFieldCourseInitialSegment:onFirstSegmentFound(segmentData, _, _, _, _, isLast)
        self.segment, self.isLast = segmentData, isLast
    end
    world:load("src/util/TCAICourseTurns.lua")
    return world
end

local function newSearch(candidates)
    return setmetatable({ candidates = candidates, tries = 0, segmentExcludeListPositive = {},
        segmentExcludeListNegative = {}, allowedProtectedBoundaryCrossings = {},
        curTurnSegment1 = { index = 1, isHeadlandSegment = true }, curTurnSegmentDirection1 = 1 },
        { __index = AIFieldCourseSegmentOrderTask })
end

test("a headland run with no turn to it is given up for the next one", function()
    setup()
    local unreachable = { index = 2, isHeadlandSegment = true }
    local reachable = { index = 3, isHeadlandSegment = true, turn = {} }
    local search = newSearch({ unreachable, reachable })
    search:fillNextBufferSlot()
    assertTrue(search.found == reachable)
    assertEquals(3, search.tries, "the first run gets both its tries")
end)

test("with no headland run in reach the search ends", function()
    setup()
    local search = newSearch({ { index = 2, isHeadlandSegment = true }, { index = 3, isHeadlandSegment = true } })
    search:fillNextBufferSlot()
    assertEquals(nil, search.found)
    assertTrue(search.isFilled)
    assertEquals(4, search.tries)
end)

test("a lone first run is the last piece, unless a turn or a corner's pieces follow", function()
    setup()
    local function start(cornerCutOutInProgress, nextTurn)
        local initial = { aiFieldCourse = { segmentOrderTask = { cornerCutOutInProgress = cornerCutOutInProgress } } }
        AIFieldCourseInitialSegment.onFirstSegmentFound(initial, { index = 1 }, 1, false, true, nextTurn, false)
        return initial.isLast
    end
    assertEquals(true, start(nil, nil))
    assertEquals(false, start(nil, {}))
    assertEquals(false, start(true, nil))
end)
