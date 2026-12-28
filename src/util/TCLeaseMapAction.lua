-- The map's lease button (259): a farmland's box on the in-game map gets
-- "Lease from <farmer>" beside Buy on land a farmer holds, or "Manage lease"
-- in place of Sell on land the player's farm leases. On the farm's own land
-- (261) it's "Let this land" beside Sell, or "Manage letting" once it's
-- advertised or let. One more entry in the
-- map frame's contextActions, as TCYardMapAction's is. Where leasing would be
-- refused the button stays and says why when it's picked, so a player finds
-- out what's in the way.

TCLeaseMapAction = {}

-- Two leases on one field would clash, so with this mod in, only ours that
-- are already running are shown.
TCLeaseMapAction.OTHER_MOD = "FS25_FieldLeasing"

TCLeaseMapAction.TITLE_KEYS = { manage = "tc_lease_manageTitle", let = "tc_letting_mapLet",
    manageLetting = "tc_letting_manageTitle" }

TCLeaseMapAction.frame = nil
TCLeaseMapAction.action = nil

function TCLeaseMapAction.hasOtherMod()
    return g_modIsLoaded ~= nil and g_modIsLoaded[TCLeaseMapAction.OTHER_MOD] == true
end

local function getLeases()
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    return tc ~= nil and tc.LandLeases or nil
end

local function getLettings()
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    return tc ~= nil and tc.LandLettings or nil
end

-- What the button does for a farm on a farmland: "manage", "lease" (and the
-- farmer it's from), 261's "let" and "manageLetting", or nil for no button.
function TCLeaseMapAction.getMode(farmId, farmlandId)
    local leases = getLeases()
    if leases == nil or farmId == nil or farmId == FarmlandManager.NO_OWNER_FARM_ID then
        return nil
    end
    local lease = leases:getLease(farmlandId)
    if lease ~= nil then
        return lease.farmId == farmId and "manage" or nil
    end
    local lettings = getLettings()
    local letting = lettings ~= nil and (lettings:getLetting(farmlandId) or lettings:getAdvert(farmlandId)) or nil
    if letting ~= nil then
        return letting.farmId == farmId and "manageLetting" or nil
    end
    if TCLeaseMapAction.hasOtherMod() or not TheContractorLandLeases.isOn() then
        return nil
    end
    local ownerFarmId = g_farmlandManager:getFarmlandOwner(farmlandId)
    if ownerFarmId ~= FarmlandManager.NO_OWNER_FARM_ID then
        return ownerFarmId == farmId and lettings ~= nil and "let" or nil
    end
    local farmer = g_currentMission.TheContractor.Farmers:getHolder(farmlandId)
    if farmer == nil then
        return nil
    end
    return "lease", farmer
end

function TCLeaseMapAction.update(frame)
    local action = TCLeaseMapAction.action
    if action == nil or frame ~= TCLeaseMapAction.frame then
        return
    end
    action.isActive = false
    local farmland = frame.selectedFarmland
    if farmland == nil then
        return
    end
    local mode, farmer = TCLeaseMapAction.getMode(g_currentMission:getFarmId(), farmland.id)
    if getLeases() ~= nil and getLeases():getLease(farmland.id) ~= nil then
        frame.contextActions[InGameMenuMapFrame.ACTIONS.BUY].isActive = false
        frame.contextActions[InGameMenuMapFrame.ACTIONS.SELL].isActive = false
    end
    if getLettings() ~= nil and getLettings():getLetting(farmland.id) ~= nil then
        frame.contextActions[InGameMenuMapFrame.ACTIONS.BUY].isActive = false
    end
    if mode == nil then
        return
    end
    if mode == "lease" then
        action.title = string.format(g_i18n:getText("tc_lease_mapLease"), farmer.name)
    else
        action.title = g_i18n:getText(TCLeaseMapAction.TITLE_KEYS[mode])
    end
    action.isActive = true
end

function TCLeaseMapAction.onClick(frame)
    local farmland = frame ~= nil and frame.selectedFarmland or nil
    local farmId = g_currentMission:getFarmId()
    local mode = farmland ~= nil and TCLeaseMapAction.getMode(farmId, farmland.id) or nil
    if mode == "manage" then
        TCManageLeaseDialog.show(farmland.id, TCLeaseMapAction.closeBox)
    elseif mode == "manageLetting" then
        getLettings():manage(farmland.id, TCLeaseMapAction.closeBox)
    elseif mode == "let" then
        local problem = not TheContractorLandLeases.canLocalPlayerManage() and
            TheContractorLandLettings.PROBLEM.NO_PERMISSION or getLettings():getLetProblem(farmId, farmland.id)
        if problem ~= nil then
            TheContractorLandLettings.showProblem(problem)
        else
            TCLetDialog.show(farmland.id, TCLeaseMapAction.closeBox)
        end
    elseif mode == "lease" then
        local problem = not TheContractorLandLeases.canLocalPlayerManage() and
            TheContractorLandLeases.PROBLEM.NO_PERMISSION or getLeases():getLeaseProblem(farmId, farmland.id)
        if problem ~= nil then
            TheContractorLandLeases.showProblem(problem)
        else
            TCLeaseDialog.show(farmland.id, TCLeaseMapAction.closeBox)
        end
    end
    return true
end

-- The player's asked for something: the box goes, as it does after vanilla's
-- Buy and Sell, since what it offers is about to change.
function TCLeaseMapAction.closeBox()
    local frame = TCLeaseMapAction.frame
    if frame ~= nil then
        frame:setMapSelectionItem(nil)
        InGameMenuMapUtil.hideContextBox(frame.contextBoxFarmland)
    end
end

-- A lease changed (any machine): an open box shows the button as it is now.
function TCLeaseMapAction.refresh()
    local frame = TCLeaseMapAction.frame
    if frame == nil or frame.selectedFarmland == nil or frame.contextButtonListFarmland == nil then
        return
    end
    TCLeaseMapAction.update(frame)
    frame.contextButtonListFarmland:reloadData()
end

function TCLeaseMapAction.onLoadMapFinished(frame)
    if frame.contextActions == nil then
        return
    end
    local action = {
        title = g_i18n:getText("tc_lease_manageTitle"),
        callback = TCLeaseMapAction.onClick,
        isActive = false,
    }
    table.insert(frame.contextActions, action)
    TCLeaseMapAction.frame = frame
    TCLeaseMapAction.action = action
end

InGameMenuMapFrame.onLoadMapFinished = Utils.appendedFunction(InGameMenuMapFrame.onLoadMapFinished,
    TCLeaseMapAction.onLoadMapFinished)
InGameMenuMapFrame.setMapInputContext = Utils.appendedFunction(InGameMenuMapFrame.setMapInputContext,
    TCLeaseMapAction.update)
