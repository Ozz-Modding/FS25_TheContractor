-- Top-level "Contractor" in-game menu page: ten sub-tabs (Overview, Inbox,
-- Jobs, Staff, Finances, Logbook, Supplies, Auction on an auction's sale
-- day, Workshop while FS25_AdvancedDamageSystem is loaded, and Show in the
-- agricultural show's month). Structure mirrors FS25_RedTape/src/gui/MenuRedTape.lua's own
-- top-level page + subCategory-tab pattern.

MenuContractor = {}
MenuContractor._mt = Class(MenuContractor, TabbedMenuFrameElement)

-- Overview is tab 1 (and so the default tab on first open): it's the only
-- tab reachable before a farm has a company, since that's where "Create
-- Company" lives. Once a company exists it's the central status page —
-- company name, reputation tier/progress, and (012) active advertising
-- state plus the buy-a-level buttons; job history/reputation-over-time
-- land once 008's data is wired up for display here.
MenuContractor.SUB_CATEGORY = {
    OVERVIEW = 1,
    INBOX = 2,
    -- 133: the Calendar until then.
    JOBS = 3,
    STAFF = 4,
    FINANCES = 5,
    LOGBOOK = 6,
    SUPPLIES = 7,
    -- 138: the machinery auction's catalogue, for every farm (no company
    -- needed: anyone can bid).
    AUCTION = 8,
    -- 100: ADS repair contracts being worked on. Kept last: it's hidden
    -- without ADS, which only works for the last tab (onFrameOpen).
    WORKSHOP = 9,
    -- 165: the agricultural show, in its month: timetable and results.
    SHOW = 10,
}

-- How often, at most, the open tab redraws for data from the server
-- (refreshOpenTab).
MenuContractor.DATA_REFRESH_MS = 500

MenuContractor.HEADER_SLICES = {
    [MenuContractor.SUB_CATEGORY.INBOX] = "gui.icon_ingameMenu_contracts",
    [MenuContractor.SUB_CATEGORY.JOBS] = "gui.icon_ingameMenu_calendar",
    [MenuContractor.SUB_CATEGORY.STAFF] = "gui.icon_ingameMenu_animals",
    [MenuContractor.SUB_CATEGORY.OVERVIEW] = "gui.icon_ingameMenu_finances",
    [MenuContractor.SUB_CATEGORY.FINANCES] = "gui.icon_ingameMenu_prices",
    [MenuContractor.SUB_CATEGORY.LOGBOOK] = "gui.icon_ingameMenu_handToolsOverview",
    [MenuContractor.SUB_CATEGORY.SUPPLIES] = "gui.icon_ingameMenu_productionChains",
    [MenuContractor.SUB_CATEGORY.AUCTION] = "gui.icon_ingameMenu_map",
    [MenuContractor.SUB_CATEGORY.WORKSHOP] = "gui.icon_ingameMenu_options",
    [MenuContractor.SUB_CATEGORY.SHOW] = "gui.icon_ingameMenu_animals",
}

MenuContractor.HEADER_TITLES = {
    [MenuContractor.SUB_CATEGORY.INBOX] = "tc_header_inbox",
    [MenuContractor.SUB_CATEGORY.JOBS] = "tc_header_jobs",
    [MenuContractor.SUB_CATEGORY.STAFF] = "tc_header_staff",
    [MenuContractor.SUB_CATEGORY.OVERVIEW] = "tc_header_overview",
    [MenuContractor.SUB_CATEGORY.FINANCES] = "tc_header_finances",
    [MenuContractor.SUB_CATEGORY.LOGBOOK] = "tc_header_logbook",
    [MenuContractor.SUB_CATEGORY.SUPPLIES] = "tc_header_supplies",
    [MenuContractor.SUB_CATEGORY.AUCTION] = "tc_header_auction",
    [MenuContractor.SUB_CATEGORY.WORKSHOP] = "tc_header_workshop",
    [MenuContractor.SUB_CATEGORY.SHOW] = "tc_header_show",
}

-- An absolute (monotonic) day without its year, for a list or a chip with
-- no room for it. At one day per month it's just the month: "August 1" reads
-- as August of year 1.
local function formatMonotonicDayShort(day)
    return TCCalendar.formatDayShort(day)
end

-- The same, with the year when it isn't this one.
local function formatMonotonicDay(day)
    return TCCalendar.isInAnotherYear(day) and TCCalendar.formatDay(day) or TCCalendar.formatDayShort(day)
end

-- A job's due day (its targetPeriod and targetDayInPeriod are the same day,
-- all there is until an old save's deadline is resolved).
local function getJobDueDay(job)
    return job.deadlineDay or TheContractorJobs.getNextOccurrenceDay(job.targetPeriod, job.targetDayInPeriod)
end

-- A job's due date for a list, without the year, and for a details row, with
-- it when it isn't this one.
local function formatJobDueShort(job)
    return formatMonotonicDayShort(getJobDueDay(job))
end

local function formatJobDueDate(job)
    return formatMonotonicDay(getJobDueDay(job))
end

-- Compact per-tier tractor rating for a list cell (e.g. "S5 M1 L8"), as
-- opposed to Staff.lua's own formatTierCapability (console/log), which
-- spells out each tier name in full. The Staff tab's own list dropped this
-- column (044 follow-up) - the details panel's tractor chips show it.
local TIER_ABBREVIATIONS = { small = "S", medium = "M", large = "L" }
local function formatTierListCell(tierCapability)
    local parts = {}
    for _, tier in ipairs(TheContractorWorker.TIERS) do
        table.insert(parts, TIER_ABBREVIATIONS[tier] .. tostring(tierCapability[tier] or TheContractorWorker.TIER_FLOOR))
    end
    return table.concat(parts, " ")
end
-- Also used by TCDriverPickerDialog's worker list (037).
MenuContractor.formatTierListCell = formatTierListCell

-- 044: "Planting 6" - one operation skill and its rating.
local function formatSkill(skill, rating)
    return string.format("%s %d", g_i18n:getText("tc_skill_" .. skill), rating)
end
MenuContractor.formatSkill = formatSkill

-- 044: a worker's best operation skill for a list cell, e.g. "Baling 9" -
-- the column only has room for one; the whole set is in the details panel.
local LIST_SKILL_COUNT = 1

-- Busy machines the allocation warning names before it cuts the list short.
local MAX_BUSY_MACHINES_SHOWN = 3
local function formatBestSkillsCell(worker)
    local parts = {}
    for i, entry in ipairs(worker:getSkillsByRating()) do
        if i > LIST_SKILL_COUNT then
            break
        end
        table.insert(parts, formatSkill(entry.skill, entry.rating))
    end
    return table.concat(parts, ", ")
end

-- Status chips (043): the fill for each tone. Deep, muted fills under a
-- white label, after FS25_AdvancedDamageSystem's value badges — they replace
-- the old coloured status text, which read poorly on the grey rows.
MenuContractor.CHIP_COLORS = {
    good = { 0.12, 0.36, 0.08, 1 },
    info = { 0.08, 0.24, 0.40, 1 },
    warn = { 0.45, 0.30, 0.03, 1 },
    bad = { 0.45, 0.09, 0.06, 1 },
    neutral = { 0.17, 0.17, 0.18, 1 },
    -- 093: a player-driven job, named for its player, so it can't be taken
    -- for a hired crew waiting to set off.
    player = { 0.30, 0.15, 0.42, 1 },
}

-- Shows text on a chip (a RoundCorner plus the Text over it) in the given
-- tone, or hides the chip for nil/"". The chip profiles have no per-state
-- colours, so setting .color covers selected/highlighted rows too.
local function setChip(chip, chipText, text, tone)
    local visible = text ~= nil and text ~= ""
    chip:setVisible(visible)
    chipText:setVisible(visible)
    if visible then
        chip.color = MenuContractor.CHIP_COLORS[tone] or MenuContractor.CHIP_COLORS.neutral
        chipText:setText(text)
    end
end
-- For our dialogs (259).
MenuContractor.setChip = setChip

-- Allocation pickers' tick box (replaces the old "[X] " / "[ ] " prefix):
-- bright green when picked, an empty grey square when not.
local CHECKBOX_ON_COLOR = { 0.30, 0.62, 0.06, 1 }
local CHECKBOX_OFF_COLOR = { 0.22, 0.22, 0.23, 1 }
local function setAllocationCheckBox(checkBox, checked)
    checkBox.color = checked and CHECKBOX_ON_COLOR or CHECKBOX_OFF_COLOR
end

local STATUS_CHIP_TONES = {
    idle = "neutral",
    assigned = "good",
    driving = "info",
    cooldown = "neutral",
    sick = "bad",
    holiday = "info",
    training = "info",
    -- 170: at the show for the ploughing match.
    atShow = "info",
    -- 097: an idle worker's place in the day (TheContractorWorkingHours.
    -- getDisplayStatus).
    atHome = "neutral",
    comingIn = "info",
    stayingLate = "info",
    -- 131.
    onBreak = "info",
    -- Idle, but busy on an ADS workshop job (TCADSWorkshop.isWorking).
    inWorkshop = "good",
    -- 216: out on a job to watch, not as crew.
    observing = "info",
}

local function getWorkerStatusTone(status)
    return STATUS_CHIP_TONES[status] or "neutral"
end

-- Tier ratings are 1-10, nil when the worker can't do that size at all.
local function getTierChipTone(rating)
    if rating == nil then
        return "neutral"
    elseif rating >= 7 then
        return "good"
    elseif rating >= 4 then
        return "info"
    end
    return "warn"
end

-- 049: invoice status chips. Paid ones are only in the invoice history.
local INVOICE_STATUS_TONES = {
    outstanding = "info",
    paid = "good",
    overdue = "warn",
    writtenOff = "bad",
    pursuing = "info",
}

-- 051: overhead status chips (see getOverheadStatus).
local OVERHEAD_STATUS_TONES = {
    active = "good",
    mandatory = "info",
    cancelled = "warn",
    lapsing = "warn",
    notNeeded = "neutral",
    notTaken = "neutral",
}

local function getQualityChipTone(qualityScore)
    if qualityScore >= 80 then
        return "good"
    elseif qualityScore >= 60 then
        return "warn"
    end
    return "bad"
end

-- Inbox message (050) action buttons, in the order of the message's
-- actions - TheContractorInbox.MAX_ACTIONS of them.
MenuContractor.MESSAGE_ACTION_INPUTS = {
    InputAction.MENU_ACTIVATE,
    InputAction.MENU_EXTRA_1,
    InputAction.MENU_EXTRA_2,
}

-- 054: the certificate the Staff tab shows and books - the only one so far.
MenuContractor.TRAINING_CERT = "spraying"

function MenuContractor.new(i18n)
    local self = MenuContractor:superClass().new(nil, MenuContractor._mt)
    self.name = "MenuContractor"
    self.i18n = i18n
    self.menuButtonInfo = {}

    return self
end

function MenuContractor:initialize()
    MenuContractor:superClass().initialize(self)

    for i, tab in pairs(self.subCategoryTabs) do
        tab:getDescendantByName("background").getIsSelected = function()
            return i == self:getSubCategory()
        end
        function tab.getIsSelected()
            return i == self:getSubCategory()
        end
    end

    self.btnBack = {
        inputAction = InputAction.MENU_BACK
    }
    self.btnNextPage = {
        inputAction = InputAction.MENU_PAGE_NEXT,
        text = g_i18n:getText("ui_ingameMenuNext"),
        callback = self.onPageNext
    }
    self.btnPrevPage = {
        inputAction = InputAction.MENU_PAGE_PREV,
        text = g_i18n:getText("ui_ingameMenuPrev"),
        callback = self.onPagePrevious
    }

    self.btnCreateCompany = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_actions_createButton"),
        callback = function()
            self:onClickCreateCompany()
        end
    }

    -- 245: only with a company in another save to bring (getMenuButtonInfo).
    self.btnImportCompany = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = g_i18n:getText("tc_import_button"),
        callback = function()
            self:onClickImportCompany()
        end
    }

    -- Opens the advertising purchase dialog (027), where level and duration
    -- are picked. Always enabled once a company exists: the dialog itself
    -- explains why a given choice can't be bought (tier lock, funds).
    -- 282.
    self.btnConfigureCompany = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = g_i18n:getText("tc_configure_button"),
        callback = function()
            self:onClickConfigureCompany()
        end
    }
    self.btnBuyAdvertising = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_advertising_buyButton"),
        callback = function()
            self:onClickBuyAdvertising()
        end
    }

    -- 233: the Supplies tab's Bales view: advertise the highlighted bales
    -- (TCBaleAdvertDialog), or take their advert down.
    self.btnAdvertiseBales = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_baleAdvert_advertiseButton"),
        callback = function()
            self:onClickAdvertiseBales()
        end
    }
    self.btnWithdrawBaleAdvert = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = g_i18n:getText("tc_baleAdvert_withdrawButton"),
        callback = function()
            self:onClickWithdrawBaleAdvert()
        end
    }
    -- 279: the Bales view's lower table: buy the highlighted farmer's bales
    -- (TCBuyBalesDialog).
    self.btnBuyBales = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_baleSales_buyButton"),
        callback = function()
            self:onClickBuyBales()
        end
    }
    -- 236: and a supply agreement's row can be called off.
    self.btnCancelBaleSupply = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = g_i18n:getText("tc_baleSupply_cancelButton"),
        callback = function()
            self:onClickCancelBaleSupply()
        end
    }

    -- Inbox (013) accept/decline — same bottom-bar pattern as the
    -- advertising button above, only appended while a job row is selected
    -- (see getMenuButtonInfo).
    self.btnAcceptJob = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_inbox_acceptButton"),
        callback = function()
            self:onClickAcceptJob()
        end
    }
    self.btnDeclineJob = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = g_i18n:getText("tc_inbox_declineButton"),
        callback = function()
            self:onClickDeclineJob()
        end
    }

    self.menuButtonInfoDefault = { self.btnBack, self.btnNextPage, self.btnPrevPage }
    for _, category in pairs(MenuContractor.SUB_CATEGORY) do
        self.menuButtonInfo[category] = self.menuButtonInfoDefault
    end

    -- Overview tab gets the Create Company button appended, but only while
    -- the farm has no company yet (see getMenuButtonInfo) — following
    -- FS25_RedTape/src/gui/MenuRedTape.lua's own bottom-bar action-button
    -- pattern (e.g. its Grants tab), rather than an in-page GUI button.
    self.menuButtonInfoOverviewNoCompany = { self.btnBack, self.btnNextPage, self.btnPrevPage, self.btnCreateCompany }
    self.menuButtonInfoOverviewCanImport = { self.btnBack, self.btnNextPage, self.btnPrevPage, self.btnCreateCompany,
        self.btnImportCompany }

    -- Once a company exists, the Create Company button is replaced by the
    -- Buy Advertising button.
    self.menuButtonInfoOverviewWithCompany = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnBuyAdvertising, self.btnConfigureCompany }

    -- 214: a quoted job (field work, a repair contract) is only ever
    -- quoted for, in the Quote dialog: Quote takes Accept's place.
    self.btnQuote = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_inbox_quoteButton"),
        callback = function()
            self:onClickQuote()
        end
    }
    self.menuButtonInfoInboxQuote = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnQuote, self.btnDeclineJob }
    -- 214: a job with a fixed price (116's favour, council work, a yard
    -- job) is taken on or not, never quoted for.
    self.menuButtonInfoInboxFixedPrice = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnAcceptJob, self.btnDeclineJob }

    -- Inbox messages (050): one button per action of the highlighted
    -- message, labelled and listed by updateInboxMessageDetails.
    self.btnMessageActions = {}
    for i, inputAction in ipairs(MenuContractor.MESSAGE_ACTION_INPUTS) do
        self.btnMessageActions[i] = {
            inputAction = inputAction,
            text = "",
            callback = function()
                self:onClickMessageAction(i)
            end
        }
    end
    self.menuButtonInfoInboxMessage = self.menuButtonInfoDefault

    -- Staff (017) — hire a selected candidate, or release a selected roster
    -- worker. Mutually exclusive: selecting in one of staffTable's two views
    -- (see onClickStaffView) always clears the other view's selection, so
    -- only one of these two button sets is ever relevant at a time (see
    -- getMenuButtonInfo).
    self.btnHireWorker = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_staff_hireButton"),
        callback = function()
            self:onClickHireWorker()
        end
    }
    self.btnReleaseWorker = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_staff_releaseButton"),
        callback = function()
            self:onClickReleaseWorker()
        end
    }
    -- 066: everything else for the highlighted roster worker - edit, a
    -- bonus (056), a pay rise (058), training (054) - is one Manage button
    -- with a list (onClickManageWorker). The bottom bar has a fixed number
    -- of slots (six seen in-game) and silently drops anything past them.
    self.btnManageWorker = {
        inputAction = InputAction.MENU_ACCEPT,
        text = g_i18n:getText("tc_staff_manageButton"),
        callback = function()
            self:onClickManageWorker()
        end
    }
    self.menuButtonInfoStaffWithCandidateSelection = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnHireWorker }
    self.menuButtonInfoStaffWithRosterSelection = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnReleaseWorker, self.btnManageWorker }
    -- 201: book someone from the agency; a temp has no Release (a booking
    -- runs its length), only Manage.
    self.btnBookTemp = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_agency_bookButton"),
        callback = function()
            self:onClickBookTemp()
        end
    }
    self.menuButtonInfoStaffWithAgencySelection = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnBookTemp }
    self.menuButtonInfoStaffWithTempSelection = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnManageWorker }

    -- 090: an office row in the roster - hire someone into a vacancy, or
    -- release the person there and manage them (edit, train).
    self.btnHireOffice = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_office_hireButton"),
        callback = function()
            self:onClickHireOffice()
        end
    }
    self.btnReleaseOffice = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_staff_releaseButton"),
        callback = function()
            self:onClickReleaseOffice()
        end
    }
    self.btnManageOffice = {
        inputAction = InputAction.MENU_ACCEPT,
        text = g_i18n:getText("tc_staff_manageButton"),
        callback = function()
            self:onClickManageOffice()
        end
    }
    self.menuButtonInfoStaffOfficeVacant = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnHireOffice }
    self.menuButtonInfoStaffOfficeEmployed = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnReleaseOffice, self.btnManageOffice }

    -- 111: the Others view - edit the highlighted farmer or the official.
    self.btnEditPerson = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_people_editButton"),
        callback = function()
            self:onClickEditPerson()
        end
    }
    self.menuButtonInfoStaffPerson = { self.btnBack, self.btnNextPage, self.btnPrevPage, self.btnEditPerson }
    -- 122: and a farmer's machines.
    self.btnPersonMachines = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = g_i18n:getText("tc_fleet_machinesButton"),
        callback = function()
            self:onClickPersonMachines()
        end
    }
    self.menuButtonInfoStaffFarmer = { self.btnBack, self.btnNextPage, self.btnPrevPage, self.btnEditPerson,
        self.btnPersonMachines }

    -- Finances (049) - write off the highlighted invoice, only while it's
    -- overdue (see getMenuButtonInfo).
    self.btnWriteOffInvoice = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_finances_writeOffButton"),
        callback = function()
            self:onClickWriteOffInvoice()
        end
    }
    -- 053: or pursue it, with legal cover or a solicitor.
    self.btnPursueInvoice = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = g_i18n:getText("tc_legal_pursueButton"),
        callback = function()
            self:onClickPursueInvoice()
        end
    }
    self.menuButtonInfoFinancesWithOverdue = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnWriteOffInvoice, self.btnPursueInvoice }

    -- 259: the highlighted lease's dialog.
    self.btnManageLease = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_lease_manageTitle"),
        callback = function()
            self:onClickManageLease()
        end
    }
    self.menuButtonInfoFinancesLease = { self.btnBack, self.btnNextPage, self.btnPrevPage, self.btnManageLease }
    -- 261: or the highlighted let or advertised land's.
    self.btnManageLetting = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_letting_manageTitle"),
        callback = function()
            self:onClickManageLetting()
        end
    }
    self.menuButtonInfoFinancesLetting = { self.btnBack, self.btnNextPage, self.btnPrevPage, self.btnManageLetting }

    -- Overheads (051), acting on the highlighted overhead: take one out
    -- (annual or monthly), cancel it, undo a cancel, or switch its billing
    -- from the next renewal. Which ones show depends on its state (see
    -- getMenuButtonInfo); the switch button's label says which way.
    self.btnEnableOverheadAnnual = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_overheads_enableAnnualButton"),
        callback = function()
            self:onClickEnableOverhead(TheContractorOverheads.BILLING.ANNUAL)
        end
    }
    self.btnEnableOverheadMonthly = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = g_i18n:getText("tc_overheads_enableMonthlyButton"),
        callback = function()
            self:onClickEnableOverhead(TheContractorOverheads.BILLING.MONTHLY)
        end
    }
    self.btnCancelOverhead = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_overheads_cancelButton"),
        callback = function()
            self:onClickCancelOverhead()
        end
    }
    self.btnKeepOverhead = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_overheads_keepButton"),
        callback = function()
            self:onClickKeepOverhead()
        end
    }
    self.btnSwitchOverheadBilling = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = "",
        callback = function()
            self:onClickSwitchOverheadBilling()
        end
    }
    -- 070: an overhead with levels of cover can change level from renewal.
    self.btnChangeOverheadLevel = {
        inputAction = InputAction.MENU_EXTRA_2,
        text = g_i18n:getText("tc_overheads_changeLevelButton"),
        callback = function()
            self:onClickChangeOverheadLevel()
        end
    }
    self.menuButtonInfoOverheadNotTaken = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnEnableOverheadAnnual, self.btnEnableOverheadMonthly }
    self.menuButtonInfoOverheadActive = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnCancelOverhead, self.btnSwitchOverheadBilling }
    self.menuButtonInfoOverheadActiveLevels = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnCancelOverhead, self.btnSwitchOverheadBilling, self.btnChangeOverheadLevel }
    self.menuButtonInfoOverheadMandatory = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnSwitchOverheadBilling }
    self.menuButtonInfoOverheadCancelled = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnKeepOverhead }


    -- Jobs tab (133): nothing of its own until a job's highlighted.
    self.menuButtonInfo[MenuContractor.SUB_CATEGORY.JOBS] = { self.btnBack, self.btnNextPage, self.btnPrevPage }

    -- Allocation (018) — opens the allocation panel for whichever job is
    -- highlighted in jobsTable, only shown while that job is still
    -- `accepted` and ready (132) - an allocated or in-progress job has
    -- nothing left to allocate. Confirm/Cancel replace the whole button set
    -- while the panel itself is open (see getMenuButtonInfo).
    self.btnAllocateJob = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = g_i18n:getText("tc_allocation_allocateButton"),
        callback = function()
            self:onClickOpenAllocation()
        end
    }
    self.btnAllocateConfirm = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_allocation_confirmButton"),
        callback = function()
            self:onClickConfirmAllocation()
        end
    }
    self.btnAllocateCancel = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = g_i18n:getText("tc_allocation_cancelButton"),
        callback = function()
            self:onClickCancelAllocation()
        end
    }
    -- Selects/deselects the equipment row currently highlighted in
    -- allocationEquipmentTable — one button for both, its label flipped by
    -- updateAllocationEquipmentToggleButton. A bottom-bar action rather
    -- than reacting to list clicks, so it works the same on a gamepad. It
    -- shares its key with the worker toggle: only the one for the list with
    -- the cursor is shown (getMenuButtonInfo).
    self.btnAllocateToggleEquipment = {
        inputAction = InputAction.MENU_CANCEL,
        text = g_i18n:getText("tc_allocation_selectEquipmentButton"),
        callback = function()
            self:onClickToggleAllocationEquipment()
        end
    }
    self.menuButtonInfoJobsWithAllocatableJob = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnAllocateJob }
    -- 093: who's on the highlighted job and how it's going. Shares Allocate's
    -- key: Allocate only shows for an `accepted` job, Job details for an
    -- allocated or in-progress one.
    self.btnJobDetails = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = g_i18n:getText("tc_jobDetails_button"),
        callback = function()
            self:onClickJobDetails()
        end
    }
    self.menuButtonInfoJobsWithJob = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnJobDetails }
    -- 203: a job on one of the farm's own fields, whatever's highlighted,
    -- and cancelling a highlighted one that's not yet allocated. Added to
    -- the sets above by getJobsButtonInfo. 204: posting one to the other
    -- companies or taking a post back share the cancel button's slot (the
    -- bar's full): one action shows as itself, more as Manage job
    -- (onClickOwnJob).
    self.btnNewOwnJob = {
        inputAction = InputAction.MENU_EXTRA_2,
        text = g_i18n:getText("tc_ownJob_newButton"),
        callback = function()
            self:onClickNewOwnJob()
        end
    }
    self.btnOwnJob = {
        inputAction = InputAction.MENU_CANCEL,
        text = g_i18n:getText("tc_ownJob_removeButton"),
        callback = function()
            self:onClickOwnJob()
        end
    }
    -- Same idea for allocationWorkerTable's highlighted row (035): workers
    -- are picked with a button rather than by highlighting, since a
    -- haulage job takes two of them. See onClickToggleAllocationWorker.
    self.btnAllocateToggleWorker = {
        inputAction = InputAction.MENU_CANCEL,
        text = g_i18n:getText("tc_allocation_selectWorkerButton"),
        callback = function()
            self:onClickToggleAllocationWorker()
        end
    }
    self.menuButtonInfoJobsAllocating = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnAllocateConfirm, self.btnAllocateCancel, self.btnAllocateToggleWorker }
    self.menuButtonInfoJobsAllocatingEquipment = { self.btnBack, self.btnNextPage, self.btnPrevPage,
        self.btnAllocateConfirm, self.btnAllocateCancel, self.btnAllocateToggleEquipment }

    -- Jobs tab (133): the listed jobs (TCJobList), which view of them
    -- (jobsViewSelector) and the highlighted one's id.
    self.jobsView = "all"
    self.listedJobs = {}
    self.selectedJobId = nil

    -- Completed-jobs history under the job's details (029 follow-up): every
    -- completed job, most recent first. The highlighted row's report shows
    -- straight away (no button), so moving through the list on a gamepad is
    -- all it takes.
    self.completedJobs = {}
    self.selectedCompletedJobId = nil

    -- Allocation (018): opened via btnAllocateJob against whichever job is
    -- highlighted in jobsTable, closed via confirm/cancel. nil
    -- allocatingJobId means the right-hand panel shows the job's details
    -- (jobsDetailContainer); non-nil swaps it for allocationContainer
    -- (see refreshAllocationState/onClickCancelAllocation). Worker selection
    -- is an ordered list of worker ids (035 - a haulage job takes two), empty
    -- meaning "do it myself" (row 1 of allocationWorkerTable, workerId nil,
    -- matching Job.assignedWorkerId's own nil-means-player convention).
    -- Equipment selection is a set keyed by row key (role:vehicleId - a
    -- tractor can be listed both as a field tractor and as the haulage
    -- tractor), since a job may need more than one piece of equipment (an
    -- implement plus a tractor to pull it) and SmoothList only natively
    -- supports a single highlighted index.
    self.allocatingJobId = nil
    self.allocationWorkerRows = {}
    self.allocationEquipmentRows = {}
    self.allocationSelectedWorkerIds = {}
    self.allocationMyselfPicked = false
    self.allocationSelectedEquipmentKeys = {}
    self.allocationHighlightedWorkerIndex = nil
    self.allocationHighlightedEquipmentIndex = nil

    self.inboxJobs = {}
    self.selectedInboxJobId = nil
    -- 050: messages, in their own table above the job offers'. One of the
    -- two is selected at a time: whichever table has focus.
    self.inboxMessages = {}
    self.selectedInboxMessageId = nil

    -- Staff (017): staffTable is reused for both the Roster and Candidates
    -- views (see onClickStaffView/refreshStaffState) rather than two
    -- separate SmoothLists, since only one view is ever visible at a time.
    self.staffView = "roster"
    self.rosterWorkers = {}
    self.candidateList = {}
    self.selectedRosterWorkerId = nil
    self.selectedCandidateId = nil
    -- 090: the office rows after the workers in the roster view, { role,
    -- member } (member nil for a vacancy), and the highlighted one's role.
    self.officeRows = {}
    self.selectedOfficeRole = nil
    -- 111: the Others view's rows (TheContractorFarmers:getPeopleRows) and
    -- the highlighted person's id.
    self.personRows = {}
    self.selectedPersonId = nil

    self.inboxTable:setDataSource(self)
    self.inboxTable:setDelegate(self)
    self.inboxMessageTable:setDataSource(self)
    self.inboxMessageTable:setDelegate(self)
    -- Down off the messages goes to the job offers, and back up.
    FocusManager:linkElements(self.inboxMessageTable, FocusManager.BOTTOM, self.inboxTable)
    FocusManager:linkElements(self.inboxTable, FocusManager.TOP, self.inboxMessageTable)

    self.jobsTable:setDataSource(self)
    self.jobsTable:setDelegate(self)
    self.jobsCompletedTable:setDataSource(self)
    self.jobsCompletedTable:setDelegate(self)

    self.allocationWorkerTable:setDataSource(self)
    self.allocationWorkerTable:setDelegate(self)
    self.allocationEquipmentTable:setDataSource(self)
    self.allocationEquipmentTable:setDelegate(self)

    -- The two allocation pickers only lead to each other (vanilla's
    -- Production tab does the same). Left to itself FocusManager goes to
    -- whatever lies nearest, which is the jobs list, and moving onto that
    -- picks another job and closes the panel. Leaving is the Cancel button.
    FocusManager:linkElements(self.allocationWorkerTable, FocusManager.LEFT, nil)
    FocusManager:linkElements(self.allocationWorkerTable, FocusManager.RIGHT, self.allocationEquipmentTable)
    FocusManager:linkElements(self.allocationWorkerTable, FocusManager.TOP, nil)
    FocusManager:linkElements(self.allocationWorkerTable, FocusManager.BOTTOM, nil)
    FocusManager:linkElements(self.allocationEquipmentTable, FocusManager.LEFT, self.allocationWorkerTable)
    FocusManager:linkElements(self.allocationEquipmentTable, FocusManager.RIGHT, nil)
    FocusManager:linkElements(self.allocationEquipmentTable, FocusManager.TOP, nil)
    FocusManager:linkElements(self.allocationEquipmentTable, FocusManager.BOTTOM, nil)

    self.staffTable:setDataSource(self)
    self.staffTable:setDelegate(self)

    -- Finances (049): the farm's unpaid invoices, oldest due first.
    self.invoiceList = {}
    self.selectedInvoiceId = nil

    self.financesInvoiceTable:setDataSource(self)
    self.financesInvoiceTable:setDelegate(self)

    -- 051: the Finances list shows invoices or overheads (financesView,
    -- switched by financesViewSelector), like the Staff tab's two views.
    -- overheadRows is every registered overhead, in registration order.
    self.financesView = "invoices"
    self.overheadRows = {}
    self.selectedOverheadKey = nil

    self.financesOverheadTable:setDataSource(self)
    self.financesOverheadTable:setDelegate(self)

    -- 259: or the land the farm's leasing, letting or advertising (261):
    -- { kind ("lease", "letting" or "advert"), farmlandId, record }.
    self.leaseRows = {}
    self.selectedLeaseFarmlandId = nil

    self.financesLeaseTable:setDataSource(self)
    self.financesLeaseTable:setDelegate(self)

    -- Logbook (060): Jobs or Vehicles (logbookView, switched by
    -- logbookViewSelector), each with its own list, and one detail list for
    -- whichever's highlighted. Jobs can be filtered and vehicles sorted from
    -- the bottom bar, and each view jumps to the matching entry in the
    -- other (see getLogbookButtonInfo).
    self.logbookView = "jobs"
    self.logbookJobs = {}
    self.selectedLogbookJobId = nil
    self.logbookJobFilterIndex = 1
    self.logbookJobFilters = {}
    self.logbookVehicleRows = {}
    self.selectedLogbookVehicleId = nil
    self.logbookVehicleSortIndex = 1
    self.logbookDetailRows = {}
    self.logbookDetailIndex = nil

    self.btnLogbookFilter = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = "",
        callback = function()
            self:onClickLogbookFilter()
        end
    }
    self.btnLogbookSort = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = "",
        callback = function()
            self:onClickLogbookSort()
        end
    }
    self.btnLogbookOpenVehicle = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_logbook_openVehicleButton"),
        callback = function()
            self:onClickLogbookOpenVehicle()
        end
    }
    self.btnLogbookOpenJob = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_logbook_openJobButton"),
        callback = function()
            self:onClickLogbookOpenJob()
        end
    }
    -- Which machines are parked (267) and Park all (159), in a dialog: the
    -- bar's full with the Job log button in it.
    self.btnLogbookParking = {
        inputAction = InputAction.MENU_EXTRA_2,
        text = g_i18n:getText("tc_parking_menuButton"),
        callback = function()
            self:onClickLogbookParking()
        end
    }

    self.logbookJobTable:setDataSource(self)
    self.logbookJobTable:setDelegate(self)
    self.logbookVehicleTable:setDataSource(self)
    self.logbookVehicleTable:setDelegate(self)
    self.logbookDetailTable:setDataSource(self)
    self.logbookDetailTable:setDelegate(self)

    -- Supplies (064): the farm's supplies, or FS25_AdvancedDamageSystem's
    -- consumables/spare parts (suppliesView, from getSuppliesViews), with
    -- one detail list for the highlighted row. Read live, so the tab
    -- refreshes itself while it's showing (see update).
    self.suppliesView = "supplies"
    self.suppliesViews = {}
    self.suppliesRows = {}
    -- 279: the Bales view's second table, farmers' bales for sale. One
    -- highlight between the two: activeSupplyTable is the one that has it.
    self.baleSaleRows = {}
    self.activeSupplyTable = self.suppliesTable
    self.selectedSupplyKey = nil
    self.suppliesDetailRows = {}
    self.suppliesRefreshMs = 0

    self.suppliesTable:setDataSource(self)
    self.suppliesTable:setDelegate(self)
    self.suppliesBaleTable:setDataSource(self)
    self.suppliesBaleTable:setDelegate(self)
    self.suppliesBaleSaleTable:setDataSource(self)
    self.suppliesBaleSaleTable:setDelegate(self)
    -- Down off the farm's bales goes to the farmers', and back up.
    FocusManager:linkElements(self.suppliesBaleTable, FocusManager.BOTTOM, self.suppliesBaleSaleTable)
    FocusManager:linkElements(self.suppliesBaleSaleTable, FocusManager.TOP, self.suppliesBaleTable)
    self.suppliesDetailTable:setDataSource(self)
    self.suppliesDetailTable:setDelegate(self)

    -- Workshop (100): the farm's accepted ADS repair contracts, with the
    -- highlighted one's checklist. ADS's progress is live, so the tab
    -- refreshes itself while it's showing (see update). workshopView
    -- (workshopViewSelector) swaps in the last completed ones instead.
    self.workshopView = "current"
    self.workshopJobs = {}
    self.selectedWorkshopJobId = nil
    self.workshopDetailRows = {}

    self.workshopTable:setDataSource(self)
    self.workshopTable:setDelegate(self)
    self.workshopDetailTable:setDataSource(self)
    self.workshopDetailTable:setDelegate(self)

    -- Auction (138): the sale's lots by number, read only, with the
    -- highlighted one's details. Show on map while there's an auction.
    self.auctionLots = {}
    self.selectedAuctionLotNumber = nil
    self.auctionDetailRows = {}
    -- The highlighted lot's specifications column (cloned from its
    -- template), and which lot it was filled for.
    self.auctionSpecElements = {}
    self.auctionSpecsShownFor = nil
    self.btnAuctionShowOnMap = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_auction_showOnMap"),
        callback = function()
            self:onClickAuctionShowOnMap()
        end
    }
    self.menuButtonInfoAuction = { self.btnBack, self.btnNextPage, self.btnPrevPage, self.btnAuctionShowOnMap }

    self.auctionTable:setDataSource(self)
    self.auctionTable:setDelegate(self)
    self.auctionDetailTable:setDataSource(self)
    self.auctionDetailTable:setDelegate(self)

    -- Show (165): the day's timetable and the results. Show on map while
    -- there's a show. 167: the farm's livestock entries below the
    -- timetable; Enter while entries are open (animals, or 170's worker in
    -- the ploughing), and Withdraw (entries open) or the Judge's card
    -- (judged) on the highlighted entry.
    self.showTimetableRows = {}
    self.showResultRows = {}
    self.showHighlightedIndex = nil
    self.btnShowShowOnMap = {
        inputAction = InputAction.MENU_ACTIVATE,
        text = g_i18n:getText("tc_auction_showOnMap"),
        callback = function()
            self:onClickShowShowOnMap()
        end
    }
    self.btnShowEnter = {
        inputAction = InputAction.MENU_EXTRA_1,
        text = g_i18n:getText("tc_showEntry_button"),
        callback = function()
            self:onClickShowEnter()
        end
    }
    self.btnShowWithdraw = {
        inputAction = InputAction.MENU_EXTRA_2,
        text = g_i18n:getText("tc_showEntry_withdrawButton"),
        callback = function()
            self:onClickShowWithdraw()
        end
    }
    self.btnShowCard = {
        inputAction = InputAction.MENU_EXTRA_2,
        text = g_i18n:getText("tc_showCard_button"),
        callback = function()
            self:onClickShowCard()
        end
    }
    -- 169: a ploughing plot's scorecard, once the results are in.
    self.btnShowPloughCard = {
        inputAction = InputAction.MENU_EXTRA_2,
        text = g_i18n:getText("tc_ploughMatch_cardButton"),
        callback = function()
            self:onClickShowPloughCard()
        end
    }
    self.menuButtonInfoShow = { self.btnBack, self.btnNextPage, self.btnPrevPage, self.btnShowShowOnMap }
    self.showTimetableTable:setDataSource(self)
    self.showTimetableTable:setDelegate(self)
    self.showResultsTable:setDataSource(self)
    self.showResultsTable:setDelegate(self)
end

function MenuContractor:getMenuButtonInfo()
    local state = self:getSubCategory()

    if state == MenuContractor.SUB_CATEGORY.OVERVIEW then
        if not self:hasCompany() then
            return TCCompanyImport.hasSources() and self.menuButtonInfoOverviewCanImport or
                self.menuButtonInfoOverviewNoCompany
        end
        return self.menuButtonInfoOverviewWithCompany
    end

    if state == MenuContractor.SUB_CATEGORY.INBOX and self.selectedInboxMessageId ~= nil then
        return self.menuButtonInfoInboxMessage
    end

    if state == MenuContractor.SUB_CATEGORY.INBOX and self.selectedInboxJobId ~= nil then
        -- 214: a quoted job is quoted for (102: a workshop job once it's
        -- inspected, which Quote says when pressed); anything else has a
        -- fixed price, accepted or declined.
        local job = self:getSelectedInboxJob()
        if TheContractorQuotes.isQuotedJob(job) then
            return self.menuButtonInfoInboxQuote
        end
        return self.menuButtonInfoInboxFixedPrice
    end

    if state == MenuContractor.SUB_CATEGORY.JOBS and not self:hasCompany() then
        return self.menuButtonInfoDefault
    end

    if state == MenuContractor.SUB_CATEGORY.JOBS and self:hasCompany() then
        if self.allocatingJobId ~= nil then
            if FocusManager:getFocusedElement() == self.allocationEquipmentTable and
                    self.allocationEquipmentRows[self.allocationHighlightedEquipmentIndex] ~= nil then
                return self.menuButtonInfoJobsAllocatingEquipment
            end
            return self.menuButtonInfoJobsAllocating
        end

        return self:getJobsButtonInfo(self:getSelectedJob())
    end

    if state == MenuContractor.SUB_CATEGORY.STAFF and self:hasCompany() then
        if self.staffView == "candidates" and self.selectedCandidateId ~= nil then
            return self.menuButtonInfoStaffWithCandidateSelection
        end
        -- 201.
        if self.staffView == "agency" and self:getSelectedCandidate() ~= nil then
            return self.menuButtonInfoStaffWithAgencySelection
        end
        if self.staffView == "roster" and self.selectedRosterWorkerId ~= nil then
            if TheContractorStaff.isTemp(self:getSelectedRosterWorker()) then
                return self.menuButtonInfoStaffWithTempSelection
            end
            return self.menuButtonInfoStaffWithRosterSelection
        end
        local officeRow = self:getSelectedOfficeRow()
        if officeRow ~= nil then
            return officeRow.member ~= nil and self.menuButtonInfoStaffOfficeEmployed or
                self.menuButtonInfoStaffOfficeVacant
        end
        local person = self:getSelectedPerson()
        if person ~= nil then
            if not person.isOfficial and person.machines ~= nil and #person.machines > 0 then
                return self.menuButtonInfoStaffFarmer
            end
            return self.menuButtonInfoStaffPerson
        end
    end

    if state == MenuContractor.SUB_CATEGORY.FINANCES and self:hasCompany() then
        if self.financesView == "overheads" then
            local buttons = self:getOverheadButtonInfo()
            if buttons ~= nil then
                return buttons
            end
        elseif self.financesView == "leases" then
            local row = self:getSelectedLease()
            if row ~= nil then
                return row.kind == "lease" and self.menuButtonInfoFinancesLease or self.menuButtonInfoFinancesLetting
            end
        else
            local invoice = self:getSelectedInvoice()
            if invoice ~= nil and invoice.status == TheContractorFinances.STATUS.OVERDUE then
                return self.menuButtonInfoFinancesWithOverdue
            end
        end
    end

    if state == MenuContractor.SUB_CATEGORY.LOGBOOK and self:hasCompany() then
        return self:getLogbookButtonInfo()
    end

    -- 233: the Bales view's highlighted row can be advertised, and its
    -- advert taken down.
    if state == MenuContractor.SUB_CATEGORY.SUPPLIES and self:hasCompany() and self.suppliesView == "bales" then
        local row = self:getSelectedSupplyRow()
        if row ~= nil and row.bale ~= nil then
            local buttons = { self.btnBack, self.btnNextPage, self.btnPrevPage, self.btnAdvertiseBales }
            if row.bale.advert ~= nil then
                table.insert(buttons, self.btnWithdrawBaleAdvert)
            end
            return buttons
        elseif row ~= nil and row.agreement ~= nil then
            return { self.btnBack, self.btnNextPage, self.btnPrevPage, self.btnCancelBaleSupply }
        elseif row ~= nil and row.lot ~= nil then
            self.btnBuyBales.disabled = row.problem ~= nil
            return { self.btnBack, self.btnNextPage, self.btnPrevPage, self.btnBuyBales }
        end
    end

    if state == MenuContractor.SUB_CATEGORY.AUCTION and MenuContractor.getAuction() ~= nil then
        return self.menuButtonInfoAuction
    end

    if state == MenuContractor.SUB_CATEGORY.SHOW then
        return self:getShowButtonInfo()
    end

    return self.menuButtonInfo[state]
end

-- The Jobs tab's buttons (with a company, not allocating) for the
-- highlighted job, if any. 100: a workshop job has no crew to allocate,
-- only its details. 132: nor one whose ready day hasn't come (it has
-- neither). 141: nor an auction to go to (its details are on the right).
-- 203: New job always, and Cancel job for an own-field job not yet
-- allocated. 204: or Post job, Withdraw post, or Manage job for more than
-- one of those (getOwnJobActions). 212: Call off a taken post, or Hand back
-- another company's posted job. 247: Tag Place shares that button.
function MenuContractor:getJobsButtonInfo(selectedJob)
    local base = self.menuButtonInfo[MenuContractor.SUB_CATEGORY.JOBS]
    if selectedJob ~= nil and selectedJob.state == TheContractorJob.STATE.ACCEPTED then
        if TheContractorAllocation.isAllocatable(selectedJob) and selectedJob:isReady() then
            base = self.menuButtonInfoJobsWithAllocatableJob
        elseif selectedJob:isWorkshop() then
            base = self.menuButtonInfoJobsWithJob
        end
    elseif selectedJob ~= nil then
        base = self.menuButtonInfoJobsWithJob
    end
    local buttons = {}
    for _, button in ipairs(base) do
        table.insert(buttons, button)
    end
    table.insert(buttons, self.btnNewOwnJob)
    local actions = self:getJobActions(selectedJob)
    if #actions > 0 then
        self.btnOwnJob.text = #actions == 1 and MenuContractor.getJobActionText(selectedJob, actions[1]) or
            g_i18n:getText("tc_ownJob_manageButton")
        table.insert(buttons, self.btnOwnJob)
    end
    return buttons
end

-- 204: what can be done to an own-field job from the bar, each a key of
-- OWN_JOB_ACTION_TEXTS: post it, withdraw its post, cancel it. 212: call
-- off a taken post, or (another company's posted job) hand it back.
MenuContractor.OWN_JOB_ACTION_TEXTS = {
    post = "tc_postJob_postButton",
    withdraw = "tc_postJob_withdrawButton",
    remove = "tc_ownJob_removeButton",
    callOff = "tc_postJob_callOffButton",
    handBack = "tc_postJob_handBackButton",
}

function MenuContractor:getOwnJobActions(job)
    local actions = {}
    if job == nil then
        return actions
    end
    local farmId = g_currentMission:getFarmId()
    if job:isPostedJob() then
        if TCOwnJobPosting.getHandBackProblem(farmId, job) == nil then
            table.insert(actions, "handBack")
        end
        return actions
    end
    if not job:isOwnField() then
        return actions
    end
    if TCOwnJobPosting.getPostProblem(farmId, job) == nil then
        table.insert(actions, "post")
    end
    if TCOwnJobPosting.getWithdrawProblem(farmId, job) == nil then
        table.insert(actions, "withdraw")
    end
    if TCOwnFieldJobs.getRemoveProblem(job) == nil then
        table.insert(actions, "remove")
    end
    if TCOwnJobPosting.getCallOffProblem(farmId, job) == nil then
        table.insert(actions, "callOff")
    end
    return actions
end

-- 247: everything the bar's last slot offers for the highlighted job: the
-- own-field actions, then "tag" for a job with a place to go to.
function MenuContractor:getJobActions(job)
    local actions = self:getOwnJobActions(job)
    if job ~= nil and #TCJobTag.getPlaces(job) > 0 then
        table.insert(actions, "tag")
    end
    return actions
end

-- Tag Place, or Untag for a job whose only place is the tagged one.
function MenuContractor.getJobActionText(job, action)
    if action == "tag" then
        local places = TCJobTag.getPlaces(job)
        local isUntag = #places == 1 and TCJobTag.isTagged(job, places[1].key)
        return g_i18n:getText(isUntag and "action_untag" or "action_tag")
    end
    return g_i18n:getText(MenuContractor.OWN_JOB_ACTION_TEXTS[action])
end

-- Which tabs are shown: the Workshop only with ADS (100), the Auction only
-- on an auction's sale day, while its lots are out (138), the Show only in
-- the show's month (or its results' month, 165) or while its entries are
-- open (188). Every other tab always,
-- its content gated instead.
function MenuContractor.isSubCategoryShown(category)
    local S = MenuContractor.SUB_CATEGORY
    if category == S.WORKSHOP then
        return TCADSRepairContracts.isActive()
    elseif category == S.AUCTION then
        local auction = MenuContractor.getAuction()
        return auction ~= nil and TheContractorAuctions.isOnTheField(auction.state)
    elseif category == S.SHOW then
        local tc = g_currentMission.TheContractor
        return tc ~= nil and tc.Show ~= nil and tc.Show:isTabShown()
    end
    return true
end

-- The paging control only knows positions among the shown tabs, so a
-- hidden tab would shift every one after it. shownSubCategories maps a
-- position to its SUB_CATEGORY: always go through getSubCategory and
-- setSubCategory, never the paging's state.
function MenuContractor:getSubCategory()
    local state = self.subCategoryPaging:getState()
    if self.shownSubCategories == nil then
        return state
    end
    return self.shownSubCategories[state] or MenuContractor.SUB_CATEGORY.OVERVIEW
end

-- Pages to a tab; false (and nothing done) if it isn't shown.
function MenuContractor:setSubCategory(category)
    for position, shown in ipairs(self.shownSubCategories or {}) do
        if shown == category then
            self.subCategoryPaging:setState(position, true)
            return true
        end
    end
    if self.shownSubCategories == nil then
        self.subCategoryPaging:setState(category, true)
        return true
    end
    return false
end

-- Shows and hides the tabs (isSubCategoryShown), staying on the one that
-- was showing if it still is. Returns whether anything changed.
function MenuContractor:updateShownTabs()
    local current = self.shownSubCategories ~= nil and self:getSubCategory() or MenuContractor.SUB_CATEGORY.OVERVIEW
    local shown, texts = {}, {}
    for k, tab in ipairs(self.subCategoryTabs) do
        local isShown = MenuContractor.isSubCategoryShown(k)
        tab:setVisible(isShown)
        if isShown then
            table.insert(shown, k)
            table.insert(texts, tostring(k))
        end
    end
    if self.shownSubCategories ~= nil and table.concat(shown, ",") == table.concat(self.shownSubCategories, ",") then
        return false
    end
    self.shownSubCategories = shown
    self.subCategoryBox:invalidateLayout()
    self.subCategoryPaging:setTexts(texts)
    self.subCategoryPaging:setSize(self.subCategoryBox.maxFlowSize + 140 * g_pixelSizeScaledX)
    local position = 1
    for i, category in ipairs(shown) do
        if category == current then
            position = i
        end
    end
    self.subCategoryPaging:setState(position)
    return true
end

function MenuContractor:onFrameOpen()
    self:updateShownTabs()

    self.isFrameOpen = true
    self:updateContent()
    self:setMenuButtonInfoDirty()

    -- Everything's just been drawn; later changes mark it for a redraw.
    self.isDataDirty = false
    g_messageCenter:subscribe(MessageType.TC_DATA_UPDATED, self.onDataUpdated, self)
    -- An answer that came in while the menu was shut.
    self:checkPendingResponses()
end

-- 042: the portrait's scene and character only live while the menu's open.
function MenuContractor:onFrameClose()
    MenuContractor:superClass().onFrameClose(self)

    self.isFrameOpen = false
    g_messageCenter:unsubscribe(MessageType.TC_DATA_UPDATED, self)
    if self.workerPortrait ~= nil then
        self.workerPortrait:destroy()
    end
    for _, tooltip in ipairs(self.pageTooltips or {}) do
        tooltip:hide()
    end
end

function MenuContractor:update(dt)
    MenuContractor:superClass().update(self, dt)

    if self.workerPortrait ~= nil then
        self.workerPortrait:update(dt)
    end

    if self.isFrameOpen then
        for _, tooltip in ipairs(self:getPageTooltips()) do
            tooltip:update(dt)
        end
    end

    -- 097: who's gone home, come in or been sent home changes with the
    -- time, not with an event, so the Staff tab checks every second.
    self.staffHoursRefreshMs = (self.staffHoursRefreshMs or 0) + dt
    if self.staffHoursRefreshMs >= MenuContractor.SUPPLIES_REFRESH_MS then
        self.staffHoursRefreshMs = 0
        if self.isFrameOpen and self:getSubCategory() == MenuContractor.SUB_CATEGORY.STAFF and
                self:hasCompany() then
            local signature = self:getStaffHoursSignature(g_currentMission:getFarmId())
            if signature ~= self.staffHoursSignature then
                self.staffHoursSignature = signature
                local tc = g_currentMission.TheContractor
                self:refreshStaffState(g_currentMission:getFarmId(), tc.Staff, tc.Jobs)
            end
        end
    end

    -- 064: stock changes as jobs draw on it, so the Supplies tab keeps
    -- itself up to date while it's the one showing.
    self.suppliesRefreshMs = (self.suppliesRefreshMs or 0) + dt
    if self.suppliesRefreshMs >= MenuContractor.SUPPLIES_REFRESH_MS then
        self.suppliesRefreshMs = 0
        if self.isFrameOpen and self:getSubCategory() == MenuContractor.SUB_CATEGORY.SUPPLIES and
                self:hasCompany() then
            self:refreshSuppliesState(g_currentMission:getFarmId())
        end
        -- 138: and the Auction tab, as lots close.
        if self.isFrameOpen and self:getSubCategory() == MenuContractor.SUB_CATEGORY.AUCTION then
            local signature = self:getAuctionSignature()
            if signature ~= self.auctionSignature then
                self:refreshAuctionState()
            end
        end
        -- 100: so is the Workshop tab, as ADS's progress moves.
        if self.isFrameOpen and self:getSubCategory() == MenuContractor.SUB_CATEGORY.WORKSHOP and
                self:hasCompany() then
            self:refreshWorkshopState(g_currentMission:getFarmId())
        end
    end

    -- Data from the server (TC_DATA_UPDATED): answers to this player's own
    -- requests at once, then the open tab redrawn, at most once every
    -- DATA_REFRESH_MS. Never under a dialog, while an allocation's open (a
    -- Jobs refresh closes it) or while a look's being edited: it waits.
    self.dataRefreshMs = (self.dataRefreshMs or 0) + dt
    if self.isDataDirty and self.isFrameOpen and not g_gui:getIsDialogVisible() then
        self:checkPendingResponses()
        if self.dataRefreshMs >= MenuContractor.DATA_REFRESH_MS and self.allocatingJobId == nil and
                not self.isEditingWorker and not g_gui:getIsDialogVisible() then
            self.isDataDirty = false
            self.dataRefreshMs = 0
            self:refreshOpenTab()
        end
    end
end

-- TC_DATA_UPDATED, while the menu's open (see TCDataUpdated).
function MenuContractor:onDataUpdated()
    self.isDataDirty = true
end

-- Answers to this player's own requests: at once on the host, a moment later
-- on a remote client, so each is kept until it's in.
function MenuContractor:checkPendingResponses()
    self:checkPendingQuote()
    self:checkPendingAccept()
    self:checkPendingAgency()
    self:checkPendingOwnJob()
end

-- Redraws the tab that's showing from the current data, keeping its view and
-- selection (every refresh holds on to the selected row by id). The Overview
-- shows a bit of everything, and the company appearing or going changes
-- every tab, so those redraw the lot.
function MenuContractor:refreshOpenTab()
    local S = MenuContractor.SUB_CATEGORY
    -- 138: the Auction tab comes and goes with the sale day.
    if self:updateShownTabs() then
        self:updateContent()
    end
    local state = self:getSubCategory()
    local hasCompany = self:hasCompany()
    if state == S.OVERVIEW or not hasCompany or hasCompany ~= self.shownHasCompany then
        self:refreshCompanyState()
    else
        local farmId = g_currentMission:getFarmId()
        local tc = g_currentMission.TheContractor
        if state == S.INBOX then
            self:refreshInboxState(farmId, tc.Jobs)
            self:markInboxSeen()
        elseif state == S.JOBS then
            self:refreshJobsState(farmId, tc.Jobs)
        elseif state == S.STAFF then
            self:refreshStaffState(farmId, tc.Staff, tc.Jobs)
        elseif state == S.FINANCES then
            self:refreshFinancesState(farmId, tc.Finances)
        elseif state == S.LOGBOOK then
            self:refreshLogbookState(farmId, tc.Logbook)
        elseif state == S.SUPPLIES then
            self:refreshSuppliesState(farmId)
        elseif state == S.WORKSHOP then
            self:refreshWorkshopState(farmId)
        elseif state == S.AUCTION then
            self:refreshAuctionState()
        elseif state == S.SHOW then
            self:refreshShowState()
        end
    end
    self:updateWorkerPortrait()
    self:setMenuButtonInfoDirty()
end

-- 097: everyone's place in the day, the office included, in one string.
function MenuContractor:getStaffHoursSignature(farmId)
    local tc = g_currentMission.TheContractor
    local now = TheContractorWorkingHours.getNow()
    local parts = { tostring(TheContractorWorkingHours.isOfficeOpen(now)) }
    for _, worker in ipairs(tc.Staff:getRoster(farmId)) do
        table.insert(parts, worker.id .. "=" .. TheContractorWorkingHours.getDisplayStatus(worker, now))
    end
    table.sort(parts)
    return table.concat(parts, ",")
end

-- 042: shows the highlighted worker's portrait while the Staff tab is the
-- one showing, (112) the highlighted offer's customer on the Inbox tab, and
-- nothing otherwise. The one portrait moves between the two tabs' boxes.
function MenuContractor:updateWorkerPortrait()
    if self.workerPortrait == nil then
        self.workerPortrait = TCWorkerPortrait.new(self.staffPortraitRender)
    end

    -- 066: not while the edit dialog's showing its own - both scenes sit in
    -- the same spot in the world.
    local worker, key = nil, nil
    local state = self:getSubCategory()
    if self.isFrameOpen and not self.isEditingWorker and state == MenuContractor.SUB_CATEGORY.INBOX and
            self:hasCompany() then
        local customer = self:getSelectedInboxCustomer()
        if customer ~= nil then
            self.workerPortrait:setRender(self.inboxPortraitRender)
            worker, key = customer, MenuContractor.getPersonPortraitKey(customer.id)
        end
    elseif self.isFrameOpen and not self.isEditingWorker and state == MenuContractor.SUB_CATEGORY.STAFF and
            self:hasCompany() then
        self.workerPortrait:setRender(self.staffPortraitRender)
        worker = self:getSelectedStaffWorker()
        -- 090: or the office member highlighted.
        local officeRow = self:getSelectedOfficeRow()
        if worker == nil and officeRow ~= nil then
            worker = officeRow.member
        end
        -- 111: or a farmer or the official, whose ids are their own.
        local person = self:getSelectedPerson()
        if worker == nil and person ~= nil then
            worker, key = person, MenuContractor.getPersonPortraitKey(person.id)
        end
    end
    self.workerPortrait:setWorker(worker, key)
end

function MenuContractor:hasCompany()
    local tc = g_currentMission.TheContractor
    if tc == nil or tc.Company == nil then
        return false
    end
    return tc.Company:hasCompany(g_currentMission:getFarmId())
end

-- The pages' mouse-over help, one popup per page (each its own layer): the
-- company logo says where a logo of the player's own goes, and the rank and
-- every relationship chip say what reputation and relationships are each
-- for. A target hides with its page, so each only shows on its own.
function MenuContractor:getPageTooltips()
    if self.pageTooltips == nil then
        local function newTooltip(prefix)
            return TCTooltip.new({
                box = self[prefix .. "TooltipBox"],
                surface = self[prefix .. "TooltipSurface"],
                title = self[prefix .. "TooltipTitle"],
                divider = self[prefix .. "TooltipDivider"],
                text = self[prefix .. "TooltipText"]
            })
        end

        local overview = newTooltip("overview")
        overview:addTarget(self.companyLogo, TCCompanyLogo.getTooltipContent)
        overview:addTarget(self.progressBox, MenuContractor.getReputationTooltipContent)

        local inbox = newTooltip("inbox")
        inbox:addTarget(self.inboxDetailRelationshipChip, MenuContractor.getReputationTooltipContent)
        inbox:addTarget(self.inboxMessageRelationshipChip, MenuContractor.getReputationTooltipContent)

        local staff = newTooltip("staff")
        staff:addTarget(self.staffPersonRelationshipChip, MenuContractor.getReputationTooltipContent)
        -- 215: each stat's progress towards its next point.
        local function addProgressTarget(element, stat)
            staff:addTarget(element, function()
                return self:getStatProgressTooltipContent(stat)
            end)
        end
        addProgressTarget(self.staffDetailWorkSpeedChip, "workSpeed")
        for i, tier in ipairs(TheContractorWorker.TIERS) do
            addProgressTarget(self["staffDetailTierChip" .. i], tier)
        end
        for i, skill in ipairs(TheContractorWorker.SKILLS) do
            addProgressTarget(self["staffDetailSkillChip" .. i], skill)
        end

        -- The year's invoiced and received count different invoices (a
        -- payment in for last year's work is this year's), so say so.
        local finances = newTooltip("finances")
        finances:addTarget(self.financesYearInvoiced, MenuContractor.getYearTotalsTooltipContent)
        finances:addTarget(self.financesYearReceived, MenuContractor.getYearTotalsTooltipContent)

        -- 188: the Show tab's rows are short; a row's tooltip has the rest.
        local show = newTooltip("show")
        show:addListTarget(self.showTimetableTable, function(index)
            local row = self.showTimetableRows[index]
            if row == nil or row.tip == nil then
                return nil
            end
            return row.tipTitle or "", row.tip
        end)

        self.pageTooltips = { overview, inbox, staff, finances, show }
    end
    return self.pageTooltips
end

-- 215: the selected roster worker's progress on `stat`, titled as its
-- chip reads ("Baling 6"), or nil for no tooltip: a candidate or a temp,
-- who don't build any up.
function MenuContractor:getStatProgressTooltipContent(stat)
    local worker = self.staffView == "roster" and self:getSelectedStaffWorker() or nil
    if worker == nil or TheContractorStaff.isTemp(worker) then
        return nil
    end
    local title
    if stat == "workSpeed" then
        title = string.format("%s %d", g_i18n:getText("tc_detail_workSpeed"), worker.workSpeed)
    elseif TheContractorWorker.IS_SKILL[stat] then
        title = formatSkill(stat, worker:getSkill(stat))
    else
        title = string.format("%s %d", g_i18n:getText("tc_staff_tier_" .. stat), worker:getTierCapability(stat))
    end
    local percent = TheContractorStaff.getProgressPercent(worker, stat)
    if percent == nil then
        return title, g_i18n:getText("tc_staff_skillMaxed")
    end
    return title, string.format(g_i18n:getText("tc_staff_skillProgress"), percent)
end

-- What the year's invoiced and received each count, the same on both.
function MenuContractor.getYearTotalsTooltipContent()
    return g_i18n:getText("tc_financesYearTip_title"),
        g_i18n:getText("tc_financesYearTip_invoiced") .. "\n\n" .. g_i18n:getText("tc_financesYearTip_received")
end

-- The company's reputation against one customer's relationship, the same
-- on the rank and on a relationship chip.
function MenuContractor.getReputationTooltipContent()
    return g_i18n:getText("tc_reputationTip_title"),
        g_i18n:getText("tc_reputationTip_reputation") .. "\n\n" .. g_i18n:getText("tc_reputationTip_relationship")
end

-- The player's own logo from modSettings if there is one, else ours, the
-- whole image stretched to the 5:2 box. Looked up on every refresh, so a
-- logo dropped in mid-game shows the next time the menu opens.
function MenuContractor:refreshCompanyLogo()
    self.companyLogo:setImageFilename(TCCompanyLogo.getFilename())
    self.companyLogo:setImageUVs(nil, unpack(Overlay.DEFAULT_UVS))
end

-- Inbox/Jobs/Staff stay visible as tabs (see main.lua's note on the
-- always-visible top-level predicate) but their content is gated on the
-- farm having a company, until the real per-tab content lands in later
-- tickets. The Overview tab itself swaps between a "no company yet" prompt
-- and the company name/reputation-rank status once one exists.
function MenuContractor:refreshCompanyState()
    local hasCompany = self:hasCompany()
    -- What the tabs were last drawn for (refreshOpenTab).
    self.shownHasCompany = hasCompany

    self.textNoCompany:setVisible(not hasCompany)
    self.overviewContent:setVisible(hasCompany)

    if not hasCompany then
        self.inboxListContainer:setVisible(false)
        self.inboxEmptyText:setVisible(false)
        self.inboxDetailsBox:setVisible(false)
        self.inboxMessageBox:setVisible(false)
        self.inboxPortraitFrame:setVisible(false)
        self.selectedInboxJobId = nil
        self.selectedInboxMessageId = nil

        self.jobsContainer:setVisible(false)
        self.jobsDetailsBox:setVisible(false)
        self.jobsCompletedContainer:setVisible(false)
        self.selectedCompletedJobId = nil
        self.selectedJobId = nil
        self.allocatingJobId = nil

        self.staffViewSelector:setVisible(false)
        setChip(self.staffHealthSafetyChip, self.staffHealthSafetyChipText, nil)
        self.staffHeaderRow:setVisible(false)
        self.staffEmptyText:setVisible(false)
        self.staffListContainer:setVisible(false)
        self.staffDetailsBox:setVisible(false)
        self.staffOfficeDetailsBox:setVisible(false)
        self.staffPersonDetailsBox:setVisible(false)
        self.selectedRosterWorkerId = nil
        self.selectedCandidateId = nil
        self.selectedOfficeRole = nil
        self.selectedPersonId = nil

        self.financesContent:setVisible(false)
        self.selectedInvoiceId = nil
        self.selectedOverheadKey = nil

        self.logbookContent:setVisible(false)
        self.selectedLogbookJobId = nil
        self.selectedLogbookVehicleId = nil

        self.suppliesContent:setVisible(false)
        self.selectedSupplyKey = nil

        self.workshopContent:setVisible(false)
        self.selectedWorkshopJobId = nil
    end

    if hasCompany then
        local farmId = g_currentMission:getFarmId()
        local tc = g_currentMission.TheContractor
        local name = tc.Company:getCompanyName(farmId)
        self.textCompanyName:setText(name)
        self:refreshCompanyLogo()

        local progress = tc.Reputation:getProgress(farmId)
        self.rankTierText:setText(g_i18n:getText("tc_reputationTier_" .. progress.tier.key))

        if progress.nextTier ~= nil then
            self.progressText:setText(string.format("%d/%d", progress.score, progress.nextTier.minScore))
            self.nextRankText:setText(g_i18n:getText("tc_reputationTier_" .. progress.nextTier.key))
        else
            self.progressText:setText(g_i18n:getText("tc_overview_rankMax"))
            self.nextRankText:setText(g_i18n:getText("tc_overview_nextRankNone"))
        end

        local fullWidth = self.progressBarBg.size[1] - self.progressBar.margin[1] * 2
        local minProgressBarWidthRatio = self.progressBar.startSize[1] * 2 / fullWidth
        local progressBarRatio = math.max(progress.progressPercentage, minProgressBarWidthRatio)
        self.progressBar:setSize(fullWidth * math.min(progressBarRatio, 1), nil)

        self:refreshAdvertisingState(farmId, tc.Advertising)
        self:refreshInboxState(farmId, tc.Jobs)
        self:refreshJobsState(farmId, tc.Jobs)
        self:refreshCurrentJobsState(farmId, tc.Jobs)
        self:refreshLastCompletedJobState(farmId, tc.Jobs)
        self:refreshSalaryBillState(farmId, tc.Staff)
        self:refreshNoticesState(farmId, tc.Notices)
        self:refreshStaffState(farmId, tc.Staff, tc.Jobs)
        self:refreshFinancesState(farmId, tc.Finances)
        self:refreshLogbookState(farmId, tc.Logbook)
        self:refreshSuppliesState(farmId)
        self:refreshWorkshopState(farmId)

        -- The row BoxLayouts only place their rows when told to: the
        -- layout run at GUI setup leaves them unplaced (seen in-game, 043).
        self.overviewCompanyRows:invalidateLayout()
        self.overviewBusinessRows:invalidateLayout()
    end

    self.placeholderInbox:setVisible(not hasCompany)
    self.jobsContainer:setVisible(hasCompany)

    local lockedText = g_i18n:getText("tc_placeholder_locked")
    self.placeholderJobs:setVisible(not hasCompany)
    self.placeholderJobs:setText(lockedText)
    self.placeholderStaff:setVisible(not hasCompany)
    self.placeholderStaff:setText(lockedText)
    self.placeholderFinances:setVisible(not hasCompany)
    self.placeholderFinances:setText(lockedText)
    self.placeholderLogbook:setVisible(not hasCompany)
    self.placeholderLogbook:setText(lockedText)
    self.placeholderSupplies:setVisible(not hasCompany)
    self.placeholderSupplies:setText(lockedText)
    self.placeholderWorkshop:setVisible(not hasCompany)
    self.placeholderWorkshop:setText(lockedText)

    -- 138: with or without a company. 165: the show too.
    self:refreshAuctionState()
    self:refreshShowState()
end

-- Overview tab's last-job line (029): the most recent completion summary,
-- so one missed notification can still be looked up.
function MenuContractor:refreshLastCompletedJobState(farmId, jobs)
    local job = jobs:getLastCompletedJob(farmId)
    if job == nil then
        self.textLastCompletedJob:setText(g_i18n:getText("tc_overview_noCompletedJobs"))
    else
        self.textLastCompletedJob:setText(job:getSummaryText())
    end
end

-- Overview tab's salary line (036): what the roster costs every period.
function MenuContractor:refreshSalaryBillState(farmId, staff)
    self.textSalaryBill:setText(string.format(g_i18n:getText("tc_staff_salaryBill"),
        g_i18n:formatMoney(staff:getTotalSalary(farmId), 0, true, true), #staff:getPermanentRoster(farmId)))
end

-- Overview tab's important-notices panel (038): whatever's been published
-- to the farm's board, newest first.
function MenuContractor:refreshNoticesState(farmId, notices)
    local farmNotices = notices:getNotices(farmId)
    if #farmNotices == 0 then
        self.textNotices:setText(g_i18n:getText("tc_overview_noticesEmpty"))
        return
    end

    local lines = {}
    for _, notice in ipairs(farmNotices) do
        table.insert(lines, string.format(g_i18n:getText("tc_overview_noticeLine"), notice.text))
    end
    self.textNotices:setText(table.concat(lines, "\n"))
end

-- Overview tab's at-a-glance work list, next to the reputation progress
-- panel: allocated/in_progress jobs (accepted-but-unallocated isn't "current
-- work" yet, that's what the Jobs tab's Not yet allocated chip is for),
-- one line each as "Field <n>: <type> - <percent>%". completionPercentage is
-- kept live by TCJobProgress's background poll (019).
function MenuContractor:refreshCurrentJobsState(farmId, jobs)
    local activeJobs = {}
    for _, job in ipairs(jobs:getJobsByState(farmId, TheContractorJob.STATE.ALLOCATED)) do
        table.insert(activeJobs, job)
    end
    for _, job in ipairs(jobs:getJobsByState(farmId, TheContractorJob.STATE.IN_PROGRESS)) do
        table.insert(activeJobs, job)
    end
    -- 100: a workshop job is never allocated, so it's current work as soon
    -- as it's accepted.
    for _, job in ipairs(jobs:getJobsByState(farmId, TheContractorJob.STATE.ACCEPTED)) do
        if job:isWorkshop() then
            table.insert(activeJobs, job)
        end
    end
    table.sort(activeJobs, function(a, b)
        return a.id < b.id
    end)

    if #activeJobs == 0 then
        self.textCurrentJobs:setText(g_i18n:getText("tc_overview_currentJobsEmpty"))
        return
    end

    local lines = {}
    for _, job in ipairs(activeJobs) do
        if job:isWorkshop() then
            -- "Fendt 942 Vario: Workshop Repair - In the workshop, due June 14".
            table.insert(lines, string.format(g_i18n:getText("tc_repair_overviewLine"), job:getLocationText(),
                job:getTypeText(), (self:getJobStatusChip(job)),
                formatJobDueShort(job)))
        else
            table.insert(lines, self:getCurrentJobLine(job))
        end
    end
    self.textCurrentJobs:setText(table.concat(lines, "\n"))
end

-- One allocated or in-progress field job's Overview line.
function MenuContractor:getCurrentJobLine(job)
    local fieldLabel = job:getLocationText()
    local line = string.format(g_i18n:getText("tc_overview_currentJobLine"), fieldLabel,
        job:getTypeText(), math.floor(job.completionPercentage))
    -- Player-driven haulage (035): delivery counts towards done too.
    if job:needsPlayerDelivery() and job.requiredLiters > 0 then
        line = line .. string.format(g_i18n:getText("tc_overview_deliveredSuffix"),
            math.floor(100 * job.deliveredLiters / job.requiredLiters), job.deliveryStationName or "?")
    end
    -- On hold for supplies (032).
    if job:isWaitingForSupplies() then
        line = line .. string.format(g_i18n:getText("tc_overview_supplySuffix"), job:getSupplyStatusText())
    end
    -- 071: a courtesy vehicle on it goes back to the insurer afterwards.
    local courtesyName = g_currentMission.TheContractor.CourtesyVehicle:getDueOnJob(job)
    if courtesyName ~= nil then
        line = line .. string.format(g_i18n:getText("tc_overview_courtesyDueSuffix"), courtesyName)
    end
    return line
end

-- The People tab's views (111), in staffViewSelector's order: the roster,
-- the candidates, the agency's people (201) and the others (the farmers and
-- the official).
MenuContractor.STAFF_VIEWS = { "roster", "candidates", "agency", "others" }
MenuContractor.STAFF_VIEW_STATES = { roster = 1, candidates = 2, agency = 3, others = 4 }
MenuContractor.STAFF_VIEW_TEXTS = { "tc_staff_viewRoster", "tc_staff_viewCandidates", "tc_staff_viewAgency",
    "tc_staff_viewOthers" }
-- Column 2, 4 and 5's headings per view (column 1 is always the name).
MenuContractor.STAFF_HEADERS = {
    roster = { "tc_staff_columnWorkSpeed", "tc_staff_columnStatus", "tc_staff_columnJob" },
    candidates = { "tc_staff_columnWorkSpeed", "tc_staff_columnSalary", "tc_staff_columnBestSkills" },
    agency = { "tc_staff_columnWorkSpeed", "tc_staff_columnSalary", "tc_staff_columnBestSkills" },
    others = { "tc_people_columnLand", "tc_people_columnFields", "tc_people_columnYard" },
}
-- Each column's x and width in px, per view: the roster and candidates use
-- staffTable's template as laid out in the XML; Others has short columns,
-- so its names get the room. Header ids by column: staffHeaderCol1, 2, 4, 5.
MenuContractor.STAFF_COLUMNS = {
    staff = { name = { 14, 150 }, workSpeed = { 170, 60 }, col4 = { 236, 100 }, col5 = { 342, 198 } },
    others = { name = { 14, 266 }, workSpeed = { 290, 90 }, col4 = { 390, 80 }, col5 = { 480, 110 } },
}
MenuContractor.STAFF_COLUMN_HEADERS = { name = "staffHeaderCol1", workSpeed = "staffHeaderCol2",
    col4 = "staffHeaderCol4", col5 = "staffHeaderCol5" }

function MenuContractor:getStaffColumns()
    return MenuContractor.STAFF_COLUMNS[self.staffView == "others" and "others" or "staff"]
end

-- Cells are reused across views, so every row is laid out every time.
function MenuContractor:layoutStaffCell(cell)
    for attribute, column in pairs(self:getStaffColumns()) do
        local element = cell:getAttribute(attribute)
        element:setPosition(column[1] * g_pixelSizeScaledX, nil)
        element:setSize(column[2] * g_pixelSizeScaledX, nil)
    end
end

MenuContractor.STAFF_EMPTY_TEXTS = {
    roster = "tc_staff_rosterEmpty",
    candidates = "tc_staff_candidatesEmpty",
    agency = "tc_agency_empty",
    others = "tc_people_empty",
}

-- Staff (017) — rebuilds both the roster and candidate-pool lists (sorted by
-- id, oldest first — a hire/candidate-add order, not particularly meaningful
-- but stable frame to frame, same non-architectural ordering call as
-- refreshInboxState's). Both lists are rebuilt every refresh regardless of
-- which view is currently showing so that switching views via
-- onClickStaffView never shows stale data. staffTable itself only ever
-- displays whichever one staffView currently points at (see
-- getNumberOfItemsInSection/populateCellForItemInSection).
function MenuContractor:refreshStaffState(farmId, staff, jobs)
    self.rosterWorkers = staff:getRoster(farmId)
    table.sort(self.rosterWorkers, function(a, b)
        return a.id < b.id
    end)

    -- 171: never another farm's from the show's careers stand. 201: the
    -- Agency view lists the agency's people in the same place.
    if self.staffView == "agency" then
        self.candidateList = g_currentMission.TheContractor.Agency:getPool()
    else
        self.candidateList = staff:getCandidatePool(farmId)
    end
    table.sort(self.candidateList, function(a, b)
        return a.id < b.id
    end)

    -- 090: the office roles, employed or not.
    local office = g_currentMission.TheContractor.Office
    self.officeRows = {}
    for _, role in ipairs(TheContractorOffice.ROLE_ORDER) do
        table.insert(self.officeRows, { role = role, member = office:getMember(farmId, role) })
    end

    -- 111: the farmers and the official.
    self.personRows = g_currentMission.TheContractor.Farmers:getPeopleRows((TheContractorFarmers.getLand()))

    local texts = {}
    for _, key in ipairs(MenuContractor.STAFF_VIEW_TEXTS) do
        table.insert(texts, g_i18n:getText(key))
    end
    self.staffViewSelector:setTexts(texts)
    self.staffViewSelector:setState(MenuContractor.STAFF_VIEW_STATES[self.staffView])
    self.staffViewSelector:setVisible(true)
    self.staffHeaderRow:setVisible(true)

    -- 055: so the player can see why sickness has changed. Only about staff.
    local isOthers = self.staffView == "others"
    local hasHealthSafety = g_currentMission.TheContractor.HealthSafety:isActive(farmId)
    setChip(self.staffHealthSafetyChip, self.staffHealthSafetyChipText, not isOthers and
        g_i18n:getText(hasHealthSafety and "tc_healthSafety_chipActive" or "tc_healthSafety_chipInactive") or nil,
        hasHealthSafety and "good" or "warn")

    -- Job column only makes sense for the roster view (candidates were never
    -- assigned anything) — blank it out entirely in the candidates view
    -- rather than showing a column full of "None". 111: Others has its own.
    local headers = MenuContractor.STAFF_HEADERS[self.staffView]
    self.staffHeaderCol2:setText(g_i18n:getText(headers[1]))
    self.staffHeaderCol4:setText(g_i18n:getText(headers[2]))
    self.staffHeaderCol5:setText(g_i18n:getText(headers[3]))
    for attribute, column in pairs(self:getStaffColumns()) do
        self[MenuContractor.STAFF_COLUMN_HEADERS[attribute]]:setPosition(column[1] * g_pixelSizeScaledX, nil)
    end
    -- 091: only while ADS takes our staff.
    self.staffHeaderCol6:setVisible(not isOthers and TCADSWorkshop.isActive())

    local hasItems = self:getStaffRowCount() > 0
    self.staffEmptyText:setText(g_i18n:getText(MenuContractor.STAFF_EMPTY_TEXTS[self.staffView]))
    self.staffEmptyText:setVisible(not hasItems)
    self.staffListContainer:setVisible(hasItems)
    self.staffTable:reloadData()

    -- Keep each view's own selection if it's still present (e.g. a refresh
    -- triggered by something unrelated), otherwise drop it — same pattern as
    -- refreshInboxState/refreshJobsState's selection handling.
    local rosterStillPresent = false
    for _, worker in ipairs(self.rosterWorkers) do
        if worker.id == self.selectedRosterWorkerId then
            rosterStillPresent = true
        end
    end
    if not rosterStillPresent then
        self.selectedRosterWorkerId = nil
    end
    if self:getSelectedOfficeRow() == nil then
        self.selectedOfficeRole = nil
    end

    local candidateStillPresent = false
    for _, candidate in ipairs(self.candidateList) do
        if candidate.id == self.selectedCandidateId then
            candidateStillPresent = true
        end
    end
    if not candidateStillPresent then
        self.selectedCandidateId = nil
    end

    if self:getSelectedPersonRow() == nil then
        self.selectedPersonId = nil
    end

    self:updateStaffDetails()
end

function MenuContractor:getSelectedRosterWorker()
    for _, worker in ipairs(self.rosterWorkers) do
        if worker.id == self.selectedRosterWorkerId then
            return worker
        end
    end
    return nil
end

-- 090: rows in the list showing: the roster view has the office rows
-- after the workers.
function MenuContractor:getStaffRowCount()
    if self.staffView == "candidates" or self.staffView == "agency" then
        return #self.candidateList
    elseif self.staffView == "others" then
        return #self.personRows
    end
    return #self.rosterWorkers + #self.officeRows
end

-- The highlighted office row ({ role, member }), or nil.
function MenuContractor:getSelectedOfficeRow()
    if self.staffView ~= "roster" or self.selectedOfficeRole == nil then
        return nil
    end
    for _, row in ipairs(self.officeRows) do
        if row.role == self.selectedOfficeRole then
            return row
        end
    end
    return nil
end

-- The selection in whichever view is showing. Not `a and b or c`: with no
-- roster selection that would fall through to the selected candidate and
-- show them under the roster.
function MenuContractor:getSelectedStaffWorker()
    if self.staffView == "roster" then
        return self:getSelectedRosterWorker()
    elseif self.staffView == "candidates" or self.staffView == "agency" then
        return self:getSelectedCandidate()
    end
    return nil
end

function MenuContractor:getSelectedCandidate()
    for _, candidate in ipairs(self.candidateList) do
        if candidate.id == self.selectedCandidateId then
            return candidate
        end
    end
    return nil
end

-- The job a worker is currently committed to, if any (allocated/in_progress
-- — mirrors refreshCurrentJobsState's own "current work" definition),
-- whether operating or hauling (035).
function MenuContractor:getAssignedJobLine(farmId, jobs, workerId)
    for _, job in ipairs(jobs:getAllJobs(farmId)) do
        -- 216: or observing on it (the status chip says which).
        if (job.assignedWorkerId == workerId or job.haulerWorkerId == workerId or job:isObserver(workerId)) and
            (job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS) then
            return string.format(g_i18n:getText("tc_staff_jobLine"), job:getTypeText(),
                job:getLocationText())
        end
    end

    -- 037: out driving under AutoDrive/Courseplay.
    local vehicle = g_currentMission.TheContractor.Drivers:getVehicleDrivenBy(farmId, workerId)
    if vehicle ~= nil then
        return string.format(g_i18n:getText("tc_staff_drivingLine"), vehicle:getFullName())
    end
    return nil
end

-- 091: the list's ADS column - "Yes" for anyone with workshop skills, only
-- while ADS takes our staff. Green once they're ticked into the workshop.
local function setADSChip(cell, worker)
    local text = nil
    if worker ~= nil and TCADSWorkshop.isActive() and TheContractorWorkshop.hasSkills(worker) then
        text = g_i18n:getText("tc_staff_adsYes")
    end
    setChip(cell:getAttribute("adsChip"), cell:getAttribute("adsChipText"), text,
        worker ~= nil and worker.workshopRole ~= nil and "good" or "info")
end

function MenuContractor:populateStaffCell(index, cell)
    self:layoutStaffCell(cell)
    if self.staffView == "others" then
        local row = self.personRows[index]
        if row ~= nil then
            self:populatePersonCell(row, cell)
        end
        return
    end

    if self.staffView == "candidates" or self.staffView == "agency" then
        local candidate = self.candidateList[index]
        if candidate == nil then
            return
        end

        local isAgency = self.staffView == "agency"
        cell:getAttribute("name"):setText(candidate.name)
        cell:getAttribute("workSpeed"):setText(tostring(candidate.workSpeed))
        -- 201: the agency's monthly rate, not their market value.
        local pay = isAgency and TheContractorAgency.getMonthlyPay(candidate) or candidate.salary
        cell:getAttribute("col4"):setText(g_i18n:formatMoney(TheContractorStaff.scalePay(pay), 0, true, true))
        cell:getAttribute("col4"):setVisible(true)
        -- 171: one kept for the farm by the show's careers stand. (201: how
        -- long one of the agency's is free for is in their details.)
        setChip(cell:getAttribute("statusChip"), cell:getAttribute("statusChipText"),
            not isAgency and candidate.keptForFarmId ~= nil and g_i18n:getText("tc_showStands_candidateChip") or nil,
            "info")
        cell:getAttribute("col5"):setText(formatBestSkillsCell(candidate))
        setADSChip(cell, candidate)
        return
    end

    local worker = self.rosterWorkers[index]
    if worker == nil then
        local officeRow = self.officeRows[index - #self.rosterWorkers]
        if officeRow ~= nil then
            self:populateOfficeCell(officeRow, cell)
        end
        return
    end

    local farmId = g_currentMission:getFarmId()
    local jobLine = self:getAssignedJobLine(farmId, g_currentMission.TheContractor.Jobs, worker.id)

    -- 201: a temp says so beside their name.
    cell:getAttribute("name"):setText(TheContractorStaff.getListName(worker))
    cell:getAttribute("workSpeed"):setText(tostring(worker.workSpeed))
    -- Roster view: column 4 is the status chip, the salary text is the
    -- candidates view's.
    cell:getAttribute("col4"):setVisible(false)
    -- 097: an idle worker may have gone home.
    local status = TheContractorWorkingHours.getDisplayStatus(worker)
    setChip(cell:getAttribute("statusChip"), cell:getAttribute("statusChipText"),
        g_i18n:getText("tc_staff_status_" .. status), getWorkerStatusTone(status))
    cell:getAttribute("col5"):setText(jobLine or self:getDutyNoteText(worker) or "")
    setADSChip(cell, worker)
end

-- 178: TheContractorWorkingHours.getDutyNote as text ("In at 19:25, on
-- until 22:00"), or nil.
function MenuContractor:getDutyNoteText(worker)
    local key, times = TheContractorWorkingHours.getDutyNote(worker)
    if key == nil then
        return nil
    end
    local formatted = {}
    for i, minutes in ipairs(times) do
        formatted[i] = TheContractorWorkingHours.formatTime(minutes)
    end
    return string.format(g_i18n:getText(key), unpack(formatted))
end

function MenuContractor:updateStaffDetails()
    self:setMenuButtonInfoDirty()

    local worker = self:getSelectedStaffWorker()
    self.staffDetailsBox:setVisible(worker ~= nil)
    -- 090: an office row has its own panel.
    local officeRow = self:getSelectedOfficeRow()
    self.staffOfficeDetailsBox:setVisible(officeRow ~= nil)
    if officeRow ~= nil then
        self:updateOfficeDetails(officeRow)
    end
    -- 111: and the Others view's.
    local personRow = self:getSelectedPersonRow()
    self.staffPersonDetailsBox:setVisible(personRow ~= nil)
    if personRow ~= nil then
        self:updatePersonDetails(personRow)
    end
    self:updateWorkerPortrait()
    if worker == nil then
        return
    end

    self.staffDetailTitle:setText(TheContractorStaff.getListName(worker))
    self.staffDetailAge:setText(tostring(worker.age))
    -- Chips are plain numbers - every rating is out of 10.
    setChip(self.staffDetailWorkSpeedChip, self.staffDetailWorkSpeedChipText, tostring(worker.workSpeed),
        getTierChipTone(worker.workSpeed))
    -- 058: and, for a roster worker who wants more, what they want.
    local salaryText
    local isTemp = TheContractorStaff.isTemp(worker)
    if self.staffView == "agency" then
        -- 201: the agency's rate (how long they're free has its own row).
        salaryText = string.format(g_i18n:getText("tc_staff_detailSalary"),
            g_i18n:formatMoney(TheContractorStaff.scalePay(TheContractorAgency.getMonthlyPay(worker)), 0, true, true))
    elseif isTemp then
        salaryText = string.format(g_i18n:getText("tc_agency_detailTempRate"),
            g_i18n:formatMoney(TheContractorStaff.scalePay(worker.salary), 0, true, true))
    elseif self.staffView == "roster" and TheContractorPayReviews.wantsMore(worker) then
        salaryText = string.format(g_i18n:getText("tc_pay_detailSalaryWants"),
            g_i18n:formatMoney(TheContractorStaff.scalePay(worker.salary), 0, true, true),
            g_i18n:formatMoney(TheContractorStaff.scalePay(worker.expectedSalary), 0, true, true))
    else
        salaryText = string.format(g_i18n:getText("tc_staff_detailSalary"),
            g_i18n:formatMoney(TheContractorStaff.scalePay(worker.salary), 0, true, true))
    end
    -- 097: and the overtime they've done this month.
    if self.staffView == "roster" and (worker.overtimeOwed or 0) >= 1 then
        salaryText = string.format(g_i18n:getText("tc_hours_detailOvertime"), salaryText,
            g_i18n:formatMoney(worker.overtimeOwed, 0, true, true))
    end
    self.staffDetailSalary:setText(salaryText)
    -- 045: a chip, same tones as the skills.
    setChip(self.staffDetailCleanlinessChip, self.staffDetailCleanlinessChipText,
        tostring(worker.cleanliness),
        getTierChipTone(worker.cleanliness))

    -- One chip per tier: "Small 7", "Medium 1", ...
    for i, tier in ipairs(TheContractorWorker.TIERS) do
        local rating = worker:getTierCapability(tier)
        setChip(self["staffDetailTierChip" .. i], self["staffDetailTierChipText" .. i],
            string.format("%s %d", g_i18n:getText("tc_staff_tier_" .. tier), rating), getTierChipTone(rating))
    end

    -- 044: one chip per operation skill: "Harvesting 3", "Baling 8", ...
    for i, skill in ipairs(TheContractorWorker.SKILLS) do
        local rating = worker:getSkill(skill)
        setChip(self["staffDetailSkillChip" .. i], self["staffDetailSkillChipText" .. i], formatSkill(skill, rating),
            getTierChipTone(rating))
    end

    -- Roster-only rows; the BoxLayout closes up around the hidden ones.
    -- Holiday left is hidden for a worker who's leaving (there's only room
    -- for ten rows, and they won't use it).
    local isRoster = self.staffView == "roster"
    local leavingText = isRoster and self:getLeavingLine(worker) or nil
    -- 201: a temp's booking, where a leaver's date goes; no morale or
    -- holiday, which they don't have.
    local bookingText = isRoster and isTemp and self:getAgencyBookingLine(worker) or nil
    -- 201: and in the Agency view, how long someone's free for, in the same
    -- row.
    local isAgency = self.staffView == "agency"
    self.staffRowStatus:setVisible(isRoster)
    self.staffRowMorale:setVisible(isRoster and not isTemp)
    self.staffRowJob:setVisible(isRoster)
    self.staffRowRetirement:setVisible(leavingText ~= nil or bookingText ~= nil or isAgency)
    if isAgency then
        self.staffDetailRetirementLabel:setText(g_i18n:getText("tc_agency_detailAvailableLabel"))
        self.staffDetailRetirement:setText(string.format(g_i18n:getText("tc_agency_detailAvailable"),
            MenuContractor.formatMonths(worker.agency ~= nil and worker.agency.availableMonths or 1)))
    end
    self.staffRowHolidayLeft:setVisible(isRoster and not isTemp and leavingText == nil)
    self.staffRowHoliday:setVisible(isRoster and not isTemp and (worker:hasHolidayBooked() or
        TheContractorHolidays.findRequest(worker.farmId, worker.id) ~= nil))

    if isRoster then
        local status = TheContractorWorkingHours.getDisplayStatus(worker)
        setChip(self.staffDetailStatusChip, self.staffDetailStatusChipText,
            g_i18n:getText("tc_staff_status_" .. status), getWorkerStatusTone(status))
        -- 056.
        local moraleText, moraleTone = TheContractorMorale.getChip(worker.morale)
        setChip(self.staffDetailMoraleChip, self.staffDetailMoraleChipText, moraleText, moraleTone)
        -- 211: their strikes, beside it, if they have any.
        local strikesText, strikesTone = TheContractorStrikes.getChip(worker)
        setChip(self.staffDetailStrikesChip, self.staffDetailStrikesChipText, strikesText, strikesTone)

        local farmId = g_currentMission:getFarmId()
        local jobLine = self:getAssignedJobLine(farmId, g_currentMission.TheContractor.Jobs, worker.id)
        -- 131: until when a worker's on their break.
        if jobLine == nil and status == "onBreak" then
            jobLine = string.format(g_i18n:getText("tc_staff_detailOnBreak"),
                TheContractorWorkingHours.formatTime(worker.breakUntil))
        end
        -- On the way back from a job: when they're due in.
        if jobLine == nil and worker.status == TheContractorWorker.STATUS.COOLDOWN then
            local backAt = g_currentMission.TheContractor.Cooldown:getWorkerReturnTime(farmId, worker.id)
            if backAt ~= nil then
                jobLine = string.format(g_i18n:getText("tc_staff_detailCooldown"),
                    TheContractorWorkingHours.formatTime(backAt))
            end
        end
        -- Away training: the last day of this run of course days (or the
        -- assessment day).
        if jobLine == nil then
            local untilDay = TheContractorTraining.getAwayUntilDay(worker)
            if untilDay ~= nil then
                jobLine = string.format(g_i18n:getText("tc_staff_detailTraining"), TCCalendar.formatDay(untilDay))
            end
        end
        -- 178: when someone called back will be in, and until when they're on.
        jobLine = jobLine or self:getDutyNoteText(worker)
        self.staffDetailJob:setText(jobLine or g_i18n:getText("tc_staff_detailJobNone"))
        if bookingText ~= nil then
            self.staffDetailRetirementLabel:setText(g_i18n:getText("tc_agency_detailBookingLabel"))
            self.staffDetailRetirement:setText(bookingText)
        else
            self.staffDetailRetirementLabel:setText(g_i18n:getText(worker.isQuitting and "tc_detail_quitting" or
                "tc_detail_retiring"))
            self.staffDetailRetirement:setText(leavingText or "")
        end
        self:updateHolidayDetails(worker)
    end

    self:updateCertificationDetails(worker, isRoster)
    self:updateWorkshopDetails(worker, isRoster)

    self.staffDetailRows:invalidateLayout()
end

-- 091: ADS workshop skills, one chip per trade ("Mechanic 2", "Bodyworker -"),
-- green for the one they're ticked into, and a chip saying whether they
-- work there. The section (and the taller panel) only while ADS takes our
-- staff.
function MenuContractor:updateWorkshopDetails(worker, isRoster)
    local isActive = TCADSWorkshop.isActive()
    self.staffWorkshopSection:setVisible(isActive)
    self.staffPanelBg:setVisible(not isActive)
    self.staffPanelBgTall:setVisible(isActive)
    if not isActive then
        return
    end

    for i, role in ipairs(TheContractorWorkshop.ROLES) do
        local level = TheContractorWorkshop.getLevel(worker, role)
        local tone = "neutral"
        if worker.workshopRole == role then
            tone = "good"
        elseif level > 0 then
            tone = "info"
        end
        setChip(self["staffWorkshopChip" .. i], self["staffWorkshopChipText" .. i],
            string.format("%s %s", TheContractorWorkshop.getRoleName(role), level > 0 and tostring(level) or "-"), tone)
    end

    -- Roster only, and only with skills (the trade chips already say when
    -- there are none).
    local assigned
    if isRoster and worker.workshopRole ~= nil then
        assigned = "good"
    elseif isRoster and TheContractorWorkshop.hasSkills(worker) then
        assigned = "neutral"
    end
    setChip(self.staffWorkshopAssignedChip, self.staffWorkshopAssignedChipText, assigned ~= nil and
        g_i18n:getText(assigned == "good" and "tc_staff_workshopAssigned" or "tc_staff_workshopNotAssigned") or nil,
        assigned)
end

-- 054: the spraying certificate's chip - certified, in training or not -
-- and, on the roster, a note on where they stand: the booked dates, or
-- whether they're ready to train and what it costs.
function MenuContractor:updateCertificationDetails(worker, isRoster)
    local cert = MenuContractor.TRAINING_CERT
    local certName = TheContractorTraining.getCertName(cert)

    local chipKey, tone = "tc_training_chipNotCertified", "neutral"
    if worker:hasCertification(cert) then
        chipKey, tone = "tc_training_chipCertified", "good"
    elseif worker.trainingCert == cert then
        chipKey, tone = "tc_training_chipInTraining", "info"
    end
    setChip(self.staffDetailCertChip, self.staffDetailCertChipText, string.format(g_i18n:getText(chipKey), certName),
        tone)

    local note = ""
    if isRoster then
        note = self:getCertificationNote(worker, cert) or ""
    end
    self.staffDetailCertNote:setText(note)
end

function MenuContractor:getCertificationNote(worker, cert)
    local definition = TheContractorTraining.getDefinition(cert)

    if worker:hasCertification(cert) then
        return nil
    end

    if worker.trainingCert == cert then
        local courseDates = TheContractorTraining.formatCourseDates(worker)
        local assessment = TCCalendar.formatDay(worker.assessmentDay)
        if courseDates ~= nil then
            return string.format(g_i18n:getText("tc_training_noteCourse"), courseDates, assessment)
        end
        return string.format(g_i18n:getText("tc_training_noteAssessment"), assessment)
    end

    -- 092: booked on a trade course, so not bookable for this one now.
    if worker:hasTrainingBooked() then
        return nil
    end

    if not TheContractorTraining.isReady(worker, cert) then
        return string.format(g_i18n:getText("tc_training_noteNotReady"), g_i18n:getText("tc_skill_" .. definition.skill),
            definition.readySkill, worker:getSkill(definition.skill))
    end

    local price = TheContractorTraining.formatPrice(TheContractorTraining.getPrice(g_currentMission:getFarmId(),
        worker, cert))
    if TheContractorTraining.isRetake(worker, cert) then
        return string.format(g_i18n:getText("tc_training_noteRetake"), price)
    end
    return string.format(g_i18n:getText("tc_training_noteReady"), price)
end

-- 201: a temp's booking: their last day, and whether they're staying on.
function MenuContractor:getAgencyBookingLine(worker)
    local lastDay = worker.agency.lastDay or g_currentMission.environment.currentMonotonicDay
    if worker.agency.permanentSalary ~= nil then
        return string.format(g_i18n:getText("tc_agency_detailJoining"), TCCalendar.formatDay(lastDay),
            g_i18n:formatMoney(TheContractorStaff.scalePay(worker.agency.permanentSalary), 0, true, true))
    end
    return string.format(g_i18n:getText("tc_agency_detailUntil"), TCCalendar.formatDay(lastDay))
end

-- 039: when a worker who's handed in their notice (retiring, or 056
-- quitting) leaves, counted from today. nil if they aren't leaving.
function MenuContractor:getLeavingLine(worker)
    if not worker:isLeaving() then
        return nil
    end
    if worker:isLeaveDue() then
        return g_i18n:getText("tc_staff_detailRetiringDue")
    end

    local monthsLeft = worker.leavesAtPeriod - TCCalendar.getPeriodIndex()
    local date = TCCalendar.formatPeriodIndex(worker.leavesAtPeriod)
    if monthsLeft == 1 then
        return string.format(g_i18n:getText("tc_staff_detailRetiringNextMonth"), date)
    end
    return string.format(g_i18n:getText("tc_staff_detailRetiring"), date, monthsLeft)
end

-- 040: holiday days left this year at the days per period in force now,
-- and the booked holiday, or else the one they've asked for (089), if any
-- (its row is hidden otherwise, see updateStaffDetails).
function MenuContractor:updateHolidayDetails(worker)
    local environment = g_currentMission.environment
    self.staffDetailHolidayLeft:setText(string.format(g_i18n:getText("tc_staff_detailHolidayLeft"),
        TheContractorHolidays.getAllowanceDays(worker.holidayAllowance, environment.daysPerPeriod)))

    if worker:hasHolidayBooked() then
        local dates = TCCalendar.formatDayRange(math.max(worker.holidayStartDay, environment.currentMonotonicDay),
            worker:getHolidayEndDay())
        local key = worker.status == TheContractorWorker.STATUS.HOLIDAY and "tc_staff_detailHolidayNow" or
            "tc_staff_detailHolidayBooked"
        self.staffDetailHoliday:setText(string.format(g_i18n:getText(key), dates))
        return
    end

    local request = TheContractorHolidays.findRequest(worker.farmId, worker.id)
    if request ~= nil then
        self.staffDetailHoliday:setText(string.format(g_i18n:getText("tc_staff_detailHolidayRequested"),
            TCCalendar.formatDayRange(request.payload.startDay, TheContractorHolidays.getRequestEndDay(request))))
    end
end

-- The only way to switch between Roster, Candidates and (111) Others —
-- same "in-page MultiTextOption, not a bottom-bar button" pattern as
-- jobsViewSelector. Switching views clears the *other* views'
-- selections' relevance (kept in memory, just no longer driving the details
-- box/button bar) by virtue of updateStaffDetails/getMenuButtonInfo both
-- keying off self.staffView, not by actually discarding
-- selectedRosterWorkerId/selectedCandidateId/selectedPersonId — so flipping
-- back and forth remembers where you were in each list.
function MenuContractor:onClickStaffView()
    self.staffView = MenuContractor.STAFF_VIEWS[self.staffViewSelector:getState()] or "roster"
    self:refreshStaffState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Staff,
        g_currentMission.TheContractor.Jobs)
end

-- Funds-check-then-confirm pattern (same as onClickBuyAdvertising): the pool
-- is a shared, contested resource (016), so canAffordHire is re-checked here
-- purely as a friendly local pre-check — the server re-validates both
-- funds and pool membership itself regardless (the actual MP race point).
function MenuContractor:onClickHireWorker()
    local candidate = self:getSelectedCandidate()
    if candidate == nil then
        return
    end

    local farmId = g_currentMission:getFarmId()
    local staff = g_currentMission.TheContractor.Staff

    local firstPay = TheContractorStaff.scalePay(candidate.salary)
    if not staff:canAffordHire(farmId, firstPay) then
        InfoDialog.show(g_i18n:getText("tc_staff_hireCannotAfford"))
        return
    end

    local dialogPrompt = string.format(g_i18n:getText("tc_staff_hireConfirm"), candidate.name,
        g_i18n:formatMoney(firstPay, 0, true, true))

    YesNoDialog.show(function(target, clickOk)
        if not clickOk then
            return
        end

        g_client:getServerConnection():sendEvent(TCHireWorkerEvent.new(farmId, candidate.id))

        -- Already applied on the host; a remote client redraws when the
        -- server's answer lands (onDataUpdated).
        target.selectedCandidateId = nil
        target:refreshStaffState(farmId, g_currentMission.TheContractor.Staff, g_currentMission.TheContractor.Jobs)
    end, self, dialogPrompt)
end

-- 201: "1 month", "3 months".
function MenuContractor.formatMonths(months)
    if months == 1 then
        return g_i18n:getText("tc_agency_oneMonth")
    end
    return string.format(g_i18n:getText("tc_agency_months"), months)
end

-- 201: book the highlighted agency person: pick how long (OptionDialog,
-- each with its cost and last day), then the server checks it all again
-- and may turn a short booking down (checkPendingAgency shows why).
function MenuContractor:onClickBookTemp()
    local candidate = self:getSelectedCandidate()
    if not TheContractorAgency.isAgencyCandidate(candidate) then
        return
    end

    local farmId = g_currentMission:getFarmId()
    local today = g_currentMission.environment.currentMonotonicDay
    local monthsList, options = {}, {}
    for months = 1, candidate.agency.availableMonths or 1 do
        table.insert(monthsList, months)
        table.insert(options, string.format(g_i18n:getText("tc_agency_bookOption"), MenuContractor.formatMonths(months),
            g_i18n:formatMoney(TheContractorAgency.getBookingCost(candidate, months), 0, true, true),
            TCCalendar.formatDay(TheContractorAgency.getLastDay(today, months))))
    end

    local candidateId = candidate.id
    local prompt = string.format(g_i18n:getText("tc_agency_bookPrompt"), candidate.name,
        g_i18n:formatMoney(TheContractorStaff.scalePay(TheContractorAgency.getMonthlyPay(candidate)), 0, true, true),
        MenuContractor.formatMonths(candidate.agency.availableMonths or 1))
    OptionDialog.show(function(index)
        local months = monthsList[index]
        local current = g_currentMission.TheContractor.Staff:getCandidate(candidateId)
        if months == nil or not TheContractorAgency.isAgencyCandidate(current) then
            return
        end

        local cost = TheContractorAgency.getBookingCost(current, months)
        local farm = g_farmManager:getFarmById(farmId)
        if farm == nil or farm:getBalance() < cost then
            InfoDialog.show(string.format(g_i18n:getText("tc_agency_cannotAfford"), current.name,
                g_i18n:formatMoney(cost, 0, true, true)))
            return
        end

        local token = g_currentMission.TheContractor.Agency:request(TCAgencyEvent.KIND.BOOK, farmId, candidateId,
            months)
        self.pendingAgency = { token = token, kind = TCAgencyEvent.KIND.BOOK, personId = candidateId,
            name = current.name, months = months, lastDay = TheContractorAgency.getLastDay(today, months) }
        self:checkPendingAgency()
    end, prompt, g_i18n:getText("tc_agency_bookTitle"), options, #options)
end

-- 201: offer the highlighted temp a permanent job: pick the pay (market
-- value, or a few percent over it), confirm with the agency's fee, and the
-- server says whether they'll stay on (checkPendingAgency). Ask as often
-- as you like: the same offer always gets the same answer.
function MenuContractor:onClickOfferPermanent()
    local worker = self:getSelectedRosterWorker()
    if not TheContractorStaff.isTemp(worker) or TheContractorAgency.isJoining(worker) then
        return
    end

    local function money(amount)
        return g_i18n:formatMoney(TheContractorStaff.scalePay(amount), 0, true, true)
    end
    local steps, options = {}, {}
    for _, uplift in ipairs(TheContractorAgency.UPLIFT_STEPS) do
        local salary = TheContractorAgency.getPermanentSalary(worker, uplift)
        table.insert(steps, uplift)
        if uplift == 0 then
            table.insert(options, string.format(g_i18n:getText("tc_agency_offerOptionMarket"), money(salary)))
        else
            table.insert(options, string.format(g_i18n:getText("tc_agency_offerOptionUplift"), uplift, money(salary)))
        end
    end

    local workerId = worker.id
    local farmId = g_currentMission:getFarmId()
    local lastDay = worker.agency.lastDay or g_currentMission.environment.currentMonotonicDay
    OptionDialog.show(function(index)
        local uplift = steps[index]
        if uplift == nil or self.selectedRosterWorkerId ~= workerId then
            return
        end
        local salary = TheContractorAgency.getPermanentSalary(worker, uplift)
        local fee = TheContractorAgency.getTransferFee()
        local text = string.format(g_i18n:getText("tc_agency_offerConfirm"), worker.name, money(salary),
            TCCalendar.formatDay(lastDay), g_i18n:formatMoney(fee, 0, true, true))
        YesNoDialog.show(function(target, clickOk)
            if not clickOk then
                return
            end
            local token = g_currentMission.TheContractor.Agency:request(TCAgencyEvent.KIND.OFFER, farmId, workerId,
                uplift)
            target.pendingAgency = { token = token, kind = TCAgencyEvent.KIND.OFFER, personId = workerId,
                name = worker.name, lastDay = lastDay, fee = fee }
            target:checkPendingAgency()
        end, self, text)
    end, string.format(g_i18n:getText("tc_agency_offerPrompt"), worker.name,
        money(TheContractorPayReviews.getMarketValue(worker))), g_i18n:getText("tc_agency_offerTitle"), options)
end

-- 201: the answer to this player's booking or offer, once it's in.
function MenuContractor:checkPendingAgency()
    local pending = self.pendingAgency
    if pending == nil then
        return
    end
    local result = g_currentMission.TheContractor.Agency:takeAnswer(pending.token)
    if result == nil then
        return
    end
    self.pendingAgency = nil

    local text = MenuContractor.getAgencyAnswerText(pending, result)
    if pending.kind == TCAgencyEvent.KIND.BOOK and result.answer == TheContractorAgency.ANSWER.BOOKED then
        self.selectedCandidateId = nil
    end
    if self:getSubCategory() == MenuContractor.SUB_CATEGORY.STAFF and self:hasCompany() then
        self:refreshStaffState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Staff,
            g_currentMission.TheContractor.Jobs)
    end
    InfoDialog.show(text)
end

-- 201: what to tell the player: pending is what they asked (name, months,
-- lastDay, fee), result the server's { answer, amount }.
function MenuContractor.getAgencyAnswerText(pending, result)
    local ANSWER = TheContractorAgency.ANSWER
    local answer = result.answer
    local variant = TheContractorAgency.getReasonVariant({ id = pending.personId })
    if answer == ANSWER.BOOKED then
        return string.format(g_i18n:getText("tc_agency_bookedInfo"), pending.name,
            MenuContractor.formatMonths(pending.months), TCCalendar.formatDay(pending.lastDay),
            g_i18n:formatMoney(result.amount, 0, true, true))
    elseif answer == ANSWER.TOO_SHORT then
        return string.format(g_i18n:getText("tc_agency_refuseShort_" .. variant), pending.name,
            MenuContractor.formatMonths(pending.months))
    elseif answer == ANSWER.GONE then
        return string.format(g_i18n:getText("tc_agency_goneInfo"), pending.name)
    elseif answer == ANSWER.CANNOT_AFFORD then
        return string.format(g_i18n:getText("tc_agency_cannotAffordNow"), pending.name)
    elseif answer == ANSWER.YES then
        return string.format(g_i18n:getText("tc_agency_permanentYes"), pending.name,
            g_i18n:formatMoney(TheContractorStaff.scalePay(result.amount), 0, true, true),
            TCCalendar.formatDay(pending.lastDay), g_i18n:formatMoney(pending.fee or 0, 0, true, true))
    elseif answer == ANSWER.NO then
        return string.format(g_i18n:getText("tc_agency_permanentNo_" .. variant), pending.name,
            g_i18n:formatMoney(TheContractorStaff.scalePay(result.amount), 0, true, true))
    end
    return string.format(g_i18n:getText("tc_agency_failedInfo"), pending.name)
end

function MenuContractor:onClickReleaseWorker()
    local worker = self:getSelectedRosterWorker()
    if worker == nil then
        return
    end

    -- 037: the server refuses it too (TheContractorStaff:releaseWorker).
    if worker.status == TheContractorWorker.STATUS.DRIVING then
        InfoDialog.show(string.format(g_i18n:getText("tc_staff_releaseDriving"), worker.name))
        return
    end

    local farmId = g_currentMission:getFarmId()

    YesNoDialog.show(function(target, clickOk)
        if not clickOk then
            return
        end

        g_client:getServerConnection():sendEvent(TCReleaseWorkerEvent.new(farmId, worker.id))

        target.selectedRosterWorkerId = nil
        target:refreshStaffState(farmId, g_currentMission.TheContractor.Staff, g_currentMission.TheContractor.Jobs)
    end, self, MenuContractor.getReleasePrompt(worker))
end

-- 056: "4" or "4.3" weeks.
local function formatWeeks(weeks)
    return TheContractorStaff.formatWeeks(weeks)
end

-- 056: the release confirmation, with what it costs (the same sum the
-- server charges - TheContractorStaff.getReleaseCost).
function MenuContractor.getReleasePrompt(worker)
    local cost = TheContractorStaff.getReleaseCost(worker)
    local function money(amount)
        return g_i18n:formatMoney(amount, 0, true, true)
    end

    -- 211: a third strike: nothing to pay.
    if cost.dismissed then
        return string.format(g_i18n:getText("tc_staff_releaseConfirmDismissed"), worker.name,
            TheContractorStrikes.MAX_STRIKES)
    end
    if worker:isLeaving() then
        if cost.total <= 0 then
            return string.format(g_i18n:getText("tc_staff_releaseConfirmLeavingNow"), worker.name)
        end
        return string.format(g_i18n:getText("tc_staff_releaseConfirmLeaving"), worker.name, money(cost.total),
            TheContractorStaff.formatNotice(cost.noticeWeeks))
    end
    if cost.redundancyPay > 0 then
        return string.format(g_i18n:getText("tc_staff_releaseConfirmRedundancy"), worker.name, cost.years,
            money(cost.total), money(cost.noticePay), formatWeeks(cost.noticeWeeks), money(cost.redundancyPay))
    end
    return string.format(g_i18n:getText("tc_staff_releaseConfirmNotice"), worker.name,
        TheContractorStaff.formatService(cost.years), money(cost.total), TheContractorStaff.formatNotice(cost.noticeWeeks))
end

-- 056: pick an amount (OptionDialog - a gamepad-friendly option picker),
-- then funds-check like onClickBookTraining. The server re-checks.
function MenuContractor:onClickGiveBonus()
    local worker = self:getSelectedRosterWorker()
    if worker == nil then
        return
    end

    local farmId = g_currentMission:getFarmId()
    local amounts = TheContractorMorale.BONUS_AMOUNTS
    local options = {}
    for _, amount in ipairs(amounts) do
        table.insert(options, g_i18n:formatMoney(TheContractorMorale.getBonusCost(amount), 0, true, true))
    end

    OptionDialog.show(function(index)
        local amount = amounts[index]
        if amount == nil then
            return
        end

        if not TheContractorMorale.canAfford(farmId, amount) then
            InfoDialog.show(string.format(g_i18n:getText("tc_morale_bonusCannotAfford"),
                g_i18n:formatMoney(TheContractorMorale.getBonusCost(amount), 0, true, true), worker.name))
            return
        end

        g_client:getServerConnection():sendEvent(TCGiveBonusEvent.new(farmId, worker.id, amount))

        -- Already applied on the host; a remote client redraws when the
        -- server's answer lands (onDataUpdated).
        self:refreshStaffState(farmId, g_currentMission.TheContractor.Staff, g_currentMission.TheContractor.Jobs)

        -- A blocking confirmation as well as the notification. Worded
        -- without the new morale, which a remote client won't have yet.
        InfoDialog.show(string.format(g_i18n:getText("tc_morale_bonusConfirm"), worker.name,
            g_i18n:formatMoney(TheContractorMorale.getBonusCost(amount), 0, true, true)))
    end, string.format(g_i18n:getText("tc_morale_bonusPrompt"), worker.name), g_i18n:getText("tc_morale_bonusTitle"),
        options)
end

-- 058: pick a rise (OptionDialog, like onClickGiveBonus). No funds check:
-- nothing's paid now, it starts with the next salary run. The server works
-- the option out again.
function MenuContractor:onClickPayRise()
    local worker = self:getSelectedRosterWorker()
    if worker == nil then
        return
    end

    local farmId = g_currentMission:getFarmId()
    -- Full-month figures, shown at this month's pay.
    local function money(amount)
        return g_i18n:formatMoney(TheContractorStaff.scalePay(amount), 0, true, true)
    end

    local riseOptions = TheContractorPayReviews.getRiseOptions(worker)
    local options = {}
    for _, option in ipairs(riseOptions) do
        if option.key == TheContractorPayReviews.OPTION_EXPECTED then
            table.insert(options, string.format(g_i18n:getText("tc_pay_optionExpected"), money(option.salary)))
        else
            table.insert(options, string.format(g_i18n:getText("tc_pay_optionPercent"), option.percent,
                money(option.salary)))
        end
    end

    local prompt
    if TheContractorPayReviews.wantsMore(worker) then
        prompt = string.format(g_i18n:getText("tc_pay_risePromptWants"), worker.name, money(worker.salary),
            money(worker.expectedSalary))
    else
        prompt = string.format(g_i18n:getText("tc_pay_risePrompt"), worker.name, money(worker.salary))
    end

    OptionDialog.show(function(index)
        local option = riseOptions[index]
        if option == nil then
            return
        end

        g_client:getServerConnection():sendEvent(TCPayRiseEvent.new(farmId, worker.id, option.key))

        -- Already applied on the host; a remote client redraws when the
        -- server's answer lands (onDataUpdated).
        self:refreshStaffState(farmId, g_currentMission.TheContractor.Staff, g_currentMission.TheContractor.Jobs)
    end, prompt, g_i18n:getText("tc_pay_riseTitle"), options)
end

-- 066: the Manage list for the highlighted roster worker. Booking training
-- (054) is only offered while they're ready, uncertified and not booked,
-- and says whether it's the course or a retake. OptionDialog closes before
-- its callback runs, so the chosen action can open its own dialog.
function MenuContractor:onClickManageWorker()
    local worker = self:getSelectedRosterWorker()
    if worker == nil then
        return
    end

    local cert = MenuContractor.TRAINING_CERT
    -- 201: a temp's pay, morale and training are the agency's; the player
    -- can offer them a permanent job instead.
    local isTemp = TheContractorStaff.isTemp(worker)
    local actions = { { text = g_i18n:getText("tc_editWorker_button"), run = self.onClickEditWorker } }
    if isTemp then
        if not TheContractorAgency.isJoining(worker) then
            table.insert(actions, { text = g_i18n:getText("tc_agency_offerButton"), run = self.onClickOfferPermanent })
        end
    else
        table.insert(actions, { text = g_i18n:getText("tc_morale_bonusButton"), run = self.onClickGiveBonus })
        table.insert(actions, { text = g_i18n:getText("tc_pay_riseButton"), run = self.onClickPayRise })
    end
    -- 097: kept on after hours, or sent home.
    for _, action in ipairs(self:getDutyActions(worker)) do
        table.insert(actions, action)
    end
    if not isTemp and TheContractorTraining.getBookingProblem(worker, cert) == nil then
        table.insert(actions, { text = g_i18n:getText(TheContractorTraining.isRetake(worker, cert) and
            "tc_training_bookRetakeButton" or "tc_training_bookCourseButton"), run = self.onClickBookTraining })
    end
    -- 092: a trade course, while any can be booked.
    if not isTemp and #TheContractorWorkshop.getCourseOptions(worker) > 0 then
        table.insert(actions, { text = g_i18n:getText("tc_workshop_trainingButton"), run = self.onClickWorkshopTraining })
    end
    -- 091: into the ADS workshop in one of their trades, or out of it.
    for _, action in ipairs(self:getWorkshopActions(worker)) do
        table.insert(actions, action)
    end

    local options = {}
    for _, action in ipairs(actions) do
        table.insert(options, action.text)
    end

    local workerId = worker.id
    OptionDialog.show(function(index)
        local action = actions[index]
        -- Still the same worker: the list could have refreshed meanwhile.
        if action == nil or self.selectedRosterWorkerId ~= workerId then
            return
        end
        action.run(self)
    end, string.format(g_i18n:getText("tc_staff_managePrompt"), worker.name), g_i18n:getText("tc_staff_manageTitle"),
        options)
end

-- 097: Manage worker's working hours entries: Stay late (or Stay longer,
-- if they're on already) while they're at work, Call back once they've
-- gone home, and Send home while they're kept on. None while they're away,
-- or when it's too near morning to offer a time.
function MenuContractor:getDutyActions(worker)
    local actions = {}
    local now = TheContractorWorkingHours.getNow()
    local ACTION = TheContractorWorkingHours.ACTION
    local action = TheContractorWorkingHours.getDutyAction(worker, now)
    local hasDuty = TheContractorWorkingHours.hasDuty(worker, now)
    if action ~= nil and #TheContractorWorkingHours.getUntilOptions(worker, now) > 0 then
        local key = "tc_hours_stayLateButton"
        if action == ACTION.CALL then
            key = "tc_hours_callBackButton"
        elseif hasDuty then
            key = "tc_hours_stayLongerButton"
        end
        table.insert(actions, { text = g_i18n:getText(key), run = self.onClickKeepOn })
    end
    if hasDuty then
        table.insert(actions, { text = g_i18n:getText("tc_hours_sendHomeButton"), run = function(target)
            target:sendDuty(worker, ACTION.HOME, nil)
        end })
    end
    return actions
end

-- 097: pick how late (OptionDialog, each time with what it'll cost in
-- overtime), then the server checks it again (WorkingHours:requestDuty).
function MenuContractor:onClickKeepOn()
    local worker = self:getSelectedRosterWorker()
    if worker == nil then
        return
    end
    local now = TheContractorWorkingHours.getNow()
    local action = TheContractorWorkingHours.getDutyAction(worker, now)
    local times = TheContractorWorkingHours.getUntilOptions(worker, now)
    if action == nil or #times == 0 then
        return
    end

    local options = {}
    for _, at in ipairs(times) do
        table.insert(options, string.format(g_i18n:getText("tc_hours_untilOption"),
            TheContractorWorkingHours.formatTime(at),
            g_i18n:formatMoney(TheContractorWorkingHours.getDutyCost(worker, now, at), 0, true, true)))
    end
    local isCall = action == TheContractorWorkingHours.ACTION.CALL
    local prompt = isCall and
        string.format(g_i18n:getText("tc_hours_callBackPrompt"), worker.name, TheContractorWorkingHours.CALL_BACK_MINUTES) or
        string.format(g_i18n:getText("tc_hours_stayLatePrompt"), worker.name,
            string.format("%02d:00", TheContractorWorkingHours.getEndHour()))

    local workerId = worker.id
    OptionDialog.show(function(index)
        local at = times[index]
        if at == nil or self.selectedRosterWorkerId ~= workerId then
            return
        end
        self:sendDuty(worker, action, at)
    end, prompt, g_i18n:getText(isCall and "tc_hours_callBackTitle" or "tc_hours_stayLateTitle"), options)
end

-- Sends the request; the change comes back on every machine (the server
-- included) through TheContractorWorkingHours.applyDuty, which redraws the
-- tab.
function MenuContractor:sendDuty(worker, action, untilMinutes)
    g_client:getServerConnection():sendEvent(TCWorkerDutyEvent.new(worker.farmId, worker.id, action, nil, nil,
        untilMinutes))
end

-- 091: Manage worker's workshop entries: "Work in the workshop as ..." for
-- each trade they have (saying who they'd replace), and "Stop working in
-- the workshop" while they're ticked. None without ADS.
function MenuContractor:getWorkshopActions(worker)
    local actions = {}
    if not TCADSWorkshop.isActive() then
        if worker.workshopRole ~= nil then
            table.insert(actions, { text = g_i18n:getText("tc_staff_workshopStopButton"), run = function(target)
                target:sendWorkshopRole(worker, nil)
            end })
        end
        return actions
    end

    for _, entry in ipairs(TheContractorWorkshop.getSkillList(worker)) do
        if entry.role ~= worker.workshopRole then
            local roleName = string.lower(TheContractorWorkshop.getRoleName(entry.role))
            local holder = TheContractorWorkshop.getRoleHolder(worker.farmId, entry.role)
            local text
            if holder ~= nil then
                text = string.format(g_i18n:getText("tc_staff_workshopReplaceButton"), roleName, holder.name)
            else
                text = string.format(g_i18n:getText("tc_staff_workshopButton"), roleName)
            end
            table.insert(actions, { text = text, run = function(target)
                target:sendWorkshopRole(worker, entry.role)
            end })
        end
    end
    if worker.workshopRole ~= nil then
        table.insert(actions, { text = g_i18n:getText("tc_staff_workshopStopButton"), run = function(target)
            target:sendWorkshopRole(worker, nil)
        end })
    end
    return actions
end

-- Sends the request; the change comes back on every machine (the server
-- included) through TheContractorWorkshop.apply, which redraws the tab.
function MenuContractor:sendWorkshopRole(worker, role)
    g_client:getServerConnection():sendEvent(TCWorkerWorkshopEvent.new(worker.farmId, worker.id, nil, role))
end

-- 066: the dialog sends the edit itself. The People tab's portrait is
-- hidden while it's open (updateWorkerPortrait) and comes back on close.
function MenuContractor:onClickEditWorker()
    local worker = self:getSelectedRosterWorker()
    if worker == nil then
        return
    end
    self:openEditPerson(worker, TCEditPersonDialog.KIND.WORKER)
end

-- 111: the highlighted farmer or the official.
function MenuContractor:onClickEditPerson()
    local person = self:getSelectedPerson()
    if person == nil then
        return
    end
    self:openEditPerson(person, TCEditPersonDialog.KIND.FARMER)
end

-- 122, 228: the highlighted farmer's machines, in their fleet dialog
-- (TCFarmerFleetDialog), where Change model opens openMachineModels.
function MenuContractor:onClickPersonMachines()
    local person = self:getSelectedPerson()
    if person == nil or person.isOfficial or person.machines == nil or #person.machines == 0 then
        return
    end
    TCFarmerFleetDialog.show(person.id)
end

function MenuContractor:openMachineModels(person, machine)
    local models = TheContractorFarmerFleet.getModelChoices(TheContractorFarmerFleet.buildCatalog(), person, machine)
    if #models == 0 then
        InfoDialog.show(string.format(g_i18n:getText("tc_fleet_noModels"),
            string.lower(TheContractorFarmerFleet.getRoleText(machine.role))))
        return
    end
    local options, current = {}, 1
    for index, model in ipairs(models) do
        local name = TheContractorFarmerFleet.getModelName(model.xmlFilename)
        if model.xmlFilename == machine.xmlFilename then
            current = index
            name = string.format(g_i18n:getText("tc_fleet_modelCurrent"), name)
        end
        table.insert(options, name)
    end
    local personId, machineId = person.id, machine.id
    OptionDialog.show(function(index)
        local model = models[index]
        if model == nil or model.xmlFilename == machine.xmlFilename or self.selectedPersonId ~= personId then
            return
        end
        -- Told how it went in onFarmerMachineEdited (synchronous for the
        -- host and single player, once the result arrives for a client).
        self.pendingMachineEdit = { personId = personId, machineId = machineId }
        g_client:getServerConnection():sendEvent(TCEditFarmerMachineEvent.new(g_currentMission:getFarmId(),
            personId, machineId, model.xmlFilename))
    end, string.format(g_i18n:getText("tc_fleet_modelsPrompt"), person.name,
        string.lower(TheContractorFarmerFleet.getRoleText(machine.role))),
        g_i18n:getText("tc_fleet_machinesTitle"), options, current)
end

-- 122: how this farm's edit of a farmer's machine went
-- (TheContractorFarmerFleet.onEditResult). Only the player who asked is
-- told: a refusal and why, or the attachment that had to change with it.
function MenuContractor:onFarmerMachineEdited(personId, machineId, problem, repickedId)
    local pending = self.pendingMachineEdit
    if pending == nil or pending.personId ~= personId or pending.machineId ~= machineId then
        return
    end
    self.pendingMachineEdit = nil
    if problem ~= nil then
        InfoDialog.show(g_i18n:getText("tc_fleet_refused_" .. problem))
        return
    end
    local person = g_currentMission.TheContractor.Farmers:getPerson(personId)
    local machine = TheContractorFarmerFleet.getMachine(person, machineId)
    local attachment = TheContractorFarmerFleet.getMachine(person, repickedId)
    if machine ~= nil and attachment ~= nil then
        InfoDialog.show(string.format(g_i18n:getText("tc_fleet_attachmentRepicked"),
            TheContractorFarmerFleet.getModelName(machine.xmlFilename),
            string.lower(TheContractorFarmerFleet.getRoleText(attachment.role)),
            TheContractorFarmerFleet.getModelName(attachment.xmlFilename)))
    end
end

-- kind: TCEditPersonDialog.KIND. draft: TCEditPersonDialog.show's unsaved
-- edit to carry on with, or nil.
function MenuContractor:openEditPerson(person, kind, draft)
    self.isEditingWorker = true
    self:updateWorkerPortrait()
    TCEditPersonDialog.show(person, kind, function(target)
        target.isEditingWorker = false
        -- Already applied on the host; a remote client redraws when the
        -- server's answer lands (onDataUpdated).
        target:refreshStaffState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Staff,
            g_currentMission.TheContractor.Jobs)
    end, self, draft)
end

-- The in-game menu on this page, opened if it isn't already.
function MenuContractor:openPage()
    if g_gui.currentGuiName ~= "InGameMenu" then
        g_gui:showGui("InGameMenu")
    end
    g_inGameMenu:goToPage(self)
end

-- 077: back from the wardrobe. The menu closed when it opened, so this
-- opens it again on the People tab's view the person is in (the roster, or
-- 111's Others) and puts the edit dialog back with its draft. Someone
-- who's gone meanwhile just isn't reopened.
function MenuContractor:reopenEditPerson(kind, personId, draft)
    self:openPage()

    local isFarmer = kind == TCEditPersonDialog.KIND.FARMER
    local view = isFarmer and "others" or "roster"
    self:setSubCategory(MenuContractor.SUB_CATEGORY.STAFF)
    if self.staffView ~= view then
        self.staffViewSelector:setState(MenuContractor.STAFF_VIEW_STATES[view])
        self:onClickStaffView()
    end
    self:setMenuButtonInfoDirty()
    if not self:hasCompany() then
        return
    end

    local person
    if isFarmer then
        person = g_currentMission.TheContractor.Farmers:getPerson(personId)
        if person ~= nil then
            self:selectPerson(personId)
        end
    else
        -- 090: or one of the office staff.
        person = g_currentMission.TheContractor.Staff:getEditablePerson(g_currentMission:getFarmId(), personId)
    end
    if person == nil then
        return
    end
    self:openEditPerson(person, kind, draft)
end

-- 066: a worker was edited (TheContractorStaff:applyWorkerEdited, every
-- machine). Their portrait loads the new look, and an open Staff tab shows
-- the new name.
function MenuContractor:onWorkerEdited(workerId)
    if self.workerPortrait ~= nil and self.workerPortrait.shownKey == workerId then
        self.workerPortrait:reload()
    end
    if self.isFrameOpen and self:hasCompany() then
        local tc = g_currentMission.TheContractor
        self:refreshStaffState(g_currentMission:getFarmId(), tc.Staff, tc.Jobs)
    end
end

-- 054: funds-check-then-confirm, like onClickHireWorker. The dates shown
-- are the ones the server will book (getFirstBookableDay works the same on
-- every machine), except the assessment's exact day, rolled when booked.
function MenuContractor:onClickBookTraining()
    local worker = self:getSelectedRosterWorker()
    local cert = MenuContractor.TRAINING_CERT
    if worker == nil or TheContractorTraining.getBookingProblem(worker, cert) ~= nil then
        return
    end

    local farmId = g_currentMission:getFarmId()
    local price = TheContractorTraining.getPrice(farmId, worker, cert)
    local priceText = TheContractorTraining.formatPrice(price)
    local certName = TheContractorTraining.getCertName(cert)

    if not TheContractorTraining.canAfford(farmId, price) then
        InfoDialog.show(string.format(g_i18n:getText("tc_training_cannotAfford"), worker.name, certName, priceText))
        return
    end

    local firstDay = TheContractorTraining.getFirstBookableDay(worker, cert)
    local dialogPrompt
    if TheContractorTraining.isRetake(worker, cert) then
        dialogPrompt = string.format(g_i18n:getText("tc_training_confirmRetake"), worker.name, certName, priceText,
            TCCalendar.formatDay(firstDay))
    else
        local courseDates = TCCalendar.formatDayRange(firstDay,
            firstDay + TheContractorTraining.getCourseDays(cert) - 1)
        local gapMin, gapMax = TheContractorTraining.getAssessmentGap()
        if gapMin == gapMax then
            dialogPrompt = string.format(g_i18n:getText("tc_training_confirmCourseFixedGap"), worker.name, certName,
                priceText, courseDates, gapMin)
        else
            dialogPrompt = string.format(g_i18n:getText("tc_training_confirmCourse"), worker.name, certName, priceText,
                courseDates, gapMin, gapMax)
        end
    end

    YesNoDialog.show(function(target, clickOk)
        if not clickOk then
            return
        end

        g_client:getServerConnection():sendEvent(TCBookTrainingEvent.new(farmId, worker.id, cert))

        -- Already applied on the host; a remote client redraws when the
        -- server's answer lands (onDataUpdated).
        target:refreshStaffState(farmId, g_currentMission.TheContractor.Staff, g_currentMission.TheContractor.Jobs)
    end, self, dialogPrompt)
end

-- 092: Manage worker's "Workshop training": pick a course (learn a trade,
-- or the next level of one), then funds-check-then-confirm like
-- onClickBookTraining. The server re-checks everything.
function MenuContractor:onClickWorkshopTraining()
    local worker = self:getSelectedRosterWorker()
    if worker == nil then
        return
    end
    local courses = TheContractorWorkshop.getCourseOptions(worker)
    if #courses == 0 then
        return
    end

    local farmId = g_currentMission:getFarmId()
    local options = {}
    for _, course in ipairs(courses) do
        local roleName = TheContractorWorkshop.getRoleName(course.role)
        local price = TheContractorTraining.formatPrice(TheContractorWorkshop.getCoursePrice(farmId, worker, course.role))
        local days = TheContractorWorkshop.getCourseDays(worker, course.role)
        if course.level == 1 then
            table.insert(options, string.format(g_i18n:getText("tc_workshop_courseOptionLearn"), string.lower(roleName),
                price, days))
        else
            table.insert(options, string.format(g_i18n:getText("tc_workshop_courseOptionRaise"), roleName, course.level,
                price, days))
        end
    end

    local workerId = worker.id
    OptionDialog.show(function(index)
        local course = courses[index]
        if course == nil or self.selectedRosterWorkerId ~= workerId then
            return
        end
        self:confirmWorkshopCourse(worker, course.role)
    end, string.format(g_i18n:getText("tc_workshop_coursePrompt"), worker.name),
        g_i18n:getText("tc_workshop_courseTitle"), options)
end

function MenuContractor:confirmWorkshopCourse(worker, role)
    if TheContractorWorkshop.getCourseProblem(worker, role) ~= nil then
        return
    end

    local farmId = g_currentMission:getFarmId()
    local price = TheContractorWorkshop.getCoursePrice(farmId, worker, role)
    local priceText = TheContractorTraining.formatPrice(price)
    local courseName = TheContractorWorkshop.getCourseName(worker, role)

    if not TheContractorTraining.canAfford(farmId, price) then
        InfoDialog.show(string.format(g_i18n:getText("tc_training_cannotAfford"), worker.name, courseName, priceText))
        return
    end

    local firstDay = TheContractorTraining.getFirstBookableDay(worker, TheContractorWorkshop.getCourseKey(role))
    local dialogPrompt = string.format(g_i18n:getText("tc_workshop_courseConfirm"), worker.name, courseName, priceText,
        TCCalendar.formatDayRange(firstDay, firstDay + TheContractorWorkshop.getCourseDays(worker, role) - 1))
    -- 091: a ticked worker's trade waits in ADS while they're away.
    if worker.workshopRole ~= nil then
        dialogPrompt = dialogPrompt .. " " .. string.format(g_i18n:getText("tc_workshop_courseConfirmTicked"),
            string.lower(TheContractorWorkshop.getRoleName(worker.workshopRole)))
    end

    local key = TheContractorWorkshop.getCourseKey(role)
    YesNoDialog.show(function(target, clickOk)
        if not clickOk then
            return
        end

        g_client:getServerConnection():sendEvent(TCBookTrainingEvent.new(farmId, worker.id, key))
        target:refreshStaffState(farmId, g_currentMission.TheContractor.Staff, g_currentMission.TheContractor.Jobs)
    end, self, dialogPrompt)
end

-- Rebuilds the Inbox job list (offers, newest first by job id —
-- the ticket leaves the exact ordering as a non-architectural decision) and
-- refreshes the selected job's detail panel. Called on frame open, tab
-- switch (updateContent), and after accept/decline locally applies.
-- Inbox messages (050) are their own table above the jobs, newest first.
function MenuContractor:refreshInboxState(farmId, jobs)
    local inbox = g_currentMission.TheContractor.Inbox
    self.inboxMessages = inbox:getMessages(farmId)

    self.inboxJobs = {}
    for _, job in ipairs(jobs:getJobsByState(farmId, TheContractorJob.STATE.OFFERED)) do
        table.insert(self.inboxJobs, job)
    end
    table.sort(self.inboxJobs, function(a, b)
        return a.id > b.id
    end)

    local hasItems = #self.inboxJobs + #self.inboxMessages > 0
    self.inboxListContainer:setVisible(hasItems)
    self.inboxEmptyText:setVisible(not hasItems)
    self.inboxMessagesEmptyText:setVisible(#self.inboxMessages == 0)
    self.inboxJobsEmptyText:setVisible(#self.inboxJobs == 0)
    self.inboxMessageTable:reloadData()
    self.inboxTable:reloadData()
    -- The table with focus has emptied (the last message dismissed, the
    -- last offer taken): over to the other.
    local focused = FocusManager:getFocusedElement()
    if focused == self.inboxMessageTable and #self.inboxMessages == 0 and #self.inboxJobs > 0 then
        FocusManager:setFocus(self.inboxTable)
    elseif focused == self.inboxTable and #self.inboxJobs == 0 and #self.inboxMessages > 0 then
        FocusManager:setFocus(self.inboxMessageTable)
    end

    -- Keep the current selection if that job is still in the list (e.g. a
    -- refresh triggered by something unrelated), otherwise drop it.
    local stillPresent = false
    for _, job in ipairs(self.inboxJobs) do
        if job.id == self.selectedInboxJobId then
            stillPresent = true
        end
    end
    if not stillPresent then
        self.selectedInboxJobId = nil
    end

    if self.selectedInboxMessageId ~= nil and inbox:getMessage(self.selectedInboxMessageId) == nil then
        self.selectedInboxMessageId = nil
    end

    self:updateInboxDetails()
end

function MenuContractor:getSelectedInboxMessage()
    for _, message in ipairs(self.inboxMessages) do
        if message.id == self.selectedInboxMessageId then
            return message
        end
    end
    return nil
end

-- 050: the highlighted message's panel, and its actions on the bottom bar.
function MenuContractor:updateInboxMessageDetails()
    local message = self:getSelectedInboxMessage()
    self.inboxMessageBox:setVisible(message ~= nil)

    if message == nil then
        self.menuButtonInfoInboxMessage = self.menuButtonInfoDefault
        return
    end

    local inbox = g_currentMission.TheContractor.Inbox
    self.inboxMessageTitle:setText(TheContractorInbox.getTitle(message))
    -- 112: an offer's customer.
    local customer = inbox:getMessageCustomer(message)
    self.inboxMessageRowFrom:setVisible(customer ~= nil)
    self.inboxMessageFrom:setText(customer ~= nil and MenuContractor.getCustomerText(customer) or "")
    setChip(self.inboxMessageRelationshipChip, self.inboxMessageRelationshipChipText,
        MenuContractor.getRelationshipChip(customer))
    local chipText, chipTone = inbox:getChip(message)
    setChip(self.inboxMessageChip, self.inboxMessageChipText, chipText, chipTone)
    self.inboxMessageReceived:setText(TCCalendar.formatDay(message.createdDay))
    self.inboxMessageRowExpires:setVisible(message.expiresDay ~= nil)
    self.inboxMessageRowPortraitSpacer:setVisible(customer ~= nil and message.expiresDay == nil)
    if message.expiresDay ~= nil then
        self.inboxMessageExpires:setText(TCCalendar.formatDay(TheContractorInbox.getReplyByDay(message)))
    end
    self.inboxMessageBody:setText(TheContractorInbox.getBody(message))
    self.inboxMessageRows:invalidateLayout()

    self.menuButtonInfoInboxMessage = { self.btnBack, self.btnNextPage, self.btnPrevPage }
    for i, action in ipairs(message.actions) do
        local button = self.btnMessageActions[i]
        if button ~= nil then
            button.text = g_i18n:getText(action.textKey)
            table.insert(self.menuButtonInfoInboxMessage, button)
        end
    end
end

function MenuContractor:onClickMessageAction(index)
    local message = self:getSelectedInboxMessage()
    local action = message ~= nil and message.actions[index] or nil
    if action == nil then
        return
    end

    local definition = g_currentMission.TheContractor.Inbox:getKind(message.kind)
    -- 137: an action this machine handles itself (Show on map) sends nothing
    -- and keeps the message.
    if definition ~= nil and definition.onClientAction ~= nil and definition.onClientAction(message, action.key) then
        return
    end

    -- A kind can ask for a confirm first (070's Submit claim).
    local confirmText = definition ~= nil and definition.getConfirmText ~= nil and
        definition.getConfirmText(message, action.key) or nil
    if confirmText ~= nil then
        local messageId = message.id
        YesNoDialog.show(function(target, clickOk)
            if clickOk then
                target:sendMessageAction(messageId, action.key)
            end
        end, self, confirmText)
        return
    end
    self:sendMessageAction(message.id, action.key)
end

function MenuContractor:sendMessageAction(messageId, actionKey)
    local farmId = g_currentMission:getFarmId()
    g_client:getServerConnection():sendEvent(TCMessageActionEvent.new(farmId, messageId, actionKey))

    -- Already applied on the host; a remote client redraws when the
    -- server's answer lands (onDataUpdated).
    self.selectedInboxMessageId = nil
    self:refreshInboxState(farmId, g_currentMission.TheContractor.Jobs)
end

function MenuContractor:getSelectedInboxJob()
    for _, job in ipairs(self.inboxJobs) do
        if job.id == self.selectedInboxJobId then
            return job
        end
    end
    return nil
end

-- 112: who the highlighted Inbox item is from: a job offer's customer, or
-- that of the job a message offers. nil for anything else, and for an ADS
-- repair contract (no customer, 110).
function MenuContractor:getSelectedInboxCustomer()
    local job = self:getSelectedInboxJob()
    if job ~= nil then
        return job:getCustomer()
    end
    local message = self:getSelectedInboxMessage()
    if message ~= nil then
        return g_currentMission.TheContractor.Inbox:getMessageCustomer(message)
    end
    return nil
end

-- 112: a customer as the From and Customer rows name them.
function MenuContractor.getCustomerText(person)
    if person.isOfficial then
        return string.format(g_i18n:getText("tc_customer_official"), person.name)
    end
    return person.name
end

-- Who pays for a job: its customer, the company that posted it (204), or
-- "-" for nobody we can name (an ADS repair contract, or the job's gone).
function MenuContractor.getJobCustomerText(job)
    if job == nil then
        return "-"
    end
    local customer = job:getCustomer()
    if customer ~= nil then
        return MenuContractor.getCustomerText(customer)
    end
    return job:getCustomerName() or "-"
end

-- 113: the player's farm's relationship with a person, as chip text and
-- tone (nil for nobody).
function MenuContractor.getRelationshipChip(person)
    if person == nil then
        return nil
    end
    return g_currentMission.TheContractor.Relationships:getChip(g_currentMission:getFarmId(), person.id)
end

function MenuContractor:updateInboxDetails()
    self:updateInboxMessageDetails()

    local job = self:getSelectedInboxJob()
    self.inboxDetailsBox:setVisible(job ~= nil)
    self:setMenuButtonInfoDirty()
    self:updateWorkerPortrait()
    self.inboxPortraitFrame:setVisible(self:getSelectedInboxCustomer() ~= nil)

    if job == nil then
        return
    end

    self.inboxDetailTitle:setText(job:getDisplayTitle())
    local customer = job:getCustomer()
    self.inboxRowCustomer:setVisible(customer ~= nil)
    self.inboxDetailCustomer:setText(customer ~= nil and MenuContractor.getCustomerText(customer) or "")
    setChip(self.inboxDetailRelationshipChip, self.inboxDetailRelationshipChipText,
        MenuContractor.getRelationshipChip(customer))
    local sourceText = MenuContractor.getOfferSourceText(job)
    self.inboxRowSource:setVisible(sourceText ~= nil)
    self.inboxDetailSource:setText(sourceText or "")

    -- 100: a customer's machine in a repair zone.
    self.inboxRowSkill:setVisible(not job:isWorkshop())
    if job:isWorkshop() then
        self:updateInboxWorkshopDetails(job)
        return
    end
    self.inboxEquipHeading:setText(g_i18n:getText("tc_inbox_equipmentHeading"))
    self.inboxInspectionHeadingRow:setVisible(false)
    self.inboxInspectionRow:setVisible(false)
    self.inboxLabelField:setText(g_i18n:getText("tc_detail_field"))
    self.inboxLabelCrew:setText(g_i18n:getText("tc_detail_crew"))
    self.inboxLabelDelivery:setText(g_i18n:getText("tc_detail_deliverTo"))

    local field = g_fieldManager:getFieldById(job.fieldId)
    local fieldText = TCFieldIds.getName(job.fieldId)
    if field ~= nil and field:getAreaHa() ~= nil then
        fieldText = string.format(g_i18n:getText("tc_inbox_fieldValue"), fieldText,
            g_i18n:formatArea(field:getAreaHa(), 2))
    end
    -- 124, 126: a farmer's yard (its field only says where it is).
    if job:isYardJob() then
        self.inboxLabelField:setText(g_i18n:getText("tc_jobDetails_place"))
        fieldText = job:getLocationText()
    end
    self.inboxDetailField:setText(fieldText)
    -- 132: a future harvest's ready day.
    local readyDay = job:getFutureReadyDay()
    self.inboxRowReady:setVisible(readyDay ~= nil)
    self.inboxDetailReadyDate:setText(readyDay ~= nil and formatMonotonicDay(readyDay) or "")
    self.inboxDetailTargetDate:setText(formatJobDueDate(job))
    self.inboxDetailPrice:setText(g_i18n:formatMoney(job:getPrice(), 0, true, true))
    self:setInboxUrgentChip(job)
    self.inboxDetailCrew:setText(self:getJobCrewText(job))
    -- 075: a job type with no operation skill (fly-tipping, carried by
    -- hand) has no level to meet either.
    local skillText = job:getOperationSkillText()
    setChip(self.inboxDetailSkillChip, self.inboxDetailSkillChipText, skillText ~= nil and string.format(
        g_i18n:getText("tc_inbox_skillValue"), skillText, job.requiredSkillLevel) or
        g_i18n:getText("tc_inbox_skillNone"), "info")
    -- Harvest & haul (035): the hauler is judged on haulage, to the same level.
    -- There's no hauler on a job only the player does (067's bales).
    local hasHauler = job.includesHaulage and not TheContractorJobGeneration.isPlayerOnly(job)
    setChip(self.inboxDetailHaulSkillChip, self.inboxDetailHaulSkillChipText, hasHauler and string.format(
        g_i18n:getText("tc_inbox_skillValue"), g_i18n:getText("tc_skill_haulage"), job.requiredSkillLevel) or nil,
        "info")

    -- Harvest & haul (035): where the crop has to go. 124: what the
    -- farmer's asked for.
    self.inboxRowDelivery:setVisible(job.includesHaulage or job.yardDelivery ~= nil or job.refuel ~= nil or
        job.lotInspection ~= nil or job.silage ~= nil or job.yardAnimals ~= nil or
        job.transport ~= nil)
    self.inboxLabelDelivery:setText(g_i18n:getText("tc_detail_deliverTo"))
    self.inboxDetailDelivery:setText(job.deliveryStationName or "?")
    -- 230: the farmer's bunker, and what has to go in it.
    if job.silage ~= nil then
        self.inboxLabelDelivery:setText(g_i18n:getText("tc_silage_bunkerLabel"))
        self.inboxDetailDelivery:setText(string.format(g_i18n:getText("tc_silage_bunkerValue"),
            TheContractorSilage.getBunkerText(job), g_i18n:formatVolume(job.silage.targetLiters or 0, 0)))
    end
    if job.yardDelivery ~= nil then
        self.inboxLabelDelivery:setText(g_i18n:getText("tc_yardBales_detailOrder"))
        self.inboxDetailDelivery:setText(TheContractorYardBales.getDeliveryText(job))
    end
    -- 126: the farmer's load, and where it's sold.
    if job.yardHaul ~= nil then
        self.inboxDetailDelivery:setText(TheContractorYardHaul.getDeliveryText(job))
    end
    -- 237: the farmer's pallets, and where they're sold.
    if job.yardPallets ~= nil then
        self.inboxDetailDelivery:setText(TheContractorYardPallets.getDeliveryText(job))
    end
    -- 254: the farmer's animals, and the dealer.
    if job.yardAnimals ~= nil then
        self.inboxDetailDelivery:setText(TheContractorYardAnimals.getDeliveryText(job))
    end
    -- 271: the farmer's machine, 272: or the new one and the old one.
    local machineRows = job.transport ~= nil and TheContractorTransport.getRows(job) or {}
    if machineRows[1] ~= nil then
        self.inboxLabelDelivery:setText(g_i18n:getText(machineRows[1].labelKey))
        self.inboxDetailDelivery:setText(machineRows[1].value)
    end
    self.inboxRowMachine2:setVisible(machineRows[2] ~= nil)
    if machineRows[2] ~= nil then
        self.inboxLabelMachine2:setText(g_i18n:getText(machineRows[2].labelKey))
        self.inboxDetailMachine2:setText(machineRows[2].value)
    end
    -- 127: the farmer's machine, and the diesel it needs.
    if job.refuel ~= nil then
        self.inboxLabelDelivery:setText(g_i18n:getText("tc_jobDetails_machine"))
        self.inboxDetailDelivery:setText(TheContractorEmergencyRefuel.getDetailText(job))
    end
    -- 152: the lot, and when its bidding closes.
    if job.lotInspection ~= nil then
        self.inboxLabelDelivery:setText(g_i18n:getText("tc_jobDetails_machine"))
        self.inboxDetailDelivery:setText(TCLotInspections.getDetailText(job))
    end

    self:updateInboxSupplies(job)
    self:updateInboxEquipment(job)
    -- 230: what a silage job asks, in a line, under its kit.
    self.inboxKitNoteBox:setVisible(job.silage ~= nil)
    self.inboxKitNote:setText(job.silage ~= nil and
        g_i18n:getText(TheContractorSilage.getTextKey(job, "offerNote")) or "")

    self.inboxDetailRows:invalidateLayout()
end

-- 214: a quoted offer's price is the market rate, a starting point for the
-- player's quote, so it's labelled as one.
function MenuContractor.getPriceLabelKey(job)
    if TheContractorQuotes.isQuotable(job) then
        return "tc_quote_goingRateLabel"
    end
    return "tc_detail_price"
end

-- 214: an Urgent chip on an offer's price while its customer's in a hurry
-- (the Quote dialog says why), and the price's label.
function MenuContractor:setInboxUrgentChip(job)
    self.inboxLabelPrice:setText(g_i18n:getText(MenuContractor.getPriceLabelKey(job)))
    local isUrgent = job.quote ~= nil and #(job.quote.urgency or {}) > 0
    setChip(self.inboxDetailUrgentChip, self.inboxDetailUrgentChipText,
        isUrgent and g_i18n:getText("tc_quote_urgentChip") or nil, "warn")
end

-- 100: a workshop job's panel, in the field job's rows: the machine and
-- its hours, the work, and (102) whether it's been inspected and what the
-- farm's own kit can do (live, so an inspection or new kit shows at once).
-- The going rate's shown only once it's inspected (getJobPriceText).
function MenuContractor:updateInboxWorkshopDetails(job)
    local workshop = job.workshop
    local isBreakdown = TheContractorRepairContracts.isBreakdownJob(job)
    self.inboxLabelField:setText(g_i18n:getText("tc_repair_detailMachine"))
    self.inboxLabelCrew:setText(g_i18n:getText("tc_repair_detailWork"))

    local machineText = workshop.vehicleName or "?"
    if workshop.operatingHours ~= nil then
        machineText = string.format(g_i18n:getText("tc_repair_machineHours"), machineText,
            math.floor(workshop.operatingHours + 0.5))
    end
    -- 101: and the field it's broken down on. 116, 123: or the farmer's
    -- yard.
    if isBreakdown or TheContractorRepairContracts.isFavourJob(job) then
        local hours = workshop.operatingHours ~= nil and math.floor(workshop.operatingHours + 0.5) or nil
        machineText = job:getLocationText()
        if hours ~= nil then
            machineText = string.format(g_i18n:getText("tc_repair_machineHours"), machineText, hours)
        end
    end
    self.inboxDetailField:setText(machineText)
    self.inboxRowReady:setVisible(false)
    self.inboxDetailTargetDate:setText(formatJobDueDate(job))
    self.inboxDetailPrice:setText(MenuContractor.getJobPriceText(job))
    self:setInboxUrgentChip(job)
    self.inboxDetailCrew:setText(MenuContractor.getWorkshopWorkText(job))
    self.inboxRowDelivery:setVisible(false)
    self.inboxRowMachine2:setVisible(false)
    self.inboxRowSupplies:setVisible(false)

    self.inboxEquipHeading:setText(g_i18n:getText("tc_repair_kitHeading"))
    self:updateInboxWorkshopKit(job)
    -- A breakdown that needs a mobile workshop says what counts as one: ADS's
    -- tool box and service trailer don't, ours and some mods' do.
    local noteKey = MenuContractor.getBreakdownKitNoteKey(job)
    self.inboxKitNoteBox:setVisible(noteKey ~= nil)
    self.inboxKitNote:setText(noteKey ~= nil and g_i18n:getText(noteKey) or "")

    self.inboxDetailRows:invalidateLayout()
end

-- How an hourly-roll offer found the company (Job.offerSource): word of
-- mouth, or the advert campaign it came through. nil for any other job.
function MenuContractor.getOfferSourceText(job)
    if job.offerSource == nil then
        return nil
    elseif job.offerSource == "reputation" then
        return g_i18n:getText("tc_offerSource_reputation")
    elseif job.offerSource == TheContractorShowStands.OFFER_SOURCE then
        -- 171: asked for at the show.
        return g_i18n:getText("tc_offerSource_show")
    elseif TheContractorAdvertising.LEVELS_BY_KEY[job.offerSource] == nil then
        return nil
    end
    return string.format(g_i18n:getText("tc_offerSource_advert"),
        g_i18n:getText("tc_advertising_" .. job.offerSource))
end

-- What a workshop job's work is, in a sentence: 116's favour names the part.
function MenuContractor.getWorkshopWorkText(job)
    if TheContractorRepairContracts.isFavourJob(job) then
        return string.format(g_i18n:getText("tc_repair_work_favour"), TheContractorFarmerFavours.getPartText(job))
    end
    return g_i18n:getText("tc_repair_work_" .. TheContractorRepairContracts.getWorkKey(job))
end

-- 102: whether a job's price can't be shown yet: a workshop offer whose
-- machine hasn't been inspected (its going rate would give the hidden
-- faults away), but never a favour (116).
function MenuContractor.isPriceToAgree(job)
    return job:isWorkshop() and not TheContractorRepairContracts.isFavourJob(job) and
        job.state == TheContractorJob.STATE.OFFERED and not TheContractorRepairContracts.isReadyToQuote(job)
end

-- A job's price: an offer's going rate (214), or what's agreed. 102: "To
-- agree" for a workshop offer not yet inspected.
function MenuContractor.getJobPriceText(job)
    -- 116: a favour's price is the part, known from the start.
    if MenuContractor.isPriceToAgree(job) then
        return g_i18n:getText("tc_repair_priceToAgree")
    end
    -- 203: the farm's own field earns nothing (204: unless it's posted,
    -- for the price asked).
    if job:isOwnField() then
        if job:isPostedOut() then
            return g_i18n:formatMoney(TCOwnJobPosting.getShownPrice(job), 0, true, true)
        end
        return "-"
    end
    -- 279: nor does fetching bales it's bought.
    if TheContractorBaleSales.isCollectJob(job) then
        return "-"
    end
    return g_i18n:formatMoney(job:getPrice(), 0, true, true)
end

-- 102: a fix's chip: what the farm can do with its own kit.
MenuContractor.FIX_STATUS_CHIPS = {
    available = { key = "tc_repair_chipAvailable", tone = "good" },
    missing = { key = "tc_repair_chipMissing", tone = "bad" },
    notPossible = { key = "tc_repair_chipNotPossible", tone = "info" },
}

-- 102: what a fix the farm can't do lacks, as the own workshop upgrades that
-- bring it: "needs Machine tools". Kit the farm has is never named.
function MenuContractor.getFixKitText(row)
    return string.format(g_i18n:getText("tc_repair_fixNeeds"), TCADSRepairContracts.getUpgradeNames(row.missing))
end

-- 102: the checklist rows for every fault found so far, for the Inbox and
-- the Workshop tab: { fault, row } pairs, a fixed fault with no rows.
function MenuContractor.getFaultChecklistRows(farmPlan)
    local rows = {}
    for _, fault in ipairs(farmPlan ~= nil and farmPlan.faults or {}) do
        if fault.done then
            table.insert(rows, { fault = fault })
        else
            for _, row in ipairs(TCADSRepairContracts.getFaultChecklist(fault)) do
                table.insert(rows, { fault = fault, row = row })
            end
        end
    end
    return rows
end

-- The note under a field breakdown's kit that says what a mobile workshop
-- is, for one that needs one, or nil.
function MenuContractor.getBreakdownKitNoteKey(job)
    if not TheContractorRepairContracts.isBreakdownJob(job) or
            TheContractorRepairContracts.getBreakdownKitKey(job.workshop.serviceLevel) ~= "mobile" then
        return nil
    end
    return "tc_breakdown_mobileNote"
end

-- 102: a workshop offer's Inspection section (one row) and its Kit
-- checklist below it: for a field breakdown (101) the kit that can fix it
-- on the spot; for a service, hand tools; for a repair, once it's been
-- inspected, a row per fault and way to fix it ("Turbocharger · Repair ·
-- needs Machine tools" / Missing, "Turbocharger · Replace · Hand tools" /
-- Available, or Not possible where ADS doesn't allow it). Missing kit
-- never blocks the job: a dealer or a hired mobile workshop can do it.
function MenuContractor:updateInboxWorkshopKit(job)
    local vehicle = TheContractorRepairContracts.getVehicle(job)
    local inspected = vehicle ~= nil and TCADSRepairContracts.isInspected(vehicle)
    -- 116: a favour's farmer has said what's wrong, so there's nothing to
    -- find out before taking it on.
    local isFavour = TheContractorRepairContracts.isFavourJob(job)
    self.inboxInspectionHeadingRow:setVisible(not isFavour)
    self.inboxInspectionRow:setVisible(not isFavour)
    self.inboxInspectionName:setText(g_i18n:getText("tc_repair_inspectionRow"))
    setChip(self.inboxInspectionChip, self.inboxInspectionChipText,
        g_i18n:getText(inspected and "tc_repair_chipInspected" or "tc_repair_chipNeedsInspection"),
        inspected and "good" or "warn")

    local rows = {}
    if isFavour then
        -- The part to bring, from stock or bought for it; it's fitted by hand.
        table.insert(rows, { name = string.format(g_i18n:getText("tc_favour_kitRowPart"),
            TheContractorFarmerFavours.getPartText(job)), chip = g_i18n:getText("tc_favour_chipBring"), tone = "info" })
    elseif TheContractorRepairContracts.isBreakdownJob(job) then
        local fieldService = job.workshop.serviceLevel
        local hasKit = TheContractorRepairContracts.hasBreakdownKit(job.farmId, fieldService)
        table.insert(rows, { name = g_i18n:getText("tc_breakdown_kit_" ..
            TheContractorRepairContracts.getBreakdownKitKey(fieldService)),
            chip = g_i18n:getText(hasKit and "tc_repair_chipAvailable" or "tc_repair_chipMissing"),
            tone = hasKit and "good" or "bad" })
    elseif job.workshop.kind == TCADSRepairContracts.KIND.MAINTENANCE then
        table.insert(rows, { name = string.format(g_i18n:getText("tc_repair_kitRowService"),
            g_i18n:getText("tc_repair_handTools")), chip = g_i18n:getText("tc_repair_chipAvailable"), tone = "good" })
    elseif not inspected then
        table.insert(rows, { name = g_i18n:getText("tc_repair_kitRowUnknown"),
            chip = g_i18n:getText("tc_repair_chipUnknown"), tone = "info" })
    else
        local farmPlan = TheContractorRepairContracts.getFarmPlan(job, vehicle)
        for _, entry in ipairs(MenuContractor.getFaultChecklistRows(farmPlan)) do
            local faultName = TCADSRepairContracts.getText(entry.fault.nameKey)
            if entry.row == nil then
                table.insert(rows, { name = faultName, chip = g_i18n:getText("tc_repair_chipFixed"), tone = "good" })
            else
                local status = MenuContractor.FIX_STATUS_CHIPS[entry.row.status]
                local name = string.format(g_i18n:getText("tc_repair_kitRow"), faultName,
                    g_i18n:getText("tc_repair_option_" .. entry.row.operation))
                -- Only kit the farm lacks is named.
                if entry.row.status == "missing" and #entry.row.missing > 0 then
                    name = string.format(g_i18n:getText("tc_repair_kitRowKit"), name,
                        MenuContractor.getFixKitText(entry.row))
                end
                table.insert(rows, { name = name, chip = g_i18n:getText(status.key), tone = status.tone })
            end
        end
    end

    for i = 1, MenuContractor.INBOX_EQUIPMENT_SLOTS do
        local row = rows[i]
        self["inboxEquipRow" .. i]:setVisible(row ~= nil)
        if row ~= nil then
            self["inboxEquipName" .. i]:setText(row.name)
            setChip(self["inboxEquipChip" .. i], self["inboxEquipChipText" .. i], row.chip, row.tone)
        end
    end
end

-- 102: how much of an inspected repair the farm's own kit covers: "full"
-- (every fault its cheapest way, a repair wherever ADS allows one),
-- "partial" (some only by replacing, for want of an upgrade) or "none"
-- (some it can't do at all). nil before the inspection.
function MenuContractor.getKitCoverage(farmPlan)
    if farmPlan == nil or farmPlan.plan == nil then
        return nil
    end
    if not farmPlan.plan.canDo then
        return "none"
    end
    if #(farmPlan.repairNeeds or {}) > 0 then
        return "partial"
    end
    return "full"
end

-- Who can do the job: one worker (or the player), two for harvest & haul
-- (035) unless the player hauls, or the player alone for work the AI
-- helper can't do (032's playerOnly, bale wrapping, and 067's bales to
-- deliver).
-- 221: the skill a job expects ("Baling 6", as the inbox shows it), and
-- for a harvest and haul a crew can do, the hauler's ("Haulage 6"). Both
-- nil where nothing's expected: no operation skill (075), a workshop job,
-- or the farm's own field (203).
function MenuContractor.getExpectedSkillTexts(job)
    local skillText = job:getOperationSkillText()
    if skillText == nil or job:isWorkshop() or job:isOwnField() then
        return nil, nil
    end
    local format = g_i18n:getText("tc_inbox_skillValue")
    local haulText = nil
    if job.includesHaulage and not TheContractorJobGeneration.isPlayerOnly(job) then
        haulText = string.format(format, g_i18n:getText("tc_skill_haulage"), job.requiredSkillLevel)
    end
    return string.format(format, skillText, job.requiredSkillLevel), haulText
end

function MenuContractor:getJobCrewText(job)
    if TheContractorJobGeneration.isPlayerOnly(job) then
        return g_i18n:getText("tc_inbox_crewPlayerOnly")
    end
    if TheContractorAllocation.getRequiredWorkerCount(job) > 1 then
        return g_i18n:getText("tc_inbox_crewHaul")
    end
    return g_i18n:getText("tc_inbox_crewOne")
end

-- Supplies (032): the products a job would draw from the farm's stock
-- with this equipment, and whether the farm has any of them. Another mod's
-- product (TCJobSupplies.isModProduct) is only named when the farm has
-- some, or the row would list twenty-odd of FS25_SoilFertilizer's.
local function getSupplyStock(job, vehicles)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    local farmId = g_currentMission:getFarmId()
    local entries, modEntries, anyInStock = {}, {}, false
    for _, fillTypeIndex in ipairs(TCJobSupplies.getRequiredFillTypes(jobDef, vehicles, job)) do
        local stock = TCJobSupplies.getFarmStock(farmId, fillTypeIndex)
        local entry = { fillTypeIndex = fillTypeIndex, stock = stock }
        if stock > 0 or not TCJobSupplies.isModProduct(fillTypeIndex) then
            table.insert(entries, entry)
        else
            table.insert(modEntries, entry)
        end
        if stock > 0 then
            anyInStock = true
        end
    end
    -- Equipment that only takes the other mod's products still names them.
    if #entries == 0 then
        entries = modEntries
    end
    return entries, anyInStock
end

local function joinSupplyTitles(entries)
    local titles = {}
    for _, entry in ipairs(entries) do
        table.insert(titles, g_fillTypeManager:getFillTypeTitleByIndex(entry.fillTypeIndex))
    end
    return table.concat(titles, g_i18n:getText("tc_supplies_or"))
end

-- The Inbox's supplies row: what the farm's equipment for the job would
-- use and how much of it's in stock; hidden for a job that uses nothing.
function MenuContractor:updateInboxSupplies(job)
    local entries, anyInStock = getSupplyStock(job,
        TheContractorJobGeneration.getFarmVehicles(g_currentMission:getFarmId()))
    self.inboxRowSupplies:setVisible(#entries > 0)
    if #entries == 0 then
        return
    end

    if not anyInStock then
        setChip(self.inboxDetailSuppliesChip, self.inboxDetailSuppliesChipText,
            g_i18n:getText("tc_inbox_suppliesNone"), "warn")
        self.inboxDetailSupplies:setText(string.format(g_i18n:getText("tc_inbox_suppliesNeeded"),
            joinSupplyTitles(entries)))
        return
    end

    local parts = {}
    for _, entry in ipairs(entries) do
        table.insert(parts, TCJobSupplies.formatAmount(entry.fillTypeIndex, entry.stock))
    end
    setChip(self.inboxDetailSuppliesChip, self.inboxDetailSuppliesChipText,
        g_i18n:getText("tc_inbox_suppliesInStock"), "good")
    self.inboxDetailSupplies:setText(table.concat(parts, ", "))
end

-- inboxEquipRow1..N in MenuContractor.xml.
MenuContractor.INBOX_EQUIPMENT_SLOTS = 6

-- The equipment a job needs, as { key, isHaulage } in display order, keyed
-- like TCEquipmentClass.getMissingEquipment/getMissingHaulageEquipment so
-- each row can be checked off against those. The core pieces always show;
-- the conditional ones (a tractor, a seed tank, a matching header, a
-- trailer that hitches) only when they're actually needed - the missing
-- lists name them when they're a problem, jobMayNeedTractor when the
-- farm's own kit has to be towed.
function MenuContractor:getInboxEquipmentRows(job, missingFree, haulageMissingFree)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    local rows = {}
    if jobDef == nil then
        return rows
    end

    local function add(key, isHaulage)
        for _, row in ipairs(rows) do
            if row.key == key and row.isHaulage == isHaulage then
                return
            end
        end
        table.insert(rows, { key = key, isHaulage = isHaulage })
    end

    -- 067: a straw delivery needs nothing in particular - whatever the
    -- player moves bales with. One unchecked row says so. 075: fly-tipping
    -- is carried by hand to a skip. 107: a job type can name its own
    -- (equipmentNeed: a fallen tree's chainsaw).
    if jobDef.noEquipment then
        local key = jobDef.equipmentNeed or (jobDef.rewardPerItem ~= nil and "disposalSkip" or "baleTransport")
        table.insert(rows, { key = key, isHaulage = false, isUnchecked = true })
        return rows
    end

    if TCEquipmentClass.usesHarvester(jobDef) then
        add("cutter", false)
        add("harvester", false)
    else
        add("implement", false)
    end
    for _, key in ipairs(missingFree) do
        add(key, false)
    end
    if g_currentMission.TheContractor.Allocation:jobMayNeedTractor(g_currentMission:getFarmId(), job) then
        add("tractor", false)
    end

    if job.includesHaulage and not TheContractorJobGeneration.isPlayerOnly(job) then
        add("haulTractor", true)
        add("trailer", true)
        for _, key in ipairs(haulageMissingFree) do
            add(key, true)
        end
    end
    return rows
end

-- Player-facing name of one equipment row, e.g. "Header or harvester for
-- Canola", "Plow", "Trailer that takes Wheat (if a worker hauls)".
local function getEquipmentNeedText(key, isHaulage, job)
    local text
    local textKey = TCEquipmentClass.getHarvestKitTextKey("tc_equipment_need_", key,
        TheContractorJobGeneration.JOB_TYPES[job.jobType])
    if key == "implement" then
        text = TCEquipmentClass.getImplementText("tc_equipment_need_implement_", job:getTypeLabel(),
            job:getCropTitle())
    elseif key == "cutter" or key == "cutterMismatch" or key == "trailer" then
        text = string.format(g_i18n:getText(textKey),
            job:getCropTitle() or g_i18n:getText("tc_equipment_anyCrop"))
    else
        text = g_i18n:getText(textKey)
    end
    if isHaulage then
        text = string.format(g_i18n:getText("tc_equipment_need_haulageSuffix"), text)
    end
    return text
end

-- One row per piece of equipment with an Owned / Busy (owned, but out on
-- another job or in cooldown) / Missing chip - live against the current
-- fleet rather than job.equipmentAvailable (a snapshot from generation
-- time), so buying the missing piece shows up here straight away.
function MenuContractor:updateInboxEquipment(job)
    local farmId = g_currentMission:getFarmId()
    local allocation = g_currentMission.TheContractor.Allocation
    local missingOwned, missingFree = allocation:getMissingEquipment(farmId, job)
    local haulageOwned, haulageFree = {}, {}
    if job.includesHaulage and not TheContractorJobGeneration.isPlayerOnly(job) then
        haulageOwned, haulageFree = allocation:getMissingHaulageEquipment(farmId, job)
    end

    local rows = self:getInboxEquipmentRows(job, missingFree, haulageFree)
    for i = 1, MenuContractor.INBOX_EQUIPMENT_SLOTS do
        local row = rows[i]
        self["inboxEquipRow" .. i]:setVisible(row ~= nil)
        if row ~= nil then
            local owned = row.isHaulage and haulageOwned or missingOwned
            local free = row.isHaulage and haulageFree or missingFree
            local chip, chipText = self["inboxEquipChip" .. i], self["inboxEquipChipText" .. i]
            if row.isUnchecked then
                setChip(chip, chipText, nil)
            elseif table.hasElement(owned, row.key) then
                setChip(chip, chipText, g_i18n:getText("tc_inbox_equipmentStatusMissing"), "bad")
            elseif table.hasElement(free, row.key) then
                setChip(chip, chipText, g_i18n:getText("tc_inbox_equipmentStatusBusy"), "warn")
            else
                setChip(chip, chipText, g_i18n:getText("tc_inbox_equipmentStatusOwned"), "good")
            end
            self["inboxEquipName" .. i]:setText(getEquipmentNeedText(row.key, row.isHaulage, job))
        end
    end
end

-- SmoothList dataSource/delegate, shared across every table on the page
-- (see initialize's setDataSource/setDelegate) —
-- one flat section each, no section headers, same shape as FS25_RedTape's
-- table renderers just implemented directly on the frame since there's only
-- ever the one list per table.
function MenuContractor:getNumberOfSections(list)
    return 1
end

function MenuContractor:getNumberOfItemsInSection(list, section)
    if list == self.jobsTable then
        return #self.listedJobs
    elseif list == self.jobsCompletedTable then
        return #self.completedJobs
    elseif list == self.allocationWorkerTable then
        return #self.allocationWorkerRows
    elseif list == self.allocationEquipmentTable then
        return #self.allocationEquipmentRows
    elseif list == self.staffTable then
        return self:getStaffRowCount()
    elseif list == self.financesInvoiceTable then
        return #self.invoiceList
    elseif list == self.financesOverheadTable then
        return #self.overheadRows
    elseif list == self.financesLeaseTable then
        return #self.leaseRows
    elseif list == self.logbookJobTable then
        return #self.logbookJobs
    elseif list == self.logbookVehicleTable then
        return #self.logbookVehicleRows
    elseif list == self.logbookDetailTable then
        return #self.logbookDetailRows
    elseif list == self.suppliesTable or list == self.suppliesBaleTable then
        return #self.suppliesRows
    elseif list == self.suppliesBaleSaleTable then
        return #self.baleSaleRows
    elseif list == self.suppliesDetailTable then
        return #self.suppliesDetailRows
    elseif list == self.workshopTable then
        return #self.workshopJobs
    elseif list == self.workshopDetailTable then
        return #self.workshopDetailRows
    elseif list == self.auctionTable then
        return #self.auctionLots
    elseif list == self.auctionDetailTable then
        return #self.auctionDetailRows
    elseif list == self.showTimetableTable then
        return #self.showTimetableRows
    elseif list == self.showResultsTable then
        return #self.showResultRows
    elseif list == self.inboxMessageTable then
        return #self.inboxMessages
    end
    return #self.inboxJobs
end

function MenuContractor:populateCellForItemInSection(list, section, index, cell)
    if list == self.jobsTable then
        self:populateJobCell(index, cell)
        return
    elseif list == self.jobsCompletedTable then
        self:populateCompletedJobCell(index, cell)
        return
    elseif list == self.allocationWorkerTable then
        self:populateAllocationWorkerCell(index, cell)
        return
    elseif list == self.allocationEquipmentTable then
        self:populateAllocationEquipmentCell(index, cell)
        return
    elseif list == self.staffTable then
        self:populateStaffCell(index, cell)
        return
    elseif list == self.financesInvoiceTable then
        self:populateInvoiceCell(index, cell)
        return
    elseif list == self.financesOverheadTable then
        self:populateOverheadCell(index, cell)
        return
    elseif list == self.financesLeaseTable then
        self:populateLeaseCell(index, cell)
        return
    elseif list == self.logbookJobTable then
        self:populateLogbookJobCell(index, cell)
        return
    elseif list == self.logbookVehicleTable then
        self:populateLogbookVehicleCell(index, cell)
        return
    elseif list == self.logbookDetailTable then
        self:populateLogbookDetailCell(index, cell)
        return
    elseif list == self.suppliesTable then
        self:populateSupplyCell(index, cell)
        return
    elseif list == self.suppliesBaleTable then
        MenuContractor.populateBaleCell(self.suppliesRows[index], cell)
        return
    elseif list == self.suppliesBaleSaleTable then
        MenuContractor.populateBaleCell(self.baleSaleRows[index], cell)
        return
    elseif list == self.suppliesDetailTable then
        self:populateSupplyDetailCell(index, cell)
        return
    elseif list == self.workshopTable then
        self:populateWorkshopCell(index, cell)
        return
    elseif list == self.workshopDetailTable then
        self:populateWorkshopDetailCell(index, cell)
        return
    elseif list == self.auctionTable then
        self:populateAuctionLotCell(index, cell)
        return
    elseif list == self.auctionDetailTable then
        self:populateAuctionDetailCell(index, cell)
        return
    elseif list == self.showTimetableTable then
        self:populateShowTimetableCell(index, cell)
        return
    elseif list == self.showResultsTable then
        self:populateShowResultCell(index, cell)
        return
    end

    -- 050: a message's row: its category chip and title.
    if list == self.inboxMessageTable then
        local message = self.inboxMessages[index]
        if message ~= nil then
            local chipText, chipTone = g_currentMission.TheContractor.Inbox:getChip(message)
            setChip(cell:getAttribute("kindChip"), cell:getAttribute("kindChipText"), chipText, chipTone)
            cell:getAttribute("messageTitle"):setText(TheContractorInbox.getTitle(message))
        end
        return
    end

    local job = self.inboxJobs[index]
    if job == nil then
        return
    end

    cell:getAttribute("jobType"):setText(job:getListTitle())

    cell:getAttribute("field"):setText(job:getListFieldText())

    cell:getAttribute("targetDate"):setText(formatJobDueShort(job))
    cell:getAttribute("price"):setText(MenuContractor.getJobPriceText(job))

    -- Live, same reasoning as updateInboxDetails.
    local jobDef = TCEquipmentClass.getJobDef(job)
    local chip, chipText = cell:getAttribute("equipmentChip"), cell:getAttribute("equipmentChipText")
    -- 100: a workshop job needs ADS's tools, not machines of ours. 102: it
    -- has to be inspected first, and missing tools only mean subcontracting.
    local canDo
    if TheContractorRepairContracts.isFavourJob(job) then
        -- 116: nothing to inspect first, and no kit: it's fitted by hand.
        canDo = TheContractorJobs.getAcceptProblem(job) == nil
    elseif job:isWorkshop() then
        local vehicle = TheContractorRepairContracts.getVehicle(job)
        if vehicle ~= nil and not TCADSRepairContracts.isInspected(vehicle) then
            setChip(chip, chipText, g_i18n:getText("tc_repair_chipInspect"), "warn")
            return
        end
        -- Replace-only for want of an upgrade: "Part".
        local coverage = vehicle ~= nil and not TheContractorRepairContracts.isBreakdownJob(job) and
            MenuContractor.getKitCoverage(TheContractorRepairContracts.getFarmPlan(job, vehicle)) or nil
        if coverage == "partial" and TheContractorJobs.getAcceptProblem(job) == nil then
            setChip(chip, chipText, g_i18n:getText("tc_repair_chipPartial"), "warn")
            return
        end
        canDo = TheContractorJobs.getAcceptProblem(job) == nil and TheContractorRepairContracts.getToolsWarning(job) == nil
    else
        canDo = jobDef == nil or g_currentMission.TheContractor.JobGeneration:canFulfill(g_currentMission:getFarmId(),
            jobDef, job:getFruitTypeIndex())
    end
    if canDo then
        setChip(chip, chipText, g_i18n:getText("tc_inbox_equipmentYes"), "good")
    else
        setChip(chip, chipText, g_i18n:getText("tc_inbox_equipmentNo"), "bad")
    end
end

function MenuContractor:onListSelectionChanged(list, section, index)
    if list == self.jobsTable then
        local job = self.listedJobs[index]
        -- The pickers' focus links keep a gamepad off this list while
        -- allocating, but a mouse can still pick a job. Another job closes
        -- the allocation properly; the same one (a reload re-raising this)
        -- leaves it alone.
        if self.allocatingJobId ~= nil then
            if job ~= nil and job.id == self.allocatingJobId then
                return
            end
            self.allocatingJobId = nil
            self.jobsCompletedContainer:setVisible(true)
        end
        self.selectedJobId = job ~= nil and job.id or nil
        self:updateJobDetails()
        return
    end

    -- Just tracks the highlight and redraws the report text - must not
    -- reload the list (reloadData re-raises this, see the equipment picker
    -- note below).
    if list == self.jobsCompletedTable then
        local job = self.completedJobs[index]
        self.selectedCompletedJobId = job ~= nil and job.id or nil
        self:updateCompletedJobReport()
        return
    end

    -- Allocation (018) worker picker: row 1 is always the synthetic
    -- "Myself" entry (workerId nil). Like the equipment picker below,
    -- moving through the list only tracks the highlighted row - picking is
    -- btnAllocateToggleWorker's job (035), and the same no-reload rule
    -- applies.
    if list == self.allocationWorkerTable then
        self.allocationHighlightedWorkerIndex = index
        self:updateAllocationWorkerToggleButton()
        -- 221: their ratings under the pickers (no reload, so safe here).
        local job = self:getAllocatingJob()
        if job ~= nil then
            self:updateAllocationWorkerInfo(job)
        end
        return
    end

    -- Allocation (018) equipment picker: moving through the list only
    -- tracks which row is highlighted — selecting/deselecting it for the job
    -- is btnAllocateToggleEquipment's job (see
    -- onClickToggleAllocationEquipment). Must stay side-effect free:
    -- SmoothListElement:reloadData re-raises this with the current index,
    -- so reloading from here would recurse until stack overflow.
    if list == self.allocationEquipmentTable then
        self.allocationHighlightedEquipmentIndex = index
        self:updateAllocationEquipmentToggleButton()
        return
    end

    -- 167: the Show tab's highlighted row (an entry's Withdraw or Judge's
    -- card). Tracks the highlight only, as the pickers above.
    if list == self.showTimetableTable then
        self.showHighlightedIndex = index
        self:setMenuButtonInfoDirty()
        return
    end

    if list == self.staffTable then
        if self.staffView == "candidates" or self.staffView == "agency" then
            local candidate = self.candidateList[index]
            self.selectedCandidateId = candidate ~= nil and candidate.id or nil
        elseif self.staffView == "others" then
            local row = self.personRows[index]
            self.selectedPersonId = row ~= nil and row.person.id or nil
        else
            local worker = self.rosterWorkers[index]
            self.selectedRosterWorkerId = worker ~= nil and worker.id or nil
            -- 090: past the workers, an office row.
            local officeRow = worker == nil and self.officeRows[index - #self.rosterWorkers] or nil
            self.selectedOfficeRole = officeRow ~= nil and officeRow.role or nil
        end
        self:updateStaffDetails()
        return
    end

    -- Like the completed-jobs list: just tracks the highlight, no reload.
    if list == self.financesInvoiceTable then
        local invoice = self.invoiceList[index]
        self.selectedInvoiceId = invoice ~= nil and invoice.id or nil
        self:updateInvoiceDetails()
        return
    end

    if list == self.financesOverheadTable then
        local definition = self.overheadRows[index]
        self.selectedOverheadKey = definition ~= nil and definition.key or nil
        self:updateOverheadDetails()
        return
    end

    if list == self.financesLeaseTable then
        local row = self.leaseRows[index]
        self.selectedLeaseFarmlandId = row ~= nil and row.farmlandId or nil
        self:updateLeaseDetails()
        return
    end

    -- Logbook (060): the two left-hand lists redraw the detail list; the
    -- detail list only tracks its highlight, for the bottom-bar jumps.
    -- None of them reload their own list from here.
    if list == self.logbookJobTable then
        local entry = self.logbookJobs[index]
        self.selectedLogbookJobId = entry ~= nil and entry.jobId or nil
        self:updateLogbookDetails()
        return
    end

    if list == self.logbookVehicleTable then
        local row = self.logbookVehicleRows[index]
        self.selectedLogbookVehicleId = row ~= nil and row.id or nil
        self:updateLogbookDetails()
        return
    end

    if list == self.logbookDetailTable then
        self.logbookDetailIndex = index
        self:setMenuButtonInfoDirty()
        return
    end

    -- 138: the catalogue redraws its detail panel; no reload from here.
    if list == self.auctionTable then
        local lot = self.auctionLots[index]
        self.selectedAuctionLotNumber = lot ~= nil and lot.number or nil
        self:updateAuctionLotDetails()
        return
    end

    -- Supplies (064): the list redraws the detail panel; the detail list
    -- is only there to scroll.
    if list == self.suppliesTable or list == self.suppliesBaleTable or list == self.suppliesBaleSaleTable then
        -- A reload or opening the page raises this for both of the Bales
        -- view's tables: the other one only takes over once it has focus.
        if list ~= self.activeSupplyTable then
            if FocusManager:getFocusedElement() ~= list then
                return
            end
            self:setActiveSupplyTable(list)
        end
        local rows = list == self.suppliesBaleSaleTable and self.baleSaleRows or self.suppliesRows
        local row = rows[index]
        self.selectedSupplyKey = row ~= nil and row.key or nil
        self:updateSupplyDetails()
        self.suppliesButtonKey = nil
        self:setMenuButtonInfoDirty()
        return
    end

    if list == self.suppliesDetailTable then
        return
    end

    -- Workshop (100): the same, for the highlighted job.
    if list == self.workshopTable then
        local job = self.workshopJobs[index]
        self.selectedWorkshopJobId = job ~= nil and job.id or nil
        self:updateWorkshopJobDetails()
        return
    end

    if list == self.workshopDetailTable then
        return
    end

    if list ~= self.inboxTable and list ~= self.inboxMessageTable then
        return
    end

    -- A reload re-raises this for both tables; only the focused one (or
    -- either, while neither has focus) says what's selected.
    local other = list == self.inboxTable and self.inboxMessageTable or self.inboxTable
    if FocusManager:getFocusedElement() == other then
        return
    end
    if list == self.inboxMessageTable then
        local message = self.inboxMessages[index]
        self.selectedInboxMessageId = message ~= nil and message.id or nil
        self.selectedInboxJobId = nil
    else
        local job = self.inboxJobs[index]
        self.selectedInboxJobId = job ~= nil and job.id or nil
        self.selectedInboxMessageId = nil
    end
    self:updateInboxDetails()
end

-- Jobs (133) — every taken-on job in one list (TCJobList): those that can
-- be worked now first, soonest due on top, then the ones still to come by
-- the day they're ready (132). jobsViewSelector narrows it to either part.
-- Replaced 015's month grid. Acceptance and allocation are still decoupled
-- (Q25): an accepted job is listed whether or not it's allocated yet.
function MenuContractor:refreshJobsState(farmId, jobs)
    -- Any refresh drops an allocation in progress (018).
    -- onClickConfirmAllocation/onClickCancelAllocation already set this nil
    -- themselves before calling refreshJobsState, so this is a harmless
    -- re-assignment on that path.
    self.allocatingJobId = nil

    local viewIndex = 1
    local viewTexts = {}
    for i, view in ipairs(TCJobList.VIEWS) do
        if view == self.jobsView then
            viewIndex = i
        end
        table.insert(viewTexts, g_i18n:getText("tc_jobs_view_" .. view))
    end
    self.jobsView = TCJobList.VIEWS[viewIndex]
    self.jobsViewSelector:setTexts(viewTexts)
    self.jobsViewSelector:setState(viewIndex)

    -- reloadData re-raises the selection callback with the old index, so
    -- the wanted job is held on to first (as the Workshop tab does).
    local wantedJobId = self.selectedJobId
    self.listedJobs = TCJobList.build(jobs:getAllJobs(farmId), self.jobsView)
    self.jobsTable:reloadData()

    -- Same shape as refreshInboxState/FS25_RedTape's onSwitchSchemeDisplay:
    -- reload first, then show/hide a plain wrapping container rather than
    -- the SmoothList itself (a hidden SmoothList keeps a stale selected
    -- index and crashes the base game's update/mouseEvent).
    local hasJobs = #self.listedJobs > 0
    self.jobsListContainer:setVisible(hasJobs)
    self.jobsEmptyText:setVisible(not hasJobs)
    self.jobsEmptyText:setText(g_i18n:getText("tc_jobs_empty_" .. self.jobsView))

    if hasJobs then
        local selectedIndex = 1
        for i, job in ipairs(self.listedJobs) do
            if job.id == wantedJobId then
                selectedIndex = i
            end
        end
        if self.jobsTable:getSelectedIndexInSection() ~= selectedIndex then
            self.jobsTable:setSelectedIndex(selectedIndex)
        end
        self.selectedJobId = self.listedJobs[selectedIndex].id
    else
        self.selectedJobId = nil
    end

    self:updateJobDetails()
    self:refreshCompletedJobsState(farmId, jobs)
end

function MenuContractor:onClickJobsView()
    self.jobsView = TCJobList.VIEWS[self.jobsViewSelector:getState()] or "all"
    self.selectedJobId = nil
    self:refreshJobsState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Jobs)
end

-- Completed jobs (029 follow-up) -----------------------------------------

-- The day a completed job finished on, as a date (TCCalendar dates a past
-- day as it fell, across a change of days per month).
local function formatCompletedAt(completedAt)
    if completedAt == nil then
        return "-"
    end
    return TCCalendar.formatDay(math.floor(completedAt / (24 * 60)))
end

-- Same reload-then-show-the-wrapping-container shape as
-- refreshJobsState (never toggle the SmoothList itself). Keeps the
-- highlighted job if it's still listed, otherwise re-picks the newest.
function MenuContractor:refreshCompletedJobsState(farmId, jobs)
    self.completedJobs = jobs:getJobsByState(farmId, TheContractorJob.STATE.COMPLETED)
    table.sort(self.completedJobs, function(a, b)
        if (a.completedAt or -1) ~= (b.completedAt or -1) then
            return (a.completedAt or -1) > (b.completedAt or -1)
        end
        return a.id > b.id
    end)

    self.jobsCompletedTable:reloadData()

    local hasJobs = #self.completedJobs > 0
    self.jobsCompletedContainer:setVisible(self.allocatingJobId == nil)
    self.jobsCompletedEmptyText:setVisible(not hasJobs)
    self.jobsCompletedListContainer:setVisible(hasJobs)

    local selectedIndex = nil
    for i, job in ipairs(self.completedJobs) do
        if job.id == self.selectedCompletedJobId then
            selectedIndex = i
        end
    end
    if hasJobs then
        selectedIndex = selectedIndex or 1
        self.jobsCompletedTable:setSelectedIndex(selectedIndex)
        self.selectedCompletedJobId = self.completedJobs[selectedIndex].id
    else
        self.selectedCompletedJobId = nil
    end

    self:updateCompletedJobReport()
end

function MenuContractor:populateCompletedJobCell(index, cell)
    local job = self.completedJobs[index]
    if job == nil then
        return
    end

    cell:getAttribute("jobType"):setText(job:getListTitle())

    cell:getAttribute("field"):setText(job:getListFieldText())

    cell:getAttribute("completed"):setText(formatCompletedAt(job.completedAt))

    local chip, chipText = cell:getAttribute("qualityChip"), cell:getAttribute("qualityChipText")
    if job.qualityScore ~= nil then
        setChip(chip, chipText, string.format("%d%%", job.qualityScore), getQualityChipTone(job.qualityScore))
    else
        setChip(chip, chipText, "-", "neutral")
    end
end

-- Who did it: the player who took it on (093), or the worker(s) by name.
-- A worker released since is no longer on the roster, so they're shown as
-- a former employee.
function MenuContractor:getCompletedJobCrewText(job)
    local workerIds = job:getWorkerIds()
    if #workerIds == 0 then
        return job:getPlayerName()
    end

    local staff = g_currentMission.TheContractor.Staff
    local names = {}
    for _, workerId in ipairs(workerIds) do
        local worker = staff:getWorker(job.farmId, workerId)
        table.insert(names, worker ~= nil and TheContractorStaff.getListName(worker) or
            g_i18n:getText("tc_calendar_formerWorker"))
    end
    return table.concat(names, ", ")
end

function MenuContractor:updateCompletedJobReport()
    local job = nil
    for _, candidate in ipairs(self.completedJobs) do
        if candidate.id == self.selectedCompletedJobId then
            job = candidate
        end
    end

    if job == nil then
        self.jobsCompletedReport:setText("")
        return
    end
    -- 141: there's nothing to report of going to an auction (165: or the show).
    if job.auctionId ~= nil then
        local key = TCAuctionAttendance.getJobKind(job) == "show" and "tc_attendShow_completedReport" or
            "tc_attendAuction_completedReport"
        self.jobsCompletedReport:setText(g_i18n:getText(key))
        return
    end
    -- 279: nor of fetching bales the farm bought.
    if TheContractorBaleSales.isCollectJob(job) then
        self.jobsCompletedReport:setText(g_i18n:getText("tc_collectBales_completedReport"))
        return
    end

    -- 204: a posted job's contractor, and what it's owed.
    local postedReport = MenuContractor.getPostedJobReport(job)
    if postedReport ~= nil then
        self.jobsCompletedReport:setText(postedReport)
        return
    end

    -- 203: no pay or quality score for the farm's own field.
    if job:isOwnField() then
        self.jobsCompletedReport:setText(string.format(g_i18n:getText("tc_ownJob_completedReport"),
            self:getCompletedJobCrewText(job), TheContractorJob.formatMinutes(job:getTimeTakenMinutes()),
            g_i18n:formatMoney(job.fuelCost, 0, true, true), job.fuelUsedLiters, job.stuckInterventions))
        return
    end
    self.jobsCompletedReport:setText(string.format(g_i18n:getText("tc_calendar_completedReport"),
        self:getCompletedJobCrewText(job),
        job:getPaymentText(),
        TheContractorJob.formatMinutes(job:getTimeTakenMinutes()),
        g_i18n:formatMoney(job.fuelCost, 0, true, true), job.fuelUsedLiters,
        job.qualityScore ~= nil and string.format("%d%%", job.qualityScore) or "-",
        job.stuckInterventions))
end

function MenuContractor:getSelectedJob()
    for _, job in ipairs(self.listedJobs) do
        if job.id == self.selectedJobId then
            return job
        end
    end
    return nil
end

-- A job's due date with how long's left: "today", "tomorrow" or "N days".
local function formatDueWithDaysLeft(job)
    local dateText = formatJobDueDate(job)
    local daysLeft = TCJobList.getDaysLeft(job, g_currentMission.environment.currentMonotonicDay)
    if daysLeft == nil then
        return dateText
    end
    local leftText
    if daysLeft == 0 then
        leftText = g_i18n:getText("tc_jobs_dueToday")
    elseif daysLeft == 1 then
        leftText = g_i18n:getText("tc_jobs_dueTomorrow")
    else
        leftText = string.format(g_i18n:getText("tc_jobs_dueInDays"), daysLeft)
    end
    return string.format(g_i18n:getText("tc_jobs_dueWithDaysLeft"), dateText, leftText)
end

-- The list's chip: a job still to come says when it's ready from (132),
-- anything else its status.
function MenuContractor:getJobListChip(job)
    -- 204: a post's state says more than when it's ready.
    if job:isPostedOut() then
        return self:getJobStatusChip(job)
    end
    local readyDay = job.state == TheContractorJob.STATE.ACCEPTED and job:getFutureReadyDay() or nil
    if readyDay ~= nil then
        return string.format(g_i18n:getText("tc_jobs_readyChip"), formatMonotonicDayShort(readyDay)), "neutral"
    end
    return self:getJobStatusChip(job)
end

-- The list's Due column: "Today", "Tomorrow", or just the date (the
-- details panel has the date with how long's left).
local function formatListDue(job)
    local daysLeft = TCJobList.getDaysLeft(job, g_currentMission.environment.currentMonotonicDay)
    if daysLeft == 0 then
        return g_i18n:getText("tc_jobs_listDueToday")
    elseif daysLeft == 1 then
        return g_i18n:getText("tc_jobs_listDueTomorrow")
    end
    return formatJobDueShort(job)
end

function MenuContractor:populateJobCell(index, cell)
    local job = self.listedJobs[index]
    if job == nil then
        return
    end

    cell:getAttribute("jobType"):setText(job:getListTitle())
    cell:getAttribute("field"):setText(job:getListFieldText())
    cell:getAttribute("due"):setText(formatListDue(job))

    local chipText, chipTone = self:getJobListChip(job)
    setChip(cell:getAttribute("statusChip"), cell:getAttribute("statusChipText"), chipText, chipTone)
end

-- 093: longer names would shrink to nothing in a chip.
local CHIP_NAME_MAX_CHARS = 22

local function shortenName(name)
    if utf8Strlen == nil or utf8Substr == nil or utf8Strlen(name) <= CHIP_NAME_MAX_CHARS then
        return name
    end
    return utf8Substr(name, 0, CHIP_NAME_MAX_CHARS - 1) .. "..."
end

-- A listed job's status chip text and tone (also 093's Job details).
-- Allocated vs not-yet-allocated (Q25) — selecting a row in the jobs list
-- just moves selectedJobId (see onListSelectionChanged);
-- the actual allocation flow (018) is reached via the Allocate bottom-bar
-- button that appears whenever the selected job is still `accepted` (see
-- getMenuButtonInfo/onClickOpenAllocation), not a button in this list.
-- Missed (024, scoped down — see TheContractorJobs:missJob) is its own
-- distinct "Failed" chip rather than folding into either bucket — it's
-- neither waiting on allocation nor successfully allocated, it's over
-- and done with. A hired worker's job then reads Allocated (info) ->
-- Travelling (info, Dispatch's transport wait) -> In progress (good)
-- with the same live percentage the Overview's current-jobs list shows.
-- On hold for supplies (032) beats every other working state: nothing
-- moves until the player restocks (or empties the wrong product out).
-- A player-driven job (never `in_progress`) shows its player's name
-- rather than "Allocated" (093).
function MenuContractor:getJobStatusChip(job)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    if job.state == TheContractorJob.STATE.MISSED then
        return g_i18n:getText("tc_calendar_jobMissed"), "bad"
    elseif job:isWaitingForSupplies() and (job.state == TheContractorJob.STATE.ALLOCATED or
            job.state == TheContractorJob.STATE.IN_PROGRESS) then
        return job:getSupplyStatusText(), "warn"
    elseif job.spill ~= nil and (job.state == TheContractorJob.STATE.ALLOCATED or
            job.state == TheContractorJob.STATE.IN_PROGRESS) then
        -- 106: urgent, and what's left to do.
        return TheContractorCropSpill.getStatusText(job), "bad"
    elseif job.yardDelivery ~= nil and (job.state == TheContractorJob.STATE.ALLOCATED or
            job.state == TheContractorJob.STATE.IN_PROGRESS) then
        -- 124: how much is in the farmer's drop area.
        return TheContractorYardBales.getStatusText(job), "good"
    elseif job.yardAnimals ~= nil and job.yardAnimals.sold and (job.state == TheContractorJob.STATE.ALLOCATED or
            job.state == TheContractorJob.STATE.IN_PROGRESS) then
        -- 254: sold, with the farmer's trailer still to go back.
        return g_i18n:getText("tc_yardAnimals_chipReturn"), "warn"
    elseif job.transport ~= nil and TheContractorTransport.isWaiting(job) then
        -- 271: no room at the shop for the farmer's machine (273: or all their
        -- materials) yet.
        return g_i18n:getText("tc_machineDelivery_chipWaiting"), "warn"
    elseif TheContractorTransport.isMaterials(job.transport) and (job.state == TheContractorJob.STATE.ALLOCATED or
            job.state == TheContractorJob.STATE.IN_PROGRESS) then
        -- 273: how many of the farmer's pallets are in their yard.
        local done, total = TheContractorMaterials.getCounts(job.transport)
        return string.format(g_i18n:getText("tc_materialDelivery_chip"), done, total), "good"
    elseif TheContractorTransport.isHalfDone(job) then
        -- 272: one of the farmer's two machines still to go.
        return g_i18n:getText("tc_machineExchange_chipHalf"), "info"
    elseif job.silage ~= nil and (job.state == TheContractorJob.STATE.ALLOCATED or
            job.state == TheContractorJob.STATE.IN_PROGRESS) then
        -- 230: what's next on the farmer's bunker.
        return TheContractorSilage.getStatusText(job), "good"
    elseif TheContractorRepairContracts.isFavourJob(job) and job.state == TheContractorJob.STATE.OFFERED then
        -- 116: asked, not to be priced.
        return g_i18n:getText("tc_favour_chipAsked"), "info"
    elseif job:isWorkshop() and job.state == TheContractorJob.STATE.OFFERED then
        -- 102: an offer's first to be inspected, then priced.
        local vehicle = TheContractorRepairContracts.getVehicle(job)
        if vehicle ~= nil and TCADSRepairContracts.isInspected(vehicle) then
            return g_i18n:getText("tc_repair_chipReadyToQuote"), "good"
        end
        return g_i18n:getText("tc_repair_chipNotInspected"), "warn"
    elseif job.state == TheContractorJob.STATE.ACCEPTED and job:isWorkshop() then
        -- 100: ADS's live view of the customer's machine.
        local vehicle = TheContractorRepairContracts.getVehicle(job)
        local status = vehicle ~= nil and TCADSRepairContracts.getStatus(vehicle) or nil
        if status ~= nil and status.state == TCADSRepairContracts.STATE.TAMPERED then
            return g_i18n:getText("tc_repair_chipTampered"), "bad"
        end
        -- How far it's got ("2 of 5 serviced"), so the Jobs tab and the
        -- Overview say what's left.
        local progressText = vehicle ~= nil and MenuContractor.getWorkshopProgressText(job, vehicle) or nil
        if progressText ~= nil then
            return progressText, "info"
        end
        -- 101: still out in its field.
        if TheContractorRepairContracts.isBreakdownJob(job) then
            return g_i18n:getText("tc_breakdown_chipBrokenDown"), "info"
        elseif TheContractorRepairContracts.isFavourJob(job) then
            return g_i18n:getText("tc_favour_chipAtFarm"), "info"
        end
        return g_i18n:getText("tc_repair_chipInWorkshop"), "info"
    elseif job.state == TheContractorJob.STATE.ACCEPTED and job:isPostedOut() then
        -- 204: offered to the other companies, or one's doing it.
        return MenuContractor.getPostingChip(job)
    elseif job.state == TheContractorJob.STATE.ACCEPTED and job.auctionId ~= nil then
        -- 141: nothing to allocate, just go along.
        return g_i18n:getText("tc_attendAuction_chip"), "info"
    elseif job.state == TheContractorJob.STATE.ACCEPTED and TheContractorBaleSales.isCollectJob(job) then
        -- 279: nothing to allocate either, just how much has been fetched.
        return TheContractorYardBales.getCollectText(job), "info"
    elseif job.state == TheContractorJob.STATE.ACCEPTED then
        return g_i18n:getText("tc_calendar_jobUnallocated"), "warn"
    elseif job.state == TheContractorJob.STATE.IN_PROGRESS then
        return string.format(g_i18n:getText("tc_calendar_jobInProgress"), math.floor(job.completionPercentage)),
            "good"
    elseif job.isTravelling then
        return g_i18n:getText("tc_calendar_jobTravelling"), "info"
    elseif job:needsPlayerDelivery() and job.requiredLiters > 0 and job.state == TheContractorJob.STATE.ALLOCATED then
        -- Player-driven haulage (035): cut and delivered, both - or for a
        -- straw delivery (067), just delivered.
        local delivered = math.floor(100 * job.deliveredLiters / job.requiredLiters)
        if jobDef ~= nil and jobDef.deliveryOnly then
            return string.format(g_i18n:getText("tc_calendar_jobDeliveringOnly"), delivered), "good"
        end
        local key = jobDef ~= nil and jobDef.deliversBales and "tc_calendar_jobBalingDelivering" or
            "tc_calendar_jobDelivering"
        return string.format(g_i18n:getText(key), math.floor(job.completionPercentage), delivered), "good"
    elseif job:isPlayerDriven() then
        return shortenName(job:getPlayerName()), "player"
    end
    return g_i18n:getText("tc_calendar_jobAllocated"), "info"
end

-- Job details (093) ------------------------------------------------------

-- A hired crew's names, "Tom Smith" or "Tom Smith and Ann Jones".
local function getCrewNames(job)
    local staff = g_currentMission.TheContractor.Staff
    local names = {}
    for _, workerId in ipairs(job:getWorkerIds()) do
        local worker = staff:getWorker(job.farmId, workerId)
        table.insert(names, worker ~= nil and worker.name or g_i18n:getText("tc_calendar_formerWorker"))
    end
    if #names == 2 then
        return string.format(g_i18n:getText("tc_unallocate_crewPair"), names[1], names[2])
    end
    return table.concat(names, ", ")
end

function MenuContractor:onClickJobDetails()
    local job = self:getSelectedJob()
    if job == nil or (job.state == TheContractorJob.STATE.ACCEPTED and not job:isWorkshop()) then
        return
    end
    -- 100: a workshop job still being worked on has its checklist in the
    -- Workshop tab.
    if job.state == TheContractorJob.STATE.ACCEPTED and job:isWorkshop() and TCADSRepairContracts.isActive() then
        self:showWorkshopJob(job.id)
        return
    end
    TCJobDetailsDialog.show(job.farmId, job.id, {
        getRows = function(detailJob)
            return self:getJobDetailRows(detailJob)
        end,
        getUnallocateText = function(detailJob)
            return self:getUnallocateText(detailJob)
        end,
        -- Already applied on the host; a remote client redraws when the
        -- server's answer lands (onDataUpdated).
        onUnallocated = function()
            self:refreshJobsState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Jobs)
            self:focusJobsList()
        end,
        -- 200: the same for Take over.
        getTakeOverText = function(detailJob)
            return self:getTakeOverText(detailJob)
        end,
        onTakenOver = function()
            self:refreshJobsState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Jobs)
            self:focusJobsList()
        end,
        -- 216: over the details dialog, which follows the job's new list
        -- when the server's snapshot lands.
        onObservers = function(detailJob)
            self:pickJobObservers(detailJob)
        end,
    })
end

-- Own-field jobs (203) ----------------------------------------------------

-- A crop's name ("Wheat"), from its fill type.
local function getCropTitle(fruitTypeIndex)
    local fillType = fruitTypeIndex ~= nil and g_fruitTypeManager:getFillTypeByFruitTypeIndex(fruitTypeIndex) or nil
    return fillType ~= nil and fillType.title or nil
end

-- "Field 12 (Wheat)", or "Field 12" for a bare one.
local function getOwnFieldOptionText(field)
    local fieldState = field:getFieldState()
    local cropTitle = fieldState ~= nil and fieldState.fruitTypeIndex ~= FruitType.UNKNOWN and
        getCropTitle(fieldState.fruitTypeIndex) or nil
    if cropTitle ~= nil then
        return string.format(g_i18n:getText("tc_ownJob_fieldOption"), field:getName(), cropTitle)
    end
    return string.format(g_i18n:getText("tc_ownJob_fieldOptionBare"), field:getName())
end

-- "Harvest (Wheat)", "Cultivate", and a harvest still growing's ready day.
local function getOwnJobTypeText(option)
    local label = TheContractorJobGeneration.getTypeLabel(option.jobType, option.fruitTypeIndex)
    local text = g_i18n:getText("tc_jobType_" .. label)
    local cropTitle = option.crops == nil and getCropTitle(option.fruitTypeIndex) or nil
    if cropTitle ~= nil then
        text = string.format("%s (%s)", text, cropTitle)
    end
    if option.days ~= nil and option.days.readyDay ~= nil then
        text = string.format(g_i18n:getText("tc_ownJob_typeReady"), text, formatMonotonicDay(option.days.readyDay))
    end
    return text
end

-- New job: field, then job, then (sow) crop, then the earliest start, then
-- the deadline, then (a harvest) its silo, each an OptionDialog (Back at
-- any step drops it), then the request.
function MenuContractor:onClickNewOwnJob()
    local farmId = g_currentMission:getFarmId()
    local fields, optionsByField, texts = {}, {}, {}
    for _, field in ipairs(TCOwnFieldJobs.getFields(farmId)) do
        local options = TCOwnFieldJobs.getOptions(farmId, field)
        if #options > 0 then
            table.insert(fields, field)
            optionsByField[field] = options
            table.insert(texts, getOwnFieldOptionText(field))
        end
    end
    if #fields == 0 then
        InfoDialog.show(g_i18n:getText("tc_ownJob_noFields"))
        return
    end
    OptionDialog.show(function(index)
        local field = fields[index]
        if field ~= nil then
            self:pickOwnJobType(field, optionsByField[field])
        end
    end, g_i18n:getText("tc_ownJob_pickField"), g_i18n:getText("tc_ownJob_title"), texts)
end

function MenuContractor:pickOwnJobType(field, options)
    local texts = {}
    for _, option in ipairs(options) do
        table.insert(texts, getOwnJobTypeText(option))
    end
    OptionDialog.show(function(index)
        local option = options[index]
        if option == nil then
            return
        end
        if option.crops ~= nil then
            self:pickOwnJobCrop(field, option)
        else
            self:pickOwnJobStart(field, option.jobType, nil, option.days)
        end
    end, string.format(g_i18n:getText("tc_ownJob_pickType"), field:getName()), g_i18n:getText("tc_ownJob_title"),
        texts)
end

function MenuContractor:pickOwnJobCrop(field, option)
    local texts = {}
    for _, crop in ipairs(option.crops) do
        local text = getCropTitle(crop.fruitTypeIndex) or tostring(crop.fruitTypeIndex)
        if crop.days.readyDay ~= nil then
            text = string.format(g_i18n:getText("tc_ownJob_typeReady"), text, formatMonotonicDay(crop.days.readyDay))
        end
        table.insert(texts, text)
    end
    OptionDialog.show(function(index)
        local crop = option.crops[index]
        if crop ~= nil then
            self:pickOwnJobStart(field, option.jobType, crop.fruitTypeIndex, crop.days)
        end
    end, g_i18n:getText("tc_ownJob_pickCrop"), g_i18n:getText("tc_ownJob_title"), texts)
end

-- A day from firstDay to lastDay (getLabel's text for each), as one list,
-- or, when that spans months with more than one day in them, its month
-- first and then the day, so a year ahead is never a list of hundreds.
function MenuContractor:pickOwnJobDay(prompt, firstDay, lastDay, defaultDay, getLabel, onPicked)
    local title = g_i18n:getText("tc_ownJob_title")
    local months, byPeriodIndex, manyDays = {}, {}, false
    for day = firstDay, lastDay do
        local periodIndex = TCCalendar.getDayInfo(day)
        local month = byPeriodIndex[periodIndex]
        if month == nil then
            month = { periodIndex = periodIndex, days = {} }
            byPeriodIndex[periodIndex] = month
            table.insert(months, month)
        end
        table.insert(month.days, day)
        manyDays = manyDays or #month.days > 1
    end
    local function pickFrom(days)
        local texts, defaultIndex = {}, 1
        for i, day in ipairs(days) do
            texts[i] = getLabel(day)
            if day == defaultDay then
                defaultIndex = i
            end
        end
        OptionDialog.show(function(index)
            local day = days[index]
            if day ~= nil then
                onPicked(day)
            end
        end, prompt, title, texts, defaultIndex)
    end
    if #months < 2 or not manyDays then
        local days = {}
        for day = firstDay, lastDay do
            table.insert(days, day)
        end
        pickFrom(days)
        return
    end
    local texts, defaultIndex = {}, 1
    for i, month in ipairs(months) do
        local period = (month.periodIndex - 1) % Environment.PERIODS_IN_YEAR + 1
        texts[i] = g_i18n:getText("ui_month" .. TCCalendar.getMonth(period))
        if defaultDay >= month.days[1] and defaultDay <= month.days[#month.days] then
            defaultIndex = i
        end
    end
    OptionDialog.show(function(index)
        local month = months[index]
        if month ~= nil then
            pickFrom(month.days)
        end
    end, prompt, title, texts, defaultIndex)
end

-- The earliest the job may be allocated, from the first day it's doable;
-- skipped when that's its only day.
function MenuContractor:pickOwnJobStart(field, jobType, fruitTypeIndex, days)
    if days.firstDay == days.lastDay then
        self:pickOwnJobDeadline(field, jobType, fruitTypeIndex, days, days.firstDay)
        return
    end
    local prompt = g_i18n:getText("tc_ownJob_pickStart")
    if days.readyDay ~= nil then
        prompt = prompt .. " " .. string.format(g_i18n:getText("tc_ownJob_earliestNote"),
            formatMonotonicDay(days.firstDay))
    end
    self:pickOwnJobDay(prompt, days.firstDay, days.lastDay, days.firstDay, formatMonotonicDay, function(startDay)
        self:pickOwnJobDeadline(field, jobType, fruitTypeIndex, days, startDay)
    end)
end

function MenuContractor:pickOwnJobDeadline(field, jobType, fruitTypeIndex, days, startDay)
    local farmId = g_currentMission:getFarmId()
    local readyDay = startDay > g_currentMission.environment.currentMonotonicDay and startDay or nil
    -- 204: with anyone to post to, a deadline too soon to post is marked.
    local canPost = TCOwnJobPosting.hasOtherCompanies(farmId)
    local function getLabel(day)
        local text = formatMonotonicDay(day)
        if canPost and TCOwnJobPosting.getNewPostProblem(farmId, day, readyDay) ~= nil then
            text = string.format(g_i18n:getText("tc_postJob_deadlineTooSoon"), text)
        end
        return text
    end
    local prompt = g_i18n:getText("tc_ownJob_pickDeadline")
    if readyDay ~= nil then
        prompt = prompt .. " " .. string.format(g_i18n:getText("tc_ownJob_readyNote"), formatMonotonicDay(readyDay))
    end
    if canPost then
        prompt = prompt .. " " .. string.format(g_i18n:getText("tc_postJob_deadlineNote"),
            string.format("%02d:00", TCOwnJobPosting.LAPSE_HOUR))
    end
    self:pickOwnJobDay(prompt, startDay, days.lastDay, TCOwnFieldJobs.getDefaultDeadline(startDay, days.lastDay),
        getLabel, function(day)
            self:pickOwnJobSilo(field, jobType, function(siloObjectId)
                self:pickOwnJobWho(field, jobType, fruitTypeIndex, startDay, readyDay, day, siloObjectId)
            end)
        end)
end

-- A harvest's silo (TCCropSilo), the farm's own first, each with its room
-- for the crop: onPicked(the placeable's object id). Skipped (nil) for
-- work with no crop to cart or a farm with no silo for it, and with one
-- silo that's the one.
function MenuContractor:pickOwnJobSilo(field, jobType, onPicked)
    local farmId = g_currentMission:getFarmId()
    local option = TCCropSilo.isCropJobType(jobType) and TCOwnFieldJobs.getOption(farmId, field, jobType) or nil
    local fruitTypeIndex = option ~= nil and option.fruitTypeIndex or nil
    local fillTypeIndex = TCCropSilo.getCropFillType(fruitTypeIndex)
    if fillTypeIndex == nil then
        onPicked(nil)
        return
    end
    local silos = TCCropSilo.getSilos(farmId, fillTypeIndex)
    if #silos < 2 then
        onPicked(silos[1] ~= nil and NetworkUtil.getObjectId(silos[1].placeable) or nil)
        return
    end
    local texts, defaultIndex = {}, nil
    for i, silo in ipairs(silos) do
        local room = TCCropSilo.getRoom(silo, fillTypeIndex)
        texts[i] = string.format(g_i18n:getText(silo.isOwn and "tc_cropSilo_option" or "tc_cropSilo_optionShared"),
            TCCropSilo.getName(silo.placeable), g_i18n:formatVolume(room, 0))
        if defaultIndex == nil and room > 0 then
            defaultIndex = i
        end
    end
    OptionDialog.show(function(index)
        local silo = silos[index]
        if silo ~= nil then
            onPicked(NetworkUtil.getObjectId(silo.placeable))
        end
    end, string.format(g_i18n:getText("tc_cropSilo_pickPrompt"), getCropTitle(fruitTypeIndex) or "?"),
        g_i18n:getText("tc_ownJob_title"), texts, defaultIndex or 1)
end

-- 204: done by the farm, or posted to the other companies if there are
-- any; then the request.
function MenuContractor:pickOwnJobWho(field, jobType, fruitTypeIndex, startDay, readyDay, day, siloObjectId)
    local farmId = g_currentMission:getFarmId()
    local function make(pricePercent)
        self.pendingOwnJob = TCOwnFieldJobs.request({
            kind = TCOwnFieldJobs.KIND.CREATE,
            farmId = farmId,
            fieldId = field:getId(),
            jobType = jobType,
            fruitTypeName = fruitTypeIndex ~= nil and
                g_fruitTypeManager:getFruitTypeNameByIndex(fruitTypeIndex) or nil,
            startDay = startDay,
            deadlineDay = day,
            pricePercent = pricePercent,
            siloObjectId = siloObjectId,
        })
        self:checkPendingOwnJob()
    end
    -- 204: or posted to the other companies, if there are any.
    if TCOwnJobPosting.getNewPostProblem(farmId, day, readyDay) ~= nil then
        make(nil)
        return
    end
    OptionDialog.show(function(whoIndex)
        if whoIndex == 1 then
            make(nil)
        elseif whoIndex == 2 then
            self:pickPostPrice(field, jobType, fruitTypeIndex, make)
        end
    end, g_i18n:getText("tc_postJob_whoPrompt"), g_i18n:getText("tc_ownJob_title"),
        { g_i18n:getText("tc_postJob_doItOurselves"), g_i18n:getText("tc_postJob_postIt") })
end

-- 204: the price a post asks, as a share of the suggestion (the suggested
-- one highlighted), then a confirm; onPicked(percent) once it's agreed.
function MenuContractor:pickPostPrice(field, jobType, fruitTypeIndex, onPicked)
    local farmId = g_currentMission:getFarmId()
    local suggestion = TCOwnJobPosting.getSuggestedPriceFor(field, jobType)
    local percents = TCOwnJobPosting.getPercents()
    local texts, defaultIndex = {}, 1
    for i, percent in ipairs(percents) do
        local price = TCEconomyScale.scale(TCOwnJobPosting.getPriceForPercent(suggestion, percent))
        local isSuggested = percent == TCOwnJobPosting.SUGGESTED_PERCENT
        texts[i] = string.format(g_i18n:getText(isSuggested and "tc_postJob_priceOptionSuggested" or
            "tc_postJob_priceOption"), g_i18n:formatMoney(price, 0, true, true), percent)
        if isSuggested then
            defaultIndex = i
        end
    end
    local jobText = getOwnJobTypeText({ jobType = jobType, fruitTypeIndex = fruitTypeIndex })
    OptionDialog.show(function(index)
        local percent = percents[index]
        if percent == nil then
            return
        end
        local price = TCEconomyScale.scale(TCOwnJobPosting.getPriceForPercent(suggestion, percent))
        YesNoDialog.show(function(_, yes)
            if yes then
                onPicked(percent)
            end
        end, self, string.format(g_i18n:getText("tc_postJob_confirm"), jobText, field:getName(),
            g_i18n:formatMoney(price, 0, true, true), #TCOwnJobPosting.getOtherCompanies(farmId)))
    end, string.format(g_i18n:getText("tc_postJob_pricePrompt"), jobText, field:getName()),
        g_i18n:getText("tc_postJob_title"), texts, defaultIndex)
end

-- 204, 247: the highlighted job's button: its one action, or a list of them.
function MenuContractor:onClickOwnJob()
    local job = self:getSelectedJob()
    local actions = self:getJobActions(job)
    if #actions == 1 then
        self:runOwnJobAction(job, actions[1])
    elseif #actions > 1 then
        local texts = {}
        for _, action in ipairs(actions) do
            table.insert(texts, MenuContractor.getJobActionText(job, action))
        end
        OptionDialog.show(function(index)
            local action = actions[index]
            if action ~= nil then
                self:runOwnJobAction(job, action)
            end
        end, string.format(g_i18n:getText("tc_ownJob_managePrompt"), job:getDisplayTitle(), job:getLocationText()),
            g_i18n:getText("tc_ownJob_title"), texts)
    end
end

-- 247: tags the job's place, or untags it. More than one place is a list,
-- with untagging at its end while one of them's the tag.
function MenuContractor:onClickTagPlace(job)
    local places = TCJobTag.getPlaces(job)
    if #places == 1 then
        if TCJobTag.isTagged(job, places[1].key) then
            TCJobTag.clear()
        else
            TCJobTag.tag(job, places[1].key)
        end
        self:setMenuButtonInfoDirty()
    elseif #places > 1 then
        local texts = {}
        for _, place in ipairs(places) do
            table.insert(texts, place.text)
        end
        local canUntag = TCJobTag.isTagged(job)
        if canUntag then
            table.insert(texts, g_i18n:getText("action_untag"))
        end
        OptionDialog.show(function(index)
            if places[index] ~= nil then
                TCJobTag.tag(job, places[index].key)
            elseif canUntag and index == #places + 1 then
                TCJobTag.clear()
            end
        end, job:getDisplayTitle(), g_i18n:getText("action_tag"), texts)
    end
end

function MenuContractor:runOwnJobAction(job, action)
    if action == "tag" then
        self:onClickTagPlace(job)
    elseif action == "remove" then
        self:onClickRemoveOwnJob(job)
    elseif action == "post" then
        local jobId = job.id
        self:pickPostPrice(g_fieldManager:getFieldById(job.fieldId), job.jobType, job:getFruitTypeIndex(),
            function(percent)
                self.pendingOwnJob = TCOwnFieldJobs.request({
                    kind = TCOwnFieldJobs.KIND.POST,
                    farmId = g_currentMission:getFarmId(),
                    jobId = jobId,
                    pricePercent = percent,
                })
                self:checkPendingOwnJob()
            end)
    elseif action == "withdraw" then
        local jobId = job.id
        YesNoDialog.show(function(_, yes)
            if yes then
                self.pendingOwnJob = TCOwnFieldJobs.request({
                    kind = TCOwnFieldJobs.KIND.WITHDRAW,
                    farmId = g_currentMission:getFarmId(),
                    jobId = jobId,
                })
                self:checkPendingOwnJob()
            end
        end, self, string.format(g_i18n:getText("tc_postJob_withdrawConfirm"), job:getDisplayTitle(),
            job:getLocationText()))
    elseif action == "callOff" then
        local contractorJob = TCOwnJobPosting.getContractorJob(job)
        local work, fee = TCOwnJobPosting.getCallOffCost(job)
        self:confirmOwnJobRequest(job, TCOwnFieldJobs.KIND.CALL_OFF,
            string.format(g_i18n:getText("tc_postJob_callOffConfirm"), job:getDisplayTitle(), job:getLocationText(),
                TCOwnJobPosting.getFarmName(job.posting.contractorFarmId),
                math.floor(contractorJob ~= nil and contractorJob.completionPercentage or 0),
                g_i18n:formatMoney(work, 0, true, true), g_i18n:formatMoney(fee, 0, true, true)))
    elseif action == "handBack" then
        self:confirmOwnJobRequest(job, TCOwnFieldJobs.KIND.HAND_BACK,
            string.format(g_i18n:getText("tc_postJob_handBackConfirm"), job:getDisplayTitle(), job:getLocationText(),
                job:getCustomerName() or "?",
                g_i18n:formatMoney(TCOwnJobPosting.getHandBackFee(job), 0, true, true)))
    end
end

-- 212: asks to confirm, then sends the request for the job.
function MenuContractor:confirmOwnJobRequest(job, kind, text)
    local jobId = job.id
    YesNoDialog.show(function(_, yes)
        if yes then
            self.pendingOwnJob = TCOwnFieldJobs.request({
                kind = kind,
                farmId = g_currentMission:getFarmId(),
                jobId = jobId,
            })
            self:checkPendingOwnJob()
        end
    end, self, text)
end

-- 204: a posted job's chip: on offer, or taken on (and how far it's got).
function MenuContractor.getPostingChip(job)
    if job.posting.state == TCOwnJobPosting.STATE.OPEN then
        return g_i18n:getText("tc_postJob_chipPosted"), "info"
    end
    local contractorJob = TCOwnJobPosting.getContractorJob(job)
    if contractorJob ~= nil and contractorJob.completionPercentage > 0 then
        return string.format(g_i18n:getText("tc_postJob_chipTakenProgress"),
            math.floor(contractorJob.completionPercentage)), "good"
    end
    return g_i18n:getText("tc_postJob_chipTaken"), "info"
end

-- 204: the Contractor row: who's doing it, or how many have said no.
function MenuContractor.getPostingContractorText(job)
    local posting = job.posting
    if posting.state == TCOwnJobPosting.STATE.TAKEN and posting.contractorFarmId ~= nil then
        return TCOwnJobPosting.getFarmName(posting.contractorFarmId)
    end
    return string.format(g_i18n:getText("tc_postJob_answersValue"),
        #posting.askedFarmIds - #TCOwnJobPosting.getUnanswered(posting), #posting.askedFarmIds)
end

-- 204: a live job's note about its post (open, taken, back with the
-- farm), or a contractor's job's about who it's for; nil for any other.
function MenuContractor.getPostingNote(job)
    if job:isPostedJob() and not job:isTerminal() then
        return string.format(g_i18n:getText("tc_postJob_noteContractor"), job:getCustomerName() or "?")
    end
    local posting = job.posting
    if posting == nil or job:isTerminal() then
        return nil
    end
    if posting.state == TCOwnJobPosting.STATE.OPEN then
        return string.format(g_i18n:getText("tc_postJob_noteOpen"),
            formatMonotonicDay(TCOwnJobPosting.getLapseDay(job, posting.postedDay)),
            string.format("%02d:00", TCOwnJobPosting.LAPSE_HOUR))
    elseif posting.state == TCOwnJobPosting.STATE.TAKEN then
        -- 212: while it can still be called off.
        if TCOwnJobPosting.getCallOffProblem(job.farmId, job) == nil then
            return string.format(g_i18n:getText("tc_postJob_noteTakenCallOff"), TCOwnJobPosting.MAX_CALL_OFF_PERCENT,
                TCOwnJobPosting.POSTER_FEE_PERCENT)
        end
        return g_i18n:getText("tc_postJob_noteTaken")
    end
    return g_i18n:getText("tc_postJob_noteReturned")
end

-- 204: a finished posted job's report: who did it and what it cost (the
-- contractor's invoice, due or paid), or that they didn't. nil for any
-- other job.
function MenuContractor.getPostedJobReport(job)
    local posting = job.posting
    if posting == nil or posting.contractorFarmId == nil or not job:isTerminal() then
        return nil
    end
    local contractorName = TCOwnJobPosting.getFarmName(posting.contractorFarmId)
    if job.state ~= TheContractorJob.STATE.COMPLETED then
        return string.format(g_i18n:getText("tc_postJob_missedReport"), contractorName)
    end
    local invoice = TCOwnJobPosting.getInvoice(job)
    if invoice == nil then
        return string.format(g_i18n:getText("tc_postJob_completedReportNoInvoice"), contractorName)
    end
    local money = g_i18n:formatMoney(invoice.amount, 0, true, true)
    if invoice.settledDay ~= nil then
        return string.format(g_i18n:getText("tc_postJob_completedReportPaid"), contractorName, money,
            formatMonotonicDay(invoice.settledDay))
    end
    return string.format(g_i18n:getText("tc_postJob_completedReportDue"), contractorName, money,
        formatMonotonicDay(invoice.dueDay))
end

-- Cancel an own-field job (the highlighted one by default), after a
-- confirm.
function MenuContractor:onClickRemoveOwnJob(job)
    job = job or self:getSelectedJob()
    if TCOwnFieldJobs.getRemoveProblem(job) ~= nil then
        return
    end
    local jobId = job.id
    YesNoDialog.show(function(_, yes)
        if yes then
            self.pendingOwnJob = TCOwnFieldJobs.request({
                kind = TCOwnFieldJobs.KIND.REMOVE,
                farmId = g_currentMission:getFarmId(),
                jobId = jobId,
            })
            self:checkPendingOwnJob()
        end
    end, self, string.format(g_i18n:getText("tc_ownJob_removeConfirm"), job:getDisplayTitle(), job:getLocationText()))
end

-- The answer to this player's own-field request, once it's in: a new job
-- highlighted, or why not.
function MenuContractor:checkPendingOwnJob()
    if self.pendingOwnJob == nil then
        return
    end
    local answer = TCOwnFieldJobs.takeAnswer(self.pendingOwnJob)
    if answer == nil then
        return
    end
    self.pendingOwnJob = nil
    if answer.problem ~= nil then
        InfoDialog.show(g_i18n:getText(answer.problem))
        return
    end
    local jobs = g_currentMission.TheContractor.Jobs
    local job = answer.jobId ~= nil and jobs:getJob(g_currentMission:getFarmId(), answer.jobId) or nil
    if job ~= nil and not job:isTerminal() then
        self.jobsView = "all"
        self.selectedJobId = job.id
    end
    if self:getSubCategory() == MenuContractor.SUB_CATEGORY.JOBS and self:hasCompany() then
        self:refreshJobsState(g_currentMission:getFarmId(), jobs)
    end
end

-- 200: the Take over confirm: the crew goes home, the machines stay where
-- they are for the player to drive on. A haulage job adds that its tractor
-- and trailer come out to the field, and that the crop left is theirs to
-- deliver. A deadline today adds a warning.
function MenuContractor:getTakeOverText(job)
    local text = string.format(g_i18n:getText("tc_takeOver_confirm"), getCrewNames(job),
        math.floor(job.completionPercentage))
    if #job.haulageEquipmentIds > 0 then
        text = text .. " " .. string.format(g_i18n:getText("tc_takeOver_confirmHaulage"),
            job.deliveryStationName or g_i18n:getText("tc_takeOver_theSellingPoint"))
    end
    local daysLeft = job.deadlineDay ~= nil and job.deadlineDay - g_currentMission.environment.currentMonotonicDay or nil
    if daysLeft ~= nil and daysLeft <= 0 then
        text = text .. " " .. g_i18n:getText("tc_takeOver_dueToday")
    end
    return text
end

-- 094: the Unallocate confirm, saying what taking this crew off will cost,
-- worked out from synced state so it reads the same on a client: nothing
-- for a player; for a hired crew, nothing if they're still in the yard, a
-- trip back for the kit if they're on their way, a cooldown if they've
-- made a start (the same rule as a missed job's release). A new crew
-- always has to travel out. A deadline today or tomorrow adds a warning.
function MenuContractor:getUnallocateText(job)
    local text
    if job:isPlayerDriven() then
        text = string.format(g_i18n:getText("tc_unallocate_confirmPlayer"), job:getPlayerName())
    else
        local crew = getCrewNames(job)
        if job.completionPercentage > 0 then
            local minutes = TheContractorCooldown.getBufferDurationMs(job) / 60000
            text = string.format(g_i18n:getText("tc_unallocate_confirmWorking"), crew,
                math.floor(job.completionPercentage), TheContractorJob.formatMinutes(minutes))
        elseif job.isTravelling or job.state == TheContractorJob.STATE.IN_PROGRESS then
            text = string.format(g_i18n:getText("tc_unallocate_confirmOut"), crew)
        else
            text = string.format(g_i18n:getText("tc_unallocate_confirmYard"), crew)
        end
    end

    local daysLeft = job.deadlineDay ~= nil and job.deadlineDay - g_currentMission.environment.currentMonotonicDay or nil
    if daysLeft ~= nil and daysLeft <= 0 then
        text = text .. " " .. g_i18n:getText("tc_unallocate_dueToday")
    elseif daysLeft == 1 then
        text = text .. " " .. g_i18n:getText("tc_unallocate_dueTomorrow")
    end
    return text
end

local function getVehicleRows(vehicleIds)
    local rows = {}
    for _, vehicleId in ipairs(vehicleIds) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        if vehicle ~= nil then
            local category = TCEquipmentClass.getCategory(vehicle)
            table.insert(rows, {
                label = category ~= nil and TCParkingSlotFilter.getCategoryTitle(category) or "",
                value = vehicle:getFullName(),
            })
        end
    end
    return rows
end

-- The Job details dialog's rows for a job, worked out afresh on each of
-- its refreshes: { section } titles and { label, value, chip?, tone? }
-- pairs (isHeading for a bold label heading the rows under it). Everything
-- here is synced job state, so a client sees the same.
function MenuContractor:getJobDetailRows(job)
    local rows = {}
    local function add(label, value, chip, tone, isHeading)
        table.insert(rows, { label = label, value = value or "", chip = chip, tone = tone, isHeading = isHeading })
    end

    table.insert(rows, { section = g_i18n:getText("tc_jobDetails_sectionJob") })
    add(g_i18n:getText("tc_jobDetails_job"), job:getDisplayTitle())
    local placeKey = job:isWorkshop() and "tc_jobDetails_machine" or "tc_jobDetails_field"
    -- 124, 126: a farmer's yard.
    if job:isYardJob() then
        placeKey = "tc_jobDetails_place"
    end
    add(g_i18n:getText(placeKey), job:getLocationText())
    -- 112: none for an ADS repair contract (110). 203: the farm itself for
    -- its own field.
    local customer = job:getCustomer()
    if job:isOwnField() then
        add(g_i18n:getText("tc_jobDetails_customer"), MenuContractor.getOwnFieldText(job.farmId))
    elseif customer ~= nil then
        add(g_i18n:getText("tc_jobDetails_customer"), MenuContractor.getCustomerText(customer))
        -- 113: its own row, since a chip sits where the value would.
        local chipText, chipTone = MenuContractor.getRelationshipChip(customer)
        add(g_i18n:getText("tc_people_detailRelationship"), "", chipText, chipTone)
    end
    -- A harvest on a player farm's field: the silo picked for its crop.
    local cropSilo = TCCropSilo.getJobSilo(job)
    if cropSilo ~= nil then
        add(g_i18n:getText("tc_jobDetails_silo"), TCCropSilo.getName(cropSilo))
    end
    local sourceText = MenuContractor.getOfferSourceText(job)
    if sourceText ~= nil then
        add(g_i18n:getText("tc_detail_offerSource"), sourceText)
    end
    -- 132: a future harvest's ready day.
    local readyDay = job:getFutureReadyDay()
    if readyDay ~= nil then
        add(g_i18n:getText("tc_jobDetails_readyFrom"), formatMonotonicDay(readyDay))
    end
    add(g_i18n:getText("tc_jobDetails_due"), formatJobDueDate(job))
    -- 221: the skill it expects.
    local skillText, haulSkillText = MenuContractor.getExpectedSkillTexts(job)
    if skillText ~= nil then
        add(g_i18n:getText("tc_detail_skill"), haulSkillText ~= nil and (skillText .. ", " .. haulSkillText) or skillText)
    end
    if MenuContractor.isPriceToAgree(job) then
        -- 102: no price until the machine's inspected.
        add(g_i18n:getText("tc_jobDetails_price"), "", g_i18n:getText("tc_repair_priceToAgree"), "warn")
    else
        add(g_i18n:getText(TheContractorQuotes.isQuotable(job) and "tc_quote_goingRateLabel" or "tc_jobDetails_price"),
            MenuContractor.getJobPriceText(job))
    end
    local chipText, chipTone = self:getJobStatusChip(job)
    add(g_i18n:getText("tc_jobDetails_status"), "", chipText, chipTone)
    -- 100: the customer's machine, not crew and kit. Never its faults by
    -- name (they're found by inspecting it, 099).
    if job:isWorkshop() then
        self:addWorkshopDetailRows(job, add, function(key)
            table.insert(rows, { section = g_i18n:getText(key) })
        end)
        return rows
    end
    add(g_i18n:getText("tc_jobDetails_progress"), string.format("%d%%", math.floor(job.completionPercentage)))
    if job.yardHaul ~= nil then
        -- 126: the farmer's load, where it's sold and how much is in.
        add(g_i18n:getText("tc_jobDetails_delivery"), TheContractorYardHaul.getDeliveryText(job))
    elseif job.yardPallets ~= nil then
        -- 237: the farmer's pallets, where they're sold and how much is in.
        add(g_i18n:getText("tc_jobDetails_delivery"), TheContractorYardPallets.getDeliveryText(job))
    elseif job.yardAnimals ~= nil then
        -- 254: the farmer's animals and the dealer, or their trailer to go back.
        add(g_i18n:getText("tc_jobDetails_delivery"), TheContractorYardAnimals.getDeliveryText(job))
    elseif job.transport ~= nil then
        -- 271: the farmer's machines, or that one's still to come out.
        for _, row in ipairs(TheContractorTransport.getRows(job)) do
            add(g_i18n:getText(row.labelKey), row.value)
        end
    elseif job.includesHaulage and job.deliveryStationName ~= nil then
        local value = job.deliveryStationName
        if job:needsPlayerDelivery() and job.requiredLiters > 0 then
            value = string.format(g_i18n:getText("tc_jobDetails_deliveryProgress"), job.deliveryStationName,
                math.floor(100 * job.deliveredLiters / job.requiredLiters))
        end
        add(g_i18n:getText("tc_jobDetails_delivery"), value)
    end
    -- 124: what the farmer's asked for, and how much is in. 234: and
    -- whether the farmer's telehandler is there (none at a field's edge).
    if job.yardDelivery ~= nil then
        add(g_i18n:getText("tc_jobDetails_delivery"), TheContractorYardBales.getDeliveryText(job))
        add(g_i18n:getText("tc_yardBales_kitLabel"), MenuContractor.getFarmerKitText(
            TheContractorYardBales.hasKit(job.yardDelivery), job:getCustomerName()))
    end
    -- 230: the job's own section: the farmer's bunker and what has to go in
    -- it, then (while it's worked) each stage: mown, in the bunker,
    -- compacted, blanketed.
    if job.silage ~= nil then
        table.insert(rows, { section = job:getTypeText() })
        add(g_i18n:getText("tc_silage_bunkerLabel"), TheContractorSilage.getBunkerText(job))
        add(g_i18n:getText("tc_silage_expectedLabel"), TheContractorSilage.getExpectedText(job))
        if TheContractorSilage.isOpen(job) then
            local mown = TheContractorSilage.getMownShare(job)
            add(g_i18n:getText(TheContractorSilage.getTextKey(job, "mownLabel")),
                mown ~= nil and string.format("%d%%", math.floor(mown * 100)) or "-")
            local readings = TheContractorSilage.getReadings(job)
            if readings ~= nil then
                add(g_i18n:getText("tc_silage_fillLabel"), TheContractorSilage.getFillText(job))
                add(g_i18n:getText("tc_silage_compactionLabel"), TheContractorSilage.getCompactionText(job))
                add(g_i18n:getText("tc_silage_blanketedLabel"), "", g_i18n:getText(readings.blanketed and
                    "tc_silage_blanketedYes" or "tc_silage_notBlanketed"), readings.blanketed and "good" or "info")
            end
        end
    end
    -- 127: the farmer's machine, and the diesel it needs.
    if job.refuel ~= nil then
        add(g_i18n:getText("tc_jobDetails_machine"), TheContractorEmergencyRefuel.getDetailText(job))
    end
    -- 152: the auction lot, and when its bidding closes.
    if job.lotInspection ~= nil then
        add(g_i18n:getText("tc_jobDetails_machine"), TCLotInspections.getDetailText(job))
    end
    -- 222: the road the verges run along, and the sections still to cut.
    if job.verge ~= nil then
        add(g_i18n:getText("tc_jobDetails_vergeRoad"), g_i18n:formatDistance(job.verge.metres or 0, 0))
        local left, total = TheContractorRoadsideVerges.getSectionsLeft(job.verge)
        add(g_i18n:getText("tc_jobDetails_vergeSections"),
            string.format(g_i18n:getText("tc_verge_sectionsValue"), left, total))
    end

    table.insert(rows, { section = g_i18n:getText("tc_jobDetails_sectionCrew") })
    local staff = g_currentMission.TheContractor.Staff
    local function workerName(workerId)
        local worker = staff:getWorker(job.farmId, workerId)
        return worker ~= nil and TheContractorStaff.getListName(worker) or g_i18n:getText("tc_calendar_formerWorker")
    end
    if job:isPlayerDriven() then
        add(g_i18n:getText("tc_jobDetails_player"), job:getPlayerName())
    elseif job.haulerWorkerId ~= nil then
        add(g_i18n:getText("tc_jobDetails_operator"), workerName(job.assignedWorkerId))
        add(g_i18n:getText("tc_jobDetails_hauler"), workerName(job.haulerWorkerId))
    else
        add(g_i18n:getText("tc_jobDetails_worker"), workerName(job.assignedWorkerId))
    end
    -- 216, 256.
    local observerNames = {}
    for _, observerId in ipairs(job:getObserverIds()) do
        table.insert(observerNames, workerName(observerId))
    end
    if #observerNames > 0 then
        add(g_i18n:getText("tc_jobDetails_observers"), table.concat(observerNames, ", "))
    end
    -- 221: what watching will teach them, until it's done.
    local operator = job.assignedWorkerId ~= nil and staff:getWorker(job.farmId, job.assignedWorkerId) or nil
    if (operator ~= nil or job:isPlayerDriven()) and not job:isTerminal() then
        for _, observerId in ipairs(job:getObserverIds()) do
            local observer = staff:getWorker(job.farmId, observerId)
            if observer ~= nil then
                add(g_i18n:getText("tc_jobDetails_observerLearns"),
                    MenuContractor.getObserverGainText(observer, operator, job, job.assignedEquipmentIds) or
                    g_i18n:getText("tc_jobDetails_observerLearnsNothing"))
            end
        end
    end

    local equipmentRows = getVehicleRows(job.assignedEquipmentIds)
    if #equipmentRows > 0 then
        table.insert(rows, { section = g_i18n:getText("tc_jobDetails_sectionEquipment") })
        for _, row in ipairs(equipmentRows) do
            table.insert(rows, row)
        end
    end
    local haulageRows = getVehicleRows(job.haulageEquipmentIds)
    if #haulageRows > 0 then
        table.insert(rows, { section = g_i18n:getText("tc_jobDetails_sectionHaulage") })
        for _, row in ipairs(haulageRows) do
            table.insert(rows, row)
        end
    end

    return rows
end

-- 100: a workshop job's rows in the Workshop tab: the work, what ADS finds
-- worse than it arrived, then the checklist under its own section. 102:
-- then every way to fix each fault found so far against the farm's kit,
-- and once it's all known, the farm's own cheapest plan. What counts as
-- done is the tab's paragraph above the rows (getWorkshopDoneWhenText): too
-- long for a row.
function MenuContractor:addWorkshopDetailRows(job, add, addSection)
    local workshop = job.workshop
    local isBreakdown = TheContractorRepairContracts.isBreakdownJob(job)
    -- 116: a favour's the part, fitted by hand, and nothing to price.
    local isFavour = TheContractorRepairContracts.isFavourJob(job)
    add(g_i18n:getText("tc_repair_detailWork"), "",
        g_i18n:getText("tc_repair_kindChip_" .. TheContractorRepairContracts.getWorkKey(job)), "info")
    if isFavour then
        -- 116: the part as a chip, and the size the machine takes.
        add(g_i18n:getText("tc_favour_detailPart"), TheContractorFarmerFavours.getPartSizeText(job) or "",
            TheContractorFarmerFavours.getPartTitle(job), "info")
    end
    if isBreakdown then
        -- 101: the kit to fix it on the spot, not workshop tools.
        local hasKit = TheContractorRepairContracts.hasBreakdownKit(job.farmId, workshop.serviceLevel)
        add(g_i18n:getText("tc_repair_detailTools"), g_i18n:getText("tc_breakdown_kit_" ..
            TheContractorRepairContracts.getBreakdownKitKey(workshop.serviceLevel)),
            g_i18n:getText(hasKit and "tc_repair_chipAvailable" or "tc_repair_chipMissing"),
            hasKit and "good" or "bad")
    end
    local isService = workshop.kind == "maintenance"

    local vehicle = TheContractorRepairContracts.getVehicle(job)
    if vehicle == nil or job:isTerminal() then
        return
    end
    local problem = TheContractorJobs.getAcceptProblem(job)
    if problem ~= nil then
        add("", problem, g_i18n:getText("tc_inbox_equipmentStatusMissing"), "bad")
    end
    local tampered, findings = TCADSRepairContracts.checkTampering(vehicle)
    if tampered then
        add(g_i18n:getText("tc_repair_detailTampered"), string.format(g_i18n:getText("tc_repair_tamperedValue"),
            #(findings or {})), g_i18n:getText("tc_repair_chipTampered"), "bad")
    end
    local farmPlan = TheContractorRepairContracts.getFarmPlan(job, vehicle)
    addSection("tc_workshop_sectionChecklist")
    self:addWorkshopProgressRows(vehicle, isService, add, farmPlan, isFavour)
    if not isFavour then
        self:addWorkshopPlanRows(job, farmPlan, add, addSection)
    end
end

local function formatHours(hours)
    return string.format(g_i18n:getText("tc_repair_hours"), hours or 0)
end

-- 102: for each fault found so far, every way to fix it (an Available /
-- Missing / Not possible chip, then any kit it lacks and its part), then once the
-- job's all known, the farm's cheapest plan: whether a full repair is
-- possible, the parts against the cheapest fix's, and the profit or loss at
-- the usual margin (or the agreed price). ADS's prices, at the day the job
-- came in.
function MenuContractor:addWorkshopPlanRows(job, farmPlan, add, addSection)
    if farmPlan == nil then
        return
    end
    local function money(amount)
        return g_i18n:formatMoney(amount, 0, true, true)
    end

    -- A row per fault, then one per way to fix it: its kit (or what's
    -- missing) and parts, and a chip saying whether the farm can.
    if #farmPlan.faults > 0 then
        addSection("tc_workshop_sectionOptions")
        local lastFault = nil
        for _, entry in ipairs(MenuContractor.getFaultChecklistRows(farmPlan)) do
            if entry.fault ~= lastFault then
                lastFault = entry.fault
                add(TCADSRepairContracts.getText(entry.fault.nameKey), "",
                    entry.fault.done and g_i18n:getText("tc_repair_chipFixed") or nil, entry.fault.done and "good" or nil,
                    true)
            end
            local row = entry.row
            if row ~= nil then
                -- Only what's short is named: kit the farm has goes unsaid.
                local value = ""
                if row.status ~= "notPossible" then
                    local parts = {}
                    if row.status == "missing" and #row.missing > 0 then
                        table.insert(parts, MenuContractor.getFixKitText(row))
                    end
                    if row.partsCost > 0 then
                        table.insert(parts, string.format(g_i18n:getText("tc_repair_optionPart"), money(row.partsCost)))
                    end
                    value = table.concat(parts, ", ")
                end
                local status = MenuContractor.FIX_STATUS_CHIPS[row.status]
                add(g_i18n:getText("tc_repair_option_" .. row.operation), value, g_i18n:getText(status.key),
                    status.tone)
            end
        end
    end

    local plan = farmPlan.plan
    if plan == nil then
        return
    end
    addSection("tc_workshop_sectionPlan")
    local factor = TCEconomyScale.getFactor()
    -- Whether every fault can be repaired rather than replaced (where ADS
    -- allows a repair), and what's stopping it.
    if #farmPlan.faults > 0 then
        local needs = farmPlan.repairNeeds or {}
        if #needs > 0 then
            add(g_i18n:getText("tc_repair_planFullRepair"), string.format(g_i18n:getText("tc_repair_fixNeeds"),
                TCADSRepairContracts.getUpgradeNames(needs)), g_i18n:getText("tc_repair_chipNotPossible"), "bad")
        else
            add(g_i18n:getText("tc_repair_planFullRepair"), "", g_i18n:getText("tc_repair_chipPossible"), "good")
        end
    end
    -- What the farm lacks for the faults it can't fix any way (so they're
    -- subcontracted): a row per upgrade, its name as the chip.
    if not plan.canDo then
        for i, name in ipairs(TCADSRepairContracts.getUpgradeNameList(farmPlan.missing)) do
            add(i == 1 and g_i18n:getText("tc_repair_planMissing") or "", "", name, "bad")
        end
    end
    -- The parts the price is worked out on (the cheapest fix's) against the
    -- farm's own, with a chip when replacing costs it more.
    local cheapestParts = (job.workshop.baseParts or job.workshop.partsCost or 0) * factor
    add(g_i18n:getText("tc_repair_planPartsCheapest"), money(cheapestParts))
    if plan.partsCost > cheapestParts + 0.5 then
        add(g_i18n:getText("tc_repair_planParts"), money(plan.partsCost), g_i18n:getText("tc_repair_chipReplacing"),
            "warn")
    else
        add(g_i18n:getText("tc_repair_planParts"), money(plan.partsCost))
    end
    add(g_i18n:getText("tc_repair_planHours"), formatHours(plan.laborHours))
    if plan.subcontractCost > 0 then
        add(g_i18n:getText("tc_repair_planSubcontract"), money(plan.subcontractCost),
            g_i18n:getText("tc_repair_chipSubcontract"), "warn")
    end

    -- The price, and what's left of it after the plan's parts and
    -- subcontracting: at the going rate (214) while it's still to price,
    -- else at the agreed price.
    local price, priceLabel, profitLabel
    if job.state == TheContractorJob.STATE.OFFERED then
        add(g_i18n:getText("tc_repairQuote_deliveryLabel"), money((job.workshop.baseDelivery or 0) * factor))
        add(g_i18n:getText("tc_repair_planCost"), money(TheContractorRepairContracts.getJobBaseCost(job) * factor))
        price = job:getOfferedPrice()
        priceLabel = g_i18n:getText("tc_quote_goingRateLabel")
        profitLabel = g_i18n:getText("tc_repair_planGoingRateProfit")
    else
        price = job:getPrice()
        priceLabel = g_i18n:getText("tc_repair_planAgreedPrice")
        profitLabel = g_i18n:getText("tc_repair_planAgreedProfit")
    end
    add(priceLabel, money(price))
    local profit = price - plan.partsCost - plan.subcontractCost
    add(profitLabel, money(profit), g_i18n:getText(profit < 0 and "tc_repair_chipLoss" or "tc_repair_chipProfit"),
        profit < 0 and "bad" or "good")
end

-- What a workshop job needs before it's paid, in a sentence or three.
-- 102: an offer's, what to do before it can be priced.
function MenuContractor.getWorkshopDoneWhenText(job)
    if job.state == TheContractorJob.STATE.OFFERED then
        return MenuContractor.getWorkshopPendingText(job)
    end
    if TheContractorRepairContracts.isFavourJob(job) then
        return string.format(g_i18n:getText("tc_favour_doneWhen"), TheContractorFarmerFavours.getPartText(job),
            job:getCustomerName() or "?")
    elseif TheContractorRepairContracts.isBreakdownJob(job) then
        return g_i18n:getText("tc_repair_doneWhen_breakdown")
    end
    return g_i18n:getText(job.workshop.kind == "maintenance" and "tc_repair_doneWhen_maintenance" or
        "tc_repair_doneWhen_repair")
end

-- A workshop job's progress in a few words, for its status chip: "2 of 5
-- serviced", "1 fixed so far" while a fault may still be hidden, or "Not
-- inspected" before anything's found. nil without ADS's view of it.
function MenuContractor.getWorkshopProgressText(job, vehicle)
    -- 116: a favour's farmer has said what's wrong.
    local progress = TCADSRepairContracts.getProgress(vehicle, TheContractorRepairContracts.isFavourJob(job))
    if progress == nil then
        return nil
    end
    local key, args = TCRepairChecklist.getProgressSummary(progress, job.workshop.kind == "maintenance")
    return string.format(g_i18n:getText(key), unpack(args))
end

-- The contract's progress, live from ADS: how much is done (no count while
-- a fault is still hidden), then a checklist of every known fault or
-- consumable, what's left first. Nothing for a fault nobody's found (099).
-- 102: each row's chip says what to do: for a fault, how the farm's kit can
-- fix it (TCRepairChecklist.getFaultMethod: "Repair or replace", "Replace" with "Repair needs
-- ..."), for a consumable the service it needs and the tier it came in
-- with; a done one, Fixed or Serviced, or a warning if what went in was
-- below standard.
function MenuContractor:addWorkshopProgressRows(vehicle, isService, add, farmPlan, allKnown)
    local progress = TCADSRepairContracts.getProgress(vehicle, allKnown)
    if progress == nil then
        return
    end
    if progress.total ~= nil then
        add(g_i18n:getText("tc_jobDetails_progress"), string.format(g_i18n:getText(isService and
            "tc_repair_progressServiced" or "tc_repair_progressFixed"), progress.fixed, progress.total))
    elseif progress.fixed > 0 then
        add(g_i18n:getText("tc_jobDetails_progress"), string.format(g_i18n:getText("tc_repair_progressSoFar"),
            progress.fixed), g_i18n:getText("tc_repair_chipInspectAgain"), "warn")
    else
        add(g_i18n:getText("tc_jobDetails_progress"), "", g_i18n:getText("tc_repair_chipNotInspected"), "warn")
    end

    -- The customer's expectations (186): new OEM parts while a
    -- fault's to do, each consumable's tier, anything fitted below standard.
    local expectation = TCRepairChecklist.getPartsExpectation(progress)
    if expectation ~= nil then
        add(g_i18n:getText(expectation.labelKey), TCRepairChecklist.getPartsExpectationText(expectation))
    end
    for _, row in ipairs(TCRepairChecklist.getItemRows(progress, farmPlan, vehicle)) do
        add(TCADSRepairContracts.getText(row.nameKey), TCRepairChecklist.getValueText(row, true),
            g_i18n:getText(row.chipKey), row.tone)
    end
end

-- Workshop (100) -----------------------------------------------------------

-- The Workshop list's views, in workshopViewSelector's order.
MenuContractor.WORKSHOP_VIEWS = { "current", "pending", "completed" }
MenuContractor.WORKSHOP_VIEW_TEXTS = {
    current = { view = "tc_workshop_viewCurrent", date = "tc_workshop_columnDue",
        status = "tc_workshop_columnProgress", empty = "tc_workshop_empty" },
    -- 102: offers still to be inspected and priced.
    pending = { view = "tc_workshop_viewPending", date = "tc_workshop_columnDue",
        status = "tc_workshop_columnInspection", empty = "tc_workshop_emptyPending" },
    completed = { view = "tc_workshop_viewCompleted", date = "tc_workshop_columnCompleted",
        status = "tc_workshop_columnProfit", empty = "tc_workshop_emptyCompleted" },
}
-- The farm's ADS repair contracts being worked on (accepted), soonest due
-- first; in the Pending view (102) the offers, to be inspected and priced;
-- or, in the Completed view, the newest finished ones (completed or
-- missed), as many as the save keeps (TheContractorJobs.KEEP_FINISHED_JOBS).
function MenuContractor:buildWorkshopJobs(farmId)
    local workshopJobs = {}
    local jobs = g_currentMission.TheContractor.Jobs
    if self.workshopView == "completed" then
        for _, state in ipairs({ TheContractorJob.STATE.COMPLETED, TheContractorJob.STATE.MISSED }) do
            for _, job in ipairs(jobs:getJobsByState(farmId, state)) do
                if job:isWorkshop() then
                    table.insert(workshopJobs, job)
                end
            end
        end
        TheContractorJobs.sortNewestFinished(workshopJobs)
        for i = #workshopJobs, TheContractorJobs.KEEP_FINISHED_JOBS + 1, -1 do
            workshopJobs[i] = nil
        end
        return workshopJobs
    end

    -- 102: the Pending view is the offers, the Current one what's agreed.
    local states = self.workshopView == "pending" and { TheContractorJob.STATE.OFFERED } or
        { TheContractorJob.STATE.ACCEPTED }
    for _, state in ipairs(states) do
        for _, job in ipairs(jobs:getJobsByState(farmId, state)) do
            if job:isWorkshop() then
                table.insert(workshopJobs, job)
            end
        end
    end
    table.sort(workshopJobs, function(a, b)
        if (a.deadlineDay or 0) ~= (b.deadlineDay or 0) then
            return (a.deadlineDay or 0) < (b.deadlineDay or 0)
        end
        return a.id < b.id
    end)
    return workshopJobs
end

function MenuContractor:refreshWorkshopState(farmId)
    self.workshopContent:setVisible(true)

    local viewIndex = 1
    local viewTexts = {}
    for i, view in ipairs(MenuContractor.WORKSHOP_VIEWS) do
        if view == self.workshopView then
            viewIndex = i
        end
        table.insert(viewTexts, g_i18n:getText(MenuContractor.WORKSHOP_VIEW_TEXTS[view].view))
    end
    self.workshopView = MenuContractor.WORKSHOP_VIEWS[viewIndex]
    self.workshopViewSelector:setTexts(viewTexts)
    self.workshopViewSelector:setState(viewIndex)

    local texts = MenuContractor.WORKSHOP_VIEW_TEXTS[self.workshopView]
    self.workshopColumnDate:setText(g_i18n:getText(texts.date))
    self.workshopColumnStatus:setText(g_i18n:getText(texts.status))
    self.workshopEmptyText:setText(g_i18n:getText(texts.empty))

    -- reloadData re-raises the selection callback with the old index, so
    -- the wanted job is held on to first (as the Supplies tab does).
    local wantedJobId = self.selectedWorkshopJobId
    self.workshopJobs = self:buildWorkshopJobs(farmId)
    self.workshopTable:reloadData()

    local hasJobs = #self.workshopJobs > 0
    self.workshopListContainer:setVisible(hasJobs)
    self.workshopEmptyText:setVisible(not hasJobs)

    if hasJobs then
        local selectedIndex = 1
        for i, job in ipairs(self.workshopJobs) do
            if job.id == wantedJobId then
                selectedIndex = i
            end
        end
        if self.workshopTable:getSelectedIndexInSection() ~= selectedIndex then
            self.workshopTable:setSelectedIndex(selectedIndex)
        end
        self.selectedWorkshopJobId = self.workshopJobs[selectedIndex].id
    else
        self.selectedWorkshopJobId = nil
    end

    self:updateWorkshopJobDetails()
end

function MenuContractor:onClickWorkshopView()
    self.workshopView = MenuContractor.WORKSHOP_VIEWS[self.workshopViewSelector:getState()] or "current"
    self.selectedWorkshopJobId = nil
    self:refreshWorkshopState(g_currentMission:getFarmId())
end

-- From the Jobs tab's Job details: the Workshop tab with the job picked.
function MenuContractor:showWorkshopJob(jobId)
    self.workshopView = "current"
    self.selectedWorkshopJobId = jobId
    self:setSubCategory(MenuContractor.SUB_CATEGORY.WORKSHOP)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:getSelectedWorkshopJob()
    for _, job in ipairs(self.workshopJobs) do
        if job.id == self.selectedWorkshopJobId then
            return job
        end
    end
    return nil
end

function MenuContractor:populateWorkshopCell(index, cell)
    local job = self.workshopJobs[index]
    if job == nil then
        return
    end
    cell:getAttribute("machine"):setText(job.workshop.vehicleName or job:getLocationText())
    local isCompleted = job.state == TheContractorJob.STATE.COMPLETED
    local profitCell = cell:getAttribute("profit")
    profitCell:setVisible(isCompleted)
    if isCompleted then
        cell:getAttribute("due"):setText(formatCompletedAt(job.completedAt))
        local _, _, profit = MenuContractor.getWorkshopEarnings(job)
        profitCell:setText(profit ~= nil and g_i18n:formatMoney(profit, 0, true, true) or "-")
        setChip(cell:getAttribute("chip"), cell:getAttribute("chipText"), nil)
        return
    elseif job.state == TheContractorJob.STATE.MISSED then
        -- The day it was due, and a Missed chip where the profit would be.
        cell:getAttribute("due"):setText(formatJobDueShort(job))
        setChip(cell:getAttribute("chip"), cell:getAttribute("chipText"), g_i18n:getText("tc_calendar_jobMissed"),
            "bad")
        return
    end
    cell:getAttribute("due"):setText(formatJobDueShort(job))
    local chipText, chipTone = self:getJobStatusChip(job)
    setChip(cell:getAttribute("chip"), cell:getAttribute("chipText"), chipText, chipTone)
end

-- A completed workshop job's money: the parts in ADS's quote (the cost),
-- what the customer was billed (the parts plus our margin) and the
-- difference, plus the cost's label key. Both at the price level of their
-- day, as they were taken. A job from before the parts were kept (its
-- price was the whole quote plus the margin) uses the quote instead, and
-- one with neither has no cost (and so no profit).
function MenuContractor.getWorkshopEarnings(job)
    local billed = job.paymentAmount or job:getPrice()
    local workshop = job.workshop or {}
    if workshop.partsCost ~= nil then
        return workshop.partsCost, billed, billed - workshop.partsCost, "tc_workshop_partsCost"
    end
    local quote = workshop.quotePrice
    if quote == nil or quote <= 0 then
        return nil, billed, nil, "tc_workshop_estimatedCost"
    end
    return quote, billed, billed - quote, "tc_workshop_estimatedCost"
end

-- The Completed view's rows: the job, then its money. A missed job earned
-- nothing, so it shows what the work would have cost and nothing billed.
function MenuContractor:getCompletedWorkshopRows(job)
    local rows = {}
    local function add(label, value, chip, tone)
        table.insert(rows, { label = label, value = value or "", chip = chip, tone = tone })
    end
    local function money(amount)
        return amount ~= nil and g_i18n:formatMoney(amount, 0, true, true) or "-"
    end

    table.insert(rows, { section = g_i18n:getText("tc_jobDetails_sectionJob") })
    add(g_i18n:getText("tc_jobDetails_job"), job:getDisplayTitle())
    add(g_i18n:getText("tc_jobDetails_machine"), job:getLocationText())
    add(g_i18n:getText("tc_repair_detailWork"), "", g_i18n:getText("tc_repair_kindChip_" ..
        TheContractorRepairContracts.getWorkKey(job)), "info")
    if job.state == TheContractorJob.STATE.MISSED then
        add(g_i18n:getText("tc_jobDetails_due"), formatJobDueDate(job))
        table.insert(rows, { section = g_i18n:getText("tc_workshop_sectionEarnings") })
        local cost, _, _, costKey = MenuContractor.getWorkshopEarnings(job)
        add(g_i18n:getText(costKey), money(cost))
        add(g_i18n:getText("tc_workshop_billedAmount"), g_i18n:getText("tc_workshop_billedNothing"))
        return rows
    end
    add(g_i18n:getText("tc_workshop_columnCompleted"), formatCompletedAt(job.completedAt))
    local turnaround = TheContractorRepairContracts.getTurnaroundMinutes(job)
    if turnaround ~= nil then
        local text = string.format(g_i18n:getText("tc_logbook_hours"), turnaround / 60)
        local speedFactor = TheContractorRepairContracts.getSpeedFactor(job)
        if speedFactor > 1.005 then
            text = string.format(g_i18n:getText("tc_workshop_turnaroundBonus"), text, (speedFactor - 1) * 100)
        end
        add(g_i18n:getText("tc_workshop_turnaround"), text)
    end
    -- 214: the price agreed against the going rate, and what that did to
    -- reputation.
    local agreed = job.quote ~= nil and job.quote.agreed or nil
    if agreed ~= nil then
        if TheContractorQuotes.isMinimumCharge(job, agreed) then
            add(g_i18n:getText("tc_workshop_margin"), g_i18n:getText("tc_repairQuote_minimumCharge"))
        elseif math.abs(agreed) < 0.0001 then
            add(g_i18n:getText("tc_workshop_margin"), g_i18n:getText("tc_quote_goingRateLabel"))
        else
            add(g_i18n:getText("tc_workshop_margin"), TCQuoteDialog.formatPercent(agreed))
        end
        add(g_i18n:getText("tc_workshop_priceReputation"), string.format("x%.2f",
            TheContractorQuotes.getReputationFactor(job)))
    end
    if job.workshop.reputationReward ~= nil then
        add(g_i18n:getText("tc_workshop_reputation"), string.format("%+d", job.workshop.reputationReward))
    end

    local cost, billed, profit, costKey = MenuContractor.getWorkshopEarnings(job)
    table.insert(rows, { section = g_i18n:getText("tc_workshop_sectionEarnings") })
    add(g_i18n:getText(costKey), money(cost))
    add(g_i18n:getText("tc_workshop_billedAmount"), money(billed))
    local profitText = money(profit)
    if profit ~= nil and cost > 0 then
        profitText = string.format("%s (%+.0f%%)", profitText, profit / cost * 100)
    end
    add(g_i18n:getText("tc_workshop_profit"), profitText)
    return rows
end

function MenuContractor:updateWorkshopJobDetails()
    local job = self:getSelectedWorkshopJob()
    self.workshopDetailsBox:setVisible(job ~= nil)
    local isCompleted = job ~= nil and job.state == TheContractorJob.STATE.COMPLETED
    local isMissed = job ~= nil and job.state == TheContractorJob.STATE.MISSED
    if job == nil then
        self.workshopDetailRows = {}
    elseif isCompleted or isMissed then
        self.workshopDetailRows = self:getCompletedWorkshopRows(job)
    else
        self.workshopDetailRows = self:getJobDetailRows(job)
    end
    self.workshopDetailTable:reloadData()
    if job == nil then
        return
    end

    self.workshopDetailTitle:setText(job:getDisplayTitle())
    if isCompleted then
        setChip(self.workshopDetailChip, self.workshopDetailChipText, g_i18n:getText("tc_logbook_completed"), "good")
        local noteKey = job.workshop.partsCost ~= nil and "tc_workshop_earningsNote" or "tc_workshop_earningsNoteQuote"
        -- 116: a favour's billed the part, no more.
        if TheContractorRepairContracts.isFavourJob(job) then
            noteKey = "tc_favour_earningsNote"
        end
        self.workshopDoneWhen:setText(g_i18n:getText(noteKey))
    elseif isMissed then
        setChip(self.workshopDetailChip, self.workshopDetailChipText, g_i18n:getText("tc_calendar_jobMissed"), "bad")
        self.workshopDoneWhen:setText(g_i18n:getText("tc_workshop_missedNote"))
    else
        setChip(self.workshopDetailChip, self.workshopDetailChipText, self:getJobStatusChip(job))
        self.workshopDoneWhen:setText(MenuContractor.getWorkshopDoneWhenText(job))
    end
end

-- 102: a pending offer's paragraph: inspect it, then Accept or Quote from
-- the Inbox.
function MenuContractor.getWorkshopPendingText(job)
    -- 116: a favour's taken on as it stands.
    if TheContractorRepairContracts.isFavourJob(job) then
        return string.format(g_i18n:getText("tc_favour_pending"), job:getCustomerName() or "?",
            TheContractorFarmerFavours.getPartText(job))
    end
    local vehicle = TheContractorRepairContracts.getVehicle(job)
    if vehicle ~= nil and TCADSRepairContracts.isInspected(vehicle) then
        return g_i18n:getText("tc_repair_pendingInspected")
    end
    if TheContractorRepairContracts.isBreakdownJob(job) then
        return g_i18n:getText("tc_repair_pendingInspect_breakdown")
    end
    return g_i18n:getText("tc_repair_pendingInspect")
end

-- Section titles and label/value rows, a chip at the end of the row.
function MenuContractor:populateWorkshopDetailCell(index, cell)
    local row = self.workshopDetailRows[index]
    if row == nil then
        return
    end
    local isSection = row.section ~= nil
    cell:getAttribute("surface"):setVisible(not isSection)
    cell:getAttribute("section"):setVisible(isSection)
    cell:getAttribute("section"):setText(row.section or "")
    cell:getAttribute("label"):setVisible(not isSection)
    cell:getAttribute("label"):setText(row.label or "")
    -- No setter for it: TextElement reads the field as it draws.
    cell:getAttribute("label").textBold = row.isHeading == true
    -- 102: the chip leads the value column, its text after it.
    local hasChip = not isSection and row.chip ~= nil
    cell:getAttribute("value"):setVisible(not isSection and not hasChip)
    cell:getAttribute("value"):setText(row.value or "")
    cell:getAttribute("valueAfterChip"):setVisible(hasChip)
    cell:getAttribute("valueAfterChip"):setText(row.value or "")
    setChip(cell:getAttribute("chip"), cell:getAttribute("chipText"), hasChip and row.chip or nil, row.tone)
end

-- Allocation flow (018) ---------------------------------------------------
--
-- Opened from the Jobs tab against whichever job is highlighted in
-- jobsTable (must still be `accepted`, and ready - see getMenuButtonInfo).
-- Swaps jobsDetailContainer for allocationContainer inside the same
-- jobsDetailsBox rather than opening a separate
-- dialog, following this codebase's own "no custom dialog classes beyond
-- TextInputDialog/YesNoDialog/InfoDialog" precedent.

function MenuContractor:onClickOpenAllocation()
    local job = self:getSelectedJob()
    if job == nil or job.state ~= TheContractorJob.STATE.ACCEPTED or not job:isReady() or
            not TheContractorAllocation.isAllocatable(job) then
        return
    end

    self.allocatingJobId = job.id
    self.allocationSelectedWorkerIds = {}
    -- 256: Myself is a pick like any other: nobody's picked to start with,
    -- unless Myself is all there is (refreshAllocationState).
    self.allocationMyselfPicked = false
    -- 216: staff picked to go along and watch.
    self.allocationObserverIds = {}
    self.allocationSelectedEquipmentKeys = {}
    self:refreshAllocationState()
    -- Focus stays wherever it was (the tab bar, or the job list that's just
    -- been hidden) unless it's moved, so up/down wouldn't reach the pickers.
    FocusManager:setFocus(self.allocationWorkerTable)
end

function MenuContractor:onClickCancelAllocation()
    self.allocatingJobId = nil
    self.allocationContainer:setVisible(false)
    self.jobsCompletedContainer:setVisible(true)
    self:updateJobDetails()
    self:focusJobsList()
end

-- Once allocation closes: back on the jobs list, or the view selector if
-- there's nothing listed.
function MenuContractor:focusJobsList()
    if self.jobsListContainer:getIsVisible() then
        FocusManager:setFocus(self.jobsTable)
    else
        FocusManager:setFocus(self.jobsViewSelector)
    end
end

-- Rebuilds the worker/equipment picker lists for self.allocatingJobId: row 1
-- of allocationWorkerRows is always the synthetic "Myself" entry (workerId
-- nil, always valid per Q13 — see TheContractorAllocation:previewWorkerCapability),
-- followed by the farm's idle roster workers (a busy worker can't be
-- double-booked, same exclusivity the equipment freedom check enforces).
-- Equipment rows: see rebuildAllocationEquipmentRows.
function MenuContractor:refreshAllocationState()
    local farmId = g_currentMission:getFarmId()
    local jobs = g_currentMission.TheContractor.Jobs
    local job = jobs:getJob(farmId, self.allocatingJobId)

    self.jobsDetailContainer:setVisible(false)
    self.allocationContainer:setVisible(job ~= nil)
    -- The allocation panel runs down over the completed-jobs section.
    self.jobsCompletedContainer:setVisible(false)
    self:setMenuButtonInfoDirty()

    if job == nil then
        return
    end

    local staff = g_currentMission.TheContractor.Staff
    self.allocationJobTitle:setText(string.format(g_i18n:getText("tc_allocation_title"), job:getDisplayTitle()))
    self.allocationCrewText:setText(string.format(g_i18n:getText("tc_allocation_crew"), self:getJobCrewText(job)))

    self.allocationWorkerRows = { { workerId = nil, label = g_i18n:getText("tc_allocation_myself") } }
    -- 097: not anyone who's gone home.
    for _, worker in ipairs(staff:getAvailableWorkers(farmId)) do
        -- 201: a temp marked as one (their last day's in the People tab).
        table.insert(self.allocationWorkerRows, { workerId = worker.id, label = TheContractorStaff.getListName(worker) })
    end
    if #self.allocationWorkerRows == 1 or TheContractorJobGeneration.isPlayerOnly(job) then
        self.allocationMyselfPicked = true
    end
    self.allocationHighlightedWorkerIndex = 1
    self.allocationWorkerTable:reloadData()
    self.allocationWorkerTable:setSelectedIndex(1)

    self.allocationHighlightedEquipmentIndex = nil
    self:rebuildAllocationEquipmentRows(job)

    self:updateAllocationWorkerHeading(job)
    self:updateAllocationWorkerToggleButton()
    self:updateAllocationWarning()
end

-- Equipment rows are the job's eligible implements/harvesters/headers
-- (labelled by role) followed by eligible tractors, only when something
-- might need pulling — see TheContractorAllocation:getEligibleImplements/
-- shouldListTractors/getEligibleTractors. A haulage job crewed by workers
-- (035) adds the haulage rig's candidates after those (haulTractor/trailer/
-- haulTruck rows - getEligibleHaulageEquipment); they come and go as the crew
-- changes, so this reruns from onClickToggleAllocationWorker, keeping
-- whatever's still listed selected.
function MenuContractor:rebuildAllocationEquipmentRows(job)
    local farmId = g_currentMission:getFarmId()
    local allocation = g_currentMission.TheContractor.Allocation

    local rows = {}
    local function addRow(vehicle, role)
        local vehicleId = NetworkUtil.getObjectId(vehicle)
        table.insert(rows, {
            key = role .. ":" .. tostring(vehicleId),
            vehicleId = vehicleId,
            label = vehicle:getFullName(),
            role = role,
            sizeTier = TCEquipmentClass.getSizeTier(vehicle),
            isHaulage = role == "haulTractor" or role == "trailer" or role == "haulTruck",
        })
    end

    for _, entry in ipairs(allocation:getEligibleImplements(farmId, job)) do
        addRow(entry.vehicle, entry.role)
    end
    if allocation:shouldListTractors(farmId, job) then
        for _, vehicle in ipairs(allocation:getEligibleTractors(farmId, job)) do
            addRow(vehicle, "tractor")
        end
    end
    if self:isHaulageCrewPicked(job) then
        for _, entry in ipairs(allocation:getEligibleHaulageEquipment(farmId, job)) do
            addRow(entry.vehicle, entry.role)
        end
    end

    local selectedKeys = {}
    for _, row in ipairs(rows) do
        if self.allocationSelectedEquipmentKeys[row.key] then
            selectedKeys[row.key] = true
        end
    end
    self.allocationSelectedEquipmentKeys = selectedKeys
    self.allocationEquipmentRows = rows

    if #rows == 0 then
        self.allocationHighlightedEquipmentIndex = nil
    else
        self.allocationHighlightedEquipmentIndex = math.min(self.allocationHighlightedEquipmentIndex or 1, #rows)
    end
    self.allocationEquipmentTable:reloadData()
    if self.allocationHighlightedEquipmentIndex ~= nil then
        self.allocationEquipmentTable:setSelectedIndex(self.allocationHighlightedEquipmentIndex)
    end
    self:updateAllocationEquipmentToggleButton()
end

-- Workers picked for a haulage job a crew can do (035) - the haulage rig
-- comes into it. Not on a job only the player can do (067's bales), where
-- picking a worker just gets the crew warning.
function MenuContractor:isHaulageCrewPicked(job)
    return job.includesHaulage and not TheContractorJobGeneration.isPlayerOnly(job) and
        #self.allocationSelectedWorkerIds > 0
end

function MenuContractor:getAllocatingJob()
    return g_currentMission.TheContractor.Jobs:getJob(g_currentMission:getFarmId(), self.allocatingJobId)
end

-- Picks/unpicks the highlighted worker row (035). "Myself" means the player
-- alone, so picking it drops any workers, and a worker can't be picked
-- alongside it. Otherwise up to the job's worker count
-- (TheContractorAllocation.getRequiredWorkerCount - one, or two for a
-- haulage job) can be picked; picking one more than that replaces the
-- earliest pick. 256: unpicking the last one leaves nobody picked, and with
-- Myself picked a worker can go along to watch instead. On a job only the
-- player can do, that's all a worker can be picked for.
function MenuContractor:onClickToggleAllocationWorker()
    local job = self:getAllocatingJob()
    local row = self.allocationWorkerRows[self.allocationHighlightedWorkerIndex]
    if job == nil or row == nil then
        return
    end

    -- 216: crew or observer, when both can be.
    local roles = row.workerId ~= nil and self:getAllocationWorkerRoles(job, row.workerId) or nil
    if roles ~= nil then
        self:pickAllocationWorkerRole(job, row.workerId, roles)
        return
    end

    local selected = self.allocationSelectedWorkerIds
    if row.workerId == nil then
        selected = {}
        self.allocationMyselfPicked = not self.allocationMyselfPicked
    elseif table.hasElement(selected, row.workerId) then
        table.removeElement(selected, row.workerId)
    elseif table.hasElement(self.allocationObserverIds, row.workerId) then
        table.removeElement(self.allocationObserverIds, row.workerId)
    elseif TheContractorJobGeneration.isPlayerOnly(job) then
        if not self:canAllocationWorkerObserve(job, row.workerId) then
            InfoDialog.show(g_i18n:getText(TheContractorAllocation.getCrewShapeError(job, { row.workerId })))
            return
        end
        table.insert(self.allocationObserverIds, row.workerId)
    else
        self.allocationMyselfPicked = false
        table.insert(selected, row.workerId)
        if #selected > TheContractorAllocation.getRequiredWorkerCount(job) then
            table.remove(selected, 1)
        end
    end
    self.allocationSelectedWorkerIds = selected
    self:onAllocationWorkersChanged(job)
end

-- 216: the roles a worker row's pick can put them in other than the one
-- they're in, when that's more than plain on or off: { "crew", "observer",
-- "none" } as they apply. nil: the button just toggles them, on the crew or
-- (a job only the player can do) as an observer.
function MenuContractor:getAllocationWorkerRoles(job, workerId)
    if TheContractorJobGeneration.isPlayerOnly(job) then
        return nil
    end
    if table.hasElement(self.allocationObserverIds, workerId) then
        return { "crew", "none" }
    end
    if not self:canAllocationWorkerObserve(job, workerId) then
        return nil
    end
    if table.hasElement(self.allocationSelectedWorkerIds, workerId) then
        return { "observer", "none" }
    end
    return { "crew", "observer" }
end

-- 216: whether a worker could go along to watch with the picks as they are.
-- Observers need someone else on the crew to watch, or (256) the player on
-- field work, and room.
function MenuContractor:canAllocationWorkerObserve(job, workerId)
    local observers = self.allocationObserverIds
    local otherCrew = {}
    for _, id in ipairs(self.allocationSelectedWorkerIds) do
        if id ~= workerId then
            table.insert(otherCrew, id)
        end
    end
    if #otherCrew == 0 and not self.allocationMyselfPicked then
        return false
    end
    local worker = g_currentMission.TheContractor.Staff:getWorker(g_currentMission:getFarmId(), workerId)
    return TheContractorObservers.canHaveObservers(job, otherCrew[1]) and
        TheContractorObservers.isEligible(job, worker, otherCrew, observers) and
        (table.hasElement(observers, workerId) or #observers < TheContractorObservers.MAX_OBSERVERS)
end

-- 216: asks which (OptionDialog), with the worker's ratings on the job's
-- operation skill and the picked tractor's size, for choosing whom to
-- send to watch.
function MenuContractor:pickAllocationWorkerRole(job, workerId, roles)
    local worker = g_currentMission.TheContractor.Staff:getWorker(g_currentMission:getFarmId(), workerId)
    if worker == nil then
        return
    end
    local options = {}
    for i, role in ipairs(roles) do
        options[i] = g_i18n:getText("tc_allocation_workerRole_" .. role)
    end
    local text = string.format(g_i18n:getText("tc_allocation_workerRolePrompt"), worker.name) .. "\n\n" ..
        string.format(g_i18n:getText("tc_allocation_workerRoleRatings"),
            self:getObserverRatingsText(worker, job, self:getSelectedAllocationEquipmentIds(false)))
    -- 221: what they'd learn watching.
    local observerNote = self:getAllocationObserverNote(job, workerId)
    if observerNote ~= nil then
        text = text .. "\n" .. observerNote
    end
    local jobId = job.id
    OptionDialog.show(function(index)
        local role = roles[index]
        -- Still allocating the same job: the panel could have closed meanwhile.
        if role == nil or self.allocatingJobId ~= jobId then
            return
        end
        local crew = self.allocationSelectedWorkerIds
        table.removeElement(crew, workerId)
        table.removeElement(self.allocationObserverIds, workerId)
        if role == "crew" then
            self.allocationMyselfPicked = false
            table.insert(crew, workerId)
            if #crew > TheContractorAllocation.getRequiredWorkerCount(job) then
                table.remove(crew, 1)
            end
        elseif role == "observer" then
            table.insert(self.allocationObserverIds, workerId)
        end
        self:onAllocationWorkersChanged(job)
    end, text, g_i18n:getText("tc_allocation_workerRoleTitle"), options)
end

-- 216: "Harvesting 4, Large tractors 3", a worker's ratings on the job's
-- operation skill and on the size of tractor equipmentIds need.
function MenuContractor:getObserverRatingsText(worker, job, equipmentIds)
    local ratings = g_currentMission.TheContractor.Allocation:getWorkerJobRatings(worker, job, equipmentIds, false)
    local parts = {}
    if ratings.operationSkill ~= nil and ratings.operationRating ~= nil then
        table.insert(parts, string.format(g_i18n:getText("tc_observers_rating"),
            g_i18n:getText("tc_skill_" .. ratings.operationSkill), ratings.operationRating))
    end
    if ratings.tractorTier ~= nil and ratings.tractorRating ~= nil then
        table.insert(parts, string.format(g_i18n:getText("tc_observers_rating"),
            g_i18n:getText("tc_staff_tierTractor_" .. ratings.tractorTier), ratings.tractorRating))
    end
    return #parts > 0 and table.concat(parts, ", ") or "-"
end

-- 221: a rating's name, a skill's ("Baling") or a tractor size's
-- ("Large tractors").
local function getStatTitle(stat)
    if TheContractorWorker.IS_SKILL[stat] then
        return g_i18n:getText("tc_skill_" .. stat)
    end
    return g_i18n:getText("tc_staff_tierTractor_" .. stat)
end

-- 221: "Baling +5%, Large tractors +3%", what an observer adds to their
-- progress (the staff details' "Progress: 27%") on each rating from one
-- job of ordinary quality watching `operator` with `equipmentIds`
-- (TheContractorStaff.getObserverPreview), or nil if nothing. No operator:
-- watching the player (256).
function MenuContractor.getObserverGainText(observer, operator, job, equipmentIds)
    local ratings = operator ~= nil and
        g_currentMission.TheContractor.Allocation:getWorkerJobRatings(operator, job, equipmentIds, false) or
        TheContractorStaff.getPlayerOperatorRatings(observer, job, equipmentIds)
    local parts = {}
    for _, entry in ipairs(TheContractorStaff.getObserverPreview(observer, ratings)) do
        table.insert(parts, string.format(g_i18n:getText("tc_observers_gain"), getStatTitle(entry.stat), entry.percent))
    end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

-- 221: who the highlighted worker would watch as an observer, and what
-- they'd learn, as a note ("Watching Bob Smith (Baling 8, Large tractors
-- 6): Baling +5%, ..."), or nil if they can't observe here. The operator's
-- the one the rest of the crew would put on the field work.
function MenuContractor:getAllocationObserverNote(job, workerId)
    if not self:canAllocationWorkerObserve(job, workerId) then
        return nil
    end
    local farmId = g_currentMission:getFarmId()
    local staff = g_currentMission.TheContractor.Staff
    if self.allocationMyselfPicked then
        local gainText = MenuContractor.getObserverGainText(staff:getWorker(farmId, workerId), nil, job,
            self:getSelectedAllocationEquipmentIds(false))
        if gainText == nil then
            return g_i18n:getText("tc_allocation_observerLearnsNothingPlayer")
        end
        return string.format(g_i18n:getText("tc_allocation_observerLearnsPlayer"), gainText)
    end
    local crew = {}
    for _, id in ipairs(self.allocationSelectedWorkerIds) do
        if id ~= workerId then
            table.insert(crew, id)
        end
    end
    local equipmentIds = self:getSelectedAllocationEquipmentIds(false)
    local operatorId = g_currentMission.TheContractor.Allocation:assignCrewRoles(farmId, job, crew, equipmentIds,
        self:getSelectedAllocationEquipmentIds(true))
    local operator = operatorId ~= nil and staff:getWorker(farmId, operatorId) or nil
    local observer = staff:getWorker(farmId, workerId)
    if operator == nil or observer == nil then
        return nil
    end
    local operatorText = self:getObserverRatingsText(operator, job, equipmentIds)
    local gainText = MenuContractor.getObserverGainText(observer, operator, job, equipmentIds)
    if gainText == nil then
        return string.format(g_i18n:getText("tc_allocation_observerLearnsNothing"), operator.name, operatorText)
    end
    return string.format(g_i18n:getText("tc_allocation_observerLearns"), operator.name, operatorText, gainText)
end

-- 221: one rating as a chip, toned against the job's expected level ("info"
-- where nothing's expected: the farm's own field, 203).
local function setRatingChip(chip, chipText, stat, rating, required)
    if stat == nil or rating == nil then
        setChip(chip, chipText, nil)
        return
    end
    local tone = "info"
    if required ~= nil then
        tone = rating >= required and "good" or "warn"
    end
    setChip(chip, chipText, string.format(g_i18n:getText("tc_observers_rating"), getStatTitle(stat), rating), tone)
end

-- 263: TheContractorJobs:estimateQuality for the current picks, or nil until
-- the crew and kit are complete, and on work that's never judged (the farm's
-- own field, a workshop job, one with nothing riding on it).
function MenuContractor:getAllocationQuality(job)
    local workerIds = self.allocationSelectedWorkerIds
    if job:isWorkshop() or job:isOwnField() or TheContractorJobs.hasNoConsequences(job) or
            self:isAllocationNobodyPicked() or TheContractorAllocation.getCrewShapeError(job, workerIds) ~= nil then
        return nil
    end
    local allocation = g_currentMission.TheContractor.Allocation
    local equipmentIds = self:getSelectedAllocationEquipmentIds(false)
    local haulageIds = self:getSelectedAllocationEquipmentIds(true)
    if #allocation:getMissingFromSelection(job, equipmentIds) > 0 or (self:isHaulageCrewPicked(job) and
            #allocation:getMissingHaulageFromSelection(job, haulageIds) > 0) then
        return nil
    end
    local operatorId, haulerId = allocation:assignCrewRoles(g_currentMission:getFarmId(), job, workerIds,
        equipmentIds, haulageIds)
    return g_currentMission.TheContractor.Jobs:estimateQuality(job, operatorId, haulerId, equipmentIds, haulageIds)
end

-- 263: the estimate as a chip, then the two things costing it most.
function MenuContractor:updateAllocationQuality(job)
    local low, high, reasons = self:getAllocationQuality(job)
    self.allocationQualityRow:setVisible(low ~= nil)
    if low == nil then
        return
    end
    local text = low == high and string.format("%d%%", low) or
        string.format(g_i18n:getText("tc_allocation_qualityRange"), low, high)
    setChip(self.allocationQualityChip1, self.allocationQualityChipText1, text, getQualityChipTone((low + high) / 2))

    local function setReason(chip, chipText, reason)
        local reasonText = nil
        if reason ~= nil and reason.kind == "skill" then
            reasonText = string.format("%s %d/%d", getStatTitle(reason.stat), reason.rating, job.requiredSkillLevel)
        elseif reason ~= nil then
            reasonText = g_i18n:getText("tc_allocation_quality_" .. reason.kind)
        end
        setChip(chip, chipText, reasonText, "warn")
    end
    setReason(self.allocationQualityChip2, self.allocationQualityChipText2, reasons[1])
    setReason(self.allocationQualityChip3, self.allocationQualityChipText3, reasons[2])
end

-- 221: under the pickers, the skill the job expects, the highlighted
-- worker's ratings for their part of it (the hauler's if the crew puts
-- them there; for anyone not on the crew, the field work's, plus haulage on
-- a harvest and haul) and, if they could watch, what they'd learn.
function MenuContractor:updateAllocationWorkerInfo(job)
    local skillText, haulSkillText = MenuContractor.getExpectedSkillTexts(job)
    self.allocationSkillRow:setVisible(skillText ~= nil)
    setChip(self.allocationSkillChip1, self.allocationSkillChipText1, skillText, "info")
    setChip(self.allocationSkillChip2, self.allocationSkillChipText2, haulSkillText, "info")
    self:updateAllocationQuality(job)

    local farmId = g_currentMission:getFarmId()
    -- 263: the level counts for the size of tractor too.
    local usesTractor = g_currentMission.TheContractor.Allocation:jobMayNeedTractor(farmId, job) or
        g_currentMission.TheContractor.Allocation:getRequiredTier(self:getSelectedAllocationEquipmentIds(true)) ~= nil
    setChip(self.allocationSkillChip3, self.allocationSkillChipText3, skillText ~= nil and usesTractor and
        string.format(g_i18n:getText("tc_inbox_skillValue"), g_i18n:getText("tc_allocation_role_tractor"),
            job.requiredSkillLevel) or nil, "info")

    local row = self.allocationWorkerRows ~= nil and self.allocationWorkerRows[self.allocationHighlightedWorkerIndex]
        or nil
    local worker = row ~= nil and row.workerId ~= nil and
        g_currentMission.TheContractor.Staff:getWorker(farmId, row.workerId) or nil
    self.allocationRatingsRow:setVisible(worker ~= nil)
    self.allocationSkillRows:invalidateLayout()
    if worker == nil then
        self.allocationObserverText:setText("")
        return
    end

    local allocation = g_currentMission.TheContractor.Allocation
    local equipmentIds = self:getSelectedAllocationEquipmentIds(false)
    local haulageIds = self:getSelectedAllocationEquipmentIds(true)
    local isHauler = false
    if table.hasElement(self.allocationSelectedWorkerIds, worker.id) then
        local _, haulerId = allocation:assignCrewRoles(farmId, job, self.allocationSelectedWorkerIds, equipmentIds,
            haulageIds)
        isHauler = haulerId == worker.id
    end
    local ratings = allocation:getWorkerJobRatings(worker, job, isHauler and haulageIds or equipmentIds, isHauler)
    local required = skillText ~= nil and job.requiredSkillLevel or nil
    local haulSkill, haulRating = nil, nil
    if haulSkillText ~= nil and not isHauler then
        haulSkill, haulRating = "haulage", worker:getSkill("haulage")
    end
    self.allocationRatingsLabel:setText(TheContractorStaff.getListName(worker))
    setRatingChip(self.allocationRatingChip1, self.allocationRatingChipText1, ratings.operationSkill,
        ratings.operationRating, required)
    setRatingChip(self.allocationRatingChip2, self.allocationRatingChipText2, haulSkill, haulRating, required)
    setRatingChip(self.allocationRatingChip3, self.allocationRatingChipText3, ratings.tractorTier,
        ratings.tractorRating, required)
    self.allocationObserverText:setText(self:getAllocationObserverNote(job, worker.id) or "")
end

-- 256: whether nobody's picked for the job, not even Myself.
function MenuContractor:isAllocationNobodyPicked()
    return #self.allocationSelectedWorkerIds == 0 and not self.allocationMyselfPicked
end

-- After any change to the crew or observer picks: no one to watch (216),
-- or a job nobody can watch the player on (256), and no observers; then the
-- lists and warnings follow.
function MenuContractor:onAllocationWorkersChanged(job)
    if self:isAllocationNobodyPicked() or
            not TheContractorObservers.canHaveObservers(job, self.allocationSelectedWorkerIds[1]) then
        self.allocationObserverIds = {}
    end
    self.allocationWorkerTable:reloadData()
    self:rebuildAllocationEquipmentRows(job)
    self:updateAllocationWorkerHeading(job)
    self:updateAllocationWorkerToggleButton()
    self:updateAllocationWarning()
end

-- "Workers (1/2)" against the job's worker count, or "Workers (yourself)"
-- while Myself is the pick.
function MenuContractor:updateAllocationWorkerHeading(job)
    local picked = #self.allocationSelectedWorkerIds
    if self.allocationMyselfPicked then
        self.allocationWorkerLabel:setText(g_i18n:getText("tc_allocation_workerHeadingMyself"))
    else
        self.allocationWorkerLabel:setText(string.format(g_i18n:getText("tc_allocation_workerHeadingCount"), picked,
            TheContractorAllocation.getRequiredWorkerCount(job)))
    end
end

function MenuContractor:isAllocationWorkerRowSelected(row)
    if row.workerId == nil then
        return self.allocationMyselfPicked == true
    end
    return table.hasElement(self.allocationSelectedWorkerIds, row.workerId) or
        table.hasElement(self.allocationObserverIds or {}, row.workerId)
end

function MenuContractor:updateAllocationWorkerToggleButton()
    local row = self.allocationWorkerRows[self.allocationHighlightedWorkerIndex]
    local key = "tc_allocation_selectWorkerButton"
    if row ~= nil and row.workerId == nil and not self.allocationMyselfPicked then
        key = "tc_allocation_selectMyselfButton"
    elseif row ~= nil and self:isAllocationWorkerRowSelected(row) then
        key = "tc_allocation_deselectWorkerButton"
    end
    self.btnAllocateToggleWorker.text = g_i18n:getText(key)
    self:setMenuButtonInfoDirty()
end

-- A job can need more than one piece of equipment (e.g. combine + header),
-- so equipment selection is a set (allocationSelectedEquipmentKeys) rather
-- than SmoothList's single highlighted index — this flips the highlighted
-- row's membership and re-renders each row's "[X]/[ ]" prefix via
-- populateAllocationEquipmentCell.
function MenuContractor:onClickToggleAllocationEquipment()
    local row = self.allocationEquipmentRows[self.allocationHighlightedEquipmentIndex]
    if row == nil then
        return
    end

    if self.allocationSelectedEquipmentKeys[row.key] then
        self.allocationSelectedEquipmentKeys[row.key] = nil
    else
        self:clearAllocationRoleConflicts(row.role)
        self.allocationSelectedEquipmentKeys[row.key] = true
        self:selectAllocationTools(row)
    end

    self.allocationEquipmentTable:reloadData()
    self:updateAllocationEquipmentToggleButton()
    self:updateAllocationWarning()
end

-- Unpicks whatever a pick of `role` takes the place of: the same role, if
-- a crew has only one (a second tractor, harvester, trailer... replaces the
-- first), and the roles it can't go with (EXCLUSIVE_ROLES: a haul truck
-- replaces the haul tractor and trailer, and either of those the truck).
function MenuContractor:clearAllocationRoleConflicts(role)
    local cleared = {}
    if TheContractorAllocation.SINGLE_ROLES[role] then
        cleared[role] = true
    end
    for _, other in ipairs(TheContractorAllocation.EXCLUSIVE_ROLES[role] or {}) do
        cleared[other] = true
    end
    for _, other in ipairs(self.allocationEquipmentRows) do
        if cleared[other.role] then
            self.allocationSelectedEquipmentKeys[other.key] = nil
        end
    end
end

-- A tank that spreads only through a tool on its hitch (a slurry tanker's
-- dribble bar, TCEquipmentClass.needsTool), or a carrier (a power harrow,
-- TCEquipmentClass.canCarry), brings the implement hitched to it now, and
-- an implement mounted on a listed carrier brings the carrier, if that's
-- listed for the job too: it's one machine to the player.
function MenuContractor:selectAllocationTools(row)
    local vehicle = NetworkUtil.getObject(row.vehicleId)
    if vehicle == nil then
        return
    end
    local function selectRow(vehicleId, role)
        for _, other in ipairs(self.allocationEquipmentRows) do
            if other.vehicleId == vehicleId and other.role == role then
                self:clearAllocationRoleConflicts(role)
                self.allocationSelectedEquipmentKeys[other.key] = true
            end
        end
    end

    if vehicle.getAttachedImplements ~= nil and (row.role == "carrier" or TCEquipmentClass.needsTool(vehicle)) then
        for _, implement in ipairs(vehicle:getAttachedImplements()) do
            selectRow(NetworkUtil.getObjectId(implement.object), "implement")
        end
    end
    if row.role == "implement" and vehicle.getAttacherVehicle ~= nil then
        local attacher = vehicle:getAttacherVehicle()
        if attacher ~= nil then
            selectRow(NetworkUtil.getObjectId(attacher), "carrier")
        end
    end
end

function MenuContractor:updateAllocationEquipmentToggleButton()
    local row = self.allocationEquipmentRows[self.allocationHighlightedEquipmentIndex]
    local isSelected = row ~= nil and self.allocationSelectedEquipmentKeys[row.key] == true
    self.btnAllocateToggleEquipment.text = g_i18n:getText(isSelected and "tc_allocation_deselectEquipmentButton" or
        "tc_allocation_selectEquipmentButton")
    self:updateAllocationEquipmentPlate(row)
    self:setMenuButtonInfoDirty()
end

-- The highlighted machine's number plate, as vanilla's plate prints it
-- (sections spaced), or nil when it has none or is set to show none.
function MenuContractor.getVehiclePlateText(vehicle)
    local spec = vehicle ~= nil and vehicle.spec_licensePlates or nil
    local data = spec ~= nil and spec.licensePlateData or nil
    if data == nil or data.characters == nil or
            data.placementIndex == LicensePlateManager.PLACEMENT_OPTION.NONE then
        return nil
    end
    local plate = spec.licensePlates ~= nil and spec.licensePlates[1] or nil
    local text = nil
    if plate ~= nil and plate.data ~= nil and plate.data.getFormattedString ~= nil then
        text = plate.data:getFormattedString()
    end
    if text == nil then
        text = table.concat(data.characters, ""):gsub("_", "")
    end
    text = text:match("^%s*(.-)%s*$")
    if text == "" then
        return nil
    end
    return text
end

function MenuContractor:updateAllocationEquipmentPlate(row)
    if self.allocationEquipmentPlate == nil then
        return
    end
    local text = row ~= nil and MenuContractor.getVehiclePlateText(NetworkUtil.getObject(row.vehicleId)) or nil
    self.allocationEquipmentPlate:setText(text ~= nil and string.format(g_i18n:getText("tc_allocation_plate"), text) or "")
end

function MenuContractor:populateAllocationWorkerCell(index, cell)
    local row = self.allocationWorkerRows[index]
    if row == nil then
        return
    end
    setAllocationCheckBox(cell:getAttribute("checkBox"), self:isAllocationWorkerRowSelected(row))
    -- 216: an observer says so beside their name.
    local label = row.label
    if row.workerId ~= nil and table.hasElement(self.allocationObserverIds or {}, row.workerId) then
        label = string.format(g_i18n:getText("tc_allocation_observerName"), label)
    end
    cell:getAttribute("name"):setText(label)
end

-- A tractor size against the picked workers: good if the best of them on
-- it is rated at the job's required level (assignCrewRoles puts that one
-- on it), a warning if not (213: a size never blocks), plain info while
-- it's the player alone.
function MenuContractor:getAllocationTierTone(tier)
    local workerIds = self.allocationSelectedWorkerIds
    if #workerIds == 0 then
        return "info"
    end
    local staff = g_currentMission.TheContractor.Staff
    local farmId = g_currentMission:getFarmId()
    local job = self.allocatingJobId ~= nil and g_currentMission.TheContractor.Jobs:getJob(farmId, self.allocatingJobId)
        or nil
    local required = job ~= nil and job.requiredSkillLevel or 1
    for _, workerId in ipairs(workerIds) do
        local worker = staff:getWorker(farmId, workerId)
        if worker ~= nil and worker:getTierCapability(tier) >= required then
            return "good"
        end
    end
    return "warn"
end

function MenuContractor:populateAllocationEquipmentCell(index, cell)
    local row = self.allocationEquipmentRows[index]
    if row == nil then
        return
    end

    setAllocationCheckBox(cell:getAttribute("checkBox"), self.allocationSelectedEquipmentKeys[row.key] == true)
    cell:getAttribute("name"):setText(row.label)
    cell:getAttribute("kind"):setText(g_i18n:getText("tc_allocation_role_" .. row.role))
    local sizeChip, sizeChipText = cell:getAttribute("sizeChip"), cell:getAttribute("sizeChipText")
    if row.sizeTier == nil then
        setChip(sizeChip, sizeChipText, nil)
    else
        setChip(sizeChip, sizeChipText, g_i18n:getText("tc_allocation_size_" .. row.sizeTier),
            self:getAllocationTierTone(row.sizeTier))
    end
    -- 150: ADS won't let the picked worker drive it until it's serviced
    -- or repaired (the player can, so not while it's them alone). A machine still
    -- waiting for a parking space (062) gets no chip: allocating sends it to
    -- the shop for the player, and a worker's dispatch takes it from the
    -- queue.
    local vehicle = NetworkUtil.getObject(row.vehicleId)
    local isRefused = #self.allocationSelectedWorkerIds > 0 and vehicle ~= nil and TCADSWorkerRefusal.isRefused(vehicle)
    setChip(cell:getAttribute("availabilityChip"), cell:getAttribute("availabilityChipText"),
        isRefused and g_i18n:getText("tc_allocation_unavailable") or nil, "bad")
end

-- Selected vehicle ids, field equipment or (isHaulage) the haulage rig.
function MenuContractor:getSelectedAllocationEquipmentIds(isHaulage)
    local ids = {}
    for _, row in ipairs(self.allocationEquipmentRows) do
        if row.isHaulage == (isHaulage == true) and self.allocationSelectedEquipmentKeys[row.key] then
            table.insert(ids, row.vehicleId)
        end
    end
    return ids
end

-- Everything in the current picks that stops the allocation going
-- through, as a single player-facing line, or nil if it's good to go -
-- shared by the live warning and the Confirm pre-check (the server
-- re-validates regardless, see TheContractorAllocation:allocateJob).
-- Returns text, isBlocking (false = just a heads-up, e.g. an
-- under-qualified worker).
function MenuContractor:getAllocationProblem(job)
    local farmId = g_currentMission:getFarmId()
    local allocation = g_currentMission.TheContractor.Allocation
    local workerIds = self.allocationSelectedWorkerIds
    local equipmentIds = self:getSelectedAllocationEquipmentIds(false)
    local haulageIds = self:getSelectedAllocationEquipmentIds(true)
    local cropTitle = job:getCropTitle()
    local needsHaulageRig = job.includesHaulage and #workerIds > 0

    -- 256: an empty crew is the player only once they've said so.
    if self:isAllocationNobodyPicked() then
        return g_i18n:getText("tc_allocation_pickWho"), true
    end

    local crewError = TheContractorAllocation.getCrewShapeError(job, workerIds)
    if crewError ~= nil then
        return g_i18n:getText(crewError), true
    end

    local operatorId, haulerId, capability = allocation:assignCrewRoles(farmId, job, workerIds, equipmentIds,
        haulageIds)
    if capability == TheContractorAllocation.CAPABILITY.BLOCKED then
        return self:getCrewWeaknessText(job, operatorId, haulerId, equipmentIds, haulageIds), true
    end

    local missing = allocation:getMissingFromSelection(job, equipmentIds)
    if needsHaulageRig then
        for _, key in ipairs(allocation:getMissingHaulageFromSelection(job, haulageIds)) do
            table.insert(missing, key)
        end
    end
    if #missing > 0 then
        return string.format(g_i18n:getText("tc_allocation_selectWarning"),
            TCEquipmentClass.getMissingEquipmentText(missing, job:getTypeLabel(), cropTitle)), true
    end

    local filledHarvester, heldFillType = TheContractorAllocation.getFilledHarvester(equipmentIds)
    if filledHarvester ~= nil then
        return string.format(g_i18n:getText("tc_allocation_filledHarvesterWarning"), filledHarvester:getName(),
            g_fillTypeManager:getFillTypeTitleByIndex(heldFillType) or "?"), true
    end

    -- 150: ADS won't let a hired worker drive it until it's serviced or
    -- repaired.
    local refusedVehicle, holdStatus
    if operatorId ~= nil then
        refusedVehicle, holdStatus = TheContractorAllocation.getServiceRefusedVehicle(equipmentIds)
    end
    if refusedVehicle ~= nil then
        local key = holdStatus == TCJobSupplies.STATUS.NEEDS_REPAIR and "tc_allocation_needsRepairWarning" or
            "tc_allocation_needsServiceWarning"
        return string.format(g_i18n:getText(key), refusedVehicle:getName()), true
    end

    if capability == TheContractorAllocation.CAPABILITY.WARN then
        return self:getCrewWeaknessText(job, operatorId, haulerId, equipmentIds, haulageIds), false
    end
    return nil, false
end

-- 044: the allocation warning for a crew that's blocked or under-qualified,
-- naming who and what - a missing certificate first, else the weakest
-- rating that falls short ("Amy Hall: Planting 3, the job needs 6 - ...").
function MenuContractor:getCrewWeaknessText(job, operatorId, haulerId, equipmentIds, haulageIds)
    local farmId = g_currentMission:getFarmId()
    local staff = g_currentMission.TheContractor.Staff
    local allocation = g_currentMission.TheContractor.Allocation

    local crew = { { workerId = operatorId, equipmentIds = equipmentIds, isHauler = false } }
    if haulerId ~= nil then
        table.insert(crew, { workerId = haulerId, equipmentIds = haulageIds, isHauler = true })
    end

    local weakest = nil
    for _, member in ipairs(crew) do
        local worker = member.workerId ~= nil and staff:getWorker(farmId, member.workerId) or nil
        if worker ~= nil then
            -- 054: a missing certificate blocks before anything else.
            local missingCert = TheContractorAllocation.getMissingCertification(worker, job, member.isHauler)
            if missingCert ~= nil then
                return string.format(g_i18n:getText("tc_allocation_notCertifiedWarning"), worker.name,
                    TheContractorTraining.getCertName(missingCert))
            end
            local ratings = allocation:getWorkerJobRatings(worker, job, member.equipmentIds, member.isHauler)
            local rating, stat = TheContractorAllocation.getWeakestRating(ratings)
            if rating ~= nil and (weakest == nil or rating < weakest.rating) then
                weakest = { worker = worker, rating = rating, stat = stat }
            end
        end
    end

    if weakest == nil or weakest.rating >= job.requiredSkillLevel then
        return nil
    end

    local statText = TheContractorWorker.IS_SKILL[weakest.stat] and g_i18n:getText("tc_skill_" .. weakest.stat) or
        g_i18n:getText("tc_staff_tierTractor_" .. weakest.stat)
    return string.format(g_i18n:getText("tc_allocation_underqualifiedWarning"), weakest.worker.name, statText,
        weakest.rating, job.requiredSkillLevel)
end

-- 091: the allocation warning with the workshop note under it, if any.
local function withWorkshopNote(text, note)
    if note == nil then
        return text
    end
    return text .. "\n" .. note
end

-- Live capability preview (016 vs. 018's design decision) as the worker/
-- equipment selections change — re-run server-side on actual confirmation
-- too (TheContractorAllocation:allocateJob), this is purely an informational
-- heads-up so the player isn't surprised by the "blocked" outcome only after
-- clicking Confirm.
function MenuContractor:updateAllocationWarning()
    self:setMenuButtonInfoDirty()

    local farmId = g_currentMission:getFarmId()
    local job = g_currentMission.TheContractor.Jobs:getJob(farmId, self.allocatingJobId)
    if job == nil then
        self.allocationWarningText:setText("")
        return
    end
    -- 221: the picks change who'd operate and on what size of tractor.
    self:updateAllocationWorkerInfo(job)

    local allocation = g_currentMission.TheContractor.Allocation
    local cropTitle = job:getCropTitle()

    -- Equipment gaps first, most fundamental first: things the farm doesn't
    -- own at all, then things it owns that are busy elsewhere/in cooldown
    -- (so not listed in the picker), then what's wrong with the picks
    -- themselves (getAllocationProblem). The haulage rig (035) only counts
    -- once workers are picked for a haulage job - the player alone brings
    -- their own.
    local missingOwned, missingFree = allocation:getMissingEquipment(farmId, job)
    if self:isHaulageCrewPicked(job) then
        local haulageOwned, haulageFree = allocation:getMissingHaulageEquipment(farmId, job)
        for _, key in ipairs(haulageOwned) do
            table.insert(missingOwned, key)
        end
        for _, key in ipairs(haulageFree) do
            table.insert(missingFree, key)
        end
    end
    local missingBusy = {}
    for _, key in ipairs(missingFree) do
        if not table.hasElement(missingOwned, key) then
            table.insert(missingBusy, key)
        end
    end

    local lines = {}
    if #missingOwned > 0 then
        table.insert(lines, string.format(g_i18n:getText("tc_allocation_notOwnedWarning"),
            TCEquipmentClass.getMissingEquipmentText(missingOwned, job:getTypeLabel(), cropTitle)))
    end
    if #missingBusy > 0 then
        table.insert(lines, string.format(g_i18n:getText("tc_allocation_busyWarning"),
            TCEquipmentClass.getMissingEquipmentText(missingBusy, job:getTypeLabel(), cropTitle)))
        -- Which machines those are and what each is doing. Only a few: the
        -- warning has a fixed number of lines.
        local machineTexts = {}
        for _, entry in ipairs(allocation:getBusyMachines(farmId, job, missingBusy, self:isHaulageCrewPicked(job))) do
            if #machineTexts == MAX_BUSY_MACHINES_SHOWN then
                table.insert(machineTexts, "...")
                break
            end
            table.insert(machineTexts, TheContractorAllocation.getBusyMachineText(farmId, entry))
        end
        if #machineTexts > 0 then
            table.insert(lines, table.concat(machineTexts, ", "))
        end
    end
    if #lines > 0 then
        self.allocationWarningText:setText(table.concat(lines, "\n"))
        self.allocationWarningText:setTextColor(1, 0.25, 0.25, 1)
        return
    end

    -- Supplies (032): the picked equipment needs something the farm has
    -- none of - allowed (stock may arrive before the job starts), but the
    -- job will sit on hold until it does. Not said with the autoRefill
    -- setting off: the player fills the tanks, from wherever they like.
    -- Nor when the picked equipment's tanks already hold what it needs
    -- (seed left in the hopper): the job starts on that.
    local selectedVehicles = {}
    for _, vehicleId in ipairs(self:getSelectedAllocationEquipmentIds(false)) do
        local vehicle = NetworkUtil.getObject(vehicleId)
        if vehicle ~= nil then
            table.insert(selectedVehicles, vehicle)
        end
    end
    local supplyEntries, anySupplyInStock = getSupplyStock(job, selectedVehicles)

    -- 091: anyone picked who works in the ADS workshop leaves it for the
    -- job. A note under whatever else is said.
    local workshopNote = self:getAllocationWorkshopNote(farmId)

    local problem = self:getAllocationProblem(job)
    if problem ~= nil then
        self.allocationWarningText:setText(withWorkshopNote(problem, workshopNote))
        self.allocationWarningText:setTextColor(1, 0.75, 0.25, 1)
    elseif #supplyEntries > 0 and not anySupplyInStock and TCJobSupplies.isAutoRefillOn() and
        not TCJobSupplies.areTanksFilled(TheContractorJobGeneration.JOB_TYPES[job.jobType], selectedVehicles, job) then
        self.allocationWarningText:setText(withWorkshopNote(string.format(
            g_i18n:getText("tc_allocation_noSuppliesWarning"), joinSupplyTitles(supplyEntries)), workshopNote))
        self.allocationWarningText:setTextColor(1, 0.75, 0.25, 1)
    elseif job.includesHaulage and #self.allocationSelectedWorkerIds == 0 then
        -- Player alone on a haulage job: they're doing the carting - the
        -- crop, or (067) the straw bales.
        self.allocationWarningText:setText(string.format(g_i18n:getText(self:getHaulYourselfKey(job)),
            job.deliveryStationName or "?"))
        self.allocationWarningText:setTextColor(1, 1, 1, 1)
    elseif #self.allocationSelectedWorkerIds == 0 and TCHaulage.isCustomerCropJob(job) then
        -- Player alone on a harvest without haulage: the crop's the
        -- customer's, taken off their combine (TCHaulage's unloading lock).
        self.allocationWarningText:setText(g_i18n:getText("tc_allocation_customerCrop"))
        self.allocationWarningText:setTextColor(1, 1, 1, 1)
    elseif workshopNote ~= nil then
        self.allocationWarningText:setText(workshopNote)
        self.allocationWarningText:setTextColor(1, 1, 1, 1)
    else
        self.allocationWarningText:setText("")
    end
end

-- 091: one line per picked worker ticked into the ADS workshop, or nil.
function MenuContractor:getAllocationWorkshopNote(farmId)
    if not TCADSWorkshop.isActive() then
        return nil
    end
    local staff = g_currentMission.TheContractor.Staff
    local lines = {}
    -- 216: an observer leaves it too.
    local workerIds = {}
    for _, workerId in ipairs(self.allocationSelectedWorkerIds) do
        table.insert(workerIds, workerId)
    end
    for _, workerId in ipairs(self.allocationObserverIds or {}) do
        table.insert(workerIds, workerId)
    end
    for _, workerId in ipairs(workerIds) do
        local worker = staff:getWorker(farmId, workerId)
        if worker ~= nil and worker.workshopRole ~= nil then
            local roleName = string.lower(TheContractorWorkshop.getRoleName(worker.workshopRole))
            table.insert(lines, string.format(g_i18n:getText("tc_allocation_workshopNote"), worker.name, roleName,
                roleName))
        end
    end
    return #lines > 0 and table.concat(lines, "\n") or nil
end

-- What the player is told they'll be carting on a haulage job they do
-- themselves: the crop (035), the straw they bale, or (straw delivery)
-- bales already lying there (067).
function MenuContractor:getHaulYourselfKey(job)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[job.jobType]
    -- 126: a farmer's trailer load.
    if job.yardHaul ~= nil then
        return "tc_allocation_sellLoadYourself"
    elseif job.yardPallets ~= nil then
        -- 237: a farmer's pallets.
        return "tc_allocation_sellPalletsYourself"
    elseif jobDef ~= nil and jobDef.deliveryOnly then
        return "tc_allocation_deliverStrawYourself"
    elseif jobDef ~= nil and jobDef.deliversBales then
        return "tc_allocation_baleAndDeliverYourself"
    end
    return "tc_allocation_haulYourself"
end

-- Validates locally (friendly pre-check, same "server re-validates
-- regardless" caveat as onClickHireWorker) that the required equipment
-- categories are covered before sending the request — the server is still
-- the sole authority on freedom/capability (the MP double-booking race
-- point).
function MenuContractor:onClickConfirmAllocation()
    local farmId = g_currentMission:getFarmId()
    local job = g_currentMission.TheContractor.Jobs:getJob(farmId, self.allocatingJobId)
    if job == nil then
        return
    end

    local problem, isBlocking = self:getAllocationProblem(job)
    if problem ~= nil and isBlocking then
        InfoDialog.show(problem)
        return
    end

    local workerIds = self.allocationSelectedWorkerIds
    local equipmentIds = self:getSelectedAllocationEquipmentIds(false)
    local haulageIds = {}
    if job.includesHaulage and #workerIds > 0 then
        haulageIds = self:getSelectedAllocationEquipmentIds(true)
    end

    if #workerIds == 2 then
        self:pickCrewRoles(job, workerIds, equipmentIds, haulageIds, function(orderedIds)
            self:sendAllocation(job, orderedIds, equipmentIds, haulageIds, true)
        end)
        return
    end
    self:sendAllocation(job, workerIds, equipmentIds, haulageIds, false)
end

-- Harvest & haul (035): who harvests and who hauls. assignCrewRoles' pick
-- is the default, but the player can swap them round (to bring on a
-- weaker harvester, say) unless the swap leaves someone unable to do their
-- part, in which case there's nothing to ask. The dialog's text follows
-- the highlighted option (as pickOverheadLevel's does), with any
-- under-qualified warning for that way round. onPicked gets the worker ids,
-- operator first; Back leaves the allocation panel open.
function MenuContractor:pickCrewRoles(job, workerIds, equipmentIds, haulageIds, onPicked)
    local farmId = g_currentMission:getFarmId()
    local allocation = g_currentMission.TheContractor.Allocation
    local staff = g_currentMission.TheContractor.Staff

    local operatorId, haulerId = allocation:assignCrewRoles(farmId, job, workerIds, equipmentIds, haulageIds)
    local pairings = { { operatorId, haulerId } }
    local _, _, swappedCapability = allocation:assignCrewRoles(farmId, job, { haulerId, operatorId }, equipmentIds,
        haulageIds, true)
    if swappedCapability ~= TheContractorAllocation.CAPABILITY.BLOCKED then
        table.insert(pairings, { haulerId, operatorId })
    end
    if #pairings == 1 then
        onPicked(pairings[1])
        return
    end

    local options = {}
    local texts = {}
    for i, pairing in ipairs(pairings) do
        local operator = staff:getWorker(farmId, pairing[1])
        local hauler = staff:getWorker(farmId, pairing[2])
        if operator == nil or hauler == nil then
            return
        end
        local label = string.format(g_i18n:getText("tc_allocation_crewRolesOption"), operator.name, hauler.name)
        if i == 1 then
            label = string.format(g_i18n:getText("tc_allocation_crewRolesRecommended"), label)
        end
        options[i] = label
        local detail = self:getCrewWeaknessText(job, pairing[1], pairing[2], equipmentIds, haulageIds) or
            g_i18n:getText("tc_allocation_crewRolesQualified")
        texts[i] = g_i18n:getText("tc_allocation_crewRolesPrompt") .. "\n\n" .. detail
    end

    local dialog = OptionDialog.INSTANCE
    local optionElement = dialog ~= nil and dialog.optionElement or nil
    local previousCallback = optionElement ~= nil and optionElement.onClickCallback or nil
    if optionElement ~= nil then
        optionElement.onClickCallback = function(_, state)
            if texts[state] ~= nil then
                dialog:setText(texts[state])
            end
        end
    end

    local jobId = job.id
    OptionDialog.show(function(index)
        if optionElement ~= nil then
            optionElement.onClickCallback = previousCallback
        end
        -- Still allocating the same job: the panel could have closed meanwhile.
        if pairings[index] == nil or self.allocatingJobId ~= jobId then
            return
        end
        onPicked(pairings[index])
    end, texts[1], g_i18n:getText("tc_allocation_crewRolesTitle"), options)
end

function MenuContractor:sendAllocation(job, workerIds, equipmentIds, haulageIds, fixedRoles)
    local farmId = g_currentMission:getFarmId()
    g_client:getServerConnection():sendEvent(TCAllocateJobEvent.new(farmId, job.id, workerIds, equipmentIds,
        haulageIds, fixedRoles, self.allocationObserverIds or {}))

    self.allocatingJobId = nil
    -- Already applied on the host; a remote client redraws when the
    -- server's answer lands (onDataUpdated).
    self:refreshJobsState(farmId, g_currentMission.TheContractor.Jobs)
    self:focusJobsList()
end

-- 216: Job details' Observers: an OptionDialog of who can be taken off
-- and who can be sent (with their ratings on the job), one change a pick,
-- sent to the server as the job's new list (TCSetObserversEvent).
function MenuContractor:pickJobObservers(job)
    if not TheContractorObservers.canChangeObservers(job) then
        return
    end
    local staff = g_currentMission.TheContractor.Staff
    local current = job:getObserverIds()
    local choices = {}
    local options = {}
    for _, workerId in ipairs(current) do
        local worker = staff:getWorker(job.farmId, workerId)
        local name = worker ~= nil and TheContractorStaff.getListName(worker) or g_i18n:getText("tc_calendar_formerWorker")
        table.insert(choices, { remove = workerId })
        table.insert(options, string.format(g_i18n:getText("tc_observers_removeOption"), name))
    end
    if #current < TheContractorObservers.MAX_OBSERVERS then
        for _, worker in ipairs(TheContractorObservers.getEligibleWorkers(job.farmId, job, job:getWorkerIds(), current)) do
            if not table.hasElement(current, worker.id) then
                table.insert(choices, { add = worker.id })
                table.insert(options, string.format(g_i18n:getText("tc_observers_addOption"),
                    TheContractorStaff.getListName(worker),
                    self:getObserverRatingsText(worker, job, job.assignedEquipmentIds)))
            end
        end
    end
    if #choices == 0 then
        return
    end

    local farmId, jobId = job.farmId, job.id
    OptionDialog.show(function(index)
        local choice = choices[index]
        if choice == nil then
            return
        end
        local ids = {}
        for _, workerId in ipairs(current) do
            if workerId ~= choice.remove then
                table.insert(ids, workerId)
            end
        end
        if choice.add ~= nil then
            table.insert(ids, choice.add)
        end
        g_client:getServerConnection():sendEvent(TCSetObserversEvent.new(farmId, jobId, ids))
    end, string.format(g_i18n:getText(job:isPlayerDriven() and "tc_observers_promptPlayer" or "tc_observers_prompt"),
        TheContractorObservers.MAX_OBSERVERS),
        g_i18n:getText("tc_observers_title"), options)
end

-- The highlighted job's details in the right-hand panel: what the list's
-- row has no room for. Allocation (018) is always closed by the time this
-- runs (see refreshJobsState); this mirrors that back onto the two
-- containers that swap places inside jobsDetailsBox.
function MenuContractor:updateJobDetails()
    local job = self:getSelectedJob()

    self.jobsDetailsBox:setVisible(job ~= nil)
    self.allocationContainer:setVisible(false)
    self.jobsDetailContainer:setVisible(job ~= nil)
    self:setMenuButtonInfoDirty()

    if job == nil then
        return
    end

    self.jobsDetailTitle:setText(job:getDisplayTitle())
    self.jobsLabelPrice:setText(g_i18n:getText("tc_jobDetails_price"))
    self.jobsLabelDue:setText(g_i18n:getText("tc_jobDetails_due"))
    -- 271, 272: a farmer's machines to move, on rows of their own.
    local machineRows = job.transport ~= nil and TheContractorTransport.getRows(job) or {}
    for i = 1, 2 do
        local row = machineRows[i]
        self["jobsRowMachine" .. i]:setVisible(row ~= nil)
        if row ~= nil then
            self["jobsLabelMachine" .. i]:setText(g_i18n:getText(row.labelKey))
            self["jobsDetailMachine" .. i]:setText(row.value)
        end
    end
    -- 141: an auction to go to has its own rows (165: the show its own).
    if job.auctionId ~= nil then
        if TCAuctionAttendance.getJobKind(job) == "show" then
            self:updateAttendShowDetails(job)
        else
            self:updateAttendAuctionDetails(job)
        end
        return
    end

    local placeKey = "tc_jobDetails_field"
    if job:isWorkshop() then
        placeKey = "tc_jobDetails_machine"
    elseif job:isYardJob() then
        -- 124, 126: a farmer's yard.
        placeKey = "tc_jobDetails_place"
    end
    self.jobsLabelPlace:setText(g_i18n:getText(placeKey))
    self.jobsDetailPlace:setText(job:getLocationText())

    -- Who's on it once it's allocated, who it needs until then; a workshop
    -- job's work instead (100).
    if job:isWorkshop() then
        self.jobsLabelCrew:setText(g_i18n:getText("tc_repair_detailWork"))
        self.jobsDetailCrew:setText(MenuContractor.getWorkshopWorkText(job))
    elseif job:isPostedOut() then
        -- 204: who's doing it, or how the post's going.
        self.jobsLabelCrew:setText(g_i18n:getText("tc_postJob_detailContractor"))
        self.jobsDetailCrew:setText(MenuContractor.getPostingContractorText(job))
    elseif TheContractorBaleSales.isCollectJob(job) then
        -- 279: bales to fetch have no crew, but maybe the farmer's telehandler.
        self.jobsLabelCrew:setText(g_i18n:getText("tc_yardBales_kitLabel"))
        self.jobsDetailCrew:setText(MenuContractor.getFarmerKitText(
            TheContractorYardBales.hasKit(job.yardDelivery), job:getCustomerName()))
    elseif job.state == TheContractorJob.STATE.ACCEPTED then
        self.jobsLabelCrew:setText(g_i18n:getText("tc_jobDetails_sectionCrew"))
        self.jobsDetailCrew:setText(self:getJobCrewText(job))
    else
        self.jobsLabelCrew:setText(g_i18n:getText("tc_jobDetails_sectionCrew"))
        self.jobsDetailCrew:setText(self:getCompletedJobCrewText(job))
    end

    -- 221: the skill it expects.
    local skillText, haulSkillText = MenuContractor.getExpectedSkillTexts(job)
    -- 272: with two machines there's no room for it (the player does it
    -- themselves, and Job details has it).
    self.jobsRowSkill:setVisible(skillText ~= nil and machineRows[2] == nil)
    setChip(self.jobsDetailSkillChip, self.jobsDetailSkillChipText, skillText, "info")
    setChip(self.jobsDetailHaulSkillChip, self.jobsDetailHaulSkillChipText, haulSkillText, "info")

    self.jobsDetailPrice:setText(MenuContractor.getJobPriceText(job))

    -- 132: a future harvest's ready day.
    local readyDay = job:getFutureReadyDay()
    self.jobsRowReady:setVisible(readyDay ~= nil)
    self.jobsDetailReady:setText(readyDay ~= nil and formatMonotonicDay(readyDay) or "")
    self.jobsDetailDue:setText(formatDueWithDaysLeft(job))
    self.jobsDetailRows:invalidateLayout()

    self:updateJobNote(job)
end

-- 141: the auction to go to: where, how many lots (once they're out), who's
-- holding it, the day, and the sale's hours.
function MenuContractor:updateAttendAuctionDetails(job)
    self.jobsLabelPlace:setText(g_i18n:getText("tc_jobDetails_field"))
    self.jobsDetailPlace:setText(job:getLocationText())

    self.jobsLabelCrew:setText(g_i18n:getText("tc_attendAuction_detailLots"))
    local lotCount = TCAuctionAttendance.getLotCount(job)
    if lotCount ~= nil then
        self.jobsDetailCrew:setText(string.format(g_i18n:getText("tc_attendAuction_lotCount"), lotCount))
    else
        self.jobsDetailCrew:setText(g_i18n:getText("tc_attendAuction_lotsNotOut"))
    end

    self.jobsLabelPrice:setText(g_i18n:getText("tc_attendAuction_detailHost"))
    self.jobsDetailPrice:setText(job:getCustomerName() or "-")

    self.jobsRowReady:setVisible(false)
    self.jobsRowSkill:setVisible(false)
    self.jobsLabelDue:setText(g_i18n:getText("tc_attendAuction_detailSaleDay"))
    self.jobsDetailDue:setText(formatDueWithDaysLeft(job))
    self.jobsDetailRows:invalidateLayout()

    local closeHours = TheContractorAuctionSite.CLOSE_HOURS
    self.jobsDetailNote:setText(string.format(g_i18n:getText("tc_attendAuction_note"), TheContractorAuctions.SALE_HOUR,
        closeHours[1], closeHours[2]))
end

-- 165: the show to go to: where, who's holding it, the day and its
-- timetable.
function MenuContractor:updateAttendShowDetails(job)
    self.jobsLabelPlace:setText(g_i18n:getText("tc_jobDetails_field"))
    self.jobsDetailPlace:setText(job:getLocationText())

    self.jobsLabelCrew:setText(g_i18n:getText("tc_attendShow_detailGates"))
    self.jobsDetailCrew:setText(string.format(g_i18n:getText("tc_attendShow_gates"), TheContractorShow.START_HOUR,
        TheContractorShow.END_HOUR))

    self.jobsLabelPrice:setText(g_i18n:getText("tc_attendAuction_detailHost"))
    self.jobsDetailPrice:setText(job:getCustomerName() or "-")

    self.jobsRowReady:setVisible(false)
    self.jobsRowSkill:setVisible(false)
    self.jobsLabelDue:setText(g_i18n:getText("tc_attendShow_detailShowDay"))
    self.jobsDetailDue:setText(formatDueWithDaysLeft(job))
    self.jobsDetailRows:invalidateLayout()

    local T = TheContractorShow.TIMETABLE
    self.jobsDetailNote:setText(string.format(g_i18n:getText("tc_attendShow_note"), T[2].hour, T[3].hour,
        T[3].toHour, T[4].hour))
end

-- 203: "Green Acres (your own field)", who an own-field job is for.
function MenuContractor.getOwnFieldText(farmId)
    local farm = g_farmManager:getFarmById(farmId)
    return string.format(g_i18n:getText("tc_ownJob_customer"), farm ~= nil and farm.name or tostring(farmId))
end

-- Why there's no Allocate yet (132), and a harvest & haul's selling point
-- (035) with how much has gone in while the player is doing the carting.
-- 203: what the farm's own field is.
function MenuContractor:updateJobNote(job)
    local notes = {}
    local postingNote = MenuContractor.getPostingNote(job)
    if postingNote ~= nil then
        -- 204: a post's own say, in place of the own-field note.
        table.insert(notes, postingNote)
    elseif job:isOwnField() then
        table.insert(notes, g_i18n:getText("tc_ownJob_note"))
    end
    local readyDay = job.state == TheContractorJob.STATE.ACCEPTED and job:getFutureReadyDay() or nil
    if readyDay ~= nil then
        table.insert(notes, string.format(g_i18n:getText("tc_calendar_readyNote"), formatMonotonicDay(readyDay)))
    end
    if not job.includesHaulage or job.deliveryStationName == nil then
        -- No delivery to mention.
    elseif job:needsPlayerDelivery() and job.requiredLiters > 0 and
            (job.state == TheContractorJob.STATE.ALLOCATED or job.state == TheContractorJob.STATE.IN_PROGRESS) then
        table.insert(notes, string.format(g_i18n:getText("tc_calendar_deliveryProgressNote"),
            job.deliveryStationName, math.floor(100 * job.deliveredLiters / job.requiredLiters)))
    else
        table.insert(notes, string.format(g_i18n:getText("tc_calendar_deliveryNote"), job.deliveryStationName))
    end
    -- 152: the lot, and the time it has to be done by.
    if job.lotInspection ~= nil and not job:isTerminal() then
        table.insert(notes, string.format(g_i18n:getText("tc_lotInspection_note"), TCLotInspections.getDetailText(job)))
    end
    -- 279: what fetching the farm's own bales is about.
    if TheContractorBaleSales.isCollectJob(job) and not job:isTerminal() then
        table.insert(notes, string.format(g_i18n:getText("tc_collectBales_note"), job.yardDelivery.baleCount or 0,
            g_i18n:getText("tc_yardBales_fill_" .. tostring(job.yardDelivery.fillTypeName))))
    end
    self.jobsDetailNote:setText(table.concat(notes, " "))
end

function MenuContractor:onClickAcceptJob()
    -- A fixed-price job (214): 116's favour whose machine has gone says so.
    local job = self:getSelectedInboxJob()
    if not self:checkCanPrice(job) then
        return
    end
    self:respondToSelectedInboxJob(true)
end

function MenuContractor:onClickDeclineJob()
    self:respondToSelectedInboxJob(false)
end

-- Whether an offer can be taken on or quoted for now, or (false) says why
-- not: something in the way (a workshop job's machine gone), or (102) a
-- workshop job not yet inspected, which says what to do first.
function MenuContractor:checkCanPrice(job)
    if job == nil then
        return false
    end
    local problem = TheContractorJobs.getAcceptProblem(job)
    if problem ~= nil then
        InfoDialog.show(problem)
        return false
    end
    if job:isWorkshop() and not TheContractorRepairContracts.isFavourJob(job) and
            not TheContractorRepairContracts.isReadyToQuote(job) then
        InfoDialog.show(MenuContractor.getWorkshopPendingText(job))
        return false
    end
    return true
end

-- 214: a price of the player's own for the selected offer (the Quote
-- dialog).
function MenuContractor:onClickQuote()
    local job = self:getSelectedInboxJob()
    if not TheContractorQuotes.isQuotable(job) or not self:checkCanPrice(job) then
        return
    end
    TCQuoteDialog.show(job, function(target, jobId)
        target:onQuoteSent(jobId)
    end, self)
end

-- The customer's answer comes back as the job's state (accepted or
-- declined), at once on the host and a moment later on a remote client, so
-- the menu watches for it (onDataUpdated, checkPendingQuote).
function MenuContractor:onQuoteSent(jobId)
    self.pendingQuoteJobId = jobId
    self.selectedInboxJobId = nil
    self:checkPendingQuote()
    self:refreshInboxState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Jobs)
end

function MenuContractor:checkPendingQuote()
    local jobId = self.pendingQuoteJobId
    if jobId == nil then
        return
    end
    local job = g_currentMission.TheContractor.Jobs:getJob(g_currentMission:getFarmId(), jobId)
    if job == nil then
        self.pendingQuoteJobId = nil
    elseif job.state == TheContractorJob.STATE.ACCEPTED then
        self.pendingQuoteJobId = nil
        self:showJobAcceptedNotification(job)
    elseif job.state == TheContractorJob.STATE.DECLINED then
        self.pendingQuoteJobId = nil
        self:showJobRejectedNotification(job)
    end
end

function MenuContractor:respondToSelectedInboxJob(accept)
    local job = self:getSelectedInboxJob()
    if job == nil then
        return
    end

    local farmId = g_currentMission:getFarmId()
    local jobId = job.id
    if accept then
        self.pendingAcceptJobId = jobId
    end
    g_client:getServerConnection():sendEvent(TCRespondToJobOfferEvent.new(farmId, jobId, accept))

    -- On the host the transition has already happened by now. On a remote
    -- client it lands with TCJobStateChangedEvent, and the menu redraws
    -- then (onDataUpdated), when the pending accept is answered too.
    self.selectedInboxJobId = nil
    self:refreshInboxState(farmId, g_currentMission.TheContractor.Jobs)
    self:checkPendingAccept()
end

-- An accept this player sent, answered once the offer's no longer open.
function MenuContractor:checkPendingAccept()
    local jobId = self.pendingAcceptJobId
    if jobId == nil then
        return
    end
    local job = g_currentMission.TheContractor.Jobs:getJob(g_currentMission:getFarmId(), jobId)
    if job ~= nil and job.state == TheContractorJob.STATE.OFFERED then
        return
    end
    self.pendingAcceptJobId = nil
    if job ~= nil and job.state == TheContractorJob.STATE.ACCEPTED then
        self:showJobAcceptedNotification(job)
    end
end

-- Same "job just landed in accepted" notice whether it got there via a
-- plain accept (above) or a quote the customer agreed to (214) — the
-- actual can't-miss-it confirmation (mirrors FS25_RedTape's InfoDialog.show
-- usage for one-button confirmations).
function MenuContractor:showJobAcceptedNotification(job)
    -- 100: a workshop job is the machine, not a field.
    if TheContractorRepairContracts.isFavourJob(job) then
        InfoDialog.show(string.format(g_i18n:getText("tc_favour_acceptedInfo"), job:getCustomerName() or "?",
            TheContractorFarmerFavours.getPartText(job), job:getLocationText(),
            g_i18n:formatMoney(job:getPrice(), 0, true, true)))
        return
    elseif TheContractorRepairContracts.isBreakdownJob(job) then
        InfoDialog.show(string.format(g_i18n:getText("tc_breakdown_acceptedInfo"), job:getDisplayTitle(),
            g_i18n:formatMoney(job:getPrice(), 0, true, true), job:getLocationText()))
        return
    end
    if job:isWorkshop() then
        local key = job.workshop.kind == "maintenance" and "tc_repair_acceptedInfo_maintenance" or
            "tc_repair_acceptedInfo"
        InfoDialog.show(string.format(g_i18n:getText(key), job:getDisplayTitle(),
            g_i18n:formatMoney(job:getPrice(), 0, true, true)))
        return
    end
    local fieldLabel = job:getLocationText()

    InfoDialog.show(string.format(g_i18n:getText("tc_inbox_jobAcceptedInfo"),
        job:getTypeText(), fieldLabel, g_i18n:formatMoney(job:getPrice(), 0, true, true)))
end

-- Counterpart to showJobAcceptedNotification for the other outcome of a
-- quote (214) — the customer turning it down. A plain Decline click doesn't
-- get one since that's the player's own deliberate action, not a surprise
-- result.
function MenuContractor:showJobRejectedNotification(job)
    if job:isWorkshop() then
        InfoDialog.show(string.format(g_i18n:getText("tc_repair_rejectedInfo"), job:getDisplayTitle()))
        return
    end
    local fieldLabel = job:getLocationText()

    InfoDialog.show(string.format(g_i18n:getText("tc_inbox_jobRejectedInfo"),
        job:getTypeText(), fieldLabel))
end

-- Active-ad status line. Purchase gating lives in TCAdvertisingDialog now
-- (027), so there's no button state to update here.
-- Finances (049) -----------------------------------------------------------

local function formatMoney(amount)
    return g_i18n:formatMoney(amount, 0, true, true)
end

-- The Finances list's views, in financesViewSelector's order.
MenuContractor.FINANCES_VIEWS = { "invoices", "history", "overheads", "leases" }
MenuContractor.FINANCES_VIEW_STATES = { invoices = 1, history = 2, overheads = 3, leases = 4 }

-- Rebuilds the invoice list (keeping the highlighted invoice if it's still
-- listed, otherwise picking the first, like refreshCompletedJobsState) and
-- the cash-flow and year-to-date cards.
function MenuContractor:refreshFinancesState(farmId, finances)
    self.financesContent:setVisible(true)

    self.financesViewSelector:setTexts({ g_i18n:getText("tc_finances_viewInvoices"),
        g_i18n:getText("tc_finances_viewHistory"), g_i18n:getText("tc_finances_viewOverheads"),
        g_i18n:getText("tc_finances_viewLeases") })
    self.financesViewSelector:setState(MenuContractor.FINANCES_VIEW_STATES[self.financesView] or 1)

    self:refreshCashFlowState(farmId, finances)
    self:refreshFinanceYearState(farmId, finances)

    -- 051: the list and the top-right panel follow the view.
    local isLeases = self.financesView == "leases"
    self.financesLeaseContainer:setVisible(isLeases)
    self.financesLeaseRows:setVisible(isLeases)
    if isLeases then
        self.financesListContainer:setVisible(false)
        self.financesInvoiceRows:setVisible(false)
        self.financesInvoiceEmptyText:setVisible(false)
        self.financesOverheadContainer:setVisible(false)
        self.financesOverheadRows:setVisible(false)
        self:refreshLeasesState(farmId)
        return
    end
    if self.financesView == "overheads" then
        self.financesListContainer:setVisible(false)
        self.financesListEmptyText:setVisible(false)
        self.financesInvoiceRows:setVisible(false)
        self.financesInvoiceEmptyText:setVisible(false)
        self:refreshOverheadsState(farmId, g_currentMission.TheContractor.Overheads)
        return
    end
    self.financesOverheadContainer:setVisible(false)
    self.financesOverheadRows:setVisible(false)

    -- The history lists paid and written-off invoices, by when they settled.
    local isHistory = self.financesView == "history"
    self.invoiceList = isHistory and finances:getSettledInvoices(farmId) or finances:getOpenInvoices(farmId)
    self.financesInvoiceDateHeader:setText(g_i18n:getText(isHistory and "tc_finances_columnSettled" or
        "tc_finances_columnDue"))
    self.financesListEmptyText:setText(g_i18n:getText(isHistory and "tc_finances_noInvoiceHistory" or
        "tc_finances_noInvoices"))
    self.financesInvoiceTable:reloadData()

    local hasInvoices = #self.invoiceList > 0
    self.financesListContainer:setVisible(hasInvoices)
    self.financesListEmptyText:setVisible(not hasInvoices)

    local selectedIndex = nil
    for i, invoice in ipairs(self.invoiceList) do
        if invoice.id == self.selectedInvoiceId then
            selectedIndex = i
        end
    end
    if hasInvoices then
        selectedIndex = selectedIndex or 1
        self.financesInvoiceTable:setSelectedIndex(selectedIndex)
        self.selectedInvoiceId = self.invoiceList[selectedIndex].id
    else
        self.selectedInvoiceId = nil
    end
    self:updateInvoiceDetails()
end

function MenuContractor:onClickFinancesView()
    self.financesView = MenuContractor.FINANCES_VIEWS[self.financesViewSelector:getState()] or "invoices"
    self.selectedInvoiceId = nil
    self:refreshFinancesState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Finances)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:refreshCashFlowState(farmId, finances)
    local farm = g_farmManager:getFarmById(farmId)
    self.financesBalance:setText(farm ~= nil and formatMoney(farm:getBalance()) or "-")
    self.financesOutstanding:setText(formatMoney(finances:getTotal(farmId, TheContractorFinances.STATUS.OUTSTANDING)))
    -- 053: an invoice being pursued is still overdue.
    self.financesOverdue:setText(formatMoney(finances:getTotal(farmId, TheContractorFinances.STATUS.OVERDUE) +
        finances:getTotal(farmId, TheContractorFinances.STATUS.PURSUING)))
    local staff = g_currentMission.TheContractor.Staff
    self.financesSalaryBill:setText(string.format(g_i18n:getText("tc_finances_salaryBillWithPension"),
        formatMoney(staff:getWageBill(farmId)), formatMoney(staff:getPensionCost(farmId))))

    for i, row in ipairs(finances:getForecast(farmId)) do
        local month = TCCalendar.formatMonth(row.periodIndex)
        self["financesForecastLabel" .. i]:setText(i == 1 and
            string.format(g_i18n:getText("tc_finances_forecastThisMonth"), month) or month)
        self["financesForecastValue" .. i]:setText(string.format(g_i18n:getText("tc_finances_forecastLine"),
            formatMoney(row.income), formatMoney(row.wages), formatMoney(row.overheads),
            formatMoney(row.income - row.wages - row.overheads)))
    end

    self.financesCashFlowRows:invalidateLayout()
end

function MenuContractor:refreshFinanceYearState(farmId, finances)
    local stats = finances:getYearStats(farmId)
    self.financesYearTitle:setText(string.format(g_i18n:getText("tc_finances_yearHeading"), stats.year))
    self.financesYearInvoiced:setText(formatMoney(stats.invoiced))
    -- 073: good news refunds share the received row.
    local receivedText = formatMoney(stats.received)
    if (stats.goodNews or 0) > 0 then
        receivedText = string.format(g_i18n:getText("tc_finances_receivedWithGoodNews"), receivedText,
            formatMoney(stats.goodNews))
    end
    self.financesYearReceived:setText(receivedText)
    self.financesYearWrittenOff:setText(formatMoney(stats.writtenOff))
    -- 054: training courses share the wages row, for the same reason as below.
    self.financesYearWages:setText(formatMoney(stats.wages + (stats.training or 0)))
    -- 075: tipping fees share the overheads row.
    self.financesYearOverheads:setText(formatMoney((stats.overheads or 0) + (stats.disposal or 0)))
    -- 053/055: solicitors' fees and H&S fines share the claims row - there's
    -- no room for another.
    -- 070: as is what insurers paid back.
    local claimsText = formatMoney((stats.claims or 0) + (stats.legal or 0) + (stats.fines or 0))
    if (stats.insurancePayouts or 0) > 0 then
        claimsText = string.format(g_i18n:getText("tc_finances_claimsWithPayouts"), claimsText,
            formatMoney(stats.insurancePayouts))
    end
    self.financesYearClaims:setText(claimsText)

    self.financesYearRows:invalidateLayout()
end

function MenuContractor:getSelectedInvoice()
    for _, invoice in ipairs(self.invoiceList) do
        if invoice.id == self.selectedInvoiceId then
            return invoice
        end
    end
    return nil
end

function MenuContractor:populateInvoiceCell(index, cell)
    local invoice = self.invoiceList[index]
    if invoice == nil then
        return
    end

    local job = g_currentMission.TheContractor.Jobs:getJob(invoice.farmId, invoice.jobId)
    cell:getAttribute("job"):setText(job ~= nil and job:getListTitle() or "-")
    cell:getAttribute("field"):setText(job ~= nil and job:getListFieldText() or "-")
    cell:getAttribute("amount"):setText(formatMoney(invoice.amount))
    cell:getAttribute("due"):setText(TCCalendar.formatDayShort(invoice.settledDay or invoice.dueDay))
    setChip(cell:getAttribute("statusChip"), cell:getAttribute("statusChipText"),
        g_i18n:getText("tc_finances_status_" .. invoice.status), INVOICE_STATUS_TONES[invoice.status])
end

-- A paid invoice's timeliness chip: on time, or how many months late
-- (part months round up). Nil for anything else.
local function getInvoiceTimeliness(invoice)
    if invoice.status ~= TheContractorFinances.STATUS.PAID or invoice.settledDay == nil then
        return nil
    end
    local daysLate = invoice.settledDay - invoice.dueDay
    if daysLate <= 0 then
        return g_i18n:getText("tc_finances_paidOnTime"), "good"
    end
    local monthsLate = math.max(1, math.ceil(TCCalendar.getMonthsBetween(invoice.dueDay, invoice.settledDay) - 1e-6))
    if monthsLate == 1 then
        return g_i18n:getText("tc_finances_paidMonthLate"), "warn"
    end
    return string.format(g_i18n:getText("tc_finances_paidMonthsLate"), monthsLate), "warn"
end

-- What the status means for this invoice: how long until it's due, how late
-- it is, when it was written off, or since when it's been pursued (053).
local function getInvoiceStatusNote(invoice)
    local today = g_currentMission.environment.currentMonotonicDay
    if invoice.status == TheContractorFinances.STATUS.PURSUING then
        local since = TCCalendar.formatDayShort(invoice.pursuitStartDay)
        if (invoice.pursuitFee or 0) == 0 then
            return string.format(g_i18n:getText("tc_legal_pursuingCovered"), since)
        end
        return string.format(g_i18n:getText("tc_legal_pursuingSolicitor"), since, formatMoney(invoice.pursuitFee))
    elseif invoice.status == TheContractorFinances.STATUS.OVERDUE then
        return string.format(g_i18n:getText("tc_finances_overdueDays"), today - invoice.dueDay)
    elseif invoice.status == TheContractorFinances.STATUS.PAID then
        return ""
    elseif invoice.status == TheContractorFinances.STATUS.WRITTEN_OFF then
        return invoice.settledDay ~= nil and
            string.format(g_i18n:getText("tc_finances_writtenOffOn"), TCCalendar.formatDay(invoice.settledDay)) or ""
    end
    local daysLeft = invoice.dueDay - today
    if daysLeft < 0 then
        -- Past due but not yet marked so: the server's daily tick does that.
        return string.format(g_i18n:getText("tc_finances_overdueDays"), -daysLeft)
    elseif daysLeft == 0 then
        return g_i18n:getText("tc_finances_dueToday")
    end
    return string.format(g_i18n:getText("tc_finances_dueInDays"), daysLeft)
end

function MenuContractor:updateInvoiceDetails()
    self:setMenuButtonInfoDirty()

    local invoice = self:getSelectedInvoice()
    self.financesInvoiceRows:setVisible(invoice ~= nil)
    self.financesInvoiceEmptyText:setVisible(invoice == nil)
    if invoice == nil then
        self.financesInvoiceTitle:setText(g_i18n:getText("tc_finances_invoiceHeading"))
        return
    end

    local finances = g_currentMission.TheContractor.Finances
    local job = g_currentMission.TheContractor.Jobs:getJob(invoice.farmId, invoice.jobId)
    self.financesInvoiceTitle:setText(finances:getInvoiceTitle(invoice))
    self.financesInvoiceCustomer:setText(MenuContractor.getJobCustomerText(job))
    self.financesInvoiceAmount:setText(formatMoney(invoice.amount))
    self.financesInvoiceIssued:setText(TCCalendar.formatDay(invoice.issuedDay))
    self.financesInvoiceDue:setText(TCCalendar.formatDay(invoice.dueDay))
    setChip(self.financesInvoiceStatusChip, self.financesInvoiceStatusChipText,
        g_i18n:getText("tc_finances_status_" .. invoice.status), INVOICE_STATUS_TONES[invoice.status])
    self.financesInvoiceStatusNote:setText(getInvoiceStatusNote(invoice))
    setChip(self.financesInvoiceTimelinessChip, self.financesInvoiceTimelinessChipText, getInvoiceTimeliness(invoice))

    self.financesInvoiceJob:setText(job ~= nil and job:getSummaryText() or "-")

    self.financesInvoiceRows:invalidateLayout()
end

-- Confirm, then ask the server; it re-checks the invoice is still overdue.
function MenuContractor:onClickWriteOffInvoice()
    local invoice = self:getSelectedInvoice()
    if invoice == nil or invoice.status ~= TheContractorFinances.STATUS.OVERDUE then
        return
    end

    local farmId = g_currentMission:getFarmId()
    local finances = g_currentMission.TheContractor.Finances
    local dialogPrompt = string.format(g_i18n:getText("tc_finances_writeOffConfirm"), finances:getInvoiceTitle(invoice),
        formatMoney(invoice.amount))

    YesNoDialog.show(function(target, clickOk)
        if not clickOk then
            return
        end

        g_client:getServerConnection():sendEvent(TCWriteOffInvoiceEvent.new(farmId, invoice.id))

        -- Already applied on the host; a remote client redraws when the
        -- server's answer lands (onDataUpdated).
        target:refreshFinancesState(farmId, g_currentMission.TheContractor.Finances)
    end, self, dialogPrompt)
end

-- 053: free with legal cover; otherwise the solicitor's fee is paid now, so
-- it has to be affordable. Confirm either way, then ask the server, which
-- re-checks both.
function MenuContractor:onClickPursueInvoice()
    local invoice = self:getSelectedInvoice()
    if invoice == nil or invoice.status ~= TheContractorFinances.STATUS.OVERDUE then
        return
    end

    local farmId = g_currentMission:getFarmId()
    local tc = g_currentMission.TheContractor
    local title = tc.Finances:getInvoiceTitle(invoice)
    local fee = tc.Association:getPursuitFee(farmId, invoice)

    local dialogPrompt
    if fee == 0 then
        dialogPrompt = string.format(g_i18n:getText("tc_legal_pursueConfirmCovered"), title, formatMoney(invoice.amount))
    else
        local farm = g_farmManager:getFarmById(farmId)
        if farm == nil or farm:getBalance() < fee then
            InfoDialog.show(string.format(g_i18n:getText("tc_legal_cannotAfford"), formatMoney(fee)))
            return
        end
        dialogPrompt = string.format(g_i18n:getText("tc_legal_pursueConfirmSolicitor"), title,
            formatMoney(invoice.amount), formatMoney(fee))
    end

    YesNoDialog.show(function(target, clickOk)
        if not clickOk then
            return
        end

        g_client:getServerConnection():sendEvent(TCPursueInvoiceEvent.new(farmId, invoice.id))

        -- Already applied on the host; a remote client redraws when the
        -- server's answer lands (onDataUpdated).
        target:refreshFinancesState(farmId, g_currentMission.TheContractor.Finances)
    end, self, dialogPrompt)
end

-- Overheads (051) -----------------------------------------------------------

-- Lists every registered overhead (keeping the highlighted row, otherwise
-- the first) and fills the panel for it. The office administrator (057)
-- moved to the Staff tab with 090.
-- 259: the land the farm's leasing, then what it's letting and advertising
-- (261), keeping the highlighted one if it's still listed.
function MenuContractor:refreshLeasesState(farmId)
    local tc = g_currentMission.TheContractor
    self.leaseRows = {}
    local function addRows(kind, records)
        for _, record in ipairs(records) do
            table.insert(self.leaseRows, { kind = kind, farmlandId = record.farmlandId, record = record })
        end
    end
    addRows("lease", tc.LandLeases:getLeases(farmId))
    addRows("letting", tc.LandLettings:getLettings(farmId))
    addRows("advert", tc.LandLettings:getAdverts(farmId))
    self.financesLeaseTable:reloadData()

    local hasLeases = #self.leaseRows > 0
    self.financesLeaseContainer:setVisible(hasLeases)
    self.financesListEmptyText:setText(g_i18n:getText("tc_finances_noLeases"))
    self.financesListEmptyText:setVisible(not hasLeases)

    local selectedIndex = 1
    for i, row in ipairs(self.leaseRows) do
        if row.farmlandId == self.selectedLeaseFarmlandId then
            selectedIndex = i
        end
    end
    if hasLeases then
        self.financesLeaseTable:setSelectedIndex(selectedIndex)
        self.selectedLeaseFarmlandId = self.leaseRows[selectedIndex].farmlandId
    else
        self.selectedLeaseFarmlandId = nil
    end
    self:updateLeaseDetails()
end

function MenuContractor:getSelectedLease()
    for _, row in ipairs(self.leaseRows) do
        if row.farmlandId == self.selectedLeaseFarmlandId then
            return row
        end
    end
    return nil
end

-- The farmer at the other end of a row (none yet for an advert), and its
-- last month.
local function getLeaseRowTexts(row)
    local tc = g_currentMission.TheContractor
    if row.kind == "advert" then
        return "-", "-"
    end
    local farmer, lastPeriod
    if row.kind == "letting" then
        farmer = tc.LandLettings:getTenant(row.farmlandId)
        lastPeriod = TheContractorLandLettings.getLastPeriod(row.record)
    else
        farmer = tc.LandLeases:getLandlord(row.farmlandId)
        lastPeriod = row.record.endPeriod - 1
    end
    return farmer ~= nil and farmer.name or "-", TCCalendar.formatPeriodIndex(lastPeriod)
end

function MenuContractor:populateLeaseCell(index, cell)
    local row = self.leaseRows[index]
    if row == nil then
        return
    end
    local lease = row.record
    local farmerName, lastMonth = getLeaseRowTexts(row)
    cell:getAttribute("field"):setText((TheContractorLandLeases.getFieldsText(lease.farmlandId)))
    cell:getAttribute("landlord"):setText(farmerName)
    cell:getAttribute("rent"):setText(formatMoney(TCEconomyScale.scale(lease.rent)))
    cell:getAttribute("lastMonth"):setText(lastMonth)
    if row.kind ~= "lease" then
        setChip(cell:getAttribute("statusChip"), cell:getAttribute("statusChipText"),
            g_i18n:getText(row.kind == "letting" and "tc_letting_chipLet" or "tc_letting_chipAdvert"),
            row.kind == "letting" and "info" or "neutral")
        return
    end
    -- 260: behind with the rent; a third month loses the land.
    local isBehind = lease.missedMonths > 0
    setChip(cell:getAttribute("statusChip"), cell:getAttribute("statusChipText"),
        g_i18n:getText(isBehind and "tc_lease_late_" .. lease.missedMonths or "tc_lease_paidUp"),
        not isBehind and "good" or lease.missedMonths >= TheContractorLandLeases.WARNING_MONTHS and "bad" or "warn")
end

function MenuContractor:updateLeaseDetails()
    self:setMenuButtonInfoDirty()

    local row = self:getSelectedLease()
    self.financesLeaseRows:setVisible(row ~= nil)
    if row == nil then
        self.financesInvoiceTitle:setText(g_i18n:getText("tc_finances_viewLeases"))
        return
    end
    local lease, isLease = row.record, row.kind == "lease"
    local farmerName, lastMonth = getLeaseRowTexts(row)
    local fieldsText, hectares = TheContractorLandLeases.getFieldsText(lease.farmlandId)
    self.financesInvoiceTitle:setText(string.format(g_i18n:getText("tc_lease_heading"), fieldsText))
    self.financesLeaseLandlordLabel:setText(g_i18n:getText(isLease and "tc_lease_landlord" or "tc_letting_tenant"))
    self.financesLeaseLandlord:setText(farmerName)
    self.financesLeaseArea:setText(g_i18n:formatArea(hectares, 2))
    self.financesLeaseRent:setText(string.format(g_i18n:getText("tc_staff_detailSalary"),
        formatMoney(TCEconomyScale.scale(lease.rent))))
    -- A tenant always pays (261), so only a lease has rent owed.
    self.financesLeaseOwedRow:setVisible(isLease)
    self.financesLeaseOwed:setText(isLease and formatMoney(TheContractorLandLeases.getOwed(lease)) or "")
    self.financesLeaseLastMonth:setText(lastMonth)
    if isLease then
        self.financesLeaseRenewal:setText(TCManageLeaseDialog.getRenewalText(lease))
    else
        self.financesLeaseRenewal:setText(row.kind == "letting" and TCManageLettingDialog.getRenewalText(lease) or "-")
    end
    self.financesLeaseRows:invalidateLayout()
end

function MenuContractor:onClickManageLease()
    local row = self:getSelectedLease()
    if row ~= nil then
        TCManageLeaseDialog.show(row.farmlandId)
    end
end

function MenuContractor:onClickManageLetting()
    local row = self:getSelectedLease()
    if row ~= nil then
        g_currentMission.TheContractor.LandLettings:manage(row.farmlandId)
    end
end

function MenuContractor:refreshOverheadsState(farmId, overheads)
    self.overheadRows = {}
    for _, definition in ipairs(overheads:getDefinitions()) do
        table.insert(self.overheadRows, definition)
    end
    self.financesOverheadTable:reloadData()
    self.financesOverheadContainer:setVisible(true)

    local selectedIndex = 1
    for i, definition in ipairs(self.overheadRows) do
        if definition.key == self.selectedOverheadKey then
            selectedIndex = i
        end
    end
    if #self.overheadRows > 0 then
        self.financesOverheadTable:setSelectedIndex(selectedIndex)
        self.selectedOverheadKey = self.overheadRows[selectedIndex].key
    else
        self.selectedOverheadKey = nil
    end
    self:updateOverheadDetails()
end

function MenuContractor:getSelectedOverhead()
    if self.selectedOverheadKey == nil then
        return nil, nil
    end
    local overheads = g_currentMission.TheContractor.Overheads
    local definition = overheads:getDefinition(self.selectedOverheadKey)
    if definition == nil then
        return nil, nil
    end
    return definition, overheads:getState(g_currentMission:getFarmId(), definition.key)
end

-- The status chip's key ("tc_overheads_status_<key>") and a note on what
-- happens next.
local function getOverheadStatus(farmId, definition, state)
    local overheads = g_currentMission.TheContractor.Overheads
    if state == nil or not state.enabled then
        if definition.mandatory then
            return "notNeeded", g_i18n:getText("tc_overheads_noteNotNeeded")
        end
        return "notTaken", ""
    end

    local endText = string.format(g_i18n:getText("tc_overheads_noteEnds"),
        TCCalendar.formatPeriodIndex(state.cancelled and state.paidUntil or state.renewalPeriod))
    if state.cancelled then
        return "cancelled", endText
    end
    if not overheads:willRenew(farmId, definition, state) then
        return "lapsing", endText
    end
    local renewText = string.format(g_i18n:getText("tc_overheads_noteRenews"),
        TCCalendar.formatPeriodIndex(state.renewalPeriod))
    return definition.mandatory and "mandatory" or "active", renewText
end

-- The Next charge line, with the status note after it when there is one.
local function withOverheadNote(nextText, note)
    if note == nil or note == "" then
        return nextText
    end
    return string.format(g_i18n:getText("tc_overheads_nextChargeWithNote"), nextText, note)
end

function MenuContractor:populateOverheadCell(index, cell)
    local definition = self.overheadRows[index]
    if definition == nil then
        return
    end

    local farmId = g_currentMission:getFarmId()
    local overheads = g_currentMission.TheContractor.Overheads
    local state = overheads:getState(farmId, definition.key)
    local status = getOverheadStatus(farmId, definition, state)

    cell:getAttribute("name"):setText(g_i18n:getText(definition.l10nKey))
    setChip(cell:getAttribute("statusChip"), cell:getAttribute("statusChipText"),
        g_i18n:getText("tc_overheads_status_" .. status), OVERHEAD_STATUS_TONES[status])
end

function MenuContractor:updateOverheadDetails()
    self:setMenuButtonInfoDirty()

    local definition, state = self:getSelectedOverhead()
    self.financesOverheadRows:setVisible(definition ~= nil)
    if definition == nil then
        self.financesInvoiceTitle:setText(g_i18n:getText("tc_overheads_heading"))
        return
    end

    local farmId = g_currentMission:getFarmId()
    local overheads = g_currentMission.TheContractor.Overheads
    local _, note = getOverheadStatus(farmId, definition, state)
    local isActive = state ~= nil and state.enabled

    self.financesInvoiceTitle:setText(g_i18n:getText(definition.l10nKey))

    local nextText
    if isActive then
        local billingText = g_i18n:getText("tc_overheads_billingDetail_" .. state.billing)
        if state.pendingBilling ~= nil and not state.cancelled then
            billingText = string.format(g_i18n:getText("tc_overheads_billingSwitching"), billingText,
                g_i18n:getText("tc_overheads_billing_" .. state.pendingBilling))
        end
        self.financesOverheadBilling:setText(billingText)

        local priceText = string.format(g_i18n:getText("tc_overheads_priceThisTerm"), formatMoney(state.termCost))
        if state.quotedCost ~= nil and not state.cancelled then
            priceText = string.format(g_i18n:getText("tc_overheads_priceQuoted"), priceText,
                formatMoney(state.quotedCost))
        end
        -- 070: the level of cover, and any change from renewal.
        local level = TheContractorOverheads.getLevel(definition, state.level)
        if level ~= nil then
            priceText = string.format(g_i18n:getText("tc_overheads_priceLevel"), g_i18n:getText(level.l10nKey),
                priceText)
            if state.pendingLevel ~= nil and not state.cancelled then
                priceText = string.format(g_i18n:getText("tc_overheads_levelSwitching"), priceText,
                    g_i18n:getText(TheContractorOverheads.getLevel(definition, state.pendingLevel).l10nKey))
            end
        end
        self.financesOverheadPrice:setText(priceText)

        local nextPeriod, nextAmount = overheads:getNextCharge(farmId, definition, state)
        nextText = nextPeriod ~= nil and
            string.format(g_i18n:getText("tc_overheads_nextChargeLine"), formatMoney(nextAmount),
                TCCalendar.formatPeriodIndex(nextPeriod)) or g_i18n:getText("tc_overheads_nextChargeNone")
    else
        -- 070: with levels, the cheapest (the first).
        local annualCost = overheads:getAnnualCost(farmId, definition)
        self.financesOverheadBilling:setText("-")
        self.financesOverheadPrice:setText(string.format(g_i18n:getText(definition.levels ~= nil and
            "tc_overheads_priceFrom" or "tc_overheads_priceQuote"),
            formatMoney(TheContractorOverheads.getChargeAmount(annualCost, TheContractorOverheads.BILLING.ANNUAL)),
            formatMoney(TheContractorOverheads.getChargeAmount(annualCost, TheContractorOverheads.BILLING.MONTHLY))))
        nextText = g_i18n:getText("tc_overheads_nextChargeNone")
    end
    -- The status itself is the list row's chip; what happens next goes here.
    self.financesOverheadNext:setText(withOverheadNote(nextText, note))

    local amounts = {}
    for i, amount in ipairs(definition.descriptionAmounts or {}) do
        amounts[i] = formatMoney(g_currentMission.TheContractor.Settings:scaleCost(amount))
    end
    local descriptionKey = definition.getDescriptionKey ~= nil and definition.getDescriptionKey() or
        definition.l10nKey .. "_desc"
    self.financesOverheadAbout:setText(string.format(g_i18n:getText(descriptionKey), unpack(amounts)))
    self.financesOverheadRows:invalidateLayout()
end

-- Bottom bar for the highlighted overhead, or nil for just the defaults.
function MenuContractor:getOverheadButtonInfo()
    local definition, state = self:getSelectedOverhead()
    if definition == nil then
        return nil
    end

    if state == nil or not state.enabled then
        return not definition.mandatory and self.menuButtonInfoOverheadNotTaken or nil
    end
    if state.cancelled then
        return self.menuButtonInfoOverheadCancelled
    end

    local switchTo = TheContractorOverheads.getNextBilling(state) == TheContractorOverheads.BILLING.ANNUAL and
        TheContractorOverheads.BILLING.MONTHLY or TheContractorOverheads.BILLING.ANNUAL
    self.btnSwitchOverheadBilling.text = g_i18n:getText("tc_overheads_switchTo_" .. switchTo)
    if definition.mandatory then
        return self.menuButtonInfoOverheadMandatory
    end
    return definition.levels ~= nil and self.menuButtonInfoOverheadActiveLevels or self.menuButtonInfoOverheadActive
end

-- Sends the request, then redraws - same "synchronous for host/SP, catches
-- up on next refresh for a remote client" caveat as onClickHireWorker.
function MenuContractor:sendOverheadRequest(definition, request, billing, levelKey)
    local farmId = g_currentMission:getFarmId()
    g_client:getServerConnection():sendEvent(TCOverheadRequestEvent.new(farmId, definition.key, request, billing,
        levelKey))
    self:refreshFinancesState(farmId, g_currentMission.TheContractor.Finances)
    self:setMenuButtonInfoDirty()
end

-- 070: an OptionDialog of the definition's levels by name, then
-- onPicked(levelKey). The dialog's text shows the prompt and the highlighted
-- level's price at billing and description, updated as the selector moves
-- (vanilla's option has no change callback of its own, so one is set for
-- the dialog's lifetime and put back after). OptionDialog closes before its
-- callback runs, so onPicked can open its own dialog.
function MenuContractor:pickOverheadLevel(definition, billing, prompt, onPicked)
    local farmId = g_currentMission:getFarmId()
    local overheads = g_currentMission.TheContractor.Overheads
    local options = {}
    local texts = {}
    for i, level in ipairs(definition.levels) do
        local name = g_i18n:getText(level.l10nKey)
        local amount = TheContractorOverheads.getChargeAmount(overheads:getAnnualCost(farmId, definition, level.key),
            billing)
        local detail = string.format(g_i18n:getText("tc_overheads_levelDetail_" .. billing), name, formatMoney(amount))
        if level.getDescription ~= nil then
            detail = detail .. " " .. level.getDescription()
        end
        options[i] = name
        texts[i] = prompt .. "\n\n" .. detail
    end

    local dialog = OptionDialog.INSTANCE
    local optionElement = dialog ~= nil and dialog.optionElement or nil
    local previousCallback = optionElement ~= nil and optionElement.onClickCallback or nil
    if optionElement ~= nil then
        optionElement.onClickCallback = function(_, state)
            if texts[state] ~= nil then
                dialog:setText(texts[state])
            end
        end
    end

    local definitionKey = definition.key
    OptionDialog.show(function(index)
        if optionElement ~= nil then
            optionElement.onClickCallback = previousCallback
        end
        local level = definition.levels[index]
        -- Still the same overhead: the list could have refreshed meanwhile.
        if level == nil or self.selectedOverheadKey ~= definitionKey then
            return
        end
        onPicked(level.key)
    end, texts[1], g_i18n:getText("tc_overheads_levelTitle"), options)
end

function MenuContractor:onClickEnableOverhead(billing)
    local definition, state = self:getSelectedOverhead()
    if definition == nil or definition.mandatory or (state ~= nil and state.enabled) then
        return
    end

    if definition.levels ~= nil then
        self:pickOverheadLevel(definition, billing, string.format(g_i18n:getText("tc_overheads_levelPrompt"),
            g_i18n:getText(definition.l10nKey)), function(levelKey)
            self:confirmEnableOverhead(definition, billing, levelKey)
        end)
        return
    end
    self:confirmEnableOverhead(definition, billing, nil)
end

function MenuContractor:confirmEnableOverhead(definition, billing, levelKey)
    local farmId = g_currentMission:getFarmId()
    local overheads = g_currentMission.TheContractor.Overheads
    local amount = TheContractorOverheads.getChargeAmount(overheads:getAnnualCost(farmId, definition, levelKey),
        billing)
    local name = g_i18n:getText(definition.l10nKey)
    local level = TheContractorOverheads.getLevel(definition, levelKey)
    if level ~= nil then
        name = string.format(g_i18n:getText("tc_overheads_nameWithLevel"), name, g_i18n:getText(level.l10nKey))
    end

    if not overheads:canAffordEnable(farmId, definition, billing, levelKey) then
        InfoDialog.show(string.format(g_i18n:getText("tc_overheads_cannotAfford"), name, formatMoney(amount)))
        return
    end

    YesNoDialog.show(function(target, clickOk)
        if clickOk then
            target:sendOverheadRequest(definition, TheContractorOverheads.REQUEST.ENABLE, billing, levelKey)
        end
    end, self, string.format(g_i18n:getText("tc_overheads_enableConfirm_" .. billing), name, formatMoney(amount)))
end

-- 070: no confirm, like switching billing: it only changes the next term.
function MenuContractor:onClickChangeOverheadLevel()
    local definition, state = self:getSelectedOverhead()
    if definition == nil or definition.levels == nil or state == nil or not state.enabled or state.cancelled then
        return
    end

    local current = TheContractorOverheads.getLevel(definition, state.level)
    self:pickOverheadLevel(definition, TheContractorOverheads.getNextBilling(state),
        string.format(g_i18n:getText("tc_overheads_levelChangePrompt"), g_i18n:getText(definition.l10nKey),
            g_i18n:getText(current.l10nKey)), function(levelKey)
            self:sendOverheadRequest(definition, TheContractorOverheads.REQUEST.SET_LEVEL, nil, levelKey)
        end)
end

function MenuContractor:onClickCancelOverhead()
    local definition, state = self:getSelectedOverhead()
    if definition == nil or definition.mandatory or state == nil or not state.enabled or state.cancelled then
        return
    end

    local endPeriod = state.billing == TheContractorOverheads.BILLING.ANNUAL and state.paidUntil or
        TCCalendar.getPeriodIndex() + 1
    YesNoDialog.show(function(target, clickOk)
        if clickOk then
            target:sendOverheadRequest(definition, TheContractorOverheads.REQUEST.CANCEL)
        end
    end, self, string.format(g_i18n:getText("tc_overheads_cancelConfirm"), g_i18n:getText(definition.l10nKey),
        TCCalendar.formatPeriodIndex(endPeriod)))
end

function MenuContractor:onClickKeepOverhead()
    local definition, state = self:getSelectedOverhead()
    if definition == nil or state == nil or not state.enabled or not state.cancelled then
        return
    end
    self:sendOverheadRequest(definition, TheContractorOverheads.REQUEST.KEEP)
end

-- No confirm: it only changes the next term, and can be switched back.
function MenuContractor:onClickSwitchOverheadBilling()
    local definition, state = self:getSelectedOverhead()
    if definition == nil or state == nil or not state.enabled or state.cancelled then
        return
    end
    self:sendOverheadRequest(definition, TheContractorOverheads.REQUEST.SWITCH_BILLING)
end

-- Others: the farmers and the local official (111) ------------------------------

-- The portrait's key for a person: their ids are their own (110), so they
-- mustn't be taken for a worker with the same one.
function MenuContractor.getPersonPortraitKey(personId)
    return "person" .. personId
end

-- The highlighted Others row ({ person, acres, farmlandCount, hasYard }), or
-- nil.
function MenuContractor:getSelectedPersonRow()
    if self.staffView ~= "others" or self.selectedPersonId == nil then
        return nil
    end
    for _, row in ipairs(self.personRows) do
        if row.person.id == self.selectedPersonId then
            return row
        end
    end
    return nil
end

function MenuContractor:getSelectedPerson()
    local row = self:getSelectedPersonRow()
    return row ~= nil and row.person or nil
end

-- Highlights a person in the Others view, if they're listed.
function MenuContractor:selectPerson(personId)
    for i, row in ipairs(self.personRows) do
        if row.person.id == personId then
            self.staffTable:setSelectedIndex(i, true)
            return
        end
    end
end

local function formatAcres(acres)
    return g_i18n:formatArea(acres / TheContractorFarmerSplit.ACRES_PER_HA, 0)
end

-- Name, land, fields (farmland count) and yard. The official has no land, so only a name.
function MenuContractor:populatePersonCell(row, cell)
    local person = row.person
    cell:getAttribute("name"):setText(person.name)
    local land, farmlands, yard = "", "", ""
    if not person.isOfficial then
        land = row.farmlandCount > 0 and formatAcres(row.acres) or "-"
        farmlands = tostring(row.farmlandCount)
        yard = g_i18n:getText(row.hasYard and "tc_people_yes" or "tc_people_no")
    end
    cell:getAttribute("workSpeed"):setText(land)
    cell:getAttribute("col4"):setText(farmlands)
    cell:getAttribute("col4"):setVisible(true)
    setChip(cell:getAttribute("statusChip"), cell:getAttribute("statusChipText"), nil)
    cell:getAttribute("col5"):setText(yard)
    setADSChip(cell, nil)
end

-- Their land and yard (a farmer's), and what the player's farm has done
-- for them, from its logbook and invoices.
function MenuContractor:updatePersonDetails(row)
    local person = row.person
    local farmId = g_currentMission:getFarmId()
    local tc = g_currentMission.TheContractor

    self.staffPersonTitle:setText(person.name)
    self.staffPersonRole:setText(g_i18n:getText(person.isOfficial and "tc_people_roleOfficial" or
        "tc_people_roleFarmer"))
    -- 113
    setChip(self.staffPersonRelationshipChip, self.staffPersonRelationshipChipText,
        MenuContractor.getRelationshipChip(person))

    self.staffPersonRowLand:setVisible(not person.isOfficial)
    self.staffPersonRowYard:setVisible(not person.isOfficial)
    if not person.isOfficial then
        local land = g_i18n:getText("tc_people_landNone")
        if row.fieldCount == 1 then
            land = string.format(g_i18n:getText("tc_people_landOne"), formatAcres(row.acres))
        elseif row.fieldCount > 1 then
            land = string.format(g_i18n:getText("tc_people_landMany"), formatAcres(row.acres), row.fieldCount)
        end
        self.staffPersonLand:setText(land)
        self.staffPersonYard:setText(person.yardFarmlandId ~= nil and
            string.format(g_i18n:getText("tc_people_yardOn"), person.yardFarmlandId) or
            g_i18n:getText("tc_people_yardOff"))
    end

    local history = TheContractorFarmers.getCustomerHistory(tc.Logbook:getJobEntries(farmId), person.id,
        TheContractorLogbook.getInvoice)
    local jobs = tostring(history.completed)
    if history.missed > 0 then
        jobs = string.format(g_i18n:getText("tc_people_jobsMissed"), history.completed, history.missed)
    end
    self.staffPersonJobs:setText(jobs)
    local paid = formatMoney(history.paid)
    if history.owed > 0 then
        paid = string.format(g_i18n:getText("tc_people_paidOwed"), paid, formatMoney(history.owed))
    end
    self.staffPersonPaid:setText(paid)
    self.staffPersonLastJob:setText(history.last ~= nil and string.format(g_i18n:getText("tc_people_lastJob"),
        history.last.title or "", TCCalendar.formatDay(history.last.day)) or g_i18n:getText("tc_people_lastJobNone"))

    -- 284: how a farmer's paid their invoices, where the official's About goes.
    self.staffPersonPaymentRows:setVisible(not person.isOfficial)
    self.staffPersonPaymentRowsRight:setVisible(not person.isOfficial)
    if not person.isOfficial then
        local onTime = TheContractorFarmers.getPaidOnTimePercent(history)
        self.staffPersonPaidOnTime:setText(onTime ~= nil and string.format("%d%%", onTime) or "-")
        self.staffPersonPaidLate:setText(tostring(history.paidLate))
        self.staffPersonPaidLegal:setText(tostring(history.paidLegal))
        self.staffPersonUnpaid:setText(tostring(history.unpaid))
        self.staffPersonOverdue:setText(tostring(history.overdue))
        self.staffPersonPaymentRows:invalidateLayout()
        self.staffPersonPaymentRowsRight:invalidateLayout()
    end

    -- 228: a farmer's machines are a count here (Machines opens their
    -- fleet dialog); the About section is the official's.
    self.staffPersonRowMachines:setVisible(not person.isOfficial)
    -- 225: and the farm's goodwill with a farmer.
    self.staffPersonRowGoodwill:setVisible(not person.isOfficial)
    if not person.isOfficial then
        self.staffPersonGoodwill:setText(TCFarmerFleetDialog.getGoodwillText(farmId, person))
    end
    self.staffPersonMachines:setText(tostring(#(person.machines or {})))
    self.staffPersonSectionTitle:setText(g_i18n:getText(person.isOfficial and "tc_people_aboutHeading" or
        "tc_people_paymentHeading"))
    self.staffPersonAbout:setVisible(person.isOfficial)
    if person.isOfficial then
        self.staffPersonAbout:setText(g_i18n:getText("tc_people_about_official"))
    end
    local hasNoLand = not person.isOfficial and row.farmlandCount == 0
    local note = ""
    if tc.Relationships:refuses(farmId, person.id) then
        note = g_i18n:getText("tc_people_noteFallenOut")
    elseif hasNoLand then
        note = g_i18n:getText("tc_people_noteNoLand")
    end
    self.staffPersonNote:setText(note)
    self.staffPersonRows:invalidateLayout()
end

-- A farmer or the official was edited (TheContractorFarmers:
-- applyPersonEdited, every machine): their portrait loads the new look.
function MenuContractor:onPersonEdited(personId)
    if self.workerPortrait ~= nil and
            self.workerPortrait.shownKey == MenuContractor.getPersonPortraitKey(personId) then
        self.workerPortrait:reload()
    end
    self:onPeopleChanged()
end

-- The people or their land changed, on any machine.
function MenuContractor:onPeopleChanged()
    if self.isFrameOpen and self:hasCompany() then
        local tc = g_currentMission.TheContractor
        self:refreshStaffState(g_currentMission:getFarmId(), tc.Staff, tc.Jobs)
        -- 112: and the Inbox names offers' customers.
        if self:getSubCategory() == MenuContractor.SUB_CATEGORY.INBOX then
            self:refreshInboxState(g_currentMission:getFarmId(), tc.Jobs)
        end
    end
end

-- Office staff (090) -------------------------------------------------------

-- Level chip tones, levels 1-3.
local OFFICE_LEVEL_TONES = { "neutral", "info", "good" }

-- A roster row for an office role: the person (or "Vacant"), their status
-- in the chip and the role where a worker's job goes.
function MenuContractor:populateOfficeCell(row, cell)
    local member = row.member
    cell:getAttribute("name"):setText(member ~= nil and member.name or g_i18n:getText("tc_office_vacant"))
    cell:getAttribute("workSpeed"):setText("")
    cell:getAttribute("col4"):setVisible(false)

    local status, tone = "vacant", "neutral"
    if member ~= nil then
        status = TheContractorOffice.getStatus(member)
        tone = "good"
        if status == TheContractorOffice.STATUS.TRAINING or status == TheContractorOffice.STATUS.SHOW then
            tone = "info"
        elseif status == TheContractorOffice.STATUS.AT_HOME then
            tone = "neutral"
        end
    end
    setChip(cell:getAttribute("statusChip"), cell:getAttribute("statusChipText"),
        g_i18n:getText("tc_office_status_" .. status), tone)
    cell:getAttribute("col5"):setText(TheContractorOffice.getRoleName(row.role))
    setADSChip(cell, nil)
end

function MenuContractor:updateOfficeDetails(row)
    local farmId = g_currentMission:getFarmId()
    local member = row.member
    local roleName = TheContractorOffice.getRoleName(row.role)

    self.staffOfficeTitle:setText(member ~= nil and member.name or
        string.format(g_i18n:getText("tc_office_vacancyTitle"), roleName))
    self.staffOfficeRole:setText(roleName)

    local salary = member ~= nil and member.salary or TheContractorOffice.getLevelSalary(row.role, 1)
    self.staffOfficeSalary:setText(string.format(g_i18n:getText("tc_office_salary"),
        formatMoney(TheContractorStaff.scalePay(salary))))

    self.staffOfficeRowAge:setVisible(member ~= nil)
    self.staffOfficeRowLevel:setVisible(member ~= nil)
    self.staffOfficeRowStatus:setVisible(member ~= nil)
    self.staffOfficeRowSince:setVisible(member ~= nil)
    if member ~= nil then
        self.staffOfficeAge:setText(tostring(member.ageAtHire + TheContractorStaff.getYearsOfService(member)))
        setChip(self.staffOfficeLevelChip, self.staffOfficeLevelChipText,
            string.format(g_i18n:getText("tc_office_level"), member.level), OFFICE_LEVEL_TONES[member.level])
        local status = TheContractorOffice.getStatus(member)
        setChip(self.staffOfficeStatusChip, self.staffOfficeStatusChipText,
            g_i18n:getText("tc_office_status_" .. status),
            (status == TheContractorOffice.STATUS.TRAINING or status == TheContractorOffice.STATUS.SHOW) and "info" or
            "good")
        self.staffOfficeSince:setText(TCCalendar.formatPeriodIndex(member.hiredPeriod))
    end

    self.staffOfficeWorkshop:setText(self:getOfficeWorkshopText(row))
    self.staffOfficeAbout:setText(g_i18n:getText("tc_office_about_" .. row.role))
    self.staffOfficeNote:setText(self:getOfficeNote(farmId, row) or "")
    self.staffOfficeRows:invalidateLayout()
end

-- Their role in FS25_AdvancedDamageSystem's own workshop, while it takes
-- our staff.
function MenuContractor:getOfficeWorkshopText(row)
    if not TCADSWorkshop.isActive() then
        return g_i18n:getText("tc_office_workshopNone")
    end
    local adsRoleName = g_i18n:getText("tc_office_adsRole_" .. TheContractorOffice.getDefinition(row.role).adsRole)
    if row.member == nil then
        return adsRoleName
    end
    return string.format(g_i18n:getText("tc_office_workshopRole"), adsRoleName, row.member.level)
end

-- The one note under the role's description: what they're doing, or why
-- they can't do much, or what training costs.
function MenuContractor:getOfficeNote(farmId, row)
    local member = row.member
    if member == nil then
        return g_i18n:getText("tc_office_noteVacant")
    end
    if TheContractorOffice.isTraining(member) then
        return string.format(g_i18n:getText("tc_office_noteTraining"), member.level + 1,
            TCCalendar.formatDay(member.trainingUntilDay))
    end
    if not TCADSWorkshop.isActive() then
        return nil
    end
    if member.level >= TheContractorOffice.MAX_LEVEL then
        return g_i18n:getText("tc_office_noteFullyTrained")
    end
    return string.format(g_i18n:getText("tc_office_noteCanTrain"), member.level + 1,
        formatMoney(TheContractorOffice.getTrainCost(row.role, member.level)),
        TheContractorOffice.getTrainDays(row.role, member.level))
end

-- Sends the request, then redraws: synchronous for host/SP, catches up
-- when the change arrives for a remote client (onOfficeChanged).
function MenuContractor:sendOfficeRequest(role, request)
    local farmId = g_currentMission:getFarmId()
    g_client:getServerConnection():sendEvent(TCOfficeRequestEvent.new(farmId, role, request))
    self:refreshStaffState(farmId, g_currentMission.TheContractor.Staff, g_currentMission.TheContractor.Jobs)
end

-- An office member was hired, released, trained or edited, on any machine.
function MenuContractor:onOfficeChanged()
    if self.isFrameOpen and self:hasCompany() then
        local tc = g_currentMission.TheContractor
        self:refreshStaffState(g_currentMission:getFarmId(), tc.Staff, tc.Jobs)
    end
end

function MenuContractor:onClickHireOffice()
    local row = self:getSelectedOfficeRow()
    if row == nil or row.member ~= nil then
        return
    end
    local farmId = g_currentMission:getFarmId()
    if g_currentMission.TheContractor.Office:getHireProblem(farmId, row.role) ~= nil then
        return
    end

    local firstPay = TheContractorOffice.getFirstPay(row.role)
    if not TheContractorOffice.canAfford(farmId, firstPay) then
        InfoDialog.show(string.format(g_i18n:getText("tc_office_cannotAfford"),
            g_i18n:getText("tc_office_roleNoun_" .. row.role), formatMoney(firstPay)))
        return
    end

    local role = row.role
    YesNoDialog.show(function(target, clickOk)
        if clickOk then
            target:sendOfficeRequest(role, TheContractorOffice.REQUEST.HIRE)
        end
    end, self, string.format(g_i18n:getText("tc_office_hireConfirm_" .. role), formatMoney(firstPay)))
end

-- The cost is worked out like a worker's (056).
function MenuContractor:onClickReleaseOffice()
    local row = self:getSelectedOfficeRow()
    local member = row ~= nil and row.member or nil
    if member == nil then
        return
    end

    local noun = g_i18n:getText("tc_office_roleNoun_" .. row.role)
    local cost = TheContractorOffice.getReleaseCost(member)
    local prompt
    if cost.redundancyPay > 0 then
        prompt = string.format(g_i18n:getText("tc_office_releaseConfirmRedundancy"), member.name, noun, cost.years,
            formatMoney(cost.total), formatMoney(cost.noticePay), formatWeeks(cost.noticeWeeks),
            formatMoney(cost.redundancyPay))
    else
        prompt = string.format(g_i18n:getText("tc_office_releaseConfirmNotice"), member.name, noun,
            TheContractorStaff.formatService(cost.years), formatMoney(cost.total),
            TheContractorStaff.formatNotice(cost.noticeWeeks))
    end

    local role = row.role
    YesNoDialog.show(function(target, clickOk)
        if clickOk then
            target:sendOfficeRequest(role, TheContractorOffice.REQUEST.RELEASE)
        end
    end, self, prompt)
end

-- Edit (066/077) and, when offered, Train. OptionDialog closes before its
-- callback runs, so the chosen action can open its own dialog.
function MenuContractor:onClickManageOffice()
    local row = self:getSelectedOfficeRow()
    local member = row ~= nil and row.member or nil
    if member == nil then
        return
    end

    local farmId = g_currentMission:getFarmId()
    local role = row.role
    local actions = {
        { text = g_i18n:getText("tc_editWorker_button"), run = function()
            self:openEditPerson(member, TCEditPersonDialog.KIND.WORKER)
        end },
    }
    if g_currentMission.TheContractor.Office:getTrainProblem(farmId, role) == nil then
        table.insert(actions, { text = string.format(g_i18n:getText("tc_office_trainButton"), member.level + 1),
            run = function()
                self:onClickTrainOffice(role)
            end })
    end

    local options = {}
    for _, action in ipairs(actions) do
        table.insert(options, action.text)
    end

    OptionDialog.show(function(index)
        local action = actions[index]
        -- Still the same person: the list could have refreshed meanwhile.
        local current = self:getSelectedOfficeRow()
        if action == nil or current == nil or current.member == nil or current.member.id ~= member.id then
            return
        end
        action.run()
    end, string.format(g_i18n:getText("tc_staff_managePrompt"), member.name), g_i18n:getText("tc_staff_manageTitle"),
        options)
end

-- Funds-check-then-confirm, like onClickBookTraining. The server re-checks.
function MenuContractor:onClickTrainOffice(role)
    local farmId = g_currentMission:getFarmId()
    local office = g_currentMission.TheContractor.Office
    local member = office:getMember(farmId, role)
    if member == nil or office:getTrainProblem(farmId, role) ~= nil then
        return
    end

    local cost = TheContractorOffice.getTrainCost(role, member.level)
    if not TheContractorOffice.canAfford(farmId, cost) then
        InfoDialog.show(string.format(g_i18n:getText("tc_office_trainCannotAfford"), formatMoney(cost)))
        return
    end

    YesNoDialog.show(function(target, clickOk)
        if clickOk then
            target:sendOfficeRequest(role, TheContractorOffice.REQUEST.TRAIN)
        end
    end, self, string.format(g_i18n:getText("tc_office_trainConfirm"), member.name, member.level + 1,
        formatMoney(cost), TheContractorOffice.getTrainDays(role, member.level)))
end

-- 090: FS25_AdvancedDamageSystem's workshop card (TCADSWorkshop.
-- openStaffMenu): the Staff tab's roster, on that office role's row if
-- there is one.
function MenuContractor:openOfficeRow(role, workerId)
    self:openPage()

    self:setSubCategory(MenuContractor.SUB_CATEGORY.STAFF)
    if self.staffView ~= "roster" then
        self.staffViewSelector:setState(1)
        self:onClickStaffView()
    end
    if role ~= nil and self:hasCompany() then
        for i, row in ipairs(self.officeRows) do
            if row.role == role then
                self.staffTable:setSelectedIndex(#self.rosterWorkers + i, true)
            end
        end
    end
    -- 091: a trade's worker.
    if workerId ~= nil and self:hasCompany() then
        for i, worker in ipairs(self.rosterWorkers) do
            if worker.id == workerId then
                self.staffTable:setSelectedIndex(i, true)
            end
        end
    end
    self:setMenuButtonInfoDirty()
end

-- Logbook (060) ------------------------------------------------------------

-- Vehicles view sort orders, cycled by btnLogbookSort.
MenuContractor.LOGBOOK_VEHICLE_SORTS = { "lastUsed", "hours", "faults", "name" }

local function getFieldName(fieldId)
    return TCFieldIds.getName(fieldId)
end

-- 100: a workshop job's entry - no field, crew or travel to speak of.
local function isWorkshopEntry(entry)
    local jobDef = TheContractorJobGeneration.JOB_TYPES[entry.jobType or ""]
    return jobDef ~= nil and jobDef.workshopJob == true
end

local function formatHours(hours)
    return string.format(g_i18n:getText("tc_logbook_hours"), hours or 0)
end

-- Who a crew member was: their name, "A player" for a player-driven job
-- nobody was seen driving, or a former employee.
local function getCrewName(member)
    if member.name ~= nil then
        return member.name
    end
    if member.role == TheContractorLogbook.ROLE.PLAYER then
        return g_i18n:getText("tc_logbook_aPlayer")
    end
    return g_i18n:getText("tc_calendar_formerWorker")
end

-- The jobs list's crew column: just how many (the details name them).
-- 216: observers aren't crew.
local function getCrewText(entry)
    local count = 0
    for _, member in ipairs(entry.crew) do
        if member.role ~= TheContractorLogbook.ROLE.OBSERVER then
            count = count + 1
        end
    end
    return count > 0 and tostring(count) or "-"
end

-- Who a vehicle history entry was: the driver, "Stolen" for a theft (069),
-- or "A player".
local function getVehicleEntryWho(entry)
    if entry.kind == TheContractorLogbook.KIND.THEFT then
        return g_i18n:getText("tc_logbook_stolen")
    end
    return entry.who or g_i18n:getText("tc_logbook_aPlayer")
end

-- The margin chip: money, or "Missed".
local function getMarginChip(entry)
    if entry.outcome == TheContractorLogbook.OUTCOME.MISSED then
        return g_i18n:getText("tc_logbook_missed"), "bad"
    end
    return formatMoney(TheContractorLogbook.getMargin(entry)), TheContractorLogbook.getMarginTone(entry)
end

-- Filters: everything, completed, missed, then one per person in the log.
function MenuContractor:buildLogbookJobFilters(entries)
    local filters = {
        { key = "all", text = g_i18n:getText("tc_logbook_filterAll") },
        { key = "completed", text = g_i18n:getText("tc_logbook_filterCompleted") },
        { key = "missed", text = g_i18n:getText("tc_logbook_filterMissed") },
    }
    local names, seen = {}, {}
    for _, entry in ipairs(entries) do
        for _, member in ipairs(entry.crew) do
            local name = getCrewName(member)
            if not seen[name] then
                seen[name] = true
                table.insert(names, name)
            end
        end
    end
    table.sort(names)
    for _, name in ipairs(names) do
        table.insert(filters, { key = "person", name = name, text = name })
    end
    return filters
end

local function matchesFilter(entry, filter)
    if filter.key == "completed" then
        return entry.outcome == TheContractorLogbook.OUTCOME.COMPLETED
    elseif filter.key == "missed" then
        return entry.outcome == TheContractorLogbook.OUTCOME.MISSED
    elseif filter.key == "person" then
        for _, member in ipairs(entry.crew) do
            if getCrewName(member) == filter.name then
                return true
            end
        end
        return false
    end
    return true
end

-- Every vehicle the farm owns that wears (no pallets or big bags). Each
-- row: { id (the vehicle's object id), record (nil if never logged),
-- vehicle, name, summary }.
function MenuContractor:buildLogbookVehicleRows(farmId, logbook)
    local rows = {}

    for _, vehicle in ipairs(g_currentMission.vehicleSystem.vehicles) do
        if TheContractorLogbook.isListedVehicle(vehicle, farmId) then
            table.insert(rows, {
                id = NetworkUtil.getObjectId(vehicle),
                record = logbook:getRecordForVehicle(vehicle),
                vehicle = vehicle,
                name = vehicle:getFullName(),
            })
        end
    end

    for _, row in ipairs(rows) do
        row.summary = row.record ~= nil and TheContractorLogbook.getVehicleSummary(row.record, farmId) or
            { jobs = 0, hours = 0, people = {}, faults = 0, wearCost = 0 }
    end

    local sort = MenuContractor.LOGBOOK_VEHICLE_SORTS[self.logbookVehicleSortIndex]
    local function lastUsed(row)
        local last = row.summary.last
        return last ~= nil and (last.endedAt or last.day * 1440) or -1
    end
    table.sort(rows, function(a, b)
        if sort == "hours" and a.summary.hours ~= b.summary.hours then
            return a.summary.hours > b.summary.hours
        elseif sort == "faults" and a.summary.faults ~= b.summary.faults then
            return a.summary.faults > b.summary.faults
        elseif sort ~= "name" and lastUsed(a) ~= lastUsed(b) then
            return lastUsed(a) > lastUsed(b)
        end
        if a.name ~= b.name then
            return a.name < b.name
        end
        return a.id < b.id
    end)
    return rows
end

-- Rebuilds whichever view's showing (keeping its highlight if it's still
-- listed, else the first row, like refreshCompletedJobsState) and its
-- details.
function MenuContractor:refreshLogbookState(farmId, logbook)
    self.logbookContent:setVisible(true)
    self.logbookViewSelector:setTexts({ g_i18n:getText("tc_logbook_viewJobs"),
        g_i18n:getText("tc_logbook_viewVehicles") })
    self.logbookViewSelector:setState(self.logbookView == "vehicles" and 2 or 1)

    local isJobs = self.logbookView ~= "vehicles"
    local count, selectedIndex = 0, nil
    -- reloadData re-raises the selection callback with the old index, which
    -- would overwrite the row asked for (e.g. a jump from the other view).
    local wantedJobId, wantedVehicleId = self.selectedLogbookJobId, self.selectedLogbookVehicleId

    if isJobs then
        local entries = logbook:getJobEntries(farmId)
        self.logbookJobFilters = self:buildLogbookJobFilters(entries)
        if self.logbookJobFilters[self.logbookJobFilterIndex] == nil then
            self.logbookJobFilterIndex = 1
        end
        local filter = self.logbookJobFilters[self.logbookJobFilterIndex]

        self.logbookJobs = {}
        for _, entry in ipairs(entries) do
            if matchesFilter(entry, filter) then
                table.insert(self.logbookJobs, entry)
            end
        end
        self.logbookJobTable:reloadData()

        count = #self.logbookJobs
        for i, entry in ipairs(self.logbookJobs) do
            if entry.jobId == wantedJobId then
                selectedIndex = i
            end
        end
        self.logbookListNote:setText(string.format(g_i18n:getText("tc_logbook_showing"), filter.text))
        self.btnLogbookFilter.text = string.format(g_i18n:getText("tc_logbook_filterButton"), filter.text)
        self.logbookEmptyText:setText(g_i18n:getText(#entries == 0 and "tc_logbook_noJobs" or "tc_logbook_noMatches"))
    else
        self.logbookVehicleRows = self:buildLogbookVehicleRows(farmId, logbook)
        self.logbookVehicleTable:reloadData()

        count = #self.logbookVehicleRows
        for i, row in ipairs(self.logbookVehicleRows) do
            if row.id == wantedVehicleId then
                selectedIndex = i
            end
        end
        local sortText = g_i18n:getText("tc_logbook_sort_" ..
            MenuContractor.LOGBOOK_VEHICLE_SORTS[self.logbookVehicleSortIndex])
        self.logbookListNote:setText(string.format(g_i18n:getText("tc_logbook_sortedBy"), sortText))
        self.btnLogbookSort.text = string.format(g_i18n:getText("tc_logbook_sortButton"), sortText)
        self.logbookEmptyText:setText(g_i18n:getText("tc_logbook_noVehicles"))
    end

    local hasItems = count > 0
    self.logbookJobsContainer:setVisible(isJobs and hasItems)
    self.logbookVehiclesContainer:setVisible(not isJobs and hasItems)
    self.logbookEmptyText:setVisible(not hasItems)

    if hasItems then
        selectedIndex = selectedIndex or 1
        if isJobs then
            self.logbookJobTable:setSelectedIndex(selectedIndex)
            self.selectedLogbookJobId = self.logbookJobs[selectedIndex].jobId
        else
            self.logbookVehicleTable:setSelectedIndex(selectedIndex)
            self.selectedLogbookVehicleId = self.logbookVehicleRows[selectedIndex].id
        end
    elseif isJobs then
        self.selectedLogbookJobId = nil
    else
        self.selectedLogbookVehicleId = nil
    end

    self:updateLogbookDetails()
end

function MenuContractor:onClickLogbookView()
    self.logbookView = self.logbookViewSelector:getState() == 2 and "vehicles" or "jobs"
    self:refreshLogbookState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Logbook)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:onClickLogbookFilter()
    self.logbookJobFilterIndex = self.logbookJobFilterIndex % math.max(1, #self.logbookJobFilters) + 1
    self:refreshLogbookState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Logbook)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:onClickLogbookSort()
    self.logbookVehicleSortIndex = self.logbookVehicleSortIndex % #MenuContractor.LOGBOOK_VEHICLE_SORTS + 1
    self:refreshLogbookState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Logbook)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:getSelectedLogbookJob()
    for _, entry in ipairs(self.logbookJobs) do
        if entry.jobId == self.selectedLogbookJobId then
            return entry
        end
    end
    return nil
end

function MenuContractor:getSelectedLogbookVehicleRow()
    for _, row in ipairs(self.logbookVehicleRows) do
        if row.id == self.selectedLogbookVehicleId then
            return row
        end
    end
    return nil
end

function MenuContractor:populateLogbookJobCell(index, cell)
    local entry = self.logbookJobs[index]
    if entry == nil then
        return
    end
    cell:getAttribute("date"):setText(TCCalendar.formatDayShort(entry.day))
    -- 100: a workshop job's row, like a live job's (getListTitle,
    -- getListFieldText): just its type, and a breakdown's field or "-".
    if isWorkshopEntry(entry) then
        cell:getAttribute("title"):setText(g_i18n:getText("tc_jobType_" .. entry.jobType))
        cell:getAttribute("field"):setText(entry.workshopFieldId ~= nil and getFieldName(entry.workshopFieldId) or
            "-")
    else
        cell:getAttribute("title"):setText(entry.title or "-")
        -- A number or "-", never words (a yard's or a machine's place is
        -- in the entry's details).
        cell:getAttribute("field"):setText(entry.location ~= nil and "-" or getFieldName(entry.fieldId))
    end
    cell:getAttribute("crew"):setText(getCrewText(entry))
    local chipText, tone = getMarginChip(entry)
    setChip(cell:getAttribute("marginChip"), cell:getAttribute("marginChipText"), chipText, tone)
end

function MenuContractor:populateLogbookVehicleCell(index, cell)
    local row = self.logbookVehicleRows[index]
    if row == nil then
        return
    end
    local last = row.summary.last
    cell:getAttribute("name"):setText(row.name)
    local lastWho = last ~= nil and (last.kind == TheContractorLogbook.KIND.THEFT and getVehicleEntryWho(last) or
        last.who or "-") or g_i18n:getText("tc_logbook_neverUsed")
    cell:getAttribute("lastUsedBy"):setText(lastWho)
    cell:getAttribute("lastUsed"):setText(last ~= nil and TCCalendar.formatDayShort(last.day) or "-")

    -- 069: a stolen vehicle's condition isn't known, just that it's gone.
    local lendRequests = g_currentMission.TheContractor.LendRequests
    if g_currentMission.TheContractor.Theft:isStolen(row.id) then
        setChip(cell:getAttribute("conditionChip"), cell:getAttribute("conditionChipText"),
            g_i18n:getText("tc_logbook_stolen"), "bad")
    elseif lendRequests ~= nil and lendRequests:isLentOut(row.id) then
        -- 227: with a farmer till it's back.
        setChip(cell:getAttribute("conditionChip"), cell:getAttribute("conditionChipText"),
            g_i18n:getText("tc_logbook_lent"), "info")
    else
        local snapshot = TCVehicleCondition.capture(row.vehicle)
        setChip(cell:getAttribute("conditionChip"), cell:getAttribute("conditionChipText"),
            TCVehicleCondition.getHeadline(snapshot) or "-", TCVehicleCondition.getTone(snapshot))
    end

    -- A fault found while it was in use this year.
    setChip(cell:getAttribute("faultChip"), cell:getAttribute("faultChipText"),
        row.summary.faults > 0 and g_i18n:getText("tc_logbook_faultChip") or nil, "bad")
end

function MenuContractor:populateLogbookDetailCell(index, cell)
    local row = self.logbookDetailRows[index]
    if row == nil then
        return
    end
    -- Kinds of row: a section title, a label/value pair, or a vehicle
    -- history line (four columns - their headings when isHeader).
    local isSection = row.section ~= nil
    local isHistory = row.history ~= nil
    local isPair = not isSection and not isHistory
    cell:getAttribute("surface"):setVisible(not isSection and not row.isHeader)
    cell:getAttribute("section"):setVisible(isSection)
    cell:getAttribute("section"):setText(row.section or "")
    cell:getAttribute("label"):setVisible(isPair)
    cell:getAttribute("label"):setText(row.label or "")
    cell:getAttribute("value"):setVisible(isPair)
    cell:getAttribute("value"):setText(row.value or "")
    for i = 1, 4 do
        local heading = cell:getAttribute("historyHeading" .. i)
        local value = cell:getAttribute("history" .. i)
        heading:setVisible(isHistory and row.isHeader == true)
        heading:setText(isHistory and row.history[i] or "")
        value:setVisible(isHistory and not row.isHeader)
        value:setText(isHistory and row.history[i] or "")
    end
    setChip(cell:getAttribute("chip"), cell:getAttribute("chipText"), not isSection and row.chip or nil, row.tone)
end

-- Fills the detail panel for the highlighted job or vehicle.
function MenuContractor:updateLogbookDetails()
    self:setMenuButtonInfoDirty()

    local title, chipText, chipTone = nil, nil, nil
    local rows = nil
    if self.logbookView == "vehicles" then
        local row = self:getSelectedLogbookVehicleRow()
        if row ~= nil then
            title = row.name
            rows = self:getLogbookVehicleRows(row)
        end
    else
        local entry = self:getSelectedLogbookJob()
        if entry ~= nil then
            title = entry.title
            chipText, chipTone = getMarginChip(entry)
            rows = self:getLogbookJobRows(entry)
        end
    end

    self.logbookDetailsBox:setVisible(rows ~= nil)
    self.logbookDetailRows = rows or {}
    self.logbookDetailIndex = nil
    self.logbookDetailTable:reloadData()
    if rows == nil then
        return
    end

    self.logbookDetailTitle:setText(title or "-")
    setChip(self.logbookDetailChip, self.logbookDetailChipText, chipText, chipTone)
    if #self.logbookDetailRows > 0 then
        self.logbookDetailTable:setSelectedIndex(1)
    end
end

-- The detail rows for a job entry: sections, then label/value rows with an
-- optional chip. Rows about a machine carry its vehicleId, for the
-- Vehicle log button.
function MenuContractor:getLogbookJobRows(entry)
    local rows = {}
    local function section(key)
        table.insert(rows, { section = g_i18n:getText(key) })
    end
    local function row(label, value, chip, tone, vehicleId)
        table.insert(rows, { label = label, value = value, chip = chip, tone = tone, vehicleId = vehicleId })
    end
    local function text(key)
        return g_i18n:getText(key)
    end

    local isMissed = entry.outcome == TheContractorLogbook.OUTCOME.MISSED
    local isWorkshop = isWorkshopEntry(entry)

    section("tc_logbook_sectionJob")
    row(text(isMissed and "tc_logbook_missedOn" or "tc_logbook_completedOn"), TCCalendar.formatDay(entry.day),
        text(isMissed and "tc_logbook_missed" or "tc_logbook_completed"), isMissed and "bad" or "good")
    local placeKey = entry.location ~= nil and "tc_logbook_machine" or "tc_logbook_field"
    -- 124: a farmer's yard.
    if entry.delivery ~= nil then
        placeKey = "tc_jobDetails_place"
    end
    row(text(placeKey), entry.location or getFieldName(entry.fieldId))
    if isMissed then
        row(text("tc_logbook_progress"), string.format("%d%%", math.floor(entry.completionPercentage or 0)))
    elseif entry.qualityScore ~= nil then
        row(text("tc_logbook_quality"), string.format("%d%%", entry.qualityScore),
            string.format("%d%%", entry.qualityScore), getQualityChipTone(entry.qualityScore))
    end
    if (entry.stuckInterventions or 0) > 0 then
        row(text("tc_logbook_interventions"), tostring(entry.stuckInterventions), nil, nil)
    end

    -- 100: the player works a workshop job, with no crew and no trip.
    if not isWorkshop then
        section("tc_logbook_sectionCrew")
        if #entry.crew == 0 then
            row("-", text("tc_logbook_notAllocated"))
        end
        for _, member in ipairs(entry.crew) do
            local chip, tone = nil, nil
            if member.rating ~= nil and entry.requiredSkillLevel ~= nil then
                chip = string.format(text("tc_logbook_ratingChip"), member.rating, entry.requiredSkillLevel)
                tone = member.rating >= entry.requiredSkillLevel and "good" or "warn"
            end
            row(text("tc_logbook_role_" .. (member.role or TheContractorLogbook.ROLE.OPERATOR)), getCrewName(member),
                chip, tone)
            -- Issue #16: what they got better at from the job.
            for _, grew in ipairs(member.growth or {}) do
                local statName = text("tc_growth_stat_" .. grew.stat)
                local value = grew.from ~= nil and string.format(text("tc_logbook_grewValue"), grew.from, grew.to,
                    statName) or string.format(text("tc_logbook_certifiedValue"), statName)
                row(text("tc_logbook_grew"), value, text("tc_logbook_grewChip"), "good")
            end
        end
        -- 094: whoever had it before it was unallocated.
        if entry.earlierCrew ~= nil then
            row(text("tc_logbook_earlierCrew"), entry.earlierCrew)
        end
    end

    if #entry.equipment > 0 then
        section("tc_logbook_sectionEquipment")
        for _, machine in ipairs(entry.equipment) do
            local chip, tone = nil, nil
            if TheContractorLogbook.hasFoundFault(machine) then
                chip, tone = text("tc_logbook_faultChip"), "bad"
            elseif machine.extraWear ~= nil then
                chip, tone = string.format(text("tc_logbook_extraWearChip"), machine.extraWear), "warn"
            end
            row(text("tc_logbook_machine"), machine.name or "?", chip, tone, machine.vehicleId)
            if machine.workerName ~= nil then
                row(text("tc_logbook_usedBy"), machine.workerName, nil, nil, machine.vehicleId)
            end
            for _, change in ipairs(TCVehicleCondition.getChangeRows(machine.startSnapshot, machine.endSnapshot)) do
                row(change.label, change.value, change.tone ~= nil and text("tc_logbook_faultShort") or nil, change.tone,
                    machine.vehicleId)
            end
            local hours = TCVehicleCondition.getHoursBetween(machine.startSnapshot, machine.endSnapshot)
            if hours ~= nil then
                row(text("tc_logbook_engineHours"), formatHours(hours), nil, nil, machine.vehicleId)
            end
            if machine.wash == TCJobConsequences.WASH.WASHED then
                row(text("tc_logbook_washed"), text("tc_logbook_yes"), nil, nil, machine.vehicleId)
            elseif machine.wash == TCJobConsequences.WASH.UNWASHED then
                row(text("tc_logbook_washed"), text("tc_logbook_no"), text("tc_logbook_dirtyChip"), "warn",
                    machine.vehicleId)
            end
            if TCVehicleCondition.hasWearCost(machine.startSnapshot, machine.endSnapshot) then
                row(text("tc_logbook_wearCost"), formatMoney(machine.wearCost), nil, nil, machine.vehicleId)
            end
        end
    end

    if not isWorkshop then
        section("tc_logbook_sectionTime")
        local function minutes(value)
            return value ~= nil and TheContractorJob.formatMinutes(value) or text("tc_logbook_notRecorded")
        end
        row(text("tc_logbook_travelOut"), minutes(entry.travelMinutes))
        row(text("tc_logbook_fieldwork"), minutes(entry.fieldMinutes))
        row(text("tc_logbook_returnWash"), minutes(entry.returnMinutes))
        if entry.travelMinutes ~= nil or entry.fieldMinutes ~= nil or entry.returnMinutes ~= nil then
            row(text("tc_logbook_total"), TheContractorJob.formatMinutes((entry.travelMinutes or 0) +
                (entry.fieldMinutes or 0) + (entry.returnMinutes or 0)))
        end
    end

    if #entry.supplies > 0 then
        section("tc_logbook_sectionSupplies")
        for _, supply in ipairs(entry.supplies) do
            local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(supply.fillTypeName)
            local amount = fillTypeIndex ~= nil and TCJobSupplies.formatAmount(fillTypeIndex, supply.liters) or
                string.format("%s %.0f", supply.fillTypeName, supply.liters)
            -- 158: what was used and its cost; an older entry only kept
            -- what was loaded from stock.
            if supply.cost ~= nil then
                row(text("tc_logbook_used"), string.format(text("tc_logbook_usedValue"), amount,
                    formatMoney(supply.cost)))
            else
                row(text("tc_logbook_loaded"), amount)
            end
        end
    end

    -- 124: the bales a farmer asked for, what went in and what was over.
    if entry.delivery ~= nil then
        local delivery = entry.delivery
        section("tc_logbook_sectionDelivery")
        row(text("tc_logbook_askedFor"), g_i18n:formatVolume(delivery.requiredLiters or 0, 0))
        row(text("tc_logbook_delivered"), g_i18n:formatVolume(delivery.deliveredLiters or 0, 0))
        -- 126: where a farmer's load went.
        if delivery.stationName ~= nil then
            row(text("tc_logbook_soldAt"), delivery.stationName)
        end
        -- 127: the farmer's machine that was refuelled.
        if delivery.machineName ~= nil then
            row(text("tc_logbook_machine"), delivery.machineName)
        end
        if (delivery.excessLiters or 0) > 0 then
            row(text("tc_logbook_excess"), string.format(text("tc_logbook_excessValue"),
                g_i18n:formatVolume(delivery.excessLiters, 0), formatMoney(delivery.excessPay or 0)))
        end
    end

    section("tc_logbook_sectionMoney")
    if entry.ownField then
        -- 203: the farm's own field: no price, no invoice.
        row(text("tc_logbook_for"), text("tc_ownJob_yourField"))
    else
        -- 204: another farm's posted job.
        if entry.customerFarmName ~= nil then
            row(text("tc_logbook_for"), entry.customerFarmName)
        end
        local agreed = formatMoney(entry.agreedPrice or entry.price)
        if entry.offeredPrice ~= nil and entry.agreedPrice ~= nil and math.floor(entry.offeredPrice + 0.5) ~=
                math.floor(entry.agreedPrice + 0.5) then
            agreed = string.format(text("tc_logbook_agreedFromOffered"), agreed, formatMoney(entry.offeredPrice))
        end
        row(text("tc_logbook_agreedPrice"), agreed)
    end

    if entry.ownField then
        -- Nothing to invoice.
    elseif isMissed then
        row(text("tc_logbook_invoice"), text("tc_logbook_notInvoiced"))
    else
        local invoice = TheContractorLogbook.getInvoice(entry)
        if invoice ~= nil then
            row(text("tc_logbook_invoice"), formatMoney(invoice.amount),
                g_i18n:getText("tc_finances_status_" .. invoice.status), INVOICE_STATUS_TONES[invoice.status] or "good")
        else
            row(text("tc_logbook_invoice"), formatMoney(entry.price), text("tc_finances_status_paid"), "good")
        end
    end

    row(text("tc_logbook_fuel"), string.format(text("tc_logbook_fuelValue"), formatMoney(entry.fuelCost),
        entry.fuelLiters or 0))
    -- 158: an estimate at the day's prices; none on an entry from before.
    local suppliesCost = TheContractorLogbook.getSuppliesCost(entry)
    if suppliesCost > 0 then
        row(text("tc_logbook_suppliesCost"), formatMoney(suppliesCost))
    end
    row(text("tc_logbook_labour"), entry.labourCost ~= nil and formatMoney(entry.labourCost) or
        text("tc_logbook_none"))
    -- ADS machines' wear has no cost (TCVehicleCondition.hasWearCost), so
    -- the row goes when every machine is one, and the margin says so.
    local pricedWear, unpricedWear = TheContractorLogbook.countWearCosts(entry)
    if pricedWear > 0 or unpricedWear == 0 then
        row(text("tc_logbook_machineWear"), entry.wearCost ~= nil and formatMoney(entry.wearCost) or
            text("tc_logbook_notRecorded"))
    end

    if entry.claim ~= nil then
        local cause = entry.claim.cause ~= nil and g_i18n:getText("tc_claims_cause_" .. entry.claim.cause) or "-"
        cause = (string.gsub(cause, "^%l", string.upper))
        row(text("tc_logbook_claim"), cause, text(entry.claim.insured and "tc_logbook_insured" or
            "tc_logbook_uninsured"), entry.claim.insured and "info" or "bad")
        row(text("tc_logbook_claimPaid"), string.format(text("tc_logbook_claimPaidValue"),
            formatMoney(entry.claim.paid), formatMoney(entry.claim.amount)))
    end

    local marginChip, marginTone = getMarginChip(entry)
    if entry.ownField then
        -- 203: earning nothing, its margin is what it cost.
        row(text(unpricedWear > 0 and "tc_logbook_ownCostNoAdsWear" or "tc_logbook_ownCost"),
            formatMoney(-TheContractorLogbook.getMargin(entry)), isMissed and marginChip or nil,
            isMissed and marginTone or nil)
    else
        row(text(unpricedWear > 0 and "tc_logbook_marginNoAdsWear" or "tc_logbook_margin"),
            formatMoney(TheContractorLogbook.getMargin(entry)), marginChip, marginTone)
    end

    if entry.reputation ~= nil then
        row(text("tc_logbook_reputation"), string.format("%+d", entry.reputation), nil, nil)
    end
    if entry.claim ~= nil and (entry.claim.reputationPenalty or 0) > 0 then
        row(text("tc_logbook_claimReputation"), string.format("%+d", -entry.claim.reputationPenalty), nil, nil)
    end

    return rows
end

-- "+3%" for a vehicle getting worse by a fraction, "-" for no change (or
-- better, after a repair) or nothing to compare.
local function formatWorse(delta)
    local points = delta ~= nil and math.floor(delta * 100 + 0.5) or 0
    if points <= 0 then
        return "-"
    end
    return string.format("+%d%%", points)
end

-- How long a vehicle history entry had the machine out, in in-game minutes:
-- the entry's own time, else its engine hours.
local function getEntryMinutes(entry)
    if entry.minutes ~= nil then
        return entry.minutes
    end
    local hours = TCVehicleCondition.getHoursBetween(entry.startSnapshot, entry.endSnapshot)
    return hours ~= nil and hours * 60 or 0
end

-- "62% (248 l)" for a vehicle's diesel tank, or nil if it hasn't one.
local function getFuelText(vehicle)
    local consumer = vehicle ~= nil and TCJobSupplies.getDieselConsumer(vehicle) or nil
    if consumer == nil then
        return nil
    end
    local capacity = vehicle:getFillUnitCapacity(consumer.fillUnitIndex) or 0
    local level = vehicle:getFillUnitFillLevel(consumer.fillUnitIndex) or 0
    if capacity <= 0 then
        return nil
    end
    return string.format(g_i18n:getText("tc_logbook_fuelLevel"), math.floor(100 * level / capacity + 0.5),
        g_i18n:formatVolume(level, 0))
end

-- The detail rows for a vehicle: how it is now, this year's summary, then
-- its history, one row a use (anything under MIN_SESSION_MINUTES left
-- out) under a row of column headings. History rows carry their jobId for
-- the Job log button.
function MenuContractor:getLogbookVehicleRows(vehicleRow)
    local rows = {}
    local function section(key)
        table.insert(rows, { section = g_i18n:getText(key) })
    end
    local function row(label, value, chip, tone, jobId)
        table.insert(rows, { label = label, value = value, chip = chip, tone = tone, jobId = jobId })
    end
    local function text(key)
        return g_i18n:getText(key)
    end

    local farmId = g_currentMission:getFarmId()
    local summary = vehicleRow.summary

    section("tc_logbook_sectionNow")
    local snapshot = TCVehicleCondition.capture(vehicleRow.vehicle)
    -- 069: missing while the police look for it.
    local lendRequests = g_currentMission.TheContractor.LendRequests
    if g_currentMission.TheContractor.Theft:isStolen(vehicleRow.id) then
        row(text("tc_logbook_status"), text("tc_logbook_stolen"), text("tc_logbook_stolen"), "bad")
    elseif lendRequests ~= nil and lendRequests:isLentOut(vehicleRow.id) then
        -- 227: with a farmer till it's back.
        row(text("tc_logbook_status"), text("tc_logbook_lent"), text("tc_logbook_lent"), "info")
    else
        row(text("tc_logbook_status"), text("tc_logbook_inFleet"), TCVehicleCondition.getHeadline(snapshot),
            TCVehicleCondition.getTone(snapshot))
    end
    for _, state in ipairs(TCVehicleCondition.getStateRows(snapshot)) do
        row(state.label, state.value, state.tone ~= nil and text("tc_logbook_faultShort") or nil, state.tone)
    end
    local fuel = getFuelText(vehicleRow.vehicle)
    if fuel ~= nil then
        row(text("tc_logbook_fuel"), fuel)
    end
    -- 267: whether Park all and Park now leave it alone.
    if #TCParking.getSlots(farmId) > 0 then
        local isNeverPark = g_currentMission.TheContractor.Parking:isNeverPark(farmId, vehicleRow.id)
        row(text("tc_parking_autoPark"), text(isNeverPark and "tc_logbook_no" or "tc_logbook_yes"))
    end

    -- 099: an ADS vehicle's known faults, one row each, so a long list
    -- isn't cut off.
    local faultNames = TCVehicleCondition.getKnownFaultNames(snapshot)
    if faultNames ~= nil then
        section("tc_logbook_activeFaults")
        for _, name in ipairs(faultNames) do
            row(name, "", text("tc_logbook_faultShort"), "bad")
        end
        if #faultNames == 0 then
            row(text("tc_logbook_none"), "")
        end
    end

    section("tc_logbook_sectionYear")
    row(text("tc_logbook_jobs"), tostring(summary.jobs))
    row(text("tc_logbook_engineHours"), formatHours(summary.hours))
    row(text("tc_logbook_faultsFound"), tostring(summary.faults), summary.faults > 0 and
        text("tc_logbook_faultChip") or nil, "bad")
    if TCVehicleCondition.hasWearCost(snapshot) then
        row(text("tc_logbook_wearCost"), formatMoney(summary.wearCost))
    end

    section("tc_logbook_sectionHistory")
    local entries = {}
    if vehicleRow.record ~= nil then
        for _, entry in ipairs(TheContractorLogbook.getVehicleEntries(vehicleRow.record, farmId)) do
            if getEntryMinutes(entry) >= TheContractorLogbook.MIN_SESSION_MINUTES then
                table.insert(entries, entry)
            end
        end
    end
    if #entries == 0 then
        row("-", text("tc_logbook_noHistory"))
        return rows
    end

    table.insert(rows, { history = { text("tc_logbook_columnMonth"), text("tc_logbook_columnDriver"),
        text("tc_logbook_columnDamage"), text("tc_logbook_columnWear") }, isHeader = true })
    for _, entry in ipairs(entries) do
        local damage, wear = TCVehicleCondition.getDeltas(entry.startSnapshot, entry.endSnapshot)
        local chip, tone = nil, nil
        if entry.outcome == TheContractorLogbook.OUTCOME.MISSED then
            chip, tone = text("tc_logbook_missed"), "bad"
        elseif entry.kind == TheContractorLogbook.KIND.THEFT then
            chip, tone = text("tc_logbook_recoveredChip"), "warn"
        elseif TheContractorLogbook.hasFoundFault(entry) then
            chip, tone = text("tc_logbook_faultChip"), "bad"
        elseif entry.wash == TCJobConsequences.WASH.UNWASHED then
            chip, tone = text("tc_logbook_dirtyChip"), "warn"
        end
        table.insert(rows, {
            history = { TCCalendar.formatDayShort(entry.day), getVehicleEntryWho(entry),
                formatWorse(damage), formatWorse(wear) },
            chip = chip,
            tone = tone,
            jobId = entry.jobId,
        })
    end

    return rows
end

-- Bottom bar: the filter or sort, plus the jump to the other view when
-- there's somewhere to jump to.
function MenuContractor:getLogbookButtonInfo()
    local buttons = { self.btnBack, self.btnNextPage, self.btnPrevPage }
    if self.logbookView == "vehicles" then
        table.insert(buttons, self.btnLogbookSort)
        if self:getLogbookJumpJobId() ~= nil then
            table.insert(buttons, self.btnLogbookOpenJob)
        end
        if #TCParking.getSlots(g_currentMission:getFarmId()) > 0 then
            table.insert(buttons, self.btnLogbookParking)
        end
    else
        table.insert(buttons, self.btnLogbookFilter)
        if self:getLogbookJumpVehicleId() ~= nil then
            table.insert(buttons, self.btnLogbookOpenVehicle)
        end
    end
    return buttons
end

-- Jobs view: the machine of the highlighted detail row, else the job's
-- first machine - as long as it's still on the farm.
function MenuContractor:getLogbookJumpVehicleId()
    local function isOnFarm(vehicleId)
        local vehicle = vehicleId ~= nil and NetworkUtil.getObject(vehicleId) or nil
        return vehicle ~= nil and not vehicle.isDeleted and vehicle.getOwnerFarmId ~= nil and
            vehicle:getOwnerFarmId() == g_currentMission:getFarmId()
    end

    local detail = self.logbookDetailRows[self.logbookDetailIndex or 0]
    if detail ~= nil and isOnFarm(detail.vehicleId) then
        return detail.vehicleId
    end
    local entry = self:getSelectedLogbookJob()
    for _, machine in ipairs(entry ~= nil and entry.equipment or {}) do
        if isOnFarm(machine.vehicleId) then
            return machine.vehicleId
        end
    end
    return nil
end

-- Vehicles view: the job of the highlighted history row, else the latest
-- job the vehicle was on - if it's still in the job log.
function MenuContractor:getLogbookJumpJobId()
    local logbook = g_currentMission.TheContractor.Logbook
    local farmId = g_currentMission:getFarmId()
    local detail = self.logbookDetailRows[self.logbookDetailIndex or 0]
    if detail ~= nil and detail.jobId ~= nil and logbook:getJobEntry(farmId, detail.jobId) ~= nil then
        return detail.jobId
    end
    local row = self:getSelectedLogbookVehicleRow()
    if row == nil or row.record == nil then
        return nil
    end
    for _, entry in ipairs(TheContractorLogbook.getVehicleEntries(row.record, farmId)) do
        if entry.jobId ~= nil and logbook:getJobEntry(farmId, entry.jobId) ~= nil then
            return entry.jobId
        end
    end
    return nil
end

function MenuContractor:onClickLogbookOpenVehicle()
    local vehicleId = self:getLogbookJumpVehicleId()
    if vehicleId == nil then
        return
    end
    self.logbookView = "vehicles"
    self.selectedLogbookVehicleId = vehicleId
    self:refreshLogbookState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Logbook)
    self:setMenuButtonInfoDirty()
end

-- 267: which machines are parked, and Park all, starting on this one.
function MenuContractor:onClickLogbookParking()
    TCParkingDialog.show(self.selectedLogbookVehicleId)
end

function MenuContractor:onClickLogbookOpenJob()
    local jobId = self:getLogbookJumpJobId()
    if jobId == nil then
        return
    end
    self.logbookView = "jobs"
    -- Unfiltered, so the job's sure to be listed.
    self.logbookJobFilterIndex = 1
    self.selectedLogbookJobId = jobId
    self:refreshLogbookState(g_currentMission:getFarmId(), g_currentMission.TheContractor.Logbook)
    self:setMenuButtonInfoDirty()
end

-- Supplies (064) -----------------------------------------------------------

-- How often the Supplies tab re-reads stock while it's showing.
MenuContractor.SUPPLIES_REFRESH_MS = 1000

-- Bar fills: the menu's green, or red when stock is low or jobs are held
-- for it (vanilla's production storage list does the same).
MenuContractor.BAR_COLORS = {
    normal = { 0.30, 0.62, 0.06, 1 },
    danger = { 0.75, 0.15, 0.08, 1 },
}

local function formatPercent(ratio)
    return string.format("%d%%", math.floor((ratio or 0) * 100 + 0.5))
end

-- A stock bar (tc_rowBarTrack + tc_rowBarFill): the fill's width is its
-- share of the track's. Hidden for a nil ratio. The fill only has a
-- default colour, so setting .color covers selected rows too.
local function setBar(track, fill, ratio, isDanger)
    local visible = ratio ~= nil
    track:setVisible(visible)
    fill:setVisible(visible and ratio > 0)
    if not visible or ratio <= 0 then
        return
    end
    local fullWidth = track.size[1]
    fill:setSize(math.max(fullWidth * math.min(ratio, 1), track.size[2]), nil)
    fill.color = isDanger and MenuContractor.BAR_COLORS.danger or MenuContractor.BAR_COLORS.normal
end

-- The views on offer: the farm's supplies always, then ADS's consumables
-- and spare parts each only if TCADSStock can read them.
function MenuContractor:getSuppliesViews()
    -- 233: and bales, the farm's to advertise and (279) farmers' to buy.
    local views = { "supplies", "bales" }
    if TCADSStock.hasConsumables() then
        table.insert(views, "adsConsumables")
    end
    if TCADSStock.hasPartsBoxes() then
        table.insert(views, "adsParts")
    end
    return views
end

local function getHeldJobsChip(supply)
    if #supply.heldJobs > 0 then
        return string.format(g_i18n:getText("tc_supplies_chipHeld"), #supply.heldJobs), "bad"
    end
    return nil, nil
end

-- A list row: { key, name, amountText, ratio, isDanger, chip, tone,
-- source } - a bar for a ratio, else the chip if there is one.
local function buildSupplyRow(supply)
    local row = {
        key = "supply:" .. tostring(supply.fillTypeName),
        name = supply.title,
        amountText = TCJobSupplies.formatQuantity(supply.fillTypeIndex, supply.amount),
        isDanger = supply.isLow or #supply.heldJobs > 0,
        supply = supply,
    }
    if supply.ratio ~= nil then
        row.ratio = supply.ratio
    else
        row.chip, row.tone = getHeldJobsChip(supply)
        if row.chip == nil then
            if supply.amount <= 0 then
                row.chip, row.tone = g_i18n:getText("tc_supplies_chipNone"), "warn"
            else
                row.chip, row.tone = g_i18n:getText("tc_supplies_chipPallets"), "neutral"
            end
        end
    end
    return row
end

local function formatADSAmount(item)
    if item.fillTypeIndex ~= nil then
        return TCJobSupplies.formatQuantity(item.fillTypeIndex, item.amount)
    end
    return string.format(g_i18n:getText("tc_supplies_pieces"), g_i18n:formatNumber(math.floor(item.amount)))
end

local function buildADSConsumableRow(item)
    local row = {
        key = "ads:" .. item.key,
        name = item.name,
        amountText = formatADSAmount(item),
        adsConsumable = item,
    }
    if item.capacity ~= nil then
        row.ratio = item.amount / item.capacity
        row.isDanger = row.ratio < TCSupplyStock.LOW_RATIO
    elseif item.isUsed then
        row.chip, row.tone = g_i18n:getText("tc_supplies_chipUsed"), "warn"
    end
    return row
end

-- A part's new/used row in its details, for packs and boxes alike.
local function addPartConditionRow(add, item)
    if item.isUsed then
        add.row(g_i18n:getText("tc_supplies_condition"), "",
            { chip = g_i18n:getText("tc_supplies_chipUsed"), tone = "warn" })
    else
        add.row(g_i18n:getText("tc_supplies_condition"), "",
            { chip = g_i18n:getText("tc_supplies_chipNew"), tone = "good" })
    end
end

local function getPartBoxName(item)
    if item.tierText == "" then
        return item.name
    end
    return string.format(g_i18n:getText("tc_supplies_partTier"), item.name, item.tierText)
end

local function buildADSPartRow(item)
    local row = {
        key = "part:" .. item.key,
        name = getPartBoxName(item),
        amountText = string.format(g_i18n:getText("tc_supplies_boxes"), item.count),
        adsPart = item,
    }
    if item.reserved ~= nil and item.reserved > 0 then
        row.chip, row.tone = string.format(g_i18n:getText("tc_supplies_chipReserved"), item.reserved), "info"
    elseif item.isUsed then
        row.chip, row.tone = g_i18n:getText("tc_supplies_chipUsed"), "warn"
    end
    return row
end

-- 233: a bale row: one of 124's fill types the farm holds or advertises,
-- with its holdings by size and its advert.
local function buildBaleRows(farmId)
    local rows = {}
    local holdings = TheContractorYardBales.getHoldings(farmId)
    local adverts = g_currentMission.TheContractor.BaleAdverts
    for _, fillTypeName in ipairs(TheContractorYardBales.FILL_TYPE_NAMES) do
        local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(fillTypeName)
        local held = fillTypeIndex ~= nil and TheContractorBaleAdverts.getHeldCount(holdings, fillTypeIndex) or 0
        local advert = adverts ~= nil and adverts:getAdvert(farmId, fillTypeName) or nil
        if fillTypeIndex ~= nil and (held > 0 or advert ~= nil) then
            local row = {
                key = "bale:" .. fillTypeName,
                name = g_fillTypeManager:getFillTypeTitleByIndex(fillTypeIndex),
                amountText = string.format(g_i18n:getText("tc_baleAdvert_bales"), held),
                bale = { fillTypeName = fillTypeName, fillTypeIndex = fillTypeIndex, held = held,
                    sizes = holdings[fillTypeIndex] or {}, advert = advert },
            }
            if advert ~= nil then
                row.chip, row.tone = g_i18n:getText("tc_baleAdvert_chipAdvertised"), "info"
            end
            table.insert(rows, row)
        end
    end
    -- 236: then the farm's supply agreements, one row each.
    local supply = g_currentMission.TheContractor.BaleSupply
    for _, agreement in ipairs(supply ~= nil and supply:getAgreements(farmId) or {}) do
        local farmers = g_currentMission.TheContractor.Farmers
        local person = farmers ~= nil and farmers:getPerson(agreement.farmerId) or nil
        local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(agreement.fillTypeName)
        local row = {
            key = "supply:" .. agreement.id,
            name = string.format(g_i18n:getText("tc_baleSupply_rowName"),
                fillTypeIndex ~= nil and g_fillTypeManager:getFillTypeTitleByIndex(fillTypeIndex) or agreement.fillTypeName,
                person ~= nil and person.name or g_i18n:getText("tc_inbox_customerUnknown")),
            amountText = string.format(g_i18n:getText("tc_baleAdvert_bales"), agreement.baleCount),
            agreement = agreement,
            personName = person ~= nil and person.name or g_i18n:getText("tc_inbox_customerUnknown"),
        }
        row.chip, row.tone = MenuContractor.getBaleSupplyChip(agreement)
        table.insert(rows, row)
    end
    return rows
end

-- 236: an agreement's chip: a delivery out, or just the agreement.
function MenuContractor.getBaleSupplyChip(agreement)
    if agreement.jobId ~= nil then
        return g_i18n:getText("tc_baleSupply_chipDue"), "warn"
    end
    return g_i18n:getText("tc_baleSupply_chipAgreement"), "info"
end

-- 279: a row for each farmer's bales for sale. problem is why the farm can't
-- buy even one of them (TheContractorBaleSales.PROBLEM), or nil.
local function buildBaleSaleRows(farmId)
    local rows = {}
    local sales = g_currentMission.TheContractor.BaleSales
    for _, lot in ipairs(sales:getLots(farmId)) do
        local person = g_currentMission.TheContractor.Farmers:getPerson(lot.farmerId)
        local fillTypeIndex = g_fillTypeManager:getFillTypeIndexByName(lot.fillTypeName)
        local problem = sales:getBuyProblem(farmId, lot.id, 1)
        local isRefused = problem == TheContractorBaleSales.PROBLEM.REFUSES
        table.insert(rows, {
            key = "lot:" .. lot.id,
            name = string.format(g_i18n:getText("tc_baleSupply_rowName"),
                g_fillTypeManager:getFillTypeTitleByIndex(fillTypeIndex), person.name),
            amountText = string.format(g_i18n:getText("tc_baleAdvert_bales"), lot.baleCount),
            chip = isRefused and g_i18n:getText("tc_baleSales_chipRefuses") or
                g_i18n:formatMoney(sales:getPricePerBale(farmId, lot), 0, true, true),
            tone = isRefused and "bad" or "neutral",
            lot = lot,
            personName = person.name,
            problem = problem,
        })
    end
    return rows
end

function MenuContractor:buildSuppliesRows(farmId)
    local rows = {}
    if self.suppliesView == "bales" then
        return buildBaleRows(farmId)
    elseif self.suppliesView == "adsConsumables" then
        for _, item in ipairs(TCADSStock.getConsumableRows(farmId)) do
            table.insert(rows, buildADSConsumableRow(item))
        end
    elseif self.suppliesView == "adsParts" then
        for _, item in ipairs(TCADSStock.getPartBoxRows(farmId)) do
            table.insert(rows, buildADSPartRow(item))
        end
    else
        for _, supply in ipairs(TCSupplyStock.getSupplies(farmId)) do
            table.insert(rows, buildSupplyRow(supply))
        end
    end
    return rows
end

MenuContractor.SUPPLIES_VIEW_TEXTS = {
    supplies = { view = "tc_supplies_viewSupplies", name = "tc_supplies_columnSupply",
        amount = "tc_supplies_columnStock", level = "tc_supplies_columnLevel", empty = "tc_supplies_empty" },
    -- Its two tables have their own columns, in the page's xml.
    bales = { view = "tc_supplies_viewBales" },
    adsConsumables = { view = "tc_supplies_viewAdsConsumables", name = "tc_supplies_columnItem",
        amount = "tc_supplies_columnStock", level = "tc_supplies_columnLevel", empty = "tc_supplies_emptyAdsConsumables" },
    adsParts = { view = "tc_supplies_viewAdsParts", name = "tc_supplies_columnPart",
        amount = "tc_supplies_columnStock", level = "tc_supplies_columnStatus", empty = "tc_supplies_emptyAdsParts" },
}

function MenuContractor:refreshSuppliesState(farmId)
    self.suppliesContent:setVisible(true)

    -- A view whose ADS functions went missing isn't offered; fall back to
    -- the farm's supplies.
    self.suppliesViews = self:getSuppliesViews()
    local viewIndex = 1
    local viewTexts = {}
    for i, view in ipairs(self.suppliesViews) do
        if view == self.suppliesView then
            viewIndex = i
        end
        table.insert(viewTexts, g_i18n:getText(MenuContractor.SUPPLIES_VIEW_TEXTS[view].view))
    end
    self.suppliesView = self.suppliesViews[viewIndex]
    self.suppliesViewSelector:setTexts(viewTexts)
    self.suppliesViewSelector:setState(viewIndex)

    -- The Bales view is two tables, the farm's own bales and farmers' for
    -- sale (279); every other view is one.
    local isBales = self.suppliesView == "bales"
    if not isBales then
        local texts = MenuContractor.SUPPLIES_VIEW_TEXTS[self.suppliesView]
        self.suppliesColumnName:setText(g_i18n:getText(texts.name))
        self.suppliesColumnAmount:setText(g_i18n:getText(texts.amount))
        self.suppliesColumnLevel:setText(g_i18n:getText(texts.level))
        self.suppliesEmptyText:setText(g_i18n:getText(texts.empty))
    end

    -- reloadData re-raises the selection callback with the old index, which
    -- would overwrite the row that was highlighted if the list has moved.
    local wantedKey = self.selectedSupplyKey
    self.suppliesRows = self:buildSuppliesRows(farmId)
    self.baleSaleRows = isBales and buildBaleSaleRows(farmId) or {}
    self.suppliesBalesContainer:setVisible(isBales)
    self.suppliesListContainer:setVisible(not isBales and #self.suppliesRows > 0)
    self.suppliesEmptyText:setVisible(not isBales and #self.suppliesRows == 0)
    self.suppliesBaleEmptyText:setVisible(#self.suppliesRows == 0)
    self.suppliesBaleSaleEmptyText:setVisible(#self.baleSaleRows == 0)

    local shown = isBales and {
        { list = self.suppliesBaleTable, rows = self.suppliesRows },
        { list = self.suppliesBaleSaleTable, rows = self.baleSaleRows },
    } or { { list = self.suppliesTable, rows = self.suppliesRows } }
    local activeTable = self.activeSupplyTable
    for _, entry in ipairs(shown) do
        entry.list:reloadData()
    end

    local selected, selectedIndex = MenuContractor.findSupplySelection(shown, wantedKey, activeTable)
    local focused = FocusManager:getFocusedElement()
    if selected ~= nil then
        self:setActiveSupplyTable(selected.list)
        if selected.list:getSelectedIndexInSection() ~= selectedIndex then
            selected.list:setSelectedIndex(selectedIndex)
        end
        self.selectedSupplyKey = selected.rows[selectedIndex].key
    else
        self.selectedSupplyKey = nil
    end
    -- The table with focus has emptied (a farmer's last bales bought): over
    -- to the other, or the view selector if there's nothing in either.
    for _, entry in ipairs(shown) do
        if entry.list == focused and #entry.rows == 0 then
            FocusManager:setFocus(selected ~= nil and selected.list or self.suppliesViewSelector)
        end
    end

    self:updateSupplyDetails()
    -- 233: the Bales view's buttons follow the highlighted row (and its
    -- advert), redrawn only when they change: the tab refreshes itself.
    local row = isBales and self:getSelectedSupplyRow() or nil
    local buttonKey = ""
    if row ~= nil and row.bale ~= nil then
        buttonKey = row.key .. (row.bale.advert ~= nil and ":advert" or "")
    elseif row ~= nil and (row.agreement ~= nil or row.lot ~= nil) then
        buttonKey = row.key .. (row.problem ~= nil and ":" .. row.problem or "")
    end
    if buttonKey ~= self.suppliesButtonKey then
        self.suppliesButtonKey = buttonKey
        self:setMenuButtonInfoDirty()
    end
end

-- Which of the shown tables ({ list, rows }) has the highlight, and its row:
-- the wanted key's, else the first row of the table that had it, else of the
-- first with any. Nil with nothing in any of them.
function MenuContractor.findSupplySelection(shown, wantedKey, activeTable)
    local fallback = nil
    for _, entry in ipairs(shown) do
        for i, row in ipairs(entry.rows) do
            if row.key == wantedKey then
                return entry, i
            end
        end
        if #entry.rows > 0 and (fallback == nil or entry.list == activeTable) then
            fallback = entry
        end
    end
    return fallback, fallback ~= nil and 1 or nil
end

-- Only the active table shows its highlighted row, focused or not, so the
-- Bales view never shows two. Left off the details goes back to it.
function MenuContractor:setActiveSupplyTable(list)
    self.activeSupplyTable = list
    for _, other in ipairs({ self.suppliesTable, self.suppliesBaleTable, self.suppliesBaleSaleTable }) do
        other.selectedWithoutFocus = other == list
        other:applyElementSelection()
    end
    FocusManager:linkElements(self.suppliesDetailTable, FocusManager.LEFT, list)
end

function MenuContractor:onClickSuppliesView()
    self.suppliesView = self.suppliesViews[self.suppliesViewSelector:getState()] or "supplies"
    self.selectedSupplyKey = nil
    self:refreshSuppliesState(g_currentMission:getFarmId())
end

function MenuContractor:getSelectedSupplyRow()
    for _, rows in ipairs({ self.suppliesRows, self.baleSaleRows }) do
        for _, row in ipairs(rows) do
            if row.key == self.selectedSupplyKey then
                return row
            end
        end
    end
    return nil
end

-- A row in either of the Bales view's tables.
function MenuContractor.populateBaleCell(row, cell)
    if row == nil then
        return
    end
    cell:getAttribute("name"):setText(row.name)
    cell:getAttribute("amount"):setText(row.amountText)
    setChip(cell:getAttribute("chip"), cell:getAttribute("chipText"), row.chip, row.tone)
end

function MenuContractor:populateSupplyCell(index, cell)
    local row = self.suppliesRows[index]
    if row == nil then
        return
    end
    cell:getAttribute("name"):setText(row.name)
    cell:getAttribute("amount"):setText(row.amountText)
    setBar(cell:getAttribute("barTrack"), cell:getAttribute("barFill"), row.ratio, row.isDanger)
    cell:getAttribute("percent"):setVisible(row.ratio ~= nil)
    cell:getAttribute("percent"):setText(row.ratio ~= nil and formatPercent(row.ratio) or "")
    setChip(cell:getAttribute("chip"), cell:getAttribute("chipText"), row.ratio == nil and row.chip or nil, row.tone)
end

-- A detail row's value, in px: with a bar or chip after it, and without.
MenuContractor.SUPPLIES_VALUE_WIDTHS = { beside = 250, alone = 460 }

function MenuContractor:populateSupplyDetailCell(index, cell)
    local row = self.suppliesDetailRows[index]
    if row == nil then
        return
    end
    local isSection = row.section ~= nil
    cell:getAttribute("surface"):setVisible(not isSection)
    cell:getAttribute("section"):setVisible(isSection)
    cell:getAttribute("section"):setText(row.section or "")
    cell:getAttribute("label"):setVisible(not isSection)
    cell:getAttribute("label"):setText(row.label or "")
    local ratio = not isSection and row.ratio or nil
    -- A value with no bar or chip after it has the rest of the row. Cells
    -- are reused, so it's set every time.
    local widths = MenuContractor.SUPPLIES_VALUE_WIDTHS
    local valueWidth = (ratio ~= nil or row.chip ~= nil) and widths.beside or widths.alone
    cell:getAttribute("value"):setSize(valueWidth * g_pixelSizeScaledX, nil)
    cell:getAttribute("value"):setVisible(not isSection)
    cell:getAttribute("value"):setText(row.value or "")
    setBar(cell:getAttribute("barTrack"), cell:getAttribute("barFill"), ratio, row.isDanger)
    cell:getAttribute("percent"):setVisible(ratio ~= nil)
    cell:getAttribute("percent"):setText(ratio ~= nil and formatPercent(ratio) or "")
    setChip(cell:getAttribute("chip"), cell:getAttribute("chipText"),
        not isSection and ratio == nil and row.chip or nil, row.tone)
end

-- "1,200 / 5,000 l": stored against capacity, in the fill type's unit.
local function formatStoredOf(fillTypeIndex, amount, capacity)
    return string.format(g_i18n:getText("tc_supplies_storedOf"), g_i18n:formatNumber(math.floor(amount)),
        TCJobSupplies.formatQuantity(fillTypeIndex, capacity))
end

-- Section titles and label/value rows, as in the Logbook's detail list,
-- plus an optional bar (ratio) per row.
local function newDetailRows()
    local rows = {}
    local builder = {}
    function builder.section(key)
        table.insert(rows, { section = g_i18n:getText(key) })
    end
    function builder.row(label, value, extra)
        local row = extra or {}
        row.label, row.value = label, value
        table.insert(rows, row)
    end
    return rows, builder
end

function MenuContractor:getSupplyDetailRows(supply)
    local rows, add = newDetailRows()
    local fillTypeIndex = supply.fillTypeIndex
    local text = function(key)
        return g_i18n:getText(key)
    end

    add.section("tc_supplies_sectionStock")
    add.row(text("tc_supplies_inStock"), TCJobSupplies.formatQuantity(fillTypeIndex, supply.amount))
    if supply.capacity ~= nil then
        add.row(text("tc_supplies_inStorage"), TCJobSupplies.formatQuantity(fillTypeIndex, supply.storedAmount))
        add.row(text("tc_supplies_capacity"), TCJobSupplies.formatQuantity(fillTypeIndex, supply.capacity))
        add.row(text("tc_supplies_freeSpace"),
            TCJobSupplies.formatQuantity(fillTypeIndex, math.max(supply.capacity - supply.storedAmount, 0)))
        add.row(text("tc_supplies_fillLevel"), formatPercent(supply.ratio), { ratio = supply.ratio or 0,
            isDanger = supply.isLow or #supply.heldJobs > 0 })
    else
        add.row(text("tc_supplies_capacity"), text("tc_supplies_noStorage"))
    end

    if #supply.storages > 0 then
        add.section("tc_supplies_sectionStorage")
        -- Each storage's bar is just how full it is: Low is judged on the
        -- whole supply (TCSupplyStock.getLowAmount), not one storage.
        for _, storage in ipairs(supply.storages) do
            local ratio = storage.capacity > 0 and storage.amount / storage.capacity or 0
            add.row(storage.name, formatStoredOf(fillTypeIndex, storage.amount, storage.capacity),
                { ratio = ratio, isDanger = false })
        end
    end

    if #supply.pallets > 0 then
        add.section("tc_supplies_sectionPallets")
        for _, group in ipairs(supply.pallets) do
            local labelKey = group.isStored and "tc_supplies_storedPalletGroup" or "tc_supplies_palletGroup"
            add.row(string.format(text(labelKey), group.name, group.count),
                TCJobSupplies.formatQuantity(fillTypeIndex, group.amount))
        end
    end

    if #supply.heldJobs > 0 then
        add.section("tc_supplies_sectionHeld")
        for _, job in ipairs(supply.heldJobs) do
            add.row(job:getLocationText(), job:getTypeText(),
                { chip = text("tc_supplies_chipWaiting"), tone = "bad" })
        end
    end

    return rows
end

function MenuContractor:getADSConsumableDetailRows(item)
    local rows, add = newDetailRows()
    local text = function(key)
        return g_i18n:getText(key)
    end

    add.section("tc_supplies_sectionStock")
    add.row(text("tc_supplies_inStock"), formatADSAmount(item))
    if item.tierText ~= "" then
        add.row(text("tc_supplies_quality"), item.tierText)
    end
    if item.kind == "pack" then
        addPartConditionRow(add, item)
    end
    if item.capacity ~= nil then
        local ratio = item.amount / item.capacity
        add.row(text("tc_supplies_capacity"), TCJobSupplies.formatQuantity(item.fillTypeIndex, item.capacity))
        add.row(text("tc_supplies_fillLevel"), formatPercent(ratio),
            { ratio = ratio, isDanger = ratio < TCSupplyStock.LOW_RATIO })
    end

    add.section("tc_supplies_sectionKept")
    for _, source in ipairs(item.sources) do
        if source.capacity ~= nil and source.capacity > 0 then
            local ratio = source.amount / source.capacity
            add.row(source.name, formatStoredOf(item.fillTypeIndex, source.amount, source.capacity),
                { ratio = ratio, isDanger = ratio < TCSupplyStock.LOW_RATIO })
        else
            local amount = { fillTypeIndex = item.fillTypeIndex, amount = source.amount }
            add.row(source.name, formatADSAmount(amount))
        end
    end

    return rows
end

function MenuContractor:getADSPartDetailRows(item)
    local rows, add = newDetailRows()
    local text = function(key)
        return g_i18n:getText(key)
    end

    add.section("tc_supplies_sectionStock")
    add.row(text("tc_supplies_boxCount"), string.format(text("tc_supplies_boxes"), item.count))
    if item.tierText ~= "" then
        add.row(text("tc_supplies_quality"), item.tierText)
    end
    addPartConditionRow(add, item)
    -- Without ADS's isReserved there's no telling free from reserved.
    if item.reserved ~= nil then
        add.row(text("tc_supplies_free"), string.format(text("tc_supplies_boxes"), item.count - item.reserved))
        add.row(text("tc_supplies_reserved"), string.format(text("tc_supplies_boxes"), item.reserved),
            item.reserved > 0 and { chip = text("tc_supplies_chipWorkOrder"), tone = "info" } or nil)
    end

    add.section("tc_supplies_sectionFits")
    for _, fit in ipairs(item.fits) do
        add.row(fit.vehicleName, string.format(text("tc_supplies_boxes"), fit.count))
    end

    return rows
end

-- 233: a bale row's details: the bales by size, and its advert.
function MenuContractor:getBaleDetailRows(bale)
    local rows, add = newDetailRows()
    local text = function(key)
        return g_i18n:getText(key)
    end
    add.section("tc_baleAdvert_sectionHeld")
    local sizes = {}
    for size in pairs(bale.sizes) do
        table.insert(sizes, size)
    end
    table.sort(sizes, function(a, b) return a > b end)
    for _, size in ipairs(sizes) do
        add.row(string.format(text("tc_baleAdvert_size"), g_i18n:formatVolume(size, 0)),
            string.format(text("tc_baleAdvert_bales"), bale.sizes[size]))
    end
    if #sizes == 0 then
        add.row(text("tc_baleAdvert_sectionHeld"), string.format(text("tc_baleAdvert_bales"), 0))
    end

    add.section("tc_baleAdvert_sectionAdvert")
    if bale.advert ~= nil then
        add.row(text("tc_baleAdvert_advertised"), string.format(text("tc_baleAdvert_bales"), bale.advert.baleCount))
        add.row(text("tc_baleAdvert_runsUntil"), string.format(text("tc_baleAdvert_endOf"),
            TCCalendar.formatMonth(bale.advert.endPeriodIndex - 1)))
    else
        add.row(text("tc_baleAdvert_sectionAdvert"), text("tc_baleAdvert_notAdvertised"))
    end
    return rows
end

-- 236: a supply agreement's details: who, what, when, and how it's going.
function MenuContractor:getBaleSupplyDetailRows(row)
    local rows, add = newDetailRows()
    local text = function(key)
        return g_i18n:getText(key)
    end
    local agreement = row.agreement
    local S = TheContractorBaleSupply
    add.section("tc_baleSupply_sectionAgreement")
    add.row(text("tc_baleSupply_farmer"), row.personName)
    add.row(text("tc_baleSupply_perDelivery"), string.format(text("tc_yardBales_deliveryValue"), agreement.baleCount,
        text("tc_yardBales_fill_" .. agreement.fillTypeName),
        g_i18n:formatVolume(agreement.baleCount * agreement.baleSize, 0)))
    add.row(text("tc_baleSupply_price"), g_i18n:formatMoney(S.getDeliveryPrice(agreement), 0, true, true))
    add.row(text("tc_baleSupply_when"), S.getAgreementWhenText(agreement))
    add.section("tc_baleSupply_sectionProgress")
    if agreement.jobId ~= nil then
        local job = g_currentMission.TheContractor.Jobs:getJob(agreement.farmId, agreement.jobId)
        add.row(text("tc_baleSupply_nextDelivery"), job ~= nil and
            string.format(text("tc_baleSupply_dueBy"), TCCalendar.formatDay(job.deadlineDay)) or "-",
            { chip = text("tc_baleSupply_chipDue"), tone = "warn" })
    else
        add.row(text("tc_baleSupply_nextDelivery"), S.getNextWindowText(agreement))
    end
    add.row(text("tc_baleSupply_deliveriesLeft"), string.format(text("tc_baleSupply_countOf"),
        agreement.deliveriesLeft, agreement.deliveriesTotal))
    add.row(text("tc_baleSupply_missed"), string.format(text("tc_baleSupply_countOf"), agreement.misses,
        S.MISSES_TO_END), agreement.misses > 0 and { chip = text("tc_baleSupply_chipMissed"), tone = "bad" } or nil)
    return rows
end

-- 124: whether the farmer's telehandler is there to use, for its detail row.
function MenuContractor.getFarmerKitText(hasKit, personName)
    if not hasKit then
        return g_i18n:getText("tc_yardBales_kitNone")
    end
    return string.format(g_i18n:getText("tc_yardBales_kitProvided"),
        personName or g_i18n:getText("tc_inbox_customerUnknown"))
end

-- 279: why the farm can't buy a farmer's bales, short enough for a detail row
-- (by TheContractorBaleSales.PROBLEM).
MenuContractor.BALE_SALE_REASONS = {
    refuses = "tc_baleSales_reason_refuses",
    busy = "tc_baleSales_reason_busy",
    funds = "tc_baleSales_reason_funds",
}

-- 279: a farmer's bales for sale: what they are, who has them and what they
-- cost beside the shop's.
function MenuContractor:getBaleSaleDetailRows(row)
    local rows, add = newDetailRows()
    local text = function(key)
        return g_i18n:getText(key)
    end
    local lot = row.lot
    local sales = g_currentMission.TheContractor.BaleSales
    local farmId = g_currentMission:getFarmId()
    -- Why Buy bales is greyed out, first of all.
    if row.problem ~= nil then
        add.row(text("tc_baleSales_cantBuy"), text(MenuContractor.BALE_SALE_REASONS[row.problem] or
            "tc_baleSales_problem_" .. row.problem))
    end
    add.section("tc_baleSales_sectionBales")
    add.row(text("tc_baleSales_available"), row.amountText)
    add.row(text("tc_baleSales_shape"), text(lot.isRoundbale and "tc_baleSales_round" or "tc_baleSales_square"))
    add.row(text("tc_baleSales_size"), g_i18n:formatVolume(lot.baleSize, 0))
    add.section("tc_baleSales_sectionPrice")
    add.row(text("tc_baleSales_perBale"), g_i18n:formatMoney(sales:getPricePerBale(farmId, lot) or 0, 0, true, true))
    add.row(text("tc_baleSales_shopPrice"),
        g_i18n:formatMoney(TheContractorBaleSales.getShopPricePerBale(lot) or 0, 0, true, true))
    add.section("tc_baleSales_sectionSeller")
    add.row(text("tc_baleSupply_farmer"), row.personName)
    local chipText, chipTone = g_currentMission.TheContractor.Relationships:getChip(farmId, lot.farmerId)
    add.row(text("tc_people_detailRelationship"), "", { chip = chipText, tone = chipTone })
    if row.problem ~= TheContractorBaleSales.PROBLEM.REFUSES then
        add.row(text("tc_baleSales_collectFrom"), text(TheContractorBaleSales.isFieldLot(lot) and
            "tc_baleSales_fromField" or "tc_baleSales_fromYard"))
        add.row(text("tc_yardBales_kitLabel"), MenuContractor.getFarmerKitText(TheContractorBaleSales.isKitFree(lot),
            row.personName))
    end
    return rows
end

-- The header chip for a supply: held jobs first, then how much is left.
local function getSupplyStatusChip(supply)
    local chip, tone = getHeldJobsChip(supply)
    if chip ~= nil then
        return chip, tone
    elseif supply.amount <= 0 then
        return g_i18n:getText("tc_supplies_chipOut"), "bad"
    elseif supply.isLow then
        return g_i18n:getText("tc_supplies_chipLow"), "warn"
    end
    return g_i18n:getText("tc_supplies_chipInStock"), "good"
end

-- Fills the detail panel for the highlighted row.
function MenuContractor:updateSupplyDetails()
    local row = self:getSelectedSupplyRow()
    local rows, chipText, chipTone = nil, nil, nil
    if row ~= nil then
        if row.supply ~= nil then
            rows = self:getSupplyDetailRows(row.supply)
            chipText, chipTone = getSupplyStatusChip(row.supply)
        elseif row.bale ~= nil then
            rows = self:getBaleDetailRows(row.bale)
            if row.bale.advert ~= nil then
                chipText, chipTone = g_i18n:getText("tc_baleAdvert_chipAdvertised"), "info"
            end
        elseif row.agreement ~= nil then
            rows = self:getBaleSupplyDetailRows(row)
            chipText, chipTone = MenuContractor.getBaleSupplyChip(row.agreement)
        elseif row.lot ~= nil then
            rows = self:getBaleSaleDetailRows(row)
            if row.problem == TheContractorBaleSales.PROBLEM.REFUSES then
                chipText, chipTone = g_i18n:getText("tc_baleSales_chipRefuses"), "bad"
            end
        elseif row.adsConsumable ~= nil then
            rows = self:getADSConsumableDetailRows(row.adsConsumable)
            if row.isDanger then
                chipText, chipTone = g_i18n:getText("tc_supplies_chipLow"), "warn"
            elseif row.adsConsumable.isUsed then
                chipText, chipTone = g_i18n:getText("tc_supplies_chipUsed"), "warn"
            end
        elseif row.adsPart ~= nil then
            rows = self:getADSPartDetailRows(row.adsPart)
            if row.adsPart.isUsed then
                chipText, chipTone = g_i18n:getText("tc_supplies_chipUsed"), "warn"
            end
        end
    end

    self.suppliesDetailsBox:setVisible(rows ~= nil)
    self.suppliesDetailRows = rows or {}
    self.suppliesDetailTable:reloadData()
    if rows == nil then
        return
    end

    self.suppliesDetailTitle:setText(row.name)
    setChip(self.suppliesDetailChip, self.suppliesDetailChipText, chipText, chipTone)
end

-- Every running campaign (they stack), one line each.
function MenuContractor:refreshAdvertisingState(farmId, advertising)
    local lines = {}
    for _, campaign in ipairs(advertising:getCampaigns(farmId)) do
        table.insert(lines, string.format(g_i18n:getText("tc_advertising_active"),
            g_i18n:getText("tc_advertising_" .. campaign.levelKey),
            TCAdvertisingDialog.formatMonthsLeft(TheContractorAdvertising.getMonthsUntil(campaign.expiresOnMonth))))
    end
    if #lines == 0 then
        self.textAdvertisingStatus:setText(g_i18n:getText("tc_advertising_none"))
    else
        self.textAdvertisingStatus:setText(table.concat(lines, "\n"))
    end
end

function MenuContractor:onClickCreateCompany()
    local farmId = g_currentMission:getFarmId()
    local company = g_currentMission.TheContractor.Company

    if company:hasCompany(farmId) then
        return
    end

    if not company:canCreateCompany(farmId) then
        InfoDialog.show(g_i18n:getText("tc_actions_cannotAfford"))
        return
    end

    -- 240: the name, the name style and a guide to the mod.
    TCCreateCompanyDialog.show(farmId, function(target)
        target:refreshCompanyState()
        target:setMenuButtonInfoDirty()
    end, self)
end

-- 282: its name and the job types it takes. The menu catches up by itself.
function MenuContractor:onClickConfigureCompany()
    if self:hasCompany() then
        TCConfigureCompanyDialog.show(g_currentMission:getFarmId())
    end
end

-- 245: a company from another save. The import redraws the menu itself.
function MenuContractor:onClickImportCompany()
    local farmId = g_currentMission:getFarmId()
    if not self:hasCompany() and TCCompanyImport.hasSources() then
        TCImportCompanyDialog.show(farmId)
    end
end

-- Auction (138) --------------------------------------------------------------

-- The auction announced or under way (every machine's synced copy), or nil.
function MenuContractor.getAuction()
    local tc = g_currentMission.TheContractor
    return tc ~= nil and tc.Auctions ~= nil and tc.Auctions:getAuction() or nil
end

-- The auction's lots as everyone sees them, by number: none until they're
-- out on its field.
function MenuContractor.getAuctionLots(auction)
    local site = g_currentMission.TheContractor.AuctionSite
    if auction == nil or site == nil or site.fieldId ~= auction.fieldId then
        return {}
    end
    return site:getLots()
end

-- The host's name, the field's and the sale's date.
local function getAuctionArgs(auction)
    local tc = g_currentMission.TheContractor
    local host = tc.Farmers ~= nil and tc.Farmers:getPerson(auction.hostFarmerId) or nil
    return host ~= nil and host.name or g_i18n:getText("tc_inbox_customerUnknown"),
        TCFieldIds.getName(auction.fieldId), formatMonotonicDay(auction.day)
end

-- What the tab was last drawn from: redrawn when a lot comes out, closes or
-- is settled, or the farm's bids change.
function MenuContractor:getAuctionSignature()
    local auction = MenuContractor.getAuction()
    if auction == nil then
        return "none"
    end
    local sale = g_currentMission.TheContractor.AuctionSale
    local farmId = g_currentMission:getFarmId()
    local parts = { auction.id, auction.state }
    for _, lot in ipairs(MenuContractor.getAuctionLots(auction)) do
        local bid = sale:getFarmBid(lot.number, farmId)
        -- And once its machine streams in, for its own configurations.
        table.insert(parts, sale:getDisplayState(lot, farmId) .. (bid ~= nil and bid.amount or "") ..
            (TCAuctionLotDialog.isLotStreamed(lot) and "s" or ""))
    end
    return table.concat(parts, ":")
end

-- Every farm's, company or not, on the sale day (isSubCategoryShown): the
-- auction's lots.
function MenuContractor:refreshAuctionState()
    self.auctionSignature = self:getAuctionSignature()
    local auction = MenuContractor.getAuction()
    local lots = MenuContractor.getAuctionLots(auction)
    local hasLots = #lots > 0
    self.auctionContent:setVisible(hasLots)
    self.auctionEmptyText:setVisible(not hasLots)
    if not hasLots then
        self.auctionLots = {}
        self.selectedAuctionLotNumber = nil
        -- The tab's only shown on the sale day: before the first lot's out,
        -- or once the auction's over while the menu's open.
        self.auctionEmptyText:setText(g_i18n:getText(auction ~= nil and "tc_auction_catalogueSettingOut" or
            "tc_auction_catalogueNone"))
        return
    end

    self.auctionSummaryText:setText(string.format(g_i18n:getText("tc_auction_catalogueSummary"),
        getAuctionArgs(auction)))

    -- reloadData re-raises the selection callback with the old index, so
    -- the wanted lot is held on to first (as the Supplies tab does).
    local wantedNumber = self.selectedAuctionLotNumber
    self.auctionLots = {}
    for i, lot in ipairs(lots) do
        self.auctionLots[i] = lot
    end
    self.auctionTable:reloadData()
    local selectedIndex = 1
    for i, lot in ipairs(self.auctionLots) do
        if lot.number == wantedNumber then
            selectedIndex = i
        end
    end
    if self.auctionTable:getSelectedIndexInSection() ~= selectedIndex then
        self.auctionTable:setSelectedIndex(selectedIndex)
    end
    self.selectedAuctionLotNumber = self.auctionLots[selectedIndex].number
    self:updateAuctionLotDetails()
end

function MenuContractor:getSelectedAuctionLot()
    for _, lot in ipairs(self.auctionLots) do
        if lot.number == self.selectedAuctionLotNumber then
            return lot
        end
    end
    return nil
end

-- How the farm sees a lot (139: its bid, the result), as its chip's text
-- and tone: the card's own.
local function getAuctionLotChip(lot)
    local _, text, tone = TCAuctionLotDialog.getState(lot, g_currentMission:getFarmId())
    return text, tone
end

function MenuContractor:populateAuctionLotCell(index, cell)
    local lot = self.auctionLots[index]
    if lot == nil then
        return
    end
    cell:getAttribute("number"):setText(tostring(lot.number))
    cell:getAttribute("name"):setText(TheContractorAuctionSite.getLotName(lot))
    cell:getAttribute("hours"):setText(TCAuctionLotDialog.formatHours(lot.hours))
    cell:getAttribute("guide"):setText(g_i18n:formatMoney(lot.guidePrice, 0, true, true))
    cell:getAttribute("closes"):setText(TheContractorAuctionSite.formatCloseTime(lot.closeMinute))
    local chipText, tone = getAuctionLotChip(lot)
    setChip(cell:getAttribute("chip"), cell:getAttribute("chipText"), chipText, tone)
end

-- The highlighted lot: the card's figures, as label/value rows under its
-- picture. Nothing ADS knows (099).
function MenuContractor:updateAuctionLotDetails()
    local lot = self:getSelectedAuctionLot()
    self.auctionDetailsBox:setVisible(lot ~= nil)
    if lot == nil then
        self.auctionDetailRows = {}
        self.auctionDetailTable:reloadData()
        self.auctionSpecsShownFor = nil
        return
    end
    -- The specifications column, once per lot (and again once its machine's
    -- streamed in), as the card does.
    local specsKey = lot.number .. ":" .. tostring(lot.vehicleId) .. ":" .. tostring(TCAuctionLotDialog.isLotStreamed(lot))
    if self.auctionSpecsShownFor ~= specsKey then
        self.auctionSpecsShownFor = specsKey
        self.auctionSpecElements = TCAuctionLotDialog.fillSpecs(self.auctionSpecsLayout, self.auctionSpecTemplate,
            self.auctionSpecElements, lot)
    end
    self.auctionDetailTitle:setText(string.format(g_i18n:getText("tc_auctionLot_title"), lot.number))
    local chipText, tone = getAuctionLotChip(lot)
    setChip(self.auctionDetailChip, self.auctionDetailChipText, chipText, tone)
    local storeItem = g_storeManager:getItemByXMLFilename(lot.xmlFilename)
    local hasImage = storeItem ~= nil and storeItem.imageFilename ~= nil
    self.auctionLotImage:setVisible(hasImage)
    if hasImage then
        self.auctionLotImage:setImageFilename(storeItem.imageFilename)
        self.auctionLotImage:setImageUVs(nil, unpack(Overlay.DEFAULT_UVS))
    end

    local rows = {}
    local function add(labelKey, value)
        table.insert(rows, { label = g_i18n:getText(labelKey), value = value })
    end
    table.insert(rows, { section = g_i18n:getText("tc_auctionLot_sectionMachine") })
    add("tc_auctionLot_machine", TheContractorFarmerFleet.getModelName(lot.xmlFilename))
    if lot.attachmentXml ~= nil then
        add("tc_auctionLot_attachment", TheContractorFarmerFleet.getModelName(lot.attachmentXml))
    end
    add("tc_auctionLot_hours", TCAuctionLotDialog.formatHours(lot.hours))
    add("tc_auctionLot_age", TCAuctionLotDialog.formatAge(lot.ageMonths))
    -- The machine's configurations as the shop names them (engine, tyres,
    -- ...), and its attachment's, once each has streamed in: added after
    -- the bidding, so that's never scrolled off.
    local function addConfigurations(sectionKey, xmlFilename, vehicleId)
        local configurations = TCAuctionLotDialog.getConfigurations(xmlFilename, vehicleId)
        if #configurations > 0 then
            table.insert(rows, { section = g_i18n:getText(sectionKey) })
            for _, configuration in ipairs(configurations) do
                table.insert(rows, { label = configuration.title, value = configuration.value })
            end
        end
    end
    table.insert(rows, { section = g_i18n:getText("tc_auctionLot_sectionBidding") })
    add("tc_auctionLot_guide", g_i18n:formatMoney(lot.guidePrice, 0, true, true))
    add("tc_auctionLot_closesLabel", TheContractorAuctionSite.formatCloseTime(lot.closeMinute))
    add("tc_auctionLot_bidding", chipText)
    -- 139: the farm's own bid and what became of it, as on the card.
    local farmId = g_currentMission:getFarmId()
    add("tc_auctionLot_yourBidLabel", TCAuctionLotDialog.getYourBidText(lot, farmId))
    addConfigurations("tc_auctionLot_sectionConfiguration", lot.xmlFilename, lot.vehicleId)
    if lot.attachmentXml ~= nil then
        addConfigurations("tc_auctionLot_sectionAttachmentConfiguration", lot.attachmentXml, lot.attachmentId)
    end
    local state = g_currentMission.TheContractor.AuctionSale:getDisplayState(lot, farmId)
    self.auctionDetailNote:setText(TCAuctionLotDialog.getNoteText(lot, farmId, state) or "")
    self.auctionDetailRows = rows
    self.auctionDetailTable:reloadData()
end

function MenuContractor:populateAuctionDetailCell(index, cell)
    local row = self.auctionDetailRows[index]
    if row == nil then
        return
    end
    local isSection = row.section ~= nil
    cell:getAttribute("surface"):setVisible(not isSection)
    cell:getAttribute("section"):setVisible(isSection)
    cell:getAttribute("section"):setText(row.section or "")
    cell:getAttribute("label"):setVisible(not isSection)
    cell:getAttribute("label"):setText(row.label or "")
    cell:getAttribute("value"):setVisible(not isSection)
    cell:getAttribute("value"):setText(row.value or "")
end

function MenuContractor:onClickAuctionShowOnMap()
    local auctions = g_currentMission.TheContractor.Auctions
    if auctions ~= nil and auctions:getAuction() ~= nil then
        auctions:showOnMap()
    end
end

-- Show (165) -------------------------------------------------------------------

-- The show announced or under way (every machine's synced copy), or nil.
function MenuContractor.getShow()
    local tc = g_currentMission.TheContractor
    return tc ~= nil and tc.Show ~= nil and tc.Show:getEvent() or nil
end

-- "1st", "2nd", "3rd", then "4th" and on (each placing's own key).
local function getPlacingText(placing)
    return string.format(g_i18n:getText("tc_show_placing" .. math.min(placing, 4)), placing)
end

-- A placing's farm or farmer, by name.
local function getPlacingWho(placing)
    if placing.farmId ~= nil and placing.farmId > 0 then
        local farm = g_farmManager:getFarmById(placing.farmId)
        return farm ~= nil and farm.name or "-"
    end
    local farmers = g_currentMission.TheContractor.Farmers
    local person = farmers ~= nil and placing.farmerId ~= nil and placing.farmerId > 0 and
        farmers:getPerson(placing.farmerId) or nil
    if person == nil and placing.who ~= nil then
        -- 191: a visiting ploughman.
        return placing.who
    end
    return person ~= nil and person.name or "-"
end

-- Every farm's, company or not, in the show's month (isSubCategoryShown):
-- the summary, the day's timetable, the farm's livestock entries (167) and
-- the results (this year's once they're in, last year's before).
function MenuContractor:refreshShowState()
    if self.showSummaryText == nil then
        return
    end
    local tc = g_currentMission.TheContractor
    local show = tc.Show
    local event = MenuContractor.getShow()
    local results = show ~= nil and show:getResults() or nil
    local today = g_currentMission.environment.currentMonotonicDay

    if event ~= nil then
        local host = tc.Farmers ~= nil and tc.Farmers:getPerson(event.hostFarmerId) or nil
        local summary = string.format(g_i18n:getText("tc_show_tabSummary"),
            host ~= nil and host.name or g_i18n:getText("tc_inbox_customerUnknown"),
            TCFieldIds.getName(event.fieldId), formatMonotonicDay(event.day))
        if event.ploughFieldId ~= nil and event.ploughFieldId ~= event.fieldId then
            summary = summary .. " " .. string.format(g_i18n:getText("tc_show_tabPloughField"),
                TCFieldIds.getName(event.ploughFieldId))
        end
        -- 188: one deadline for the animals, 09:30 on the day (the rest's
        -- in the entry rows' tooltips). 190: for a new class; a class on
        -- the timetable until it's called.
        if tc.ShowLivestock ~= nil and tc.ShowLivestock:isEntryWindow(event) then
            summary = summary .. " " .. string.format(g_i18n:getText("tc_show_tabEntriesClose"),
                TCShowRing.formatMinute(TheContractorShow.ENTRY_CLOSE_MINUTE))
        end
        self.showSummaryText:setText(summary)
    else
        self.showSummaryText:setText(g_i18n:getText("tc_show_tabOver"))
    end

    -- The timetable, each entry's state on the day; then the farm's entries.
    local rows = { { section = g_i18n:getText("tc_show_sectionTimetable") } }
    local hour = g_currentMission.environment.currentHour or 0
    local states = TheContractorShow.getTimetableStates(TheContractorShow.TIMETABLE, today,
        event ~= nil and event.day or today - 1, hour)
    for i, entry in ipairs(TheContractorShow.TIMETABLE) do
        local time = string.format("%02d:00", entry.hour)
        if entry.toHour ~= nil then
            time = string.format("%02d:00-%02d:00", entry.hour, entry.toHour)
        end
        table.insert(rows, { time = time, text = g_i18n:getText("tc_show_timetable_" .. entry.key), state = states[i] })
    end
    self:addShowRingRows(rows, event, today)
    self:addShowEntryRows(rows, event, today)
    self:addShowPloughRows(rows, event)
    self:addShowDayOffRows(rows, event)
    self:addShowStandsRows(rows, event, today)
    self:addShowThrowRows(rows, event, today)
    self.showTimetableRows = rows
    self.showTimetableTable:reloadData()

    -- The results: this show's once given, the last show's before. A
    -- section for each class (a competition's placings, by titleArg).
    local resultRows = {}
    local isThisShow = results ~= nil and event ~= nil and results.showId == event.id
    if results ~= nil then
        local titleKey = isThisShow and "tc_show_resultsTitle" or "tc_show_lastResultsTitle"
        if event == nil then
            titleKey = "tc_show_resultsTitle"
        end
        self.showResultsTitle:setText(string.format(g_i18n:getText(titleKey), formatMonotonicDay(results.day)))
        local lastGroup = nil
        for _, placing in ipairs(results.placings) do
            local group = (placing.titleKey or "") .. "|" .. (placing.titleArg or "")
            if group ~= lastGroup then
                lastGroup = group
                table.insert(resultRows, { section = show:getPlacingTitle(placing) })
            end
            table.insert(resultRows, { placing = placing })
        end
    else
        self.showResultsTitle:setText(g_i18n:getText("tc_show_resultsNoneTitle"))
    end
    self.showResultRows = resultRows
    self.showResultsTable:reloadData()
    self.showResultsEmptyText:setVisible(#resultRows == 0)
    local emptyKey = "tc_show_resultsNone"
    if event ~= nil and not isThisShow then
        emptyKey = "tc_show_resultsAt"
    end
    self.showResultsEmptyText:setText(string.format(g_i18n:getText(emptyKey), TheContractorShow.RESULTS_HOUR))
end

-- 188: the ring's timetable, once it's made (when entries close): each
-- class's time and name, done or in the ring now.
function MenuContractor:addShowRingRows(rows, event, today)
    local livestock = g_currentMission.TheContractor.ShowLivestock
    if livestock == nil or event == nil or livestock.showId ~= event.id or #livestock.timetable == 0 then
        return
    end
    table.insert(rows, { section = g_i18n:getText("tc_showRing_section") })
    local minute = math.floor((g_currentMission.environment.dayTime or 0) / 60000)
    local states = TCShowRing.getSlotStates(livestock.timetable, today, event.day, minute)
    for i, slot in ipairs(livestock.timetable) do
        local time = string.format("%s-%s", TCShowRing.formatMinute(slot.from), TCShowRing.formatMinute(slot.to))
        local title = TCShowClasses.getTitle(slot.key)
        table.insert(rows, { time = time, text = title, state = states[i], tipTitle = title, tip = time })
    end
end

-- 167: the farm's livestock entries (this show's, or the last one's until
-- the next is announced), or a line on entering.
function MenuContractor:addShowEntryRows(rows, event, today)
    local livestock = g_currentMission.TheContractor.ShowLivestock
    if livestock == nil then
        return
    end
    table.insert(rows, { section = g_i18n:getText("tc_show_sectionEntries") })
    local entries = livestock:getFarmEntries(g_currentMission:getFarmId())
    -- 188: how entering works, in a tooltip (the rows are short).
    local tipTitle, tip = nil, nil
    if event ~= nil and livestock:isEntryWindow(event) then
        tipTitle = g_i18n:getText("tc_showEntry_tipTitle")
        local deadline = TCShowRing.formatMinute(TheContractorShow.ENTRY_CLOSE_MINUTE)
        tip = string.format(g_i18n:getText("tc_showEntry_tip"), deadline)
    end
    for _, entry in ipairs(entries) do
        table.insert(rows, { entry = entry, tipTitle = TCShowClasses.getTitle(entry.classKey),
            tip = MenuContractor.getShowEntryRowText(entry) })
    end
    if #entries > 0 then
        return
    end
    local noteKey = "tc_showEntry_none"
    if event ~= nil and livestock:isEntryWindow(event) then
        noteKey = self:hasCompany() and "tc_showEntry_noneOpen" or "tc_showEntry_needCompany"
    elseif event ~= nil then
        noteKey = "tc_showEntry_noneClosed"
    end
    table.insert(rows, { note = g_i18n:getText(noteKey), tipTitle = tipTitle, tip = tip })
end

-- 172: once the farm's been asked about the staff's day off for this show
-- (and after, until the next): what it said.
local SHOW_DAY_OFF_CHIPS = {
    [TCShowDayOff.ANSWER.ASKED] = { key = "tc_showDayOff_chipAsked", tone = "warn" },
    [TCShowDayOff.ANSWER.YES] = { key = "tc_showDayOff_chipYes", tone = "good" },
    [TCShowDayOff.ANSWER.NO] = { key = "tc_showDayOff_chipNo", tone = "neutral" },
}

function MenuContractor:addShowDayOffRows(rows, event)
    local dayOff = g_currentMission.TheContractor.ShowDayOff
    if dayOff == nil or dayOff.showId == nil or (event ~= nil and dayOff.showId ~= event.id) then
        return
    end
    local chip = SHOW_DAY_OFF_CHIPS[dayOff:getAnswer(g_currentMission:getFarmId())]
    if chip == nil then
        return
    end
    table.insert(rows, { section = g_i18n:getText("tc_showDayOff_section") })
    table.insert(rows, { stand = { text = g_i18n:getText("tc_showDayOff_row"), chip = g_i18n:getText(chip.key),
        tone = chip.tone } })
end

-- 171: on the show's day (and after, until the next): whether the farm
-- came, the two stalls and the farmers about the showground, each with
-- what the farm's done there.
function MenuContractor:addShowStandsRows(rows, event, today)
    local tc = g_currentMission.TheContractor
    local stands = tc.ShowStands
    if stands == nil or event == nil or today < event.day or stands.showId ~= event.id then
        return
    end
    local farmId = g_currentMission:getFarmId()
    local visit = stands:getVisit(farmId)
    table.insert(rows, { section = g_i18n:getText("tc_showStands_section") })
    if visit ~= nil and visit.attended then
        table.insert(rows, { stand = { text = g_i18n:getText("tc_showStands_rowAttended") } })
    end
    local associationChip, associationTone = nil, nil
    if visit ~= nil and visit.joined then
        associationChip, associationTone = g_i18n:getText("tc_showStands_chipJoined"), "good"
    elseif tc.Association ~= nil and tc.Association:isMember(farmId) then
        associationChip, associationTone = g_i18n:getText("tc_showStands_chipMember"), "info"
    end
    table.insert(rows, { stand = { text = g_i18n:getText("tc_showStands_rowAssociation"), chip = associationChip,
        tone = associationTone } })
    table.insert(rows, { stand = { text = g_i18n:getText("tc_showStands_rowCareers"),
        chip = (visit ~= nil and visit.careers) and g_i18n:getText("tc_showStands_chipVisited") or nil, tone = "good" } })
    for _, id in ipairs(stands:getFarmersAtShow()) do
        local person = tc.Farmers ~= nil and tc.Farmers:getPerson(id) or nil
        if person ~= nil then
            local chip, tone = nil, "good"
            if stands:hasAsked(farmId, id) then
                chip = g_i18n:getText("tc_showStands_chipAsked")
            elseif stands:hasTalked(farmId, id) then
                chip = g_i18n:getText("tc_showStands_chipTalked")
            elseif id == event.hostFarmerId then
                chip, tone = g_i18n:getText("tc_showStands_chipHost"), "info"
            end
            table.insert(rows, { stand = { text = string.format(g_i18n:getText("tc_showStands_rowFarmer"), person.name),
                chip = chip, tone = tone } })
        end
    end
end

-- 205: on the show's day: the ball-throwing stall's price and the day's
-- leaderboard (its top LEADERBOARD_ROWS), the local player's own entry
-- marked.
MenuContractor.THROW_LEADERBOARD_ROWS = 10

function MenuContractor:addShowThrowRows(rows, event, today)
    local stall = g_currentMission.TheContractor.ShowThrow
    if stall == nil or event == nil or today < event.day or stall.showId ~= event.id then
        return
    end
    table.insert(rows, { section = g_i18n:getText("tc_showThrow_section") })
    local price = g_i18n:formatMoney(TheContractorShowThrow.getPrice(), 0, true, true)
    table.insert(rows, { note = string.format(g_i18n:getText("tc_showThrow_note"), price, TCShowThrow.CLOSE_HOUR),
        tipTitle = g_i18n:getText("tc_showThrow_section"),
        tip = string.format(g_i18n:getText("tc_showThrow_tip"), TCShowThrow.PRIZE_SCORE,
            TCShowThrow.CLOSE_HOUR) })
    local board = stall:getShowBoard(event)
    if #board == 0 then
        table.insert(rows, { note = g_i18n:getText("tc_showThrow_noScores") })
        return
    end
    local farmId = g_currentMission:getFarmId()
    local nickname = g_currentMission.playerNickname
    for i, entry in ipairs(board) do
        if i > MenuContractor.THROW_LEADERBOARD_ROWS then
            break
        end
        local mine = entry.farmId == farmId and farmId > 0 and entry.name == nickname
        table.insert(rows, { stand = {
            text = string.format(g_i18n:getText("tc_showThrow_row"), i, TheContractorShowThrow.getEntryName(entry)),
            chip = string.format(g_i18n:getText("tc_showThrow_points"), entry.score),
            tone = mine and "good" or "neutral",
        } })
    end
end

-- 169: the ploughing match: each plot, who's on it and how it stands (its
-- placing and score once the results are in), and the farm's best; or a
-- line on how to take part before the plots are out. 170: the farm's
-- entered worker first, or a line on entering one while entries are open.
function MenuContractor:addShowPloughRows(rows, event)
    local match = g_currentMission.TheContractor.PloughingMatch
    if match == nil then
        return
    end
    table.insert(rows, { section = g_i18n:getText("tc_ploughMatch_section") })
    -- 187: the show's sponsor, the kit every plot's lent in its tooltip.
    local kitNote, kitTip = MenuContractor.getPloughKitNote(match, event)
    if kitNote ~= nil then
        table.insert(rows, { note = kitNote, tipTitle = kitTip ~= nil and g_i18n:getText("tc_ploughMatch_section") or nil,
            tip = kitTip })
    end
    local farmId = g_currentMission:getFarmId()
    local showWorker = g_currentMission.TheContractor.ShowWorker
    local workerEntry = showWorker ~= nil and showWorker:getEntry(farmId) or nil
    if workerEntry ~= nil then
        table.insert(rows, { workerEntry = workerEntry })
    elseif event ~= nil and showWorker ~= nil and self:hasCompany() and
            TheContractorShow.isEntryOpen(event, g_currentMission.environment.currentMonotonicDay) then
        local by = formatMonotonicDay(event.entriesCloseDay)
        table.insert(rows, { note = string.format(g_i18n:getText("tc_showWorker_noteEnter"), by),
            tipTitle = g_i18n:getText("tc_showWorker_tipTitle"),
            tip = string.format(g_i18n:getText("tc_showWorker_tip"), by) })
    end
    local isThisShow = event ~= nil and match.showId == event.id
    if #match.plots > 0 and (isThisShow or event == nil) then
        for _, plot in ipairs(match.plots) do
            table.insert(rows, { plot = plot })
        end
    elseif event ~= nil then
        local row = { note = g_i18n:getText(self:hasCompany() and "tc_ploughMatch_noteTakePlot" or
            "tc_ploughMatch_noteNeedCompany") }
        if self:hasCompany() then
            row.tipTitle, row.tip = g_i18n:getText("tc_ploughMatch_tipTitleSelf"),
                g_i18n:getText("tc_ploughMatch_tipTakePlot")
        end
        table.insert(rows, row)
    end
    local best = match:getBest(farmId)
    if best ~= nil then
        table.insert(rows, { note = string.format(g_i18n:getText("tc_ploughMatch_best"), best.bestScore, best.wins,
            best.matches) })
    end
end

-- 187: the line naming the match's sponsor (a brand's title), and its
-- tooltip naming the kit (the store's names); without a sponsor's brand,
-- the kit on the line itself and no tooltip. nil before it's picked or for
-- another show.
function MenuContractor.getPloughKitNote(match, event)
    local kit = match.kitModels
    if kit == nil or (event ~= nil and match.showId ~= event.id) or g_storeManager == nil then
        return nil
    end
    local tractor = g_storeManager:getItemByXMLFilename(kit.tractorXml)
    local plough = g_storeManager:getItemByXMLFilename(kit.ploughXml)
    if tractor == nil or plough == nil then
        return nil
    end
    local brand = kit.sponsor ~= nil and g_brandManager ~= nil and g_brandManager:getBrandByName(kit.sponsor) or nil
    if brand ~= nil then
        return string.format(g_i18n:getText("tc_ploughMatch_sponsorShort"), brand.title),
            string.format(g_i18n:getText("tc_ploughMatch_sponsor"), brand.title, tractor.name, plough.name)
    end
    return string.format(g_i18n:getText("tc_ploughMatch_kit"), tractor.name, plough.name)
end

-- 169: a plot's line and chip: its number and who's on it; once the
-- results are in, its placing (or unplaced) and score.
local PLOUGH_STATE_CHIPS = {
    open = { key = "tc_ploughMatch_stateOpen", tone = "neutral" },
    taken = { key = "tc_ploughMatch_stateTaken", tone = "info" },
    finished = { key = "tc_ploughMatch_stateFinished", tone = "neutral" },
    farmer = { key = "tc_ploughMatch_stateFarmer", tone = "neutral" },
}

local function getShowPlotText(plot)
    local who = TheContractorPloughingMatch.getPlotWho(plot) or g_i18n:getText("tc_ploughMatch_nobody")
    local text = string.format(g_i18n:getText("tc_ploughMatch_plotLine"), plot.number, who)
    if plot.card ~= nil then
        text = string.format(g_i18n:getText("tc_ploughMatch_plotLineScore"), text, plot.card.total)
    elseif plot.progress ~= nil then
        -- 187: how much is ploughed, while the match is on.
        text = string.format(g_i18n:getText("tc_ploughMatch_plotLineProgress"), text, plot.progress)
    end
    return text
end

local function getShowPlotChip(plot, farmId)
    if plot.card ~= nil then
        if plot.card.placing ~= nil then
            return getPlacingText(plot.card.placing), plot.farmId == farmId and "good" or "neutral"
        end
        return g_i18n:getText("tc_showEntry_statusUnplaced"), "neutral"
    end
    local chip = PLOUGH_STATE_CHIPS[plot.state] or PLOUGH_STATE_CHIPS.open
    local tone = chip.tone
    if plot.farmId ~= nil and plot.farmId > 0 and plot.farmId == farmId then
        tone = "good"
    end
    return g_i18n:getText(chip.key), tone
end

-- 170: the farm's entered worker's chip: their plot's placing (or
-- unplaced) once the results are in, at the show on the day, else entered.
local function getShowWorkerChip(entry)
    local match = g_currentMission.TheContractor.PloughingMatch
    local plot = match ~= nil and match:getFarmPlot(entry.farmId) or nil
    if plot ~= nil and plot.workerId == entry.workerId and plot.card ~= nil then
        if plot.card.placing ~= nil then
            return getPlacingText(plot.card.placing), "good"
        end
        return g_i18n:getText("tc_showEntry_statusUnplaced"), "neutral"
    end
    local showWorker = g_currentMission.TheContractor.ShowWorker
    if showWorker ~= nil and showWorker:isAtShow(entry.farmId) then
        return g_i18n:getText("tc_showWorker_statusAtShow"), "good"
    end
    return g_i18n:getText("tc_showWorker_statusEntered"), "info"
end

-- A timetable entry's chip: done or on now (nothing for one to come).
local SHOW_STATE_CHIPS = {
    done = { key = "tc_show_stateDone", tone = "neutral" },
    now = { key = "tc_show_stateNow", tone = "good" },
}

-- 167: an entry's chip: its placing (or champion) once judged, else how it
-- stands.
local SHOW_ENTRY_CHIPS = {
    entered = { key = "tc_showEntry_statusEntered", tone = "info" },
    unplaced = { key = "tc_showEntry_statusUnplaced", tone = "neutral" },
    noShow = { key = "tc_showEntry_statusNoShow", tone = "warn" },
    sick = { key = "tc_showEntry_statusSick", tone = "bad" },
}

local function getShowEntryChip(entry)
    if entry.champion then
        return g_i18n:getText("tc_showEntry_statusChampion"), "good"
    end
    if entry.placing ~= nil then
        return getPlacingText(entry.placing), "good"
    end
    local chip = SHOW_ENTRY_CHIPS[entry.status] or SHOW_ENTRY_CHIPS.entered
    return g_i18n:getText(chip.key), chip.tone
end

-- What an entry is: its animal's name (or RL key), else the husbandry it
-- came from (a herd's, as entered).
local function getShowEntryWhat(entry)
    if entry.name ~= nil or entry.animalKey ~= nil then
        return entry.name or entry.animalKey
    end
    if entry.entrant ~= nil then
        return entry.entrant
    end
    local husbandry = entry.husbandryId ~= nil and NetworkUtil.getObject(entry.husbandryId) or nil
    if TCShowAnimals.isHusbandry(husbandry) then
        return string.format(g_i18n:getText("tc_showEntry_fromHusbandry"), TCShowAnimals.getHusbandryName(husbandry))
    end
    return nil
end

-- An entry's row: its class, what it is and (188) when it's judged.
function MenuContractor.getShowEntryRowText(entry)
    local title = TCShowClasses.getTitle(entry.classKey)
    local what = getShowEntryWhat(entry)
    local text = what ~= nil and string.format("%s: %s", title, what) or title
    local livestock = g_currentMission.TheContractor.ShowLivestock
    local slot = livestock ~= nil and TCShowRing.findSlot(livestock.timetable, entry.classKey) or nil
    if slot ~= nil then
        text = string.format(g_i18n:getText("tc_showEntry_atTime"), text, TCShowRing.formatMinute(slot.from))
    end
    return text
end

function MenuContractor:populateShowTimetableCell(index, cell)
    local row = self.showTimetableRows[index]
    if row == nil then
        return
    end
    local isSection = row.section ~= nil
    local isTimetable = row.time ~= nil
    local isEntry = row.entry ~= nil or row.note ~= nil or row.plot ~= nil or row.workerEntry ~= nil or
        row.stand ~= nil
    cell:getAttribute("surface"):setVisible(not isSection)
    cell:getAttribute("section"):setVisible(isSection)
    cell:getAttribute("section"):setText(row.section or "")
    cell:getAttribute("time"):setVisible(isTimetable)
    cell:getAttribute("text"):setVisible(isTimetable)
    cell:getAttribute("entry"):setVisible(isEntry)
    local chipText, tone = nil, nil
    if isTimetable then
        cell:getAttribute("time"):setText(row.time)
        cell:getAttribute("text"):setText(row.text)
        local chip = SHOW_STATE_CHIPS[row.state]
        if chip ~= nil then
            chipText, tone = g_i18n:getText(chip.key), chip.tone
        end
    elseif row.entry ~= nil then
        cell:getAttribute("entry"):setText(MenuContractor.getShowEntryRowText(row.entry))
        chipText, tone = getShowEntryChip(row.entry)
    elseif row.plot ~= nil then
        cell:getAttribute("entry"):setText(getShowPlotText(row.plot))
        chipText, tone = getShowPlotChip(row.plot, g_currentMission:getFarmId())
    elseif row.workerEntry ~= nil then
        local showWorker = g_currentMission.TheContractor.ShowWorker
        local name = showWorker:getWorkerName(row.workerEntry.farmId, row.workerEntry.workerId) or row.workerEntry.name
        cell:getAttribute("entry"):setText(string.format(g_i18n:getText("tc_showWorker_entryLine"), name or "-"))
        chipText, tone = getShowWorkerChip(row.workerEntry)
    elseif row.stand ~= nil then
        -- 171.
        cell:getAttribute("entry"):setText(row.stand.text)
        chipText, tone = row.stand.chip, row.stand.tone
    else
        cell:getAttribute("entry"):setText(row.note or "")
    end
    setChip(cell:getAttribute("chip"), cell:getAttribute("chipText"), chipText, tone)
end

function MenuContractor:populateShowResultCell(index, cell)
    local row = self.showResultRows[index]
    if row == nil then
        return
    end
    local isSection = row.section ~= nil
    cell:getAttribute("surface"):setVisible(not isSection)
    cell:getAttribute("section"):setVisible(isSection)
    cell:getAttribute("section"):setText(row.section or "")
    for _, name in ipairs({ "placing", "entrant", "who", "prize" }) do
        cell:getAttribute(name):setVisible(not isSection)
    end
    if isSection then
        return
    end
    local placing = row.placing
    cell:getAttribute("placing"):setText(getPlacingText(placing.placing))
    cell:getAttribute("entrant"):setText(placing.entrant or "")
    cell:getAttribute("who"):setText(getPlacingWho(placing))
    -- What a farm was paid; a farmer's prize as it stands.
    local amount = placing.paid
    if placing.farmId == nil or placing.farmId <= 0 then
        amount = TheContractorShow.scalePrize(placing.prize or 0)
    end
    cell:getAttribute("prize"):setText(g_i18n:formatMoney(amount or 0, 0, true, true))
end

-- The bottom bar: Show on map while there's a show; Enter while entries are
-- open (a company's; 188: or late, animals only); on a highlighted entry
-- (170: or the entered worker), Withdraw while it could be entered, or the
-- Judge's card once it's been judged.
function MenuContractor:getShowButtonInfo()
    local buttons = { self.btnBack, self.btnNextPage, self.btnPrevPage }
    local event = MenuContractor.getShow()
    local livestock = g_currentMission.TheContractor.ShowLivestock
    local isOpen = event ~= nil and
        TheContractorShow.isEntryOpen(event, g_currentMission.environment.currentMonotonicDay)
    local animalsOpen = event ~= nil and livestock ~= nil and livestock:isEntryWindow(event)
    if event ~= nil then
        table.insert(buttons, self.btnShowShowOnMap)
        if (isOpen or animalsOpen) and self:hasCompany() then
            table.insert(buttons, self.btnShowEnter)
        end
    end
    local entry = self:getHighlightedShowEntry()
    if self:getHighlightedShowWorkerEntry() ~= nil and isOpen then
        table.insert(buttons, self.btnShowWithdraw)
    end
    if entry ~= nil then
        if event ~= nil and livestock ~= nil and livestock:getWindowProblem(event, entry.classKey) == nil then
            table.insert(buttons, self.btnShowWithdraw)
        elseif entry.status ~= TheContractorShowLivestock.STATUS.ENTERED then
            table.insert(buttons, self.btnShowCard)
        end
    end
    -- 169: any plot's scorecard once the results are in (farmers' too).
    local plot = self:getHighlightedShowPlot()
    if plot ~= nil and plot.card ~= nil then
        table.insert(buttons, self.btnShowPloughCard)
    end
    return buttons
end

function MenuContractor:getHighlightedShowPlot()
    local row = self.showTimetableRows[self.showHighlightedIndex or 0]
    return row ~= nil and row.plot or nil
end

-- 169: a plot's scorecard: its placing and score, the time it took, then
-- 168's parts, each its marks out of its weight (one that couldn't be
-- measured left out). Never a farmer's skill.
function MenuContractor.getShowPloughCardText(plot)
    local card = plot.card
    local who = TheContractorPloughingMatch.getPlotWho(plot) or g_i18n:getText("tc_ploughMatch_nobody")
    local outcome = card.placing ~= nil and g_i18n:getText(TheContractorShow.getPlacingNameKey(card.placing)) or
        g_i18n:getText("tc_ploughMatch_unplacedName")
    local lines = {
        string.format(g_i18n:getText("tc_ploughMatch_cardHeader"), plot.number, who, outcome),
        string.format(g_i18n:getText("tc_ploughMatch_cardTotal"), card.total, math.floor((card.minutes or 0) + 0.5)),
    }
    for _, name in ipairs(TCPloughScore.PARTS) do
        local part = card.parts[name]
        if part ~= nil then
            table.insert(lines, string.format(g_i18n:getText("tc_ploughMatch_cardLine"),
                g_i18n:getText("tc_ploughMatch_part_" .. name), part.marks, part.max))
        end
    end
    return table.concat(lines, "\n")
end

function MenuContractor:onClickShowPloughCard()
    local plot = self:getHighlightedShowPlot()
    if plot ~= nil and plot.card ~= nil then
        InfoDialog.show(MenuContractor.getShowPloughCardText(plot))
    end
end

function MenuContractor:getHighlightedShowEntry()
    local row = self.showTimetableRows[self.showHighlightedIndex or 0]
    return row ~= nil and row.entry or nil
end

-- 170.
function MenuContractor:getHighlightedShowWorkerEntry()
    local row = self.showTimetableRows[self.showHighlightedIndex or 0]
    return row ~= nil and row.workerEntry or nil
end

function MenuContractor:onClickShowShowOnMap()
    local show = g_currentMission.TheContractor.Show
    if show ~= nil and show:getEvent() ~= nil then
        show:showOnMap()
    end
end

-- Enter: animals (167) or, 170, a worker in the ploughing match (188: only
-- animals once entries have closed, late).
function MenuContractor:onClickShowEnter()
    local event = MenuContractor.getShow()
    if event ~= nil and not TheContractorShow.isEntryOpen(event, g_currentMission.environment.currentMonotonicDay) then
        self:enterShowAnimals()
        return
    end
    local options = { g_i18n:getText("tc_showEntry_optionAnimals"), g_i18n:getText("tc_showEntry_optionWorker") }
    OptionDialog.show(function(index)
        if index == 1 then
            self:enterShowAnimals()
        elseif index == 2 then
            self:pickShowWorker()
        end
    end, g_i18n:getText("tc_showEntry_pickWhat"), g_i18n:getText("tc_showEntry_title"), options)
end

-- 170: a worker for the ploughing match, from the roster, with what
-- counts (their tillage and mid-size tractor experience). Checked here as
-- the server will (ShowWorker:getEntryProblem), then sent; the list catches
-- up when the server's answer lands.
function MenuContractor:pickShowWorker()
    local farmId = g_currentMission:getFarmId()
    local roster = g_currentMission.TheContractor.Staff:getRoster(farmId)
    table.sort(roster, function(a, b) return a.name < b.name end)
    if #roster == 0 then
        InfoDialog.show(g_i18n:getText("tc_showWorker_noWorkers"))
        return
    end
    local options = {}
    for _, worker in ipairs(roster) do
        table.insert(options, string.format(g_i18n:getText("tc_showWorker_workerOption"), worker.name,
            worker:getSkill("tillage"), tostring(worker:getTierCapability(TheContractorShowWorker.getKitTier()))))
    end
    OptionDialog.show(function(index)
        local worker = roster[index]
        if worker == nil then
            return
        end
        local problem = g_currentMission.TheContractor.ShowWorker:getEntryProblem(farmId, worker.id)
        if problem ~= nil then
            InfoDialog.show(g_i18n:getText(problem))
            return
        end
        g_client:getServerConnection():sendEvent(TCShowEntryEvent.newEnterWorker(farmId, worker.id))
        self:refreshShowState()
    end, g_i18n:getText("tc_showWorker_pickWorker"), g_i18n:getText("tc_showEntry_title"), options)
end

-- 167: entering animals: a barn or (188) a livestock trailer of the
-- farm's (picked first when it has more than one), then the entry form
-- (TCShowEntryDialog): its animals in a table with what the judge reads,
-- several entered at once. The list catches up when the server's answers
-- land.
function MenuContractor:enterShowAnimals()
    local farmId = g_currentMission:getFarmId()
    local sources = TCShowAnimals.getFarmSources(farmId)
    if #sources == 0 then
        InfoDialog.show(g_i18n:getText("tc_showEntry_noHusbandries"))
        return
    end
    local function open(source)
        TCShowEntryDialog.show(farmId, source, function(target)
            target:refreshShowState()
        end, self)
    end
    if #sources == 1 then
        open(sources[1])
        return
    end
    local options = {}
    for _, source in ipairs(sources) do
        local count = 0
        for _, read in ipairs(TCShowAnimals.readSource(source)) do
            count = count + read.count
        end
        local key = TCShowAnimals.isTrailer(source) and "tc_showEntry_trailerOption" or
            "tc_showEntry_husbandryOption"
        table.insert(options, string.format(g_i18n:getText(key), TCShowAnimals.getSourceName(source), count))
    end
    OptionDialog.show(function(index)
        local source = sources[index]
        if source ~= nil then
            open(source)
        end
    end, g_i18n:getText("tc_showEntry_pickHusbandry"), g_i18n:getText("tc_showEntry_title"), options)
end

function MenuContractor:onClickShowWithdraw()
    local farmId = g_currentMission:getFarmId()
    -- 170: the entered worker.
    local workerEntry = self:getHighlightedShowWorkerEntry()
    if workerEntry ~= nil then
        local name = g_currentMission.TheContractor.ShowWorker:getWorkerName(workerEntry.farmId, workerEntry.workerId)
        YesNoDialog.show(function(_, yes)
            if yes then
                g_client:getServerConnection():sendEvent(TCShowEntryEvent.newWithdrawWorker(farmId))
            end
        end, self, string.format(g_i18n:getText("tc_showWorker_withdrawConfirm"), name or workerEntry.name or "-"))
        return
    end
    local entry = self:getHighlightedShowEntry()
    if entry == nil then
        return
    end
    YesNoDialog.show(function(_, yes)
        if yes then
            g_client:getServerConnection():sendEvent(TCShowEntryEvent.newWithdraw(farmId, entry.id))
        end
    end, self, string.format(g_i18n:getText("tc_showEntry_withdrawConfirm"), TCShowClasses.getTitle(entry.classKey)))
end

-- 167: a stat on the judge's card, as the player reads it.
function MenuContractor.formatShowStat(stat)
    local value = stat.value
    if stat.key == "breeding" then
        return g_i18n:getText("tc_showStatValue_breeding")
    end
    if value == nil then
        return "-"
    end
    if stat.key == "age" then
        return string.format(g_i18n:getText("tc_showStatValue_months"), math.floor(value + 0.5))
    elseif stat.key == "weight" then
        if stat.target ~= nil then
            return string.format(g_i18n:getText("tc_showStatValue_weightOf"), math.floor(value + 0.5),
                math.floor(stat.target + 0.5))
        end
        return string.format(g_i18n:getText("tc_showStatValue_weight"), math.floor(value + 0.5))
    elseif stat.key == "quality" or stat.key == "geneticHealth" or stat.key == "geneticProductivity" then
        return string.format(g_i18n:getText("tc_showStatValue_genetics"), value)
    end
    return string.format(g_i18n:getText("tc_showStatValue_percent"), math.floor(value + 0.5))
end

-- The judge's card: the outcome, then what counted, most first. Never the
-- judge's eye, and nothing of anyone else's.
function MenuContractor.getShowCardText(entry)
    local title = TCShowClasses.getTitle(entry.classKey)
    local outcome = getShowEntryChip(entry)
    local lines = { string.format(g_i18n:getText("tc_showCard_header"), title, outcome) }
    local what = getShowEntryWhat(entry)
    if what ~= nil then
        table.insert(lines, what)
    end
    local status = TheContractorShowLivestock.STATUS
    if entry.status == status.NO_SHOW then
        table.insert(lines, g_i18n:getText(entry.classKey == TCShowClasses.HERD_KEY and "tc_showCard_herdGone" or
            "tc_showCard_noShow"))
    elseif entry.status == status.SICK then
        table.insert(lines, g_i18n:getText("tc_showCard_sick"))
    else
        if entry.champion then
            table.insert(lines, g_i18n:getText("tc_showCard_champion"))
        end
        table.insert(lines, g_i18n:getText("tc_showCard_counted"))
        for _, stat in ipairs(entry.stats or {}) do
            table.insert(lines, string.format(g_i18n:getText("tc_showCard_line"),
                g_i18n:getText("tc_showStat_" .. stat.key), MenuContractor.formatShowStat(stat)))
        end
    end
    return table.concat(lines, "\n")
end

function MenuContractor:onClickShowCard()
    local entry = self:getHighlightedShowEntry()
    if entry ~= nil then
        InfoDialog.show(MenuContractor.getShowCardText(entry))
    end
end

-- Level/duration choice, cost preview and the funds/tier checks all live in
-- TCAdvertisingDialog (027), which sends the purchase event itself.
function MenuContractor:onClickBuyAdvertising()
    TCAdvertisingDialog.show(g_currentMission:getFarmId(), function(target)
        target:refreshCompanyState()
    end, self)
end

-- 233: the count, months and fee are TCBaleAdvertDialog's, which sends the
-- request itself.
function MenuContractor:onClickAdvertiseBales()
    local row = self:getSelectedSupplyRow()
    if row == nil or row.bale == nil then
        return
    end
    TCBaleAdvertDialog.show(g_currentMission:getFarmId(), row.bale.fillTypeName, function(target)
        target:refreshSuppliesState(g_currentMission:getFarmId())
    end, self)
end

function MenuContractor:onClickWithdrawBaleAdvert()
    local row = self:getSelectedSupplyRow()
    if row == nil or row.bale == nil or row.bale.advert == nil then
        return
    end
    local farmId = g_currentMission:getFarmId()
    local fillTypeName = row.bale.fillTypeName
    YesNoDialog.show(function(target, clickOk)
        if not clickOk then
            return
        end
        g_client:getServerConnection():sendEvent(TCBaleAdvertEvent.new(farmId, fillTypeName, 0, 0))
        -- Already applied on the host; a remote client redraws when the
        -- server's answer lands (onDataUpdated).
        target:refreshSuppliesState(farmId)
    end, self, string.format(g_i18n:getText("tc_baleAdvert_withdrawConfirm"),
        g_i18n:getText("tc_yardBales_fill_" .. fillTypeName)))
end

-- 236: calls the highlighted supply agreement off, after a Yes/No that
-- says what it costs.
function MenuContractor:onClickCancelBaleSupply()
    local row = self:getSelectedSupplyRow()
    if row == nil or row.agreement == nil then
        return
    end
    local farmId = g_currentMission:getFarmId()
    local agreementId = row.agreement.id
    YesNoDialog.show(function(target, clickOk)
        if not clickOk then
            return
        end
        g_client:getServerConnection():sendEvent(TCBaleSupplyEvent.new(farmId, agreementId))
        -- Already applied on the host; a remote client redraws when the
        -- server's answer lands (onDataUpdated).
        target:refreshSuppliesState(farmId)
    end, self, string.format(g_i18n:getText("tc_baleSupply_cancelConfirm"), row.personName))
end

-- 279: how many, and what they cost, are TCBuyBalesDialog's, which sends the
-- request itself. The answer comes to TheContractorBaleSales.onAnswer.
function MenuContractor:onClickBuyBales()
    local row = self:getSelectedSupplyRow()
    if row == nil or row.lot == nil or row.problem ~= nil then
        return
    end
    TCBuyBalesDialog.show(g_currentMission:getFarmId(), row.lot.id)
end

function MenuContractor:onClickInbox()
    self:setSubCategory(MenuContractor.SUB_CATEGORY.INBOX)
    self:setMenuButtonInfoDirty()
end

-- Marks every currently-offered job as seen (clearing the 013 HUD badge)
-- whenever the Inbox tab becomes the visible one — covers both clicking the
-- tab directly and paging into it via subCategoryPaging.
function MenuContractor:markInboxSeen()
    if not self:hasCompany() then
        return
    end

    local tc = g_currentMission.TheContractor
    if tc.InboxHUD ~= nil then
        tc.InboxHUD:markAllSeen(g_currentMission:getFarmId())
    end
end

function MenuContractor:onClickJobs()
    self:setSubCategory(MenuContractor.SUB_CATEGORY.JOBS)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:onClickStaff()
    self:setSubCategory(MenuContractor.SUB_CATEGORY.STAFF)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:onClickFinances()
    self:setSubCategory(MenuContractor.SUB_CATEGORY.FINANCES)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:onClickLogbook()
    self:setSubCategory(MenuContractor.SUB_CATEGORY.LOGBOOK)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:onClickSupplies()
    self:setSubCategory(MenuContractor.SUB_CATEGORY.SUPPLIES)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:onClickAuction()
    self:setSubCategory(MenuContractor.SUB_CATEGORY.AUCTION)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:onClickWorkshop()
    self:setSubCategory(MenuContractor.SUB_CATEGORY.WORKSHOP)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:onClickShow()
    self:setSubCategory(MenuContractor.SUB_CATEGORY.SHOW)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:onClickOverview()
    self:setSubCategory(MenuContractor.SUB_CATEGORY.OVERVIEW)
    self:setMenuButtonInfoDirty()
end

function MenuContractor:updateSubCategoryPages(subCategoryIndex)
    self:updateContent()
    self:setMenuButtonInfoDirty()
end

function MenuContractor:updateContent()
    local state = self:getSubCategory()

    self.categoryHeaderIcon:setImageSlice(nil, MenuContractor.HEADER_SLICES[state])
    self.categoryHeaderText:setText(g_i18n:getText(MenuContractor.HEADER_TITLES[state]))

    for k, v in pairs(self.subCategoryPages) do
        v:setVisible(k == state)
    end

    -- 133: entering the Jobs tab starts on All, at the top of the list
    -- (what's most urgent). Only on tab switches, not every refresh, so
    -- moving around inside the tab keeps its place.
    if state == MenuContractor.SUB_CATEGORY.JOBS then
        self.jobsView = "all"
        self.selectedJobId = nil
    end

    self:refreshCompanyState()
    self:updateWorkerPortrait()

    if state == MenuContractor.SUB_CATEGORY.INBOX then
        self:markInboxSeen()
    end
end

-- Adapted from FS25_RedTape/src/RedTape.lua RedTape.addIngameMenuPage
-- (itself credited there to Courseplay): the public g_inGameMenu API for
-- inserting a new top-level page/icon, since there is no XML/config toggle
-- for adding one declaratively.
--
-- iconImageSize is the actual pixel size of images/menuIcon.dds — GuiUtils.getUVs
-- needs it to normalize `uvs` correctly for a non-1024x1024 icon atlas (see
-- FS25_ImprovedControlsMenu/src/main.lua's addIngameMenuPage, which passes
-- {128, 128} for its own 128x128 icon; RedTape's own 1024x1024 icon gets away
-- with omitting it since that's GuiUtils.getUVs' implicit default).
function MenuContractor.registerInIngameMenu(frame, pageName, uvs, iconImageSize, predicateFunc, insertAfter)
    local targetPosition = 0

    g_inGameMenu.controlIDs[pageName] = nil

    for i = 1, #g_inGameMenu.pagingElement.elements do
        local child = g_inGameMenu.pagingElement.elements[i]
        if child == g_inGameMenu[insertAfter] then
            targetPosition = i + 1
            break
        end
    end

    g_inGameMenu[pageName] = frame
    g_inGameMenu.pagingElement:addElement(g_inGameMenu[pageName])

    g_inGameMenu:exposeControlsAsFields(pageName)

    for i = 1, #g_inGameMenu.pagingElement.elements do
        local child = g_inGameMenu.pagingElement.elements[i]
        if child == g_inGameMenu[pageName] then
            table.remove(g_inGameMenu.pagingElement.elements, i)
            table.insert(g_inGameMenu.pagingElement.elements, targetPosition, child)
            break
        end
    end

    for i = 1, #g_inGameMenu.pagingElement.pages do
        local child = g_inGameMenu.pagingElement.pages[i]
        if child.element == g_inGameMenu[pageName] then
            table.remove(g_inGameMenu.pagingElement.pages, i)
            table.insert(g_inGameMenu.pagingElement.pages, targetPosition, child)
            break
        end
    end

    g_inGameMenu.pagingElement:updateAbsolutePosition()
    g_inGameMenu.pagingElement:updatePageMapping()

    g_inGameMenu:registerPage(g_inGameMenu[pageName], nil, predicateFunc)

    local iconFileName = Utils.getFilename("images/menuIcon.dds", TheContractor.dir)
    g_inGameMenu:addPageTab(g_inGameMenu[pageName], iconFileName, GuiUtils.getUVs(uvs, iconImageSize))

    for i = 1, #g_inGameMenu.pageFrames do
        local child = g_inGameMenu.pageFrames[i]
        if child == g_inGameMenu[pageName] then
            table.remove(g_inGameMenu.pageFrames, i)
            table.insert(g_inGameMenu.pageFrames, targetPosition, child)
            break
        end
    end

    g_inGameMenu:rebuildTabList()
end
