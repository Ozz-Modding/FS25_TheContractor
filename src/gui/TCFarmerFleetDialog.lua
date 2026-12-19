-- A farmer's fleet (228), opened from the People tab's Machines button
-- (MenuContractor:onClickPersonMachines). One card a machine in fleet order,
-- each attachment indented straight after its machine
-- (TheContractorFarmerFleet.getCardOrder): the store image, the model's name,
-- its role, the brand's logo, and an Out chip. The highlighted card's
-- details: a large image, the name, the role, what it's on or what's on it,
-- whether it's out, and the shop's specifications (power, working width,
-- ..., TCAuctionLotDialog.fillSpecs, as the auction's lots show them, with
-- the store's default configurations). 229: its hours and age, beside the
-- image (they're on the vehicle's own HUD). Only what the player can know
-- (099): never seed or fitted parts.
--
-- Out is the server's: the dialog asks when it opens, and again whenever
-- the fleet changes (TCFarmerFleetStatusEvent), never on every
-- TC_DATA_UPDATED (the answer is one of our events, so it would ask for
-- ever). Until the answer lands the cards have no chips and the status row
-- says it's being checked; an answer for another farmer is dropped.
--
-- Change model in the button bar opens 122's model picker for the
-- highlighted card (MenuContractor:openMachineModels, the same server
-- checks); one known to be out is refused on the spot. The list follows the
-- fleet: it's re-read every REFRESH_MS and redrawn when it's changed,
-- keeping the highlighted machine.
--
-- 225: Borrow in the bar asks for the highlighted machine (never an
-- attachment, which comes with its machine) for a number of days picked
-- from those the farm's goodwill pays for (an OptionDialog), checked here
-- first for a quick answer and then by the server
-- (TheContractorGoodwill:sendBorrow); the answer's held pending and shown
-- once it lands. A machine the farm has borrowed shows "Borrowed" and when
-- it's due back; the details show the farm's goodwill with the farmer.
--
-- Open is self.isOpen, never self:getIsOpen(): MessageDialog's is a static
-- function answering for vanilla's own MessageDialog, so it's always false.

TCFarmerFleetDialog = {}
local TCFarmerFleetDialog_mt = Class(TCFarmerFleetDialog, MessageDialog)

TCFarmerFleetDialog.REFRESH_MS = 1000
TCFarmerFleetDialog.CELL_MACHINE = "machine"
TCFarmerFleetDialog.CELL_ATTACHMENT = "attachment"

function TCFarmerFleetDialog.register()
    local dialog = TCFarmerFleetDialog.new()
    g_gui:loadGui(TheContractor.dir .. "src/gui/TCFarmerFleetDialog.xml", "TCFarmerFleetDialog", dialog)
    TCFarmerFleetDialog.INSTANCE = dialog
end

function TCFarmerFleetDialog.show(personId)
    local dialog = TCFarmerFleetDialog.INSTANCE
    if dialog == nil then
        return
    end
    dialog.personId = personId
    g_gui:showDialog("TCFarmerFleetDialog")
end

function TCFarmerFleetDialog.new(target, customMt)
    local self = MessageDialog.new(target, customMt or TCFarmerFleetDialog_mt)
    self.personId = nil
    self.cards = {}
    self.selectedIndex = 1
    -- Machine id -> true, once the server's answered (nil until then).
    self.outIds = nil
    self.fleetKey = nil
    self.refreshMs = 0
    self.specElements = {}
    return self
end

function TCFarmerFleetDialog:onGuiSetupFinished()
    TCFarmerFleetDialog:superClass().onGuiSetupFinished(self)
    for _, id in ipairs({ "dialogTitleElement", "fleetList", "detailImage", "detailName", "detailBrand",
            "detailRows", "detailRole", "detailRowLink", "detailLinkLabel", "detailLink", "detailStatusChip",
            "detailStatusChipText", "detailStatusText", "specsLayout", "specTemplate", "changeButton",
            "borrowButton", "detailRowLoan", "detailLoan", "detailGoodwill", "detailAgeRows", "detailHours",
            "detailAge" }) do
        self[id] = self:getDescendantById(id)
    end
    self.fleetList:setDataSource(self)
    self.fleetList:setDelegate(self)
end

function TCFarmerFleetDialog:getPerson()
    local farmers = g_currentMission.TheContractor.Farmers
    local person = farmers ~= nil and self.personId ~= nil and farmers:getPerson(self.personId) or nil
    if person == nil or person.isOfficial then
        return nil
    end
    return person
end

-- What the list redraws on: each machine's id, model and what it's on.
function TCFarmerFleetDialog.getFleetKey(machines)
    local parts = {}
    for _, machine in ipairs(TheContractorFarmerFleet.getSorted(machines)) do
        -- 229: and its hours and age, which change each month.
        table.insert(parts, string.format("%d:%s:%s:%.1f:%s", machine.id, tostring(machine.xmlFilename),
            tostring(machine.attachedTo), machine.hours or -1, tostring(machine.ageMonths)))
    end
    return table.concat(parts, "|")
end

function TCFarmerFleetDialog:onOpen()
    TCFarmerFleetDialog:superClass().onOpen(self)
    local person = self:getPerson()
    if person == nil then
        self:close()
        return
    end
    self.dialogTitleElement:setText(string.format(g_i18n:getText("tc_fleetDialog_title"), person.name))
    self.refreshMs = 0
    self.fleetKey = nil
    self.selectedIndex = 1
    self:refresh(true)
    FocusManager:setFocus(self.fleetList)
end

function TCFarmerFleetDialog:onClose()
    TCFarmerFleetDialog:superClass().onClose(self)
    for _, element in ipairs(self.specElements) do
        element:delete()
    end
    self.specElements = {}
    self.cards = {}
    self.outIds = nil
    self.pendingBorrow = nil
    self.shownImage = nil
    self.specsShownFor = nil
end

function TCFarmerFleetDialog:update(dt)
    TCFarmerFleetDialog:superClass().update(self, dt)
    self:checkBorrowResult()
    self.refreshMs = self.refreshMs + dt
    if self.refreshMs >= TCFarmerFleetDialog.REFRESH_MS then
        self.refreshMs = 0
        self:refresh(false)
    end
end

-- Asks the server which machines are out; the chips go until it answers.
function TCFarmerFleetDialog:requestStatus()
    self.outIds = nil
    if g_client ~= nil and self.personId ~= nil then
        g_client:getServerConnection():sendEvent(TCFarmerFleetStatusEvent.newRequest(self.personId))
    end
end

-- The server's answer (TCFarmerFleetStatusEvent). One for a farmer this
-- isn't showing (or after it's closed) is dropped.
function TCFarmerFleetDialog:onStatus(personId, outIds)
    if not self.isOpen or personId ~= self.personId then
        return
    end
    self.outIds = {}
    for _, id in ipairs(outIds or {}) do
        self.outIds[id] = true
    end
    self.fleetList:reloadData()
    self:showDetails()
end

-- Re-reads the fleet; redraws (and asks again about what's out) when it's
-- changed, or always with force.
function TCFarmerFleetDialog:refresh(force)
    local person = self:getPerson()
    if person == nil then
        self:close()
        return
    end
    local key = TCFarmerFleetDialog.getFleetKey(person.machines)
    if not force and key == self.fleetKey then
        return
    end
    self.fleetKey = key
    local selected = self.cards[self.selectedIndex]
    local selectedId = selected ~= nil and selected.machine.id or nil
    self.cards = TheContractorFarmerFleet.getCardOrder(person.machines)
    self.selectedIndex = 1
    for index, card in ipairs(self.cards) do
        if card.machine.id == selectedId then
            self.selectedIndex = index
        end
    end
    self.fleetList:reloadData()
    if #self.cards > 0 then
        self.fleetList:setSelectedIndex(self.selectedIndex)
    end
    self:requestStatus()
    self:showDetails()
end

function TCFarmerFleetDialog:isOut(machine)
    return self.outIds ~= nil and machine ~= nil and self.outIds[machine.id] == true
end

-- 225: this farm's loan of the machine, or nil.
function TCFarmerFleetDialog:getOwnLoan(machine)
    local goodwill = g_currentMission.TheContractor.Goodwill
    local loan = goodwill ~= nil and machine ~= nil and goodwill:getLoanForMachine(self.personId, machine.id) or nil
    if loan == nil or loan.farmId ~= g_currentMission:getFarmId() then
        return nil
    end
    return loan
end

local function getStoreItem(xmlFilename)
    return xmlFilename ~= nil and g_storeManager:getItemByXMLFilename(xmlFilename) or nil
end

local function getBrandImage(storeItem)
    if storeItem == nil or storeItem.brandIndex == nil or g_brandManager == nil then
        return nil
    end
    local brand = g_brandManager:getBrandByIndex(storeItem.brandIndex)
    return brand ~= nil and brand.image or nil
end

local function setImage(element, filename)
    element:setVisible(filename ~= nil)
    if filename ~= nil then
        element:setImageFilename(filename)
        element:setImageUVs(nil, unpack(Overlay.DEFAULT_UVS))
    end
end

-- The chip: borrowed by this farm (225), out, or available.
local function setChip(chip, chipText, isOut, isBorrowed)
    local tone, key = "good", "tc_fleetDialog_available"
    if isBorrowed then
        tone, key = "info", "tc_fleetDialog_borrowed"
    elseif isOut then
        tone, key = "warn", "tc_fleetDialog_out"
    end
    chip.color = MenuContractor.CHIP_COLORS[tone]
    chipText:setText(g_i18n:getText(key))
end

-- List --------------------------------------------------------------------------------------

function TCFarmerFleetDialog:getNumberOfItemsInSection(list, section)
    return #self.cards
end

function TCFarmerFleetDialog:getCellTypeForItemInSection(list, section, index)
    local card = self.cards[index]
    if card ~= nil and card.isAttachment then
        return TCFarmerFleetDialog.CELL_ATTACHMENT
    end
    return TCFarmerFleetDialog.CELL_MACHINE
end

function TCFarmerFleetDialog:populateCellForItemInSection(list, section, index, cell)
    local card = self.cards[index]
    if card == nil then
        return
    end
    local machine = card.machine
    local storeItem = getStoreItem(machine.xmlFilename)
    setImage(cell:getAttribute("image"), storeItem ~= nil and storeItem.imageFilename or nil)
    cell:getAttribute("name"):setText(TheContractorFarmerFleet.getModelName(machine.xmlFilename))
    cell:getAttribute("role"):setText(TheContractorFarmerFleet.getRoleText(machine.role))
    local brand = cell:getAttribute("brand")
    if brand ~= nil then
        setImage(brand, getBrandImage(storeItem))
    end
    local isBorrowed = self:getOwnLoan(machine) ~= nil
    local known = self.outIds ~= nil or isBorrowed
    local chip, chipText = cell:getAttribute("chip"), cell:getAttribute("chipText")
    chip:setVisible(known)
    chipText:setVisible(known)
    if known then
        setChip(chip, chipText, self:isOut(machine), isBorrowed)
    end
end

-- Side-effect free but for the details: SmoothList's reloadData re-fires it.
function TCFarmerFleetDialog:onListSelectionChanged(list, section, index)
    self.selectedIndex = index
    self:showDetails()
end

-- Details -----------------------------------------------------------------------------------

-- The highlighted card's link row: for an attachment, the machine it's on;
-- for a machine, what's on it; nil for neither. { labelKey, value }.
function TCFarmerFleetDialog.getLinkRow(farmer, machine)
    local F = TheContractorFarmerFleet
    if machine.attachedTo ~= nil then
        local parent = F.getMachine(farmer, machine.attachedTo)
        if parent ~= nil then
            return { labelKey = "tc_fleetDialog_on", value = F.getModelName(parent.xmlFilename) }
        end
        return nil
    end
    local attachment = F.getAttachment(farmer, machine)
    if attachment ~= nil then
        return { labelKey = "tc_fleetDialog_with", value = F.getModelName(attachment.xmlFilename) }
    end
    return nil
end

-- 229: as the shop shows a vehicle's operating time and age; "-" for none.
function TCFarmerFleetDialog.getHoursText(hours)
    if hours == nil then
        return "-"
    end
    local minutes = hours * 60
    local whole = math.floor(minutes / 60)
    return string.format(g_i18n:getText("shop_operatingTime"), whole, math.floor((minutes - whole * 60) / 6))
end

function TCFarmerFleetDialog.getAgeText(ageMonths)
    if ageMonths == nil then
        return "-"
    end
    return g_i18n:formatNumMonth(ageMonths)
end

function TCFarmerFleetDialog:showDetails()
    local person = self:getPerson()
    local card = self.cards[self.selectedIndex]
    local machine = card ~= nil and card.machine or nil
    self.changeButton:setDisabled(machine == nil)
    self.borrowButton:setDisabled(machine == nil)
    if person == nil or machine == nil then
        return
    end
    local storeItem = getStoreItem(machine.xmlFilename)
    local image = storeItem ~= nil and storeItem.imageFilename or nil
    if image ~= self.shownImage then
        self.shownImage = image
        setImage(self.detailImage, image)
    end
    setImage(self.detailBrand, getBrandImage(storeItem))
    self.detailName:setText(TheContractorFarmerFleet.getModelName(machine.xmlFilename))
    self.detailRole:setText(TheContractorFarmerFleet.getRoleText(machine.role))
    self.detailHours:setText(TCFarmerFleetDialog.getHoursText(machine.hours))
    self.detailAge:setText(TCFarmerFleetDialog.getAgeText(machine.ageMonths))
    self.detailAgeRows:invalidateLayout()

    local link = TCFarmerFleetDialog.getLinkRow(person, machine)
    self.detailRowLink:setVisible(link ~= nil)
    if link ~= nil then
        self.detailLinkLabel:setText(g_i18n:getText(link.labelKey))
        self.detailLink:setText(link.value)
    end

    local loan = self:getOwnLoan(machine)
    local known = self.outIds ~= nil or loan ~= nil
    self.detailStatusChip:setVisible(known)
    self.detailStatusChipText:setVisible(known)
    self.detailStatusText:setVisible(not known)
    if known then
        setChip(self.detailStatusChip, self.detailStatusChipText, self:isOut(machine), loan ~= nil)
    else
        self.detailStatusText:setText(g_i18n:getText("tc_fleetDialog_checking"))
    end
    -- 225: when it's due back, and the farm's goodwill with them.
    self.detailRowLoan:setVisible(loan ~= nil)
    if loan ~= nil then
        self.detailLoan:setText(TCCalendar.formatDay(loan.returnDay))
    end
    self.detailGoodwill:setText(TCFarmerFleetDialog.getGoodwillText(g_currentMission:getFarmId(), person))
    self.borrowButton:setDisabled(card.isAttachment or loan ~= nil)
    self.detailRows:invalidateLayout()

    -- The shop's specifications, once per model shown.
    if self.specsShownFor ~= machine.xmlFilename then
        self.specsShownFor = machine.xmlFilename
        self.specElements = TCAuctionLotDialog.fillSpecs(self.specsLayout, self.specTemplate, self.specElements,
            { xmlFilename = machine.xmlFilename })
    end
end

-- Buttons -----------------------------------------------------------------------------------

function TCFarmerFleetDialog:onClickChange()
    local person = self:getPerson()
    local card = self.cards[self.selectedIndex]
    local menu = g_currentMission.TheContractor.MenuContractor
    if person == nil or card == nil or menu == nil then
        return false
    end
    if self:isOut(card.machine) then
        InfoDialog.show(g_i18n:getText("tc_fleet_refused_machineOut"))
        return false
    end
    menu:openMachineModels(person, card.machine)
    return false
end

-- 225: "45", or "45 (neighbour)".
function TCFarmerFleetDialog.getGoodwillText(farmId, person)
    local goodwill = g_currentMission.TheContractor.Goodwill
    local balance = goodwill ~= nil and goodwill:getBalance(farmId, person.id) or 0
    if TheContractorGoodwill.isNeighbour(farmId, person) then
        return string.format(g_i18n:getText("tc_goodwill_balanceNeighbour"), balance)
    end
    return tostring(balance)
end

-- 225: the days the player can pick: { days, cost, returnDay } for each
-- day the farm's goodwill pays for, up to MAX_LOAN_DAYS.
function TCFarmerFleetDialog.getDayChoices(farmId, person, machine)
    local G = TheContractorGoodwill
    local goodwill = g_currentMission.TheContractor.Goodwill
    local isNeighbour = G.isNeighbour(farmId, person)
    local today = g_currentMission.environment.currentMonotonicDay
    local choices = {}
    for days = 1, goodwill:getAffordableDays(farmId, person, machine) do
        table.insert(choices, { days = days, cost = G.getCost(machine.role, days, isNeighbour),
            returnDay = today + days })
    end
    return choices
end

function TCFarmerFleetDialog:onClickBorrow()
    local person = self:getPerson()
    local card = self.cards[self.selectedIndex]
    local goodwill = g_currentMission.TheContractor.Goodwill
    if person == nil or card == nil or goodwill == nil or self.pendingBorrow ~= nil then
        return false
    end
    local G = TheContractorGoodwill
    local machine = card.machine
    local farmId = g_currentMission:getFarmId()
    -- The quick checks here; the server checks again.
    local problem = goodwill:getBorrowProblem(farmId, person, machine.id, 1, self:isOut(machine))
    local choices = problem == nil and TCFarmerFleetDialog.getDayChoices(farmId, person, machine) or {}
    if problem == G.PROBLEM.GOODWILL or (problem == nil and #choices == 0) then
        InfoDialog.show(string.format(g_i18n:getText("tc_goodwill_refused_goodwill"),
            G.getCost(machine.role, 1, G.isNeighbour(farmId, person)), goodwill:getBalance(farmId, person.id)))
        return false
    elseif problem ~= nil then
        InfoDialog.show(g_i18n:getText("tc_goodwill_refused_" .. problem))
        return false
    end
    local options = {}
    for _, choice in ipairs(choices) do
        local key = choice.days == 1 and "tc_goodwill_dayOne" or "tc_goodwill_dayMany"
        table.insert(options, string.format(g_i18n:getText(key), choice.days, choice.cost,
            TCCalendar.formatDay(choice.returnDay)))
    end
    local personId, machineId = person.id, machine.id
    OptionDialog.show(function(index)
        local choice = choices[index]
        if choice == nil or not self.isOpen or self.personId ~= personId then
            return
        end
        self.pendingBorrow = { machineId = machineId, days = choice.days, cost = choice.cost,
            returnDay = choice.returnDay }
        goodwill:sendBorrow(personId, machineId, choice.days)
    end, string.format(g_i18n:getText("tc_goodwill_daysPrompt"), person.name,
        TheContractorFarmerFleet.getModelName(machine.xmlFilename), goodwill:getBalance(farmId, person.id)),
        g_i18n:getText("tc_fleetDialog_borrow"), options)
    return false
end

-- 225: the server's answer to this dialog's request, once it's landed
-- (held pending, never read straight after sending).
function TCFarmerFleetDialog:checkBorrowResult()
    local goodwill = g_currentMission.TheContractor.Goodwill
    local pending = self.pendingBorrow
    if pending == nil or goodwill == nil then
        return
    end
    local result = goodwill:takeBorrowResult()
    if result == nil then
        return
    end
    self.pendingBorrow = nil
    if result.problem ~= nil then
        -- Goodwill spent elsewhere meanwhile has no figures to show.
        local key = result.problem == TheContractorGoodwill.PROBLEM.GOODWILL and "tc_goodwill_refused_goodwillNow" or
            "tc_goodwill_refused_" .. result.problem
        InfoDialog.show(g_i18n:getText(key))
        return
    end
    local person = self:getPerson()
    local machine = TheContractorFarmerFleet.getMachine(person, result.machineId)
    InfoDialog.show(string.format(g_i18n:getText("tc_goodwill_agreed"),
        TheContractorFarmerFleet.getModelName(machine ~= nil and machine.xmlFilename or ""), pending.cost,
        TCCalendar.formatDay(pending.returnDay)))
    self:requestStatus()
    self:showDetails()
end

function TCFarmerFleetDialog:onClickBack()
    self:close()
    return false
end
