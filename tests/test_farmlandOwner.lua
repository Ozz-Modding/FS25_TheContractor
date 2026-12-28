-- Field info's "Owned by": vanilla reads farmland:getNPC().title, which
-- names the farmer holding the land, or the map's NPC when none does.

local function setup()
    local world = stubs.install()
    world.holders = {}
    g_currentMission.TheContractor.Farmers = {
        getHolder = function(_, farmlandId)
            return world.holders[farmlandId]
        end,
    }

    world.npc = { title = "Mia", imageFilename = "mia.dds" }
    Farmland = {
        getNPC = function(self)
            return self.npc
        end,
        getId = function(self)
            return self.id
        end,
    }
    world.texts.fieldInfo_ownedBy = "OWNED"
    world.texts.fieldInfo_ownerYou = "YOU"
    -- Vanilla's two places: the box on foot and the map's panel.
    PlayerHUDUpdater = {
        fieldAddFarmland = function(_, _, box)
            box:addLine("FARMLAND", "8")
            box:addLine("OWNED", "vanilla's")
        end,
    }
    InGameMenuMapFrame = {
        addFieldInfoKeyValue = function(frame, key, value)
            table.insert(frame.rows, { key = key, value = value })
        end,
    }
    world:load("src/util/TCFarmlandOwner.lua")

    function world:addFarmland(id, npc)
        return setmetatable({ id = id, npc = npc }, { __index = Farmland })
    end
    return world
end

test("land a farmer holds is owned by the farmer, with the NPC's other fields", function()
    local world = setup()
    local farmland = world:addFarmland(8, world.npc)
    world.holders[8] = { id = 3, name = "Ted Barker" }

    local npc = farmland:getNPC()
    assertEquals("Ted Barker", npc.title)
    assertEquals("mia.dds", npc.imageFilename)
    assertEquals("Mia", world.npc.title)
end)

test("land no farmer holds keeps the NPC", function()
    local world = setup()
    local farmland = world:addFarmland(8, world.npc)

    assertEquals(world.npc, farmland:getNPC())
end)

test("one NPC's land held by two farmers names each, and a rename shows", function()
    local world = setup()
    local first = world:addFarmland(8, world.npc)
    local second = world:addFarmland(9, world.npc)
    world.holders[8] = { id = 3, name = "Ted Barker" }
    world.holders[9] = { id = 4, name = "Ann Hale" }

    assertEquals("Ted Barker", first:getNPC().title)
    assertEquals("Ann Hale", second:getNPC().title)

    world.holders[8].name = "Ted Walker"
    assertEquals("Ted Walker", first:getNPC().title)
end)

test("land the map gave no NPC still names its farmer", function()
    local world = setup()
    local farmland = world:addFarmland(8, nil)
    world.holders[8] = { id = 3, name = "Ted Barker" }

    assertEquals("Ted Barker", farmland:getNPC().title)
end)

test("before the farmers exist the NPC is untouched", function()
    local world = setup()
    g_currentMission.TheContractor.Farmers = nil
    local farmland = world:addFarmland(8, world.npc)

    assertEquals(world.npc, farmland:getNPC())
end)

-- Every line the box and the panel show for a farmland, checked to be the
-- same in both: { [key] = value }, and how many.
local function readLines(farmlandId)
    local box = { lines = {} }
    function box:addLine(key, value)
        table.insert(self.lines, { key = key, value = value, isActive = true })
    end
    PlayerHUDUpdater.fieldAddFarmland({}, { farmlandId = farmlandId }, box)

    local frame = { rows = {}, fieldInfo = { farmlandId = farmlandId } }
    InGameMenuMapFrame.addFieldInfoKeyValue(frame, "FARMLAND", "8")
    InGameMenuMapFrame.addFieldInfoKeyValue(frame, "OWNED", "vanilla's")

    assertEquals(#frame.rows, #box.lines)
    local values = {}
    for i, line in ipairs(box.lines) do
        assertEquals(frame.rows[i].key, line.key)
        assertEquals(frame.rows[i].value, line.value)
        values[line.key] = line.value
    end
    return values, #box.lines
end

local function addLeases(world)
    local leases, lettings = {}, {}
    local tc = g_currentMission.TheContractor
    tc.LandLeases = {
        getLease = function(_, id) return leases[id] end,
        getLandlord = function(_, id) return leases[id] ~= nil and leases[id].landlord or nil end,
    }
    tc.LandLettings = {
        getLetting = function(_, id) return lettings[id] end,
        getTenant = function(_, id) return world.holders[id] end,
    }
    g_currentMission.getFarmId = function() return 1 end
    g_farmManager = { getFarmById = function(_, farmId) return { name = "Farm " .. farmId } end }
    return leases, lettings
end

test("land a farm leases is owned by its landlord and leased by the farm", function()
    local world = setup()
    local leases = addLeases(world)
    local leasedBy = g_i18n:getText("tc_lease_leasedBy")
    leases[8] = { farmId = 1, landlord = { name = "Ted Barker" } }
    local values, count = readLines(8)
    assertEquals(count, 3)
    assertEquals(values.OWNED, "Ted Barker")
    assertEquals(values[leasedBy], "YOU")

    leases[8].farmId = 2
    assertEquals(readLines(8)[leasedBy], "Farm 2")
end)

test("land a farm lets is owned by the farm and leased by its tenant", function()
    local world = setup()
    local _, lettings = addLeases(world)
    local leasedBy = g_i18n:getText("tc_lease_leasedBy")
    lettings[8] = { farmId = 1 }
    world.holders[8] = { name = "Ann Hale" }
    local values = readLines(8)
    assertEquals(values.OWNED, "YOU")
    assertEquals(values[leasedBy], "Ann Hale")

    lettings[8].farmId = 2
    assertEquals(readLines(8).OWNED, "Farm 2")
end)

test("any other land keeps vanilla's one line", function()
    local world = setup()
    addLeases(world)
    local values, count = readLines(8)
    assertEquals(count, 2)
    assertEquals(values.OWNED, "vanilla's")
end)
