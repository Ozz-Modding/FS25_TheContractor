-- Gates and doors on farms nobody owns (252). Vanilla's own check is faked
-- as it's written: only the owner itself, or everyone's.

local SPECTATOR = 0

local function setup(playerFarmId)
    local world = stubs.install()
    FarmManager = FarmManager or {}
    FarmManager.SPECTATOR_FARM_ID = SPECTATOR
    g_currentMission.getFarmId = function()
        return playerFarmId
    end
    PlaceableAnimatedObjects = {
        getCanTriggerAnimatedObject = function(self)
            local owner = self:getOwnerFarmId()
            return owner == AccessHandler.EVERYONE or owner == playerFarmId
        end,
    }
    world:load("src/util/TCYardDoors.lua")
    return world
end

local function canOpen(ownerFarmId)
    local placeable = {
        getOwnerFarmId = function()
            return ownerFarmId
        end,
    }
    return PlaceableAnimatedObjects.getCanTriggerAnimatedObject(placeable, {})
end

test("a door on a farm nobody owns opens", function()
    setup(1)
    assertEquals(true, canOpen(AccessHandler.NOBODY))
end)

test("vanilla's own answer stands for owned and public buildings", function()
    setup(1)
    assertEquals(true, canOpen(1))
    assertEquals(true, canOpen(AccessHandler.EVERYONE))
    assertEquals(false, canOpen(2))
end)

test("a player on no farm doesn't get nobody's doors", function()
    setup(SPECTATOR)
    assertEquals(false, canOpen(AccessHandler.NOBODY))
end)
