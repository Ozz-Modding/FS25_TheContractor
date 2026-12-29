-- The settings page's Re-roll farmers button (268), under the farmerAcres
-- setting: the farmers are thrown away and the land's shared out again
-- between new ones, each with about that much (Farmers:regenerate, which
-- says what goes with them). For the host or an admin.

TCFarmerReroll = {}

-- This machine's player pressed the button and hasn't had the answer yet.
TCFarmerReroll.isPending = false

-- About how many farmers the setting would make now. The same on every
-- machine.
function TCFarmerReroll.getNewCount()
    local S = TheContractorFarmerSplit
    local farmlands = S.getEligibleFarmlands()
    local totalAcres = 0
    for _, farmland in ipairs(farmlands) do
        totalAcres = totalAcres + farmland.acres
    end
    return S.getFarmerCount(totalAcres, S.getTargetAcres(), #farmlands)
end

local function showProblem()
    local problem = TheContractorFarmers.getRegenerateProblem()
    if problem == nil then
        return false
    end
    InfoDialog.show(g_i18n:getText("tc_farmerReroll_problem_" .. problem))
    return true
end

-- The button (local player): asks first, since it can't be undone.
function TCFarmerReroll.askLocalPlayer()
    if not TheContractorSettings.getCanLocalPlayerChange() or showProblem() then
        return
    end
    YesNoDialog.show(TCFarmerReroll.onAnswered, nil, string.format(g_i18n:getText("tc_farmerReroll_confirm"),
        TCFarmerReroll.getNewCount(), #g_currentMission.TheContractor.Farmers:getFarmers()))
end

function TCFarmerReroll.onAnswered(yes)
    if not yes or showProblem() then
        return
    end
    TCFarmerReroll.isPending = true
    g_client:getServerConnection():sendEvent(TCRerollFarmersEvent.new())
end

-- Server: TCRerollFarmersEvent, from the host or an admin. Returns whether
-- they were re-rolled.
function TCFarmerReroll.run()
    if TheContractorFarmers.getRegenerateProblem() ~= nil then
        return false
    end
    g_currentMission.TheContractor.Farmers:regenerate(TheContractorFarmerSplit.getTargetAcres())
    return true
end

-- Every machine: the new farmers are in (Farmers:regenerate, applyState).
function TCFarmerReroll.onDone()
    if TCFarmerReroll.isPending then
        TCFarmerReroll.isPending = false
        InfoDialog.show(string.format(g_i18n:getText("tc_farmerReroll_done"),
            #g_currentMission.TheContractor.Farmers:getFarmers()))
    end
end
