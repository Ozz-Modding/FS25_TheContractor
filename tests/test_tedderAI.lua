-- A tedder's AI looks for every windrow the tedder dries (GitHub issue 32:
-- vanilla's looks for grass alone, so clover read as "field not ready").

local GRASS, HAY, CLOVER, DRY_CLOVER, STRAW = 1, 2, 3, 4, 5

local function addTedder(converters)
    local requirements = {}
    return {
        spec_tedder = { fillTypeConverters = converters },
        addAIDensityHeightTypeRequirement = function(_, fillType)
            table.insert(requirements, { fillType = fillType })
        end,
        getAIDensityHeightTypeRequirements = function() return requirements end,
    }
end

local function setup()
    local world = stubs.install()
    -- As vanilla's: grass, and nothing else.
    Tedder = { onLoad = function(vehicle)
        if vehicle.addAIDensityHeightTypeRequirement ~= nil then
            vehicle:addAIDensityHeightTypeRequirement(GRASS)
        end
    end }
    world:load("src/util/TCTedderAI.lua")
    return world
end

local function getAsked(vehicle)
    local asked = {}
    for _, requirement in ipairs(vehicle:getAIDensityHeightTypeRequirements()) do
        table.insert(asked, requirement.fillType)
    end
    table.sort(asked)
    return table.concat(asked, " ")
end

test("a map's clover is asked for beside grass, once each, and never hay or straw", function()
    setup()
    local tedder = addTedder({
        [GRASS] = { targetFillTypeIndex = HAY }, [HAY] = { targetFillTypeIndex = HAY },
        [CLOVER] = { targetFillTypeIndex = DRY_CLOVER }, [DRY_CLOVER] = { targetFillTypeIndex = DRY_CLOVER },
        [STRAW] = { targetFillTypeIndex = STRAW },
    })
    Tedder.onLoad(tedder)
    assertEquals(getAsked(tedder), GRASS .. " " .. CLOVER)
end)

test("a tedder with no AI is left alone, and the hook goes in once", function()
    local world = setup()
    Tedder.onLoad({ spec_tedder = { fillTypeConverters = { [CLOVER] = { targetFillTypeIndex = DRY_CLOVER } } } })
    local hooked = Tedder.onLoad
    world:load("src/util/TCTedderAI.lua")
    assertEquals(Tedder.onLoad, hooked)
end)
