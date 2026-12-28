-- Rolling a look (041): headgear that's blocked is left off, and the rest of
-- its outfit is kept.

local function newConfig(items)
    local config = { items = items, selectedItemIndex = 0, selectedColorIndex = 1 }
    function config:getPossibleItemIndices()
        local indices = {}
        for i in ipairs(self.items) do
            indices[i] = i
        end
        return indices
    end
    function config:getSelectedItem()
        return self.items[self.selectedItemIndex]
    end
    function config:setSelectedItemIndex(index)
        self.selectedItemIndex = index
    end
    function config:getSelectedColorIndex()
        return self.selectedColorIndex
    end
    function config:setSelectedColorIndex(index)
        self.selectedColorIndex = index
    end
    return config
end

-- One female model whose only preset wears `headgearName`.
local function rollWith(headgearName)
    local world = stubs.install()
    Enterable = {}
    world:load("src/util/TCWorkerAppearance.lua")

    PlayerStyle = {
        new = function()
            local style = { disabledOptionsForSelection = {}, configs = {} }
            for _, name in ipairs(TCWorkerAppearance.CONFIG_NAMES) do
                style.configs[name] = newConfig({ [0] = { name = "empty" }, { name = name .. "1" } })
            end
            style.configs.headgear = newConfig({ [0] = { name = "empty" }, { name = headgearName } })
            function style:copyConfigurationFrom(other)
                self.xmlFilename = other.xmlFilename
            end
            function style:getPresets()
                return { { name = "outfit", isSelectable = true, applyToStyle = function(_, target)
                    for _, name in ipairs({ "headgear", "top", "bottom", "footwear", "gloves" }) do
                        target.configs[name]:setSelectedItemIndex(1)
                    end
                end } }
            end
            function style:updateDisabledOptions() end
            function style:isValid()
                return true
            end
            return style
        end,
    }
    PlayerSystem = {
        PLAYER_STYLES = {
            { gender = "female", style = { xmlFilename = "female.xml", isConfigurationLoaded = true } },
        },
    }
    return TCWorkerAppearance.roll("female")
end

test("blocked headgear is left off, the rest of the outfit stays", function()
    local look = rollWith("stihl")
    assertEquals(look.configs.headgear.name, "empty")
    assertEquals(look.configs.top.name, "top1")
    assertEquals(look.configs.gloves.name, "gloves1")
end)

test("other headgear is kept", function()
    assertEquals(rollWith("cap").configs.headgear.name, "cap")
end)
