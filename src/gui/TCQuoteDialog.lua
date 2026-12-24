-- 214: the Quote dialog, for any job priced by quote (TheContractorQuotes),
-- from 102's repair quote. One MultiTextOption picks the price as a share
-- of the going rate (MIN_PERCENT to MAX_PERCENT in STEP steps; for a
-- workshop job every share that comes to MIN_PRICE folded into one
-- "Minimum charge"), and the rows follow it live: the going rate, the
-- price, how the player reads the customer will see it (a chip, with a
-- mouse-over ladder of the bands), how well the farm knows them and what's
-- making them urgent. Issue quote hands it to the server (TCQuoteEvent);
-- the customer answers once.
--
-- Two layouts, one class: a field job's (TCQuoteDialog.xml, the quote
-- alone) and a workshop job's (TCRepairQuoteDialog.xml, 102's: the
-- cheapest fix's parts and wages above, and what the farm's own cheapest
-- plan costs it, the estimated profit and its missing kit among the quote's
-- rows). Rows a layout hasn't are nil and skipped. Same MessageDialog shape
-- as TCAdvertisingDialog, opened from the Inbox's Quote button, laid out
-- with the menu's panel kit.

TCQuoteDialog = {}
local TCQuoteDialog_mt = Class(TCQuoteDialog, MessageDialog)

-- Chips in the Missing kit row; any more upgrades share the last as "+N".
TCQuoteDialog.KIT_CHIPS = 4

-- GUI name by layout.
TCQuoteDialog.LAYOUTS = {
    field = { name = "TCQuoteDialog", xml = "src/gui/TCQuoteDialog.xml" },
    workshop = { name = "TCRepairQuoteDialog", xml = "src/gui/TCRepairQuoteDialog.xml" },
}

TCQuoteDialog.INSTANCES = {}

function TCQuoteDialog.register()
    for layout, def in pairs(TCQuoteDialog.LAYOUTS) do
        local dialog = TCQuoteDialog.new()
        g_gui:loadGui(TheContractor.dir .. def.xml, def.name, dialog)
        TCQuoteDialog.INSTANCES[layout] = dialog
    end
end

-- callback(target, jobId, percent) runs once the quote's been sent.
function TCQuoteDialog.show(job, callback, target)
    local layout = job:isWorkshop() and "workshop" or "field"
    local dialog = TCQuoteDialog.INSTANCES[layout]
    if dialog == nil then
        return
    end

    dialog.farmId = job.farmId
    dialog.jobId = job.id
    dialog.callback = callback
    dialog.callbackTarget = target
    g_gui:showDialog(TCQuoteDialog.LAYOUTS[layout].name)
end

function TCQuoteDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCQuoteDialog_mt)

    self.farmId = nil
    self.jobId = nil
    self.callback = nil
    self.callbackTarget = nil
    self.options = {}
    self.optionIndex = 1

    return self
end

function TCQuoteDialog:onGuiSetupFinished()
    TCQuoteDialog:superClass().onGuiSetupFinished(self)

    self.titleText = self:getDescendantById("dialogTitleElement")
    self.priceOption = self:getDescendantById("priceOption")
    self.goingRateText = self:getDescendantById("goingRateText")
    self.partsText = self:getDescendantById("partsText")
    self.deliveryText = self:getDescendantById("deliveryText")
    self.wagesText = self:getDescendantById("wagesText")
    self.costText = self:getDescendantById("costText")
    self.kitNoteText = self:getDescendantById("kitNoteText")
    self.kitChips = {}
    for i = 1, TCQuoteDialog.KIT_CHIPS do
        local chip = self:getDescendantById("kitChip" .. i)
        if chip ~= nil then
            self.kitChips[i] = { chip = chip, chipText = self:getDescendantById("kitChipText" .. i) }
        end
    end
    self.sendButton = self:getDescendantById("sendButton")
    -- The quote rows: a value and a chip each.
    self.rows = {}
    for _, name in ipairs({ "price", "plan", "profit", "reaction", "urgency" }) do
        local text = self:getDescendantById(name .. "Text")
        if text ~= nil then
            self.rows[name] = {
                text = text,
                chip = self:getDescendantById(name .. "Chip"),
                chipText = self:getDescendantById(name .. "ChipText"),
            }
        end
    end

    -- The bands' ladder over the reaction chip (mouse only: the help page
    -- has it too).
    self.tooltip = TCTooltip.new({
        box = self:getDescendantById("tooltipBox"),
        surface = self:getDescendantById("tooltipSurface"),
        title = self:getDescendantById("tooltipTitle"),
        divider = self:getDescendantById("tooltipDivider"),
        text = self:getDescendantById("tooltipText"),
    }, true)
    local reaction = self.rows.reaction
    if reaction ~= nil and reaction.chip ~= nil then
        self.tooltip:addTarget(reaction.chip, TCQuoteDialog.getBandsTooltipContent)
    end
end

-- The bands, lowest first, and how to read the chip.
function TCQuoteDialog.getBandsTooltipContent()
    local lines = {}
    for _, band in ipairs(TheContractorQuotes.BANDS) do
        table.insert(lines, string.format(g_i18n:getText("tc_quote_bandTip_line"),
            g_i18n:getText("tc_quote_band_" .. band.key), g_i18n:getText("tc_quote_bandTip_" .. band.key)))
    end
    table.insert(lines, "")
    table.insert(lines, g_i18n:getText("tc_quote_bandTip_read"))
    return g_i18n:getText("tc_quote_bandTip_title"), table.concat(lines, "\n")
end

function TCQuoteDialog:getJob()
    return g_currentMission.TheContractor.Jobs:getJob(self.farmId, self.jobId)
end

-- A share as the stepper shows it: "+5%", "0%", "-12.5%".
function TCQuoteDialog.formatPercent(percent)
    local tenths = math.floor(math.abs(percent) * 1000 + 0.5)
    local sign = percent > 0.0001 and "+" or (percent < -0.0001 and "-" or "")
    if tenths % 10 == 0 then
        return string.format("%s%d%%", sign, tenths / 10)
    end
    return string.format("%s%.1f%%", sign, tenths / 10)
end

function TCQuoteDialog:onOpen()
    TCQuoteDialog:superClass().onOpen(self)

    local job = self:getJob()
    self.options = job ~= nil and TheContractorQuotes.getOptions(job) or {}
    local texts = {}
    for _, option in ipairs(self.options) do
        if option.isMinimum then
            table.insert(texts, g_i18n:getText("tc_repairQuote_minimumCharge"))
        elseif math.abs(option.percent) < 0.0001 then
            table.insert(texts, g_i18n:getText("tc_quote_goingRateLabel"))
        else
            table.insert(texts, TCQuoteDialog.formatPercent(option.percent))
        end
    end
    self.priceOption:setTexts(texts)
    self.optionIndex = TheContractorQuotes.getStartIndex(self.options)
    self.priceOption:setState(self.optionIndex)

    if job ~= nil then
        local name = job.workshop ~= nil and job.workshop.vehicleName or job:getDisplayTitle()
        self.titleText:setText(string.format(g_i18n:getText("tc_repairQuote_title"), name or "?"))
    end
    self.tooltip:hide()
    self:refresh()

    FocusManager:setFocus(self.priceOption)
end

function TCQuoteDialog:update(dt)
    TCQuoteDialog:superClass().update(self, dt)
    self.tooltip:update(dt)
end

function TCQuoteDialog:onClickPrice(state)
    self.optionIndex = state
    self:refresh()
end

function TCQuoteDialog:getPercent()
    local option = self.options[self.optionIndex]
    return option ~= nil and option.percent or 0
end

local function money(amount)
    return g_i18n:formatMoney(amount, 0, true, true)
end

-- A quote row's value and chip (the menu's chip tones; no chip for nil).
function TCQuoteDialog:setRow(name, text, chipText, tone)
    local row = self.rows[name]
    if row == nil then
        return
    end
    row.text:setText(text or "")
    local hasChip = chipText ~= nil and chipText ~= ""
    if row.chip == nil then
        return
    end
    row.chip:setVisible(hasChip)
    row.chipText:setVisible(hasChip)
    if hasChip then
        row.chip.color = MenuContractor.CHIP_COLORS[tone] or MenuContractor.CHIP_COLORS.neutral
        row.chipText:setText(chipText)
    end
end

-- What's making the customer urgent, as a value (its reasons), or nil.
function TCQuoteDialog.getUrgencyText(job)
    local urgency = job.quote ~= nil and job.quote.urgency or {}
    if #urgency == 0 then
        return nil
    end
    local names = {}
    for _, key in ipairs(urgency) do
        table.insert(names, g_i18n:getText("tc_quote_urgency_" .. key))
    end
    return table.concat(names, ", ")
end

-- Every row, worked out afresh: the job's synced cost and quote, and (a
-- workshop job) ADS's live view of what the farm can do.
function TCQuoteDialog:refresh()
    local job = self:getJob()
    local isReady = job ~= nil and TheContractorQuotes.isQuotable(job) and
        (job.workshop == nil or TheContractorRepairContracts.isReadyToQuote(job))
    self.sendButton:setDisabled(not isReady)
    if job == nil or job.quote == nil then
        return
    end

    local percent = self:getPercent()
    local goingRate = job:getOfferedPrice()
    if job.workshop ~= nil then
        self.goingRateText:setText(string.format(g_i18n:getText("tc_quote_goingRateRepair"), money(goingRate),
            math.floor(TheContractorRepairContracts.getJobBenchmark(job) * 100 + 0.5)))
        self:refreshWork(job)
    else
        self.goingRateText:setText(money(goingRate))
    end

    local price = TheContractorQuotes.getPriceAt(job, percent)
    local isMinimum = TheContractorQuotes.isMinimumCharge(job, percent)
    self:setRow("price", money(price), isMinimum and g_i18n:getText("tc_repairQuote_minimumCharge") or nil, "info")

    if job.workshop ~= nil then
        self:refreshPlan(job, price)
        self:refreshMissingKit(job)
    end

    local band = TheContractorQuotes.getReadBand(job, percent)
    self:setRow("reaction", g_i18n:getText("tc_quote_familiarity_" .. (job.quote.familiarity or "newCustomer")),
        g_i18n:getText("tc_quote_read_" .. band.key), band.tone)

    local urgencyText = TCQuoteDialog.getUrgencyText(job)
    self:setRow("urgency", urgencyText or g_i18n:getText("tc_quote_urgencyNone"),
        urgencyText ~= nil and g_i18n:getText("tc_quote_urgentChip") or nil, "warn")
end

-- 102's work card: the cheapest fix's parts, their delivery (248) and
-- wages, and their sum.
function TCQuoteDialog:refreshWork(job)
    local factor = TCEconomyScale.getFactor()
    local workshop = job.workshop
    local wages = (workshop.baseLabour or 0) * factor
    local hours = workshop.laborHours or 0
    self.partsText:setText(money((workshop.baseParts or workshop.partsCost or 0) * factor))
    self.deliveryText:setText(money((workshop.baseDelivery or 0) * factor))
    if hours > 0 then
        self.wagesText:setText(string.format(g_i18n:getText("tc_repairQuote_wagesValue"), money(wages), hours,
            money(wages / hours)))
    else
        self.wagesText:setText(money(wages))
    end
    self.costText:setText(money(TheContractorRepairContracts.getJobBaseCost(job) * factor))
end

-- 102's plan and profit: what the farm's own cheapest plan costs it (ADS's
-- checkFarmTools, with anything it can't do subcontracted at the dealer's
-- price; a field breakdown at its field kit only), and what's left of the
-- price.
function TCQuoteDialog:refreshPlan(job, price)
    local cheapestParts = (job.workshop.baseParts or job.workshop.partsCost or 0) * TCEconomyScale.getFactor()
    local vehicle = TheContractorRepairContracts.getVehicle(job)
    local farmPlan = TheContractorRepairContracts.getFarmPlan(job, vehicle)
    local plan = farmPlan ~= nil and farmPlan.plan or nil
    if plan == nil then
        self:setRow("plan", g_i18n:getText("tc_repairQuote_planUnknown"), g_i18n:getText("tc_repair_chipUnknown"),
            "neutral")
        self:setRow("profit", "")
        return
    end
    local planText = string.format(g_i18n:getText("tc_repairQuote_planValue"), money(plan.partsCost))
    if plan.subcontractCost > 0 then
        self:setRow("plan", planText .. " " .. string.format(g_i18n:getText("tc_repairQuote_planSubcontract"),
            money(plan.subcontractCost)), g_i18n:getText("tc_repair_chipSubcontract"), "warn")
    elseif plan.partsCost > cheapestParts + 0.5 then
        self:setRow("plan", planText, g_i18n:getText("tc_repair_chipReplacing"), "warn")
    else
        self:setRow("plan", planText)
    end
    local profit = price - plan.partsCost - plan.subcontractCost
    self:setRow("profit", string.format(g_i18n:getText("tc_repairQuote_profitValue"), money(profit)),
        g_i18n:getText(profit < 0 and "tc_repair_chipLoss" or "tc_repair_chipProfit"), profit < 0 and "bad" or "good")
end

-- The Missing kit row: a red chip per upgrade the farm lacks and a note on
-- what going without means, or a single green "None".
function TCQuoteDialog:refreshMissingKit(job)
    if #self.kitChips == 0 then
        return
    end
    local kit = TheContractorRepairContracts.getMissingKit(job)
    local names, tone = { g_i18n:getText("tc_repairQuote_kitNone") }, "good"
    if kit ~= nil and #kit.names > 0 then
        names, tone = kit.names, "bad"
    end
    local count = #names
    for i, slot in ipairs(self.kitChips) do
        local text = names[i]
        if i == #self.kitChips and count > i then
            text = string.format("+%d", count - i + 1)
        end
        slot.chip:setVisible(text ~= nil)
        slot.chipText:setVisible(text ~= nil)
        if text ~= nil then
            slot.chip.color = MenuContractor.CHIP_COLORS[tone]
            slot.chipText:setText(text)
        end
    end
    self.kitNoteText:setText(kit ~= nil and g_i18n:getText(kit.noteKey) or "")
end

function TCQuoteDialog:onClickOk()
    local job = self:getJob()
    if job == nil or not TheContractorQuotes.isQuotable(job) or
            (job.workshop ~= nil and not TheContractorRepairContracts.isReadyToQuote(job)) then
        return true
    end
    local percent = self:getPercent()
    g_client:getServerConnection():sendEvent(TCQuoteEvent.new(self.farmId, self.jobId, percent))

    self:close()
    if self.callback ~= nil then
        self.callback(self.callbackTarget, self.jobId, percent)
    end
    return false
end

function TCQuoteDialog:onClickBack()
    self:close()
    return false
end

function TCQuoteDialog:onClose()
    self.tooltip:hide()
    TCQuoteDialog:superClass().onClose(self)
end
