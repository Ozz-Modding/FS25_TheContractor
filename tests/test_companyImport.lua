-- TCCompanyImport and TheContractorPendingImports (244): a company copied
-- from another save. The save read is a table of files (world.files), as in
-- test_saveReader.

local DIR = "profile/savegame1"
local SOURCE = { slot = 1, directory = DIR, farmId = 1, companyName = "Old Co", money = 9000, loan = 2000 }
-- This game: year 3, period 5 (month 29), 3 days a month.
local NOW = 29

local function installXMLFile(world)
    local Fake = {}
    Fake.__index = Fake
    function Fake:getString(key, default)
        local value = self.data[key]
        if value == nil then return default end
        return value
    end
    Fake.getInt, Fake.getFloat = Fake.getString, Fake.getString
    function Fake:setString(key, value) self.data[key] = value end
    Fake.setInt = Fake.setString
    function Fake:hasProperty(key) return hasXMLProperty(self.data, key) end
    function Fake:getNumOfElements(key)
        local count = 0
        while hasXMLProperty(self.data, string.format("%s(%d)", key, count)) do
            count = count + 1
        end
        return count
    end
    -- Renumbers those after it, as the engine does.
    function Fake:removeProperty(key)
        local base, index = key:match("^(.*)%((%d+)%)$")
        local data = {}
        for existing, value in pairs(self.data) do
            local at, rest = nil, nil
            if base ~= nil and existing:sub(1, #base + 1) == base .. "(" then
                at, rest = existing:sub(#base + 1):match("^%((%d+)%)(.*)$")
            end
            if at == nil then
                if existing ~= key then data[existing] = value end
            elseif tonumber(at) ~= tonumber(index) then
                local n = tonumber(at) > tonumber(index) and tonumber(at) - 1 or tonumber(at)
                data[string.format("%s(%d)%s", base, n, rest)] = value
            end
        end
        self.data = data
    end
    function Fake:iterate(key, closure)
        for i = 0, self:getNumOfElements(key) - 1 do
            closure(i + 1, string.format("%s(%d)", key, i))
        end
    end
    function Fake:saveTo(path) world.files[path] = table.clone(self.data) end
    function Fake:save() self:saveTo(self.path) end
    function Fake:delete() self.isDeleted = true end
    XMLFile = {
        loadIfExists = function(_, path)
            local data = world.files[path]
            return data ~= nil and setmetatable({ data = table.clone(data), path = path }, Fake) or nil
        end,
        create = function(_, path) return setmetatable({ data = {}, path = path }, Fake) end,
    }
end

local function setup()
    local world = stubs.install()
    world.files, world.balance, world.payments, world.returned = {}, 1000, {}, {}
    world.modStatus, world.modsLoaded, world.modsAdded, world.isHPHere, world.deals = {}, {}, {}, true, {}
    world.loading, world.missing, world.numIds = {}, {}, 0

    FinanceStats = { statNames = {}, statNameToIndex = {} }
    Environment = { PERIODS_IN_YEAR = 12 }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    TheContractor = { SaveKey = "TheContractor" }
    TheContractorJobGeneration = { JOB_PAY_BASELINE = 0.8 }
    TheContractorDrivers = { getModEnv = function() return nil end }
    Vehicle, Enterable = {}, {}
    world.texts.ui_on, world.texts.ui_off = "On", "Off"
    fileExists = function(path) return world.files[path] ~= nil end
    loadXMLFile = function(_, path) return world.files[path] or 0 end
    delete = function() end
    installXMLFile(world)

    g_currentMission.environment = { currentYear = 3, currentPeriod = 5, daysPerPeriod = 3, currentMonotonicDay = 90,
        currentDayInPeriod = 1 }
    g_currentMission.missionDynamicInfo = { isMultiplayer = false }
    g_currentMission.missionInfo = { savegameDirectory = "profile/savegame2" }
    g_currentMission.addMoney = function(_, amount, _, moneyType)
        world.balance = world.balance + amount
        table.insert(world.payments, { amount = amount, moneyType = moneyType })
    end
    world.farm = { farmId = 1, loan = 0, getBalance = function() return world.balance end,
        changeBalance = function(_, amount) world.balance = world.balance + amount end }
    g_farmManager.getFarmById = function() return world.farm end
    g_storeManager = { getItemByXMLFilename = function(_, filename)
        return not world.missing[filename] and { name = filename, price = 200 } or nil
    end }
    g_fillTypeManager = { getFillTypeByName = function(_, name)
        return name == "WHEAT" and { pricePerLiter = 0.5 } or nil
    end }
    g_modManager = { getModByName = function() return nil end }

    for _, path in ipairs({ "util/TCCalendar", "util/TCWorkerAppearance", "util/TCNames", "business/Settings",
        "business/Worker", "business/Staff", "business/Strikes", "business/Office", "business/WorkingHours",
        "business/Training", "business/Workshop", "business/Agency", "business/Morale", "business/PayReviews",
        "business/Holidays", "business/Overheads", "business/Finances", "util/TCSaveReader" }) do
        world:load("src/" .. path .. ".lua")
    end
    TCADSWorkshop = { refresh = function() end }
    TCADSStock = { MOD_NAME = "ADS" }
    TCNameReroll = { isSinglePlayer = function() return not g_currentMission.missionDynamicInfo.isMultiplayer end }
    TCAuctionAttendance = { onCompanyCreated = function(farmId) world.toldAuction = farmId end }
    TCWorkerAppearance.needsReroll = function() return false end
    TCCompanyLogo = { bringFrom = function(slot) world.logoSlot = slot end }
    TCEquipmentVisibility = { setVisibleEverywhere = function() end }
    TCVehicleIds = { getObjectId = function(uniqueId)
        for id, vehicle in pairs(world.objects) do
            if vehicle.uniqueId == uniqueId then return id end
        end
    end }
    TCModLoader = { STATUS = { LOADED = "loaded", CAN_LOAD = "canLoad", NEEDS_RELOAD = "needsReload",
        NOT_INSTALLED = "notInstalled" } }
    TCModLoader.getStatus = function(name) return world.modStatus[name] or "loaded" end
    TCModLoader.isLoaded = function(name) return TCModLoader.getStatus(name) == "loaded" end
    TCModLoader.load = function(name)
        table.insert(world.modsLoaded, name)
        if world.modFails then
            world.modStatus[name] = "needsReload"
            return false
        end
        world.modStatus[name], world.missing[name .. ".xml"] = "loaded", nil
        return true
    end
    TCModLoader.addToSave = function(names) world.modsAdded = names end
    TCHirePurchase = { MOD_NAME = "HP", isAvailable = function() return world.isHPHere end,
        resume = function(deal, farmId, vehicle)
            table.insert(world.deals, { deal = deal, farmId = farmId, vehicle = vehicle })
        end }
    -- Loads wait in world.loading until world:finishLoad.
    TCSaveReader.loadMachine = function(xmlFile, machine, _, onLoaded)
        if machine.storeItem == nil then return false end
        world.numIds = world.numIds + 1
        machine.copyId = "copy" .. world.numIds
        xmlFile:setString(machine.key .. "#uniqueId", machine.copyId)
        table.insert(world.loading, { machine = machine, onLoaded = onLoaded })
        return true
    end

    world:load("src/business/PendingImports.lua")
    world:load("src/business/Company.lua")
    world:load("src/util/TCCompanyImport.lua")

    local tc = g_currentMission.TheContractor
    tc.Settings = { scaleCost = function(_, cost) return cost end, getValue = function() return 1 end }
    tc.Staff = TheContractorStaff.new()
    tc.Office = TheContractorOffice.new()
    tc.Overheads = TheContractorOverheads.new()
    tc.Overheads.definitionsByKey.cover = { key = "cover", l10nKey = "x" }
    tc.Overheads.ensureRequired = function(_, farmId) world.ensured = farmId end
    tc.Overheads.postRenewalNotice = function(_, _, definition) world.renewalNotice = definition.key end
    tc.Company = { names = {}, hasCompany = function(self, farmId) return self.names[farmId] ~= nil end,
        applyCompanyCreation = function(self, farmId, name) self.names[farmId] = name end,
        applyConfiguration = function(_, _, _, refused) world.refused = refused end }
    tc.Reputation = { applyReputationScore = function(_, _, score) world.reputation = score end }
    local function history(name)
        world[name] = {}
        return { applyClaimRecorded = function(_, _, claim) table.insert(world[name], claim) end }
    end
    tc.Claims, tc.MachineryInsurance = history("claims"), history("machineryClaims")
    tc.Parking = { returnVehicles = function(_, farmId, ids) table.insert(world.returned, ids) end }
    world.messages = {}
    tc.Inbox = {
        getMessages = function() return { unpack(world.messages) } end,
        removeMessage = function(_, id)
            for i, message in ipairs(world.messages) do
                if message.id == id then table.remove(world.messages, i) return end
            end
        end,
        postMessage = function(_, farmId, kind, _, _, args)
            world.messageId = (world.messageId or 0) + 1
            table.insert(world.messages, { id = world.messageId, kind = kind, args = args })
        end,
    }
    TheContractorInbox = { DISMISS_ACTION = {} }
    tc.PendingImports = TheContractorPendingImports.new()

    function world:finishLoad(hasFailed)
        local load = table.remove(self.loading, 1)
        local vehicle = nil
        if not hasFailed then
            vehicle = self:addVehicle({})
            vehicle.uniqueId = load.machine.copyId
        end
        load.onLoaded(vehicle)
        return vehicle
    end

    -- Year 1, period 7 at 2 days a month: month 7.
    world.files[DIR .. "/environment.xml"] = { ["environment.currentDay"] = 14, ["environment.daysPerPeriod"] = 2 }
    world.contractor = { ["TheContractor.reputation.farm(0)#farmId"] = 1,
        ["TheContractor.reputation.farm(0)#score"] = 42 }
    world.files[DIR .. "/TheContractor.xml"] = world.contractor
    world.files[DIR .. "/vehicles.xml"] = {}
    return world, tc
end

local function addVehicles(world, entries)
    local data = {}
    for i, entry in ipairs(entries) do
        local key = string.format("vehicles.vehicle(%d)", i - 1)
        data[key .. "#filename"] = entry.filename or "tractor.xml"
        data[key .. "#modName"] = entry.mod
        data[key .. "#farmId"] = entry.farmId or 1
        data[key .. "#propertyState"] = entry.state or "OWNED"
        data[key .. "#uniqueId"] = entry.id or ("old" .. i)
        data[key .. "#price"] = entry.price or 100
        data[key .. (entry.pallet and ".pallet#age" or ".wearable#damage")] = 0
        if entry.ads then data[key .. ".AdvancedDamageSystem#level"] = 0.4 end
        if entry.fill ~= nil then
            data[key .. ".fillUnit.unit(0)#fillType"] = entry.fill[1]
            data[key .. ".fillUnit.unit(0)#fillLevel"] = entry.fill[2]
        end
    end
    world.files[DIR .. "/vehicles.xml"] = data
end

-- values: attributes of an element of TheContractor.xml.
local function addState(world, key, values)
    for name, value in pairs(values) do
        world.contractor["TheContractor." .. key .. "#" .. name] = value
    end
end

local function choose(values)
    local choices = { movingCosts = 0, bringBalance = false, bringReputation = false }
    for key, value in pairs(values or {}) do choices[key] = value end
    return choices
end

local function getStatuses(world)
    local statuses = {}
    for _, machine in ipairs(TCCompanyImport.getPreview(SOURCE).machines) do
        statuses[machine.uniqueId] = machine
    end
    return statuses
end

test("each machine says whether and how it can come", function()
    local world = setup()
    local S = TCCompanyImport.STATUS
    world.missing = { ["now.xml"] = true, ["later.xml"] = true, ["never.xml"] = true, ["gone.xml"] = true }
    world.modStatus = { now = "canLoad", later = "needsReload", never = "notInstalled" }
    world.isHPHere, world.modStatus.HP = false, "notInstalled"
    addVehicles(world, {
        { id = "a" }, { id = "b", filename = "now.xml", mod = "now" },
        { id = "c", filename = "later.xml", mod = "later" }, { id = "d", filename = "never.xml", mod = "never" },
        { id = "e" }, { id = "f" }, { id = "g", filename = "gone.xml" }, { id = "pallet", pallet = true },
    })
    addState(world, "randomEvents.incident(0)", { eventType = "theft" })
    addState(world, "randomEvents.incident(0).value(0)", { name = "vehicleUniqueId", string = "e" })
    world.files[DIR .. "/leaseDeals.xml"] = { ["leaseDeals.leaseDeals.deal(0)#vehicle"] = "f",
        ["leaseDeals.leaseDeals.deal(0)#farmId"] = 1 }
    local got = getStatuses(world)
    for id, status in pairs({ a = S.READY, b = S.LOADS_MOD, c = S.NEEDS_RELOAD, d = S.NOT_INSTALLED, e = S.STOLEN,
        f = S.HIRE_PURCHASE, g = S.NOT_INSTALLED }) do
        assertEquals(got[id].status, status, id)
    end
    assertEquals(got.pallet, nil)
    assertEquals(got.c.waitsFor[1], "later")
    assertTrue(got.b.canCome and got.c.canCome and not got.d.canCome and not got.e.canCome)
end)

test("a machine with an ADS condition waits for ADS, or loses it if ADS isn't installed", function()
    local world = setup()
    addVehicles(world, { { id = "a", ads = true }, { id = "b" } })
    world.modStatus.ADS = "needsReload"
    local got = getStatuses(world)
    assertEquals(got.a.status, TCCompanyImport.STATUS.NEEDS_RELOAD)
    assertEquals(got.a.waitsFor[1], "ADS")
    assertEquals(got.b.status, TCCompanyImport.STATUS.READY)
    world.modStatus.ADS = "notInstalled"
    got = getStatuses(world)
    assertEquals(got.a.status, TCCompanyImport.STATUS.READY)
    assertTrue(got.a.losesConditionData)
    world.modStatus.ADS = "loaded"
    got = getStatuses(world)
    assertEquals(got.a.status, TCCompanyImport.STATUS.READY)
    assertTrue(not got.a.losesConditionData)
end)

test("supplies are paid by how full they are, produce by its price, hand tools at the shop's", function()
    local world = setup()
    world.files["seed.xml"] = {
        ["vehicle.fillUnit.fillUnitConfigurations.fillUnitConfiguration(0).fillUnits.fillUnit(0)#capacity"] = 350 }
    addVehicles(world, {
        { pallet = true, filename = "seed.xml", price = 1000, fill = { "SEEDS", 175 } },
        { pallet = true, filename = "tool.xml", price = 60 },
        { pallet = true, filename = "crop.xml", price = 0, fill = { "WHEAT", 100 } },
        { pallet = true, filename = "tool.xml", price = 999, farmId = 2 },
        { pallet = true, filename = "tool.xml", price = 999, state = "MISSION" },
    })
    world.files[DIR .. "/handTools.xml"] = { ["handTools.handTool(0)#filename"] = "saw.xml",
        ["handTools.handTool(0)#farmId"] = 1 }
    assertEquals(TCCompanyImport.getPreview(SOURCE).suppliesValue, (500 + 60 + 50 + 200) / 2)
end)

local function addWorker(world, index, values)
    addState(world, "staff.farm(0)", { farmId = 1 })
    addState(world, "staff", { certificationVersion = 1, payVersion = 1 })
    local worker = { id = index + 1, name = "Worker" .. index, workSpeed = 6, salary = 1500, age = 40, birthPeriod = 9 }
    for key, value in pairs(values) do worker[key] = value end
    addState(world, string.format("staff.farm(0).worker(%d)", index), worker)
end

test("staff come idle with fresh ids and their months moved; temps stay", function()
    local world, tc = setup()
    tc.Staff.nextWorkerId = 50
    addWorker(world, 0, { status = "sick", sickDaysRemaining = 3, hiredPeriod = 2, leavesAtPeriod = 9, holidayYear = 1,
        holidayAllowance = 0.1, holidayStartDay = 15, holidayDays = 2, holidayDaysPerPeriod = 2, leavingNoticeId = 7 })
    addWorker(world, 1, { name = "Temp" })
    TheContractorAgency.isTemp = function(worker) return worker.name == "Temp" end
    addState(world, "office.member(0)", { farmId = 1, role = "administrator", id = 1, name = "Pat", gender = "male",
        hiredPeriod = 3, trainingUntilDay = 20 })
    assertTrue(TCCompanyImport.import(1, SOURCE, choose()))

    local roster = tc.Staff:getRoster(1)
    assertEquals(#roster, 1)
    local worker = roster[1]
    assertEquals(worker.id, 50)
    assertEquals(worker.salary, 1500)
    assertEquals(worker.status, TheContractorWorker.STATUS.IDLE)
    assertEquals(worker.sickDaysRemaining, 0)
    assertEquals(worker.hiredPeriod, 2 + NOW - 7)
    assertEquals(worker.leavesAtPeriod, 9 + NOW - 7)
    assertEquals(worker.leavingNoticeId, nil)
    assertEquals(worker.holidayStartDay, nil)
    -- Period 7 to period 5: another holiday year.
    assertEquals(worker.holidayYear, 3)
    assertNear(worker.holidayAllowance, 8 / 12, 0.001)
    local member = tc.Office.membersByFarm[1].administrator
    assertEquals(member.id, 51)
    assertEquals(member.hiredPeriod, 3 + NOW - 7)
    assertEquals(member.trainingUntilDay, nil)
end)

test("282: the job types the old company had turned off stay off", function()
    local world = setup()
    local source = table.clone(SOURCE)
    source.refusedJobTypes = "mow plow"
    assertTrue(TCCompanyImport.import(1, source, choose()))
    assertTrue(world.refused.mow and world.refused.plow)
end)

test("this year's holiday carries on when the months do", function()
    local world, tc = setup()
    g_currentMission.environment.currentPeriod = 8
    addWorker(world, 0, { holidayYear = 1, holidayAllowance = 0.1 })
    TCCompanyImport.import(1, SOURCE, choose())
    local worker = tc.Staff:getRoster(1)[1]
    assertEquals(worker.holidayYear, 3)
    assertNear(worker.holidayAllowance, 0.1, 0.001)
end)

test("dates move back as well as on, whatever the days per month", function()
    local world = setup()
    -- Year 6, period 1 at 5 days a month: month 61.
    world.files[DIR .. "/environment.xml"] = { ["environment.currentDay"] = 301, ["environment.daysPerPeriod"] = 5 }
    assertEquals(TCCompanyImport.readPeriodIndex(SOURCE), 61)
    addState(world, "claims.claim(0)", { farmId = 1, periodIndex = 60, amount = 80 })
    addState(world, "machineryInsurance.claim(0)", { farmId = 1, periodIndex = 10, amount = 90 })
    addState(world, "claims.claim(1)", { farmId = 2, periodIndex = 60, amount = 1 })
    TCCompanyImport.import(1, SOURCE, choose())
    assertEquals(#world.claims, 1)
    assertEquals(world.claims[1].periodIndex, NOW - 1)
    assertEquals(world.machineryClaims[1].periodIndex, NOW - 51)
end)

test("running overheads keep the time they had left, unknown and ended ones stay", function()
    local world, tc = setup()
    addState(world, "overheads.policy(0)", { farmId = 1, key = "cover", enabled = true, billing = "monthly",
        renewalPeriod = 8, paidUntil = 8, termCost = 600, quotedCost = 700, noticePeriod = 8 })
    addState(world, "overheads.policy(1)", { farmId = 1, key = "unknown", enabled = true })
    TCCompanyImport.import(1, SOURCE, choose())
    local state = tc.Overheads:getState(1, "cover")
    assertEquals(state.renewalPeriod, NOW + 1)
    assertEquals(state.paidUntil, NOW + 1)
    assertEquals(state.termCost, 600)
    assertEquals(state.billing, "monthly")
    assertEquals(state.quotedCost, nil, "quoted again by the notice")
    assertEquals(world.renewalNotice, "cover")
    assertEquals(tc.Overheads:getState(1, "unknown"), nil)
    assertEquals(world.ensured, 1)
end)

test("without the balance the farm keeps its own money and loan", function()
    local world = setup()
    addVehicles(world, { { pallet = true, price = 200 } })
    assertTrue(TCCompanyImport.import(1, SOURCE, choose({ movingCosts = 500 })))
    assertEquals(world.balance, 1000 + 100 - 500)
    assertEquals(world.farm.loan, 0)
    assertEquals(world.reputation, nil)
    assertEquals(world.payments[1].moneyType, MoneyType.TC_IMPORT_SUPPLIES)
    assertEquals(world.payments[2].moneyType, MoneyType.TC_IMPORT_MOVING)
    assertEquals(world.toldAuction, 1)
    assertEquals(world.logoSlot, 1)
end)

test("with the balance its loan comes too, and reputation if asked for", function()
    local world = setup()
    assertTrue(TCCompanyImport.import(1, SOURCE, choose({ movingCosts = 2000, bringBalance = true,
        bringReputation = true })))
    assertEquals(world.balance, 7000)
    assertEquals(world.farm.loan, 2000)
    assertEquals(world.reputation, 42)
end)

-- The source's invoices: { amount, status, isBadDebt, farmId }.
local function addInvoices(world, invoices)
    for i, invoice in ipairs(invoices) do
        local key = string.format("TheContractor.finances.invoice(%d)", i - 1)
        world.contractor[key .. "#farmId"] = invoice.farmId or 1
        world.contractor[key .. "#amount"] = invoice.amount
        world.contractor[key .. "#status"] = invoice.status
        world.contractor[key .. "#isBadDebt"] = invoice.isBadDebt or false
    end
end

test("unpaid invoices are paid out with the balance only, bad debts and settled ones never", function()
    local invoices = {
        { amount = 100, status = "outstanding" }, { amount = 200, status = "overdue" },
        { amount = 400, status = "pursuing" }, { amount = 1000, status = "paid" },
        { amount = 2000, status = "writtenOff" }, { amount = 4000, status = "overdue", isBadDebt = true },
        { amount = 8000, status = "outstanding", farmId = 2 },
    }
    local world = setup()
    MoneyType.TC_JOB_PAYOUT = "tcJobPayout"
    addInvoices(world, invoices)
    assertEquals(TCCompanyImport.getPreview(SOURCE).invoicesValue, 700)
    assertTrue(TCCompanyImport.import(1, SOURCE, choose({ movingCosts = 0, bringBalance = true })))
    assertEquals(world.balance, 9700)
    assertEquals(#world.payments, 1)
    assertEquals(world.payments[1].amount, 700)
    assertEquals(world.payments[1].moneyType, MoneyType.TC_JOB_PAYOUT)

    world = setup()
    addInvoices(world, invoices)
    assertTrue(TCCompanyImport.import(1, SOURCE, choose({ movingCosts = 0 })))
    assertEquals(world.balance, 1000)
    assertEquals(#world.payments, 0)
end)

test("a refused import changes nothing", function()
    local world, tc = setup()
    local P = TCCompanyImport.PROBLEM
    world.balance = 400
    local function check(source, choices, problem)
        local ok, got = TCCompanyImport.import(1, source, choices)
        assertEquals(ok, false)
        assertEquals(got, problem)
        assertEquals(world.balance, 400)
    end
    check(SOURCE, choose({ movingCosts = 500 }), P.CANT_AFFORD)
    check({ slot = 9, directory = "none", farmId = 1 }, choose(), P.NOT_FOUND)
    g_currentMission.missionDynamicInfo.isMultiplayer = true
    check(SOURCE, choose(), P.NOT_SINGLE_PLAYER)
    g_currentMission.missionDynamicInfo.isMultiplayer = false
    assertEquals(tc.Company:hasCompany(1), false)
    tc.Company.names[1] = "Mine"
    check(SOURCE, choose(), P.HAS_COMPANY)
end)

test("the picked machines are parked as one batch, their deals on the copies", function()
    local world, tc = setup()
    addVehicles(world, { { id = "a" }, { id = "b" }, { id = "c" } })
    world.files[DIR .. "/leaseDeals.xml"] = {}
    for i, id in ipairs({ "b", "c" }) do
        local key = string.format("leaseDeals.leaseDeals.deal(%d)#", i - 1)
        for name, value in pairs({ vehicle = id, farmId = 1, baseCost = 500, deposit = 50, durationMonths = 24,
            finalFee = 0, monthsPaid = 5 }) do
            world.files[DIR .. "/leaseDeals.xml"][key .. name] = value
        end
    end
    TCCompanyImport.import(1, SOURCE, choose({ machines = { a = true, c = true } }))
    world:finishLoad()
    assertEquals(#world.returned, 0, "not till they're all in")
    local vehicle = world:finishLoad()
    assertEquals(#world.loading, 0)
    assertEquals(#world.returned, 1)
    assertEquals(#world.returned[1], 2)
    assertEquals(#world.deals, 1)
    assertEquals(world.deals[1].vehicle, vehicle)
    assertEquals(world.deals[1].deal.monthsPaid, 5)
    assertEquals(#tc.PendingImports.items, 0)
    assertEquals(#world.messages, 0)
    assertEquals(world.files[DIR .. "/vehicles.xml"]["vehicles.vehicle(0)#uniqueId"], "a", "the source isn't touched")
end)

test("one that fails is dropped and the player's told, the rest still come", function()
    local world, tc = setup()
    addVehicles(world, { {}, {} })
    TCCompanyImport.import(1, SOURCE, choose())
    world:finishLoad(true)
    world:finishLoad()
    assertEquals(#world.returned[1], 1)
    assertEquals(#tc.PendingImports.items, 0)
    assertEquals(#world.messages, 1)
    assertEquals(world.messages[1].kind, TheContractorPendingImports.FAILED_KIND)
end)

test("a mod that can be loaded is, first; one that fails leaves its machine waiting", function()
    for _, modFails in ipairs({ false, true }) do
        local world, tc = setup()
        world.modFails = modFails
        world.missing["now.xml"], world.modStatus.now = true, "canLoad"
        addVehicles(world, { { filename = "now.xml", mod = "now" } })
        TCCompanyImport.import(1, SOURCE, choose())
        assertEquals(world.modsLoaded[1], "now")
        assertEquals(#world.loading, modFails and 0 or 1)
        assertEquals(#tc.PendingImports:getWaiting(1), modFails and 1 or 0)
    end
end)

-- Saves this game and loads it again as a new one, with the same vehicles.
local function reload(world)
    local saved = {}
    g_currentMission.TheContractor.PendingImports:saveToXmlFile(saved)
    local pending = TheContractorPendingImports.new()
    g_currentMission.TheContractor.PendingImports = pending
    world.loading = {}
    pending:loadFromXMLFile(saved)
    pending:resolveSavedVehicles()
    return pending
end

local function importWaiting(world)
    addVehicles(world, { { id = "a", ads = true }, { id = "other", farmId = 2 }, { id = "b", ads = true } })
    world.modStatus.ADS = "needsReload"
    TCCompanyImport.import(1, SOURCE, choose())
end

test("a waiting machine survives saves, and comes whole once its mod's there", function()
    local world, tc = setup()
    importWaiting(world)
    assertEquals(#world.loading, 0)
    assertEquals(world.modsAdded[1], "ADS")
    assertEquals(world.messages[1].kind, TheContractorPendingImports.WAITING_KIND)
    assertEquals(world.messages[1].args[1], 2)

    -- The old save's gone, and ADS still isn't ticked.
    world.files[DIR .. "/vehicles.xml"] = nil
    local pending = reload(world)
    assertEquals(#world.loading, 0)
    assertEquals(#pending:getWaiting(1), 2)
    assertEquals(#world.messages, 1, "one message, not one a load")

    world.modStatus.ADS = "loaded"
    pending = reload(world)
    assertEquals(pending.xmlFile.data["vehicles.vehicle(1)#uniqueId"], "b", "only its own were kept")
    assertEquals(pending.xmlFile.data["vehicles.vehicle(0).AdvancedDamageSystem#level"], 0.4)
    world:finishLoad()
    world:finishLoad()
    assertEquals(#world.returned[1], 2)
    assertEquals(#world.messages, 0)

    reload(world)
    assertEquals(#world.loading, 0)
    assertEquals(next(world.files["profile/savegame2/" .. TheContractorPendingImports.FILE_NAME]), nil)
end)

test("a save made while they load brings none in twice and loses none", function()
    local world = setup()
    addVehicles(world, { {}, {} })
    TCCompanyImport.import(1, SOURCE, choose())
    local first = world:finishLoad()
    local pending = reload(world)
    assertEquals(#world.loading, 1, "only the one that wasn't in")
    world:finishLoad()
    assertEquals(#world.returned, 1)
    assertEquals(#world.returned[1], 2)
    assertEquals(world.returned[1][1], NetworkUtil.getObjectId(first))
    assertEquals(#pending.items, 0)
end)

test("a machine on hire purchase waits for that mod, beside whatever else it needs", function()
    local world, tc = setup()
    addVehicles(world, { { id = "a", ads = true } })
    world.modStatus, world.isHPHere = { ADS = "needsReload", HP = "needsReload" }, false
    world.files[DIR .. "/leaseDeals.xml"] = { ["leaseDeals.leaseDeals.deal(0)#vehicle"] = "a",
        ["leaseDeals.leaseDeals.deal(0)#farmId"] = 1, ["leaseDeals.leaseDeals.deal(0)#monthsPaid"] = 3 }
    local machine = getStatuses(world).a
    assertTrue(machine.canCome)
    assertEquals(machine.status, TCCompanyImport.STATUS.NEEDS_RELOAD)
    assertEquals(table.concat(machine.waitsFor, " "), "ADS HP")

    TCCompanyImport.import(1, SOURCE, choose())
    assertEquals(table.concat(world.modsAdded, " "), "ADS HP")
    -- Each mod named once.
    assertEquals(#TheContractorPendingImports.getMissingMods(tc.PendingImports:getWaiting(1)[1]), 2)
    world.modStatus, world.isHPHere = {}, true
    reload(world)
    world:finishLoad()
    assertEquals(world.deals[1].deal.monthsPaid, 3)
end)

test("a deal waits with its machine, and for its own mod", function()
    local world = setup()
    addVehicles(world, { { id = "a", ads = true } })
    world.modStatus.ADS = "needsReload"
    world.files[DIR .. "/leaseDeals.xml"] = { ["leaseDeals.leaseDeals.deal(0)#vehicle"] = "a",
        ["leaseDeals.leaseDeals.deal(0)#farmId"] = 1, ["leaseDeals.leaseDeals.deal(0)#monthsPaid"] = 3 }
    TCCompanyImport.import(1, SOURCE, choose())
    assertEquals(#world.deals, 0)
    world.modStatus.ADS, world.isHPHere = "loaded", false
    local pending = reload(world)
    assertEquals(#pending:getWaiting(1), 1)
    world.isHPHere = true
    reload(world)
    world:finishLoad()
    assertEquals(world.deals[1].deal.monthsPaid, 3)
end)

test("what's waiting can be given up on, unpaid", function()
    local world, tc = setup()
    importWaiting(world)
    local balance = world.balance
    tc.PendingImports:giveUp(1)
    assertEquals(#tc.PendingImports.items, 0)
    assertEquals(world.balance, balance)
    world.modStatus.ADS = "loaded"
    reload(world)
    assertEquals(#world.loading, 0)
end)

test("the console's choices", function()
    setup()
    local slot, choices = TCCompanyImport.parseArgs({ "3" })
    assertEquals(slot, 3)
    assertEquals(choices.movingCosts, TCCompanyImport.DEFAULT_MOVING_COSTS)
    slot, choices = TCCompanyImport.parseArgs({ "3", "0", "balance", "reputation" })
    assertEquals(choices.movingCosts, 0)
    assertTrue(choices.bringBalance and choices.bringReputation)
    assertEquals(TCCompanyImport.parseArgs({ "3", "750" }), nil)
    assertEquals(TCCompanyImport.parseArgs({}), nil)
end)
