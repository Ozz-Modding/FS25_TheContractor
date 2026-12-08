-- FS25_MoistureSystem's bale rotting, kept off a live job's bales.
--
-- MoistureSystem rots unwrapped straw and silage bales left out in the rain,
-- lowering their fill level. A straw delivery's (or a bale wrap's) target is
-- set from its laid-out bales as they were, so rain between the layout and
-- the delivery left a job short however many bales were delivered. The bales
-- are the customer's, there for the job, so they don't rot while it's live.
-- Bales a player makes themselves (bale & deliver) are theirs to look after.
--
-- MoistureSystem's BaleRottingSystem.registerExemption (its public API) takes
-- a check it asks on the server for each bale out in the rain. Older
-- versions of the mod don't have it, and then nothing happens here.

TCMoistureSystem = {}

TCMoistureSystem.MOD_NAME = "FS25_MoistureSystem"
TCMoistureSystem.EXEMPTION_KEY = "FS25_TheContractor"

-- How long the set of job bales is kept before it's read again (ms of
-- g_time): the check runs once a second for every bale in the rain.
TCMoistureSystem.CACHE_MS = 1000

local cachedIds = nil
local cachedAt = nil

-- Whether FS25_MoistureSystem is loaded.
function TCMoistureSystem.isInstalled()
    return TheContractorDrivers.getModEnv(TCMoistureSystem.MOD_NAME) ~= nil
end

-- MoistureSystem's bale rotting class, or nil without the mod.
function TCMoistureSystem.getBaleRottingClass()
    local env = TheContractorDrivers.getModEnv(TCMoistureSystem.MOD_NAME)
    return env ~= nil and env.BaleRottingSystem or nil
end

local function getJobBaleIds()
    local now = g_time or 0
    if cachedIds == nil or cachedAt == nil or now - cachedAt >= TCMoistureSystem.CACHE_MS or now < cachedAt then
        local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
        if tc == nil or tc.Jobs == nil then
            return {}
        end
        cachedIds = TheContractorYardBales.getJobBaleIds()
        cachedAt = now
    end
    return cachedIds
end

-- Whether a bale is one of a live job's laid-out bales.
function TCMoistureSystem.isJobBale(bale)
    if bale == nil or bale.uniqueId == nil then
        return false
    end
    return getJobBaleIds()[bale.uniqueId] == true
end

-- Every loadMap: the registration is keyed, so registering again replaces it.
function TCMoistureSystem.install()
    cachedIds = nil
    cachedAt = nil
    local class = TCMoistureSystem.getBaleRottingClass()
    if class == nil then
        return
    end
    if type(class.registerExemption) ~= "function" then
        TCLog.info("TheContractor: FS25_MoistureSystem has no bale exemptions (an older version) - job bales can rot in the rain")
        return
    end
    class.registerExemption(TCMoistureSystem.EXEMPTION_KEY, TCMoistureSystem.isJobBale)
    TCLog.info("TheContractor: FS25_MoistureSystem found - job bales don't rot while their job's live")
end
