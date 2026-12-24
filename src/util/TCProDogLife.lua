-- Pro Dog Life (FS25_ProDogLife, RacheT13) compatibility (255), and the only
-- place this mod touches its globals.
--
-- Its dogs live at placeables of its own (a kennel per breed, or a bed in a
-- dog run), which vanilla's getDoghouse knows nothing of. TCDoghouse asks
-- here where they guard from. The base-game dog house stays vanilla's with
-- the mod in, so that one isn't listed here.
--
-- PDLKennel.kennels holds every placed kennel, bed and cat basket; the dog's
-- life is in the kennel's spec (PDLKennel.getSpec), kept by the server, and
-- its name is the placeable's own (nameCustom). Everything is nil-checked:
-- without the mod, or with a version missing something, there are no dogs.

TCProDogLife = {}

TCProDogLife.MOD_NAME = "FS25_ProDogLife"
TCProDogLife.CAT_BREED = "cat"
-- Months, for a version without PDLCare.ADULT_AT.
TCProDogLife.DEFAULT_ADULT_AT = 10

-- The home has a grown dog living in it: not a cat, not empty (its dog died
-- or was sold) and not a puppy.
local function hasGuardDog(env, spec)
    if spec.dog == nil or spec.dead or spec.breed == TCProDogLife.CAT_BREED then
        return false
    end
    local adultAt = env.PDLCare ~= nil and env.PDLCare.ADULT_AT or TCProDogLife.DEFAULT_ADULT_AT
    return spec.age == nil or spec.age >= adultAt
end

-- The placeable the dog guards from: the run it's been sent to live in, else
-- its own kennel (a bed already stands in its run).
local function getHome(env, kennel, dog)
    if dog.mode ~= "dogrun" then
        return kennel
    end
    local run = dog.runRef
    if run == nil and env.PDLDogRun ~= nil and env.PDLDogRun.findByUniqueId ~= nil then
        run = env.PDLDogRun.findByUniqueId(dog.runId)
    end
    if run == nil or run.isDeleted then
        return kennel
    end
    return run
end

-- The farm's grown dogs: { { node, name (nil without one) }... }.
function TCProDogLife.getGuardDogs(farmId)
    local result = {}
    local env = TheContractorDrivers.getModEnv(TCProDogLife.MOD_NAME)
    local kennelClass = env ~= nil and env.PDLKennel or nil
    if kennelClass == nil or kennelClass.kennels == nil or kennelClass.getSpec == nil then
        return result
    end
    for kennel in pairs(kennelClass.kennels) do
        if not kennel.isDeleted and kennel.getOwnerFarmId ~= nil and kennel:getOwnerFarmId() == farmId then
            local spec = kennelClass.getSpec(kennel)
            if spec ~= nil and hasGuardDog(env, spec) then
                local node = getHome(env, kennel, spec.dog).rootNode
                if node ~= nil and node ~= 0 then
                    table.insert(result, { node = node, name = kennel.nameCustom })
                end
            end
        end
    end
    return result
end
