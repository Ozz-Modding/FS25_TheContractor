-- 269: on the in-game map, a farmland with a farmer's yard on it is labelled
-- with the farmer: "Joe Smith (F69)" rather than "69".
--
-- Only how vanilla's label is drawn changes: neither the hotspot's name nor
-- the farmland's is touched, as both are read elsewhere (TCFieldIds.getName).
-- The minimap keeps the number, having no room for names. An extra field's
-- label (266) keeps its own name.
--
-- Client-side and visual only: worked out from the farmers every machine
-- already has. It's re-read as the map's drawn rather than from update(),
-- which doesn't run while the game's paused, so a farmer renamed, retired or
-- re-rolled needs nothing here.

TCYardLabels = {}

TCYardLabels.REFRESH_MS = 500

-- farmlandId -> label, as of refreshedAt (g_time).
TCYardLabels.labels = {}
TCYardLabels.refreshedAt = nil

function TCYardLabels.reset()
    TCYardLabels.labels = {}
    TCYardLabels.refreshedAt = nil
end

-- The F is only for a number: a map can name its farmlands.
function TCYardLabels.format(personName, farmlandName)
    local prefix = string.match(farmlandName, "^%d") ~= nil and "F" or ""
    return string.format("%s (%s%s)", personName, prefix, farmlandName)
end

function TCYardLabels.refresh()
    TCYardLabels.labels = {}
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    if tc == nil or tc.Farmers == nil then
        return
    end
    for _, farmer in ipairs(tc.Farmers:getFarmers()) do
        local farmland = farmer.yardFarmlandId ~= nil and
            g_farmlandManager:getFarmlandById(farmer.yardFarmlandId) or nil
        if farmland ~= nil then
            TCYardLabels.labels[farmland.id] = TCYardLabels.format(farmer.name, farmland:getName())
        end
    end
end

-- What to draw for a farmland's hotspot, or nil to leave it to vanilla.
function TCYardLabels.getLabel(hotspot)
    if hotspot.farmland == nil or hotspot.tcFieldId ~= nil then
        return nil
    end
    if TCYardLabels.refreshedAt == nil or g_time - TCYardLabels.refreshedAt >= TCYardLabels.REFRESH_MS then
        TCYardLabels.refreshedAt = g_time
        TCYardLabels.refresh()
    end
    return TCYardLabels.labels[hotspot.farmland.id]
end

function TCYardLabels.installHooks()
    FarmlandHotspot.render = Utils.overwrittenFunction(FarmlandHotspot.render,
        function(hotspot, superFunc, x, y, rotation, small)
            local label = not small and TCYardLabels.getLabel(hotspot) or nil
            if label == nil then
                return superFunc(hotspot, x, y, rotation, small)
            end
            -- Drawn vanilla's small way: shadowed text without the square,
            -- which only fits a number.
            local name = hotspot.name
            hotspot.name = label
            superFunc(hotspot, x, y, rotation, true)
            hotspot.name = name
        end)
end
