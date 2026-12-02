-- FS25_MoistureSystem's bale rotting kept off a live job's bales
-- (TCMoistureSystem): reported, a straw delivery laid out before rain came
-- in short (92%) with every bale delivered, the bales having rotted below
-- the volume its target was set from. A live job's laid-out bales are
-- exempt through MoistureSystem's registerExemption; an older
-- MoistureSystem without it, or none at all, changes nothing and breaks
-- nothing. The real TCMoistureSystem and YardBales.getJobBaleIds, with the
-- jobs and MoistureSystem's class faked.

local function setup(env)
    local world = stubs.install()
    TheContractor = { SaveKey = "TheContractor" }
    TheContractorNegotiation = { rollInitialEagerness = function() return 1 end }
    TheContractorJobGeneration = { JOB_TYPES = {} }
    TheContractorRandomEvents = { DONE = "done", WAIT = "wait" }
    TCParking = { DEFAULT_HEIGHT = 4 }
    world:load("src/business/YardBales.lua")

    world.jobsByFarm = { [1] = {} }
    g_currentMission.TheContractor.Jobs = { jobsByFarm = world.jobsByFarm }
    function world:addJob(id, baleIds, terminal)
        local job = {
            id = id,
            spawnedBaleIds = baleIds,
            terminal = terminal == true,
            isTerminal = function(self) return self.terminal end,
        }
        self.jobsByFarm[1][id] = job
        return job
    end

    g_time = 0
    TheContractorDrivers = { getModEnv = function(name) return name == "FS25_MoistureSystem" and env or nil end }
    world:load("src/util/TCMoistureSystem.lua")
    return world
end

-- MoistureSystem's own registry, as BaleRottingSystem has it.
local function newMoistureEnv()
    local class = { exemptions = {} }
    function class.registerExemption(key, isExempt)
        class.exemptions[key] = isExempt
    end
    function class.isBaleExempt(bale)
        for _, isExempt in pairs(class.exemptions) do
            if isExempt(bale) then
                return true
            end
        end
        return false
    end
    return { BaleRottingSystem = class }
end

test("a live job's laid-out bales are exempt, other bales aren't", function()
    local env = newMoistureEnv()
    local world = setup(env)
    world:addJob(1, { "bale1", "bale2" })
    TCMoistureSystem.install()
    local class = env.BaleRottingSystem
    assertTrue(class.isBaleExempt({ uniqueId = "bale1" }))
    assertTrue(class.isBaleExempt({ uniqueId = "bale2" }))
    assertTrue(not class.isBaleExempt({ uniqueId = "bale3" }))
    assertTrue(not class.isBaleExempt({}))
end)

test("a finished job's bales rot again", function()
    local env = newMoistureEnv()
    local world = setup(env)
    local job = world:addJob(1, { "bale1" })
    TCMoistureSystem.install()
    local class = env.BaleRottingSystem
    assertTrue(class.isBaleExempt({ uniqueId = "bale1" }))
    job.terminal = true
    g_time = g_time + TCMoistureSystem.CACHE_MS
    assertTrue(not class.isBaleExempt({ uniqueId = "bale1" }))
end)

test("a job laid out after the last look is picked up", function()
    local env = newMoistureEnv()
    local world = setup(env)
    TCMoistureSystem.install()
    local class = env.BaleRottingSystem
    assertTrue(not class.isBaleExempt({ uniqueId = "bale1" }))
    world:addJob(1, { "bale1" })
    g_time = g_time + TCMoistureSystem.CACHE_MS
    assertTrue(class.isBaleExempt({ uniqueId = "bale1" }))
end)

test("registering again on the next load replaces, never adds", function()
    local env = newMoistureEnv()
    setup(env)
    TCMoistureSystem.install()
    TCMoistureSystem.install()
    local count = 0
    for _ in pairs(env.BaleRottingSystem.exemptions) do
        count = count + 1
    end
    assertEquals(count, 1)
end)

test("an older MoistureSystem without exemptions is left alone", function()
    local env = { BaleRottingSystem = {} }
    setup(env)
    TCMoistureSystem.install()
    assertEquals(env.BaleRottingSystem.exemptions, nil)
end)

test("without MoistureSystem nothing happens", function()
    setup(nil)
    TCMoistureSystem.install()
    assertEquals(TCMoistureSystem.getBaleRottingClass(), nil)
end)

test("before the jobs exist no bale is a job's", function()
    local env = newMoistureEnv()
    setup(env)
    TCMoistureSystem.install()
    g_currentMission.TheContractor.Jobs = nil
    assertTrue(not TCMoistureSystem.isJobBale({ uniqueId = "bale1" }))
end)
