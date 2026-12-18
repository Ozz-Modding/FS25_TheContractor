-- A workshop job's checklist (100, 102), as data: what the Workshop tab's
-- checklist rows and the on-foot HUD box (TCRepairChecklistHud) both show,
-- so the two never word it differently. Keys and args only; each caller
-- formats them. Everything's read live from ADS on any machine, and only
-- what the player knows (099): getProgress leaves out faults nobody's found.
--
-- The customer's expectations come with it, as 186 judges them once the
-- job's done (TheContractorRepairContracts.getSubstandardGrade): a part
-- fitted to a component new and OEM (or premium), a consumable no cheaper a
-- tier than it came in with. A consumable still to do says the tier it came
-- in with; anything fitted below standard says so, as a warning, checklist
-- item or not, so the player can put it right before the owner comes for it.

TCRepairChecklist = {}

-- 102: how a fault still to do can be fixed with the farm's own kit:
-- { chipKey, tone, detailKey, detailArg } ("Repair or replace", "Repair",
-- "Replace" with "Repair needs Machine tools" when an upgrade would allow a
-- repair, or "Subcontract" with what it needs), detailKey nil when there's
-- nothing to add. nil without ADS's options for it.
function TCRepairChecklist.getFaultMethod(fault)
    if fault == nil then
        return nil
    end
    local rows = TCADSRepairContracts.getFaultChecklist(fault)
    local repair, replace = rows[1], rows[2]
    local canRepair, canReplace = repair.status == "available", replace.status == "available"
    if canRepair and canReplace then
        return { chipKey = "tc_repair_methodChip_repairOrReplace", tone = "good" }
    elseif canRepair then
        return { chipKey = "tc_repair_methodChip_repair", tone = "good" }
    elseif canReplace then
        if repair.status == "missing" and #repair.missing > 0 then
            return { chipKey = "tc_repair_methodChip_replacement", tone = "warn", detailKey = "tc_repair_repairNeeds",
                detailArg = TCADSRepairContracts.getUpgradeNames(repair.missing) }
        end
        return { chipKey = "tc_repair_methodChip_replacement", tone = "good" }
    end
    local missing = repair.status == "missing" and repair.missing or replace.missing
    local method = { chipKey = "tc_repair_chipSubcontract", tone = "bad" }
    if #missing > 0 then
        method.detailKey, method.detailArg = "tc_repair_fixNeeds", TCADSRepairContracts.getUpgradeNames(missing)
    end
    return method
end

-- The progress in a few words, as a key and its args: "2 of 5 serviced",
-- "1 fixed so far" while a fault may still be hidden, or "Not inspected"
-- before anything's found. progress is TCADSRepairContracts.getProgress's.
function TCRepairChecklist.getProgressSummary(progress, isService)
    if progress.total ~= nil then
        return isService and "tc_repair_progressServiced" or "tc_repair_progressFixed", { progress.fixed, progress.total }
    elseif progress.fixed > 0 then
        return "tc_repair_progressSoFar", { progress.fixed }
    end
    return "tc_repair_progressNotInspected", {}
end

-- The least a part fitted to a component must be (186): new and OEM.
-- Premium's fine too, but the row names only the minimum.
TCRepairChecklist.EXPECTED_PART_TYPE = "OEM"

-- What's been fitted so far and what the consumables came in with:
-- { parts (the list), fitted = { component = { id -> part }, consumable =
-- { id -> part } }, arrivalTiers = { consumableId -> tier } }, from ADS's getFittedParts
-- (which lists a consumable only once its tier isn't what it came in with).
function TCRepairChecklist.getFitted(vehicle)
    local parts = vehicle ~= nil and TCADSRepairContracts.getFittedParts(vehicle) or nil
    local fitted = { parts = parts or {}, fitted = { component = {}, consumable = {} }, arrivalTiers = {} }
    for _, part in ipairs(fitted.parts) do
        local byId = fitted.fitted[part.kind]
        if byId ~= nil and part.id ~= nil then
            byId[part.id] = part
            if part.kind == "consumable" and part.acceptedTier ~= nil then
                fitted.arrivalTiers[part.id] = part.acceptedTier
            end
        end
    end
    return fitted
end

-- The tier a consumable came in with: getFittedParts' acceptedTier once
-- another's gone in, else the one it has now. nil if ADS can't say.
function TCRepairChecklist.getArrivalTier(vehicle, fitted, consumableId)
    if consumableId == nil then
        return nil
    end
    return fitted.arrivalTiers[consumableId] or TCADSRepairContracts.getConsumableTier(vehicle, consumableId)
end

-- ADS's key for what a substandard part fitted is ("Used", "Aftermarket",
-- a consumable's cheaper tier), or nil when it's up to standard.
function TCRepairChecklist.getSubstandardKey(part)
    if part == nil or TheContractorRepairContracts.getSubstandardGrade(part) == nil then
        return nil
    end
    if part.kind == "component" then
        return TCADSRepairContracts.getPartTypeKey(part.used and "USED" or part.partType)
    end
    return TCADSRepairContracts.getTierKey(part.id, part.tier)
end

-- The row for the part quality expected while a fault's still to do:
-- { labelKey, valueKey, partTypeKey (ADS's) }, or nil. Always the same.
function TCRepairChecklist.getPartsExpectation(progress)
    for _, item in ipairs(progress.items or {}) do
        if item.kind == "fault" and not item.done then
            return { labelKey = "tc_repair_expectedParts", valueKey = "tc_repair_expectedPartsValue",
                partTypeKey = TCADSRepairContracts.getPartTypeKey(TCRepairChecklist.EXPECTED_PART_TYPE) }
        end
    end
    return nil
end

-- Every known fault or consumable, what's left first, then what's done,
-- then anything fitted below standard that's on neither list:
-- { { nameKey (ADS's), done, chipKey, tone, detailKey, detailArg, grade,
-- tierKey, substandardKey, extra } }. A done one's chip is Fixed or
-- Serviced; one still to do, for a fault, how the farm's kit can fix it
-- (farmPlan, getFarmPlan's, may be nil), else the service it needs. grade:
-- 116's stock part size, for one still to do. tierKey: ADS's name for the
-- tier a consumable came in with. substandardKey: what was fitted below
-- standard (a warning). vehicle nil: no expectations.
function TCRepairChecklist.getItemRows(progress, farmPlan, vehicle)
    local faultsById = {}
    for _, fault in ipairs(farmPlan ~= nil and farmPlan.faults or {}) do
        faultsById[fault.id] = fault
    end
    local fitted = TCRepairChecklist.getFitted(vehicle)
    local listed = { component = {}, consumable = {} }
    local rows = {}
    for _, done in ipairs({ false, true }) do
        for _, item in ipairs(progress.items or {}) do
            if item.done == done then
                local row = { nameKey = item.nameKey, done = done }
                if done then
                    row.chipKey = item.kind == "consumable" and "tc_repair_chipServiced" or "tc_repair_chipFixed"
                    row.tone = "good"
                else
                    local method = item.kind == "fault" and TCRepairChecklist.getFaultMethod(faultsById[item.id]) or nil
                    if method ~= nil then
                        row.chipKey, row.tone = method.chipKey, method.tone
                        row.detailKey, row.detailArg = method.detailKey, method.detailArg
                    else
                        row.chipKey, row.tone = "tc_repair_methodChip_" .. tostring(item.operation), "info"
                    end
                    row.grade = item.grade
                end
                local part = nil
                if item.kind == "consumable" and item.consumableId ~= nil then
                    listed.consumable[item.consumableId] = true
                    part = fitted.fitted.consumable[item.consumableId]
                    row.tierKey = TCADSRepairContracts.getTierKey(item.consumableId,
                        TCRepairChecklist.getArrivalTier(vehicle, fitted, item.consumableId))
                elseif item.kind == "fault" and item.componentId ~= nil then
                    listed.component[item.componentId] = true
                    part = fitted.fitted.component[item.componentId]
                end
                row.substandardKey = TCRepairChecklist.getSubstandardKey(part)
                if row.substandardKey ~= nil then
                    row.tone = "warn"
                end
                table.insert(rows, row)
            end
        end
    end
    -- In getFittedParts' order: components, then consumables.
    for _, part in ipairs(fitted.parts) do
        local substandardKey = TCRepairChecklist.getSubstandardKey(part)
        if substandardKey ~= nil and listed[part.kind] ~= nil and not listed[part.kind][part.id] then
            table.insert(rows, { nameKey = part.nameKey, done = true, extra = true,
                chipKey = "tc_repair_chipSubstandard", tone = "bad", substandardKey = substandardKey,
                tierKey = part.kind == "consumable" and TCADSRepairContracts.getTierKey(part.id, part.acceptedTier) or nil })
        end
    end
    return rows
end

-- A row's value in the local language, beside its chip: the part's size
-- (116), the tier a consumable still to do came in with, or what was
-- fitted below standard ("Lizard, not Original"); "" for none. withDetail:
-- the fix method's detail too ("Repair needs Machine tools"), for the
-- Workshop tab, where there's room.
function TCRepairChecklist.getValueText(row, withDetail)
    local parts = {}
    if row.grade ~= nil then
        table.insert(parts, string.format(g_i18n:getText("tc_favour_partSize"), row.grade))
    end
    if row.substandardKey ~= nil then
        local fittedText = TCADSRepairContracts.getText(row.substandardKey)
        if row.tierKey ~= nil then
            table.insert(parts, string.format(g_i18n:getText("tc_repair_fittedBelow"), fittedText,
                TCADSRepairContracts.getText(row.tierKey)))
        else
            table.insert(parts, fittedText)
        end
    elseif row.tierKey ~= nil and not row.done then
        table.insert(parts, TCADSRepairContracts.getText(row.tierKey))
    end
    if withDetail and row.detailKey ~= nil and #parts == 0 then
        table.insert(parts, string.format(g_i18n:getText(row.detailKey), row.detailArg))
    end
    return TCRepairChecklist.join(parts)
end

-- "A, B, C" in the local language; "" for none.
function TCRepairChecklist.join(texts)
    local text = texts[1] or ""
    for i = 2, #texts do
        text = string.format(g_i18n:getText("tc_repair_valueJoin"), text, texts[i])
    end
    return text
end

-- The expectation's value: "New OEM", the part type in ADS's words.
function TCRepairChecklist.getPartsExpectationText(expectation)
    return string.format(g_i18n:getText(expectation.valueKey), TCADSRepairContracts.getText(expectation.partTypeKey))
end
