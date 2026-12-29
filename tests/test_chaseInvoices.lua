-- 270: asking a farmer about their overdue invoices: which are asked about,
-- the chance they agree, paying now or tomorrow, a fob-off, once a month, the
-- cost of asking again, and what's saved.
--
-- The real Finances and Relationships; jobs and farmers faked.

local CUSTOMER = 7
local TODAY = 100

local function setup()
    local world = stubs.install()
    g_currentMission.environment = { currentYear = 1, currentPeriod = 1, currentDayInPeriod = 1, daysPerPeriod = 3,
        plannedDaysPerPeriod = 3, currentMonotonicDay = TODAY }
    FinanceStats = { statNames = {}, statNameToIndex = {} }
    MoneyType = { LAST_ID = 0, register = function(name) return name end }
    TheContractor = { SaveKey = "TheContractor" }
    Environment = { PERIODS_IN_YEAR = 12 }
    world:load("src/business/Finances.lua")
    world:addRelationships()
    local tc = g_currentMission.TheContractor
    world.customers = {}
    world.habit = { key = "average", chaseBonus = 0 }
    tc.Jobs = { getJob = function(_, _, jobId)
        return world.customers[jobId] ~= nil and { id = jobId, customerId = world.customers[jobId] } or nil
    end }
    tc.Farmers = { getPerson = function(_, id) return { id = id } end, getPayHabit = function() return world.habit end }
    world.finances = TheContractorFinances.new()
    tc.Finances = world.finances
    -- Paid is watched here, not the money's path.
    world.paid = {}
    world.finances.payInvoice = function(finances, invoice)
        table.insert(world.paid, invoice.id)
        invoice.status = TheContractorFinances.STATUS.PAID
    end
    world.rolls = {}
    math.random = function() return table.remove(world.rolls, 1) end
    world.relationships = tc.Relationships
    return world
end

local function addInvoice(world, id, def)
    def = def or {}
    world.customers[id] = def.customerId or CUSTOMER
    local invoice = { id = id, farmId = def.farmId or 1, jobId = id, amount = 100, issuedDay = 80, dueDay = 95,
        status = def.status or TheContractorFinances.STATUS.OVERDUE, isBadDebt = def.isBadDebt == true,
        isLate = not def.isBadDebt, paymentDay = not def.isBadDebt and 104 or nil, payerFarmId = def.payerFarmId }
    world.finances:applyInvoiceIssued(invoice)
    return invoice
end

test("only the farm's own overdue invoices of that customer are asked about", function()
    local world = setup()
    local STATUS = TheContractorFinances.STATUS
    addInvoice(world, 3)
    addInvoice(world, 1)
    addInvoice(world, 2, { customerId = 8 })
    addInvoice(world, 4, { farmId = 2 })
    addInvoice(world, 5, { status = STATUS.PURSUING })
    addInvoice(world, 6, { status = STATUS.OUTSTANDING })
    addInvoice(world, 7, { payerFarmId = 2 })
    local found = world.finances:getOverdueInvoicesOf(1, CUSTOMER)
    assertEquals(#found, 2)
    assertEquals(found[1].id, 1)
    assertEquals(found[2].id, 3)
    assertEquals(world.finances:chaseInvoices(1, 9), TheContractorFinances.CHASE_RESULT.NOTHING_OWED)
end)

test("a better relationship and a prompt payer raise the chance, a bad debt lowers it", function()
    setup()
    local chance = TheContractorFinances.getChaseChance
    local average, prompt, slow = { chaseBonus = 0 }, { chaseBonus = 0.1 }, { chaseBonus = -0.15 }
    local last = -1
    for _, score in ipairs({ -60, -30, 0, 20, 60 }) do
        assertTrue(chance(score, average, false) > last)
        last = chance(score, average, false)
        assertTrue(chance(score, prompt, false) > last)
        assertTrue(chance(score, slow, false) < last)
        assertTrue(chance(score, average, true) < last)
        assertTrue(chance(score, slow, true) >= 0)
    end
end)

test("paid now settles them all; the first time of asking is free", function()
    local world = setup()
    local a = addInvoice(world, 1)
    addInvoice(world, 2, { isBadDebt = true })
    world.rolls = { 0, 0 }
    assertEquals(world.finances:chaseInvoices(1, CUSTOMER), TheContractorFinances.CHASE_RESULT.PAID)
    assertEquals(#world.paid, 2)
    assertEquals(a.status, TheContractorFinances.STATUS.PAID)
    assertEquals(world.relationships:getScore(1, CUSTOMER), 0)
end)

test("a promise is paid on the next day's tick, even a bad debt's", function()
    local world = setup()
    local invoice = addInvoice(world, 1, { isBadDebt = true })
    world.rolls = { 0, 0.99 }
    assertEquals(world.finances:chaseInvoices(1, CUSTOMER), TheContractorFinances.CHASE_RESULT.TOMORROW)
    assertEquals(#world.paid, 0)
    assertEquals(invoice.isBadDebt, false)
    assertEquals(world.finances:chaseInvoices(1, CUSTOMER), TheContractorFinances.CHASE_RESULT.ASKED)
    g_currentMission.environment.currentMonotonicDay = TODAY + 1
    world.finances:onDayChanged()
    assertEquals(#world.paid, 1)
end)

test("a fob-off changes nothing on the invoice; again only after a month, at a cost; the wait's saved", function()
    local world = setup()
    local RESULT = TheContractorFinances.CHASE_RESULT
    local invoice = addInvoice(world, 1, { isBadDebt = true })
    world.rolls = { 0.99 }
    assertEquals(world.finances:chaseInvoices(1, CUSTOMER), RESULT.FOBBED_OFF)
    assertEquals(invoice.isBadDebt, true)
    assertEquals(invoice.paymentDay, nil)
    assertEquals(world.relationships:getScore(1, CUSTOMER), 0)
    assertEquals(invoice.chaseAgainDay, TCCalendar.addMonths(TODAY, TheContractorFinances.CHASE_COOLDOWN))

    local xml = {}
    world.finances:saveToXmlFile(xml)
    local loaded = TheContractorFinances.new()
    loaded:loadFromXMLFile(xml)
    assertEquals(loaded:getInvoice(1).chaseAgainDay, invoice.chaseAgainDay)

    g_currentMission.environment.currentMonotonicDay = invoice.chaseAgainDay - 1
    assertEquals(world.finances:chaseInvoices(1, CUSTOMER), RESULT.ASKED)
    assertEquals(world.relationships:getScore(1, CUSTOMER), 0, "not asked, so no cost")
    -- One not asked about yet can be, without the other.
    local other = addInvoice(world, 2)
    world.rolls = { 0, 0 }
    assertEquals(world.finances:chaseInvoices(1, CUSTOMER), RESULT.PAID)
    assertEquals(#world.paid, 1)
    assertEquals(world.paid[1], other.id)

    g_currentMission.environment.currentMonotonicDay = invoice.chaseAgainDay
    world.rolls = { 0.99 }
    assertEquals(world.finances:chaseInvoices(1, CUSTOMER), RESULT.FOBBED_OFF)
    assertEquals(world.relationships:getScore(1, CUSTOMER), -TheContractorRelationships.CHASED_AGAIN_LOSS)
end)
