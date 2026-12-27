-- The order of the construction menu's Contractor tab: our items first, in
-- modDesc's order, then any other mod's. Vanilla lists items in the order
-- they loaded, which is modDesc's, but shop sorting mods sort the whole store
-- by price, and as all our markers are free they come out in any order.
--
-- The menu's own lists are reordered each time it builds them, never the
-- store's: a sorting mod keeps the order it gave the shop.

TCConstructionOrder = {}

local function getFileName(path)
    return string.match(path, "([^/\\]+)$")
end

-- Our store items' places in modDesc, by their xml's file name.
function TCConstructionOrder.getPlaces()
    local places = {}
    for index, item in ipairs(g_storeManager.modStoreItems or {}) do
        if item.customEnvironment == TheContractor.modName then
            places[getFileName(item.xmlFilename)] = index
        end
    end
    return places
end

-- A tab's items (the construction screen's own list), reordered in place if
-- any are ours.
function TCConstructionOrder.sortTab(items, places)
    local ours, others = {}, {}
    for index, item in ipairs(items) do
        local storeItem = item.storeItem
        local place = storeItem ~= nil and storeItem.customEnvironment == TheContractor.modName and
            places[getFileName(storeItem.xmlFilename)] or nil
        if place ~= nil then
            table.insert(ours, { item = item, place = place, index = index })
        else
            table.insert(others, item)
        end
    end
    if #ours == 0 then
        return
    end
    table.sort(ours, function(a, b)
        if a.place ~= b.place then
            return a.place < b.place
        end
        return a.index < b.index
    end)
    for index, entry in ipairs(ours) do
        items[index] = entry.item
    end
    for index, item in ipairs(others) do
        items[#ours + index] = item
    end
end

function TCConstructionOrder.sortScreen(screen)
    local places = TCConstructionOrder.getPlaces()
    for _, tabs in pairs(screen.items or {}) do
        for _, items in pairs(tabs) do
            TCConstructionOrder.sortTab(items, places)
        end
    end
end

-- loadMap. On the screen itself, as TCParking.installConstructionScreenHook
-- is; the GUI outlives a savegame, so the original's kept and wrapped afresh.
function TCConstructionOrder.install()
    local screen = g_constructionScreen
    if screen == nil or screen.rebuildData == nil then
        return
    end
    if screen.tcOriginalRebuildData == nil then
        screen.tcOriginalRebuildData = rawget(screen, "rebuildData") or false
    end
    screen.rebuildData = function(self, ...)
        (self.tcOriginalRebuildData or ConstructionScreen.rebuildData)(self, ...)
        TCConstructionOrder.sortScreen(self)
    end
end
