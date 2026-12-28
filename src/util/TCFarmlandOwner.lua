-- Field info's "Owned by" names our farmer (110), not the map's NPC.
--
-- Vanilla's field info box (PlayerHUDUpdater:fieldAddFarmland), the map's
-- field panel (InGameMenuMapFrame:updateFieldInfoBox) and Precision
-- Farming's copy of it all name land nobody owns with
-- farmland:getNPC().title. So getNPC answers, for land one of our farmers
-- holds, with a stand-in that has the farmer's name as its title and the
-- NPC's everything else. Land no farmer holds (or before the farmers are
-- made) keeps the NPC.
--
-- The stand-in isn't the NPC itself, so anything comparing NPCs by
-- identity would miss it; the only such callers are vanilla's contracts,
-- which the mod disables. Farmers are on every machine (TCFarmerLandEvent,
-- renames through TCEditPersonEvent), so the name is right on clients.

TCFarmlandOwner = {}

-- Stands in for the NPC of land the map gave none.
TCFarmlandOwner.NO_NPC = {}

-- npc -> name -> stand-in. One NPC can own land several farmers hold, and
-- the HUD asks every frame, so they're kept rather than made each time.
TCFarmlandOwner.standIns = setmetatable({}, { __mode = "k" })

function TCFarmlandOwner.getStandIn(npc, name)
    local byName = TCFarmlandOwner.standIns[npc]
    if byName == nil then
        byName = {}
        TCFarmlandOwner.standIns[npc] = byName
    end
    if byName[name] == nil then
        byName[name] = setmetatable({ title = name }, { __index = npc })
    end
    return byName[name]
end

function TCFarmlandOwner.getNPC(farmland, superFunc)
    local npc = superFunc(farmland)
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    if tc == nil or tc.Farmers == nil then
        return npc
    end

    local holder = tc.Farmers:getHolder(farmland:getId())
    -- 259: leased land is in nobody's holding, but still its landlord's.
    if holder == nil and tc.LandLeases ~= nil then
        holder = tc.LandLeases:getLandlord(farmland:getId())
    end
    if holder == nil or holder.name == nil or holder.name == "" then
        return npc
    end
    -- Land the map gave no NPC would say "Unknown": the name alone will do.
    return TCFarmlandOwner.getStandIn(npc or TCFarmlandOwner.NO_NPC, holder.name)
end

-- Leased and let land (259, 261) -------------------------------------------
--
-- Vanilla only knows one owner, and calls whoever works the land that. So
-- on land under a lease either way, "Owned by" is put right and a "Leased
-- by" line goes under it, in the field info box and the map's field panel.
-- Precision Farming's copy of the panel adds its lines through the same
-- function, so it's covered.

local function getFarmName(farmId)
    if farmId == g_currentMission:getFarmId() then
        return g_i18n:getText("fieldInfo_ownerYou")
    end
    local farm = g_farmManager:getFarmById(farmId)
    return farm ~= nil and farm.name or ""
end

-- The names of land's owner and of who's leasing it, or nil when it isn't
-- under a lease.
function TCFarmlandOwner.getLeaseNames(farmlandId)
    local tc = g_currentMission.TheContractor
    if tc == nil or tc.Farmers == nil or farmlandId == nil then
        return nil
    end
    local lease = tc.LandLeases ~= nil and tc.LandLeases:getLease(farmlandId) or nil
    if lease ~= nil then
        local landlord = tc.LandLeases:getLandlord(farmlandId)
        if landlord ~= nil then
            return landlord.name, getFarmName(lease.farmId)
        end
    end
    local letting = tc.LandLettings ~= nil and tc.LandLettings:getLetting(farmlandId) or nil
    if letting ~= nil then
        local tenant = tc.LandLettings:getTenant(farmlandId)
        if tenant ~= nil then
            return getFarmName(letting.farmId), tenant.name
        end
    end
    return nil
end

-- Appended to PlayerHUDUpdater.fieldAddFarmland: the "Owned by" line's just
-- been added to the box.
function TCFarmlandOwner.onFieldAddFarmland(_, fieldInfo, box)
    local owner, tenant = TCFarmlandOwner.getLeaseNames(fieldInfo.farmlandId)
    if owner == nil or box.lines == nil then
        return
    end
    local ownedBy = g_i18n:getText("fieldInfo_ownedBy")
    for _, line in ipairs(box.lines) do
        if line.isActive and line.key == ownedBy then
            line.value = owner
            box:addLine(g_i18n:getText("tc_lease_leasedBy"), tenant)
            return
        end
    end
end

-- Overwrites InGameMenuMapFrame.addFieldInfoKeyValue. The frame's fieldInfo
-- is the spot the panel's being filled for.
function TCFarmlandOwner.addFieldInfoKeyValue(frame, superFunc, key, value)
    if frame.fieldInfo ~= nil and key == g_i18n:getText("fieldInfo_ownedBy") then
        local owner, tenant = TCFarmlandOwner.getLeaseNames(frame.fieldInfo.farmlandId)
        if owner ~= nil then
            superFunc(frame, key, owner)
            superFunc(frame, g_i18n:getText("tc_lease_leasedBy"), tenant)
            return
        end
    end
    superFunc(frame, key, value)
end

if PlayerHUDUpdater ~= nil and PlayerHUDUpdater.fieldAddFarmland ~= nil then
    PlayerHUDUpdater.fieldAddFarmland = Utils.appendedFunction(PlayerHUDUpdater.fieldAddFarmland,
        TCFarmlandOwner.onFieldAddFarmland)
end
if InGameMenuMapFrame ~= nil and InGameMenuMapFrame.addFieldInfoKeyValue ~= nil then
    InGameMenuMapFrame.addFieldInfoKeyValue = Utils.overwrittenFunction(InGameMenuMapFrame.addFieldInfoKeyValue,
        TCFarmlandOwner.addFieldInfoKeyValue)
end

Farmland.getNPC = Utils.overwrittenFunction(Farmland.getNPC, TCFarmlandOwner.getNPC)
