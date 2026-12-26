-- Tedding a map's own grasses (alfalfa, clover: 181) with an AI helper.
--
-- Vanilla's AI only works the stretches of its course where an implement's
-- height type requirements lie, and Tedder:onLoad asks for GRASS_WINDROW
-- alone, whatever its converter takes. So on a mown clover field the AI
-- found nothing to do and stopped at once with "field not ready", for our
-- crews and the player's own helpers alike (GitHub issue 32, Midwest
-- Moraines). Every windrow the tedder dries into something else is asked
-- for too: not hay or straw, which it turns into themselves, or a worked
-- field would never read as done.
--
-- Tested in tests/test_tedderAI.lua.

TCTedderAI = {}

-- After vanilla's onLoad.
function TCTedderAI.addRequirements(vehicle)
    local spec = vehicle.spec_tedder
    if spec == nil or spec.fillTypeConverters == nil or vehicle.addAIDensityHeightTypeRequirement == nil or
        vehicle.getAIDensityHeightTypeRequirements == nil then
        return
    end
    local asked = {}
    for _, requirement in ipairs(vehicle:getAIDensityHeightTypeRequirements()) do
        asked[requirement.fillType] = true
    end
    for fillTypeIndex, converted in pairs(spec.fillTypeConverters) do
        if converted.targetFillTypeIndex ~= fillTypeIndex and not asked[fillTypeIndex] then
            vehicle:addAIDensityHeightTypeRequirement(fillTypeIndex)
        end
    end
end

-- Installed once: the class outlives a savegame. Vanilla calls a spec's
-- listeners by name (SpecializationUtil.raiseEvent), so this reaches every
-- vehicle type.
if Tedder ~= nil and not Tedder.tcTedderAIHookInstalled then
    Tedder.onLoad = Utils.appendedFunction(Tedder.onLoad, function(vehicle)
        TCTedderAI.addRequirements(vehicle)
    end)
    Tedder.tcTedderAIHookInstalled = true
end
