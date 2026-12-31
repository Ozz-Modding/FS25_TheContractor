-- Starting a farm's company as a copy of one in another save (244): its
-- machines, staff, overheads and claims history, and its balance and
-- reputation if the player wants them. The other save is only read
-- (TCSaveReader). Single player only.
--
--   local preview = TCCompanyImport.getPreview(source)
--   local ok, problem = TCCompanyImport.import(farmId, source, choices)
--
-- source is one of TCSaveReader.getCompanies(). Both work from the same
-- plan, so what the player's shown is what happens. The company, staff and
-- money are done on the spot. Machines go to tc.PendingImports, which loads
-- them over the next frames, or once the save's been loaded with their mod.
--
-- Dates: everything held as a month index (TCCalendar.getPeriodIndex) moves
-- by one offset, this save's month less the source's, so a policy has as
-- long left as it had. Days don't carry over: whatever's booked by day is
-- cleared.
--
-- Stays behind: advertising; jobs, invoices (those still to be paid are paid
-- out if the balance is brought) and pending claims; what the
-- farmers think; adverts and supply agreements; which machines are never
-- parked (267); land (leased
-- or let too, 259, 261, and its recalculated fields, 265), buildings, animals and what's in store. Loans kept by another mod too: only vanilla's is in
-- farms.xml.
--
-- Tested in tests/test_companyImport.lua.

TCCompanyImport = {}

TCCompanyImport.STATUS = {
    READY = "ready",
    -- Its mod can be loaded into this game (246).
    LOADS_MOD = "loadsMod",
    -- Its mod, ADS for its condition or FS25_HirePurchasing for its deal has
    -- to be there from the start.
    NEEDS_RELOAD = "needsReload",
    NOT_INSTALLED = "notInstalled",
    -- On hire purchase, and FS25_HirePurchasing isn't installed.
    HIRE_PURCHASE = "hirePurchase",
    STOLEN = "stolen",
}
TCCompanyImport.CAN_COME = {
    [TCCompanyImport.STATUS.READY] = true,
    [TCCompanyImport.STATUS.LOADS_MOD] = true,
    [TCCompanyImport.STATUS.NEEDS_RELOAD] = true,
}

TCCompanyImport.PROBLEM = {
    NOT_SINGLE_PLAYER = "notSinglePlayer",
    HAS_COMPANY = "hasCompany",
    NOT_FOUND = "notFound",
    CANT_AFFORD = "cantAfford",
}

-- The player's choices of moving costs. Never scaled (the user's call).
TCCompanyImport.MOVING_COSTS = { 0, 500, 1000, 1500, 2000 }
TCCompanyImport.DEFAULT_MOVING_COSTS = 500
-- What the supplies and small tools left behind fetch, of their worth.
TCCompanyImport.SUPPLIES_VALUE_SHARE = 0.5

-- ADS's data on a vehicle, in its vehicles.xml entry.
TCCompanyImport.ADS_ELEMENT = ".AdvancedDamageSystem"
TCCompanyImport.THEFT_EVENT = "theft"

-- Reading the source --------------------------------------------------------------

-- A file of the source's, or nil. The caller deletes it.
local function open(source, name)
    local path = source.directory .. "/" .. name
    local xmlFile = fileExists(path) and loadXMLFile("tcImport", path) or 0
    return xmlFile ~= 0 and xmlFile or nil
end

-- closure(key) for each of a file's elements at path.
local function forEach(xmlFile, path, closure)
    local index = 0
    while true do
        local key = string.format("%s(%d)", path, index)
        if not hasXMLProperty(xmlFile, key) then
            return
        end
        closure(key)
        index = index + 1
    end
end

local function getRoot(name)
    return string.format("%s.%s", TheContractor.SaveKey, name)
end

-- The month the source was saved in, as TCCalendar.getPeriodIndex would
-- have given it. nil if it can't be read.
function TCCompanyImport.readPeriodIndex(source)
    local xmlFile = open(source, "environment.xml")
    if xmlFile == nil then
        return nil
    end
    local day = getXMLInt(xmlFile, "environment.currentDay")
    local daysPerPeriod = getXMLInt(xmlFile, "environment.daysPerPeriod")
    delete(xmlFile)
    if day == nil or daysPerPeriod == nil or daysPerPeriod < 1 then
        return nil
    end
    return math.floor((day - 1) / daysPerPeriod) + 1
end

-- modName -> title, as the old save keeps them for its mods.
function TCCompanyImport.readModTitles(source)
    local titles = {}
    local xmlFile = open(source, "careerSavegame.xml")
    if xmlFile ~= nil then
        forEach(xmlFile, "careerSavegame.mod", function(key)
            local name = getXMLString(xmlFile, key .. "#modName")
            if name ~= nil then
                titles[name] = getXMLString(xmlFile, key .. "#title")
            end
        end)
        delete(xmlFile)
    end
    return titles
end

-- The farm's hire purchase deals: vehicle unique id -> the terms
-- TCHirePurchase.resume takes.
function TCCompanyImport.readDeals(source)
    local deals = {}
    local xmlFile = open(source, "leaseDeals.xml")
    if xmlFile ~= nil then
        forEach(xmlFile, "leaseDeals.leaseDeals.deal", function(key)
            local uniqueId = getXMLString(xmlFile, key .. "#vehicle")
            if uniqueId ~= nil and getXMLInt(xmlFile, key .. "#farmId") == source.farmId then
                local deal = {}
                for _, field in ipairs({ "baseCost", "deposit", "durationMonths", "finalFee", "monthsPaid" }) do
                    deal[field] = getXMLInt(xmlFile, key .. "#" .. field) or 0
                end
                deals[uniqueId] = deal
            end
        end)
        delete(xmlFile)
    end
    return deals
end

-- The unique ids of the machines out on a theft (069), as a set.
local function readStolen(xmlFile)
    local stolen = {}
    forEach(xmlFile, getRoot("randomEvents.incident"), function(key)
        if getXMLString(xmlFile, key .. "#eventType") == TCCompanyImport.THEFT_EVENT then
            forEach(xmlFile, key .. ".value", function(valueKey)
                if getXMLString(xmlFile, valueKey .. "#name") == "vehicleUniqueId" then
                    stolen[getXMLString(xmlFile, valueKey .. "#string") or ""] = true
                end
            end)
        end
    end)
    return stolen
end

-- The farm's claims under one of our roots: { { periodIndex, amount } }.
local function readClaims(xmlFile, source, name, offset)
    local claims = {}
    forEach(xmlFile, getRoot(name .. ".claim"), function(key)
        if getXMLInt(xmlFile, key .. "#farmId") == source.farmId then
            table.insert(claims, {
                periodIndex = (getXMLInt(xmlFile, key .. "#periodIndex") or 0) + offset,
                amount = getXMLFloat(xmlFile, key .. "#amount") or 0,
            })
        end
    end)
    return claims
end

local function readReputation(xmlFile, source)
    local score = 0
    forEach(xmlFile, getRoot("reputation.farm"), function(key)
        if getXMLInt(xmlFile, key .. "#farmId") == source.farmId then
            score = getXMLInt(xmlFile, key .. "#score") or 0
        end
    end)
    return score
end

-- What the farm's customers still owe it and would have paid: a bad debt
-- never pays by itself.
local function readInvoicesValue(xmlFile, source)
    local S = TheContractorFinances.STATUS
    local total = 0
    forEach(xmlFile, getRoot("finances.invoice"), function(key)
        local status = getXMLString(xmlFile, key .. "#status")
        if getXMLInt(xmlFile, key .. "#farmId") == source.farmId and status ~= S.PAID and
            status ~= S.WRITTEN_OFF and not getXMLBool(xmlFile, key .. "#isBadDebt") then
            total = total + (getXMLFloat(xmlFile, key .. "#amount") or 0)
        end
    end)
    return total
end

-- Staff ----------------------------------------------------------------------------

-- Moves a month index, nil staying nil.
local function shift(periodIndex, offset)
    return periodIndex ~= nil and periodIndex + offset or nil
end

-- A worker as read from the source, made ready to turn up here: idle, with
-- nothing booked, and their months moved.
function TCCompanyImport.prepareWorker(worker, offset, sourcePeriodIndex)
    worker.status = TheContractorWorker.STATUS.IDLE
    worker.drivingVehicleId = nil
    worker.sickDaysRemaining = 0
    worker.pendingSickDays = 0
    worker.isInjured = false
    -- The notice is the old save's, but they still go.
    worker.leavingNoticeId = nil

    worker.leavesAtPeriod = shift(worker.leavesAtPeriod, offset)
    worker.hiredPeriod = shift(worker.hiredPeriod, offset)
    worker.lastReviewPeriod = shift(worker.lastReviewPeriod, offset)
    for _, strike in ipairs(worker.strikes or {}) do
        strike.period = strike.period + offset
    end

    worker.holidayStartDay = nil
    worker.holidayDays = 0
    worker.holidayDaysPerPeriod = nil
    -- This year's allowance is still this year's only if the months here
    -- carry on from the old save's. Otherwise they start on a fresh one.
    local months = Environment.PERIODS_IN_YEAR
    local sourceYear = TCCalendar.getYearOfPeriodIndex(sourcePeriodIndex)
    local sourceMonth = (sourcePeriodIndex - 1) % months
    local month = (sourcePeriodIndex + offset - 1) % months
    if worker.holidayYear == sourceYear and month >= sourceMonth then
        worker.holidayYear = g_currentMission.environment.currentYear
    else
        TheContractorHolidays.grantInitialAllowance(worker)
        worker.holidayDeclines = 0
    end

    worker.trainingCert = nil
    worker.courseDaysLeft = 0
    worker.trainingDay = nil
    worker.assessmentDay = nil

    worker.dutyFrom, worker.dutyUntil, worker.dutyArrive = nil, nil, nil
    worker.breakUntil, worker.breakDay, worker.breakJudgedDay = nil, nil, nil
    worker.breakResults = {}
    return worker
end

-- The farm's own staff (not the agency's temps), with their old ids.
local function readWorkers(xmlFile, source, farmId, offset, sourcePeriodIndex)
    local workers = {}
    local rootKey = getRoot("staff")
    local isPreCertification = getXMLInt(xmlFile, rootKey .. "#certificationVersion") == nil
    local isPrePayReviews = getXMLInt(xmlFile, rootKey .. "#payVersion") == nil
    forEach(xmlFile, rootKey .. ".farm", function(farmKey)
        if getXMLInt(xmlFile, farmKey .. "#farmId") ~= source.farmId then
            return
        end
        forEach(xmlFile, farmKey .. ".worker", function(key)
            local worker = TheContractorStaff.readWorkerXML(xmlFile, key, farmId)
            if not TheContractorStaff.isTemp(worker) then
                if isPreCertification then
                    TheContractorTraining.grandfather(worker)
                end
                if isPrePayReviews then
                    TheContractorPayReviews.migrate(worker)
                end
                table.insert(workers, TCCompanyImport.prepareWorker(worker, offset, sourcePeriodIndex))
            end
        end)
    end)
    return workers
end

local function readOffice(xmlFile, source, farmId, offset)
    local members = {}
    forEach(xmlFile, getRoot("office.member"), function(key)
        local member = TheContractorOffice.readMemberXML(xmlFile, key)
        if member ~= nil and member.farmId == source.farmId then
            member.farmId = farmId
            member.trainingUntilDay = nil
            member.hiredPeriod = member.hiredPeriod + offset
            table.insert(members, member)
        end
    end)
    return members
end

-- Overheads ---------------------------------------------------------------------------

-- The farm's running policies: { { key, state } }. A renewal already quoted
-- is quoted again here (applyOverheads), as its notice was the old save's.
local function readOverheads(xmlFile, source, offset)
    local policies = {}
    local overheads = g_currentMission.TheContractor.Overheads
    forEach(xmlFile, getRoot("overheads.policy"), function(key)
        local overheadKey = getXMLString(xmlFile, key .. "#key")
        if getXMLInt(xmlFile, key .. "#farmId") ~= source.farmId or overheadKey == nil or
            overheads:getDefinition(overheadKey) == nil then
            return
        end
        local state = TheContractorOverheads.readStateXML(xmlFile, key)
        if state.enabled then
            state.renewalPeriod = state.renewalPeriod + offset
            state.paidUntil = state.paidUntil + offset
            state.quotedCost = nil
            state.noticePeriod = nil
            table.insert(policies, { key = overheadKey, state = state })
        end
    end)
    return policies
end

-- Supplies ------------------------------------------------------------------------------

-- What a fill unit holds when full, from the pallet's own file (which may
-- be a mod's that's installed but not in this game). nil if it can't say.
local function readCapacity(filename)
    local path = NetworkUtil.convertFromNetworkFilename(filename)
    local xmlFile = path ~= nil and fileExists(path) and loadXMLFile("tcImportPallet", path) or 0
    if xmlFile == 0 then
        return nil
    end
    local capacity = 0
    forEach(xmlFile, "vehicle.fillUnit.fillUnitConfigurations.fillUnitConfiguration(0).fillUnits.fillUnit",
        function(key)
            capacity = capacity + (getXMLFloat(xmlFile, key .. "#capacity") or 0)
        end)
    delete(xmlFile)
    return capacity > 0 and capacity or nil
end

-- What a pallet's worth: its price by how full it is, or what's in it at
-- the fill type's price when it has none of its own (produce).
function TCCompanyImport.getPalletWorth(price, fills, capacity)
    local level, contents = 0, 0
    for _, fill in ipairs(fills) do
        level = level + fill.level
        local fillType = g_fillTypeManager:getFillTypeByName(fill.fillType)
        contents = contents + fill.level * (fillType ~= nil and fillType.pricePerLiter or 0)
    end
    if price <= 0 then
        return contents
    end
    if #fills == 0 or capacity == nil then
        return price
    end
    return price * math.min(1, level / capacity)
end

-- What the farm's pallets and hand tools fetch.
local function readSuppliesValue(source, vehicles)
    local worth = 0
    local capacities = {}
    vehicles:iterate("vehicles.vehicle", function(_, key)
        if vehicles:getInt(key .. "#farmId") ~= source.farmId or not TCSaveReader.isSupply(vehicles, key) then
            return
        end
        local fills = {}
        vehicles:iterate(key .. ".fillUnit.unit", function(_, unitKey)
            local level = vehicles:getFloat(unitKey .. "#fillLevel", 0)
            local fillType = vehicles:getString(unitKey .. "#fillType")
            if fillType ~= nil and level > 0 then
                table.insert(fills, { fillType = fillType, level = level })
            end
        end)
        local filename = vehicles:getString(key .. "#filename", "")
        if capacities[filename] == nil then
            capacities[filename] = readCapacity(filename) or 0
        end
        local capacity = capacities[filename] > 0 and capacities[filename] or nil
        worth = worth + TCCompanyImport.getPalletWorth(vehicles:getFloat(key .. "#price", 0), fills, capacity)
    end)

    local tools = open(source, "handTools.xml")
    if tools ~= nil then
        forEach(tools, "handTools.handTool", function(key)
            local filename = getXMLString(tools, key .. "#filename")
            if filename ~= nil and getXMLInt(tools, key .. "#farmId") == source.farmId then
                local storeItem = g_storeManager:getItemByXMLFilename(
                    NetworkUtil.convertFromNetworkFilename(filename))
                worth = worth + (storeItem ~= nil and storeItem.price or 0)
            end
        end)
        delete(tools)
    end
    return math.floor(worth * TCCompanyImport.SUPPLIES_VALUE_SHARE + 0.5)
end

-- Machines ---------------------------------------------------------------------------------

-- A machine's name: the store's, or for one whose mod isn't here its own
-- file's, falling back on the file's name.
local function getMachineName(machine)
    local storeItem = machine.storeItem
    if storeItem ~= nil then
        local brand = g_brandManager ~= nil and storeItem.brandIndex ~= nil and
            g_brandManager:getBrandByIndex(storeItem.brandIndex) or nil
        if brand ~= nil and brand.name ~= "NONE" and brand.title ~= nil then
            return brand.title .. " " .. storeItem.name
        end
        return storeItem.name
    end
    local path = NetworkUtil.convertFromNetworkFilename(machine.filename)
    local xmlFile = path ~= nil and fileExists(path) and loadXMLFile("tcImportMachine", path) or 0
    local name = nil
    if xmlFile ~= 0 then
        name = getXMLString(xmlFile, "vehicle.storeData.name.en") or getXMLString(xmlFile, "vehicle.storeData.name")
        delete(xmlFile)
    end
    name = name ~= nil and name:match("^%s*(.-)%s*$") or ""
    if name ~= "" and name:sub(1, 1) ~= "$" then
        return name
    end
    return machine.filename:match("([^/]+)%.xml$") or machine.filename
end

-- A machine's STATUS and the mods it has to wait for (names), and whether
-- it'd lose its ADS condition. context: { stolen, deals, getModStatus }.
function TCCompanyImport.getMachineStatus(machine, context)
    local S = TCCompanyImport.STATUS
    if context.stolen[machine.uniqueId] then
        return S.STOLEN, {}, false
    end

    local L = TCModLoader.STATUS
    local waitsForDeal = context.deals[machine.uniqueId] ~= nil and not TCHirePurchase.isAvailable()
    if waitsForDeal then
        local dealStatus = context.getModStatus(TCHirePurchase.MOD_NAME)
        -- Loaded and still no use to us: waiting wouldn't help.
        if dealStatus == L.NOT_INSTALLED or dealStatus == L.LOADED then
            return S.HIRE_PURCHASE, {}, false
        end
    end

    local status, waitsFor = S.READY, {}
    if machine.storeItem == nil then
        local modStatus = machine.modName ~= nil and context.getModStatus(machine.modName) or L.NOT_INSTALLED
        if modStatus == L.CAN_LOAD then
            status = S.LOADS_MOD
        elseif modStatus == L.NEEDS_RELOAD then
            status = S.NEEDS_RELOAD
            table.insert(waitsFor, machine.modName)
        else
            -- Or it's in this game, without this machine.
            return S.NOT_INSTALLED, {}, false
        end
    end

    local losesConditionData = false
    if machine.hasADSData and machine.modName ~= TCADSStock.MOD_NAME then
        local adsStatus = context.getModStatus(TCADSStock.MOD_NAME)
        if adsStatus == L.NOT_INSTALLED then
            losesConditionData = true
        elseif adsStatus ~= L.LOADED then
            status = S.NEEDS_RELOAD
            table.insert(waitsFor, TCADSStock.MOD_NAME)
        end
    end
    if waitsForDeal then
        status = S.NEEDS_RELOAD
        table.insert(waitsFor, TCHirePurchase.MOD_NAME)
    end
    return status, waitsFor, losesConditionData
end

local function newContext(stolen, deals)
    local modStatuses = {}
    return {
        stolen = stolen,
        deals = deals,
        getModStatus = function(modName)
            if modStatuses[modName] == nil then
                modStatuses[modName] = TCModLoader.getStatus(modName)
            end
            return modStatuses[modName]
        end,
    }
end

-- The farm's machines with their statuses, in the file's order.
local function planMachines(source, vehicles, context, modTitles)
    local machines = TCSaveReader.getMachines(vehicles, { [source.farmId] = true })
    for _, machine in ipairs(machines) do
        machine.hasADSData = vehicles:hasProperty(machine.key .. TCCompanyImport.ADS_ELEMENT)
        machine.name = getMachineName(machine)
        machine.modTitle = machine.modName ~= nil and (modTitles[machine.modName] or machine.modName) or nil
        machine.deal = context.deals[machine.uniqueId]
        machine.status, machine.waitsFor, machine.losesConditionData =
            TCCompanyImport.getMachineStatus(machine, context)
        machine.canCome = TCCompanyImport.CAN_COME[machine.status] == true
    end
    return machines
end

-- The plan --------------------------------------------------------------------------------------

-- Everything the import would do, with the source's vehicles.xml still open
-- (plan.vehicles, the caller's to delete). nil if the source can't be read.
local function makePlan(source, farmId)
    local xmlFile = open(source, TheContractor.SaveKey .. ".xml")
    if xmlFile == nil then
        return nil
    end
    local vehicles = TCSaveReader.openVehicles(source.directory)
    if vehicles == nil then
        delete(xmlFile)
        return nil
    end

    local sourcePeriodIndex = TCCompanyImport.readPeriodIndex(source) or TCCalendar.getPeriodIndex()
    local offset = TCCalendar.getPeriodIndex() - sourcePeriodIndex
    local modTitles = TCCompanyImport.readModTitles(source)
    local context = newContext(readStolen(xmlFile), TCCompanyImport.readDeals(source))
    local plan = {
        source = source,
        vehicles = vehicles,
        modTitles = modTitles,
        context = context,
        workers = readWorkers(xmlFile, source, farmId, offset, sourcePeriodIndex),
        officeStaff = readOffice(xmlFile, source, farmId, offset),
        overheads = readOverheads(xmlFile, source, offset),
        liabilityClaims = readClaims(xmlFile, source, "claims", offset),
        machineryClaims = readClaims(xmlFile, source, "machineryInsurance", offset),
        reputation = readReputation(xmlFile, source),
        suppliesValue = readSuppliesValue(source, vehicles),
        invoicesValue = readInvoicesValue(xmlFile, source),
    }
    delete(xmlFile)
    plan.machines = planMachines(source, vehicles, context, modTitles)
    return plan
end

-- The mods a machine must have to come: { { name, title } }.
local function getNeededMods(plan, machine)
    local mods, seen = {}, {}
    local function add(name)
        if name ~= nil and not seen[name] then
            seen[name] = true
            local mod = g_modManager:getModByName(name)
            table.insert(mods, { name = name, title = plan.modTitles[name] or (mod ~= nil and mod.title) or name })
        end
    end
    -- Only what's stopping it.
    if machine.status == TCCompanyImport.STATUS.HIRE_PURCHASE then
        add(TCHirePurchase.MOD_NAME)
        return mods
    end
    if machine.storeItem == nil then
        add(machine.modName)
    end
    for _, name in ipairs(machine.waitsFor) do
        add(name)
    end
    return mods
end

-- Whether there's another save with a company, for the menu's button. The
-- other saves don't change while this one's played, so it's looked up once.
function TCCompanyImport.hasSources()
    if not TCNameReroll.isSinglePlayer() or g_savegameController == nil then
        return false
    end
    if TCCompanyImport.foundSources == nil then
        TCCompanyImport.foundSources = #TCSaveReader.getCompanies() > 0
    end
    return TCCompanyImport.foundSources
end

-- What a company would bring, changing nothing, or nil if its save can't be
-- read. machines: { uniqueId, name, modName, modTitle, status, canCome,
-- waitsFor (mod names), mods (those it needs and hasn't got, { name, title }),
-- losesConditionData, hours, price, deal }.
function TCCompanyImport.getPreview(source)
    local plan = makePlan(source, source.farmId)
    if plan == nil then
        return nil
    end
    plan.vehicles:delete()
    local numDeals = 0
    for _, machine in ipairs(plan.machines) do
        numDeals = numDeals + (machine.deal ~= nil and machine.canCome and 1 or 0)
        machine.mods = getNeededMods(plan, machine)
    end
    return {
        source = source,
        machines = plan.machines,
        numWorkers = #plan.workers,
        numOfficeStaff = #plan.officeStaff,
        numOverheads = #plan.overheads,
        numDeals = numDeals,
        suppliesValue = plan.suppliesValue,
        invoicesValue = plan.invoicesValue,
        reputation = plan.reputation,
        money = source.money,
        loan = source.loan,
    }
end

-- What's paid out for the old company's unpaid invoices: they're its money,
-- so only with its balance. plan: or a preview.
function TCCompanyImport.getInvoicesPaid(plan, choices)
    return choices.bringBalance and plan.invoicesValue or 0
end

-- The farm's balance once it's done. plan: or a preview.
function TCCompanyImport.getBalanceAfter(farmBalance, plan, choices)
    local balance = choices.bringBalance and plan.source.money or farmBalance
    return balance + TCCompanyImport.getInvoicesPaid(plan, choices) + plan.suppliesValue - choices.movingCosts
end

-- Applying --------------------------------------------------------------------------------------

-- Loads the mods the picked machines need and can have now, then says again
-- where each machine stands: one whose mod failed waits for a reload.
local function loadMods(plan, picked)
    local tried = {}
    for _, machine in ipairs(picked) do
        local modName = machine.modName
        if machine.storeItem == nil and modName ~= nil and not tried[modName] and
            plan.context.getModStatus(modName) == TCModLoader.STATUS.CAN_LOAD then
            tried[modName] = true
            TCModLoader.load(modName)
        end
    end
end

local function applyStaff(farmId, plan)
    local tc = g_currentMission.TheContractor
    for _, worker in ipairs(plan.workers) do
        worker.id = tc.Staff:takeWorkerId()
        tc.Staff:registerWorker(worker)
    end
    for _, member in ipairs(plan.officeStaff) do
        member.id = tc.Staff:takeWorkerId()
        tc.Office:addLoadedMember(member)
    end
    -- A look from a mod that isn't here.
    tc.Staff:restoreLooks()
    TCADSWorkshop.refresh(farmId)
end

local function applyOverheads(farmId, plan)
    local overheads = g_currentMission.TheContractor.Overheads
    for _, policy in ipairs(plan.overheads) do
        overheads:applyState(farmId, policy.key, policy.state)
    end
    -- One a month from renewal was due its notice at the month's start.
    for _, policy in ipairs(plan.overheads) do
        if policy.state.renewalPeriod == TCCalendar.getPeriodIndex() + 1 then
            overheads:postRenewalNotice(farmId, overheads:getDefinition(policy.key), policy.state)
        end
    end
    overheads:ensureRequired(farmId)
end

-- The balance is an adjustment, so it's in nobody's figures. The loan comes
-- with it, or the import would clear the debt.
local function applyMoney(farmId, plan, choices)
    local farm = g_farmManager:getFarmById(farmId)
    if choices.bringBalance then
        farm.loan = plan.source.loan
        farm:changeBalance(plan.source.money - farm:getBalance(), nil)
    end
    -- Job pay, but not in this year's figures: it wasn't invoiced here.
    local invoicesPaid = TCCompanyImport.getInvoicesPaid(plan, choices)
    if invoicesPaid > 0 then
        g_currentMission:addMoney(invoicesPaid, farmId, MoneyType.TC_JOB_PAYOUT, true, true)
    end
    if plan.suppliesValue > 0 then
        g_currentMission:addMoney(plan.suppliesValue, farmId, MoneyType.TC_IMPORT_SUPPLIES, true, true)
    end
    if choices.movingCosts > 0 then
        g_currentMission:addMoney(-choices.movingCosts, farmId, MoneyType.TC_IMPORT_MOVING, true, true)
    end
end

-- Server. choices: { machines (a set of the preview's uniqueIds, nil for
-- all that can come), bringBalance, bringReputation, movingCosts }. Returns
-- whether it's done, or false and a PROBLEM with nothing changed.
function TCCompanyImport.import(farmId, source, choices)
    local P = TCCompanyImport.PROBLEM
    local tc = g_currentMission.TheContractor
    if not TCNameReroll.isSinglePlayer() or not g_currentMission:getIsServer() then
        return false, P.NOT_SINGLE_PLAYER
    elseif tc.Company:hasCompany(farmId) then
        return false, P.HAS_COMPANY
    end
    local farm = g_farmManager:getFarmById(farmId)
    local plan = farm ~= nil and makePlan(source, farmId) or nil
    if plan == nil then
        return false, P.NOT_FOUND
    end
    if TCCompanyImport.getBalanceAfter(farm:getBalance(), plan, choices) < 0 and
        choices.movingCosts > 0 then
        plan.vehicles:delete()
        return false, P.CANT_AFFORD
    end

    local picked = {}
    for _, machine in ipairs(plan.machines) do
        if machine.canCome and (choices.machines == nil or choices.machines[machine.uniqueId]) then
            table.insert(picked, machine)
        end
    end
    loadMods(plan, picked)

    -- Nothing below can stop halfway.
    tc.Company:applyCompanyCreation(farmId, source.companyName)
    -- 282: the job types it had turned off stay off.
    tc.Company:applyConfiguration(farmId, source.companyName,
        TheContractorCompany.textToJobTypes(source.refusedJobTypes))
    if choices.bringReputation then
        tc.Reputation:applyReputationScore(farmId, plan.reputation)
    end
    applyMoney(farmId, plan, choices)
    applyStaff(farmId, plan)
    for _, claim in ipairs(plan.liabilityClaims) do
        tc.Claims:applyClaimRecorded(farmId, claim)
    end
    for _, claim in ipairs(plan.machineryClaims) do
        tc.MachineryInsurance:applyClaimRecorded(farmId, claim)
    end
    applyOverheads(farmId, plan)
    TCAuctionAttendance.onCompanyCreated(farmId)

    local machines, modNames = {}, {}
    for _, machine in ipairs(picked) do
        local mods = getNeededMods(plan, machine)
        for _, mod in ipairs(mods) do
            table.insert(modNames, mod.name)
        end
        table.insert(machines, { index = machine.index, name = machine.name, mods = mods, deal = machine.deal })
    end
    -- Those loaded just now are on it already.
    TCModLoader.addToSave(modNames)
    TCLog.info("TheContractor: farm %d imported '%s' from slot %d: %d of %d machines, %d staff, %d office staff, %d overheads, %d for supplies, %d for invoices",
        farmId, source.companyName, source.slot, #machines, #plan.machines, #plan.workers, #plan.officeStaff,
        #plan.overheads, plan.suppliesValue, TCCompanyImport.getInvoicesPaid(plan, choices))
    tc.PendingImports:add(farmId, plan.vehicles, machines)
    tc.PendingImports:start()
    TCCompanyLogo.bringFrom(source.slot)

    -- applyCompanyCreation redrew it before there was anything to show.
    local menu = tc.MenuContractor
    if menu ~= nil and menu.isFrameOpen and farmId == g_currentMission:getFarmId() then
        menu:refreshCompanyState()
        menu:setMenuButtonInfoDirty()
    end
    return true
end

-- Console (tcDebug) -------------------------------------------------------------------------------

function TCCompanyImport.getPreviewText(source)
    local preview = TCCompanyImport.getPreview(source)
    if preview == nil then
        return "That save can't be read"
    end
    local lines = { string.format(
        "%s: %d staff, %d office staff, %d overheads, %d hire purchase deals, reputation %d, money %.0f, loan %.0f, supplies pay %.0f, unpaid invoices %.0f",
        source.companyName, preview.numWorkers, preview.numOfficeStaff, preview.numOverheads, preview.numDeals,
        preview.reputation, preview.money, preview.loan, preview.suppliesValue,
        preview.invoicesValue) }
    for _, machine in ipairs(preview.machines) do
        table.insert(lines, string.format("  %s: %s%s%s%s", machine.name, machine.status,
            #machine.waitsFor > 0 and (" (" .. table.concat(machine.waitsFor, ", ") .. ")") or "",
            machine.deal ~= nil and ", on hire purchase" or "",
            machine.losesConditionData and ", loses its ADS condition" or ""))
    end
    return table.concat(lines, "\n")
end

-- "<slot> [movingCosts] [balance] [reputation]", or nil for bad arguments.
function TCCompanyImport.parseArgs(args)
    local slot = tonumber(args[1])
    if slot == nil then
        return nil
    end
    local choices = { movingCosts = TCCompanyImport.DEFAULT_MOVING_COSTS, bringBalance = false,
        bringReputation = false }
    for i = 2, #args do
        local word = string.lower(args[i])
        if word == "balance" then
            choices.bringBalance = true
        elseif word == "reputation" then
            choices.bringReputation = true
        elseif table.hasElement(TCCompanyImport.MOVING_COSTS, tonumber(word)) then
            choices.movingCosts = tonumber(word)
        else
            return nil
        end
    end
    return slot, choices
end

function TCCompanyImport.registerConsoleCommands()
    TCConsole.register("debug", "importPreview", {
        args = "<slot>",
        description = "What importing another save's company would bring, machine by machine",
        run = function(_, args)
            local source = TCSaveReader.getCompaniesInSlot(tonumber(args[1]))[1]
            return source ~= nil and TCCompanyImport.getPreviewText(source) or false
        end,
    })
    TCConsole.register("debug", "importCompany", {
        args = "<slot> [0|500|1000|1500|2000] [balance] [reputation]",
        description = "Start your company as a copy of another save's: its moving costs, and what else to bring",
        run = function(farmId, args)
            local slot, choices = TCCompanyImport.parseArgs(args)
            local source = slot ~= nil and TCSaveReader.getCompaniesInSlot(slot)[1] or nil
            if source == nil then
                return false
            end
            local isDone, problem = TCCompanyImport.import(farmId, source, choices)
            if not isDone then
                return string.format("Not imported: %s", problem)
            end
            return string.format("Imported %s\n%s", source.companyName,
                g_currentMission.TheContractor.PendingImports:describe())
        end,
    })
    TCConsole.register("debug", "importPending", {
        description = "The imported machines still on their way, and the mods they're waiting for",
        run = function()
            return g_currentMission.TheContractor.PendingImports:describe()
        end,
    })
end
