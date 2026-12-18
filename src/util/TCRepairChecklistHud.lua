-- The checklist box for a workshop job's machine (100, from a player's
-- RmRepairChecklist script): looking on foot at a customer's machine in for
-- work (or its attachment, 121) shows the Workshop tab's checklist in a HUD
-- info box of its own, beside vanilla's box for the vehicle, so the job's
-- progress can be followed without the menu: the progress, then what's left
-- with how to fix each, then what's done (TCRepairChecklist, the tab's own
-- rows, so only what the player knows: 099).
--
-- Only the local player's farm's jobs, and only while ADS's repair
-- contracts are on. Client-side and visual only, read from what every
-- machine already has, so nothing's saved or sent. The lines are rebuilt
-- at most every REFRESH_MS (ADS's progress isn't free to read), then
-- drawn every frame, since the HUD hides a box not shown since its last
-- draw. One box per PlayerHUDUpdater, made the first time it's needed and
-- destroyed with vanilla's boxes.

TCRepairChecklistHud = {}

TCRepairChecklistHud.REFRESH_MS = 1000

-- The local farm's open workshop job whose machine (or attachment) this
-- vehicle is, or nil.
function TCRepairChecklistHud.findJob(vehicle)
    local tc = g_currentMission ~= nil and g_currentMission.TheContractor or nil
    local repairContracts = tc ~= nil and tc.RepairContracts or nil
    if vehicle == nil or repairContracts == nil or not TCADSRepairContracts.isActive() then
        return nil
    end
    local job = repairContracts:getJobForVehicle(vehicle)
    if job == nil or job.farmId ~= g_currentMission:getFarmId() then
        return nil
    end
    return job
end

-- The box for a job, as data: { titleKey, lines = { { labelKey or
-- nameKey (ADS's), valueKey, valueArgs, expectation, row, isWarning } } },
-- or nil when the machine's gone or ADS has no view of it. A line has a
-- valueKey (the progress), an expectation (the parts row) or a checklist
-- row (TCRepairChecklist.getItemRows', its chip and value). The progress
-- line's a warning until every fault's known, as is a row with a warn or
-- bad chip: a fault the farm's kit can't fix as it should, or a part
-- fitted below what the customer expects (186).
function TCRepairChecklistHud.getContent(job)
    local vehicle = TheContractorRepairContracts.getVehicle(job)
    if vehicle == nil then
        return nil
    end
    -- 116: a favour's farmer has said what's wrong.
    local progress = TCADSRepairContracts.getProgress(vehicle, TheContractorRepairContracts.isFavourJob(job))
    if progress == nil then
        return nil
    end
    local isService = job.workshop.kind == "maintenance"
    local summaryKey, summaryArgs = TCRepairChecklist.getProgressSummary(progress, isService)
    local lines = {
        { labelKey = "tc_jobDetails_progress", valueKey = summaryKey, valueArgs = summaryArgs,
            isWarning = progress.total == nil },
    }
    local expectation = TCRepairChecklist.getPartsExpectation(progress)
    if expectation ~= nil then
        table.insert(lines, { labelKey = expectation.labelKey, expectation = expectation, isWarning = false })
    end
    -- 102: a breakdown's judged at its field places (getFarmPlan's).
    local farmPlan = TheContractorRepairContracts.getFarmPlan(job, vehicle)
    for _, row in ipairs(TCRepairChecklist.getItemRows(progress, farmPlan, vehicle)) do
        table.insert(lines, { nameKey = row.nameKey, row = row, isWarning = row.tone == "warn" or row.tone == "bad" })
    end
    return { titleKey = "tc_repair_kindChip_" .. TheContractorRepairContracts.getWorkKey(job), lines = lines }
end

-- The content in the local language: { title, lines = { { label, value,
-- isWarning } } }. A row's chip leads its value ("Top up, Original",
-- "Replace, Size M, Original", "Serviced, Lizard, not Original").
function TCRepairChecklistHud.format(content)
    local lines = {}
    for _, line in ipairs(content.lines) do
        local label = line.labelKey ~= nil and g_i18n:getText(line.labelKey) or TCADSRepairContracts.getText(line.nameKey)
        local value
        if line.row ~= nil then
            local texts = { g_i18n:getText(line.row.chipKey) }
            local valueText = TCRepairChecklist.getValueText(line.row, false)
            if valueText ~= "" then
                table.insert(texts, valueText)
            end
            value = TCRepairChecklist.join(texts)
        elseif line.expectation ~= nil then
            value = TCRepairChecklist.getPartsExpectationText(line.expectation)
        else
            value = string.format(g_i18n:getText(line.valueKey), unpack(line.valueArgs or {}))
        end
        table.insert(lines, { label = label, value = value, isWarning = line.isWarning == true })
    end
    return { title = g_i18n:getText(content.titleKey), lines = lines }
end

-- The updater's cached box text for a vehicle, rebuilt when it's another
-- vehicle or REFRESH_MS old; nil for no box.
function TCRepairChecklistHud.getCached(updater, vehicle)
    local cache = updater.tcRepairChecklist
    if cache == nil then
        cache = {}
        updater.tcRepairChecklist = cache
    end
    local now = g_time or 0
    if cache.vehicle ~= vehicle or cache.builtAt == nil or now < cache.builtAt or
            now - cache.builtAt >= TCRepairChecklistHud.REFRESH_MS then
        cache.vehicle, cache.builtAt = vehicle, now
        local job = TCRepairChecklistHud.findJob(vehicle)
        cache.content = job ~= nil and TCRepairChecklistHud.getContent(job) or nil
        cache.text = cache.content ~= nil and TCRepairChecklistHud.format(cache.content) or nil
    end
    return cache.text
end

function TCRepairChecklistHud.getBox(updater)
    if updater.tcRepairChecklistBox == nil then
        local hud = g_currentMission ~= nil and g_currentMission.hud or nil
        if hud == nil or hud.infoDisplay == nil or InfoDisplayKeyValueBox == nil then
            return nil
        end
        updater.tcRepairChecklistBox = hud.infoDisplay:createBox(InfoDisplayKeyValueBox)
    end
    return updater.tcRepairChecklistBox
end

-- Appended to PlayerHUDUpdater.update (every frame the player's on foot),
-- as TCAuctionLotHud is.
function TCRepairChecklistHud.onUpdate(updater)
    if Platform == nil or Platform.playerInfo == nil or not Platform.playerInfo.showVehicleInfo or
            not updater.isVehicle or updater.object == nil then
        return
    end
    local text = TCRepairChecklistHud.getCached(updater, updater.object)
    local box = text ~= nil and TCRepairChecklistHud.getBox(updater) or nil
    if box == nil then
        return
    end
    box:clear()
    box:setTitle(text.title)
    for _, line in ipairs(text.lines) do
        box:addLine(line.label, line.value, line.isWarning)
    end
    box:showNextFrame()
end

-- Appended to PlayerHUDUpdater.delete: the box goes with vanilla's.
function TCRepairChecklistHud.onDelete(updater)
    local box = updater.tcRepairChecklistBox
    local hud = g_currentMission ~= nil and g_currentMission.hud or nil
    if box ~= nil and hud ~= nil and hud.infoDisplay ~= nil then
        hud.infoDisplay:destroyBox(box)
    end
    updater.tcRepairChecklistBox = nil
    updater.tcRepairChecklist = nil
end

if PlayerHUDUpdater ~= nil and PlayerHUDUpdater.update ~= nil then
    PlayerHUDUpdater.update = Utils.appendedFunction(PlayerHUDUpdater.update, TCRepairChecklistHud.onUpdate)
end
if PlayerHUDUpdater ~= nil and PlayerHUDUpdater.delete ~= nil then
    PlayerHUDUpdater.delete = Utils.appendedFunction(PlayerHUDUpdater.delete, TCRepairChecklistHud.onDelete)
end
