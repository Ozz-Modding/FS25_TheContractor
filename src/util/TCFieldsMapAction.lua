-- The map's Recalculate Fields button (265): in a farmland's box on the
-- in-game map, on land that's the player's farm's (leased and let land too).
-- One more entry in the map frame's contextActions, as TCLeaseMapAction's is
-- and after it. When it can't be done the button stays, and the server's
-- answer says why (TheContractorFields).

TCFieldsMapAction = {}

TCFieldsMapAction.frame = nil
TCFieldsMapAction.action = nil

function TCFieldsMapAction.update(frame)
    local action = TCFieldsMapAction.action
    if action == nil or frame ~= TCFieldsMapAction.frame then
        return
    end
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    local farmland = frame.selectedFarmland
    action.isActive = tc ~= nil and tc.Fields ~= nil and farmland ~= nil and
        TheContractorFields.isFarmsLand(g_currentMission:getFarmId(), farmland.id)
end

function TCFieldsMapAction.onClick(frame)
    local farmland = frame ~= nil and frame.selectedFarmland or nil
    if farmland ~= nil and TheContractorFields.sendRequest(farmland.id) then
        -- The box's figures are about to change.
        frame:setMapSelectionItem(nil)
        InGameMenuMapUtil.hideContextBox(frame.contextBoxFarmland)
    end
    return true
end

function TCFieldsMapAction.onLoadMapFinished(frame)
    if frame.contextActions == nil then
        return
    end
    local action = {
        title = g_i18n:getText("tc_fields_mapRecalculate"),
        callback = TCFieldsMapAction.onClick,
        isActive = false,
    }
    table.insert(frame.contextActions, action)
    TCFieldsMapAction.frame = frame
    TCFieldsMapAction.action = action
end

InGameMenuMapFrame.onLoadMapFinished = Utils.appendedFunction(InGameMenuMapFrame.onLoadMapFinished,
    TCFieldsMapAction.onLoadMapFinished)
InGameMenuMapFrame.setMapInputContext = Utils.appendedFunction(InGameMenuMapFrame.setMapInputContext,
    TCFieldsMapAction.update)
