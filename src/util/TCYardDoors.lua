-- Gates and doors on farms nobody owns open for everyone (252, issue #63).
--
-- A placeable's animated objects (PlaceableAnimatedObjects) only show their
-- prompt to a farm that can access the placeable's owner. A building that's
-- bought with its farmland belongs to AccessHandler.NOBODY until then, which
-- refuses every farm, so a load in a gated yard can't be got at. Vanilla's
-- own fence gates go by the farmland instead, and open for anyone while
-- nobody owns it: this gives buildings' doors the same rule.
--
-- Only the prompt is opened up. The owner stays NOBODY, so nothing else the
-- building does is the farm's to use, and an animated object's other
-- conditions (its opening hours, a door that needs another open) still hold.
-- A building a player farm owns is refused as before.
--
-- Vanilla asks on the player's own machine only, and AnimatedObjectEvent
-- takes the opening to the server, so there's nothing to sync.

TCYardDoors = {}

function TCYardDoors.getCanTriggerAnimatedObject(placeable, superFunc, animatedObject)
    if superFunc(placeable, animatedObject) then
        return true
    end
    return placeable:getOwnerFarmId() == AccessHandler.NOBODY and
        g_currentMission:getFarmId() ~= FarmManager.SPECTATOR_FARM_ID
end

-- Placeable types take the function when they're finalized, after the mods'
-- scripts are sourced, so patching the specialization here reaches them all.
if PlaceableAnimatedObjects ~= nil and PlaceableAnimatedObjects.getCanTriggerAnimatedObject ~= nil then
    PlaceableAnimatedObjects.getCanTriggerAnimatedObject = Utils.overwrittenFunction(
        PlaceableAnimatedObjects.getCanTriggerAnimatedObject, TCYardDoors.getCanTriggerAnimatedObject)
end
