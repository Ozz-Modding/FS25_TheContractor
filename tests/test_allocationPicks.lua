-- 256: picking who does a job on the allocation screen. Nobody's picked
-- until the player says so (Myself is a pick like any other); with Myself
-- or a worker picked, someone else can go as crew or as an observer; and on
-- a job only the player can do, a worker can only observe.

local function setup(def)
    def = def or {}
    local world = stubs.install()
    TabbedMenuFrameElement = {}
    InputAction = {}
    TCShowDayOff = { ANSWER = { ASKED = 1, YES = 2, NO = 3 } }
    world:load("src/gui/MenuContractor.lua")

    local job = { id = 1, playerOnly = def.playerOnly }
    TheContractorJobGeneration = { isPlayerOnly = function(which) return which.playerOnly == true end }
    TheContractorAllocation = {
        getRequiredWorkerCount = function() return 1 end,
        getCrewShapeError = function(_, workerIds) return #workerIds > 0 and "tc_allocation_playerOnly" or nil end,
    }
    TheContractorObservers = {
        MAX_OBSERVERS = 1,
        -- The player's only watched on field work.
        canHaveObservers = function(_, operatorId) return operatorId ~= nil or def.notFieldWork ~= true end,
        isEligible = function(_, worker, crewIds)
            return worker.agency == nil and not table.hasElement(crewIds, worker.id)
        end,
    }
    local workers = { [10] = { id = 10, name = "A" }, [11] = { id = 11, name = "B" },
        [12] = { id = 12, name = "T", agency = {} } }
    g_currentMission.getFarmId = function() return 1 end
    g_currentMission.TheContractor.Staff = { getWorker = function(_, _, id) return workers[id] end }

    world.dialogs, world.infos = {}, 0
    OptionDialog = { show = function(callback) table.insert(world.dialogs, callback) end }
    InfoDialog = { show = function() world.infos = world.infos + 1 end }

    local menu = setmetatable({
        allocatingJobId = 1,
        allocationSelectedWorkerIds = {},
        allocationObserverIds = {},
        allocationMyselfPicked = def.playerOnly == true,
        allocationWorkerRows = { {}, { workerId = 10 }, { workerId = 11 }, { workerId = 12 } },
        allocationWorkerTable = { reloadData = function() end },
    }, { __index = MenuContractor })
    menu.getAllocatingJob = function() return job end
    for _, name in ipairs({ "rebuildAllocationEquipmentRows", "updateAllocationWorkerHeading",
        "updateAllocationWorkerToggleButton", "updateAllocationWarning", "getObserverRatingsText",
        "getSelectedAllocationEquipmentIds" }) do
        menu[name] = function() return "" end
    end
    menu.getAllocationObserverNote = function() return nil end

    -- Presses the select button on a row: 1 is Myself.
    local function pick(row)
        menu.allocationHighlightedWorkerIndex = row
        menu:onClickToggleAllocationWorker()
    end
    local function state()
        return string.format("%s|%s|%s", tostring(menu.allocationMyselfPicked),
            table.concat(menu.allocationSelectedWorkerIds, ","), table.concat(menu.allocationObserverIds, ","))
    end
    return world, menu, pick, state, job
end

test("nobody's picked to start with, which blocks; a first worker goes straight on the crew", function()
    local world, menu, pick, state, job = setup()
    assertTrue(menu:isAllocationNobodyPicked())
    pick(2)
    assertEquals(state(), "false|10|")
    assertEquals(#world.dialogs, 0, "nothing to ask")
    pick(2)
    assertEquals(state(), "false||", "back to nobody, not Myself")

    menu.getSelectedAllocationEquipmentIds = function() return {} end
    job.getCropTitle = function() return nil end
    g_currentMission.TheContractor.Allocation = {}
    local _, isBlocking = menu:getAllocationProblem(job)
    assertTrue(isBlocking)
end)

test("with Myself picked, a worker goes as crew instead or along to observe", function()
    local world, _, pick, state = setup()
    pick(1)
    assertEquals(state(), "true||")
    pick(2)
    assertEquals(#world.dialogs, 1)
    world.dialogs[1](2)
    assertEquals(state(), "true||10", "observer")

    pick(2)
    world.dialogs[2](1)
    assertEquals(state(), "false|10|", "crew: Myself goes")

    pick(1)
    assertEquals(state(), "true||", "Myself: the crew goes")
    pick(2)
    world.dialogs[3](2)
    pick(1)
    assertEquals(state(), "false||", "nobody left to watch")
end)

test("no one's asked where the player can't be watched, or for a temp", function()
    local world, _, pick, state = setup({ notFieldWork = true })
    pick(1)
    pick(2)
    assertEquals(state(), "false|10|")
    assertEquals(#world.dialogs, 0)

    world, _, pick, state = setup()
    pick(1)
    pick(4)
    assertEquals(state(), "false|12|")
    assertEquals(#world.dialogs, 0)
end)

test("swapping the crew for Myself keeps the observer only where the player can be watched", function()
    for _, notFieldWork in ipairs({ false, true }) do
        local world, _, pick, state = setup({ notFieldWork = notFieldWork })
        pick(2)
        pick(3)
        world.dialogs[1](2)
        assertEquals(state(), "false|10|11")
        pick(1)
        assertEquals(state(), notFieldWork and "true||" or "true||11")
    end
end)

test("on a job only the player can do, a worker toggles as an observer, or is refused", function()
    local world, _, pick, state = setup({ playerOnly = true })
    pick(2)
    assertEquals(state(), "true||10")
    pick(3)
    assertEquals(state(), "true||10", "one at most")
    pick(4)
    assertEquals(world.infos, 2)
    pick(2)
    assertEquals(state(), "true||")
    assertEquals(#world.dialogs, 0)
end)
