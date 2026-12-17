-- Precision Farming gives every unowned field tramlines and keeps the crop
-- off them, so a field whose label point lands on one read as bare: a ripe
-- sorghum field was offered for sowing. With PF, a bare reading is checked
-- at two more points at right angles; the first with a crop is the field's.

local OFFSET

local function setup(withPF)
    local world = stubs.install()
    FruitType = { UNKNOWN = 0, SORGHUM = 5 }
    g_modIsLoaded = { FS25_precisionFarming = withPF or nil }
    world:load("src/util/TCPrecisionFarming.lua")
    OFFSET = TCPrecisionFarming.SAMPLE_OFFSET

    -- What's on the ground at each point ("x,z"); the field's crop elsewhere.
    -- Each point's farmland is 7 unless set.
    world.ground = {}
    world.farmlands = {}
    world.crop = FruitType.SORGHUM
    world.samples = {}
    local fieldState = { isValid = true, fruitTypeIndex = FruitType.SORGHUM, growthState = 6 }
    function fieldState:update(x, z)
        local key = x .. "," .. z
        table.insert(world.samples, key)
        self.lastFruitTypeIndex = self.fruitTypeIndex
        self.lastGrowthState = self.growthState
        self.farmlandId = world.farmlands[key] or 7
        self.fruitTypeIndex = world.ground[key] or world.crop
        self.growthState = self.fruitTypeIndex ~= FruitType.UNKNOWN and 6 or 0
        if self.fruitTypeIndex ~= self.lastFruitTypeIndex then
            self.lastGrowthState = 0
        end
    end
    world.field = {
        posX = 100, posZ = 200,
        fieldState = fieldState,
        updateState = function(self) self.fieldState:update(self.posX, self.posZ) end,
    }
    return world
end

local function tramlineAt(world, x, z)
    world.ground[x .. "," .. z] = FruitType.UNKNOWN
end

test("a label point on a tramline reads the crop beside it", function()
    local world = setup(true)
    tramlineAt(world, 100, 200)

    TCPrecisionFarming.updateFieldState(world.field)

    assertEquals(world.field.fieldState.fruitTypeIndex, FruitType.SORGHUM)
    assertEquals(#world.samples, 2, "centre, then the first offset")
end)

test("a tramline running through both the centre and one offset still finds the crop", function()
    local world = setup(true)
    tramlineAt(world, 100, 200)
    tramlineAt(world, 100 + OFFSET, 200)

    TCPrecisionFarming.updateFieldState(world.field)

    assertEquals(world.field.fieldState.fruitTypeIndex, FruitType.SORGHUM)
    assertEquals(world.samples[3], 100 .. "," .. (200 + OFFSET))
end)

test("a bare field reads bare, from its label point", function()
    local world = setup(true)
    world.crop = FruitType.UNKNOWN

    TCPrecisionFarming.updateFieldState(world.field)

    local fieldState = world.field.fieldState
    assertEquals(fieldState.fruitTypeIndex, FruitType.UNKNOWN)
    assertEquals(world.samples[#world.samples], "100,200")
end)

test("a crop over the field's edge, on other farmland, doesn't count", function()
    local world = setup(true)
    tramlineAt(world, 100, 200)
    world.farmlands[(100 + OFFSET) .. ",200"] = 8
    tramlineAt(world, 100, 200 + OFFSET)

    TCPrecisionFarming.updateFieldState(world.field)

    assertEquals(world.field.fieldState.fruitTypeIndex, FruitType.UNKNOWN)
end)

test("a crop at the label point is read once, as vanilla does", function()
    local world = setup(true)

    TCPrecisionFarming.updateFieldState(world.field)

    assertEquals(#world.samples, 1)
end)

test("without Precision Farming it's vanilla's one sample", function()
    local world = setup(false)
    tramlineAt(world, 100, 200)

    TCPrecisionFarming.updateFieldState(world.field)

    assertEquals(world.field.fieldState.fruitTypeIndex, FruitType.UNKNOWN)
    assertEquals(#world.samples, 1)
end)

test("the reading before this one is kept as the last, as a single update leaves it", function()
    local world = setup(true)
    tramlineAt(world, 100, 200)

    TCPrecisionFarming.updateFieldState(world.field)

    local fieldState = world.field.fieldState
    assertEquals(fieldState.lastFruitTypeIndex, FruitType.SORGHUM)
    assertEquals(fieldState.lastGrowthState, 6)
end)
